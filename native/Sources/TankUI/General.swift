#if os(macOS)
import AppKit
#endif
import SwiftUI
import TankCore

/// The settings of the pedal itself. The page follows the pedal, and what you change here goes to the pedal at once.
struct GeneralPage: View {
    @ObservedObject var session: Session
    let editor: Editor
    @State private var band = 0
    @State private var measured = false
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    @Environment(\.isTall) private var isTall
    var body: some View {
        let t = session.texts
        Sheet(title: t("general"), session: session) {} content: {
            if !editor.canWrite { Text(t("gen.fw", editor.firmware)).fixedSize(horizontal: false, vertical: true) }
            else if let g = editor.generalSettings {
                VStack(alignment: .leading, spacing: 10 * u) {
                    Quiet(t("gen.follows") + (device == .phone ? " " + t("gen.hold") : ""))
                    if isTall {
                        equalizer(g, t).frame(minHeight: 320 * u, maxHeight: 560 * u)
                        Group { usb(g, t); Across(spacing: 10) { right(g, t); tails(g, t); mute(g, t) }; Across(spacing: 10) { tempo(g, t); input(g, t) }; Across(spacing: 10) { lamps(g, t); theme(g, t) } }.fixedSize(horizontal: false, vertical: true)
                    } else if device == .phone { equalizer(g, t); usb(g, t); right(g, t); tails(g, t); tempo(g, t); input(g, t); lamps(g, t); theme(g, t); mute(g, t) } else {
                        // In a low window the page scrolls, rather than pushing the menu out of view.
                        ViewThatFits(in: .vertical) { wide(g, t); ScrollView { wide(g, t) } }
                    }
                    // What the pedal has but this app cannot reach, so nobody keeps looking for it.
                    HStack { Quiet(t("gen.pedalOnly")); Spacer(); Button { measure() } label: { Text(measured ? t("gen.measured") : t("gen.measure")).padding(.horizontal, 10 * u) }.buttonStyle(Part(isChosen: true, height: 24)).fixedSize().disabled(!session.isReady) }
                }
            } else { Text(t("gen.none")).fixedSize(horizontal: false, vertical: true) }
        }
    }

    /// Only in this test version.
    private func measure() {
        Task {
            guard let r = await editor.measureGeneral() else { return }
            #if os(macOS)
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(r, forType: .string)
            #endif
            measured = true
        }
    }

    private func wide(_ g: GeneralSettings, _ t: Texts) -> some View {
        HStack(alignment: .top, spacing: 12 * u) {
            VStack(spacing: 10 * u) { equalizer(g, t); Across(spacing: 10) { tempo(g, t); input(g, t) }.fixedSize(horizontal: false, vertical: true) }.frame(minWidth: 480 * u)
            VStack(spacing: 10 * u) { usb(g, t); Across(spacing: 10) { right(g, t).frame(width: 174 * u); tails(g, t); mute(g, t).frame(width: 148 * u) }.fixedSize(horizontal: false, vertical: true); Across(spacing: 10) { lamps(g, t); theme(g, t) }.fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func equalizer(_ g: GeneralSettings, _ t: Texts) -> some View {
        // The EQ screen of the pedal has no cuts, so they only show when one is set.
        let b = g.bands[band], hasCuts = g.lowCut != nil || g.highCut != nil
        return Setting {
            HStack { Heading(t("gen.eq")); Spacer(); toggle(g.isEQOn, t("gen.eq"), t) { editor.setEQ(!g.isEQOn) } }
            Quiet(t("gen.eqHelp") + (g.isEQOn ? "" : " " + t("gen.eqOff")))
            VStack(spacing: (device == .phone ? 12 : 8) * u) {
                Curve(settings: g, chosen: band).frame(minHeight: (device == .phone ? 120 : 60) * u, maxHeight: device == .phone ? 170 * u : .infinity)
                HStack(spacing: 6 * u) {
                    ForEach(0..<4, id: \.self) { n in Button { band = n } label: { Text(t("gen.band", n + 1)).frame(maxWidth: .infinity) }.buttonStyle(Part(isChosen: n == band)).accessibilityAddTraits(n == band ? .isSelected : []) }
                }
                HStack(alignment: .top, spacing: 0) {
                    turn(t("gen.freq"), hertz(b.frequency, t), step(b.frequency), 0, Self.steps) { editor.setFrequency(band, hertz(at: $0)) }
                    turn(t("gen.gain"), decibel(b.gain), b.gain, GeneralSettings.gains.lowerBound, GeneralSettings.gains.upperBound, normal: 0) { editor.setGain(band, $0) }
                    turn("Q", String(format: "%.1f", b.q).replacingOccurrences(of: ".", with: t("decimal")), Int((b.q * 10).rounded()), GeneralSettings.qs.lowerBound, 50, normal: 7) { editor.setQ(band, $0) }
                    if device != .phone, hasCuts { cuts(g, t) }
                }
                if device == .phone, hasCuts { HStack(alignment: .top, spacing: 0) { cuts(g, t) } }
                if hasCuts { Quiet(t("gen.cutsOnly")) }
            }
            .opacity(g.isEQOn ? 1 : 0.5)
        }
    }
    @ViewBuilder private func cuts(_ g: GeneralSettings, _ t: Texts) -> some View {
        dial(t("gen.low"), g.lowCut.map { hertz($0, t) } ?? t("off"), g.lowCut.map { place($0, 20, 1000) } ?? 0)
        dial(t("gen.high"), g.highCut.map { hertz($0, t) } ?? t("off"), g.highCut.map { place($0, 1000, 20000) } ?? 1)
    }
    private func place(_ v: Int, _ low: Double, _ high: Double) -> Double { min(1, max(0, log(max(Double(v), 1) / low) / log(high / low))) }
    private func hertz(_ v: Int, _ t: Texts) -> String {
        if v < 1000 { return "\(v) Hz" }
        let s = String(format: v % 1000 == 0 ? "%.0f" : v % 100 == 0 ? "%.1f" : "%.2f", Double(v) / 1000); return s.replacingOccurrences(of: ".", with: t("decimal")) + " kHz"
    }
    private func dial(_ name: String, _ shown: String, _ f: Double) -> some View {
        VStack(spacing: 0) {
            Dial(fraction: min(1, max(0, f)), size: 66 * u)
            Text(shown).font(Fonts.mono(13 * u)).lineLimit(1).fixedSize().frame(height: 18 * u); Text(name).font(Fonts.text(12 * u)).foregroundColor(Palette.soft).lineLimit(1).fixedSize().frame(height: 16 * u)
        }
        .frame(maxWidth: .infinity).accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(shown)
    }

    /// Frequencies lie on the dial as they do in the drawing: every octave takes the same turn.
    private static let steps = 200
    private func step(_ hz: Int) -> Int { Int((place(hz, 20, 20000) * Double(Self.steps)).rounded()) }
    private func hertz(at n: Int) -> Int {
        let f = 20 * pow(1000, Double(n) / Double(Self.steps)), r = f < 100 ? 1.0 : f < 1000 ? 10 : 100
        return Int((f / r).rounded() * r)
    }
    private func turn(_ name: String, _ shown: String, _ v: Int, _ low: Int, _ high: Int, normal: Int? = nil, of whole: String? = nil, size: CGFloat = 66, _ set: @escaping (Int) -> Void) -> some View {
        VStack(spacing: 0) {
            TurnDial(label: whole.map { "\($0), \(name)" } ?? name, shown: shown, value: v, low: low, high: high, normal: normal, size: size * u, waits: device == .phone, set: { n, _ in set(n) }) { editor.isTurning = $0 }
            Text(shown).font(Fonts.mono(13 * u)).lineLimit(1).fixedSize().frame(height: 18 * u); Text(name).font(Fonts.text(12 * u)).foregroundColor(Palette.soft).lineLimit(1).fixedSize().frame(height: 16 * u)
        }
        .frame(maxWidth: .infinity).disabled(!session.isReady).id("\(name)\(band)")
    }

    private func usb(_ g: GeneralSettings, _ t: Texts) -> some View {
        Setting {
            HStack(alignment: .top, spacing: 10 * u) {
                VStack(alignment: .leading, spacing: 10 * u) { Heading(t("gen.usb")); choice((0...3).map { t("gen.usb\($0)") }, g.usb, t) { editor.setUSB($0) }; if (0...3).contains(g.usb) { Quiet(t("gen.usbHelp\(g.usb)")) } }.frame(maxWidth: .infinity, alignment: .leading)
                turn(t("gen.level"), "\(g.usbLevel)", g.usbLevel, 0, 100, normal: 50, of: t("gen.usb")) { editor.setUSBLevel($0) }.fixedSize()
            }
        }
    }
    private func right(_ g: GeneralSettings, _ t: Texts) -> some View { Setting { Heading(t("gen.right")); choice((0...2).map { t("gen.right\($0)") }, g.right, t, GeneralSettings.rights) { editor.setRight($0) } } }
    private func tails(_ g: GeneralSettings, _ t: Texts) -> some View { Setting { Heading(t("gen.tails")); choice((0...2).map { t("gen.tails\($0)") }, g.tails, t) { editor.setTails($0) }; if (0...2).contains(g.tails) { Quiet(t("gen.tailsHelp\(g.tails)")) } } }
    private func tempo(_ g: GeneralSettings, _ t: Texts) -> some View {
        Setting {
            HStack(alignment: .top, spacing: 10 * u) {
                VStack(alignment: .leading, spacing: 8 * u) { Heading(t("gen.tempo")); if g.tempo != nil { toggle(g.isSynced, t("gen.tempo"), t) { editor.setGlobalSync(!g.isSynced) } } else { state(false, t) }; Quiet(t(g.isSynced ? "gen.tempoOn" : "gen.tempoOff")) }.frame(maxWidth: .infinity, alignment: .leading)
                if let n = g.tempo { turn("BPM", "\(n)", n, GeneralSettings.tempos.lowerBound, GeneralSettings.tempos.upperBound, of: t("gen.tempo")) { editor.setGlobalTempo($0) }.fixedSize() }
            }
        }
    }
    private func input(_ g: GeneralSettings, _ t: Texts) -> some View {
        Setting { HStack(alignment: .top, spacing: 10 * u) { VStack(alignment: .leading, spacing: 8 * u) { Heading(t("gen.input")); Quiet(t("gen.inputHelp")) }.frame(maxWidth: .infinity, alignment: .leading); turn(t("gen.level"), decibel(g.inputGain), g.inputGain, GeneralSettings.inputs.lowerBound, GeneralSettings.inputs.upperBound, normal: 0, of: t("gen.input")) { editor.setInputGain($0) }.fixedSize() } }
    }
    private func decibel(_ v: Int) -> String { (v > 0 ? "+" : "") + "\(v) dB" }
    private func lamps(_ g: GeneralSettings, _ t: Texts) -> some View {
        Setting {
            Heading(t("gen.lamps"))
            HStack(alignment: .top, spacing: 4 * u) {
                Footswitch(isLit: true, size: 54 * u).accessibilityHidden(true)
                ForEach(Array(zip(["gen.red", "gen.green", "gen.blue"], g.colour).enumerated()), id: \.offset) { i, c in turn(t(c.0), "\(c.1)", Int(c.1), 0, 255, of: t("gen.lamps"), size: 54) { editor.setColour(i, $0) } }
            }
            Quiet(t("gen.lampsHelp"))
        }
    }
    /// The seven colours of the pedal, under the names the pedal gives them.
    private func theme(_ g: GeneralSettings, _ t: Texts) -> some View {
        let d = (device.isTouch ? 34 : 26) * u, name = GeneralSettings.themes.indices.contains(g.theme) ? GeneralSettings.themes[g.theme] : t("unknown.n", g.theme)
        return Setting {
            HStack { Heading(t("gen.themeName")); Spacer(); Text(name).font(Fonts.mono(13 * u)).lineLimit(1).fixedSize() }
            Flow(gap: 8 * u) {
                ForEach(GeneralSettings.themes.indices, id: \.self) { n in
                    Button { editor.setTheme(n) } label: {
                        Circle().fill(Color(hex: Lights.themes[n])).padding(5 * u).overlay(Circle().strokeBorder(n == g.theme ? Palette.ink : .clear, lineWidth: 2 * u)).frame(width: d, height: d).contentShape(Circle())
                    }
                    .buttonStyle(.plain).disabled(!session.isReady).accessibilityLabel(GeneralSettings.themes[n]).accessibilityAddTraits(n == g.theme ? .isSelected : [])
                }
            }
            Quiet(t("gen.theme"))
        }
    }
    private func mute(_ g: GeneralSettings, _ t: Texts) -> some View { Setting { Heading(t("gen.mute")); toggle(g.isTunerMuted, t("gen.mute"), t) { editor.setTunerMuted(!g.isTunerMuted) }; Quiet(t("gen.muteHelp")) } }

    private func toggle(_ on: Bool, _ name: String, _ t: Texts, _ press: @escaping () -> Void) -> some View {
        Button(action: press) { state(on, t).padding(.horizontal, 12 * u).frame(height: (device == .mac ? 22 : device.button - 2) * u).overlay(Capsule().strokeBorder(Palette.line)).contentShape(Capsule()) }
            .buttonStyle(.plain).disabled(!session.isReady).accessibilityLabel(t("onoff", name)).accessibilityValue(t(on ? "on" : "off"))
    }
    private func state(_ on: Bool, _ t: Texts) -> some View {
        HStack(spacing: 8 * u) { Circle().fill(on ? Palette.lamp : Palette.lampOff).frame(width: 9 * u, height: 9 * u); Text(t(on ? "on" : "off")).font(Fonts.text(14 * u, .medium)) }
    }
    /// What the pedal is set to, among what it can be set to. A value this app does not know is shown as a number.
    private func choice(_ names: [String], _ value: Int, _ t: Texts, _ values: [Int]? = nil, _ set: @escaping (Int) -> Void) -> some View {
        let all = values ?? Array(names.indices)
        return Flow(gap: 6 * u) {
            ForEach(names.indices, id: \.self) { i in
                Button { set(all[i]) } label: { Text(names[i]).fixedSize().padding(.horizontal, 10 * u) }.buttonStyle(Part(isChosen: all[i] == value, height: device == .mac ? 28 : nil)).disabled(!session.isReady).accessibilityAddTraits(all[i] == value ? .isSelected : [])
            }
            if !all.contains(value) { Text(t("unknown.n", value)).font(Fonts.text(13 * u, .medium)).lineLimit(1).fixedSize().padding(.horizontal, 10 * u).frame(height: 28 * u).foregroundColor(Palette.back).background(RoundedRectangle(cornerRadius: 7 * u).fill(Palette.ink)) }
        }
    }
}

/// A card with less air on a wide screen, so that the whole page fits without scrolling.
private struct Setting<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    @Environment(\.isTall) private var isTall
    var body: some View {
        if device == .phone || isTall { Card { content } } else {
            VStack(alignment: .leading, spacing: 8 * u) { content }.padding(12 * u).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 10 * u).fill(Palette.raised))
        }
    }
}

private struct Part: ButtonStyle {
    let isChosen: Bool
    var height: CGFloat?
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(Fonts.text(13 * u, .medium)).lineLimit(1).frame(minHeight: (height ?? device.button) * u).foregroundColor(isChosen ? Palette.back : Palette.soft)
            .background(RoundedRectangle(cornerRadius: 7 * u).fill(isChosen ? Palette.ink : Palette.panel)).contentShape(Rectangle())
    }
}

/// The line of the equalizer from 20 Hz to 20 kHz, 20 dB up and down, with its four points.
private struct Curve: View {
    let settings: GeneralSettings, chosen: Int
    @Environment(\.unit) private var u
    var body: some View {
        Canvas { c, s in
            func x(_ f: Double) -> CGFloat { CGFloat(log(f / 20) / log(1000)) * s.width }
            func y(_ d: Double) -> CGFloat { s.height / 2 - CGFloat(d / 20) * s.height / 2 }
            func line(_ a: CGPoint, _ b: CGPoint, _ k: Color) { c.stroke(Path { $0.move(to: a); $0.addLine(to: b) }, with: .color(k), lineWidth: 1) }
            func word(_ w: String, _ p: CGPoint, _ k: Color, _ anchor: UnitPoint) { c.draw(Text(w).font(Fonts.mono(11 * u)).foregroundColor(k), at: p, anchor: anchor) }
            for f in [50.0, 100, 200, 500, 1000, 2000, 5000, 10000] { line(CGPoint(x: x(f), y: 0), CGPoint(x: x(f), y: s.height), Palette.chosen) }
            for d in [-10.0, 0, 10] { line(CGPoint(x: 0, y: y(d)), CGPoint(x: s.width, y: y(d)), d == 0 ? Palette.line : Palette.chosen); word(d > 0 ? "+10" : "\(Int(d))", CGPoint(x: 5 * u, y: y(d) - 2 * u), Palette.soft, .bottomLeading) }
            for (f, w) in [(100.0, "100"), (1000, "1k"), (10000, "10k")] { word(w, CGPoint(x: x(f) + 4 * u, y: 3 * u), Palette.soft, .topLeading) }
            let steps = 160, points = (0...steps).map { i -> CGPoint in let f = 20 * pow(1000, Double(i) / Double(steps)); return CGPoint(x: x(f), y: y(max(-25, min(25, settings.response(at: f))))) }
            c.fill(Path { $0.addLines(points + [CGPoint(x: s.width, y: y(0)), CGPoint(x: 0, y: y(0))]) }, with: .color(Palette.accent.opacity(0.16)))
            c.stroke(Path { $0.addLines(points) }, with: .color(Palette.accent), lineWidth: 2.5 * u)
            for (i, b) in settings.bands.enumerated() where b.frequency >= 20 && b.frequency <= 20000 {
                let p = CGPoint(x: x(Double(b.frequency)), y: y(Double(max(-20, min(20, b.gain))))), r = 10 * u, disc = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
                c.fill(disc, with: .color(i == chosen ? Palette.cream : Palette.chosen)); c.stroke(disc, with: .color(i == chosen ? Palette.back : Palette.soft), lineWidth: 1.5 * u)
                word("\(i + 1)", p, i == chosen ? Palette.dark : Palette.ink, .center)
            }
        }
        .background(Palette.back).clipShape(RoundedRectangle(cornerRadius: 8 * u)).accessibilityHidden(true)
    }
}
