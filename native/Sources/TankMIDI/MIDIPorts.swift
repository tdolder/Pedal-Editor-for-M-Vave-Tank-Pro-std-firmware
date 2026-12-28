import CoreMIDI
import Foundation
import TankCore

public struct MIDIPortInfo: Identifiable, Equatable, Sendable {
    public let id: Int32, name: String
    /// The name fits a Tank Pro. The pedal is only sure after it has said what it is.
    public let isLikely: Bool
}

public enum MIDIError: Error, Sendable { case system(OSStatus), gone, noInput, blocked }

/// Finds the MIDI devices of this Mac, iPad or iPhone and opens a cable to one of them.
public final class MIDIPorts {
    private var client = MIDIClientRef()
    private var pedalName: String?
    /// A device was connected or disconnected. Comes on the main thread, if this was made there.
    public var onChange: () -> Void = {}

    public init() throws {
        try MIDIPorts.check(MIDIClientCreateWithBlock("Pedal Editor by Mr.Tee" as CFString, &client) { [weak self] n in
            if n.pointee.messageID == .msgSetupChanged { self?.onChange() }
        })
    }
    deinit { MIDIClientDispose(client) }

    static func check(_ s: OSStatus) throws { if s != noErr { throw MIDIError.system(s) } }

    private static func text(_ e: MIDIObjectRef, _ key: CFString) -> String {
        var v: Unmanaged<CFString>?
        return MIDIObjectGetStringProperty(e, key, &v) == noErr ? (v?.takeRetainedValue() as String? ?? "") : ""
    }
    private static func number(_ e: MIDIObjectRef, _ key: CFString) -> Int32? {
        var v: Int32 = 0
        return MIDIObjectGetIntegerProperty(e, key, &v) == noErr ? v : nil
    }
    private static func title(_ e: MIDIEndpointRef) -> String {
        [text(e, kMIDIPropertyManufacturer), text(e, kMIDIPropertyDisplayName)].filter { !$0.isEmpty }.joined(separator: " ")
    }
    private static func online(_ e: MIDIEndpointRef) -> Bool {
        guard e != 0, number(e, kMIDIPropertyOffline) != 1 else { return false }
        #if os(iOS)
        // An iPhone or iPad always shows its own network port, also without any device.
        if text(e, kMIDIPropertyDriverOwner) == "com.apple.AppleMIDIRTPDriver" || text(e, kMIDIPropertyName).hasPrefix("Network Session") { return false }
        #endif
        return true
    }
    static var outputs: [MIDIEndpointRef] { (0..<MIDIGetNumberOfDestinations()).map(MIDIGetDestination).filter(online) }
    static var inputs: [MIDIEndpointRef] { (0..<MIDIGetNumberOfSources()).map(MIDIGetSource).filter(online) }

    public func list() -> [MIDIPortInfo] {
        MIDIPorts.outputs.compactMap { e in
            guard let id = MIDIPorts.number(e, kMIDIPropertyUniqueID) else { return nil }
            let t = MIDIPorts.title(e), low = t.lowercased()
            return MIDIPortInfo(id: id, name: t, isLikely: ["tank", "usb composite", "sinco", "m-vave", "mvave"].contains { low.contains($0) })
        }
    }

    public func open(_ id: Int32) throws -> PedalTransport {
        guard let out = MIDIPorts.outputs.first(where: { MIDIPorts.number($0, kMIDIPropertyUniqueID) == id }) else { throw MIDIError.gone }
        let name = MIDIPorts.title(out), all = MIDIPorts.inputs
        guard let input = all.first(where: { MIDIPorts.title($0) == name }) ?? (all.count == 1 ? all[0] : nil) else { throw MIDIError.noInput }
        pedalName = name
        return try MIDICable(client: client, id: id, output: out, input: input, keep: self)
    }
}

/// Listening to a MIDI controller. Nothing is ever sent to it.
extension MIDIPorts {
    /// The devices that can work the editor: all but the pedal itself.
    public func controllers() -> [String] {
        var out: [String] = []
        for e in MIDIPorts.inputs {
            let t = MIDIPorts.title(e)
            if !t.isEmpty, t != pedalName, !MIDIPorts.text(e, kMIDIPropertyDisplayName).hasPrefix("USB Composite Device"), !out.contains(t) { out.append(t) }
        }
        return out
    }

    /// Listens until the result is released. `hear` gets notes, controllers and program changes, on the main thread and in order.
    public func listen(to name: String, _ hear: @escaping ([UInt8]) -> Void) throws -> MIDIListener {
        guard controllers().contains(name), let e = MIDIPorts.inputs.first(where: { MIDIPorts.title($0) == name }) else { throw MIDIError.gone }
        return try MIDIListener(client: client, input: e, keep: self, hear)
    }
}

public final class MIDIListener {
    private let keep: MIDIPorts, input: MIDIEndpointRef, hear: ([UInt8]) -> Void
    private var port = MIDIPortRef(), messages = ChannelMessages()   // the messages are only used on the MIDI thread

    init(client: MIDIClientRef, input: MIDIEndpointRef, keep: MIDIPorts, _ hear: @escaping ([UInt8]) -> Void) throws {
        self.keep = keep; self.input = input; self.hear = hear
        try MIDIPorts.check(MIDIInputPortCreateWithBlock(client, "controller" as CFString, &port) { [weak self] list, _ in self?.take(list) })
        try MIDIPorts.check(MIDIPortConnectSource(port, input, nil))
    }
    deinit { MIDIPortDispose(port) }

    private func take(_ list: UnsafePointer<MIDIPacketList>) {
        var all: [[UInt8]] = []
        MIDICable.packets(list) { all += messages.take($0) }
        if all.isEmpty { return }
        DispatchQueue.main.async { [weak self] in for m in all { self?.hear(m) } }
    }
}

/// The connection with one device. It passes on complete SysEx messages and sends only what Outgoing allows.
final class MIDICable: PedalTransport, @unchecked Sendable {
    private let id: Int32, output: MIDIEndpointRef, keep: MIDIPorts
    private var inPort = MIDIPortRef(), outPort = MIDIPortRef()
    private let lock = NSLock()
    private var receiver: @Sendable ([UInt8]) -> Void = { _ in }
    private var partial: [UInt8] = []   // only used on the MIDI thread

    init(client: MIDIClientRef, id: Int32, output: MIDIEndpointRef, input: MIDIEndpointRef, keep: MIDIPorts) throws {
        self.id = id; self.output = output; self.keep = keep
        try MIDIPorts.check(MIDIOutputPortCreate(client, "out" as CFString, &outPort))
        try MIDIPorts.check(MIDIInputPortCreateWithBlock(client, "in" as CFString, &inPort) { [weak self] list, _ in self?.take(list) })
        try MIDIPorts.check(MIDIPortConnectSource(inPort, input, nil))
    }
    deinit { MIDIPortDispose(inPort); MIDIPortDispose(outPort) }

    func setReceiver(_ r: @escaping @Sendable ([UInt8]) -> Void) { lock.lock(); receiver = r; lock.unlock() }

    static func packets(_ list: UnsafePointer<MIDIPacketList>, _ use: (UnsafeRawBufferPointer) -> Void) {
        let dataAt = MemoryLayout<MIDIPacket>.offset(of: \.data)!, lengthAt = MemoryLayout<MIDIPacket>.offset(of: \.length)!
        var packet = UnsafeRawPointer(list).advanced(by: MemoryLayout<MIDIPacketList>.offset(of: \.packet)!).assumingMemoryBound(to: MIDIPacket.self)
        for _ in 0..<list.pointee.numPackets {
            let raw = UnsafeRawPointer(packet), length = Int(raw.loadUnaligned(fromByteOffset: lengthAt, as: UInt16.self))
            use(UnsafeRawBufferPointer(start: raw + dataAt, count: length))
            packet = UnsafePointer(MIDIPacketNext(packet))
        }
    }

    private func take(_ list: UnsafePointer<MIDIPacketList>) { MIDICable.packets(list) { for b in $0 where b < 0xF8 { take(b) } } }

    private func take(_ b: UInt8) {
        if b == 0xF0 { partial = [b]; return }
        if partial.isEmpty { return }
        if b < 0x80, partial.count < 100_000 { partial.append(b); return }
        let message = partial + [b]; partial = []
        if b == 0xF7 { lock.lock(); let r = receiver; lock.unlock(); r(message) }
    }

    func send(_ message: [UInt8]) throws {
        // Checked here once more, at the very last moment, against the list of what this app may send.
        guard Outgoing.isAllowed(message) else { throw MIDIError.blocked }
        guard MIDIPorts.outputs.contains(output) else { throw MIDIError.gone }
        let size = message.count + 256, raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: MIDIPacketList.self, capacity: 1)
        var packet: UnsafeMutablePointer<MIDIPacket>? = MIDIPacketListInit(list)
        packet = message.withUnsafeBufferPointer { MIDIPacketListAdd(list, size, packet!, 0, message.count, $0.baseAddress!) }
        guard packet != nil else { throw MIDIError.blocked }
        try MIDIPorts.check(MIDISend(outPort, output, list))
    }
}
