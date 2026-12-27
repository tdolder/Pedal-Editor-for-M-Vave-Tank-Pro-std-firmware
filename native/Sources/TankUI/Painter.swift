import SwiftUI
import TankCore

/// Paints the drawings of the editor, so the native app looks the same without a web page.
struct Painter {
    /// A pedal that is off has dark lamps and tubes.
    var isOn = true
    private static let shared: [String: SVGNode] = Dictionary(uniqueKeysWithValues: (SVG.parse(UnitDrawing.definitions)?.children ?? []).compactMap { n in n.attributes["id"].map { ($0, n) } })

    private enum Paint { case none, plain(GraphicsContext.Shading), pattern(SVGNode) }

    func draw(_ node: SVGNode, in context: GraphicsContext) {
        var c = context
        if let t = node.attributes["transform"] {
            let n = SVG.numbers(t)
            if t.hasPrefix("rotate"), n.count == 3 { c.translateBy(x: n[1], y: n[2]); c.rotate(by: .degrees(n[0])); c.translateBy(x: -n[1], y: -n[2]) }
            else if t.hasPrefix("translate"), let x = n.first { c.translateBy(x: x, y: n.count > 1 ? n[1] : 0) }
        }
        let kind = node.attributes["class"]
        c.opacity *= kind == "glow" ? (isOn ? 0.6 : 0) : node.number("opacity", 1)
        if ["g", "svg"].contains(node.name) { node.children.forEach { draw($0, in: c) }; return }
        if node.name == "text" { return write(node, in: c) }
        guard let path = Painter.outline(node) else { return }
        let box = path.boundingRect
        switch kind {
        case "lamp": c.fill(path, with: .color(isOn ? Palette.lamp : Color(hex: 0x3A1A14)))
        case "tube": fill(path, isOn ? paint("url(#tube)", box) : .plain(.color(Color(hex: 0x3A2A20))), in: c)
        default: if node.name != "line" { fill(path, paint(node.attributes["fill"] ?? "#000", box), in: c) }
        }
        if let s = node.attributes["stroke"], case let .plain(shade) = paint(s, box) {
            var k = c; k.opacity *= node.number("stroke-opacity", 1)
            let dash = SVG.numbers(node.attributes["stroke-dasharray"] ?? "").map { CGFloat($0) }
            k.stroke(path, with: shade, style: StrokeStyle(lineWidth: node.number("stroke-width", 1), lineCap: node.attributes["stroke-linecap"] == "round" ? .round : .butt, lineJoin: node.attributes["stroke-linejoin"] == "round" ? .round : .miter, dash: dash))
        }
    }

    private func fill(_ path: Path, _ p: Paint, in c: GraphicsContext) {
        switch p {
        case .none: break
        case let .plain(s): c.fill(path, with: s)
        case let .pattern(tile):
            // All copies of a shape go into one path, which is far quicker than painting tile by tile.
            var k = c; k.clip(to: path)
            let box = path.boundingRect, w = tile.number("width", 1), h = tile.number("height", 1)
            for shape in tile.children {
                guard let one = Painter.outline(shape) else { continue }
                var all = Path()
                for y in stride(from: (box.minY / h).rounded(.down) * h, to: box.maxY, by: h) { for x in stride(from: (box.minX / w).rounded(.down) * w, to: box.maxX, by: w) { all.addPath(one, transform: .init(translationX: x, y: y)) } }
                var s = k; s.opacity *= shape.number("opacity", 1)
                if let stroke = shape.attributes["stroke"].flatMap(Painter.color) { s.stroke(all, with: .color(stroke), lineWidth: shape.number("stroke-width", 1)) }
                else { s.fill(all, with: .color(shape.attributes["fill"].flatMap(Painter.color) ?? .black)) }
            }
        }
    }

    private func write(_ n: SVGNode, in c: GraphicsContext) {
        let t = c.resolve(Text(n.text).font(Fonts.text(n.number("font-size", 12), .semibold)).kerning(n.number("letter-spacing")).foregroundColor(n.attributes["fill"].flatMap(Painter.color) ?? .black))
        let room = CGSize(width: 500, height: 100)
        c.draw(t, at: CGPoint(x: n.number("x"), y: n.number("y") - t.firstBaseline(in: room)), anchor: .topLeading)
    }

    static func color(_ s: String) -> Color? {
        guard s.hasPrefix("#") else { return nil }
        var h = String(s.dropFirst()); if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        return UInt32(h, radix: 16).map(Color.init(hex:))
    }

    private func paint(_ s: String, _ box: CGRect) -> Paint {
        if let c = Painter.color(s) { return .plain(.color(c)) }
        guard s.hasPrefix("url(#"), let d = Painter.shared[String(s.dropFirst(5).dropLast())] else { return .none }
        if d.name == "pattern" { return .pattern(d) }
        let stops = d.children.map { Gradient.Stop(color: (Painter.color($0.attributes["stop-color"] ?? "") ?? .black).opacity($0.number("stop-opacity", 1)), location: $0.number("offset")) }
        let at = { (x: Double, y: Double) in CGPoint(x: box.minX + x * box.width, y: box.minY + y * box.height) }
        if d.name == "radialGradient" { return .plain(.radialGradient(Gradient(stops: stops), center: at(0.5, 0.5), startRadius: 0, endRadius: box.width / 2)) }
        return .plain(.linearGradient(Gradient(stops: stops), startPoint: at(d.number("x1"), d.number("y1")), endPoint: at(d.number("x2", 1), d.number("y2"))))
    }

    private static func outline(_ n: SVGNode) -> Path? {
        switch n.name {
        case "rect":
            let r = CGRect(x: n.number("x"), y: n.number("y"), width: n.number("width"), height: n.number("height")), k = min(n.number("rx"), min(r.width, r.height) / 2)
            return k > 0 ? Path(roundedRect: r, cornerRadius: k, style: .circular) : Path(r)
        case "circle", "ellipse":
            let rx = n.number(n.name == "circle" ? "r" : "rx"), ry = n.number(n.name == "circle" ? "r" : "ry")
            return Path(ellipseIn: CGRect(x: n.number("cx") - rx, y: n.number("cy") - ry, width: rx * 2, height: ry * 2))
        case "line": return Path { $0.move(to: CGPoint(x: n.number("x1"), y: n.number("y1"))); $0.addLine(to: CGPoint(x: n.number("x2"), y: n.number("y2"))) }
        case "polygon":
            let v = SVG.numbers(n.attributes["points"] ?? "")
            return Path { p in p.addLines(stride(from: 0, to: v.count - 1, by: 2).map { CGPoint(x: v[$0], y: v[$0 + 1]) }); p.closeSubpath() }
        case "path":
            guard let list = SVG.path(n.attributes["d"] ?? "") else { return nil }
            return Path { p in
                for s in list {
                    switch s {
                    case let .move(x, y): p.move(to: CGPoint(x: x, y: y))
                    case let .line(x, y): p.addLine(to: CGPoint(x: x, y: y))
                    case let .quad(a, b, x, y): p.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: a, y: b))
                    case let .cubic(a, b, e, f, x, y): p.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: a, y: b), control2: CGPoint(x: e, y: f))
                    case .close: p.closeSubpath()
                    }
                }
            }
        default: return nil
        }
    }
}

/// Reading a drawing takes a moment, so each one is read once.
@MainActor enum DrawingStore {
    private static var kept: [String: SVGNode] = [:]
    static func node(_ svg: String) -> SVGNode? {
        if let n = kept[svg] { return n }
        if kept.count > 400 { kept = [:] }
        let n = SVG.parse("<g>\(svg)</g>"); kept[svg] = n
        return n
    }
}

/// The drawing of one block, as wide as it needs to be for the given height.
struct UnitView: View {
    let block: Block, isOn: Bool
    /// Positions of the knobs, 0 to 1; nil for the small pictures.
    var knobs: [Double]?
    let height: CGFloat
    var body: some View {
        let unit = UnitDrawing.of(block), list = knobs, node = DrawingStore.node(list == nil ? unit.svg() : unit.svg { list!.indices.contains($0) ? list![$0] : 0.5 }), on = isOn, scale = height / BoardLayout.drawingHeight
        Canvas { c, _ in
            guard let node else { return }
            var k = c; k.scaleBy(x: scale, y: scale)
            Painter(isOn: on).draw(node, in: k)
        }
        .frame(width: unit.width * scale, height: height)
        .saturation(on ? 1 : 0.3).colorMultiply(on ? .white : Color(white: 0.62))
        .accessibilityHidden(true)
    }
}
