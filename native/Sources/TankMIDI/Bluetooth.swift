import CoreBluetooth
import Foundation
import TankCore

public enum AirError: Error, Sendable {
    /// Bluetooth is off, this app may not use it, or the pedal did not let itself be connected.
    case off, notAllowed, failed
    /// Connected, but without the lines this app needs. It has the services that were there, to help find out why.
    case otherKind(String)
}

/// Finds the pedal over Bluetooth and connects to it. Bluetooth starts, and the system asks for permission, at the first search.
public final class BluetoothPedals: NSObject, CBCentralManagerDelegate, @unchecked Sendable {
    public struct Found: Equatable, Sendable { public let id: UUID, name: String }

    // Everything below is only used on this queue.
    private let queue = DispatchQueue(label: "bluetooth")
    private var central: CBCentralManager?
    private var seen: [UUID: CBPeripheral] = [:], names: [Found] = []
    private var searching: ((Result<[Found], Error>) -> Void)?, search = 0
    private var cables: [UUID: Weak] = [:]
    private struct Weak { weak var cable: AirCable? }
    /// The connection with a pedal broke. Comes on the main thread.
    public var onLost: () -> Void = {}

    /// Everything that may be the pedal. Stops soon after the first one.
    public func find(seconds: Double = 8) async throws -> [Found] {
        try await withCheckedThrowingContinuation { c in
            queue.async { [self] in
                searching?(.success([])); search += 1; seen = [:]; names = []
                searching = { c.resume(with: $0) }; limit = seconds
                if let central { begin(central) } else { central = CBCentralManager(delegate: self, queue: queue, options: [CBCentralManagerOptionShowPowerAlertKey: false]) }
            }
        }
    }
    private var limit = 8.0

    private func begin(_ c: CBCentralManager) {
        guard searching != nil else { return }
        switch c.state {
        case .poweredOn: break
        case .poweredOff: return end(.failure(AirError.off))
        case .unauthorized: return end(.failure(AirError.notAllowed))
        case .unsupported: return end(.success([]))
        default: return   // It is still starting, or the question about permission is on screen.
        }
        // A pedal that is connected already, for example by another app, does not show itself any more.
        for p in c.retrieveConnectedPeripherals(withServices: [CBUUID(string: Wireless.service), CBUUID(string: Wireless.midiService)]) { add(p, p.name ?? "", []) }
        if !c.isScanning { c.scanForPeripherals(withServices: nil) }
        finish(after: limit)
    }
    private func add(_ p: CBPeripheral, _ name: String, _ maker: [UInt8]) {
        guard seen[p.identifier] == nil, Wireless.isLikely(name: name, maker: maker) else { return }
        seen[p.identifier] = p; names.append(Found(id: p.identifier, name: name.isEmpty ? "Bluetooth" : name + " (Bluetooth)"))
        if names.count == 1 { finish(after: 1.2) }
    }
    private func finish(after s: Double) { let n = search; queue.asyncAfter(deadline: .now() + s) { [weak self] in if let self, self.search == n { self.end(.success(self.names)) } } }
    private func end(_ r: Result<[Found], Error>) {
        if central?.isScanning == true { central?.stopScan() }
        let f = searching; searching = nil; f?(r)
    }

    public func open(_ id: UUID) async throws -> PedalTransport {
        try await withCheckedThrowingContinuation { c in
            queue.async { [self] in
                guard let central, central.state == .poweredOn, let p = seen[id] else { return c.resume(throwing: AirError.off) }
                let cable = AirCable(p, queue, keep: self) { c.resume(with: $0.map { $0 as PedalTransport }) }
                cables[id] = Weak(cable: cable); cable.isOpening = cable
                central.connect(p)
                queue.asyncAfter(deadline: .now() + 12) { [weak cable] in cable?.settle(.failure(AirError.failed)) }
            }
        }
    }
    /// Lets go of a pedal a moment later, so the last message still gets there, unless it is in use again.
    fileprivate func release(_ p: CBPeripheral) {
        queue.asyncAfter(deadline: .now() + 0.4) { [self] in if cables[p.identifier]?.cable == nil { cables[p.identifier] = nil; central?.cancelPeripheralConnection(p) } }
    }

    // MARK: What Bluetooth tells

    public func centralManagerDidUpdateState(_ c: CBCentralManager) {
        begin(c)
        if c.state != .poweredOn { for w in cables.values { lost(w.cable) } }
    }
    public func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData a: [String: Any], rssi: NSNumber) {
        add(p, a[CBAdvertisementDataLocalNameKey] as? String ?? p.name ?? "", [UInt8](a[CBAdvertisementDataManufacturerDataKey] as? Data ?? Data()))
    }
    public func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) { p.discoverServices(nil) }
    public func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) { cables[p.identifier]?.cable?.settle(.failure(AirError.failed)) }
    public func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) { lost(cables[p.identifier]?.cable) }
    private func lost(_ c: AirCable?) {
        guard let c, !c.isGone else { return }
        c.isGone = true
        if c.isOpening != nil { c.settle(.failure(AirError.failed)) } else { DispatchQueue.main.async { self.onLost() } }
    }
}

/// The connection with one pedal. Like the cable it sends only what Outgoing allows.
final class AirCable: NSObject, PedalTransport, CBPeripheralDelegate, @unchecked Sendable {
    private let pedal: CBPeripheral, queue: DispatchQueue, keep: BluetoothPedals
    // Only used on the queue
    private var opened: ((Result<AirCable, Error>) -> Void)?
    var isOpening: AirCable?
    private var to: CBCharacteristic?, midi: CBCharacteristic?, toLook = 0
    private var line: [(CBCharacteristic, Data)] = [], gatherer = Wireless.Gatherer()
    private let lock = NSLock()
    private var receiver: @Sendable ([UInt8]) -> Void = { _ in }, gone = false
    var isGone: Bool { get { lock.lock(); defer { lock.unlock() }; return gone } set { lock.lock(); gone = newValue; lock.unlock() } }

    init(_ p: CBPeripheral, _ queue: DispatchQueue, keep: BluetoothPedals, _ opened: @escaping (Result<AirCable, Error>) -> Void) {
        pedal = p; self.queue = queue; self.keep = keep; self.opened = opened; super.init(); p.delegate = self
    }
    deinit { keep.release(pedal) }

    func settle(_ r: Result<AirCable, Error>) { let f = opened; opened = nil; isOpening = nil; f?(r) }

    func setReceiver(_ r: @escaping @Sendable ([UInt8]) -> Void) { lock.lock(); receiver = r; lock.unlock() }

    func send(_ message: [UInt8]) throws {
        guard let parcel = Wireless.parcel(message) else { throw MIDIError.blocked }
        if isGone { throw MIDIError.gone }
        queue.async { [self] in
            switch parcel {
            case let .message(b):
                guard let to else { return }
                // One question at a time, so what is left of an older answer is no use any more.
                gatherer.reset()
                line += Wireless.pieces(b, of: pedal.maximumWriteValueLength(for: .withoutResponse)).map { (to, Data($0)) }
            case let .midi(b): if let midi { line.append((midi, Data(b))) }
            }
            work()
        }
    }
    private func work() { while !line.isEmpty, pedal.canSendWriteWithoutResponse { let (c, d) = line.removeFirst(); pedal.writeValue(d, for: c, type: .withoutResponse) } }
    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) { work() }

    // MARK: Looking for the lines to and from the pedal

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        let all = p.services ?? []; toLook = all.count
        guard error == nil, !all.isEmpty else { return settle(.failure(AirError.failed)) }
        for s in all { p.discoverCharacteristics(nil, for: s) }
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        toLook -= 1; guard toLook == 0 else { return }
        let all = (p.services ?? []).flatMap { $0.characteristics ?? [] }
        func one(_ id: String) -> CBCharacteristic? { all.first { $0.uuid == CBUUID(string: id) } }
        to = one(Wireless.toPedal); midi = one(Wireless.midi)
        guard to != nil, let from = one(Wireless.fromPedal) else { return settle(.failure(AirError.otherKind((p.services ?? []).map { String($0.uuid.uuidString.prefix(8)) }.joined(separator: ", ")))) }
        p.setNotifyValue(true, for: from)
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard c.uuid == CBUUID(string: Wireless.fromPedal) else { return }
        if error != nil || !c.isNotifying { return settle(.failure(AirError.failed)) }
        // The pedal needs a moment before the first question.
        queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in if let self { self.settle(.success(self)) } }
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard c.uuid == CBUUID(string: Wireless.fromPedal), let d = c.value else { return }
        let all = gatherer.take([UInt8](d)); if all.isEmpty { return }
        lock.lock(); let r = receiver; lock.unlock(); all.forEach(r)
    }
}
