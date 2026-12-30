import Foundation

/// A text to show, made when it is shown, so that it follows the language.
public typealias Message = @Sendable (Texts) -> String

public struct EditorError: Error { let message: Message; public init(_ m: @escaping Message) { message = m } }

public func describe(_ error: Error) -> Message {
    if let e = error as? EditorError { return e.message }
    let keys: [PedalError: String] = [.silent: "err.silent", .refused: "err.refuseRead", .refusedChange: "err.refuseWrite", .closed: "err.closed", .blocked: "err.blocked", .badData: "trial.badData"]
    if let p = error as? PedalError {
        if case let .otherDevice(n) = p { return { $0("link.other", n) } }
        let k = keys[p]!; return { $0(k) }
    }
    let t = error.localizedDescription
    return { _ in t }
}

/// The preset you work on: changing, undoing, comparing, saving and switching. It follows editor 0.25 step by step.
/// Without a pedal (sample data) the same things happen in memory only.
@MainActor public final class Editor {
    /// Another version of the preset, with the pedals that were visible.
    public struct Version: Equatable, Sendable { public let index: Int, bytes: [UInt8]; let view: Int? }
    public struct Job: Equatable, Sendable { public let label: String; public var fraction: Double }

    public internal(set) var saved: [Preset]
    public internal(set) var names: ModelNames
    public let firmware: String
    /// The preset on screen and, when connected, the one the pedal is on. They only differ on unknown firmware, where the pedal is not switched.
    public internal(set) var index: Int
    public internal(set) var pedalIndex: Int?
    /// How the preset is now, with everything that is not saved.
    public private(set) var now: Preset
    /// Your own version, while you listen to the saved one.
    public private(set) var compared: Version?
    /// The preset you want to go to while there are unsaved changes.
    public private(set) var next: Int?
    public private(set) var job: Job?
    public private(set) var message: Message = { _ in "" } { didSet { messages += 1 } }
    /// Counts the messages, so the screen knows when there is a new one.
    public private(set) var messages = 0
    public private(set) var visibility: Visibility
    /// What was in the slots before the last time something was stored; `undoSlots` puts it back.
    public internal(set) var before: [Slot] = []
    /// What the controllers 50 to 99 of the pedal turn; see `Controllers`.
    public internal(set) var controllers: [UInt8]
    /// Presets were stored without a pedal, in an opened backup, so they would be lost by connecting.
    public private(set) var isKeptHereOnly = false
    /// While a dial is held, reading the pedal waits.
    public var isTurning = false

    public var onChange: () -> Void = {}
    /// Writes a backup and must not return before it is safe. Saving stops when it fails.
    public var writeBackup: (_ name: String, _ data: Data) throws -> Void = { _, _ in throw EditorError { $0("err.blocked") } }
    public var keepVisibility: (String) -> Void = { _ in }

    /// Drums, looper and tuner.
    public let player: Player

    let link: PedalLink?
    /// Sample data, or a backup that was opened without a pedal.
    let isSample: Bool
    var general: [UInt8]
    /// Your own changes to them.
    var generalChanges = 0, generalChanged = Date.distantPast
    private var current: [UInt8]            // the edit buffer of the pedal
    private var later: [Int: UInt8] = [:]   // changes the pedal only takes when saving, such as the name
    private var history: [Version] = []
    private var view: Int?, met = 0, tempoTurned = false
    var backedUp = false
    private var pending: [(offset: Int, bytes: [UInt8])] = [], pump: Task<Void, Never>?
    private var revision = 0, touched = Date.distantPast, taps: [Date] = [], follow: Task<Void, Never>?
    private let catalog = Catalog.standard
    private typealias At = Preset.At

    /// `sounding` is the preset as the pedal has it now; without a pedal, leave out `link`.
    public init(saved: [Preset], names: ModelNames = ModelNames(), general: [UInt8] = [], firmware: String = "", index: Int = 0, sounding: Preset? = nil, link: PedalLink? = nil, visibility: Visibility = Visibility(kept: nil), isSample: Bool = true) {
        self.saved = saved; self.names = names; self.general = general; self.firmware = firmware; self.index = index; self.link = link; self.visibility = visibility; self.isSample = isSample && link == nil; controllers = Controllers.inside(general)
        now = sounding ?? saved[index]; current = now.bytes; pedalIndex = link == nil ? nil : index; met = Editor.bits(now)
        player = Player(general, link); player.editor = self
    }

    // MARK: State

    public var isLocked: Bool { job != nil }
    /// The pedal takes changes, or there is no pedal.
    public var canWrite: Bool { link == nil || PedalLink.writable.contains(firmware) }
    public var isChanged: Bool { compared == nil && differs(shown, saved[index].bytes) }
    public var canUndo: Bool { !history.isEmpty && compared == nil }
    /// What would be lost now, to put back after a broken connection.
    public var unsaved: Version? { compared ?? (isChanged ? Version(index: index, bytes: shown, view: view) : nil) }
    public func preset(_ i: Int) -> Preset { i == index ? now : saved[i] }

    var shown: [UInt8] { var b = current; for (o, x) in later { b[o] = x }; return b }
    static func bits(_ p: Preset) -> Int { Block.allCases.reduce(0) { p.isOn($1) ? $0 | 1 << $1.rawValue : $0 } }
    static func word(_ v: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8)] }
    func say(_ m: @escaping Message) { message = m; onChange() }
    private func refresh() { now = Preset(shown)!; met |= Editor.bits(now); onChange() }

    /// Only fields you can see count as a change.
    private func differs(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        for o in 0..<At.tail where a[o] != b[o] {
            if o < At.values || o >= At.expression { if (0x18..<At.order).contains(o) { continue }; return true }
            let m = Block(rawValue: (o - At.values) / 24)!, k = (o - At.values) % 24 / 2
            if k < catalog.settings(m, model: Int(a[At.type + m.rawValue])).count { return true }
        }
        return false
    }

    // MARK: Pedals on the board

    var inView: Int {
        let own = (compared == nil ? view : nil) ?? visibility.bits(index, name: saved[index].name) ?? Editor.bits(saved[index]), all = own | Editor.bits(now) | met
        return all == 0 ? 1 << Block.amp.rawValue : all
    }
    public var visible: [Block] { let v = inView; return now.order.filter { v >> $0.rawValue & 1 == 1 } }
    private func setView(_ m: Int) {
        if view != nil { view = m } else { visibility.set(index, name: saved[index].name, bits: m); if link != nil { keepVisibility(visibility.text) } }
        onChange()
    }

    public func reveal(_ b: Block) {
        if compared != nil { return say { $0("cmp.first") } }
        setView(inView | 1 << b.rawValue); say { $0("show.done", $0("block." + b.code)) }
    }

    /// Takes a pedal off the board. A pedal that is on goes off first, so nothing sounds that you do not see.
    public func hide(_ b: Block) {
        if compared != nil { return say { $0("cmp.first") } }
        let left = inView & ~(1 << b.rawValue); if left == 0 { return say { $0("view.last") } }
        let was = now.isOn(b), i = index
        if was, !change([(At.on + b.rawValue, [0])]) { return }
        met &= ~(1 << b.rawValue); setView(left)
        say { was ? $0("hide.off", $0("block." + b.code)) : $0("hide.done", $0("block." + b.code), Preset.label(i)) }
    }

    // MARK: Changing

    private func isLive(_ o: Int) -> Bool { (At.volume..<At.tempo).contains(o) || (At.order..<At.expression).contains(o) }

    func allowed() -> Bool {
        if isLocked { return false }
        if compared != nil { say { $0("cmp.first") }; return false }
        if !canWrite { let f = firmware; say { $0("fw.readonly", f) }; return false }
        if !now.isKnownFormat { say { $0("preset.locked") }; return false }
        return true
    }

    func remember() { history.append(Version(index: index, bytes: shown, view: view)); if history.count > 100 { history.removeFirst() } }
    private func queue(_ o: Int, _ d: [UInt8]) { if let i = pending.firstIndex(where: { $0.offset == o }) { pending[i].bytes = d } else { pending.append((o, d)) } }

    /// `more` means that this belongs to the change before it, as while turning a dial; then one undo takes back all of it.
    @discardableResult func change(_ parts: [(Int, [UInt8])], more: Bool = false) -> Bool {
        guard allowed() else { return false }
        if !more { remember() }
        for (o, d) in parts {
            if isLive(o) { current.replaceSubrange(o..<(o + d.count), with: d); queue(o, d) }
            else { for (k, x) in d.enumerated() { later[o + k] = x }; if o == At.tempo { queue(o, d) } }
        }
        if tempoTurned, parts.contains(where: { (At.on..<At.expression).contains($0.0) }) { followSoon() }
        revision += 1; touched = Date(); refresh(); startPump(); return true
    }

    public func setVolume(_ v: Int, more: Bool = false) { change([(At.volume, Editor.word(min(100, max(0, v))))], more: more) }

    public func setValue(_ b: Block, _ k: Int, _ v: Int, more: Bool = false) {
        let list = catalog.settings(b, model: now.model(b)); guard list.indices.contains(k) else { return }
        if list[k].name == "S-Bpm" { tempoTurned = false }
        change([(At.value(b, k), Editor.word(min(list[k].high, max(list[k].low, v))))], more: more)
    }

    public func toggle(_ b: Block) { let v = inView; if change([(At.on + b.rawValue, [now.isOn(b) ? 0 : 1])]) { setView(v | 1 << b.rawValue) } }

    /// At most sixteen plain characters.
    public func setName(_ s: String, more: Bool = false) {
        let n = Array(s.utf8.filter { (32..<127).contains($0) }.prefix(16))
        if n == Array(shown[..<17].prefix { $0 != 0 }) { return }
        change([(0, n + [UInt8](repeating: 0, count: 17 - n.count))], more: more)
    }

    public func setDefaults(_ b: Block) {
        let list = catalog.settings(b, model: now.model(b)), bpm = now.tempo; if list.isEmpty { return }
        if change(list.enumerated().map { (At.value(b, $0), Editor.word($1.name == "S-Bpm" ? bpm : $1.normal)) }) { say { $0("defaults.done", $0("block." + b.code)) } }
    }

    /// Puts a block in the place of another one.
    public func move(_ b: Block, to other: Block) {
        guard b != other, let from = now.order.firstIndex(of: b), let to = now.order.firstIndex(of: other) else { return }
        var o = now.order; o.remove(at: from); o.insert(b, at: to); change([(At.order, o.map { UInt8($0.rawValue) })])
    }
    /// Puts a pedal between two others: `slot` counts the visible pedals before the new place.
    public func move(_ b: Block, toSlot slot: Int) {
        let l = visible; guard let i = l.firstIndex(of: b), (0...l.count).contains(slot) else { return }
        move(b, to: l[slot > i ? slot - 1 : slot])
    }
    /// To the other side of the next visible pedal; -1 is towards the input.
    public func move(_ b: Block, by step: Int) {
        let l = visible; guard let i = l.firstIndex(of: b), l.indices.contains(i + step) else { return }
        move(b, to: l[i + step])
    }

    public func setModel(_ b: Block, _ t: Int) async {
        guard allowed(), now.model(b) != t, (0..<catalog.count(b)).contains(t) else { return }
        remember()
        if link == nil {
            let bpm = now.tempo
            change([(At.type + b.rawValue, [UInt8(t)])] + catalog.settings(b, model: t).enumerated().map { (At.value(b, $0), Editor.word($1.name == "S-Bpm" ? bpm : $1.normal)) }, more: true); return
        }
        await run("job.model") { [self] _ in
            try await write(At.type + b.rawValue, [UInt8(t)])
            for _ in 0..<6 { try await pause(0.12); try await resync(); if now.model(b) == t { break } }
            guard now.model(b) == t else { throw EditorError { $0("model.refused") } }
            let n = names; say { $0("model.now", $0("block." + b.code), Catalog.standard.modelName(b, model: t, names: n, $0)) }
        }
    }

    /// The pedal opens the page of whatever is written. Writing a value it already has changes nothing in the sound.
    public func showOnPedal(_ b: Block) {
        guard link != nil, !isLocked, now.isKnownFormat, canWrite else { return }
        let l = catalog.settings(b, model: now.model(b)), k = l.firstIndex { !["Time", "Speed", "Rate", "Sync", "S-Bpm"].contains($0.name) } ?? 0
        let o = l.isEmpty ? At.on + b.rawValue : At.value(b, k)
        if !pending.contains(where: { $0.offset == o }) { queue(o, Array(current[o..<(o + (l.isEmpty ? 1 : 2))])) }
        startPump()
    }

    // MARK: Tempo

    /// Only the tempo of the preset goes out while you turn, or the screen of the pedal jumps between pages. Effects in time follow after that.
    @discardableResult public func setTempo(_ v: Int, more: Bool = false) -> Bool {
        guard change([(At.tempo, Editor.word(min(240, max(40, v))))], more: more) else { return false }
        tempoTurned = true; followSoon(); return true
    }

    public func tap(at time: Date = Date()) {
        if let last = taps.last, time.timeIntervalSince(last) > 2 { taps = [] }
        taps = (taps + [time]).suffix(6)
        guard taps.count > 1, let first = taps.first else { return say { $0("tap.more") } }
        let v = Int((60 * Double(taps.count - 1) / max(0.01, time.timeIntervalSince(first))).rounded())
        if setTempo(v, more: taps.count > 2) { let t = now.tempo; say { $0("tempo.now", t) } }
    }

    func beat(_ b: Block) -> Int? { catalog.settings(b, model: now.model(b)).firstIndex { $0.name == "S-Bpm" } }
    private func isSynced(_ b: Block) -> Bool {
        guard beat(b) != nil, now.isOn(b), let k = catalog.settings(b, model: now.model(b)).firstIndex(where: { $0.name == "Sync" }) else { return false }
        return now.value(b, k) != 0
    }

    private func followSoon() {
        follow?.cancel()
        let tapping = taps.last.map { Date().timeIntervalSince($0) < 1.7 } ?? false
        follow = Task { [weak self] in
            try? await Task.sleep(nanoseconds: tapping ? 1_700_000_000 : 500_000_000)
            if !Task.isCancelled { await self?.followTempo() }
        }
    }

    private func followTempo() async {
        guard tempoTurned, compared == nil else { return }
        if isTurning || isLocked || pump != nil || !pending.isEmpty { return followSoon() }
        let rev = revision, i = index
        if let link {
            guard let b = try? await link.sounding().bytes, i == index, tempoTurned, compared == nil else { return }
            if rev != revision || isTurning || isLocked { return followSoon() }
            settle(b); current = b; refresh()
        }
        let bpm = now.tempo, parts = Block.allCases.filter { isSynced($0) && now.value($0, beat($0)!) != bpm }.map { (At.value($0, beat($0)!), Editor.word(bpm)) }
        // The tempo goes last, so the pedal ends on its home page.
        if !parts.isEmpty, change(parts, more: true) { queue(At.tempo, Editor.word(bpm)); startPump() }
        await player.follow(bpm) { [self] in tempoTurned && !isTurning && now.tempo == bpm }
    }

    /// The pedal has taken over the tempo, so it no longer waits for saving.
    private func settle(_ b: [UInt8]) {
        guard let lo = later[At.tempo], lo == b[At.tempo], later[At.tempo + 1] ?? b[At.tempo + 1] == b[At.tempo + 1] else { return }
        current.replaceSubrange(At.tempo..<(At.tempo + 2), with: b[At.tempo..<(At.tempo + 2)]); later[At.tempo] = nil; later[At.tempo + 1] = nil
    }

    // MARK: To the pedal

    private func write(_ o: Int, _ d: [UInt8]) async throws {
        guard let link else { return }
        // If the pedal does not take the tempo now, saving still does.
        do { try await link.write(.edit(offset: o, bytes: d)) } catch { if o != At.tempo || error as? PedalError == .closed { throw error } }
    }
    private func resync() async throws {
        guard let link else { return }
        let b = try await link.sounding().bytes
        current = b; settle(b); revision += 1; refresh()
    }
    func pause(_ s: Double) async throws { try await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    /// Changes go out one by one; of each dial only the last position counts.
    private func startPump() {
        if link == nil { pending = []; return }
        if pump != nil || pending.isEmpty { return }
        pump = Task {
            while !pending.isEmpty {
                let p = pending.removeFirst()
                do { try await write(p.offset, p.bytes) } catch { pending = []; let m = describe(error); say { $0("change.lost", m($0)) } }
            }
            pump = nil
        }
    }
    /// Waits until everything has reached the pedal.
    public func flush() async { startPump(); while let p = pump { await p.value } }

    @discardableResult func run(_ label: String, _ values: [String] = [], _ work: (_ step: (Double) -> Void) async throws -> Void) async -> Bool {
        if isLocked { return false }
        job = Job(label: label, fraction: 0); jobValues = values; onChange()
        defer { job = nil; onChange() }
        await flush()
        do { try await work { [self] f in job?.fraction = f; onChange() }; return true }
        catch { say(describe(error)); try? await resync(); return false }
    }
    /// While something runs that has several parts.
    func relabel(_ label: String) { job.map { job = Job(label: label, fraction: $0.fraction) }; onChange() }
    func advance(_ f: Double) { if f > job?.fraction ?? 1 { job?.fraction = f; onChange() } }
    private var jobValues: [String] = []
    public func jobText(_ t: Texts) -> String { job.map { t($0.label, jobValues.first ?? "") } ?? "" }

    /// Puts a complete version in the editor and on the pedal, without saving.
    func apply(_ target: [UInt8], view new: Int?) async throws {
        later = [:]
        for o in 0..<At.tail where !isLive(o) && target[o] != current[o] { later[o] = target[o] }
        func missing() -> (types: [(Int, [UInt8])], rest: [(Int, [UInt8])]) {
            var types: [(Int, [UInt8])] = [], rest: [(Int, [UInt8])] = []
            func compare(_ o: Int, _ n: Int) { if current[o..<(o + n)] != target[o..<(o + n)] { rest.append((o, Array(target[o..<(o + n)]))) } }
            for b in Block.allCases {
                let t = At.type + b.rawValue
                if current[t] != target[t], Int(target[t]) < catalog.count(b) { types.append((t, [target[t]])) }
                compare(At.on + b.rawValue, 1)
            }
            for o in stride(from: At.values, to: At.expression, by: 2) { compare(o, 2) }
            compare(At.order, 10); compare(At.volume, 2); compare(At.tempo, 2)
            return (types, rest)
        }
        if link != nil {
            // A new model sets its own values, so first the models and then the rest, until it matches.
            for _ in 0..<4 {
                let (types, rest) = missing(); if types.isEmpty && rest.isEmpty { break }
                for (o, d) in types.isEmpty ? rest : types { try await write(o, d) }
                if !types.isEmpty { try await pause(0.15) }
                try await resync()
            }
        } else { let m = missing(); for (o, d) in m.types + m.rest { current.replaceSubrange(o..<(o + d.count), with: d) } }
        view = new; met = 0; revision += 1; refresh(); tempoTurned = compared == nil && now.tempo != saved[index].tempo
        // If this turns a hidden block on again, it joins the choice again.
        if compared == nil, let own = view ?? visibility.bits(index, name: saved[index].name), Editor.bits(now) & ~own != 0 { setView(own | Editor.bits(now)) }
    }

    // MARK: Undo, compare, discard

    public func undo() async {
        guard !isLocked else { return }
        guard compared == nil, let t = history.popLast() else { return say { $0("undo.none") } }
        await run("undo") { [self] _ in try await apply(t.bytes, view: t.view); say { $0("undo.done") } }
    }

    public func discard() async {
        guard allowed() else { return }
        guard isChanged else { return say { $0("discard.none") } }
        remember()
        await run("job.saved") { [self] _ in try await apply(saved[index].bytes, view: nil); say { $0("discard.done") } }
    }

    /// Switches between your version and the saved one.
    public func compare() async {
        if isLocked { return }
        if let t = compared { await run("job.mine") { [self] _ in try await apply(t.bytes, view: t.view); compared = nil; say { $0("cmp.mine") } }; return }
        guard canWrite, isChanged else { return say { $0("cmp.none") } }
        let mine = Version(index: index, bytes: shown, view: view)
        await run("job.saved") { [self] _ in compared = mine; try await apply(saved[index].bytes, view: nil); say { $0("cmp.saved") } }
    }

    // MARK: Switching and saving

    func load(_ i: Int) async throws {
        index = i; later = [:]; history = []; compared = nil; next = nil; view = nil; met = 0; tempoTurned = false; pending = []; follow?.cancel()
        if let link, canWrite {
            pedalIndex = i; current = saved[i].bytes; refresh()
            try await link.write(.select(i)); try await pause(0.08); try await resync()
        } else { current = i == pedalIndex ? try await link?.sounding().bytes ?? saved[i].bytes : saved[i].bytes }
        met = 0; revision += 1; refresh()
    }

    /// Starts again from what the pedal has, after reading all of it.
    func take(_ i: Int, _ b: [UInt8]) async throws {
        index = i; pedalIndex = i; later = [:]; history = []; compared = nil; next = nil; view = nil; tempoTurned = false; pending = []; follow?.cancel()
        current = b; met = 0; revision += 1; refresh()
    }

    /// With unsaved changes this only sets `next`; `saveAndGo`, `dropAndGo` or `stay` decides.
    public func go(_ i: Int) async {
        guard !isLocked, i != index, saved.indices.contains(i) else { return }
        if compared != nil || isChanged { next = i; onChange(); return }
        await run("job.go", [Preset.label(i)]) { [self] _ in try await load(i) }
    }
    /// Without that question, as with the footswitches of the pedal itself.
    func goAtOnce(_ i: Int) async {
        guard !isLocked, saved.indices.contains(i), i != index || compared != nil else { return }
        let lost = compared != nil || isChanged
        if await run("job.go", [Preset.label(i)], { [self] _ in try await load(i) }) { say { $0("moved", Preset.label(i)) + (lost ? " " + $0("moved.lost") : "") } }
    }
    public func stay() { next = nil; onChange() }
    public func dropAndGo() async { guard !isLocked, let n = next else { return }; next = nil; await run("job.preset") { [self] _ in try await load(n) } }
    public func saveAndGo() async {
        if compared != nil { next = nil; return say { $0("cmp.click") } }
        let n = next; next = nil; await save(then: n)
    }

    public func save() async { await save(then: nil) }
    private func save(then: Int?) async {
        guard allowed() else { return }
        guard isChanged else { return say { $0("save.none") } }
        await run("save") { [self] step in
            if let link {
                guard try await link.currentIndex() == index else { throw EditorError { $0("save.moved") } }
                try await resync()
            }
            let i = index; var b = shown
            // Saving gives every effect the tempo of the preset, as the pedal does itself.
            if tempoTurned { for m in Block.allCases { if let k = beat(m) { b.replaceSubrange(At.value(m, k)..<(At.value(m, k) + 2), with: b[At.tempo..<(At.tempo + 2)]) } } }
            try await store([Slot(i, b, view: view ?? visibility.bits(i, name: saved[i].name))], step)
            try await load(then ?? i)
            let name = saved[i].name; say { [local] in $0("save.done", Preset.label(i), name) + local($0) }
        }
    }

    /// Added to a message about saving, when nothing went to a pedal.
    var local: Message { let key = link != nil ? "" : isSample ? "local.demo" : "local.file"; return { key.isEmpty ? "" : $0(key) } }

    /// Writes whole presets, stores them permanently and reads them back to check.
    func store(_ list: [Slot], _ step: (Double) -> Void) async throws {
        for s in list { if let bad = Preset.problem(s.bytes) { throw EditorError { $0(bad) } } }
        let old = list.map { slot($0.index) }, n = Double(list.count) * 2
        if let link {
            if !backedUp { try backup(); backedUp = true }
            var failed: Error?
            do {
                for (k, s) in list.enumerated() { try await link.write(.store(s.index, s.bytes)); step(Double(k + 1) / n) }
                try await link.write(.commit)
            } catch { failed = error }
            for (k, s) in list.enumerated() {
                let got = try await link.preset(s.index); saved[s.index] = got; step(0.5 + Double(k + 1) / n)
                if got.bytes != s.bytes, failed == nil { failed = EditorError { $0("save.differs", Preset.label(s.index)) } }
            }
            if let failed { let m = describe(failed); throw EditorError { $0("save.unsure", m($0)) } }
        } else { for s in list { saved[s.index] = Preset(s.bytes)! }; isKeptHereOnly = !isSample }
        for s in list { visibility.set(s.index, name: saved[s.index].name, bits: s.view) }
        if link != nil { keepVisibility(visibility.text) }
        before = old
    }

    /// The same file as editor 0.25 makes, so that one can put it back.
    public func backup() throws {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let time = f.string(from: Date()), b64 = { (b: [UInt8]?) in Data(b ?? []).base64EncodedString() }
        let views = try JSONSerialization.jsonObject(with: Data(visibility.text.utf8))
        let o: [String: Any] = ["format": "tank-pro-editor-backup", "version": 1, "firmware": firmware, "readAt": time, "pedals": views, "presets": b64(saved.flatMap(\.bytes)), "global": b64(general), "AMP": b64(names.raw[.amp]), "CAB": b64(names.raw[.cab]), "DS": b64(names.raw[.drive])]
        try writeBackup("tank-pro-backup-" + time.prefix(16).map { "T:".contains($0) ? "-" : String($0) }.joined() + ".json", JSONSerialization.data(withJSONObject: o, options: .sortedKeys))
    }

    /// Changes from before a broken connection.
    public func putBack(_ v: Version) async {
        guard allowed() else { return }
        await run("job.back") { [self] _ in
            if index != v.index { try await load(v.index) }
            remember(); try await apply(v.bytes, view: v.view); say { $0("back.done", Preset.label(v.index)) }
        }
    }

    // MARK: Following the pedal

    /// Looks once for changes made on the pedal itself. Throws when the pedal does not answer.
    public func poll() async throws {
        func quiet() -> Bool { !isLocked && pending.isEmpty && pump == nil && !isTurning }
        guard let link, quiet() else { return }
        let rev = revision, i = try await link.currentIndex(), b = try await link.sounding().bytes, s = try await link.preset(i)
        // It may switch while it is being read; then the parts do not belong together.
        guard try await link.currentIndex() == i, rev == revision, quiet() else { return }
        let moved = i != pedalIndex, fresh = s != saved[i]
        if fresh { saved[i] = s }
        if moved {
            let lost = index == pedalIndex && (!later.isEmpty || compared != nil)
            index = i; pedalIndex = i; later = [:]; history = []; compared = nil; next = nil; view = nil; met = 0; tempoTurned = false
            message = { $0("moved", Preset.label(i)) + (lost ? " " + $0("moved.lost") : "") }
        } else if index != i { if fresh { onChange() }; return } else { settle(b) }
        // The pedal may need a moment to report your own change.
        if moved || fresh || (b != current && Date().timeIntervalSince(touched) >= 2.5) { current = b; refresh() }
    }

    public func stop() { follow?.cancel(); pending = []; player.show(nil) }
}
