import Foundation

/// A whole preset for one slot, with the pedals that are visible in it; nil when that was never chosen.
public struct Slot: Equatable, Sendable {
    public let index: Int, bytes: [UInt8]
    let view: Int?
    init(_ index: Int, _ bytes: [UInt8], view: Int?) { self.index = index; self.bytes = bytes; self.view = view }
}

/// The controllers 50 to 99, which can turn any setting of any model. Three bytes each: block, model, setting; three zeros is nothing.
public enum Controllers {
    static let start = 0x2000_003E, size = 150
    public static let first = 50, count = 50
    static func inside(_ general: [UInt8]) -> [UInt8] { general.count >= 0xD4 ? Array(general[0x3E..<0xD4]) : [UInt8](repeating: 0, count: size) }
    /// What the pedal always listens to: the numbers, and the text about it.
    public static let fixed = [("PC 0–119", "midi.pc"), ("CC 1–10", "midi.blocks"), ("CC 11", "midi.c11"), ("CC 12, 13", "midi.c12"), ("CC 14", "midi.c14"), ("CC 15, 16, 17", "midi.c15"), ("CC 18, 19", "midi.c18"), ("CC 20", "midi.c20"),
        ("CC 22", "midi.c22"), ("CC 23, 24", "midi.c23"), ("CC 29", "midi.c29"), ("CC 30", "midi.c30"), ("CC 31, 32, 33", "midi.c31"), ("CC 35, 36", "midi.c35"), ("CC 37–42", "midi.c37"), ("CC 119", "midi.c119")]
}

/// A backup of all presets, as made by this app or by editor 0.25. Captures and IRs are not in it.
public struct Backup: Sendable {
    public let presets: [Preset], names: ModelNames, general: [UInt8], firmware: String, date: Date
    let visibility: Visibility?

    private struct Kept: Decodable { let format: String, version: Int, firmware: String?, readAt: String, presets: Data, global: Data, AMP: Data, CAB: Data, DS: Data }
    public init(_ data: Data) throws {
        let bad = EditorError { $0("backup.bad") }
        guard let k = try? JSONDecoder().decode(Kept.self, from: data), k.format == "tank-pro-editor-backup", k.version == 1, let p = Preset.split([UInt8](k.presets)) else { throw bad }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let d = f.date(from: k.readAt) ?? ISO8601DateFormatter().date(from: k.readAt) else { throw bad }
        var n = ModelNames(); n.raw = [.amp: [UInt8](k.AMP), .cab: [UInt8](k.CAB), .drive: [UInt8](k.DS)]
        presets = p; names = n; general = [UInt8](k.global); firmware = k.firmware ?? ""; date = d
        let views = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["pedals"] as? [Any]
        visibility = views.flatMap { try? JSONSerialization.data(withJSONObject: $0) }.map { Visibility(kept: String(decoding: $0, as: UTF8.self)) }
    }

    public func day(_ t: Texts) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: t("locale")); f.dateFormat = "d MMMM yyyy"; return f.string(from: date)
    }
    func slot(_ i: Int) -> Slot { Slot(i, presets[i].bytes, view: visibility?.bits(i, name: presets[i].name)) }

    /// Opens the backup without a pedal.
    @MainActor public func editor() -> Editor {
        Editor(saved: presets, names: names, general: general, firmware: firmware, index: general.first.map(Int.init).flatMap { $0 < Preset.count ? $0 : nil } ?? 0, visibility: visibility ?? Visibility(kept: nil), isSample: false)
    }
}

/// Footswitches, files, slots, controllers and models of your own. It follows editor 0.25.
extension Editor {
    private typealias At = Preset.At

    // MARK: Footswitches, knobs and expression pedal. They work on the pedal after saving.

    public func setFootswitch(_ i: Int, _ v: Int) {
        guard (0..<8).contains(i), (i < 4 ? Assignment.short.count : Assignment.long.count) > v, v >= 0 else { return }
        change([(At.feet + i * 4, [UInt8(v), 0, 0, 0])])
    }

    public func setKnob(_ i: Int, _ b: Block, _ k: Int) {
        guard (0..<3).contains(i), Catalog.standard.settings(b, model: now.model(b)).indices.contains(k) else { return }
        change([(At.knobs + i * 3, [UInt8(b.rawValue), UInt8(now.model(b)), UInt8(k)])])
    }

    /// The setting an expression pedal controls, or one of `Assignment.special`. It starts with the whole range.
    public func setExpression(_ i: Int, _ target: Int, _ k: Int = 0) {
        let b = Block(rawValue: target), list = b.map { Catalog.standard.settings($0, model: now.model($0)) } ?? []
        guard (0..<2).contains(i), b == nil ? Assignment.special.contains(target) : list.indices.contains(k) else { return }
        let range = b == nil ? target == Assignment.tempo ? (40, 240) : (0, 100) : (list[k].low, list[k].high)
        change([(At.expression + i * 8, [UInt8(target), b.map { UInt8(now.model($0)) } ?? 0, b == nil ? 0 : UInt8(k), 0] + Editor.word(range.0) + Editor.word(range.1))])
    }

    /// Between which values an expression pedal can move.
    public func reach(_ i: Int) -> ClosedRange<Int> {
        let x = now.expression(i)
        if x.target == Assignment.tempo { return 40...240 }
        guard let b = Block(rawValue: x.target) else { return 0...100 }
        let list = Catalog.standard.settings(b, model: now.model(b))
        return list.indices.contains(x.setting) ? list[x.setting].low...list[x.setting].high : 0...100
    }
    public func setExpressionLow(_ i: Int, _ v: Int, more: Bool = false) { limit(i, 4, v, more) }
    public func setExpressionHigh(_ i: Int, _ v: Int, more: Bool = false) { limit(i, 6, v, more) }
    private func limit(_ i: Int, _ at: Int, _ v: Int, _ more: Bool) { let r = reach(i); change([(At.expression + i * 8 + at, Editor.word(min(r.upperBound, max(r.lowerBound, v))))], more: more) }

    /// Gives the other three presets of the bank the same footswitches.
    public func copyFootswitches() async {
        guard allowed() else { return }
        let first = index / 4 * 4, mine = shown[At.feet..<At.tail]
        let list = (first..<(first + 4)).filter { $0 != index }.map { i -> Slot in var s = slot(i).bytes; s.replaceSubrange(At.feet..<At.tail, with: mine); return Slot(i, s, view: slot(i).view) }
        await run("job.feet") { [self] step in try await store(list, step); say { [local] in $0("feet.done", first / 4 + 1) + local($0) } }
    }

    // MARK: Slots

    func slot(_ i: Int) -> Slot { Slot(i, saved[i].bytes, view: visibility.bits(i, name: saved[i].name)) }

    /// The saved version of this preset, also in another slot. That one is replaced; `undoSlots` brings it back.
    public func copy(to other: Int) async { await organise(other, "job.copy", "copy.done") { a, b in [Slot(b.index, a.bytes, view: a.view)] } }
    public func swap(with other: Int) async { await organise(other, "job.swap", "swap.done") { a, b in [Slot(b.index, a.bytes, view: a.view), Slot(a.index, b.bytes, view: b.view)] } }
    private func organise(_ other: Int, _ label: String, _ done: String, _ list: @escaping (Slot, Slot) -> [Slot]) async {
        guard allowed(), saved.indices.contains(other) else { return }
        let i = index, here = Preset.label(i), there = Preset.label(other)
        if i == other { return say { $0("copy.same", here) } }
        if isChanged { return say { $0("dirty.in", here) } }
        await run(label) { [self] step in
            try await store(list(slot(i), slot(other)), step); try await load(i)
            say { [local] in $0(done, here, there) + local($0) }
        }
    }

    public func undoSlots() async {
        let list = before; guard !list.isEmpty, !isLocked else { return }
        if compared != nil || isChanged { return say { $0("dirty.now") } }
        await run("job.slot") { [self] step in
            try await store(list, step); before = []; try await load(index)
            let labels = list.prefix(4).map { Preset.label($0.index) }.joined(separator: ", ")
            say { [local] in $0(list.count > 4 ? "slot.many" : "slot.done", labels) + local($0) }
        }
    }

    // MARK: Files

    private struct Kept: Codable {
        struct View: Codable { let n: String, m: Int }
        var format = "tank-pro-editor-preset", version = 1; let data: Data; let pedals: View?
        init(data: Data, pedals: View) { self.data = data; self.pedals = pedals }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            format = try c.decode(String.self, forKey: .format); data = try c.decode(Data.self, forKey: .data); pedals = try? c.decode(View.self, forKey: .pedals)
        }
    }

    /// The preset as it is on screen, as a file that editor 0.25 can open too.
    public func presetFile() throws -> (name: String, data: Data) {
        // Everything but letters, digits, _ and - becomes one dash.
        let plain = now.name.split(omittingEmptySubsequences: false) { !$0.isASCII || !($0.isLetter || $0.isNumber || "_-".contains($0)) }
        var file = ""
        for (i, part) in plain.enumerated() { if i > 0, !(part.isEmpty && i + 1 < plain.count) { file += "-" }; file += part }
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        return ("tank-pro-\(Preset.label(index))-\(file.isEmpty ? "preset" : file).json", try e.encode(Kept(data: Data(shown), pedals: .init(n: now.name, m: inView))))
    }

    /// Puts a preset from a file in the editor, so you can hear it before you save it.
    @discardableResult public func open(presetFile data: Data) async -> Bool {
        guard let k = try? JSONDecoder().decode(Kept.self, from: data), k.format == "tank-pro-editor-preset" else { say { $0("preset.bad") }; return false }
        let b = [UInt8](k.data), name = fieldText(b.prefix(16))
        return await bring(b, k.pedals.flatMap { (1..<1024).contains($0.m) ? $0.m : nil }) { _ in name }
    }

    private func bring(_ b: [UInt8], _ view: Int?, _ name: @escaping Message) async -> Bool {
        if let bad = Preset.problem(b) { say { $0(bad) }; return false }
        guard allowed() else { return false }
        remember()
        return await run("job.preset") { [self] _ in
            let on = Editor.bits(Preset(b)!), i = index
            try await apply(b, view: view ?? (on == 0 ? 1 << Block.amp.rawValue : on)); say { $0("preset.in", name($0), Preset.label(i)) }
        }
    }

    // MARK: Backups

    /// Makes a backup now. It also counts as the one before the first save.
    public func makeBackup() { do { try backup(); backedUp = true; say { $0("backup.saved") } } catch { say(describe(error)) } }

    /// The presets that are different from those in a backup.
    public func differences(_ b: Backup) -> [Int] { saved.indices.filter { saved[$0].bytes != b.presets[$0].bytes } }

    /// Puts one preset of a backup in the editor, without saving.
    @discardableResult public func open(_ i: Int, from b: Backup) async -> Bool { await bring(b.slot(i).bytes, b.slot(i).view) { $0("backup.preset") } }

    /// Replaces every preset that differs from the backup.
    public func restore(_ b: Backup) async {
        guard allowed() else { return }
        if isChanged { let i = index; return say { $0("dirty.in", Preset.label(i)) } }
        let list = differences(b).map(b.slot); if list.isEmpty { return }
        await run("job.restore") { [self] step in
            try await store(list, step); try await load(index)
            say { [local] in $0(list.count == 1 ? "restored.1" : "restored.n", list.count) + local($0) }
        }
    }

    /// Reads everything from the pedal once more.
    public func reread() async {
        guard let link, !isLocked else { return }
        if compared != nil || isChanged { return say { $0("dirty.any") } }
        await run("job.reread") { [self] _ in
            let all = try await link.presets { f in Task { @MainActor [weak self] in self?.advance(f * 0.9) } }
            let n = try await link.modelNames(), g = try await link.general(), i = try await link.currentIndex()
            saved = all; names = n; general = g; controllers = Controllers.inside(g); before = []
            try await take(i, try await link.sounding().bytes); say { $0("read.done", all.count) }
        }
    }

    // MARK: The controllers of the pedal

    /// The setting a controller turns. `isHere` is false when this preset uses another model there.
    public func controller(_ i: Int) -> (block: Block, model: Int, setting: Int, isHere: Bool)? {
        let c = controllers[(i * 3)..<(i * 3 + 3)].map(Int.init)
        guard c != [0, 0, 0], let b = Block(rawValue: c[0]) else { return nil }
        return (b, c[1], c[2], now.model(b) == c[1])
    }
    public func controllerName(_ i: Int, _ t: Texts) -> String? {
        controller(i).map { Editor.settingName($0.block, $0.model, $0.setting, names, t) }
    }
    nonisolated static func settingName(_ b: Block, _ model: Int, _ k: Int, _ names: ModelNames, _ t: Texts) -> String {
        let list = Catalog.standard.parameters(b, model: model, t)
        return "\(t("block." + b.code)), \(Catalog.standard.modelName(b, model: model, names: names, t)): \(list.indices.contains(k) ? list[k].name : t("value.n", k + 1))"
    }

    /// Lets a controller turn a setting of the model in this preset, or nothing.
    public func setController(_ i: Int, _ to: (block: Block, setting: Int)?) async {
        guard !isLocked, (0..<Controllers.count).contains(i) else { return }
        if !canWrite || link != nil && firmware != PedalLink.newest { return say { $0("midi.fw") } }
        let d: [UInt8] = to.map { [UInt8($0.block.rawValue), UInt8(now.model($0.block)), UInt8($0.setting)] } ?? [0, 0, 0]
        await run("midi") { [self] _ in
            if let link { try await link.write(.controller(i, d)); if try await link.controller(i) != d { throw EditorError { $0("midi.refused") } } }
            controllers.replaceSubrange((i * 3)..<(i * 3 + 3), with: d)
            let c = controller(i), n = names, number = i + Controllers.first
            say { t in c.map { t("midi.set", number, Editor.settingName($0.block, $0.model, $0.setting, n, t)) } ?? t("midi.cleared", number) }
        }
    }

    public func readControllers() async {
        guard let link, !isLocked else { return }
        do { let b = try await link.controllers(); if b != controllers, !isLocked { controllers = b; onChange() } } catch { if error as? PedalError != .closed { say(describe(error)) } }
    }

    // MARK: Models of your own

    public enum Loading: Equatable, Sendable { case done, failed
        /// The model that is there now could not be read, so nothing was replaced. It takes `withoutCopy` to do it anyway.
        case noCopy }

    /// Why no model can be loaded now, as a key in the language files.
    public var modelObstacle: String? { link == nil ? "own.link" : firmware != PedalLink.newest ? "own.fw" : nil }

    /// Replaces a capture or an IR on the pedal. What was there is saved as a file first.
    public func load(_ file: ModelFile, slot: Int, withoutCopy: Bool = false) async -> Loading {
        guard let link, modelObstacle == nil, (0..<ModelSlots.count).contains(slot), allowed() else { return .failed }
        if file.name.trimmingCharacters(in: .whitespaces).isEmpty { say { $0("model.needName") }; return .failed }
        if isChanged { let i = index; say { $0("dirty.in", Preset.label(i)) }; return .failed }
        let s = file.slots, name = file.name; var result = Loading.failed
        await run("job.load") { [self] step in
            if !withoutCopy {
                relabel("job.keepOld")
                var old: [UInt8]?
                do { old = try await link.model(s, slot) { f in Task { @MainActor [weak self] in self?.advance(f * 0.3) } } } catch { if error as? PedalError == .closed { throw error } }
                if let old, let was = ModelFile(memory: old, s) { let f = try was.file(slot: slot); try writeBackup(f.name, f.data) }
                else if old == nil || old!.prefix(4).contains(where: { $0 != 255 && $0 != 0 }) { result = .noCopy; throw EditorError { $0("model.noCopy") } }
            }
            @MainActor func send(_ from: Double) async throws {
                relabel("job.send")
                for o in stride(from: 0, to: file.bytes.count, by: Request.largestPart) {
                    try await link.write(.modelPart(offset: o, bytes: Array(file.bytes[o..<min(file.bytes.count, o + Request.largestPart)]))); step(from + Double(o) / Double(file.bytes.count) * 0.2)
                }
            }
            try await send(0.3); try await link.write(.hearModel(s))
            try await send(0.5); try await link.write(.keepModel(s, slot))
            relabel("job.check")
            var good = false
            for n in 0..<12 where !good {
                try await pause(0.4); step(0.7 + Double(n) * 0.025)
                do { good = try await link.model(s, slot, count: file.bytes.count) == file.bytes } catch { if error as? PedalError == .closed { throw error } }
            }
            names.raw[s.block] = try await link.modelNames(s.block)
            result = .done; try await load(index)
            if !good { throw EditorError { $0("model.unsure", slot + 1) } }
            say { $0("model.loaded", name, slot + 1) }
        }
        return result
    }
}
