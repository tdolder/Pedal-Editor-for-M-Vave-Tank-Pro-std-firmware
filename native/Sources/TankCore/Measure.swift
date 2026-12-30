import Foundation

/// Only in a test version: finds out what the pedal does with each general setting. It changes one, reads everything back a few times, and puts it back.
extension Editor {
    public func measureGeneral() async -> String? {
        guard let link, canWrite, firmware == PedalLink.newest, let g0 = generalSettings else { return nil }
        var out = ["Pedal Editor 1.5, firmware \(firmware)"], start: [UInt8] = []
        func hex(_ b: some Sequence<UInt8>) -> String { b.map { String(format: "%02X", $0) }.joined(separator: " ") }
        func changes(_ a: [UInt8], _ b: [UInt8]) -> String {
            let d = a.indices.filter { b.indices.contains($0) && a[$0] != b[$0] }
            return d.isEmpty ? "-" : d.prefix(12).map { String(format: "%02X:%02X>%02X", $0, a[$0], b[$0]) }.joined(separator: " ") + (d.count > 12 ? " +\(d.count - 12)" : "")
        }
        func write(_ o: Int, _ b: [UInt8]) async -> String { do { try await link.write(.general(offset: o, bytes: b)); return "ok" } catch { return error as? PedalError == .refusedChange ? "NO" : "\(error)" } }
        let other = { (v: UInt8, all: [UInt8]) -> UInt8 in all.first { $0 != v } ?? v }
        let steps: [(String, Int, ([UInt8]) -> [UInt8])] = [
            ("EQ", 0x3C, { [$0[0x3C] == 0 ? 1 : 0] }), ("GAIN1", 0x2C, { [$0[0x2C] == 1 ? 0 : 1] }), ("MUTE", 3, { [$0[3] == 0 ? 1 : 0] }),
            ("TAILS", 4, { [other($0[4], [0, 1, 2])] }), ("USB", 5, { [other($0[5], [0, 1])] }), ("THEME", 0x20, { [other($0[0x20], [1, 3])] }),
            ("USBREC", 0xD4, { [$0[0xD4] == 40 ? 41 : 40] }), ("IN", 0xD6, { [$0[0xD6] == 14 ? 13 : 14] }), ("LED", 0xD7, { _ in [0, 0, 255] }),
            ("RCH", 0xDD, { [other($0[0xDD], [1, 0])] }), ("RCH+tag", 0xDD, { [other($0[0xDD], [1, 0]), 0x54, 0x4C] }),
            ("SYNC", 0xE0, { [$0[0xE0] == 0xB1 ? 0xB0 : 0xB1] }), ("BPM", 0xE1, { [$0[0xE1] == 100 ? 101 : 100] }), ("SYNC+BPM", 0xE0, { [$0[0xE0] == 0xB1 ? 0xB0 : 0xB1, $0[0xE1] == 100 ? 101 : 100] })]
        _ = g0
        let done = await run("gen.measuring") { step in
            start = try await link.general(); out.append(hex(start[0..<0x3E])); out.append(hex(start[0xD4...]))
            try await Task.sleep(nanoseconds: 1_500_000_000); out.append("rest " + changes(start, try await link.general()))
            for (i, (name, o, make)) in steps.enumerated() {
                let before = try await link.general(), sound = try await link.sounding().bytes, b = make(before), old = Array(before[o..<(o + b.count)])
                // Never change what this app may not put back
                guard Outgoing.isAllowed(SysEx.pack(Change.general(offset: o, bytes: old).frame.bytes)) else { out.append(name + " skipped " + hex(old)); continue }
                var line = name + " " + String(format: "%02X", o) + "=" + hex(b) + " " + (await write(o, b))
                for wait in [100, 700, 1700] { try await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000); line += " | " + changes(before, try await link.general()) }
                let s = changes(sound, try await link.sounding().bytes); if s != "-" { line += " | sound " + s }
                line += " | back " + (await write(o, old)); try await Task.sleep(nanoseconds: 700_000_000); line += " " + changes(before, try await link.general())
                out.append(line); step(Double(i + 1) / Double(steps.count))
            }
            out.append("end " + changes(start, try await link.general()))
        }
        if !done { out.append("stopped") }
        if let g = try? await link.general() { general = g; onChange() }
        return out.joined(separator: "\n")
    }
}
