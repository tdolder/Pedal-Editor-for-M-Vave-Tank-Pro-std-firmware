import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// The drawings of the current editor (units.py) are small SVG texts. This reads the part of SVG they use.
public final class SVGNode {
    public let name: String
    public let attributes: [String: String]
    public fileprivate(set) var children: [SVGNode] = []
    public fileprivate(set) var text = ""
    init(_ name: String, _ attributes: [String: String]) { self.name = name; self.attributes = attributes }
    public func number(_ key: String, _ other: Double = 0) -> Double { attributes[key].flatMap(Double.init) ?? other }
}

public enum SVG {
    private final class Reader: NSObject, XMLParserDelegate {
        var stack = [SVGNode("svg", [:])]
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            let n = SVGNode(name, attributes); stack[stack.count - 1].children.append(n); stack.append(n)
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { stack.removeLast() }
        func parser(_ parser: XMLParser, foundCharacters s: String) { stack[stack.count - 1].text += s }
    }

    public static func parse(_ body: String) -> SVGNode? {
        let reader = Reader(), parser = XMLParser(data: Data("<svg>\(body)</svg>".utf8))
        parser.delegate = reader
        return parser.parse() ? reader.stack[0].children.first : nil
    }

    public enum Segment: Equatable, Sendable {
        case move(Double, Double), line(Double, Double), quad(Double, Double, Double, Double)
        case cubic(Double, Double, Double, Double, Double, Double), close
    }

    /// All numbers in a text such as "translate(0 12)" or "3,4 5,6".
    public static func numbers(_ s: String) -> [Double] {
        s.split { !("0"..."9" ~= $0 || $0 == "." || $0 == "-") }.compactMap { Double($0) }
    }

    /// Path data as absolute segments. Arcs do not occur in the drawings; an unknown command gives nil.
    public static func path(_ d: String) -> [Segment]? {
        let c = Array(d.utf8); var i = 0, out: [Segment] = []
        func number() -> Double? {
            while i < c.count, c[i] == 32 || c[i] == 44 || c[i] == 10 { i += 1 }
            let start = i; var dot = false
            if i < c.count, c[i] == 45 || c[i] == 43 { i += 1 }
            while i < c.count, (48...57).contains(c[i]) || (c[i] == 46 && !dot) { if c[i] == 46 { dot = true }; i += 1 }
            return i == start ? nil : Double(String(decoding: c[start..<i], as: UTF8.self))
        }
        var x = 0.0, y = 0.0, sx = 0.0, sy = 0.0, cx = 0.0, cy = 0.0, before: Character = " ", command: Character = " "
        while true {
            while i < c.count, c[i] == 32 || c[i] == 44 || c[i] == 10 { i += 1 }
            guard i < c.count else { return out }
            if (65...90).contains(c[i]) || (97...122).contains(c[i]) { command = Character(UnicodeScalar(c[i])); i += 1 }
            else if command == "M" { command = "L" } else if command == "m" { command = "l" } else if command == "Z" || command == "z" { return nil }
            let kind = Character(command.lowercased()), relative = command.isLowercase, ox = relative ? x : 0, oy = relative ? y : 0
            let need: [Character: Int] = ["m": 2, "l": 2, "h": 1, "v": 1, "q": 4, "t": 2, "c": 6, "s": 4, "z": 0]
            guard let n = need[kind] else { return nil }
            var a: [Double] = []
            for _ in 0..<n { guard let v = number() else { return nil }; a.append(v) }
            switch kind {
            case "m": x = ox + a[0]; y = oy + a[1]; sx = x; sy = y; out.append(.move(x, y))
            case "l": x = ox + a[0]; y = oy + a[1]; out.append(.line(x, y))
            case "h": x = ox + a[0]; out.append(.line(x, y))
            case "v": y = oy + a[0]; out.append(.line(x, y))
            case "q", "t":
                if kind == "q" { cx = ox + a[0]; cy = oy + a[1] } else if "qt".contains(before) { cx = 2 * x - cx; cy = 2 * y - cy } else { cx = x; cy = y }
                x = ox + a[n - 2]; y = oy + a[n - 1]; out.append(.quad(cx, cy, x, y))
            case "c", "s":
                var fx = x, fy = y
                if kind == "c" { fx = ox + a[0]; fy = oy + a[1] } else if "cs".contains(before) { fx = 2 * x - cx; fy = 2 * y - cy }
                cx = ox + a[n - 4]; cy = oy + a[n - 3]; x = ox + a[n - 2]; y = oy + a[n - 1]
                out.append(.cubic(fx, fy, cx, cy, x, y))
            default: x = sx; y = sy; out.append(.close)
            }
            before = kind
        }
    }
}

/// The drawing of one block. Knobs in it follow the real values.
public struct UnitDrawing: Sendable {
    public let width: Double
    private let source: String
    private static let decoded: (defs: String, units: [UnitDrawing], plates: [String]) = {
        struct File: Decodable { struct Unit: Decodable { let width: Double, svg: String }; let defs: String, units: [Unit], plates: [String] }
        guard let f = try? JSONDecoder().decode(File.self, from: Data(generatedDrawings.utf8)) else { fatalError("The built-in drawings are damaged") }
        return (f.defs, f.units.map { UnitDrawing(width: $0.width, source: $0.svg) }, f.plates)
    }()
    public static func of(_ block: Block) -> UnitDrawing { decoded.units[block.rawValue] }
    /// The colour gradients and patterns that the drawings refer to, by name.
    public static let definitions: [String: SVGNode] = {
        var out: [String: SVGNode] = [:]
        func walk(_ n: SVGNode) { if let id = n.attributes["id"] { out[id] = n }; n.children.forEach(walk) }
        SVG.parse(decoded.defs).map(walk); return out
    }()
    /// 0 is INPUT, 1 is OUTPUT.
    public static var plates: [String] { decoded.plates }

    /// `{K0:48}` is the angle of the first knob and `{E0:22}` the height of the first slider. Without values the drawn positions stay.
    public func svg(_ fraction: ((Int) -> Double)? = nil) -> String {
        var out = "", rest = source[...]
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            out += rest[..<open]
            let mark = rest[rest.index(after: open)..<close], parts = mark.split(separator: ":"), index = Int(parts[0].dropFirst())!
            if let fraction { let f = fraction(index); out += "\(Int((mark.first == "K" ? -135 + 270 * f : 62 - 62 * f).rounded()))" } else { out += parts[1] }
            rest = rest[rest.index(after: close)...]
        }
        return out + rest
    }
}
