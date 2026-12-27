import SwiftUI
import TankCore

private let edge = Color(hex: 0x17120F)

/// The metal board, the patch cables and the INPUT and OUTPUT plates; the pedals lie on top of it.
private struct BoardArt: View {
    let layout: BoardLayout
    private static let cords: [Color] = [0xEEB544, 0xE2603F, 0x5FA8B5, 0xF0DFB8].map(Color.init(hex:))

    var body: some View {
        let l = layout, plates = UnitDrawing.plates.map(DrawingStore.node)
        Canvas { context, _ in
            var c = context; c.scaleBy(x: l.scale, y: l.scale)
            let w = l.width, h = l.height, round = { (n: CGFloat) in StrokeStyle(lineWidth: n, lineCap: .round) }
            let frame = Path(roundedRect: CGRect(x: 3, y: 3, width: w - 6, height: h - 6), cornerRadius: 13, style: .circular)
            c.fill(frame, with: .color(Color(hex: 0x2F3237))); c.stroke(frame, with: .color(edge), lineWidth: 3)
            let slat = (h - 22) / Double(l.rows * 3)
            for i in 0..<(l.rows * 3) {
                let y = 11 + Double(i) * slat, p = Path(roundedRect: CGRect(x: 11, y: y + 3, width: w - 22, height: slat - 6), cornerRadius: 5, style: .circular)
                c.fill(p, with: .color(Color(hex: 0x5D6168))); c.stroke(p, with: .color(edge), lineWidth: 2)
                c.stroke(Path { $0.move(to: CGPoint(x: 20, y: y + 8)); $0.addLine(to: CGPoint(x: w - 20, y: y + 8)) }, with: .color(Color(hex: 0x777B83)), style: round(2))
            }
            func cord(_ p: Path, _ color: Color, _ width: CGFloat = 5.5) { c.stroke(p, with: .color(edge), style: round(width + 4)); c.stroke(p, with: .color(color), style: round(width)) }
            func metal(_ r: CGRect, _ radius: CGFloat) { let p = Path(roundedRect: r, cornerRadius: radius, style: .circular); c.fill(p, with: .color(Color(hex: 0xC9C8C3))); c.stroke(p, with: .color(edge), lineWidth: 2.2) }
            for (i, cable) in l.cables.enumerated() { cord(BoardArt.path(cable), BoardArt.cords[i % BoardArt.cords.count]) }
            for cable in l.cables { for p in [cable.from, cable.to] { metal(CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12), 2.5) } }
            for (x, y, plate, side) in [(12.0, l.inputY, plates[0], -1.0), (w - 58, l.outputY, plates[1], 1.0)] {
                if let plate { var k = c; k.translateBy(x: x, y: y - 40); k.scaleBy(x: 0.8, y: 0.8); Painter().draw(plate, in: k) }
                // The guitar cable leaves the board, so it is painted past the edge and cut off there.
                let cx = x + 23
                cord(Path { $0.move(to: CGPoint(x: cx, y: y + 14)); $0.addCurve(to: CGPoint(x: cx + side * 48, y: y + 62), control1: CGPoint(x: cx, y: y + 46), control2: CGPoint(x: cx + side * 8, y: y + 58)) }, Color(hex: 0x33353A), 6.5)
                metal(CGRect(x: cx - 6, y: y - 6, width: 12, height: 23), 4)
                c.stroke(Path { $0.move(to: CGPoint(x: cx - 6, y: y + 6)); $0.addLine(to: CGPoint(x: cx + 6, y: y + 6)) }, with: .color(edge), style: round(2))
            }
        }
        .accessibilityHidden(true)
    }

    private static func path(_ cable: BoardLayout.Cable) -> Path {
        let a = cable.from.x, b = cable.to.x, y = cable.from.y, end = cable.to.y
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
        return Path { p in
            p.move(to: pt(a, y))
            if let m = cable.turn {
                // Around the end of the row, back between the rows and into the first pedal below
                let c = 14.0
                p.addLine(to: pt(a + 6, y)); p.addQuadCurve(to: pt(a + 6 + c, y + c), control: pt(a + 6 + c, y)); p.addLine(to: pt(a + 6 + c, m - c))
                p.addQuadCurve(to: pt(a + 6, m), control: pt(a + 6 + c, m)); p.addLine(to: pt(b + c - 6, m)); p.addQuadCurve(to: pt(b - 6, m + c), control: pt(b - 6, m))
                p.addLine(to: pt(b - 6, end - c)); p.addQuadCurve(to: pt(b + c - 6, end), control: pt(b - 6, end)); p.addLine(to: pt(b, end))
                return
            }
            let m = (a + b) / 2, g = b - a
            if g < 60 {
                p.addCurve(to: pt(m, y + 34), control1: pt(a + 9, y + 2), control2: pt(a + 1, y + 34))
                p.addCurve(to: pt(b, y), control1: pt(2 * m - a - 1, y + 34), control2: pt(b - 9, y + 2))
            } else {
                p.addCurve(to: pt(m, y + 26), control1: pt(a + g * 0.3, y), control2: pt(a + g * 0.2, y + 26))
                p.addCurve(to: pt(b, y), control1: pt(2 * m - a - g * 0.2, y + 26), control2: pt(b - g * 0.3, y))
            }
        }
    }
}

/// The pedalboard. Click a pedal for its settings, its footswitch to turn it on or off, or drag it to another place.
struct BoardView: View {
    let layout: BoardLayout
    @ObservedObject var session: Session
    let editor: Editor

    static func layout(_ blocks: [Block], room: CGFloat, most: CGFloat) -> BoardLayout {
        BoardLayout(blocks: blocks, drawings: Dictionary(uniqueKeysWithValues: Block.allCases.map { ($0, UnitDrawing.of($0).width) }), room: room, most: most)
    }

    /// The footswitch in the drawing: distance from the middle and the bottom, and its size.
    private static func pedalSwitch(_ b: Block, _ width: Double) -> (x: Double, bottom: Double, w: Double, h: Double) {
        switch b {
        case .wah: return (width / 2, 8, 100, 36)
        case .amp: return (width - 8 - 29, 10, 58, 56)
        case .cab: return (width / 2, 8, 96, 42)
        default: return (width / 2, 2, 64, 50)
        }
    }

    var body: some View {
        let z = layout.scale
        ZStack(alignment: .topLeading) {
            BoardArt(layout: layout)
            ForEach(layout.items, id: \.block) { pedal($0, z).offset(x: $0.x * z, y: $0.y * z) }
        }
        .frame(width: layout.width * z, height: layout.height * z, alignment: .topLeading).clipped()
    }

    private func pedal(_ item: BoardLayout.Item, _ z: Double) -> some View {
        let b = item.block, preset = editor.now, t = session.texts, model = preset.model(b), list = Catalog.standard.parameters(b, model: model, t)
        let name = Catalog.standard.modelName(b, model: model, names: editor.names, t), chosen = b == session.block, s = BoardView.pedalSwitch(b, item.width), title = t("block." + b.code)
        return UnitView(block: b, isOn: preset.isOn(b), knobs: list.enumerated().map { $1.fraction(preset.value(b, $0)) }, height: BoardLayout.pedalHeight * z)
            .contentShape(Rectangle())
            .onTapGesture { session.choose(b) }
            .help(name).accessibilityElement().accessibilityLabel("\(title), \(name)").accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton).accessibilityAction { session.choose(b) }
            .draggable("tank-block:\(b.rawValue)")
            .dropDestination(for: String.self) { items, _ in
                guard session.isReady, let n = items.first?.split(separator: ":"), n.count == 2, n[0] == "tank-block", let from = Int(n[1]).flatMap(Block.init) else { return false }
                editor.move(from, to: b); return true
            }
            .overlay { if chosen { RoundedRectangle(cornerRadius: 17 * z).strokeBorder(.white, lineWidth: 3 * z).padding(EdgeInsets(top: -5 * z, leading: -5 * z, bottom: -4 * z, trailing: -4 * z)).allowsHitTesting(false) } }
            .overlay(alignment: .topLeading) {
                Button { editor.toggle(b) } label: { Color.clear.contentShape(Rectangle()) }
                    .buttonStyle(.plain).frame(width: s.w * z, height: s.h * z).offset(x: (s.x - s.w / 2) * z, y: (BoardLayout.pedalHeight - s.bottom - s.h) * z)
                    .disabled(!session.isReady).help(t(preset.isOn(b) ? "turn.off" : "turn.on")).accessibilityLabel(t("onoff", title)).accessibilityValue(t(preset.isOn(b) ? "on" : "off"))
            }
    }
}
