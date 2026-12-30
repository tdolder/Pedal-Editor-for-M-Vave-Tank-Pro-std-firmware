/// Everything this app can change on the pedal. A new kind of change needs a case here and a rule in `Outgoing`.
public enum Change: Equatable, Sendable {
    /// Two bytes, one byte or the order, in the preset that sounds now. Heard at once, not saved.
    case edit(offset: Int, bytes: [UInt8])
    /// Go to a preset.
    case select(Int)
    /// Put a whole preset in a slot; `commit` makes that permanent.
    case store(Int, [UInt8])
    case commit
    /// The volume and the own tempo of the drums, which have no controller; known for firmware 40 only.
    case drumVolume(Int), drumTempo(Int)
    /// A part of the general settings, by its place there.
    case general(offset: Int, bytes: [UInt8])
    /// What one of the controllers 50 to 99 turns: block, model and setting, or three zeros for nothing.
    case controller(Int, [UInt8])
    /// A model of your own goes to the pedal in parts, is made to sound, and is then kept in a slot.
    case modelPart(offset: Int, bytes: [UInt8]), hearModel(ModelSlots), keepModel(ModelSlots, Int)

    var needsNewest: Bool { switch self { case .edit, .select, .store, .commit: return false; default: return true } }
    /// Seconds to wait for the answer.
    var patience: Double { switch self { case .commit, .keepModel: return 8; case .hearModel: return 5; default: return 3 } }

    public var frame: Frame {
        let (offset, bytes): (UInt32, [UInt8]); var area: UInt8 = 4
        switch self {
        case let .edit(o, b): (offset, bytes) = (0x1000_0000 + UInt32(truncatingIfNeeded: o), b)
        case let .select(i): (offset, bytes) = (0xE000_0000 + UInt32(truncatingIfNeeded: i), [1])
        case let .store(i, b): (offset, bytes) = (UInt32(truncatingIfNeeded: i * Preset.size), b)
        case .commit: (offset, bytes) = (0xF000_0000, [])
        case let .drumVolume(v): (offset, bytes) = (0x2000_0016, [UInt8(clamping: v)])
        case let .drumTempo(v): (offset, bytes) = (0x2000_0018, [UInt8(clamping: v)])
        case let .general(o, b): (offset, bytes) = (0x2000_0000 + UInt32(truncatingIfNeeded: o), b)
        case let .controller(i, b): (offset, bytes) = (UInt32(truncatingIfNeeded: Controllers.start + i * 3), b)
        case let .modelPart(o, b): (area, offset, bytes) = (5, UInt32(truncatingIfNeeded: o), b)
        case let .hearModel(s): (area, offset, bytes) = (5, 0xA000_0000, [s.hear])
        case let .keepModel(s, i): (area, offset, bytes) = (5, 0xF000_0000 + UInt32(truncatingIfNeeded: s.bank * 256 + i), [0])
        }
        return Frame(command: Request.writeCommand, payload: Request.read(area: area, offset: offset, count: bytes.count).header + bytes)
    }
}

/// Drums, looper and the screens of the pedal listen to plain MIDI controllers on channel 1. The pedal does not answer those.
public struct Control: Equatable, Sendable {
    public let number: UInt8, value: UInt8
    public init(_ number: UInt8, _ value: UInt8) { self.number = number; self.value = value }
    static func on(_ number: UInt8, _ on: Bool) -> Control { Control(number, on ? 127 : 0) }
    public var message: [UInt8] { [0xB0, number, value] }

    /// 11 pattern, 12 drums, 13 sync, 15 to 17 record, stop and clear the loop, 18 to 24 looper settings, 40 and 41 the screens of drums and looper, 42 the tuner.
    public var isAllowed: Bool {
        switch number {
        case 11: return value < 100
        case 15, 16, 17: return value == 127
        case 18, 19: return value < 128
        case 20: return [0, 32, 64, 96].contains(value)
        case 12, 13, 22, 23, 24, 40, 41, 42: return value == 0 || value == 127
        default: return false
        }
    }
}

/// The last check before a message leaves the computer. It looks at the bytes themselves, whatever made them.
public enum Outgoing {
    public static func isAllowed(_ message: [UInt8]) -> Bool {
        if message.count == 3, message[0] == 0xB0 { return Control(message[1], message[2]).isAllowed }
        guard let bytes = SysEx.unpack(message), let f = Frame(bytes: bytes) else { return false }
        let p = f.payload
        switch f.command {
        case Request.identifyCommand: return p.isEmpty
        case Request.readCommand: return p.count == 8
        case Request.writeCommand:
            guard p.count >= 8, p.count - 8 == Int(p[5]) | Int(p[6]) << 8 | Int(p[7]) << 16 else { return false }
            let offset = Int(p[1]) | Int(p[2]) << 8 | Int(p[3]) << 16 | Int(p[4]) << 24, d = Array(p[8...])
            return p[0] == 4 ? mayWrite(offset, d) : p[0] == 5 && mayWriteModel(offset, d)
        default: return false
        }
    }

    private static func mayWrite(_ offset: Int, _ d: [UInt8]) -> Bool {
        typealias At = Preset.At
        if offset < Preset.size * Preset.count { return offset % Preset.size == 0 && Preset.problem(d) == nil }
        if (0xE000_0000..<(0xE000_0000 + Preset.count)).contains(offset) { return d == [1] }
        if offset == 0xF000_0000 { return d.isEmpty }
        if offset == 0x2000_0016 { return d.count == 1 && d[0] <= 100 }
        if offset == 0x2000_0018 { return d.count == 1 && (40...240).contains(d[0]) }
        switch offset - 0x2000_0000 {
        case 0x28...0x2B: return d.count == 1 && GeneralSettings.qs.contains(Int(d[0]))
        case 0x2C...0x2F: return d.count == 1 && GeneralSettings.gains.contains(Int(Int8(bitPattern: d[0])))
        case 0x30, 0x32, 0x34, 0x36: return d.count == 2 && GeneralSettings.frequencies.contains(Int(d[0]) | Int(d[1]) << 8)
        case 0x03, 0x3C: return d == [0] || d == [1]
        case 0x04: return d.count == 1 && d[0] <= 2
        case 0x05: return d.count == 1 && d[0] <= 3
        case 0x20: return d.count == 1 && GeneralSettings.themes.indices.contains(Int(d[0]))
        case 0xD4: return d.count == 1 && d[0] <= 100
        case 0xD6: return d.count == 1 && d[0] <= 30
        case 0xD7: return d.count == 3
        case 0xDD where d.count == 3: return GeneralSettings.rights.contains(Int(d[0])) && d[1] == 0x54 && d[2] == 0x4C
        case 0xE0 where d.count == 2: return (d[0] == 0xB0 || d[0] == 0xB1) && GeneralSettings.tempos.contains(Int(d[1]))
        case 0xDD: return d.count == 1 && GeneralSettings.rights.contains(Int(d[0]))
        case 0xE0: return d == [0xB0] || d == [0xB1]
        case 0xE1: return d.count == 1 && GeneralSettings.tempos.contains(Int(d[0]))
        default: break
        }
        if (Controllers.start..<(Controllers.start + Controllers.size)).contains(offset) {
            guard (offset - Controllers.start) % 3 == 0, d.count == 3, let b = Block(rawValue: Int(d[0])), Int(d[1]) < Catalog.standard.count(b) else { return false }
            return Int(d[2]) < Catalog.standard.settings(b, model: Int(d[1])).count
        }
        let o = offset - 0x1000_0000, word = d.count == 2 ? Int(d[0]) | Int(d[1]) << 8 : -1
        switch o {
        case At.volume: return (0...100).contains(word)
        case At.tempo: return (40...240).contains(word)
        case At.order: return d.sorted() == Array(0..<10)
        case At.on..<(At.on + 10): return d == [0] || d == [1]
        case At.type..<(At.type + 10): return d.count == 1 && Int(d[0]) < Catalog.standard.count(Block(rawValue: o - At.type)!)
        case At.values..<At.expression: return o % 2 == 0 && d.count == 2
        default: return false
        }
    }
    /// The place where a new model arrives, making it sound, and keeping it in one of the 90 slots. Never elsewhere in that memory.
    private static func mayWriteModel(_ offset: Int, _ d: [UInt8]) -> Bool {
        if offset < ModelSlots.largestFile { return !d.isEmpty && d.count <= Request.largestPart && offset % Request.largestPart == 0 && offset + d.count <= ModelSlots.largestFile }
        if offset == 0xA000_0000 { return d == [1] || d == [2] }
        let s = offset - 0xF000_0000
        return d == [0] && ((0..<90).contains(s) || (0x100..<(0x100 + 90)).contains(s))
    }
}
