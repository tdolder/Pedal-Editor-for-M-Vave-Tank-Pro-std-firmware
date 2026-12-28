// Over Bluetooth the pedal takes the same messages as over USB, but as they are: not repacked to 7 bits and without F0 and F7.
// Long ones are cut in pieces. Found by openvave on a Tank-G (MIT, see THIRD-PARTY-NOTICES.md); the Tank Pro works alike (firmware 40).

public enum Wireless {
    /// Both services as Bluetooth names them: the one of the maker, with a line to and a line from the pedal, and that of plain MIDI.
    public static let service = "AE40", toPedal = "AE41", fromPedal = "AE42"
    public static let midiService = "03B80E5A-EDE8-4B33-A751-6CE34EC4C700", midi = "7772E5DB-3868-4112-A1A9-F2669D106BF3"

    /// How a message of this app, checked by `Outgoing`, goes through the air.
    public enum Parcel: Equatable, Sendable { case message([UInt8]), midi([UInt8]) }
    public static func parcel(_ message: [UInt8]) -> Parcel? {
        guard Outgoing.isAllowed(message) else { return nil }
        // Plain MIDI has two bytes with the time in front; the pedal does not use the time.
        if message.first == 0xB0 { return .midi([0x80, 0x80] + message) }
        return SysEx.unpack(message).map { .message($0) }
    }
    public static func pieces(_ bytes: [UInt8], of size: Int) -> [[UInt8]] {
        let n = max(size, 1); return stride(from: 0, to: bytes.count, by: n).map { Array(bytes[$0..<min($0 + n, bytes.count)]) }
    }

    /// Whether a device in the air may be the pedal. It is only sure after it has said what it is.
    public static func isLikely(name: String, maker: [UInt8]) -> Bool {
        let n = name.lowercased(); return ["tank", "sinco", "m-vave", "mvave"].contains { n.contains($0) } || maker.starts(with: Array("sinco".utf8))
    }

    /// Puts the pieces from the pedal together again.
    public struct Gatherer: Sendable {
        private var held: [UInt8] = []
        /// No answer of the pedal is longer.
        private static let most = 4096
        public init() {}
        public mutating func reset() { held = [] }
        /// The messages that are complete now, packed as they would come over USB.
        public mutating func take(_ piece: [UInt8]) -> [[UInt8]] {
            if held.isEmpty, piece.first != 0 || piece.count > 1 && piece[1] != 0x59 { return [] }
            held += piece; var out: [[UInt8]] = []
            while held.count >= 6 {
                let n = 7 + (Int(held[3]) | Int(held[4]) << 8 | Int(held[5]) << 16)
                guard held[0] == 0, held[1] == 0x59, n <= Gatherer.most else { held = []; break }
                if held.count < n { break }
                out.append(SysEx.pack(Array(held[..<n]))); held.removeFirst(n)
            }
            return out
        }
    }
}
