import Foundation

/// A cable to the pedal: CoreMIDI in the app, a simulated pedal in the checks.
public protocol PedalTransport: AnyObject, Sendable {
    func send(_ message: [UInt8]) throws
    /// Complete SysEx messages, F0 to F7.
    func setReceiver(_ receiver: @escaping @Sendable ([UInt8]) -> Void)
}

public enum PedalError: Error, Hashable, Sendable {
    case silent, refused, refusedChange, closed, blocked, badData
    case otherDevice(String)
}

/// Sends one message at a time and waits for its answer. Writing works only on firmware this app knows.
public actor PedalLink {
    private struct Waiting { let id: Int, match: (Frame) -> Request.Reply, answer: CheckedContinuation<[UInt8], Error> }
    private let transport: PedalTransport
    private let timeout: Double
    private var waiting: Waiting?
    private var lastID = 0
    private var busy = false
    private var line: [CheckedContinuation<Void, Never>] = []
    private var closed = false
    private var version = ""
    /// The firmware on which writing is known to work.
    public static let writable: Set<String> = ["38", "40"]
    /// The only firmware on which the drums' own volume and tempo, your own controllers and your own models can be set.
    public static let newest = "40"

    /// `timeout` in seconds.
    public init(_ transport: PedalTransport, timeout: Double = 1.5) {
        self.transport = transport; self.timeout = timeout
    }

    public func open() {
        transport.setReceiver { [weak self] message in
            guard let bytes = SysEx.unpack(message), let frame = Frame(bytes: bytes) else { return }
            Task { [weak self] in await self?.receive(frame) }
        }
    }

    public func close() {
        closed = true
        transport.setReceiver { _ in }
        finish(.failure(PedalError.closed))
    }

    private func finish(_ result: Result<[UInt8], Error>) { let w = waiting; waiting = nil; w?.answer.resume(with: result) }

    private func receive(_ frame: Frame) {
        guard let w = waiting else { return }
        switch w.match(frame) {
        case let .data(d): finish(.success(d))
        case .refused: finish(.failure(PedalError.refused))
        case .refusedChange: finish(.failure(PedalError.refusedChange))
        case .unrelated: break
        }
    }

    private func expire(_ id: Int) { if waiting?.id == id { finish(.failure(PedalError.silent)) } }

    private func ask(_ request: Request) async throws -> [UInt8] { try await exchange(request.frame, timeout, request.match) }

    private func takeTurn() async { if busy { await withCheckedContinuation { line.append($0) } } else { busy = true } }
    private func endTurn() { if line.isEmpty { busy = false } else { line.removeFirst().resume() } }

    private func exchange(_ frame: Frame, _ timeout: Double, _ match: @escaping (Frame) -> Request.Reply) async throws -> [UInt8] {
        await takeTurn(); defer { endTurn() }
        if closed { throw PedalError.closed }
        let message = SysEx.pack(frame.bytes)
        guard Outgoing.isAllowed(message) else { throw PedalError.blocked }
        lastID += 1
        let id = lastID, wait = UInt64(timeout * 1e9)
        let timer = Task { [weak self] in
            try await Task.sleep(nanoseconds: wait)
            await self?.expire(id)
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { c in
            waiting = Waiting(id: id, match: match, answer: c)
            do { try transport.send(message) } catch { finish(.failure(error)) }
        }
    }

    /// Reading twice does no harm, so a lost answer is asked again, three times in all.
    private func askAgain(_ request: Request) async throws -> [UInt8] {
        for _ in 0..<2 {
            do { return try await ask(request) } catch { if closed || Task.isCancelled { throw error } }
        }
        return try await ask(request)
    }

    // MARK: What can be read

    /// The firmware, such as "40". Anything that is not a Tank Pro is refused, and nothing more is asked of it.
    public func firmware() async throws -> String {
        let id = fieldText(try await askAgain(.identify)[...])
        guard id.hasPrefix("TANK PRO") else { throw PedalError.otherDevice(id) }
        version = String(id.dropFirst(8).drop { $0 == "_" }.drop { $0 == "0" })
        return version
    }

    /// Makes one change. It is never repeated by itself: after a lost answer it may have arrived all the same.
    public func write(_ change: Change) async throws {
        guard PedalLink.writable.contains(version), !change.needsNewest || version == PedalLink.newest else { throw PedalError.blocked }
        _ = try await exchange(change.frame, change.patience) { f in
            guard f.command == 0, f.payload.count == 1 else { return .unrelated }
            return f.payload[0] == 0 ? .data([]) : .refusedChange
        }
    }

    /// Presses a button of the drums, the looper or a screen. Nothing comes back, so it leaves the pedal a moment.
    public func control(_ c: Control) async throws {
        guard PedalLink.writable.contains(version), Outgoing.isAllowed(c.message) else { throw PedalError.blocked }
        await takeTurn(); defer { endTurn() }
        if closed { throw PedalError.closed }
        try transport.send(c.message)
        try? await Task.sleep(nanoseconds: 20_000_000)
    }

    private func read(_ area: UInt8, _ offset: UInt32, _ size: Int, _ progress: @Sendable (Double) -> Void = { _ in }) async throws -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(size)
        while out.count < size {
            try Task.checkCancellation()
            out += try await askAgain(.read(area: area, offset: offset + UInt32(out.count), count: min(Request.largestPart, size - out.count)))
            progress(Double(out.count) / Double(size))
        }
        return out
    }

    public func presets(_ progress: @Sendable (Double) -> Void = { _ in }) async throws -> [Preset] {
        guard let p = Preset.split(try await read(4, 0, Preset.size * Preset.count, progress)) else { throw PedalError.badData }
        return p
    }

    public func preset(_ index: Int) async throws -> Preset {
        guard (0..<Preset.count).contains(index), let p = Preset(try await read(4, UInt32(index * Preset.size), Preset.size)) else { throw PedalError.badData }
        return p
    }

    /// The preset in use on the pedal.
    public func currentIndex() async throws -> Int {
        let i = Int(try await read(4, 0x2000_0000, 1)[0])
        guard i < Preset.count else { throw PedalError.badData }
        return i
    }

    /// The preset as it sounds now, with changes that are not saved yet.
    public func sounding() async throws -> Preset {
        guard let p = Preset(try await read(4, 0x1000_0000, Preset.size)) else { throw PedalError.badData }
        return p
    }

    /// The general settings; a backup keeps them too.
    public func general() async throws -> [UInt8] { try await read(4, 0x2000_0000, 0xEE) }

    /// The settings of the drums and the looper; see `Player`.
    public func play() async throws -> [UInt8] { try await read(4, 0x2000_000E, 16) }

    /// What the tuner of the pedal shows. Asked once: the next answer comes soon anyway.
    public func tuner() async throws -> (isOpen: Bool, note: UInt8, deviation: UInt8) {
        let b = try await ask(.read(area: 4, offset: 0x7010_0000, count: 6))
        return (b[3] == 1, b[4], b[5])
    }

    /// The names of the 100 drum patterns.
    public func patterns() async throws -> [String] {
        let head = try await read(6, 0, 0x328); var out: [String] = []
        guard fieldText(head[..<5]) == "drumd" else { throw PedalError.badData }
        for i in 0..<100 {
            let o = 8 + i * 8, low = UInt32(head[o]) | UInt32(head[o + 1]) << 8, high = UInt32(head[o + 2]) | UInt32(head[o + 3]) << 8
            let at = low | high << 16
            guard (0x328...0x1FF00).contains(at) else { throw PedalError.badData }
            let name = fieldText(try await read(6, at, 18)[...]), number = String(i + 1)
            out.append(name.hasPrefix(number) ? String(name.dropFirst(number.count)) : name)
        }
        return out
    }

    /// Names of your own models. A list the pedal does not give is left out.
    public func modelNames() async throws -> ModelNames {
        var out = ModelNames()
        for b in [Block.cab, .amp, .drive] {
            do { out.raw[b] = try await modelNames(b) } catch PedalError.refused { continue }
        }
        return out
    }
    public func modelNames(_ b: Block) async throws -> [UInt8] {
        switch b {
        case .cab: return try await read(5, 0x8000_0000, 1260)
        case .amp: return try await read(5, 0x9000_0000, 1260)
        default: return try await read(5, 0xA000_0000, 420)
        }
    }

    /// What is in a slot for your own models; by default all of it.
    public func model(_ s: ModelSlots, _ slot: Int, count: Int? = nil, _ progress: @Sendable (Double) -> Void = { _ in }) async throws -> [UInt8] {
        precondition((0..<ModelSlots.count).contains(slot))
        return try await read(5, UInt32(0x7000_0000 + s.start + slot * s.size), min(count ?? s.size, s.size), progress)
    }

    /// What the controllers 50 to 99 turn, three bytes each.
    public func controllers() async throws -> [UInt8] { try await read(4, UInt32(Controllers.start), Controllers.size) }
    public func controller(_ i: Int) async throws -> [UInt8] { try await read(4, UInt32(Controllers.start + i * 3), 3) }
}
