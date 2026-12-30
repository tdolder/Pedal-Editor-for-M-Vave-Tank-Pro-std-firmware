import Foundation
import TankCore

/// What editor 0.25 saw with its own simulated pedal; made by tools/fixtures.js.
public struct Fixture: Decodable {
    public struct Message: Decodable { public let data: String, packed: String }
    public struct Device: Decodable { public let ram: Data, edit: Data, global: Data, CAB: Data, AMP: Data, DS: Data, firmware: String
        /// The same pedal that calls itself something else.
        public func named(_ n: String) -> Device { Device(ram: ram, edit: edit, global: global, CAB: CAB, AMP: AMP, DS: DS, firmware: n) } }
    public enum Cell: Decodable {
        case text(String), number(Double)
        public init(from d: Decoder) throws { let c = try d.singleValueContainer(); if let s = try? c.decode(String.self) { self = .text(s) } else { self = .number(try c.decode(Double.self)) } }
        public var text: String { if case let .text(s) = self { return s }; return "" }
        public var number: Double { if case let .number(n) = self { return n }; return .nan }
    }
    public struct BlockView: Decodable { public let model: String, values: [[Cell]] }
    public struct PresetView: Decodable { public let name: String, good: Bool, volume: Int, tempo: Int, order: [Int], on: [Bool], label: String, blocks: [BlockView] }
    public struct Sounding: Decodable { public let index: Int, volume: Int, name: String }
    public struct Board: Decodable { public let blocks: [Int], room: Double, most: Double, scale: Double, width: Double, height: Double, items: [[Double]] }
    public static func load(_ file: String) throws -> Fixture { try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: file))) }
    /// The same work done in editor 0.25, step by step.
    public struct Step: Decodable { public let name: String, index: Int, on: Int, shown: Data, edit: Data, dirty: Bool, seen: [Int] }
    public struct Work: Decodable { public let ram: Data, index: Int, steps: [Step], writes: [String], ramAfter: Data, flashAfter: Data, views: String }
    public let work: Work
    /// Drums, looper and tuner in editor 0.25.
    public struct PlayStep: Decodable { public let name: String, shown: Data, pedal: Data, tempo: Int, edit: Int, controls: [[UInt8]], writes: [String], tuner: Bool }
    public struct Play: Decodable { public let patterns: [String], steps: [PlayStep] }
    public let play: Play
    /// Footswitches, slots, files, controllers and own models in editor 0.25; `file` is what a step saved. Whole memories are compared by their hash.
    public struct ManageStep: Decodable { public let name: String, index: Int, shown: Data, edit: Data, ram: String, flash: String, models: String, controllers: Data, dirty: Bool, seen: [Int], views: [[Int]], message: String, writes: [String], controls: [[UInt8]], file: String?, content: String? }
    public struct Manage: Decodable { public let nam: String, wavs: [String: Data], converted: [String: Data], refused: [String: String], steps: [ManageStep], ram: Data, backup: String, links: String }
    public let manage: Manage
    /// The sample data of 0.25.
    public let sample: Data
    public let messages: [Message], pedal: Device, asked: [String], sounding: Sounding, presets: [PresetView], boards: [Board]
}

/// A pedal in memory. It answers like the simulated pedal of the current editor and keeps what it was asked.
public final class SimulatedPedal: PedalTransport, @unchecked Sendable {
    public enum Fault { case none, refuseChanges, mute, ignoreStore, hideModels, forgetModels }
    private let lock = NSLock(), d: Fixture.Device
    private var receiver: @Sendable ([UInt8]) -> Void = { _ in }
    private var log: [Frame] = [], lose = 0, noisy = false, fault = Fault.none
    private var ram: [UInt8], flash: [UInt8], edit: [UInt8], general: [UInt8]
    private var models: [UInt8] = [], stage = [UInt8](repeating: 0, count: 0x4000)
    private var pressed: [Control] = [], tunerOpen = false, tuning: (UInt8, UInt8) = (255, 0)
    /// The list of drum patterns, made up like the pedal has it.
    private static let styles: [UInt8] = {
        var s = [UInt8](repeating: 255, count: 0x8000); s.replaceSubrange(0..<8, with: Array("drumd".utf8) + [0, 0, 0])
        for i in 0..<100 {
            let at = 0x328 + i * 40, name = Array("\(i + 1)Rock_\(60 + i)".utf8)
            s.replaceSubrange((8 + i * 8)..<(16 + i * 8), with: [UInt8(at & 255), UInt8(at >> 8), 0, 0, 40, 0, 0, 0]); s.replaceSubrange(at..<(at + 18), with: name + [UInt8](repeating: 0, count: 18 - name.count))
        }
        return s
    }()

    private static let slots: [(tag: String, start: Int, size: Int)] = [("AM4", 0x5A000, 0x3000), ("CAB", 0x168000, 0x2000)]
    private static var made: (names: Data, memory: [UInt8])?, madeLock = NSLock()
    /// The memory with the captures and IRs, filled in the same way as in the tests of 0.25. Made once, because it is large.
    private static func models(_ d: Fixture.Device) -> [UInt8] {
        madeLock.lock(); defer { madeLock.unlock() }
        if let m = made, m.names == d.AMP + d.CAB { return m.memory }
        var u = [UInt8](repeating: 0, count: 0x21C000)
        for (s, names) in zip(slots, [[UInt8](d.AMP), [UInt8](d.CAB)]) {
            for i in 0..<90 {
                let o = s.start + i * s.size
                u.replaceSubrange((o + 24)..<(o + 6000), with: (24..<6000).map { UInt8(truncatingIfNeeded: $0 * 7 + i) })
                u.replaceSubrange(o..<(o + 3), with: s.tag.utf8); u.replaceSubrange((o + 4)..<(o + 18), with: names[(i * 14)..<(i * 14 + 14)])
            }
        }
        made = (d.AMP + d.CAB, u); return u
    }
    private func names(_ k: Int) -> [UInt8] { 
        let s = SimulatedPedal.slots[k]; var out: [UInt8] = []
        for i in 0..<90 { let o = s.start + i * s.size + 4; out += models[o..<(o + 13)]; out.append(0) }
        return out
    }
    public var modelMemory: [UInt8] { with { models } }
    public func setModelMemory(_ at: Int, _ b: [UInt8]) { with { models.replaceSubrange(at..<(at + b.count), with: b) } }
    public var controllers: [UInt8] { with { Array(general[0x3E..<0xD4]) } }
    public init(_ d: Fixture.Device, ram: Data? = nil, index: Int? = nil) {
        models = SimulatedPedal.models(d)
        self.d = d; self.ram = [UInt8](ram ?? d.ram); flash = self.ram; general = [UInt8](d.global); edit = [UInt8](d.edit)
        if let index { load(index) }
    }
    private func with<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }
    private func load(_ i: Int) { general[0] = UInt8(i); general[1] = UInt8(i); edit = Array(ram[(i * Preset.size)..<((i + 1) * Preset.size)]) }

    public var asked: [Frame] { with { log } }
    public var state: (ram: [UInt8], flash: [UInt8], edit: [UInt8], index: Int) { with { (ram, flash, edit, Int(general[0])) } }
    public var controls: [Control] { with { pressed } }
    public var play: [UInt8] { with { Array(general[0x0E..<0x1E]) } }
    public var isTunerOpen: Bool { with { tunerOpen } }
    /// A string sounds, or someone closes the tuner on the pedal.
    public func pluck(_ note: UInt8, _ deviation: UInt8) { with { tuning = (note, deviation) } }
    public func closeTuner() { with { tunerOpen = false } }
    /// General settings as someone could have them: the equalizer on, with a bit of everything.
    public func setGeneral() {
        with { for (o, v) in [(3, 1), (4, 1), (0x28, 7), (0x29, 12), (0x2A, 7), (0x2B, 7), (0x2C, 2), (0x2D, 0xFD), (0x2F, 3), (0x30, 100), (0x32, 0xEE), (0x33, 2), (0x34, 0x40), (0x35, 6), (0x36, 0xA0), (0x37, 0x0F), (0x38, 60), (0x3A, 0xE0), (0x3B, 0x2E), (0x3C, 1), (0xD4, 50), (0xD6, 18), (0xD7, 0x12), (0xD8, 0xFF), (0xDA, 0x41), (0xDB, 0x4C), (0xDC, 1), (0xDE, 0x54), (0xDF, 0x4C), (0xE0, 0xB1), (0xE1, 120), (0x20, 3)] { general[o] = UInt8(v) } }
    }
    public func turnGeneral(_ offset: Int, _ v: UInt8) { with { general[offset] = v } }
    public func press(_ c: Control) {
        with {
            pressed.append(c); let v = c.value, on: UInt8 = v > 0 ? 1 : 0
            switch c.number {
            case 11: general[0x1C] = v
            case 13: general[0x1D] = on
            case 18: general[0x0E] = UInt8(Int(v) * 100 / 127)
            case 19: general[0x12] = UInt8(Int(v) * 100 / 127)
            case 20: general[0x11] = [0, 3, 2, 1][Int(v >> 5)]
            case 22: general[0x10] = on
            case 23: general[0x13] = on
            case 24: general[0x13] = on * 2
            case 42: tunerOpen = v > 0
            default: break
            }
        }
    }
    public func set(lose: Int = 0, noisy: Bool = false, fault: Fault = .none) { with { self.lose = lose; self.noisy = noisy; self.fault = fault; log = []; pressed = [] } }
    public func setReceiver(_ r: @escaping @Sendable ([UInt8]) -> Void) { with { receiver = r } }
    /// Someone presses a footswitch or turns a knob on the pedal.
    public func press(_ i: Int) { with { load(i) } }
    /// A preset changes in the pedal without this app.
    public func write(_ offset: Int, _ v: UInt8) { with { ram[offset] = v } }
    public func turn(_ offset: Int, _ v: UInt8) { with { edit[offset] = v } }

    public func send(_ message: [UInt8]) throws {
        if message.count == 3, message[0] == 0xB0 { return press(Control(message[1], message[2])) }
        let f = Frame(bytes: SysEx.unpack(message)!)!
        let reply = answer(f)
        let (skip, noise, r): (Bool, Bool, @Sendable ([UInt8]) -> Void) = with { log.append(f); let s = fault == .mute || lose > 0; if lose > 0 { lose -= 1 }; return (s, noisy, receiver) }
        if skip { return }
        if noise {
            // Answers to another program, a damaged message and plain rubbish
            r(SysEx.pack(Frame(command: 0x23, payload: [4, 0, 0, 0, 0x20, 2, 0, 0, 9, 9]).bytes)); if f.command != 0x22 { r(SysEx.pack(Frame(command: 0, payload: [0]).bytes)) }
            var bad = Frame(command: f.command, payload: f.payload + [1, 2, 3]).bytes; bad[bad.count - 1] ^= 1; r(SysEx.pack(bad)); r([0xF0, 0xF7]); r([0xF0, 0x90, 0xF7])
        }
        r(SysEx.pack(reply.bytes))
    }

    public func answer(_ f: Frame) -> Frame { with { reply(f) } }
    private func reply(_ f: Frame) -> Frame {
        if f.command == 0x11 { let t = Array(d.firmware.utf8); return Frame(command: 0x11, payload: t + [UInt8](repeating: 0, count: 27 - t.count)) }
        let no = Frame(command: 0, payload: [1]), ok = Frame(command: 0, payload: [0])
        guard f.command == 0x23 && f.payload.count == 8 || f.command == 0x22 && f.payload.count >= 8 else { return no }
        let p = f.payload, lo = Int(p[1]) | Int(p[2]) << 8 | Int(p[3]) << 16 | Int(p[4] & 15) << 24, n = Int(p[5]) | Int(p[6]) << 8, part = "\(p[0]):\(p[4] >> 4)"
        if f.command == 0x23 {
            if part == "4:7", lo == 0x10_0000, n == 6 { return Frame(command: 0x23, payload: p + [50, 0, 0, tunerOpen ? 1 : 0] + (tunerOpen ? [tuning.0, tuning.1] : [0, 0])) }
            let from: [String: [UInt8]] = ["4:0": ram, "4:1": edit, "4:2": general, "6:0": SimulatedPedal.styles, "5:10": [UInt8](d.DS)]
            let list = part == "5:8" ? names(1) : part == "5:9" ? names(0) : part == "5:7" ? fault == .hideModels ? nil : models : from[part]
            guard let s = list, lo + n <= s.count, n <= 1024 else { return no }
            return Frame(command: 0x23, payload: p + s[lo..<(lo + n)])
        }
        if fault == .refuseChanges { return no }
        let x = Array(p[8...])
        switch part {
        case "4:0": if fault != .ignoreStore { ram.replaceSubrange(lo..<(lo + x.count), with: x) }
        case "4:1":
            edit.replaceSubrange(lo..<(lo + x.count), with: x)
            if (0x36..<0x40).contains(lo) {
                // A new model brings its own values, a moment later.
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.06) { [self] in
                    with { for (k, q) in Catalog.standard.parameters(Block(rawValue: lo - 0x36)!, model: Int(x[0]), Texts("en")).enumerated() { let o = 0x40 + (lo - 0x36) * 24 + k * 2; edit[o] = UInt8(truncatingIfNeeded: q.normal); edit[o + 1] = UInt8(truncatingIfNeeded: q.normal >> 8) } }
                }
            }
        case "4:2": general.replaceSubrange(lo..<(lo + x.count), with: x); if lo == 0x18, general[0x1D] != 0 { edit[0x16] = x[0]; edit[0x17] = 0 }
        case "4:14": load(lo)
        case "4:15": flash = ram
        case "5:0": stage.replaceSubrange(lo..<(lo + x.count), with: x)
        case "5:10": edit[x[0] == 1 ? 0x3A : 0x3B] = 255
        case "5:15":
            // The new model is there a moment later.
            let k = lo >> 8, i = lo & 255, s = SimulatedPedal.slots[k], kept = stage, n = ["NAM": 7836, "CAB": 6164, "AM4": 0x1F00][String(decoding: stage[..<3], as: UTF8.self)] ?? 0
            if fault != .forgetModels { DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { [self] in with { models.replaceSubrange((s.start + i * s.size)..<(s.start + i * s.size + n), with: kept[..<n]); edit[0x3A + k] = UInt8(i) } } }
        default: return no
        }
        return ok
    }
}
