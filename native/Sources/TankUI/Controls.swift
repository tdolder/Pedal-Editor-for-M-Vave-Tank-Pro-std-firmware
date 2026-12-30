import SwiftUI
import TankCore

private func at(_ angle: Double, _ radius: Double) -> CGPoint {
    let t = (angle - 90) * .pi / 180
    return CGPoint(x: 38 + radius * cos(t), y: 38 + radius * sin(t))
}

/// The drawing of the cream dial with the red pointer.
struct Dial: View {
    let fraction: Double
    /// Where zero lies when a value can go both ways.
    var zero: Double?
    let size: CGFloat
    var body: some View {
        Canvas { c, s in
            var c = c; c.scaleBy(x: s.width / 76, y: s.height / 76)
            func mark(_ f: Double, _ long: Bool, _ color: Color) {
                let a = -135 + 270 * f
                c.stroke(Path { $0.move(to: at(a, long ? 29 : 30.5)); $0.addLine(to: at(a, long ? 35.5 : 34.5)) }, with: .color(color), style: StrokeStyle(lineWidth: long ? 2.6 : 1.5, lineCap: .round))
            }
            for i in 0...10 { mark(Double(i) / 10, i % 5 == 0, i % 5 == 0 ? Palette.cream : Color(hex: 0x7B7F86)) }
            if let zero { mark(zero, true, Palette.accent) }
            c.fill(Path(ellipseIn: CGRect(x: 15, y: 17, width: 46, height: 46)), with: .color(.black.opacity(0.45)))
            c.translateBy(x: 38, y: 38); c.rotate(by: .degrees(-135 + 270 * fraction)); c.translateBy(x: -38, y: -38)
            let body = Path { p in
                p.move(to: CGPoint(x: 38, y: 10.5))
                p.addCurve(to: CGPoint(x: 42.6, y: 17), control1: CGPoint(x: 40.5, y: 10.5), control2: CGPoint(x: 41.8, y: 13))
                p.addLine(to: CGPoint(x: 45.5, y: 24))
                p.addArc(center: CGPoint(x: 38, y: 42), radius: 19.5, startAngle: .degrees(-67.38), endAngle: .degrees(247.38), clockwise: false)
                p.addLine(to: CGPoint(x: 33.4, y: 17))
                p.addCurve(to: CGPoint(x: 38, y: 10.5), control1: CGPoint(x: 34.2, y: 13), control2: CGPoint(x: 35.5, y: 10.5))
                p.closeSubpath()
            }
            c.fill(body, with: .color(Palette.cream)); c.stroke(body, with: .color(Color(hex: 0x0B0B0C)), lineWidth: 1.6)
            let grip = Path { p in
                p.move(to: CGPoint(x: 33.6, y: 23)); p.addLine(to: CGPoint(x: 32.4, y: 52))
                p.addQuadCurve(to: CGPoint(x: 43.6, y: 52), control: CGPoint(x: 38, y: 56.5)); p.addLine(to: CGPoint(x: 42.4, y: 23))
                p.addQuadCurve(to: CGPoint(x: 38, y: 13.4), control: CGPoint(x: 41.4, y: 14.5)); p.addQuadCurve(to: CGPoint(x: 33.6, y: 23), control: CGPoint(x: 34.6, y: 14.5))
                p.closeSubpath()
            }
            c.fill(grip, with: .color(Color(hex: 0xFFF4D6))); c.stroke(grip, with: .color(Color(hex: 0xB9A676)), lineWidth: 1)
            c.stroke(Path { $0.move(to: CGPoint(x: 38, y: 15)); $0.addLine(to: CGPoint(x: 38, y: 26)) }, with: .color(Color(hex: 0xC4301D)), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// The colours of the rings, as on the pedal: ACTIVE LED for the preset in use, THEME for the others. Orange and cream while these are not known.
struct Lights {
    var active = Palette.accent, other = Color(hex: 0xEFDFB4)
    /// As close as a screen comes to what the pedal shows, by the number of the theme.
    private static let themes: [UInt32] = [0x8B45FF, 0xFF8A1F, 0xFF3333, 0x3472FF, 0xFF5CB8, 0xF2DC5A, 0x2FD9EA]
    init(_ g: GeneralSettings? = nil) {
        guard let g else { return }
        active = Lights.colour(g)
        if Lights.themes.indices.contains(g.theme) { other = Color(hex: Lights.themes[g.theme]) }
    }
    static func colour(_ g: GeneralSettings) -> Color { Color(.sRGB, red: Double(g.colour[0]) / 255, green: Double(g.colour[1]) / 255, blue: Double(g.colour[2]) / 255) }
}
private struct LightsKey: EnvironmentKey { static let defaultValue = Lights() }
extension EnvironmentValues { var lights: Lights { get { self[LightsKey.self] } set { self[LightsKey.self] = newValue } } }

/// The footswitch with a ring of light in three parts. The preset on the pedal glows.
struct Footswitch: View {
    let isLit: Bool, size: CGFloat
    @Environment(\.lights) private var lights
    var body: some View {
        let light = lights.active, other = lights.other
        Canvas { c, s in
            var c = c; c.scaleBy(x: s.width / 200, y: s.height / 200)
            let middle = CGPoint(x: 100, y: 100), edge = Color(hex: 0x0B0C0D)
            func disc(_ r: Double) -> Path { Path(ellipseIn: CGRect(x: 100 - r, y: 100 - r, width: 2 * r, height: 2 * r)) }
            c.fill(disc(92), with: .color(edge)); c.stroke(disc(92), with: .color(Color(hex: 0x33373D)), lineWidth: 3)
            for start in [95.0, 215, 335] {
                let arc = Path { $0.addArc(center: middle, radius: 74, startAngle: .degrees(start), endAngle: .degrees(start + 110), clockwise: false) }
                c.stroke(arc, with: .color(isLit ? light : other.opacity(0.75)), lineWidth: 22)
                if isLit { c.stroke(arc, with: .color(.white.opacity(0.55)), lineWidth: 4) }
            }
            let nut = Path { p in
                p.addLines([(148.3, 112.9), (112.9, 148.3), (64.6, 135.4), (51.7, 87.1), (87.1, 51.7), (135.4, 64.6)].map { CGPoint(x: $0.0, y: $0.1) }); p.closeSubpath()
            }
            c.fill(nut, with: .color(Color(hex: 0x8B9097))); c.stroke(nut, with: .color(edge), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
            c.fill(disc(35), with: .color(Color(hex: 0xCFD1D3))); c.stroke(disc(35), with: .color(edge), lineWidth: 6)
        }
        .frame(width: size, height: size).shadow(color: isLit ? light.opacity(0.4) : .clear, radius: size * 0.22).accessibilityHidden(true)
    }
}

/// A dial you can turn: drag up or right for more, double-click for the normal value.
struct TurnDial: View {
    let label: String, shown: String
    let value: Int, low: Int, high: Int
    var normal: Int?
    let size: CGFloat
    /// On a page that scrolls under your finger: hold the dial for a moment before it turns, so that a swipe only scrolls.
    var waits = false
    /// `more` is true for every step after the first of one turn.
    let set: (_ value: Int, _ more: Bool) -> Void
    let hold: (Bool) -> Void
    @State private var from: Int?
    @State private var last = 0
    @GestureState private var active = false
    @Environment(\.unit) private var u
    @Environment(\.device) private var device

    private func fraction(_ v: Int) -> Double { high == low ? 0 : min(1, max(0, Double(v - low) / Double(high - low))) }

    var body: some View {
        Dial(fraction: fraction(value), zero: low < 0 && high > 0 ? fraction(0) : nil, size: size).contentShape(Rectangle())
            // On a touch screen from the first touch, so that a page around it does not scroll instead
            .gesture(waits ? nil : DragGesture(minimumDistance: device.isTouch ? 0 : 1).updating($active) { _, s, _ in s = true }.onChanged { g in
                if device.isTouch, from == nil, hypot(g.translation.width, g.translation.height) < 4 { return }
                turn(g.translation)
            })
            .overlay { if waits { HoldToTurn(turn: turn, end: letGo, twice: { if let normal { set(normal, false) } }) } }
            // Also when the drag is broken off by something else
            .onChange(of: active) { on in if !on { letGo() } }
            .onDisappear { if from != nil { hold(false) } }
            // A finger hides the value under the dial
            .overlay(alignment: .top) {
                if device.isTouch, from != nil {
                    VStack(spacing: 0) { Text(shown).font(Fonts.plate(26)); Text(label).font(Fonts.text(12, .medium)) }.lineLimit(1).foregroundColor(Palette.dark).padding(.horizontal, 14).padding(.vertical, 6).frame(minWidth: 76)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.cream)).shadow(color: .black.opacity(0.6), radius: 10, y: 6).fixedSize().alignmentGuide(.top) { $0[.bottom] + 22 }.allowsHitTesting(false)
                }
            }
            .simultaneousGesture(TapGesture(count: 2).onEnded { if !waits, let normal { set(normal, false) } })
            .accessibilityElement().accessibilityLabel(label).accessibilityValue(shown)
            .accessibilityAdjustableAction { d in set(min(high, max(low, value + (d == .increment ? 1 : -1))), false) }
    }
    @State private var moved = false

    private func letGo() { from = nil; moved = false; hold(false) }
    private func turn(_ by: CGSize) {
        let start = from ?? value
        if from == nil { from = start; last = start; hold(true) }
        let n = min(high, max(low, start + Int((Double(by.width - by.height) * Double(high - low) / Double(device.isTouch ? 200 : 160 * u)).rounded())))
        if n != last { let first = last == start && !moved; moved = true; last = n; set(n, !first) }
    }
}

/// Turns after holding for a moment. SwiftUI's own long press keeps a page from scrolling, UIKit's lets a swipe through.
#if canImport(UIKit)
private struct HoldToTurn: UIViewRepresentable {
    let turn: (CGSize) -> Void, end: () -> Void, twice: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UIView {
        let view = UIView(), press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.press(_:)))
        press.minimumPressDuration = 0.15; press.allowableMovement = 8; view.addGestureRecognizer(press)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap)); tap.numberOfTapsRequired = 2; view.addGestureRecognizer(tap)
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { context.coordinator.now = self; view.isUserInteractionEnabled = context.environment.isEnabled }

    @MainActor final class Coordinator: NSObject {
        var now: HoldToTurn
        private var start = CGPoint.zero
        init(_ now: HoldToTurn) { self.now = now }
        @objc func press(_ g: UILongPressGestureRecognizer) {
            let p = g.location(in: nil)
            switch g.state {
            case .began: start = p; now.turn(.zero)
            case .changed: now.turn(CGSize(width: p.x - start.x, height: p.y - start.y))
            case .ended, .cancelled, .failed: now.end()
            default: break
            }
        }
        @objc func tap() { now.twice() }
    }
}
#else
private struct HoldToTurn: View {
    let turn: (CGSize) -> Void, end: () -> Void, twice: () -> Void
    var body: some View { EmptyView() }
}
#endif

/// A small field for a number; it counts after Return or when you leave it.
struct NumberField: View {
    let label: String, value: Int
    var isCentered = false
    /// The value right after `set`, which may have limited or refused the number.
    let now: () -> Int
    let set: (Int) -> Void
    @State private var text = ""
    @State private var focused = false
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        Field(text: $text, label: label, face: .mono, size: 14 * u, isNumber: true, isCentered: isCentered, onFocus: { on in focused = on; if !on { commit() } }, onReturn: { commit(); if device.isTouch { Field.leave() } }).frame(width: 40 * u)
            .onAppear { text = "\(value)" }
            .onChange(of: value) { v in if !focused { text = "\(v)" } }
    }
    private func commit() { if let n = Int(text.trimmingCharacters(in: .whitespaces)), n != value { set(n) }; text = "\(now())" }
}

/// A field to search a list.
struct SearchField: View {
    @Binding var text: String
    let prompt: String, label: String
    var onFocus: (Bool) -> Void = { _ in }
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        Field(text: $text, prompt: prompt, label: label, size: (device == .phone ? 16 : 13) * u, height: device.field * u, onFocus: onFocus, onReturn: device.isTouch ? Field.leave : {}).padding(.horizontal, 9 * u)
            .background(RoundedRectangle(cornerRadius: 6 * u).fill(Palette.back)).overlay(RoundedRectangle(cornerRadius: 6 * u).strokeBorder(Palette.field))
    }
}
