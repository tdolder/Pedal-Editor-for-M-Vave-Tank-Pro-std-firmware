import CoreText
import SwiftUI

/// Everything is designed at 1400 by 760 and scales with the window; `unit` is one design pixel.
private struct UnitKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues { var unit: CGFloat { get { self[UnitKey.self] } set { self[UnitKey.self] = newValue } } }

/// What the screens are used on. The Mac has a mouse; fingers need larger buttons.
enum Device {
    case mac, pad, phone
    static var here: Device {
        #if os(iOS)
        return .pad
        #else
        return .mac
        #endif
    }
    var isTouch: Bool { self != .mac }
    /// The height of a button, of a line in a list and of a field.
    var button: CGFloat { self == .mac ? 32 : self == .pad ? 40 : 36 }
    var line: CGFloat { self == .mac ? 28 : self == .pad ? 38 : 40 }
    var field: CGFloat { self == .mac ? 30 : 38 }
}
private struct DeviceKey: EnvironmentKey { static let defaultValue = Device.here }
/// An iPad held upright: the presets lie above the board instead of beside it.
private struct TallKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues { var isTall: Bool { get { self[TallKey.self] } set { self[TallKey.self] = newValue } } }
extension EnvironmentValues { var device: Device { get { self[DeviceKey.self] } set { self[DeviceKey.self] = newValue } } }

extension Color {
    init(hex: UInt32) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}

enum Palette {
    static let back = Color(hex: 0x0D0E10), panel = Color(hex: 0x15171A), raised = Color(hex: 0x1B1D21), chosen = Color(hex: 0x22252A)
    static let hair = Color(hex: 0x2A2D32), line = Color(hex: 0x3A3E45), field = Color(hex: 0x6B7078)
    static let ink = Color(hex: 0xF1F2F3), soft = Color(hex: 0xA3A8AF), accent = Color(hex: 0xFF7A45), onAccent = Color(hex: 0x190A03)
    static let cream = Color(hex: 0xF1DFB4), dark = Color(hex: 0x201D18), lamp = Color(hex: 0xFF5A36), lampOff = Color(hex: 0x5A3A33)
}

public enum Fonts {
    /// Makes the fonts of the editor known; without them the app shows the system font.
    public static func register(in folder: URL?) {
        for name in ["geist", "geist-mono", "londrina"] {
            if let url = folder?.appendingPathComponent(name + ".ttf") { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        }
    }
    static func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .custom("Geist", fixedSize: size).weight(weight) }
    static func mono(_ size: CGFloat) -> Font { .custom("Geist Mono", fixedSize: size).weight(.medium) }
    static func plate(_ size: CGFloat) -> Font { .custom("LondrinaSolid-Regular", fixedSize: size) }
}

/// The buttons of the editor: an outline, or orange for the main action.
struct EditorButton: ButtonStyle {
    var main = false
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(Fonts.text((device == .phone ? 14 : 13) * u, main ? .semibold : .medium)).lineLimit(1).fixedSize()
            .padding(.horizontal, 12 * u).frame(minHeight: device.button * u)
            .foregroundColor(main ? Palette.onAccent : Palette.ink)
            .background(RoundedRectangle(cornerRadius: 7 * u).fill(main ? Palette.accent : c.isPressed ? Palette.hair : .clear))
            .overlay(RoundedRectangle(cornerRadius: 7 * u).strokeBorder(main ? .clear : Palette.line))
            .opacity(main && c.isPressed ? 0.8 : 1).contentShape(Rectangle())
    }
}

struct Panel: ViewModifier {
    @Environment(\.unit) private var u
    func body(content: Content) -> some View { content.background(RoundedRectangle(cornerRadius: 10 * u).fill(Palette.panel)) }
}
extension View { func panel() -> some View { modifier(Panel()) } }

/// The cream name plate.
struct Plate<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.unit) private var u
    var body: some View {
        content.foregroundColor(Palette.dark).padding(.horizontal, 13 * u)
            .background(RoundedRectangle(cornerRadius: 8 * u).fill(Palette.cream))
            .overlay(RoundedRectangle(cornerRadius: 8 * u).strokeBorder(Color(hex: 0x0B0B0C), lineWidth: 2 * u))
    }
}

/// Things next to each other; on a phone under each other.
struct Across<Content: View>: View {
    var alignment = VerticalAlignment.top, spacing: CGFloat = 12
    @ViewBuilder let content: Content
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        if device == .phone { VStack(alignment: .leading, spacing: spacing * u) { content } } else { HStack(alignment: alignment, spacing: spacing * u) { content } }
    }
}

/// Buttons in a row; on a phone they go on in the next row when the line is full.
struct Row<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder let content: Content
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        if device == .phone { Flow(gap: spacing * u) { content } } else { HStack(spacing: spacing * u) { content } }
    }
}
struct Flow: Layout {
    let gap: CGFloat
    private func places(_ width: CGFloat, _ views: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, high: CGFloat = 0, wide: CGFloat = 0
        for v in views {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += high + gap; high = 0 }
            points.append(CGPoint(x: x, y: y)); x += s.width + gap; high = max(high, s.height); wide = max(wide, x - gap)
        }
        return (points, CGSize(width: wide, height: y + high))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { places(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, places(bounds.width + 0.5, subviews).points) { v.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified) }
    }
}

/// A fixed width, or on a phone all the width there is.
private struct Wide: ViewModifier {
    let width: CGFloat
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    func body(content: Content) -> some View { if device == .phone { content.frame(maxWidth: .infinity) } else { content.frame(width: width * u) } }
}
/// A list that scrolls by itself needs a height on a phone, because there the whole page scrolls.
private struct Tall: ViewModifier {
    let height: CGFloat
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    func body(content: Content) -> some View { content.frame(height: device == .phone ? height * u : nil) }
}
extension View {
    func wide(_ width: CGFloat) -> some View { modifier(Wide(width: width)) }
    func tallOnPhone(_ height: CGFloat) -> some View { modifier(Tall(height: height)) }
}
