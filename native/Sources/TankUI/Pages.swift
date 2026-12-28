import SwiftUI
import TankCore

/// The tuner changes many times a second, so only its own view listens to this.
@MainActor final class TunerModel: ObservableObject { @Published var now: Player.Tuner? }

/// A menu page next to the preset list: a title, its own buttons and "Close" (Esc). On a phone it is a screen that scrolls, below a title of its own.
struct Sheet<Buttons: View, Content: View>: View {
    let title: String
    @ObservedObject var session: Session
    @ViewBuilder let buttons: Buttons
    @ViewBuilder let content: Content
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        if device == .phone {
            ScrollView {
                VStack(alignment: .leading, spacing: 12 * u) { Row { buttons }; content.frame(maxWidth: .infinity, alignment: .top) }.padding(.bottom, 14 * u)
            }
            .scrollDismissesKeyboard(.interactively)
        } else { page }
    }
    private var page: some View {
        let t = session.texts
        return VStack(alignment: .leading, spacing: 14 * u) {
            HStack(spacing: 8 * u) {
                Text(title).font(Fonts.text(18 * u, .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(); buttons
                Button(t("close")) { session.open(.sound) }.buttonStyle(EditorButton()).keyboardShortcut(.cancelAction).help(t("close.hint"))
            }
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(16 * u).frame(maxWidth: .infinity, maxHeight: .infinity).panel()
    }
}

/// A raised part of a page.
struct Card<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.unit) private var u
    var body: some View {
        VStack(alignment: .leading, spacing: 14 * u) { content }.padding(16 * u).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10 * u).fill(Palette.raised))
    }
}

/// A large button for playing.
struct BigButton: ButtonStyle {
    var main = false, warning = false
    /// As wide as the room; the label takes that width.
    var isWide = false
    @Environment(\.unit) private var u
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(Fonts.text(15 * u, main ? .semibold : .medium)).lineLimit(1).fixedSize(horizontal: !isWide, vertical: true).padding(.horizontal, (isWide ? 6 : 18) * u).frame(minHeight: 46 * u)
            .foregroundColor(main ? Palette.onAccent : warning ? Color(hex: 0xFF9A70) : Palette.ink)
            .background(RoundedRectangle(cornerRadius: 7 * u).fill(main ? Palette.accent : c.isPressed ? Palette.hair : .clear))
            .overlay(RoundedRectangle(cornerRadius: 7 * u).strokeBorder(main ? .clear : warning ? Palette.accent : Palette.line))
            .opacity(main && c.isPressed ? 0.8 : 1).contentShape(Rectangle())
    }
}

/// A choice between a few things; the chosen one is light.
struct ChoiceButton: ButtonStyle {
    let isChosen: Bool
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(Fonts.text(13 * u, .medium)).lineLimit(1).fixedSize().padding(.horizontal, 12 * u).frame(minHeight: device.button * u)
            .foregroundColor(isChosen ? Palette.back : Palette.ink)
            .background(RoundedRectangle(cornerRadius: 7 * u).fill(isChosen ? Palette.ink : c.isPressed ? Palette.hair : .clear))
            .overlay(RoundedRectangle(cornerRadius: 7 * u).strokeBorder(isChosen ? .clear : Palette.line)).contentShape(Rectangle())
    }
}

/// A dial with its value and name below it.
struct LabelledDial: View {
    let label: String, value: Int, low: Int, high: Int
    let set: (Int, Bool) -> Void, hold: (Bool) -> Void
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        VStack(spacing: 0) {
            TurnDial(label: label, shown: "\(value)", value: value, low: low, high: high, size: 76 * u, set: set, hold: hold)
            Text("\(value)").font(Fonts.mono(13.5 * u)).frame(height: 18 * u)
            Text(label).font(Fonts.text(12 * u)).foregroundColor(Palette.soft).frame(height: 16 * u)
        }
        .frame(width: (device == .phone ? 108 : 120) * u)
    }
}

struct Quiet: View {
    let text: String
    init(_ text: String) { self.text = text }
    @Environment(\.unit) private var u
    var body: some View { Text(text).font(Fonts.text(12 * u)).foregroundColor(Palette.soft).fixedSize(horizontal: false, vertical: true) }
}

// MARK: Drums

struct DrumsPage: View {
    @ObservedObject var session: Session
    let editor: Editor
    /// On a phone the list needs the room above the keyboard while you search.
    @State private var isSearching = false
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View { if device == .phone { small } else { page } }

    private var small: some View {
        let t = session.texts, p = editor.player
        return VStack(spacing: 12 * u) {
            if !isSearching {
                HStack(spacing: 8 * u) {
                    step("chevron.left", t("drums.prev")) { p.setPattern(p.pattern - 1) }
                    Plate { HStack(spacing: 10 * u) { Text("\(p.pattern + 1)"); Text(p.patternName(p.pattern, t)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }.font(Fonts.plate(21 * u)).frame(height: 38 * u) }.accessibilityElement(children: .combine)
                    step("chevron.right", t("drums.next")) { p.setPattern(p.pattern + 1) }
                }
                HStack(spacing: 8 * u) {
                    Button { p.startDrums() } label: { Text(t("drums.start")).frame(maxWidth: .infinity) }.buttonStyle(BigButton(main: true, isWide: true))
                    Button { p.stopDrums() } label: { Text(t("drums.stop")).frame(maxWidth: .infinity) }.buttonStyle(BigButton(isWide: true))
                }
                HStack(alignment: .top, spacing: 0) { dials(p, t) }.frame(maxWidth: .infinity).padding(.vertical, 10 * u).background(RoundedRectangle(cornerRadius: 12 * u).fill(Palette.panel))
            }
            patterns(p, t)
        }
        .disabled(!session.isReady)
    }

    @ViewBuilder private func dials(_ p: Player, _ t: Texts) -> some View {
        LabelledDial(label: t("volume"), value: p.drumVolume, low: 0, high: 100, set: { v, _ in p.setDrumVolume(v) }) { editor.isTurning = $0 }
        LabelledDial(label: t("tempo"), value: p.drumTempo, low: 40, high: 240, set: { p.setDrumTempo($0, more: $1) }) { editor.isTurning = $0 }
        VStack(spacing: 0) {
            Button(t(p.isSynced ? "on" : "off")) { p.setSynced(!p.isSynced) }.buttonStyle(ChoiceButton(isChosen: p.isSynced)).frame(height: 76 * u)
                .accessibilityLabel(t("drums.sync")).accessibilityValue(t(p.isSynced ? "on" : "off"))
            Color.clear.frame(width: 1, height: 18 * u)
            Text(t("drums.sync")).font(Fonts.text(12 * u)).foregroundColor(Palette.soft).frame(height: 16 * u).accessibilityHidden(true)
        }
        .frame(width: (device == .phone ? 108 : 120) * u)
    }

    private var page: some View {
        let t = session.texts, p = editor.player
        return Sheet(title: t("drums"), session: session) { Button(t("play.show")) { p.showOnPedal() }.buttonStyle(EditorButton()).disabled(!session.isReady) } content: {
            HStack(alignment: .top, spacing: 14 * u) {
                Card { patterns(p, t) }.frame(width: 300 * u)
                Card {
                    Plate {
                        HStack(spacing: 11 * u) { Text("\(p.pattern + 1)"); Text(p.patternName(p.pattern, t)).lineLimit(1) }.font(Fonts.plate(27 * u)).frame(height: 44 * u)
                    }
                    .accessibilityElement(children: .combine)
                    HStack(spacing: 8 * u) {
                        Button(t("drums.start")) { p.startDrums() }.buttonStyle(BigButton(main: true))
                        Button(t("drums.stop")) { p.stopDrums() }.buttonStyle(BigButton())
                        step("chevron.left", t("drums.prev")) { p.setPattern(p.pattern - 1) }
                        step("chevron.right", t("drums.next")) { p.setPattern(p.pattern + 1) }
                    }
                    HStack(alignment: .top, spacing: 0) { dials(p, t) }
                    Text(t(p.isSynced ? "drums.follows" : "drums.own")).fixedSize(horizontal: false, vertical: true)
                    Quiet(t("play.save"))
                }
                .disabled(!session.isReady)
            }
        }
    }

    private func step(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 15 * u, weight: .medium)) }.buttonStyle(BigButton()).help(label).accessibilityLabel(label)
    }

    @ViewBuilder private func patterns(_ p: Player, _ t: Texts) -> some View {
        let q = session.patternQuery.trimmingCharacters(in: .whitespaces).lowercased(), chosen = p.pattern
        let list = (0..<100).filter { q.isEmpty || p.patternName($0, t).lowercased().contains(q) || String($0 + 1).hasPrefix(q) }
        SearchField(text: $session.patternQuery, prompt: t("drums.search"), label: t("drums.search")) { isSearching = $0 && device == .phone }
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 1 * u) {
                    ForEach(list, id: \.self) { i in
                        Button { p.setPattern(i) } label: {
                            HStack(spacing: 10 * u) { Text("\(i + 1)").foregroundColor(Palette.soft).frame(width: 28 * u, alignment: .leading); Text(p.patternName(i, t)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
                                .font(Fonts.mono((device == .phone ? 14 : 12) * u)).padding(.horizontal, 10 * u).frame(maxWidth: .infinity, minHeight: device.line * u)
                                .background(RoundedRectangle(cornerRadius: 5 * u).fill(i == chosen ? Color(hex: 0x32373E) : .clear)).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).id(i).accessibilityAddTraits(i == chosen ? .isSelected : [])
                    }
                    if list.isEmpty { Text(t("trial.noPattern")).foregroundColor(Palette.soft).padding(12 * u) }
                }
            }
            .onAppear { reader.scrollTo(chosen, anchor: .center) }
            .onChange(of: chosen) { n in reader.scrollTo(n) }
        }
        .disabled(!session.isReady)
    }
}

// MARK: Looper

struct LooperPage: View {
    @ObservedObject var session: Session
    let editor: Editor
    /// Clearing cannot be undone, so it takes a second click.
    @State private var clearing = false
    @Environment(\.unit) private var u
    var body: some View {
        let t = session.texts, p = editor.player
        Sheet(title: t("looper"), session: session) { Button(t("play.show")) { p.showOnPedal() }.buttonStyle(EditorButton()).disabled(!session.isReady) } content: {
            Across(spacing: 14) {
                Card {
                    Row {
                        Button(t("loop.go")) { p.record() }.buttonStyle(BigButton(main: true))
                        Button(t("loop.stop")) { p.stopLoop() }.buttonStyle(BigButton())
                    }
                    // On a line of its own, so the question fits and nothing else moves under the mouse.
                    Row {
                        if clearing {
                            Button(t("loop.keep")) { clearing = false }.buttonStyle(BigButton())
                            Button(t("loop.sure")) { clearing = false; p.clearLoop() }.buttonStyle(BigButton(warning: true))
                        } else { Button(t("loop.clear")) { clearing = true }.buttonStyle(BigButton()) }
                    }
                    Text(t("loop.help")).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 0) {
                        LabelledDial(label: t("loop.play"), value: p.loopLevel, low: 0, high: 100, set: { v, _ in p.setLoopLevel(v) }) { editor.isTurning = $0 }
                        LabelledDial(label: t("loop.rec"), value: p.recordLevel, low: 0, high: 100, set: { v, _ in p.setRecordLevel(v) }) { editor.isTurning = $0 }
                    }
                }
                Card {
                    row(t("loop.place"), [("loop.head", !p.isAtEnd, { p.setAtEnd(false) }), ("loop.tail", p.isAtEnd, { p.setAtEnd(true) })])
                    row(t("loop.auto"), (0...3).map { n in ("loop.auto\(n)", p.autoRecord == n, { p.setAutoRecord(n) }) })
                    row(t("loop.drums"), [("off", p.loopDrums == 0, { p.setLoopDrums(0) }), ("loop.on1", p.loopDrums == 1, { p.setLoopDrums(1) }), ("loop.on2", p.loopDrums == 2, { p.setLoopDrums(2) })])
                    Quiet(t("loop.drumsHelp")); Quiet(t("play.save"))
                }
            }
            .disabled(!session.isReady)
        }
    }

    private func row(_ title: String, _ list: [(key: String, on: Bool, act: () -> Void)]) -> some View {
        VStack(alignment: .leading, spacing: 6 * u) {
            Text(title)
            Row { ForEach(list, id: \.key) { c in Button(session.texts(c.key), action: c.act).buttonStyle(ChoiceButton(isChosen: c.on)).accessibilityAddTraits(c.on ? .isSelected : []) } }
        }
    }
}

// MARK: Tuner

struct TunerPage: View {
    @ObservedObject var session: Session
    let editor: Editor
    @Environment(\.unit) private var u
    var body: some View {
        let t = session.texts
        Sheet(title: t("tuner"), session: session) { EmptyView() } content: {
            VStack {
                Spacer(minLength: 0)
                Reading(model: session.tuner, texts: t, isConnected: session.source == .pedal) { editor.player.openTuner() }
                Spacer(minLength: 0)
                Quiet(t("tuner.help")).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
    private struct Reading: View {
        @ObservedObject var model: TunerModel
        let texts: Texts, isConnected: Bool, open: () -> Void
        var body: some View { TunerFace(tuner: model.now, isConnected: isConnected, texts: texts, open: open) }
    }
}

/// The note, the needle and what to do. The pedal does the measuring.
public struct TunerFace: View {
    let tuner: Player.Tuner?, isConnected: Bool, texts: Texts, open: () -> Void
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    public init(tuner: Player.Tuner?, isConnected: Bool, texts: Texts, open: @escaping () -> Void = {}) { self.tuner = tuner; self.isConnected = isConnected; self.texts = texts; self.open = open }
    private static let green = Color(hex: 0x3ECF7A)

    public var body: some View {
        let note = tuner?.note, good = tuner?.isInTune == true, off = Double(tuner?.offset ?? 0)
        let hint = !isConnected ? "play.demo" : tuner?.isOpen == false ? "tuner.closed" : note == nil ? "tuner.play" : good ? "tuner.ok" : off < 0 ? "tuner.low" : "tuner.high"
        // The width of the scale
        let w: CGFloat = device == .phone ? 340 : 640
        VStack(spacing: 14 * u) {
            Text(note.map { Player.Tuner.notes[$0] } ?? " ").font(Fonts.text(130 * u, .semibold)).foregroundColor(good ? TunerFace.green : Palette.ink).frame(height: 140 * u)
            ZStack {
                Canvas { c, s in
                    var c = c; c.scaleBy(x: s.width / 400, y: s.height / 70)
                    for i in 0...20 {
                        let x = 20 + Double(i) * 18, middle = i == 10
                        c.stroke(Path { $0.move(to: CGPoint(x: x, y: middle ? 14 : i % 5 == 0 ? 24 : 34)); $0.addLine(to: CGPoint(x: x, y: 60)) }, with: .color(middle ? TunerFace.green : Color(hex: 0x5A5F67)), style: StrokeStyle(lineWidth: i % 5 == 0 ? 2.5 : 1.5, lineCap: .round))
                    }
                }
                Capsule().fill(good ? TunerFace.green : Palette.accent).frame(width: 8 * u, height: 100 * u)
                    .offset(x: max(-1, min(1, off / 128)) * 0.45 * w * u).opacity(note == nil ? 0 : 1).animation(.linear(duration: 0.12), value: off)
            }
            .frame(width: w * u, height: 112 * u).accessibilityHidden(true)
            Text(texts(hint)).font(Fonts.text(17 * u))
            // Always there, so nothing jumps when the tuner closes on the pedal.
            Button(texts("tuner.open"), action: open).buttonStyle(EditorButton(main: true)).opacity(isConnected && tuner?.isOpen != true ? 1 : 0).disabled(!isConnected || tuner?.isOpen == true)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: Stage

/// Four large switches for playing live, instead of the preset list and the pedalboard.
struct StagePage: View {
    @ObservedObject var session: Session
    let editor: Editor
    @Environment(\.unit) private var u
    @Environment(\.isTall) private var isTall
    var body: some View {
        let t = session.texts, p = editor.now, first = editor.index / 4 * 4
        VStack(spacing: 12 * u) {
            HStack(spacing: 8 * u) {
                Plate { HStack(spacing: 11 * u) { Text(Preset.label(editor.index)); Text(p.name.isEmpty ? t("noname") : p.name).lineLimit(1) }.font(Fonts.plate(27 * u)).frame(height: 44 * u) }
                Spacer()
                Text(verbatim: "\(p.tempo) BPM").font(Fonts.mono(26 * u)).padding(.trailing, 12 * u)
                Group {
                    Button(t("bank.prev")) { move(-4) }.disabled(!session.isReady).keyboardShortcut(.leftArrow, modifiers: [])
                    Button(t("bank.next")) { move(4) }.disabled(!session.isReady).keyboardShortcut(.rightArrow, modifiers: [])
                    Button(t("close")) { session.open(.sound) }.keyboardShortcut(.cancelAction).help(t("close.hint"))
                }
                .buttonStyle(EditorButton())
            }
            Group {
                if isTall { ForEach([first, first + 2], id: \.self) { i in HStack(spacing: 12 * u) { pad(i, t); pad(i + 1, t) } } }
                else { HStack(spacing: 12 * u) { ForEach(first..<(first + 4), id: \.self) { pad($0, t) } } }
            }
            .disabled(!session.isReady)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func move(_ n: Int) { let i = (editor.index + n + Preset.count) % Preset.count; session.start { await $0.go(i) } }

    private func pad(_ i: Int, _ t: Texts) -> some View {
        let p = editor.preset(i), chosen = i == editor.index, on = p.order.filter(p.isOn), letter = String("ABCD"[String.Index(utf16Offset: i % 4, in: "ABCD")])
        let wide = on.reduce(CGFloat(on.count - 1) * 6) { $0 + UnitDrawing.of($1).width * 0.3 }
        return Button { session.start { await $0.go(i) } } label: {
            VStack(alignment: .leading, spacing: 4 * u) {
                Text(Preset.label(i)).font(Fonts.mono(24 * u)).foregroundColor(chosen ? Palette.accent : Palette.soft)
                Text(p.name.isEmpty ? t("noname") : p.name).font(Fonts.text(42 * u, .semibold)).lineLimit(2).minimumScaleFactor(0.5).multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 104 * u, maxHeight: 104 * u, alignment: .topLeading)
                VStack(spacing: 16 * u) {
                    GeometryReader { g in Footswitch(isLit: i == editor.pedalIndex ?? editor.index, size: min(250 * u, g.size.width, g.size.height)).frame(width: g.size.width, height: g.size.height) }
                    Text(letter).font(Fonts.plate(30 * u)).foregroundColor(Palette.dark).padding(.horizontal, 16 * u).padding(.vertical, 5 * u).background(RoundedRectangle(cornerRadius: 7 * u).fill(Palette.cream)).opacity(chosen ? 1 : 0.75)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(verbatim: "\(p.tempo) BPM").font(Fonts.text(13 * u))
                HStack(spacing: 6 * u) { ForEach(on) { UnitView(block: $0, isOn: true, height: 50 * u * min(1, 290 / max(wide, 1))) } }.frame(height: 50 * u)
            }
            .padding(18 * u).background(RoundedRectangle(cornerRadius: 12 * u).fill(chosen ? Palette.chosen : Palette.panel))
            .overlay(RoundedRectangle(cornerRadius: 12 * u).strokeBorder(chosen ? Palette.accent : .clear, lineWidth: 2 * u)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel("\(Preset.label(i)) \(p.name)").accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
    }
}
