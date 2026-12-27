import Foundation

/// Finds the notes, controllers and program changes in the bytes of a MIDI device. Everything else is passed over.
public struct ChannelMessages: Sendable {
    private var status: UInt8 = 0, held: [UInt8] = []
    public init() {}
    public mutating func take(_ bytes: some Sequence<UInt8>) -> [[UInt8]] {
        var out: [[UInt8]] = []
        for b in bytes where b < 0xF8 {     // the clock may come at any moment, also within a message
            if b >= 0x80 { status = b < 0xF0 ? b : 0; held = []; continue }
            if status == 0 { continue }
            held.append(b)
            if held.count == ([0xC0, 0xD0].contains(status & 0xF0) ? 1 : 2) { out.append([status] + held); held = [] }
        }
        return out
    }
}

/// A MIDI controller on this computer that works the editor. It follows editor 0.25 and keeps its links in the same form.
@MainActor public final class Remote {
    /// A button, key or knob of the controller, such as "cc:0:20": the kind, the channel from 0 and the number.
    public struct Link: Codable, Equatable, Sendable {
        public let from: String, to: String
        public init(from: String, to: String) { self.from = from; self.to = to }
    }
    private struct Kept: Codable { let name: String, pc: Bool, links: [Link] }

    /// The controller that is listened to; empty for none.
    public private(set) var name = ""
    /// Program changes that are not linked choose a preset.
    public private(set) var usesPrograms = true
    public private(set) var links: [Link] = []
    /// What the next button or knob you touch will do.
    public private(set) var learning: String?
    /// What came in last, to see whether anything arrives.
    public private(set) var heard: Message?

    public weak var editor: Editor?
    public var onChange: () -> Void = {}
    public var keep: (String) -> Void = { _ in }
    public var toggleTuner: () -> Void = {}

    private var was: [String: Int] = [:], turned: [(to: String, value: Int)] = [], turnedAt: [String: Date] = [:]
    private var ran = Date.distantPast, waiting = false, wanted: Int?, isSwitching = false

    public init(kept: String?) {
        guard let o = kept.flatMap({ try? JSONSerialization.jsonObject(with: Data($0.utf8)) }) as? [String: Any] else { return }
        name = o["name"] as? String ?? ""; usesPrograms = o["pc"] as? Bool ?? true
        links = Array((o["links"] as? [Any] ?? []).compactMap { x in
            guard let x = x as? [String: Any], let f = x["from"] as? String, let t = x["to"] as? String, Remote.isSource(f), Remote.isTurn(t) || Remote.isPress(t) else { return nil }
            return Link(from: f, to: t)
        }.prefix(200))
    }
    private func save() { keep((try? JSONEncoder().encode(Kept(name: name, pc: usesPrograms, links: links))).map { String(decoding: $0, as: UTF8.self) } ?? ""); onChange() }

    // MARK: What can be linked

    public nonisolated static let steps = ["next", "prev"], levels = ["vol", "bpm", "drumvol"], playing = ["tap", "tuner", "drumon", "drumoff", "patprev", "patnext", "looprec", "loopstop"]
    private static func parts(_ s: String) -> (String, [Int])? {
        let p = s.split(separator: ":", omittingEmptySubsequences: false), n = p.dropFirst().compactMap { $0.allSatisfy { ("0"..."9").contains($0) } ? Int($0) : nil }
        return p.isEmpty || n.count != p.count - 1 ? nil : (String(p[0]), n)
    }
    private static func isSource(_ s: String) -> Bool { parts(s).map { ["cc", "note", "pc"].contains($0.0) && $0.1.count == 2 } ?? false }
    /// Follows a knob; anything else reacts to a press.
    static func isTurn(_ s: String) -> Bool { levels.contains(s) || parts(s).map { $0.0 == "par" && $0.1.count == 2 && Block(rawValue: $0.1[0]) != nil } ?? false }
    static func isPress(_ s: String) -> Bool {
        steps.contains(s) || playing.contains(s) || parts(s).map { $0.1.count == 1 && ($0.0 == "sw" && Block(rawValue: $0.1[0]) != nil || $0.0 == "preset" && $0.1[0] < Preset.count) } ?? false
    }

    public nonisolated static func sourceName(_ from: String, _ t: Texts) -> String {
        let p = from.split(separator: ":"); guard p.count == 3, let channel = Int(p[1]) else { return from }
        return t("ctl." + (p[0] == "pc" ? "program" : String(p[0])), p[2], channel + 1)
    }
    public func targetName(_ to: String, _ t: Texts) -> String {
        guard let (k, n) = Remote.parts(to) else { return to }
        switch k {
        case "sw": return t("ctl.to.sw", t("block." + Block(rawValue: n[0])!.code))
        case "preset": return Preset.label(n[0]) + " " + (editor?.saved[n[0]].name ?? "")
        case "par":
            let b = Block(rawValue: n[0])!, l = editor.map { Catalog.standard.parameters(b, model: $0.now.model(b), t) } ?? []
            return t("block." + b.code) + ", " + (l.indices.contains(n[1]) ? l[n[1]].name : t("value.n", n[1] + 1))
        default: return t("ctl.to." + k)
        }
    }

    // MARK: Setting up

    public func choose(_ n: String) { if n == name { return }; name = n; learning = nil; was = [:]; save() }
    public func setUsesPrograms(_ on: Bool) { usesPrograms = on; save() }
    public func learn(_ to: String) { guard Remote.isTurn(to) || Remote.isPress(to) else { return }; learning = to; onChange() }
    public func stopLearning() { if learning != nil { learning = nil; onChange() } }
    public func remove(_ l: Link) { links.removeAll { $0 == l }; save() }

    // MARK: Listening

    /// One message of the controller: a note, a controller or a program change.
    public func hear(_ m: [UInt8], at now: Date = Date()) {
        guard let e = editor, m.count >= 2, let kind = [0x80: "note", 0x90: "note", 0xB0: "cc", 0xC0: "pc"][m[0] & 0xF0] else { return }
        let number = Int(m[1]), third = m.count > 2 ? Int(m[2]) : 0, from = "\(kind):\(m[0] & 15):\(number)"
        let v = kind == "pc" ? 127 : kind == "note" ? m[0] & 0xF0 == 0x90 && third > 0 ? 127 : 0 : third, before = was[from]
        heard = { Remote.sourceName(from, $0) + (kind == "cc" ? ", \(v)" : "") }
        if let to = learning {
            if kind == "note", v == 0 { return }
            learning = nil; was[from] = v
            if links.count < 200 || links.contains(where: { $0.from == from }) { links = links.filter { $0.from != from } + [Link(from: from, to: to)] }
            let t = { (t: Texts) in self.targetName(to, t) }, english = t(Texts("en")), dutch = t(Texts("nl"))
            save(); return e.say { $0("ctl.linked", Remote.sourceName(from, $0), $0.language == "nl" ? dutch : english) }
        }
        was[from] = v; onChange()
        guard let link = links.first(where: { $0.from == from }) else { if kind == "pc", usesPrograms, number < Preset.count { go(number) }; return }
        if Remote.isTurn(link.to) {
            if let i = turned.firstIndex(where: { $0.to == link.to }) { turned[i].value = v } else { turned.append((link.to, v)) }
            return turn(now)
        }
        if v >= 64, kind == "pc" || (before ?? 0) < 64 || before == v { press(link.to) }
    }

    /// A knob sends many positions; only the latest one counts, about thirty times a second.
    private func turn(_ now: Date = Date()) {
        guard let e = editor else { turned = []; return }
        if e.isLocked || now.timeIntervalSince(ran) < 0.03 {
            if !waiting { waiting = true; Task { try? await Task.sleep(nanoseconds: 30_000_000); waiting = false; turn() } }
            return
        }
        ran = now; let list = turned; turned = []
        for (to, v) in list {
            // Turning on within a moment belongs to the same change, so one undo takes it all back.
            let more = turnedAt[to].map { now.timeIntervalSince($0) < 1.5 } ?? false
            func at(_ a: Int, _ z: Int) -> Int { Int((Double(a) + Double(z - a) * Double(v) / 127 + 0.5).rounded(.down)) }
            turnedAt[to] = now
            switch to {
            case "vol": e.setVolume(at(0, 100), more: more)
            case "bpm": e.setTempo(at(40, 240), more: more)
            case "drumvol": e.player.setDrumVolume(at(0, 100))
            default:
                guard let n = Remote.parts(to)?.1, let b = Block(rawValue: n[0]) else { continue }
                let l = Catalog.standard.settings(b, model: e.now.model(b)); if l.indices.contains(n[1]) { e.setValue(b, n[1], at(l[n[1]].low, l[n[1]].high), more: more) }
            }
        }
    }

    private func press(_ to: String) {
        guard let e = editor, let (k, n) = Remote.parts(to) else { return }
        let i = wanted ?? e.index, count = Preset.count
        switch k {
        case "next": return go((i + 1) % count)
        case "prev": return go((i + count - 1) % count)
        case "preset": return go(n[0])
        default: if e.isLocked { return }
        }
        switch k {
        case "sw": e.toggle(Block(rawValue: n[0])!)
        case "tap": e.tap()
        case "tuner": toggleTuner()
        case "drumon": e.player.startDrums()
        case "drumoff": e.player.stopDrums()
        case "patnext": e.player.setPattern(e.player.pattern + 1)
        case "patprev": e.player.setPattern(e.player.pattern - 1)
        case "looprec": e.player.record()
        default: e.player.stopLoop()
        }
    }

    /// Choosing a preset with your foot does not ask about unsaved changes, just like the pedal itself. Of quick presses only the last one counts.
    private func go(_ i: Int) {
        wanted = i; turnedAt = [:]; if isSwitching { return }
        isSwitching = true
        Task {
            var since = Date()
            while let n = wanted, let e = editor {
                if e.isLocked { if Date().timeIntervalSince(since) > 3 { break }; try? await Task.sleep(nanoseconds: 30_000_000); continue }
                await e.goAtOnce(n)
                if wanted == n { wanted = nil }; since = Date()
            }
            wanted = nil; isSwitching = false
        }
    }
    /// Waits until the last chosen preset is there.
    public func flush() async { while isSwitching || waiting { try? await Task.sleep(nanoseconds: 5_000_000) } }
}
