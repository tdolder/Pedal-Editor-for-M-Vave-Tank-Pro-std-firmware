import SwiftUI
import TankCore

public struct RootView: View {
    @ObservedObject var session: Session
    private let version: String, first: String?
    /// `first` is the screen to begin with on a phone, only for pictures and checks.
    public init(session: Session, version: String, first: String? = nil) { self.session = session; self.version = version; self.first = first }

    public var body: some View {
        GeometryReader { g in
            if Device.here != .mac, g.size.width < 780 || g.size.height < 600 { PhoneRoot(session: session, version: version, size: g.size, first: first) } else {
                let isTall = Device.here != .mac && g.size.height > g.size.width, u = isTall ? min(g.size.width / 1032, g.size.height / 1100) : max(0.6, min(g.size.width / 1400, g.size.height / 760))
                VStack(spacing: 0) {
                    TopBar(session: session).padding([.horizontal, .top], 12 * u)
                    if let e = session.editor { WorkView(session: session, editor: e) } else { StartView(session: session) }
                    footer(u)
                }
                .environment(\.unit, u).environment(\.isTall, isTall).font(Fonts.text(13 * u)).foregroundColor(Palette.ink)
                .frame(width: g.size.width, height: g.size.height)
            }
        }
        .environment(\.lights, Lights(session.editor?.generalSettings))
        .background(Palette.back.ignoresSafeArea()).ignoresSafeArea(.keyboard)
        .preferredColorScheme(.dark)
        .fileImporter(isPresented: Binding { session.picking != nil } set: { if !$0 { session.picking = nil } }, allowedContentTypes: session.pickTypes) { session.picked($0) }
    }

    private func footer(_ u: CGFloat) -> some View {
        HStack(spacing: 18 * u) {
            Text(session.status).lineLimit(1).truncationMode(.tail).help(session.status)
            Spacer(minLength: 0)
            if let e = session.editor, !e.before.isEmpty, session.source != .lost {
                Button { session.start { await $0.undoSlots() } } label: { Text(session.texts("slot.undo")).underline().lineLimit(1).fixedSize().contentShape(Rectangle()) }.buttonStyle(.plain).foregroundColor(Color(hex: 0xFF9A70)).disabled(!session.isReady)
            }
            Group {
                if let l = session.editor?.names.byBlock, let a = l[.amp], let c = l[.cab], !a.isEmpty, !c.isEmpty {
                    Text(session.texts("mem", used(a), used(c))).help(session.texts("mem.hint"))
                }
                if let f = session.editor?.firmware, !f.isEmpty { Text(session.texts("fw", f)) }
                if session.editor == nil { Text("\(session.texts("version")) \(version)").font(Fonts.mono(14 * u)).foregroundColor(Palette.ink) } else { Text("Pedal Editor by Mr.Tee \(version)") }
            }
            .font(Fonts.mono(11.5 * u)).foregroundColor(Palette.soft).lineLimit(1).fixedSize()
        }
        .font(Fonts.text(12 * u)).padding(.horizontal, 16 * u).frame(height: 26 * u)
        .overlay(alignment: .top) { Palette.hair.frame(height: 1) }
    }
}

/// The pedal does not tell how much room is left, but slots with a name are in use.
private func used(_ names: [String]) -> String { "\(names.filter { !$0.isEmpty }.count)/\(names.count)" }

/// The name of the app, the pages, the language and the connection.
private struct TopBar: View {
    @ObservedObject var session: Session
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    @Environment(\.isTall) private var isTall
    var body: some View {
        let t = session.texts
        HStack(spacing: 12 * u) {
            Logo()
            if session.editor != nil { tabs(t) }
            Spacer(minLength: 0)
            if !isTall || session.editor == nil { Languages(session: session) }
            if session.source == .pedal { Button(t("trial.stop")) { session.leave() }.buttonStyle(EditorButton()) }
        }
        .padding(.horizontal, 16 * u).frame(height: 46 * u).panel()
    }

    private func tabs(_ t: Texts) -> some View {
        HStack(spacing: 2 * u) {
            ForEach(Session.Tab.allCases, id: \.self) { p in
                let chosen = p == session.tab
                Button { session.open(p) } label: {
                    Text(t(p.key)).font(Fonts.text(14 * u, .medium)).foregroundColor(chosen ? Palette.ink : Palette.soft).lineLimit(1).fixedSize().padding(.horizontal, (isTall ? 7 : 10) * u).frame(height: 46 * u)
                        .overlay(alignment: .bottom) { (chosen ? Palette.accent : .clear).frame(height: 2 * u) }.contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .disabled(session.job != nil)
    }
}

/// The name of the app.
struct Logo: View {
    @Environment(\.unit) private var u
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6 * u) {
            Text(verbatim: "Pedal Editor").font(Fonts.plate(20 * u)).foregroundColor(Palette.cream)
            Text(verbatim: "by Mr.Tee").font(Fonts.plate(15 * u)).foregroundColor(Palette.accent)
        }
        .lineLimit(1).fixedSize().accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

struct Languages: View {
    @ObservedObject var session: Session
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        let t = session.texts
        HStack(spacing: 2 * u) {
            ForEach(Texts.languages, id: \.self) { l in
                Button { session.setLanguage(l) } label: {
                    Text(l.uppercased()).font(Fonts.text(12 * u, .medium)).foregroundColor(l == t.language ? Palette.back : Palette.soft)
                        .frame(width: (device.isTouch ? 40 : 32) * u, height: (device.isTouch ? 36 : 24) * u).background(RoundedRectangle(cornerRadius: 5 * u).fill(l == t.language ? Palette.ink : .clear)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(Texts(l)("language")).accessibilityAddTraits(l == t.language ? .isSelected : [])
            }
        }
    }
}

struct StartView: View {
    @ObservedObject var session: Session
    /// Only for a phone; other screens have a line at the bottom that shows it.
    var version = ""
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        if device == .phone {
            VStack(spacing: 12) {
                HStack { Spacer(); Languages(session: session) }
                ScrollView { content }
                HStack { Spacer(); Text("\(session.texts("version")) \(version)").font(Fonts.mono(13 * u)).foregroundColor(Palette.soft).accessibilityIdentifier("version") }
            }
        } else { content.padding(32 * u).frame(width: 800 * u, alignment: .leading).panel().frame(maxWidth: .infinity, maxHeight: .infinity) }
    }
    private var content: some View {
        let t = session.texts, small = device == .phone
        return VStack(alignment: .leading, spacing: 20 * u) {
            Plate { HStack(alignment: .firstTextBaseline, spacing: 9 * u) { Text(verbatim: "Pedal Editor").font(Fonts.plate(38 * u)); Text(verbatim: "by Mr.Tee").font(Fonts.plate(23 * u)).foregroundColor(Color(hex: 0xA5371F)) }.padding(5 * u) }
            HStack(spacing: (small ? 4 : 8) * u) { ForEach(Block.allCases) { UnitView(block: $0, isOn: true, height: (small ? 32 : 78) * u) } }
            Text(t("trial.title")).font(Fonts.text(26 * u, .semibold))
            Text(t("trial.text")).foregroundColor(Palette.soft).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8 * u) { ForEach(1..<4) { n in Text("\(n).  " + t("trial.\(n)")).fixedSize(horizontal: false, vertical: true) } }
            if let job = session.connecting { Progress(job: job) } else {
                Row {
                    Button(t("link")) { session.connect() }.buttonStyle(EditorButton(main: true))
                    Button(t("start.open")) { session.picking = .open }.buttonStyle(EditorButton())
                    Button(t("start.demo")) { session.openSample() }.buttonStyle(EditorButton())
                }
                PortChoice(session: session)
                if session.choices.isEmpty { Text(session.status).foregroundColor(Palette.soft).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}

/// Only when it is not clear which device is the pedal.
struct PortChoice: View {
    @ObservedObject var session: Session
    @Environment(\.unit) private var u
    var body: some View {
        if !session.choices.isEmpty {
            VStack(alignment: .leading, spacing: 8 * u) {
                Text(session.texts("port.pick")).foregroundColor(Palette.soft)
                ForEach(session.choices) { p in Button(p.name) { session.connect(to: p) }.buttonStyle(EditorButton()) }
            }
        }
    }
}

struct Progress: View {
    let job: Session.Job
    @Environment(\.unit) private var u
    var body: some View {
        VStack(alignment: .leading, spacing: 8 * u) {
            Text(job.text)
            Capsule().fill(Palette.hair).frame(height: 8 * u).overlay(GeometryReader { g in Capsule().fill(Palette.accent).frame(width: g.size.width * job.fraction) })
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(job.text).accessibilityValue("\(Int(job.fraction * 100))%")
    }
}

private struct WorkView: View {
    @ObservedObject var session: Session
    let editor: Editor
    @Environment(\.unit) private var u
    @Environment(\.isTall) private var isTall
    var body: some View {
        VStack(spacing: 12 * u) {
            banner
            if session.tab == .stage { StagePage(session: session, editor: editor) } else if isTall {
                PresetStrip(session: session, editor: editor).disabled(session.source == .lost); page
            } else {
                HStack(alignment: .top, spacing: 12 * u) {
                    PresetList(session: session, editor: editor).frame(width: 250 * u).disabled(session.source == .lost)
                    page
                }
            }
        }
        .padding(12 * u).frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { Questions(session: session, editor: editor).padding(.bottom, 14 * u) }
    }

    @ViewBuilder private var page: some View {
        if session.tab == .sound { SoundView(session: session, editor: editor).disabled(session.source == .lost) } else {
            VStack(spacing: 12 * u) {
                TitleRow(session: session, editor: editor)
                switch session.tab {
                case .drums: DrumsPage(session: session, editor: editor)
                case .looper: LooperPage(session: session, editor: editor)
                case .library: LibraryPage(session: session, editor: editor)
                case .midi: MIDIPage(session: session, editor: editor)
                case .controls: ControlsPage(session: session, editor: editor)
                case .general: GeneralPage(session: session, editor: editor)
                case .manage: ManagePage(session: session, editor: editor)
                default: TunerPage(session: session, editor: editor)
                }
            }
        }
    }

    @ViewBuilder private var banner: some View {
        let t = session.texts
        if session.source != .pedal {
            strip(t("offline"), session.label) {
                Button(t("source")) { session.leave() }.buttonStyle(EditorButton())
                Button(t(session.source == .lost ? "link.again" : "link")) { session.connect() }.buttonStyle(EditorButton(main: true)).disabled(session.connecting != nil)
            }
            PortChoice(session: session)
        } else if !editor.canWrite {
            let i = editor.pedalIndex ?? editor.index
            strip(nil, i == editor.index ? t("read.fw", editor.firmware) : t("trial.local", Preset.label(editor.index), Preset.label(i))) {
                if i != editor.index { Button(t("trial.goto", Preset.label(i))) { session.start { await $0.go(i) } }.buttonStyle(EditorButton(main: true)) }
            }
        }
    }

    private func strip(_ title: String?, _ text: String, @ViewBuilder _ buttons: () -> some View) -> some View {
        HStack(spacing: 8 * u) {
            if let title { Text(title).fontWeight(.semibold).foregroundColor(Color(hex: 0xFF9A70)) }
            Text(text); Spacer(); buttons()
        }
        .padding(.leading, 14 * u).padding(.trailing, 8 * u).frame(height: (Device.here.isTouch ? 52 : 42) * u).background(RoundedRectangle(cornerRadius: 10 * u).fill(Color(hex: 0x2A1A12)))
    }
}

/// Questions and progress lie over the bottom of the window, so nothing jumps.
struct Questions: View {
    @ObservedObject var session: Session
    let editor: Editor
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        let t = session.texts
        if let job = session.job { card { Progress(job: job) } }
        else if let n = editor.next {
            card {
                Across(alignment: .center, spacing: 8) {
                    Text(t("guard.text", Preset.label(editor.index))).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Button(t("guard.save", Preset.label(n))) { session.start { await $0.saveAndGo() } }.buttonStyle(EditorButton(main: true))
                    Button(t("guard.drop")) { session.start { await $0.dropAndGo() } }.buttonStyle(EditorButton())
                    Button(t("guard.stay")) { editor.stay() }.buttonStyle(EditorButton())
                }
            }
        } else if let b = session.back, session.source == .pedal {
            card {
                Across(alignment: .center, spacing: 8) {
                    Text(t("back.text", Preset.label(b.index))).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Button(t("back.put")) { session.putBack() }.buttonStyle(EditorButton(main: true))
                    Button(t("back.drop")) { session.forgetBack() }.buttonStyle(EditorButton())
                }
            }
        }
    }
    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        content().padding(.horizontal, 14 * u).padding(.vertical, 12 * u).wide(760).background(RoundedRectangle(cornerRadius: 10 * u).fill(Color(hex: 0x26292E)))
            .overlay(RoundedRectangle(cornerRadius: 10 * u).strokeBorder(Palette.accent)).shadow(color: .black, radius: 20 * u, y: 8 * u)
    }
}

private struct PresetList: View {
    @ObservedObject var session: Session
    let editor: Editor
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        let t = session.texts, searching = !session.query.trimmingCharacters(in: .whitespaces).isEmpty, first = session.bank / 2 * 2
        // With a finger you page through the banks, two at a time.
        let list = device.isTouch && !searching ? Array(first * 4..<min(Preset.count, first * 4 + 8)) : session.found
        VStack(alignment: .leading, spacing: 12 * u) {
            if !device.isTouch { HStack { Text(t("presets")).font(Fonts.text(14 * u, .semibold)); Spacer(); if !searching { Text(t("bank.n", session.bank + 1)).font(Fonts.mono(12 * u)).foregroundColor(Palette.soft) } } }
            SearchField(text: $session.query, prompt: t("q.hint"), label: t("q.label"))
            if device.isTouch, !searching {
                HStack {
                    step("chevron.left", t("bank.prev")) { session.bank = (first + 28) % 30 }
                    Menu { ForEach(0..<15, id: \.self) { n in Button(t("app.banks", 2 * n + 1, 2 * n + 2)) { session.bank = 2 * n } } } label: { Text(t("app.banks", first + 1, first + 2)).font(Fonts.text(14 * u, .semibold)).foregroundColor(Palette.ink).frame(maxWidth: .infinity, minHeight: 40 * u).contentShape(Rectangle()) }
                    step("chevron.right", t("bank.next")) { session.bank = (first + 2) % 30 }
                }
            } else if !searching {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2 * u), count: 10), spacing: 2 * u) {
                    ForEach(0..<(Preset.count / 4), id: \.self) { b in
                        Button { session.bank = b } label: {
                            Text("\(b + 1)").font(Fonts.mono(11 * u)).foregroundColor(b == session.bank ? Palette.back : Palette.soft).frame(maxWidth: .infinity, minHeight: 24 * u)
                                .background(RoundedRectangle(cornerRadius: 4 * u).fill(b == session.bank ? Palette.ink : .clear)).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel(t("bank.n", b + 1))
                    }
                }
            }
            ScrollView {
                LazyVStack(spacing: 6 * u) {
                    ForEach(list, id: \.self) { PresetCard(session: session, editor: editor, index: $0, room: 204) }
                    if list.isEmpty { Text(t("list.none")).foregroundColor(Palette.soft) }
                }
            }
        }
        .padding(.horizontal, 12 * u).padding(.vertical, 14 * u).frame(maxHeight: .infinity, alignment: .top).panel()
    }
    private func step(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 14 * u, weight: .medium)) }.buttonStyle(EditorButton()).accessibilityLabel(label)
    }
}

/// The four presets of a bank, above the board of an iPad held upright.
private struct PresetStrip: View {
    @ObservedObject var session: Session
    let editor: Editor
    @State private var showsAll = false
    @Environment(\.unit) private var u
    var body: some View {
        let t = session.texts, b = session.bank
        VStack(spacing: 8 * u) {
            HStack(spacing: 8 * u) {
                Text(t("presets") + ", " + t("bank.n", b + 1).lowercased()).font(Fonts.text(14 * u, .semibold)); Spacer()
                Button(t("app.all")) { showsAll = true }.buttonStyle(EditorButton()); Languages(session: session)
            }
            HStack(spacing: 8 * u) {
                step("chevron.left", t("bank.prev")) { session.bank = (b + 29) % 30 }
                ForEach(b * 4..<(b * 4 + 4), id: \.self) { PresetCard(session: session, editor: editor, index: $0, room: 180) }
                step("chevron.right", t("bank.next")) { session.bank = (b + 1) % 30 }
            }
        }
        .sheet(isPresented: $showsAll) {
            VStack(spacing: 12) {
                HStack { Text(t("presets")).font(Fonts.text(22, .semibold)); Spacer(); Button(t("close")) { showsAll = false }.buttonStyle(EditorButton()) }
                AllPresets(session: session, editor: editor) { showsAll = false }
            }
            .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.back.ignoresSafeArea()).foregroundColor(Palette.ink).environment(\.unit, 1).environment(\.device, .phone)
        }
    }
    private func step(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 14 * u, weight: .medium)) }.buttonStyle(EditorButton()).accessibilityLabel(label)
    }
}

private struct PresetCard: View {
    @ObservedObject var session: Session
    let editor: Editor, index: Int
    /// The width for the small pedals.
    let room: CGFloat
    @Environment(\.unit) private var u
    var body: some View {
        let i = index, t = session.texts, p = editor.preset(i), chosen = i == editor.index, lit = i == editor.pedalIndex ?? editor.index
        Button { session.start { await $0.go(i) } } label: {
            VStack(alignment: .leading, spacing: 8 * u) {
                HStack(spacing: 9 * u) {
                    Text(Preset.label(i)).font(Fonts.mono(13 * u)).foregroundColor(chosen ? Palette.ink : Palette.soft)
                    Text(p.name.isEmpty ? t("noname") : p.name).font(Fonts.text(14 * u, .medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    if chosen && editor.unsaved != nil { Circle().fill(Palette.accent).frame(width: 8 * u, height: 8 * u).help(t("state.dirty")) }
                    Footswitch(isLit: lit, size: 28 * u).padding(.vertical, -5 * u)
                }
                SmallPedals(preset: p, height: 25, gap: 4, room: room)
            }
            .padding(10 * u).background(RoundedRectangle(cornerRadius: 8 * u).fill(chosen ? Palette.chosen : Palette.raised))
            .overlay(RoundedRectangle(cornerRadius: 8 * u).strokeBorder(chosen ? Palette.accent : .clear)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel("\(Preset.label(i)) \(p.name)").accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
    }
}

/// The pedals that are on, on one line. Many pedals become a little smaller, so they stay within `room`.
struct SmallPedals: View {
    let preset: Preset, height: CGFloat, gap: CGFloat, room: CGFloat
    @Environment(\.unit) private var u
    var body: some View {
        let on = preset.order.filter(preset.isOn), gaps = CGFloat(max(0, on.count - 1)) * gap, wide = on.reduce(CGFloat(0)) { $0 + UnitDrawing.of($1).width * height / BoardLayout.drawingHeight }
        HStack(spacing: gap * u) { ForEach(on) { UnitView(block: $0, isOn: true, height: height * u * min(1, (room - gaps) / max(wide, 1))) } }.frame(height: height * u)
    }
}

private struct SoundView: View {
    @ObservedObject var session: Session
    let editor: Editor
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        let t = session.texts, preset = editor.now, seen = editor.visible, b = seen.contains(session.block) ? session.block : seen.first ?? .amp
        GeometryReader { g in
            let layout = BoardView.layout(seen, room: max(200, g.size.width - 24 * u), most: g.size.height * 0.42)
            VStack(spacing: 12 * u) {
                TitleRow(session: session, editor: editor)
                VStack(alignment: .leading, spacing: 6 * u) {
                    tools(b, preset, t).frame(height: device.button * u).padding(.horizontal, 6 * u)
                    BoardView(layout: layout, session: session, editor: editor, tapsSwitch: device.isTouch).frame(maxWidth: .infinity)
                }
                .padding(EdgeInsets(top: 9 * u, leading: 12 * u, bottom: 12 * u, trailing: 12 * u)).panel()
                HStack(spacing: 20 * u) {
                    ModelList(session: session, editor: editor, block: b).frame(width: 214 * u)
                    DialGrid(session: session, editor: editor, block: b)
                }
                .padding(14 * u).frame(maxHeight: .infinity).panel()
            }
        }
    }

    /// The chosen pedal by name, and what you can do with it.
    private func tools(_ b: Block, _ preset: Preset, _ t: Texts) -> some View {
        let hidden = Block.allCases.filter { !editor.visible.contains($0) }, on = preset.isOn(b)
        return HStack(spacing: 6 * u) {
            Text(Catalog.standard.modelName(b, model: preset.model(b), names: editor.names, t)).font(Fonts.mono(12.5 * u)).lineLimit(1)
            Text(t("block." + b.code)).font(Fonts.text(12 * u)).foregroundColor(Palette.soft).lineLimit(1)
            if !preset.isKnownFormat { Text(t("bad.format")).foregroundColor(Color(hex: 0xFF9A70)).lineLimit(1) }
            Spacer(minLength: 4 * u)
            if b == .amp || b == .cab { Button(t("own.load")) { session.openLibrary(b) }.buttonStyle(EditorButton()) }
            if !hidden.isEmpty {
                Menu { ForEach(hidden) { h in Button(t("block." + h.code)) { session.reveal(h) } } } label: {
                    // Drawn here in full: the standard menu label cuts off text that is scaled down.
                    HStack(spacing: 5 * u) { Text(t("pedal.add")).font(Fonts.text(13 * u, .medium)); Image(systemName: "chevron.down").font(.system(size: 9 * u, weight: .semibold)) }
                        .foregroundColor(Palette.ink).padding(.horizontal, 10 * u).frame(height: (device.button - 2) * u).overlay(RoundedRectangle(cornerRadius: 7 * u).strokeBorder(Palette.line)).contentShape(Rectangle())
                }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            }
            Button { editor.toggle(b) } label: {
                HStack(spacing: 8 * u) { Circle().fill(on ? Palette.lamp : Palette.lampOff).frame(width: 8 * u, height: 8 * u); Text(t(on ? "on" : "off")).font(Fonts.text(12 * u, .medium)).frame(minWidth: 22 * u, alignment: .leading) }
                    .padding(.horizontal, 12 * u).frame(height: (device.button - 2) * u).overlay(Capsule().strokeBorder(Palette.line)).contentShape(Capsule())
            }
            .buttonStyle(.plain).accessibilityLabel(t("onoff", t("block." + b.code))).accessibilityValue(t(on ? "on" : "off"))
            icon("chevron.left", t("left")) { editor.move(b, by: -1) }
            icon("chevron.right", t("right")) { editor.move(b, by: 1) }
            icon("arrow.counterclockwise", t("defaults")) { editor.setDefaults(b) }
            icon("xmark", t("pedal.hide")) { editor.hide(b) }
        }
        .disabled(!session.isReady)
    }
    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 13 * u, weight: .medium)).foregroundColor(Color(hex: 0xC3C7CC)).frame(width: (device.button - 2) * u, height: (device.button - 2) * u).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

/// The name plate, volume, tempo, and what you can do with the preset.
private struct TitleRow: View {
    @ObservedObject var session: Session
    let editor: Editor
    @Environment(\.unit) private var u
    var body: some View {
        let t = session.texts, mine = editor.compared != nil, changed = editor.unsaved != nil
        HStack(spacing: 6 * u) {
            NamePlate(session: session, editor: editor, size: 24, height: 44).frame(width: 262 * u)
            Spacer(minLength: 0)
            TopDial.volume(session, editor, 46); TopDial.tempo(session, editor, 46)
            Button(t("tap")) { editor.tap() }.buttonStyle(EditorButton())
            Button(t("undo")) { session.undo() }.buttonStyle(EditorButton()).opacity(editor.canUndo ? 1 : 0.5)
            Button(t(mine ? "mine" : "compare")) { session.start { await $0.compare() } }.buttonStyle(EditorButton())
            Button(t("discard")) { session.start { await $0.discard() } }.buttonStyle(EditorButton())
            Button(t("save")) { Field.leave(); session.save() }.buttonStyle(EditorButton(main: changed))
        }
        .disabled(!session.isReady)
    }
}

/// The number and the name of the preset; you can type in the name.
struct NamePlate: View {
    @ObservedObject var session: Session
    let editor: Editor, size: CGFloat, height: CGFloat
    @State private var name = ""
    /// The preset in which you are typing a name, so that one undo takes back the whole name.
    @State private var typing: Int?
    @State private var focused = false
    @Environment(\.unit) private var u
    var body: some View {
        let t = session.texts, p = editor.now
        Plate {
            HStack(spacing: 11 * u) {
                Text(Preset.label(editor.index)).fixedSize()
                Field(text: $name, prompt: t("noname"), label: t("name.label"), hint: t("name.hint"), face: .plate, size: size * u, height: (height - 4) * u, color: Palette.dark, promptColor: Palette.dark.opacity(0.5), isOnLight: true, onFocus: { focused = $0; if !$0 { typing = nil } }, onReturn: Field.leave)
                    .onAppear { name = p.name }
                    .onChange(of: p.name) { n in if n != name { name = n } }
                    .onChange(of: name) { n in
                        let plain = String(n.unicodeScalars.filter { (32..<127).contains($0.value) }.prefix(16).map(Character.init))
                        if plain != n { name = plain; return }
                        guard focused, n != editor.now.name else { return }
                        editor.setName(n, more: typing == editor.index); typing = editor.index
                        if editor.now.name != n { name = editor.now.name }
                    }
            }
            .font(Fonts.plate(size * u)).frame(height: height * u)
        }
    }
}

/// A small dial with its number and name beside it: volume or tempo.
struct TopDial: View {
    /// The value is passed on by itself, because SwiftUI does not see a change behind `get` and would leave the dial as it was.
    let texts: Texts, key: String, value: Int, low: Int, high: Int, size: CGFloat
    let get: () -> Int, set: (Int, Bool) -> Void, hold: (Bool) -> Void
    @Environment(\.unit) private var u
    @MainActor static func volume(_ s: Session, _ e: Editor, _ size: CGFloat) -> TopDial { TopDial(texts: s.texts, key: "volume", value: e.now.volume, low: 0, high: 100, size: size, get: { e.now.volume }, set: { e.setVolume($0, more: $1) }) { e.isTurning = $0 } }
    @MainActor static func tempo(_ s: Session, _ e: Editor, _ size: CGFloat) -> TopDial { TopDial(texts: s.texts, key: "tempo", value: e.now.tempo, low: 40, high: 240, size: size, get: { e.now.tempo }, set: { e.setTempo($0, more: $1) }) { e.isTurning = $0 } }
    var body: some View {
        let v = value, name = texts(key)
        HStack(spacing: 4 * u) {
            TurnDial(label: name, shown: "\(v)", value: v, low: low, high: high, size: size * u, set: set, hold: hold)
            VStack(alignment: .leading, spacing: 0) { NumberField(label: texts("as.number", name), value: v, now: get) { set($0, false) }; Text(name).font(Fonts.text(12 * u)).foregroundColor(Palette.soft).fixedSize() }
        }
    }
}

struct ModelList: View {
    @ObservedObject var session: Session
    let editor: Editor, block: Block
    /// After a choice.
    var chosen: () -> Void = {}
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        let t = session.texts, c = Catalog.standard, q = session.modelQuery.trimmingCharacters(in: .whitespaces).lowercased(), now = editor.now.model(block)
        let list = (0..<c.count(block)).map { (id: $0, name: c.modelName(block, model: $0, names: editor.names, t)) }.filter { q.isEmpty || $0.name.lowercased().contains(q) }
        VStack(spacing: 6 * u) {
            SearchField(text: $session.modelQuery, prompt: t("trial.search", c.count(block)), label: t("model.search"))
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 1 * u) {
                        ForEach(list, id: \.id) { m in
                            Button { if m.id != now { session.start { await $0.setModel(block, m.id) } }; chosen() } label: {
                                Text(m.name).font(Fonts.mono((device == .phone ? 14 : 12) * u)).lineLimit(1).padding(.horizontal, 10 * u).frame(maxWidth: .infinity, minHeight: device.line * u, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 5 * u).fill(m.id == now ? Color(hex: 0x2B2F35) : .clear)).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).id(m.id).accessibilityAddTraits(m.id == now ? .isSelected : [])
                        }
                    }
                }
                .overlay(alignment: .top) { if list.isEmpty { Text(t("model.none")).foregroundColor(Palette.soft).padding(12 * u) } }
                .onAppear { reader.scrollTo(now, anchor: .center) }
                .onChange(of: now) { n in reader.scrollTo(n) }
            }
            // For another pedal or preset, the list starts again at the model in use.
            .id("\(block.code) \(editor.index)")
        }
        .disabled(!session.isReady)
    }
}

/// The settings of the chosen pedal, in full rows, with the largest dials that fit.
struct DialGrid: View {
    @ObservedObject var session: Session
    let editor: Editor, block: Block
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    private struct Plan { var size: CGFloat, across: Int, column: CGFloat, gap: CGFloat, between: CGFloat }

    private func plan(_ n: Int, _ room: CGSize) -> Plan {
        if device == .phone {
            // Never more than two rows, spread over all the room there is
            let few = n < 5, across = few ? max(1, n) : (n + 1) / 2, rows: CGFloat = few ? 1 : 2, column = room.width / CGFloat(across)
            let size = max(24, min((few ? 84 : 68) * u, (room.height - 12) / rows - 40 * u, column - 6)), left = room.height - rows * (size + 34 * u)
            return Plan(size: size, across: across, column: column, gap: 0, between: max(4, left / (rows + 1)))
        }
        for k in stride(from: 100.0, through: 40, by: -2) {
            let size: CGFloat = k * u, gap: CGFloat = 4 * u, cell: CGFloat = size * 1.7 + gap   // as wide as drawn below
            let most = max(1, min(n, Int((room.width + gap) / cell))), rows = (n + most - 1) / most
            let high = CGFloat(rows) * (size + 36 * u) + CGFloat(rows - 1) * 12 * u
            if high <= room.height { return Plan(size: size, across: (n + rows - 1) / max(rows, 1), column: size * 1.7, gap: gap, between: 12 * u) }
        }
        return Plan(size: 40 * u, across: 6, column: 68 * u, gap: 4 * u, between: 12 * u)
    }

    var body: some View {
        let b = block, list = Array(Catalog.standard.parameters(b, model: editor.now.model(b), session.texts).enumerated())
        GeometryReader { g in
            let p = plan(list.count, g.size)
            VStack(spacing: p.between) {
                ForEach(Array(stride(from: 0, to: list.count, by: max(1, p.across))), id: \.self) { from in
                    HStack(spacing: p.gap) {
                        ForEach(list[from..<min(list.count, from + p.across)], id: \.offset) { k, q in one(b, k, q, p.size).frame(width: p.column) }
                    }
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .id("\(b.code) \(editor.now.model(b)) \(editor.index)").disabled(!session.isReady)
    }

    private func one(_ b: Block, _ k: Int, _ p: Parameter, _ size: CGFloat) -> some View {
        let t = session.texts, v = editor.now.value(b, k), shown = Catalog.standard.display(b, p, v, t), label = Catalog.standard.label(b, p)
        return VStack(spacing: 0) {
            if p.isSwitch {
                Button { editor.setValue(b, k, v == p.high ? p.low : p.high) } label: {
                    Capsule().fill(v == p.high ? Palette.accent : Palette.line).frame(width: size * 0.56, height: size * 0.3)
                        .overlay(alignment: v == p.high ? .trailing : .leading) { Circle().fill(Palette.ink).padding(size * 0.04) }.frame(width: size, height: size).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(label).accessibilityValue(shown)
            } else {
                TurnDial(label: label, shown: shown, value: v, low: p.low, high: p.high, normal: p.normal, size: size, set: { editor.setValue(b, k, $0, more: $1) }) { editor.isTurning = $0 }
            }
            Text(shown).font(Fonts.mono(13.5 * u)).frame(height: 18 * u)
            Text(label).font(Fonts.text(12 * u)).foregroundColor(Palette.soft).lineLimit(1).minimumScaleFactor(0.75).frame(height: 16 * u)
        }
    }
}
