import Foundation

/// The memory of the pedal for your own captures and IRs, known for firmware 40.
public enum ModelSlots: Equatable, Sendable {
    case amp, cab
    public static let count = 90
    static let largestFile = 0x1F00
    public init?(_ b: Block) { switch b { case .amp: self = .amp; case .cab: self = .cab; default: return nil } }
    public var block: Block { self == .amp ? .amp : .cab }
    var start: Int { self == .amp ? 0x5A000 : 0x168000 }
    var size: Int { self == .amp ? 0x3000 : 0x2000 }
    var bank: Int { self == .amp ? 0 : 1 }
    var hear: UInt8 { self == .amp ? 1 : 2 }
}

/// A capture or an IR in the form the pedal keeps it. The conversions follow editor 0.25.
public struct ModelFile: Equatable, Sendable {
    public private(set) var bytes: [UInt8]
    public let slots: ModelSlots
    private static let sizes = ["NAM": 7836, "CAB": 6164, "AM4": 0x1F00, "AM3": 0x1880]

    /// What is at the start of a slot. Nil when it is nothing this app knows.
    init?(memory: [UInt8], _ slots: ModelSlots) {
        guard let n = ModelFile.sizes[fieldText(memory.prefix(4))], n <= memory.count, (fieldText(memory.prefix(4)) == "CAB") == (slots == .cab) else { return nil }
        bytes = Array(memory[..<n]); self.slots = slots
    }
    private init(_ bytes: [UInt8], _ slots: ModelSlots) { self.bytes = bytes; self.slots = slots }

    /// At most thirteen plain characters fit in the pedal.
    public static func plainName(_ s: String) -> String { String(decoding: s.utf8.filter { (32..<127).contains($0) }.prefix(13), as: UTF8.self) }
    public var name: String {
        get { fieldText(bytes[4..<18]) }
        set { let n = Array(ModelFile.plainName(newValue).utf8); bytes.replaceSubrange(4..<18, with: n + [UInt8](repeating: 0, count: 14 - n.count)) }
    }

    // MARK: Files

    private struct Kept: Codable { var format = "tank-pro-editor-model", version = 1; let kind: String, slot: Int, name: String, data: Data }
    /// A copy of a slot as a file, the same as editor 0.25 makes.
    func file(slot: Int) throws -> (name: String, data: Data) {
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        return ("tank-pro-\(slots.block.code)-\(slot + 1)-original.json", try e.encode(Kept(kind: slots.block.code, slot: slot, name: name, data: Data(bytes))))
    }

    /// Reads a WAV file, a NAM capture or a copy this app made before. `isStereo` means that only the left channel is used.
    public static func read(_ data: Data, named file: String, for slots: ModelSlots) throws -> (model: ModelFile, isStereo: Bool) {
        let dot = file.lastIndex(of: "."), stem = dot.map { String(file[..<$0]) } ?? file
        if file.lowercased().hasSuffix(".json") {
            guard let any = try? JSONSerialization.jsonObject(with: data) else { throw EditorError { $0("file.unreadable") } }
            guard (any as? [String: Any])?["format"] as? String == "tank-pro-editor-model" else { throw EditorError { $0("file.notModel") } }
            guard let k = try? JSONDecoder().decode(Kept.self, from: data) else { throw EditorError { $0("file.broken") } }
            if k.kind != slots.block.code { throw EditorError { $0("file.otherKind") } }
            guard let m = ModelFile(memory: [UInt8](k.data), slots), m.bytes.count == k.data.count else { throw EditorError { $0("file.broken") } }
            return (m, false)
        }
        var out: ModelFile, stereo = false
        if slots == .cab { let w = try Wave(data); out = ModelFile(try cabinet(w.at44100), .cab); stereo = w.isStereo } else { out = ModelFile(try capture(data), .amp) }
        out.name = plainName(stem)
        return (out, stereo)
    }

    /// 2048 samples of 24 bits.
    private static func cabinet(_ x: [Double]) throws -> [UInt8] {
        if !x.contains(where: { abs($0) > 1e-6 }) { throw EditorError { $0("wav.silent") } }
        var b = [UInt8](repeating: 0, count: 6164); b.replaceSubrange(0..<3, with: "CAB".utf8); b[18] = 1; b[19] = 0x32
        for (i, s) in x.prefix(2048).enumerated() {
            let v = Int(max(-8388608, min(8388607, (s * 8388608 + 0.5).rounded(.down))))
            for k in 0..<3 { b[20 + i * 3 + k] = UInt8(truncatingIfNeeded: v >> (8 * k)) }
        }
        return b
    }

    // MARK: NAM

    /// Only the first part of a slimmable capture counts, so nothing is asked of the others.
    private struct Nam: Decodable {
        struct Head: Decodable { let kernel_size: Int }
        struct Layer: Decodable { let kernel_sizes: [Int], dilations: [Int], channels: Int, head: Head }
        struct Inner: Decodable { let layers: [Layer] }
        struct Model: Decodable { let config: Inner, weights: [Double] }
        struct Part: Decodable { let model: Model }
        struct Outer: Decodable {
            let first: Part
            private enum Key: CodingKey { case submodels }
            init(from d: Decoder) throws { var l = try d.container(keyedBy: Key.self).nestedUnkeyedContainer(forKey: .submodels); first = try l.decode(Part.self) }
        }
        let architecture: String, config: Outer
    }

    /// NAM A2 in the form the pedal keeps: the weights in another order, with the state it has in silence.
    private static func capture(_ data: Data) throws -> [UInt8] {
        guard (try? JSONSerialization.jsonObject(with: data)) != nil else { throw EditorError { $0("nam.no") } }
        let kernels = [Int](repeating: 6, count: 14) + [15, 15] + [Int](repeating: 6, count: 7), seven = [1, 3, 7, 17, 41, 101, 239]
        guard let n = try? JSONDecoder().decode(Nam.self, from: data), n.architecture == "SlimmableContainer", let l = n.config.first.model.config.layers.first,
              l.kernel_sizes == kernels, l.dilations == seven + seven + [1, 13] + seven, l.channels == 3, l.head.kernel_size == 16, n.config.first.model.weights.count == 1871 else { throw EditorError { $0("nam.a1") } }
        let w = n.config.first.model.weights.map { Float($0) }
        if w.contains(where: { !$0.isFinite }) { throw EditorError { $0("nam.a1") } }

        var out: [Float] = [], at = 0
        func matrix(_ rows: Int, _ columns: Int, _ depth: Int) -> [Float] {
            let m = Array(w[at..<(at + rows * columns * depth)]); at += m.count
            for j in 0..<depth { for i in 0..<columns { for o in 0..<rows { out.append(m[o * columns * depth + i * depth + j]) } } }
            return m
        }
        func vector(_ n: Int) -> [Float] { let v = Array(w[at..<(at + n)]); at += n; out += v; return v }
        // Sums in double, rounded to single at the same places as in 0.25, so the files are equal to the last bit.
        var x = [Float](repeating: 0, count: 3), sum = x, state: [Float] = []
        _ = matrix(3, 1, 1)
        for k in kernels {
            let conv = matrix(3, 3, k), bias = vector(3); _ = vector(3)
            let mix = matrix(3, 3, 1), offset = vector(3); state += x
            var a = [Float](repeating: 0, count: 3)
            for o in 0..<3 {
                var s = 0.0
                for i in 0..<3 { for j in 0..<k { s += Double(conv[o * 3 * k + i * k + j]) * Double(x[i]) } }
                let z = Float(s + Double(bias[o])); a[o] = z > 0 ? z : Float(0.01 * Double(z))
            }
            for o in 0..<3 { sum[o] = Float(Double(sum[o]) + Double(a[o])) }
            var next = x
            for o in 0..<3 {
                var s = 0.0
                for i in 0..<3 { s += Double(mix[o * 3 + i]) * Double(a[i]) }
                next[o] = Float(Double(x[o]) + s + Double(offset[o]))
            }
            x = next
        }
        _ = matrix(1, 3, 16); _ = vector(2)
        func raw(_ l: [Float]) -> [UInt8] { l.flatMap { f in (0..<4).map { UInt8(truncatingIfNeeded: f.bitPattern >> (8 * $0)) } } }
        var b = Array("NAM".utf8) + [UInt8](repeating: 0, count: 15) + [0x64, 0x64, 0x3C, 0x1E, 0, 0]
        b += raw([150, -20, 20, 425, -15, 15, 1800, -10, 10] + out) + Array("BEND".utf8) + raw(state + sum)
        guard b.count <= 7836 else { throw EditorError { $0("nam.a1") } }
        return b + [UInt8](repeating: 0, count: 7836 - b.count)
    }
}

/// The samples of a WAV file; of a stereo file the left channel.
struct Wave {
    let samples: [Double], rate: Int, isStereo: Bool

    init(_ data: Data) throws {
        let b = [UInt8](data)
        func four(_ o: Int) -> String { String(decoding: b[o..<(o + 4)], as: UTF8.self) }
        func word(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
        func long(_ o: Int) -> Int { word(o) | word(o + 2) << 16 }
        guard b.count >= 44, four(0) == "RIFF", four(8) == "WAVE" else { throw EditorError { $0("wav.no") } }
        var format: (kind: Int, channels: Int, rate: Int, bits: Int)?, at = 0, length = 0, o = 12
        while o + 8 <= b.count {
            let id = b[o..<(o + 4)], n = long(o + 4)
            if id.elementsEqual("fmt ".utf8), o + 24 <= b.count {
                var kind = word(o + 8)
                if kind == 0xFFFE, n >= 26, o + 34 <= b.count { kind = word(o + 32) }
                format = (kind, word(o + 10), long(o + 12), word(o + 22))
            } else if id.elementsEqual("data".utf8) { at = o + 8; length = min(n, b.count - at); break }
            o += 8 + n + (n & 1)
        }
        guard let f = format, f.channels > 0, length > 0, [[1, 16], [1, 24], [1, 32], [3, 32]].contains([f.kind, f.bits]) else { throw EditorError { $0("wav.kind") } }
        guard (8000...192000).contains(f.rate) else { throw EditorError { $0("wav.rate") } }
        let wide = f.bits / 8 * f.channels
        samples = (0..<min(length / wide, 20000)).map { i in
            let p = at + i * wide
            switch (f.kind, f.bits) {
            case (3, _): return Double(Float(bitPattern: UInt32(long(p))))
            case (_, 16): return Double(Int16(truncatingIfNeeded: word(p))) / 32768
            case (_, 24): return Double(word(p) | Int(Int8(bitPattern: b[p + 2])) << 16) / 8388608
            default: return Double(Int32(truncatingIfNeeded: long(p))) / 2147483648
            }
        }
        rate = f.rate; isStereo = f.channels > 1
        // A damaged file with numbers that are no numbers would otherwise end up in the pedal.
        if samples.contains(where: { !$0.isFinite }) { throw EditorError { $0("wav.kind") } }
    }

    /// At most 2048 samples at 44.1 kHz, through a sinc filter; the level stays the same.
    var at44100: [Double] {
        if rate == 44100 { return Array(samples.prefix(2048)) }
        let step = Double(rate) / 44100, cut = min(1, 1 / step), half = 32 / cut
        return (0..<min(2048, Int((Double(samples.count) / step).rounded(.up)))).map { n in
            let t = Double(n) * step, from = max(0, Int((t - half).rounded(.up))), to = min(samples.count - 1, Int((t + half).rounded(.down)))
            var s = 0.0
            if from > to { return 0 }
            for k in from...to {
                let d = t - Double(k), a = Double.pi * cut * d, window = 0.42 + 0.5 * cos(Double.pi * d / half) + 0.08 * cos(2 * Double.pi * d / half)
                s += samples[k] * cut * (a == 0 ? 1 : sin(a) / a) * window
            }
            return s * step
        }
    }
}
