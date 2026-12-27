/// The ten blocks, in the order in which the pedal numbers them.
public enum Block: Int, CaseIterable, Identifiable, Sendable {
    case wah, fx1, fx2, drive, amp, cab, eq, mod, delay, reverb
    public var id: Int { rawValue }
    /// The name in the model list, the drawings and the language files.
    public var code: String { ["WAH", "FX1", "FX2", "DS", "AMP", "CAB", "EQ", "MOD", "DLY", "REV"][rawValue] }
}

/// The text in a fixed field: it ends at the first zero.
func fieldText(_ bytes: ArraySlice<UInt8>) -> String {
    String(decoding: bytes.prefix { $0 != 0 }.map { (32..<127).contains($0) ? $0 : UInt8(ascii: "?") }, as: UTF8.self)
}

/// One preset as the pedal keeps it: 388 bytes.
public struct Preset: Equatable, Sendable {
    public static let size = 0x184, count = 120
    enum At {
        static let volume = 0x14, tempo = 0x16, order = 0x22, on = 0x2C, type = 0x36, values = 0x40, expression = 0x130, knobs = 0x140, feet = 0x14A, tail = 0x16A, format = 0x16C
        static func value(_ b: Block, _ k: Int) -> Int { values + b.rawValue * 24 + k * 2 }
    }

    public let bytes: [UInt8]
    public let name: String
    public let volume: Int
    public let tempo: Int
    public let order: [Block]
    /// False when the build-up is unknown; then the order shown is the standard one.
    public let isKnownFormat: Bool

    public init?(_ bytes: [UInt8]) {
        guard bytes.count == Preset.size else { return nil }
        self.bytes = bytes
        name = fieldText(bytes[0..<16])
        volume = Preset.word(bytes, At.volume)
        tempo = Preset.word(bytes, At.tempo)
        let raw = bytes[At.order..<(At.order + 10)].map(Int.init), valid = raw.sorted() == Array(0..<10)
        order = valid ? raw.compactMap(Block.init) : Block.allCases
        isKnownFormat = valid && fieldText(bytes[At.format..<(At.format + 4)]) == "NGD4"
    }

    private static func word(_ b: [UInt8], _ at: Int) -> Int { Int(b[at]) | Int(b[at + 1]) << 8 }
    public func isOn(_ block: Block) -> Bool { bytes[At.on + block.rawValue] != 0 }
    public func model(_ block: Block) -> Int { Int(bytes[At.type + block.rawValue]) }
    /// Values can be negative. A block has room for twelve.
    public func value(_ block: Block, _ index: Int) -> Int {
        precondition((0..<12).contains(index))
        return Int(Int16(truncatingIfNeeded: Preset.word(bytes, At.values + block.rawValue * 24 + index * 2)))
    }

    /// What a footswitch does: 0 to 3 is a short press on A to D, 4 to 7 a long one. See `Assignment`.
    public func footswitch(_ i: Int) -> Int { Preset.word(bytes, At.feet + i * 4) | Preset.word(bytes, At.feet + i * 4 + 2) << 16 }
    /// The setting that one of the three knobs on the pedal turns.
    public func knob(_ i: Int) -> (block: Int, setting: Int) { (Int(bytes[At.knobs + i * 3]), Int(bytes[At.knobs + i * 3 + 2])) }
    /// What the expression pedal controls in one of its two positions: a setting of a block, or one of `Assignment.special`.
    public func expression(_ i: Int) -> (target: Int, setting: Int, low: Int, high: Int) {
        let at = At.expression + i * 8, signed = { (o: Int) in Int(Int16(truncatingIfNeeded: Preset.word(self.bytes, o))) }
        return (Int(bytes[at]), Int(bytes[at + 2]), signed(at + 4), signed(at + 6))
    }

    /// Why this may not be stored as a preset, as a key in the language files. Nil when it is sound.
    public static func problem(_ b: [UInt8]) -> String? {
        guard b.count == size else { return "bad.length" }
        let n = b.firstIndex(of: 0) ?? 99
        if n < 1 || n > 16 || b[..<n].contains(where: { $0 < 32 || $0 > 126 }) || b[16] != 0 { return "bad.name" }
        guard let p = Preset(b) else { return "bad.length" }
        if fieldText(b[At.format..<(At.format + 4)]) != "NGD4" { return "bad.format" }
        if !p.isKnownFormat || b[At.on..<(At.on + 10)].contains(where: { $0 > 1 }) { return "bad.chain" }
        return p.volume > 100 || !(40...240).contains(p.tempo) ? "bad.range" : nil
    }

    /// The label on the pedal: 1A to 30D.
    public static func label(_ index: Int) -> String { "\(index / 4 + 1)" + ["A", "B", "C", "D"][index % 4] }

    public static func split(_ all: [UInt8]) -> [Preset]? {
        guard all.count == size * count else { return nil }
        return (0..<count).compactMap { Preset(Array(all[($0 * size)..<(($0 + 1) * size)])) }
    }
}

/// What the footswitches and the expression pedal can do, in the words and the numbering of the pedal.
public enum Assignment {
    public static let long = ["MODE CTRL", "PEDAL SWITCH", "DLY FREEZE", "KILL SWITCH", "PRESET+1", "PRESET-1", "PRESET+4", "PRESET-4", "VOL+5", "VOL-5", "BPM+1", "BPM-1", "LOOP", "DRUM", "DRUM-1", "DRUM+1", "BYPASS", "MUTE", "PATCH SAVE", "NONE", "LOOP STOP"]
    public static let short = long[..<12] + ["MOD TAP", "DLY TAP", "DRUM TAP", "BPM TAP"] + long[12...]
    /// The expression pedal can also control the volume of the preset, the master volume and the tempo.
    public static let presetVolume = 241, master = 242, tempo = 243
    public static let special = [presetVolume, master, tempo]
}
