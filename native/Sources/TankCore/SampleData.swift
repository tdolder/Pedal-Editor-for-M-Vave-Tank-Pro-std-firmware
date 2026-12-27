/// Presets to look around without a pedal: the same five as in the current editor, and simple ones after that.
public enum SampleData {
    public static func presets(_ texts: Texts) -> [Preset] {
        let known: [(on: [Int], type: [Int], bpm: Int)] = [
            ([1, 4, 5, 7, 9], [0, 4, 5, 0, 0, 0, 0, 17, 0, 10], 96), ([1, 3, 4, 5, 9], [0, 4, 0, 30, 5, 13, 0, 14, 0, 2], 112),
            ([1, 3, 4, 5, 6, 8, 9], [0, 1, 8, 31, 33, 27, 0, 14, 3, 2], 120), ([4, 5, 7, 8, 9], [4, 0, 5, 0, 6, 54, 0, 15, 25, 13], 72), ([1, 3, 4, 5, 6], [0, 4, 0, 38, 3, 50, 0, 0, 0, 0], 140)]
        return (0..<Preset.count).map { i in
            let d = known.indices.contains(i) ? known[i] : (on: [4, 5], type: [0, 4, 0, 0, 0, 0, 0, 0, 0, 0], bpm: 80)
            var b = [UInt8](repeating: 0, count: Preset.size)
            func put(_ v: Int, _ at: Int) { b[at] = UInt8(truncatingIfNeeded: v); b[at + 1] = UInt8(truncatingIfNeeded: v >> 8) }
            for (k, c) in (known.indices.contains(i) ? texts("demo.\(i + 1)") : "USER PRESET \(i + 1)").utf8.prefix(16).enumerated() { b[k] = c }
            put(60, Preset.At.volume); put(d.bpm, Preset.At.tempo)
            for m in Block.allCases {
                let r = m.rawValue
                b[Preset.At.order + r] = UInt8(r); b[Preset.At.on + r] = d.on.contains(r) ? 1 : 0; b[Preset.At.type + r] = UInt8(d.type[r])
                for (k, p) in Catalog.standard.parameters(m, model: d.type[r], texts).enumerated() { put(p.name == "S-Bpm" ? d.bpm : p.normal, Preset.At.values + r * 24 + k * 2) }
            }
            for (k, f) in [5, 4, 9, 8, 7, 6, 1, 18].enumerated() { b[Preset.At.feet + k * 4] = UInt8(f) }
            for (k, s) in [0, 1, 3].enumerated() { b.replaceSubrange((Preset.At.knobs + k * 3)..<(Preset.At.knobs + k * 3 + 3), with: [4, UInt8(d.type[4]), UInt8(s)]) }
            b.replaceSubrange(Preset.At.expression..<(Preset.At.expression + 16), with: [UInt8(Assignment.presetVolume), 0, 0, 0, 0, 0, 100, 0, 0, UInt8(d.type[0]), 0, 0, 0, 0, 100, 0]); b[Preset.At.tail] = 12
            b.replaceSubrange(Preset.At.format..<(Preset.At.format + 4), with: "NGD4".utf8)
            return Preset(b)!
        }
    }
}
