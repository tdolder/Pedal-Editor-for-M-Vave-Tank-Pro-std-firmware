import CoreText
import SwiftUI

/// Everything is designed at 1400 by 760 and scales with the window; `unit` is one design pixel.
private struct UnitKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues { var unit: CGFloat { get { self[UnitKey.self] } set { self[UnitKey.self] = newValue } } }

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
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(Fonts.text(13 * u, main ? .semibold : .medium)).lineLimit(1).fixedSize()
            .padding(.horizontal, 12 * u).frame(minHeight: 32 * u)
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
