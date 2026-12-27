// The messages between this app and the pedal. Protocol knowledge from mvave-re and openvave (MIT, see THIRD-PARTY-NOTICES.md).

/// One message: 00 59, command, length (3 bytes), payload, checksum.
public struct Frame: Equatable, Sendable {
    public let command: UInt8
    public let payload: [UInt8]
    public init(command: UInt8, payload: [UInt8]) { self.command = command; self.payload = payload }

    private static func checksum(_ bytes: ArraySlice<UInt8>) -> UInt8 { ~bytes.reduce(0, &+) }

    public var bytes: [UInt8] {
        let n = payload.count
        return [0x00, 0x59, command, UInt8(n & 255), UInt8(n >> 8 & 255), UInt8(n >> 16 & 255)] + payload + [Frame.checksum(payload[...])]
    }

    /// Nil when the length or the checksum is wrong.
    public init?(bytes f: [UInt8]) {
        guard f.count >= 7, f[0] == 0, f[1] == 0x59 else { return nil }
        let n = Int(f[3]) | Int(f[4]) << 8 | Int(f[5]) << 16
        guard n + 7 == f.count, Frame.checksum(f[6..<(6 + n)]) == f[6 + n] else { return nil }
        self.init(command: f[2], payload: Array(f[6..<(6 + n)]))
    }
}

/// MIDI carries 7 bits per byte, so a message is repacked, lowest bits first, between F0 and F7.
public enum SysEx {
    public static func pack(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0xF0], held = 0, bits = 0
        out.reserveCapacity(bytes.count * 8 / 7 + 3)
        for b in bytes {
            held |= Int(b) << bits; bits += 8
            while bits >= 7 { out.append(UInt8(held & 0x7F)); held >>= 7; bits -= 7 }
        }
        if bits > 0 { out.append(UInt8(held & 0x7F)) }
        out.append(0xF7)
        return out
    }

    public static func unpack(_ message: [UInt8]) -> [UInt8]? {
        guard message.count > 2, message.first == 0xF0, message.last == 0xF7 else { return nil }
        var out: [UInt8] = [], held = 0, bits = 0
        out.reserveCapacity(message.count * 7 / 8)
        for b in message[1..<(message.count - 1)] {
            guard b < 0x80 else { return nil }
            held |= Int(b) << bits; bits += 7
            if bits >= 8 { out.append(UInt8(held & 255)); held >>= 8; bits -= 8 }
        }
        return out
    }
}

/// The questions this app asks. What it may change is in Change.swift.
public enum Request: Equatable, Sendable {
    case identify
    case read(area: UInt8, offset: UInt32, count: Int)

    static let identifyCommand: UInt8 = 0x11, readCommand: UInt8 = 0x23, writeCommand: UInt8 = 0x22
    /// The largest part the pedal gives in one answer.
    public static let largestPart = 1015

    public var frame: Frame {
        switch self {
        case .identify: return Frame(command: Request.identifyCommand, payload: [])
        case .read: return Frame(command: Request.readCommand, payload: header)
        }
    }

    var header: [UInt8] {
        guard case let .read(area, offset, count) = self else { return [] }
        return [area] + (0..<4).map { UInt8(truncatingIfNeeded: offset >> (8 * $0)) } + (0..<3).map { UInt8(truncatingIfNeeded: count >> (8 * $0)) }
    }

    enum Reply { case data([UInt8]), refused, refusedChange, unrelated }

    /// Other programs may be talking to the pedal too, so an answer must repeat the question exactly.
    func match(_ f: Frame) -> Reply {
        switch self {
        case .identify: return f.command == Request.identifyCommand ? .data(f.payload) : .unrelated
        case let .read(_, _, count):
            if f.command == 0, f.payload == [1] { return .refused }
            guard f.command == Request.readCommand, f.payload.count == count + 8, Array(f.payload[..<8]) == header else { return .unrelated }
            return .data(Array(f.payload[8...]))
        }
    }
}
