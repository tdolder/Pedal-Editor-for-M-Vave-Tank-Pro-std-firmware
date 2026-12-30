import Foundation

/// Drums, looper and tuner of the pedal. It follows editor 0.25. Whether something is playing right now cannot be read.
/// Without a pedal the settings only change on screen.
@MainActor public final class Player {
    public enum Page: Equatable, Sendable { case drums, looper, tuner }
    /// `note` counts from A = 0 and is nil while no string sounds. `offset` runs from -128 to 127; the pedal calls 6 steps in tune.
    public struct Tuner: Equatable, Sendable {
        public let note: Int?, offset: Int, isOpen: Bool
        public init(note: Int?, offset: Int, isOpen: Bool = true) { self.note = note; self.offset = offset; self.isOpen = isOpen }
        public static let notes = ["A", "A♯", "B", "C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯"]
        public var isInTune: Bool { note != nil && abs(offset) <= 6 }
    }
    /// Places in the 16 bytes of settings.
    private enum At { static let loopLevel = 0, place = 2, auto = 3, recordLevel = 4, loopDrums = 5, volume = 8, tempo = 10, pattern = 14, sync = 15 }
    enum Step { case control(Control), setting(Change) }

    public private(set) var settings: [UInt8]
    /// Empty until they are read, when the drums are opened for the first time.
    public private(set) var patterns: [String] = []
    public private(set) var page: Page?
    public private(set) var tuner: Tuner? { didSet { if tuner != oldValue { onTuner(tuner) } } }
    /// Apart from `Editor.onChange`, because it comes many times a second.
    public var onTuner: (Tuner?) -> Void = { _ in }

    weak var editor: Editor?
    private let link: PedalLink?
    private var queue: [Step] = [], pump: Task<Void, Never>?
    private var touched = Date.distantPast, tunerOpened = Date.distantPast
    private var screen: UInt8?, measuring: Task<Void, Never>?, naming = false

    init(_ general: [UInt8], _ link: PedalLink?) {
        self.link = link
        settings = general.count >= 0x1E ? Array(general[0x0E..<0x1E]) : [50, 0, 1, 0, 100, 0, 0, 0, 50, 0, 120, 0, 0, 0, 0, 1]
    }

    // MARK: Settings

    public var pattern: Int { Int(settings[At.pattern]) }
    public var drumVolume: Int { Int(settings[At.volume]) }
    /// With sync the drums and the preset share one tempo.
    public var isSynced: Bool { settings[At.sync] != 0 }
    public var drumTempo: Int { isSynced ? editor?.now.tempo ?? ownTempo : ownTempo }
    private var ownTempo: Int { Int(settings[At.tempo]) | Int(settings[At.tempo + 1]) << 8 }
    public var loopLevel: Int { Int(settings[At.loopLevel]) }
    public var recordLevel: Int { Int(settings[At.recordLevel]) }
    /// The looper stands at the end of the chain instead of at the start.
    public var isAtEnd: Bool { settings[At.place] != 0 }
    /// 0 off, then 1 high, 2 middle, 3 low.
    public var autoRecord: Int { Int(settings[At.auto]) }
    /// 0 off, 1 the drums play on when the loop pauses, 2 they stop too.
    public var loopDrums: Int { Int(settings[At.loopDrums]) }

    public func patternName(_ i: Int, _ t: Texts) -> String { patterns.indices.contains(i) && !patterns[i].isEmpty ? patterns[i] : t("drums.n", i + 1) }

    // MARK: Drums

    public func startDrums() { press(.on(12, true)) }
    public func stopDrums() { press(.on(12, false)) }
    public func setPattern(_ i: Int) { let v = UInt8((i % 100 + 100) % 100); send(Control(11, v)) { $0[At.pattern] = v } }
    public func setSynced(_ on: Bool) { send(.on(13, on)) { $0[At.sync] = on ? 1 : 0 } }
    public func setDrumVolume(_ v: Int) { let v = min(100, max(0, v)); setting(.drumVolume(v)) { $0[At.volume] = UInt8(v) } }
    public func setDrumTempo(_ v: Int, more: Bool = false) {
        if isSynced { editor?.setTempo(v, more: more); return }
        let v = min(240, max(40, v)); setting(.drumTempo(v)) { $0[At.tempo] = UInt8(v); $0[At.tempo + 1] = 0 }
    }

    // MARK: Looper

    /// Record, then play, then add a layer.
    public func record() { press(.on(15, true)) }
    public func stopLoop() { press(.on(16, true)) }
    /// Cannot be undone, so the screen asks first.
    public func clearLoop() { press(.on(17, true)) }
    public func setLoopLevel(_ v: Int) { level(18, At.loopLevel, v) }
    public func setRecordLevel(_ v: Int) { level(19, At.recordLevel, v) }
    public func setAtEnd(_ on: Bool) { send(.on(22, on)) { $0[At.place] = on ? 1 : 0 } }
    public func setAutoRecord(_ n: Int) { guard (0...3).contains(n) else { return }; send(Control(20, [0, 96, 64, 32][n])) { $0[At.auto] = UInt8(n) } }
    public func setLoopDrums(_ n: Int) {
        guard (0...2).contains(n) else { return }
        send(n == 0 ? .on(loopDrums == 2 ? 24 : 23, false) : .on(n == 1 ? 23 : 24, true)) { $0[At.loopDrums] = UInt8(n) }
    }
    /// The pedal counts these levels to 127 and shows them as a percentage.
    private func level(_ number: UInt8, _ at: Int, _ v: Int) { let c = (min(100, max(0, v)) * 127 + 99) / 100; send(Control(number, UInt8(c))) { $0[at] = UInt8(c * 100 / 127) } }

    // MARK: The screen of the pedal

    /// Opens the page of the drums or the looper on the pedal. It closes again when you leave that page here.
    public func showOnPedal() { guard page == .drums || page == .looper else { return }; let n: UInt8 = page == .drums ? 40 : 41; if press(.on(n, true)) { screen = n } }
    public func openTuner() { if press(.on(42, true)) { tunerOpened = Date() } }

    /// The page you look at here; nil for any other.
    public func show(_ p: Page?) {
        if p == page { return }
        // What this app opened on the pedal always closes again, also while something else is going on.
        if let n = screen { screen = nil; put(.control(.on(n, false))) }
        if page == .tuner { measuring?.cancel(); measuring = nil; if tuner != nil { put(.control(.on(42, false))) }; tuner = nil }
        page = p
        guard let link, let editor else { return }
        switch p {
        case .tuner:
            guard editor.canWrite else { return }
            tuner = Tuner(note: nil, offset: 0); tunerOpened = Date(); put(.control(.on(42, true)))
            measuring = Task { [weak self] in await self?.measure(link) }
        case .drums, .looper:
            Task { try? await read() }
            if p == .drums { Task { await readPatterns(link) } }
        case nil: break
        }
    }

    /// Closes what is open on the pedal and waits until that has been sent.
    public func finish() async { show(nil); await flush() }

    private func measure(_ link: PedalLink) async {
        var missed = 0
        while !Task.isCancelled {
            do {
                let b = try await link.tuner(); missed = 0
                if Task.isCancelled { return }
                tuner = Tuner(note: b.isOpen && b.note < 12 ? Int(b.note) : nil, offset: Int(b.deviation) - 128, isOpen: b.isOpen || Date().timeIntervalSince(tunerOpened) < 1.5)
            } catch { missed += 1; if missed > 4 { return } }
            try? await Task.sleep(nanoseconds: 60_000_000)
        }
    }

    // MARK: To and from the pedal

    @discardableResult private func press(_ c: Control) -> Bool {
        guard send(c, { _ in }) else { return false }
        if link == nil { editor?.say { $0("play.demo") } }
        return true
    }

    @discardableResult private func send(_ c: Control, _ change: (inout [UInt8]) -> Void) -> Bool {
        guard let editor, !editor.isLocked else { return false }
        if !editor.canWrite { let f = editor.firmware; editor.say { $0("fw.readonly", f) }; return false }
        change(&settings); touched = Date(); put(.control(c)); editor.onChange(); return true
    }

    private func setting(_ s: Change, _ change: (inout [UInt8]) -> Void) {
        guard let editor, !editor.isLocked else { return }
        if link != nil, editor.firmware != PedalLink.newest { return editor.say { $0("drums.fw") } }
        change(&settings); touched = Date(); put(.setting(s)); editor.onChange()
    }

    /// Of a dial or a choice only the last position counts, but every press of a button does.
    func put(_ s: Step) {
        guard let link else { return }
        func kind(_ s: Step) -> Int? {
            switch s {
            case let .control(c): return [12, 15, 16, 17, 40, 41, 42].contains(c.number) ? nil : Int(c.number)
            case .setting(.drumVolume): return 200
            case let .setting(.general(o, _)): return 300 + o
            case .setting: return 201
            }
        }
        if let k = kind(s), let i = queue.firstIndex(where: { kind($0) == k }) { queue[i] = s } else { queue.append(s) }
        if pump != nil { return }
        pump = Task {
            while !queue.isEmpty {
                do {
                    switch queue.removeFirst() {
                    case let .control(c): try await link.control(c)
                    case let .setting(s): try await link.write(s)
                    }
                } catch { queue = []; if error as? PedalError != .closed { let m = describe(error); editor?.say { $0("change.lost", m($0)) } } }
            }
            pump = nil
        }
    }
    var isSending: Bool { !queue.isEmpty || pump != nil }
    public func flush() async { while let p = pump { await p.value } }

    private func read() async throws {
        guard let link else { return }
        let at = touched, b = try await link.play()
        // The pedal may need a moment to report your own change.
        if at != touched || Date().timeIntervalSince(at) < 1 || b == settings { return }
        settings = b; editor?.onChange()
    }

    /// Looks once for changes made on the pedal itself, while the drums or the looper are on screen.
    public func poll() async throws {
        guard page == .drums || page == .looper, let editor, !editor.isLocked, !editor.isTurning, queue.isEmpty, pump == nil else { return }
        try await read()
    }

    /// If the pedal did not pass a new tempo of the preset on to synced drums, this does.
    func follow(_ bpm: Int, _ isStill: () -> Bool) async {
        guard link != nil, editor?.firmware == PedalLink.newest else { return }
        try? await read()
        if isSynced, isStill(), ownTempo != bpm { setting(.drumTempo(bpm)) { $0[At.tempo] = UInt8(bpm); $0[At.tempo + 1] = 0 } }
    }

    private func readPatterns(_ link: PedalLink) async {
        if naming || !patterns.isEmpty { return }
        naming = true; defer { naming = false }
        do { patterns = try await link.patterns(); editor?.onChange() }
        catch { if error as? PedalError != .closed { editor?.say { $0("drums.noNames") } } }
    }
}
