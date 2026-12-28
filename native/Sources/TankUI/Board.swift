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

/// A pedal that is being dragged. Apart from the session, so that a movement draws only the pedal in your hand and the line.
@MainActor public final class Hand: ObservableObject {
    @Published public internal(set) var block: Block?
    /// The middle of the pedal in your hand, in points on the board.
    @Published var place = CGPoint.zero
    @Published public internal(set) var slot: BoardLayout.Slot?
    private var grip = CGSize.zero
    /// Under a finger you would not see the pedal, so there it hangs above it.
    private var isTouch = false
    /// Where the board is in the window; not published, only for the check that drags pedals.
    public internal(set) var frame: CGRect?, layout: BoardLayout?

    func take(_ item: BoardLayout.Item, at p: CGPoint, on l: BoardLayout, isTouch: Bool) {
        self.isTouch = isTouch; let z = l.scale; grip = CGSize(width: (item.x + item.width / 2) * z - p.x, height: (item.y + BoardLayout.pedalHeight / 2) * z - p.y); block = item.block
    }
    /// `p` is the pointer on the board.
    public func move(to p: CGPoint, on l: BoardLayout) {
        guard let item = l.items.first(where: { $0.block == block }) else { return drop() }
        let z = l.scale, w = item.width * z / 2, h = BoardLayout.pedalHeight * z / 2, c = CGPoint(x: p.x + grip.width, y: p.y + grip.height)
        if isTouch {
            // Only the finger decides
            place = CGPoint(x: c.x, y: p.y - h - 26)
            let new = l.slot(x: p.x / z, y: p.y / z); if new != slot { slot = new }
            return
        }
        place = CGPoint(x: min(l.width * z - w, max(w, c.x)), y: min(l.height * z - h, max(h, c.y)))
        // The middle of the pedal decides, as long as the pointer is near the board
        let new = l.slot(x: p.x / z, y: p.y / z) == nil ? nil : l.slot(x: place.x / z, y: place.y / z); if new != slot { slot = new }
    }
    func drop() { block = nil; slot = nil; grip = .zero }
}

/// The pedal in your hand and the line that shows where it will land.
private struct HandView: View {
    @ObservedObject var hand: Hand
    let layout: BoardLayout, z: Double
    let unit: (Block) -> UnitView

    var body: some View {
        if let b = hand.block {
            ZStack(alignment: .topLeading) {
                unit(b).shadow(color: .black.opacity(0.6), radius: 8 * z, y: 5 * z).opacity(0.8).position(hand.place)
                // On top of the pedal, which would hide it just where it lands
                if let s = hand.slot {
                    Capsule().fill(Palette.accent).overlay(Capsule().stroke(edge, lineWidth: 1.5 * z)).shadow(color: Palette.accent, radius: 5 * z).frame(width: 6 * z, height: (BoardLayout.pedalHeight + 12) * z)
                        .position(x: s.x * z, y: (s.y + BoardLayout.pedalHeight / 2) * z)
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// Dims the place that the pedal in your hand comes from.
private struct Lifted: ViewModifier {
    let isUp: Bool
    func body(content: Content) -> some View { content.opacity(isUp ? 0.25 : 1) }
}

/// The pedalboard. Click a pedal for its settings, its footswitch to turn it on or off, or drag it to another place.
struct BoardView: View {
    let layout: BoardLayout
    @ObservedObject var session: Session
    let editor: Editor
    /// The second tap on a pedal turns it on or off.
    var tapsSwitch = false
    @Environment(\.device) private var device
    /// Only changes when a pedal is picked up or put down.
    @State private var up: Block?
    @GestureState private var isDragging = false

    static func layout(_ blocks: [Block], room: CGFloat, most: CGFloat) -> BoardLayout {
        BoardLayout(blocks: blocks, drawings: widths, room: room, most: most)
    }
    static let widths = Dictionary(uniqueKeysWithValues: Block.allCases.map { ($0, UnitDrawing.of($0).width) })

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
        .overlay(alignment: .topLeading) { HandView(hand: session.hand, layout: layout, z: z) { drawing($0, z) } }
        .coordinateSpace(name: "board")
        .background { GeometryReader { g in let _ = note(g.frame(in: .global)); Color.clear } }
        // Also when the drag is broken off by something else
        .onChange(of: isDragging) { on in if !on { letGo() } }
        .onDisappear { if up != nil { letGo() } }
    }

    private func note(_ f: CGRect) { session.hand.frame = f; session.hand.layout = layout }
    private func letGo() { up = nil; session.hand.drop(); editor.isTurning = false }

    private func drag(_ item: BoardLayout.Item) -> some Gesture {
        DragGesture(minimumDistance: device.isTouch ? 9 : 4, coordinateSpace: .named("board")).updating($isDragging) { _, s, _ in s = true }
            .onChanged { g in
                guard session.isReady else { return }
                if up == nil { up = item.block; editor.isTurning = true; session.hand.take(item, at: g.startLocation, on: layout, isTouch: device.isTouch) }
                session.hand.move(to: g.location, on: layout)
            }
            .onEnded { _ in
                let b = up, slot = session.hand.slot; letGo()
                if let b, let slot, session.isReady { withAnimation(.easeOut(duration: 0.18)) { editor.move(b, toSlot: slot.index) } }
            }
    }

    private func drawing(_ b: Block, _ z: Double) -> UnitView {
        let preset = editor.now, list = Catalog.standard.parameters(b, model: preset.model(b), session.texts)
        return UnitView(block: b, isOn: preset.isOn(b), knobs: list.enumerated().map { $1.fraction(preset.value(b, $0)) }, height: BoardLayout.pedalHeight * z)
    }

    private func pedal(_ item: BoardLayout.Item, _ z: Double) -> some View {
        let b = item.block, preset = editor.now, t = session.texts, model = preset.model(b)
        let name = Catalog.standard.modelName(b, model: model, names: editor.names, t), chosen = b == session.block, s = BoardView.pedalSwitch(b, item.width), title = t("block." + b.code)
        return drawing(b, z).opacity(tapsSwitch && !preset.isOn(b) ? 0.5 : 1)
            // Clearly off, while you can still see which pedal it is
            .background { if tapsSwitch && !preset.isOn(b) { RoundedRectangle(cornerRadius: 11 * z).fill(Color(hex: 0x141518)).padding(EdgeInsets(top: 1 * z, leading: 1 * z, bottom: 5 * z, trailing: 1 * z)) } }
            .contentShape(Rectangle())
            .onTapGesture { if tapsSwitch && chosen { if session.isReady { editor.toggle(b) } } else { session.choose(b) } }
            .help(name).accessibilityElement().accessibilityLabel("\(title), \(name)").accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton).accessibilityAction { session.choose(b) }
            .overlay { if chosen { RoundedRectangle(cornerRadius: 17 * z).strokeBorder(.white, lineWidth: 3 * z).padding(EdgeInsets(top: -5 * z, leading: -5 * z, bottom: -4 * z, trailing: -4 * z)).allowsHitTesting(false) } }
            .overlay(alignment: .topLeading) {
                // Too small for a finger on the board of a phone
                if device != .phone { Button { editor.toggle(b) } label: { Color.clear.contentShape(Rectangle()) }
                    .buttonStyle(.plain).frame(width: s.w * z, height: s.h * z).offset(x: (s.x - s.w / 2) * z, y: (BoardLayout.pedalHeight - s.bottom - s.h) * z)
                    .disabled(!session.isReady).help(t(preset.isOn(b) ? "turn.off" : "turn.on")).accessibilityLabel(t("onoff", title)).accessibilityValue(t(preset.isOn(b) ? "on" : "off")) }
            }
            .modifier(Lifted(isUp: up == b))
            .highPriorityGesture(drag(item))
    }
}
