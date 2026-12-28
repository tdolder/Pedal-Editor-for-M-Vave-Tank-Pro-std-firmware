import SwiftUI
import TankCore

/// The editor on a phone: one thing at a time, with a bar at the bottom to go from one to the other.
struct PhoneRoot: View {
    enum Screen: String, CaseIterable {
        case sound, presets, play, stage, more
        var key: String { switch self { case .sound: return "nav.sound"; case .play: return "app.play"; case .more: return "app.more"; default: return rawValue } }
        var icon: String { switch self { case .sound: return "dial.medium"; case .presets: return "list.bullet"; case .play: return "play"; case .stage: return "music.mic"; case .more: return "ellipsis" } }
        /// The pages of the editor that belong to this screen; the first one opens.
        var pages: [Session.Tab] { switch self { case .sound, .presets: return [.sound]; case .play: return [.drums, .looper, .tuner]; case .stage: return [.stage]; case .more: return [.sound, .library, .midi, .controls, .general, .manage] } }
    }
    @ObservedObject var session: Session
    let version: String, size: CGSize
    @State private var screen: Screen
    /// The page that this view itself opens; other changes come from elsewhere, for example after opening a preset.
    @State private var asked: Session.Tab?
    @State private var toast: String?

    init(session: Session, version: String, size: CGSize, first: String?) {
        self.session = session; self.version = version; self.size = size
        _screen = State(initialValue: first.flatMap(Screen.init(rawValue:)) ?? .sound)
    }

    var body: some View {
        let isLying = size.width > size.height, u = isLying ? 1 : max(0.82, min(size.width / 393, size.height / 700))
        Group {
            if let e = session.editor {
                if isLying && session.tab == .stage { PhoneStageLying(session: session, editor: e) { go(.sound) } } else {
                    VStack(spacing: 0) {
                        VStack(spacing: 11 * u) { header; content(e).frame(maxHeight: .infinity, alignment: .top) }.padding(.horizontal, 14 * u).padding(.top, 6 * u)
                        bar(u)
                    }
                    .frame(maxWidth: isLying ? .infinity : 393 * u)
                }
            } else { StartView(session: session, version: version).padding(.horizontal, 20).padding(.top, 8) }
        }
        .overlay(alignment: .bottom) { notes(u).padding(.horizontal, 14 * u).padding(.bottom, session.editor == nil ? 12 : 62 * u) }
        .environment(\.unit, u).environment(\.device, .phone).font(Fonts.text(14 * u)).foregroundColor(Palette.ink)
        .frame(width: size.width, height: size.height)
        .onAppear { if let p = screen.pages.first, session.editor != nil, session.tab != p { open(p) } }
        .onChange(of: session.tab) { p in
            if p == asked { asked = nil; return }
            if let s = Screen.allCases.first(where: { $0.pages.contains(p) }) { screen = s }
        }
        .onChange(of: session.status) { show($0) }
        .sheet(isPresented: Binding { !session.choices.isEmpty && session.editor != nil && session.connecting == nil } set: { if !$0 { session.dropChoices() } }) {
            PortChoice(session: session).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).phoneSheet(u, [.medium])
        }
    }

    private func open(_ p: Session.Tab) {
        guard session.tab != p else { return }
        asked = p; session.open(p); if session.tab != p { asked = nil }
    }
    private func go(_ s: Screen) {
        guard session.job == nil else { return }
        Field.leave()
        // Tapping "More" again goes back to its list, as does tapping any other screen that is already open.
        if !s.pages.contains(session.tab) || s == .more || s == .presets { open(s.pages[0]) }
        screen = s
    }

    // MARK: The parts that are always there

    private var header: some View {
        let t = session.texts
        return HStack(spacing: 8) {
            Logo(); Spacer(minLength: 0)
            if session.source != .pedal {
                Text(t(session.source == .lost ? "offline" : "app.notLinked")).font(Fonts.text(12)).foregroundColor(Color(hex: 0xFF9A70)).lineLimit(1).minimumScaleFactor(0.7)
                Button(t(session.source == .lost ? "link.again" : "link")) { session.connect() }.buttonStyle(SmallButton()).disabled(session.connecting != nil)
            } else if let e = session.editor, !e.canWrite, let i = e.pedalIndex, i != e.index {
                Button(t("trial.goto", Preset.label(i))) { session.start { await $0.go(i) } }.buttonStyle(SmallButton())
            }
        }
        .frame(height: 28)
    }

    private func bar(_ u: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Screen.allCases, id: \.self) { s in
                Button { go(s) } label: {
                    VStack(spacing: 3 * u) { Image(systemName: s.icon).font(.system(size: 19 * u)).frame(height: 22 * u); Text(session.texts(s.key)).font(Fonts.text(12 * u, .medium)).lineLimit(1) }
                        .foregroundColor(s == screen ? Palette.accent : Palette.soft).frame(maxWidth: .infinity, minHeight: 54 * u).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityIdentifier("bar." + s.rawValue).accessibilityAddTraits(s == screen ? .isSelected : [])
            }
        }
        .overlay(alignment: .top) { Palette.hair.frame(height: 1) }.background(Palette.panel.ignoresSafeArea(edges: [.bottom, .horizontal])).padding(.top, 10 * u)
    }

    /// Questions and progress, or what just happened.
    @ViewBuilder private func notes(_ u: CGFloat) -> some View {
        if let e = session.editor, session.job != nil || e.next != nil || (session.back != nil && session.source == .pedal) { Questions(session: session, editor: e) }
        else if let toast, session.editor != nil {
            Text(toast).font(Fonts.text(14 * u)).foregroundColor(Palette.panel).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.ink)).shadow(color: .black.opacity(0.6), radius: 12, y: 6).onTapGesture { self.toast = nil }.transition(.opacity)
                .task(id: toast) { try? await Task.sleep(nanoseconds: UInt64(1.5e9 + Double(toast.count) * 0.05e9)); if !Task.isCancelled { withAnimation { self.toast = nil } } }
        }
    }
    private func show(_ s: String) { if !s.isEmpty { withAnimation(.easeOut(duration: 0.15)) { toast = s } } }

    // MARK: The screens

    @ViewBuilder private func content(_ e: Editor) -> some View {
        let t = session.texts, away = session.source == .lost
        switch screen {
        case .sound: PhoneSound(session: session, editor: e).disabled(away)
        case .presets: VStack(alignment: .leading, spacing: 11) { title(t("presets")); AllPresets(session: session, editor: e) }.disabled(away)
        case .play:
            VStack(spacing: 12) {
                PhoneTabs(names: [(Session.Tab.drums, t("drums")), (.looper, t("looper")), (.tuner, t("tuner"))], chosen: session.tab) { open($0) }
                switch session.tab {
                case .looper: LooperPage(session: session, editor: e)
                case .tuner: TunerPage(session: session, editor: e)
                default: DrumsPage(session: session, editor: e)
                }
            }
        case .stage: PhoneStage(session: session, editor: e).disabled(away)
        case .more:
            if session.tab == .sound { PhoneMore(session: session, editor: e, version: version) { open($0) } } else {
                VStack(alignment: .leading, spacing: 11) {
                    HStack(spacing: 8) {
                        Button { open(.sound) } label: { Image(systemName: "chevron.left").font(.system(size: 16, weight: .medium)).frame(width: 12) }.buttonStyle(EditorButton()).accessibilityLabel(t("app.back"))
                        title(t(session.tab.key))
                    }
                    switch session.tab {
                    case .library: LibraryPage(session: session, editor: e)
                    case .midi: MIDIPage(session: session, editor: e)
                    case .controls: ControlsPage(session: session, editor: e)
                    case .general: GeneralPage(session: session, editor: e)
                    default: ManagePage(session: session, editor: e)
                    }
                }
            }
        }
    }
    private func title(_ s: String) -> some View { Text(s).font(Fonts.text(24, .semibold)).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader) }
}

private struct SmallButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(Fonts.text(13, .semibold)).lineLimit(1).fixedSize().foregroundColor(Palette.onAccent).padding(.horizontal, 12).frame(height: 28).background(Capsule().fill(Palette.accent)).opacity(c.isPressed ? 0.8 : 1).contentShape(Capsule().inset(by: -8))
    }
}

/// A choice between screens that belong together.
private struct PhoneTabs: View {
    let names: [(Session.Tab, String)], chosen: Session.Tab, open: (Session.Tab) -> Void
    @Environment(\.unit) private var u
    var body: some View {
        HStack(spacing: 0) {
            ForEach(names, id: \.0) { tab, name in
                Button { open(tab) } label: {
                    Text(name).font(Fonts.text(14 * u, .medium)).foregroundColor(tab == chosen ? Palette.back : Palette.soft).frame(maxWidth: .infinity, minHeight: 34 * u).background(RoundedRectangle(cornerRadius: 8 * u).fill(tab == chosen ? Palette.ink : .clear)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(tab == chosen ? .isSelected : [])
            }
        }
        .padding(4 * u).background(RoundedRectangle(cornerRadius: 11 * u).fill(Palette.panel))
    }
}

extension View {
    /// The look of what slides up from the bottom; it does not take over the measures by itself.
    func phoneSheet(_ u: CGFloat, _ heights: Set<PresentationDetent>) -> some View {
        background(Palette.panel.ignoresSafeArea()).presentationDetents(heights).presentationDragIndicator(.visible)
            .environment(\.unit, u).environment(\.device, .phone).font(Fonts.text(14 * u)).foregroundColor(Palette.ink).preferredColorScheme(.dark)
    }
}

// MARK: Sound

private struct PhoneSound: View {
    @ObservedObject var session: Session
    let editor: Editor
    @State private var choosesModel = false
    @Environment(\.unit) private var u

    var body: some View {
        let t = session.texts, preset = editor.now, seen = editor.visible, b = seen.contains(session.block) ? session.block : seen.first ?? .amp
        VStack(spacing: 11 * u) {
            HStack(spacing: 8 * u) {
                NamePlate(session: session, editor: editor, size: 21, height: 38)
                Button { session.undo() } label: { Image(systemName: "arrow.uturn.backward").font(.system(size: 15 * u, weight: .medium)).frame(width: 14 * u) }.buttonStyle(EditorButton()).opacity(editor.canUndo ? 1 : 0.4).disabled(!editor.canUndo).accessibilityLabel(t("undo"))
                Button(t("save")) { Field.leave(); session.save() }.buttonStyle(EditorButton(main: editor.unsaved != nil)).opacity(editor.unsaved == nil ? 0.5 : 1)
            }
            HStack(spacing: 0) {
                TopDial.volume(session, editor, 44); Spacer(minLength: 0)
                TopDial.tempo(session, editor, 44); Spacer(minLength: 0)
                Button(t("tap")) { editor.tap() }.buttonStyle(EditorButton()); Spacer(minLength: 0)
                add(t); Spacer(minLength: 0); more(b, t)
            }
            GeometryReader { g in BoardView(layout: layout(seen, g.size.width), session: session, editor: editor, tapsSwitch: true) }
                .frame(height: boardHeight(seen)).padding(.horizontal, -8 * u).zIndex(1)
            HStack(spacing: 8 * u) {
                Text(t("block." + b.code)).font(Fonts.text(14 * u, .semibold)).lineLimit(1).fixedSize()
                Button { choosesModel = true } label: {
                    HStack(spacing: 6 * u) { Text(Catalog.standard.modelName(b, model: preset.model(b), names: editor.names, t)).font(Fonts.mono(14 * u)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading); Image(systemName: "chevron.down").font(.system(size: 11 * u, weight: .semibold)) }
                        .padding(.horizontal, 12 * u).frame(height: 36 * u).background(RoundedRectangle(cornerRadius: 9 * u).fill(Palette.back)).overlay(RoundedRectangle(cornerRadius: 9 * u).strokeBorder(Palette.field)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityIdentifier("model")
                onOff(b, preset.isOn(b), t)
            }
            if !preset.isKnownFormat { Text(t("bad.format")).foregroundColor(Color(hex: 0xFF9A70)) }
            DialGrid(session: session, editor: editor, block: b).opacity(preset.isOn(b) ? 1 : 0.45).padding(4 * u).background(RoundedRectangle(cornerRadius: 14 * u).fill(Palette.panel))
            HStack(spacing: 8 * u) {
                let first = editor.index / 4 * 4
                ForEach(first..<(first + 4), id: \.self) { i in
                    let chosen = i == editor.index
                    Button { session.start { await $0.go(i) } } label: {
                        Text(Preset.label(i)).font(Fonts.mono(14 * u)).foregroundColor(chosen ? Palette.accent : Palette.ink).frame(maxWidth: .infinity, minHeight: 36 * u)
                            .background(RoundedRectangle(cornerRadius: 9 * u).fill(chosen ? Palette.chosen : .clear)).overlay(RoundedRectangle(cornerRadius: 9 * u).strokeBorder(chosen ? Palette.accent : Palette.line)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("\(Preset.label(i)) \(editor.preset(i).name)").accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
        }
        .disabled(!session.isReady)
        .sheet(isPresented: $choosesModel) {
            VStack(spacing: 12 * u) {
                HStack { Text(t("app.modelFor", t("block." + b.code))).font(Fonts.text(18 * u, .semibold)); Spacer(); Button(t("close")) { choosesModel = false }.buttonStyle(EditorButton()) }
                ModelList(session: session, editor: editor, block: b) { choosesModel = false }
            }
            .padding(EdgeInsets(top: 22, leading: 14, bottom: 0, trailing: 14)).phoneSheet(u, [.fraction(0.75), .large])
        }
        .onChange(of: choosesModel) { on in if !on { session.modelQuery = "" } }
    }

    private func layout(_ seen: [Block], _ width: CGFloat) -> BoardLayout { BoardLayout(compact: seen, drawings: BoardView.widths, room: max(200, width)) }
    /// Known before the board is drawn, so that everything below it is in its place at once.
    private func boardHeight(_ seen: [Block]) -> CGFloat { let l = layout(seen, 381 * u); return l.height * l.scale }

    private func onOff(_ b: Block, _ on: Bool, _ t: Texts) -> some View {
        Button { editor.toggle(b) } label: {
            HStack(spacing: 8 * u) { Circle().fill(on ? Palette.lamp : Palette.lampOff).frame(width: 10 * u, height: 10 * u).shadow(color: on ? Palette.lamp : .clear, radius: 4); Text(t(on ? "on" : "off")).font(Fonts.text(14 * u, .medium)) }
                .foregroundColor(on ? Palette.ink : Palette.soft).frame(minWidth: 74 * u, minHeight: 36 * u).background(Capsule().fill(on ? Palette.accent.opacity(0.13) : .clear)).overlay(Capsule().strokeBorder(on ? Palette.accent : Palette.line)).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityIdentifier("onoff").accessibilityLabel(t("onoff", t("block." + b.code))).accessibilityValue(t(on ? "on" : "off"))
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 15 * u, weight: .medium)).foregroundColor(Palette.ink).frame(width: 38 * u, height: 36 * u).overlay(RoundedRectangle(cornerRadius: 7 * u).strokeBorder(Palette.line)).contentShape(Rectangle())
    }
    private func add(_ t: Texts) -> some View {
        let hidden = Block.allCases.filter { !editor.visible.contains($0) }
        return Menu { ForEach(hidden) { h in Button(t("block." + h.code)) { session.reveal(h) } } } label: { icon("plus") }.disabled(hidden.isEmpty).opacity(hidden.isEmpty ? 0.4 : 1).accessibilityLabel(t("pedal.add"))
    }
    private func more(_ b: Block, _ t: Texts) -> some View {
        let name = t("block." + b.code), i = editor.visible.firstIndex(of: b) ?? 0
        return Menu {
            Section {
                Button(t(editor.compared != nil ? "mine" : "compare")) { session.start { await $0.compare() } }.disabled(editor.unsaved == nil)
                Button(t("discard"), role: .destructive) { session.start { await $0.discard() } }.disabled(editor.unsaved == nil)
            }
            Section {
                Button(t("app.moveLeft", name)) { editor.move(b, by: -1) }.disabled(i == 0)
                Button(t("app.moveRight", name)) { editor.move(b, by: 1) }.disabled(i == editor.visible.count - 1)
                Button(t("app.defaults", name)) { editor.setDefaults(b) }
                Button(t("app.hide", name)) { editor.hide(b) }
                if b == .amp || b == .cab { Button(t("own.load")) { session.openLibrary(b) } }
            }
        } label: { icon("ellipsis") }.accessibilityLabel(t("app.more")).accessibilityIdentifier("options")
    }
}

// MARK: Presets

/// All presets in one list, with a way to jump to a bank.
struct AllPresets: View {
    @ObservedObject var session: Session
    let editor: Editor
    /// After a choice.
    var chosen: () -> Void = {}
    @Environment(\.unit) private var u
    var body: some View {
        let t = session.texts, q = session.query.trimmingCharacters(in: .whitespaces), list = q.isEmpty ? Array(0..<Preset.count) : session.found
        ScrollViewReader { reader in
            VStack(spacing: 11 * u) {
                SearchField(text: $session.query, prompt: t("q.hint"), label: t("q.label"))
                if q.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6 * u) {
                            // Not the plain numbers: those are the presets in the list below, which would not scroll then
                            ForEach(0..<(Preset.count / 4), id: \.description) { b in
                                Button { withAnimation { reader.scrollTo(b * 4, anchor: .top) }; session.bank = b } label: {
                                    Text("\(b + 1)").font(Fonts.mono(14 * u)).foregroundColor(b == session.bank ? Palette.back : Palette.soft).frame(width: 36 * u, height: 36 * u).background(RoundedRectangle(cornerRadius: 8 * u).fill(b == session.bank ? Palette.ink : Palette.raised)).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).id("bank \(b)").accessibilityLabel(t("bank.n", b + 1))
                            }
                        }
                    }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8 * u) {
                        ForEach(list, id: \.self) { i in
                            VStack(alignment: .leading, spacing: 6 * u) {
                                if q.isEmpty, i % 4 == 0 { Text(t("bank.n", i / 4 + 1)).font(Fonts.text(13 * u)).foregroundColor(Palette.soft).padding(.top, 4 * u) }
                                row(i, t)
                            }
                        }
                        if list.isEmpty { Text(t("list.none")).foregroundColor(Palette.soft).padding(12 * u) }
                    }
                    .padding(.bottom, 10 * u)
                }
                .scrollDismissesKeyboard(.immediately)
            }
            .onAppear { let b = editor.index / 4; session.bank = b; reader.scrollTo(b * 4, anchor: .top); reader.scrollTo("bank \(b)", anchor: .center) }
        }
        .disabled(!session.isReady)
    }

    private func row(_ i: Int, _ t: Texts) -> some View {
        let p = editor.preset(i), here = i == editor.index
        return Button { Field.leave(); session.start { await $0.go(i) }; chosen() } label: {
            HStack(spacing: 10 * u) {
                Text(Preset.label(i)).font(Fonts.mono(14 * u)).foregroundColor(here ? Palette.accent : Palette.soft).frame(width: 34 * u, alignment: .leading)
                VStack(alignment: .leading, spacing: 4 * u) {
                    HStack(spacing: 7 * u) { Text(p.name.isEmpty ? t("noname") : p.name).font(Fonts.text(15 * u, .medium)).lineLimit(1); if here && editor.unsaved != nil { Circle().fill(Palette.accent).frame(width: 7 * u, height: 7 * u) } }
                    SmallPedals(preset: p, height: 18, gap: 3, room: 230)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Footswitch(isLit: i == editor.pedalIndex ?? editor.index, size: 24 * u)
            }
            .padding(.horizontal, 12 * u).frame(height: 58 * u).background(RoundedRectangle(cornerRadius: 10 * u).fill(here ? Palette.chosen : Palette.raised)).overlay(RoundedRectangle(cornerRadius: 10 * u).strokeBorder(here ? Palette.accent : .clear)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel("\(Preset.label(i)) \(p.name)").accessibilityAddTraits(here ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: Stage

/// One of the four large switches.
private struct PhonePad: View {
    @ObservedObject var session: Session
    let editor: Editor, index: Int, room: CGFloat
    @Environment(\.unit) private var u
    var body: some View {
        let p = editor.preset(index), here = index == editor.index, name = p.name.isEmpty ? session.texts("noname") : p.name
        Button { session.start { await $0.go(index) } } label: {
            VStack(spacing: 6 * u) {
                VStack(alignment: .leading, spacing: 2 * u) {
                    Text(Preset.label(index)).font(Fonts.mono(16 * u)).foregroundColor(here ? Palette.accent : Palette.soft)
                    Text(name).font(Fonts.text(20 * u, .semibold)).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 48 * u, maxHeight: 48 * u, alignment: .topLeading)
                }
                GeometryReader { g in Footswitch(isLit: index == editor.pedalIndex ?? editor.index, size: min(120 * u, g.size.width, g.size.height)).frame(width: g.size.width, height: g.size.height) }
                SmallPedals(preset: p, height: 24, gap: 3, room: room)
            }
            .padding(13 * u).frame(maxWidth: .infinity, maxHeight: .infinity).background(RoundedRectangle(cornerRadius: 14 * u).fill(here ? Palette.chosen : Palette.panel)).overlay(RoundedRectangle(cornerRadius: 14 * u).strokeBorder(here ? Palette.accent : .clear, lineWidth: 2)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel("\(Preset.label(index)) \(p.name)").accessibilityAddTraits(here ? [.isButton, .isSelected] : .isButton)
    }
}
@MainActor private extension Session { func bankStep(_ n: Int) { start { e in await e.go((e.index + 4 * n + Preset.count) % Preset.count) } } }
private struct StagePlate: View {
    init(_ s: Session, _ e: Editor) { label = Preset.label(e.index); name = e.now.name.isEmpty ? s.texts("noname") : e.now.name }
    let label: String, name: String
    @Environment(\.unit) private var u
    var body: some View {
        Plate { HStack(spacing: 10 * u) { Text(label); Text(name).lineLimit(1) }.font(Fonts.plate(21 * u)).frame(height: 38 * u) }.accessibilityElement(children: .combine)
    }
}

private struct PhoneStage: View {
    @ObservedObject var session: Session
    let editor: Editor
    @Environment(\.unit) private var u
    var body: some View {
        let t = session.texts, first = editor.index / 4 * 4
        VStack(spacing: 10 * u) {
            HStack { StagePlate(session, editor); Spacer(); Text(verbatim: "\(editor.now.tempo) BPM").font(Fonts.mono(20 * u)).lineLimit(1).fixedSize() }
            ForEach([first, first + 2], id: \.self) { i in HStack(spacing: 10 * u) { PhonePad(session: session, editor: editor, index: i, room: 142); PhonePad(session: session, editor: editor, index: i + 1, room: 142) } }
            HStack {
                step("chevron.left", t("bank.prev"), -1); Text(t("bank.n", first / 4 + 1)).font(Fonts.text(15 * u, .semibold)).frame(maxWidth: .infinity); step("chevron.right", t("bank.next"), 1)
            }
        }
        .disabled(!session.isReady)
    }
    private func step(_ icon: String, _ label: String, _ n: Int) -> some View {
        Button { session.bankStep(n) } label: { Image(systemName: icon).font(.system(size: 16 * u, weight: .medium)).frame(width: 30 * u) }.buttonStyle(EditorButton()).accessibilityLabel(label)
    }
}

/// The phone on its side: four switches next to each other and nothing else.
private struct PhoneStageLying: View {
    @ObservedObject var session: Session
    let editor: Editor, close: () -> Void
    @Environment(\.unit) private var u
    var body: some View {
        let t = session.texts, first = editor.index / 4 * 4
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 14, weight: .medium)) }.buttonStyle(EditorButton()).accessibilityLabel(t("close"))
                StagePlate(session, editor); Spacer(minLength: 0); Logo(); Spacer(minLength: 0)
                Text(verbatim: "\(editor.now.tempo) BPM").font(Fonts.mono(17)).lineLimit(1).fixedSize()
                ForEach([(-1, "chevron.left", "bank.prev"), (1, "chevron.right", "bank.next")], id: \.0) { n, icon, name in
                    Button { session.bankStep(n) } label: { Image(systemName: icon).font(.system(size: 16, weight: .medium)).frame(width: 30) }.buttonStyle(EditorButton()).accessibilityLabel(t(name))
                }
            }
            HStack(spacing: 12) { ForEach(first..<(first + 4), id: \.self) { PhonePad(session: session, editor: editor, index: $0, room: 142) } }
        }
        .disabled(!session.isReady).padding(.horizontal, 6).padding(.vertical, 10)
    }
}

// MARK: More

private struct PhoneMore: View {
    @ObservedObject var session: Session
    let editor: Editor, version: String, open: (Session.Tab) -> Void
    @Environment(\.unit) private var u
    var body: some View {
        let t = session.texts, linked = session.source == .pedal
        ScrollView {
            VStack(alignment: .leading, spacing: 11 * u) {
                Text(t("app.more")).font(Fonts.text(24 * u, .semibold)).accessibilityAddTraits(.isHeader)
                line("dial.low", t("nav.feet"), t("app.feet")) { open(.controls) }
                line("square.and.arrow.down", t("lib.title"), t("app.lib")) { session.openLibrary(session.libraryKind) }
                line("pianokeys", t("midi"), t("app.midi")) { open(.midi) }
                line("slider.horizontal.3", t("general"), t("app.general")) { open(.general) }
                line("archivebox", t("files.title"), t("app.files")) { open(.manage) }
                HStack(spacing: 12 * u) {
                    Image(systemName: "globe").font(.system(size: 17 * u)).foregroundColor(Palette.accent).frame(width: 24 * u)
                    Text(t("language.label")).font(Fonts.text(15 * u, .medium)); Spacer(); Languages(session: session)
                }
                .padding(.horizontal, 12 * u).frame(height: 54 * u).background(RoundedRectangle(cornerRadius: 10 * u).fill(Palette.raised))
                VStack(alignment: .leading, spacing: 10 * u) {
                    HStack { Text(linked ? t("app.linked") : t("offline")).font(Fonts.text(15 * u, .semibold)); Spacer(); if linked, !editor.firmware.isEmpty { Text(t("fw", editor.firmware)).font(Fonts.mono(12 * u)).foregroundColor(Palette.soft) } }
                    if !linked { Quiet(session.label) } else if !editor.canWrite { Quiet(t("read.fw", editor.firmware)) }
                    Button { session.leave() } label: { Text(t(linked ? "trial.stop" : "source")).frame(maxWidth: .infinity) }.buttonStyle(WideButton())
                }
                .padding(14 * u).background(RoundedRectangle(cornerRadius: 10 * u).fill(Palette.panel))
                Text(verbatim: "Pedal Editor by Mr.Tee \(version)").font(Fonts.mono(11.5 * u)).foregroundColor(Palette.soft).frame(maxWidth: .infinity)
            }
            .padding(.bottom, 10 * u)
        }
    }
    private func line(_ icon: String, _ name: String, _ about: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12 * u) {
                Image(systemName: icon).font(.system(size: 17 * u)).foregroundColor(Palette.accent).frame(width: 24 * u)
                VStack(alignment: .leading, spacing: 1 * u) { Text(name).font(Fonts.text(15 * u, .medium)); Text(about).font(Fonts.text(12 * u)).foregroundColor(Palette.soft) }
                Spacer(); Image(systemName: "chevron.right").font(.system(size: 13 * u, weight: .medium)).foregroundColor(Palette.soft)
            }
            .padding(.horizontal, 12 * u).frame(height: 54 * u).background(RoundedRectangle(cornerRadius: 10 * u).fill(Palette.raised)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine)
    }
}
private struct WideButton: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(Fonts.text(14, .medium)).foregroundColor(Palette.ink).frame(height: 36).background(RoundedRectangle(cornerRadius: 8).fill(c.isPressed ? Palette.hair : .clear)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line)).contentShape(Rectangle())
    }
}
