import Foundation

/// Which blocks are on the board, per preset, kept on this computer in the same form as in editor 0.25. The pedal does not know it.
public struct Visibility: Equatable, Sendable {
    private struct Entry: Codable, Equatable { let n: String, m: Int }
    private var entries: [Entry?]

    public init(kept: String?) {
        let l = (try? JSONDecoder().decode([Entry?].self, from: Data((kept ?? "").utf8))) ?? []
        entries = (0..<Preset.count).map { i in l.indices.contains(i) ? l[i].flatMap { (1..<1024).contains($0.m) ? $0 : nil } : nil }
    }

    public var text: String { (try? JSONEncoder().encode(entries)).map { String(decoding: $0, as: UTF8.self) } ?? "" }

    /// One bit per block. The choice only counts while the preset has the name it had then.
    public func bits(_ index: Int, name: String) -> Int? { entries[index].flatMap { $0.n == name ? $0.m : nil } }
    mutating func set(_ index: Int, name: String, bits: Int?) { entries[index] = bits.map { Entry(n: name, m: $0) } }
}
