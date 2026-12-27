import SwiftUI
import TankCore

public struct RootView: View {
    @ObservedObject var session: Session
    private let version: String
    public init(session: Session, version: String) { self.session = session; self.version = version }

    public var body: some View {
        GeometryReader { g in
            let u = max(0.6, min(g.size.width / 1400, g.size.height / 760))
            VStack(spacing: 0) {
                TopBar(session: session).padding([.horizontal, .top], 12 * u)
                if let e = session.editor { WorkView(session: session, editor: e) } else { StartView(session: session) }
                footer(u)
            }
            .environment(\.unit, u).font(Fonts.text(13 * u)).foregroundColor(Palette.ink)
            .frame(width: g.size.width, height: g.size.height).background(Palette.back)
        }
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
                Text("Pedal Editor by Mr.Tee \(version)")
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
    var body: some View {
        let t = session.texts
        HStack(spacing: 12 * u) {
            HStack(alignment: .firstTextBaseline, spacing: 6 * u) {
                Text(verbatim: "Pedal Editor").font(Fonts.plate(20 * u)).foregroundColor(Palette.cream)
                Text(verbatim: "by Mr.Tee").font(Fonts.plate(15 * u)).foregroundColor(Palette.accent)
            }
            if session.editor != nil { tabs(t) }
            Spacer()
            HStack(spacing: 2 * u) {
                ForEach(Texts.languages, id: \.self) { l in
                    Button { session.setLanguage(l) } label: {
                        Text(l.uppercased()).font(Fonts.text(12 * u, .medium)).foregroundColor(l == t.language ? Palette.back : Palette.soft)
                            .frame(width: 32 * u, height: 24 * u).background(RoundedRectangle(cornerRadius: 5 * u).fill(l == t.language ? Palette.ink : .clear)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(Texts(l)("language")).accessibilityAddTraits(l == t.language ? .isSelected : [])
                }
            }
            if session.source == .pedal { Button(t("trial.stop")) { session.leave() }.buttonStyle(EditorButton()) }
        }
        .padding(.horizontal, 16 * u).frame(height: 46 * u).panel()
    }

    private func tabs(_ t: Texts) -> some View {
        HStack(spacing: 2 * u) {
            ForEach(Session.Tab.allCases, id: \.self) { p in
                let chosen = p == session.tab
                Button { session.open(p) } label: {
                    Text(t(p.key)).font(Fonts.text(14 * u, .medium)).foregroundColor(chosen ? Palette.ink : Palette.soft).lineLimit(1).fixedSize().padding(.horizontal, 10 * u).frame(height: 46 * u)
                        .overlay(alignment: .bottom) { (chosen ? Palette.accent : .clear).frame(height: 2 * u) }.contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .disabled(session.job != nil)
    }
}

private struct StartView: View {
    @ObservedObject var session: Session
    @Environment(\.unit) private var u
    var body: some View {
        let t = session.texts
        VStack(alignment: .leading, spacing: 20 * u) {
            Plate { HStack(alignment: .firstTextBaseline, spacing: 9 * u) { Text(verbatim: "Pedal Editor").font(Fonts.plate(38 * u)); Text(verbatim: "by Mr.Tee").font(Fonts.plate(23 * u)).foregroundColor(Color(hex: 0xA5371F)) }.padding(5 * u) }
            HStack(spacing: 8 * u) { ForEach(Block.allCases) { UnitView(block: $0, isOn: true, height: 78 * u) } }
            Text(t("trial.title")).font(Fonts.text(26 * u, .semibold))
            Text(t("trial.text")).foregroundColor(Palette.soft).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8 * u) { ForEach(1..<4) { n in Text("\(n).  " + t("trial.\(n)")) } }
            if let job = session.connecting { Progress(job: job) } else {
                HStack(spacing: 8 * u) {
                    Button(t("link")) { session.connect() }.buttonStyle(EditorButton(main: true))
                    Button(t("start.open")) { session.picking = .open }.buttonStyle(EditorButton())
                    Button(t("start.demo")) { session.openSample() }.buttonStyle(EditorButton())
                }
                PortChoice(session: session)
                if session.choices.isEmpty { Text(session.status).foregroundColor(Palette.soft).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .padding(32 * u).frame(width: 800 * u, alignment: .leading).panel().frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Only when it is not clear which device is the pedal.
private struct PortChoice: View {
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

private struct Progress: View {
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
    var body: some View {
        VStack(spacing: 12 * u) {
            banner
            if session.tab == .stage { StagePage(session: session, editor: editor) } else {
                HStack(alignment: .top, spacing: 12 * u) {
                    PresetList(session: session, editor: editor).frame(width: 250 * u).disabled(session.source == .lost)
                    if session.tab == .sound { SoundView(session: session, editor: editor).disabled(session.source == .lost) } else {
                        VStack(spacing: 12 * u) {
                            TitleRow(session: session, editor: editor)
                            switch session.tab {
                            case .drums: DrumsPage(session: session, editor: editor)
                            case .looper: LooperPage(session: session, editor: editor)
                            case .library: LibraryPage(session: session, editor: editor)
                            case .midi: MIDIPage(session: session, editor: editor)
                            case .controls: ControlsPage(session: session, editor: editor)
                            case .manage: ManagePage(session: session, editor: editor)
                            default: TunerPage(session: session, editor: editor)
                            }
                        }
                    }
                }
            }
        }
        .padding(12 * u).frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { floating.padding(.bottom, 14 * u) }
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

    /// Questions and progress lie over the bottom of the window, so nothing jumps.
    @ViewBuilder private var floating: some View {
        let t = session.texts
        if let job = session.job { card { Progress(job: job) } }
        else if let n = editor.next {
            card {
                HStack(spacing: 8 * u) {
                    Text(t("guard.text", Preset.label(editor.index))).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Button(t("guard.save", Preset.label(n))) { session.start { await $0.saveAndGo() } }.buttonStyle(EditorButton(main: true))
                    Button(t("guard.drop")) { session.start { await $0.dropAndGo() } }.buttonStyle(EditorButton())
                    Button(t("guard.stay")) { editor.stay() }.buttonStyle(EditorButton())
                }
            }
        } else if let b = session.back, session.source == .pedal {
            card {
                HStack(spacing: 8 * u) {
                    Text(t("back.text", Preset.label(b.index))).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Button(t("back.put")) { session.putBack() }.buttonStyle(EditorButton(main: true))
                    Button(t("back.drop")) { session.forgetBack() }.buttonStyle(EditorButton())
                }
            }
        }
    }
    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        content().padding(.horizontal, 14 * u).padding(.vertical, 12 * u).frame(width: 760 * u).background(RoundedRectangle(cornerRadius: 10 * u).fill(Color(hex: 0x26292E)))
            .overlay(RoundedRectangle(cornerRadius: 10 * u).strokeBorder(Palette.accent)).shadow(color: .black, radius: 20 * u, y: 8 * u)
    }

    private func strip(_ title: String?, _ text: String, @ViewBuilder _ buttons: () -> some View) -> some View {
        HStack(spacing: 8 * u) {
            if let title { Text(title).fontWeight(.semibold).foregroundColor(Color(hex: 0xFF9A70)) }
            Text(text); Spacer(); buttons()
        }
        .padding(.leading, 14 * u).padding(.trailing, 8 * u).frame(height: 42 * u).background(RoundedRectangle(cornerRadius: 10 * u).fill(Color(hex: 0x2A1A12)))
    }
}

private struct PresetList: View {
    @ObservedObject var session: Session
    let editor: Editor
    @Environment(\.unit) private var u
    var body: some View {
        let t = session.texts, searching = !session.query.trimmingCharacters(in: .whitespaces).isEmpty
        VStack(alignment: .leading, spacing: 12 * u) {
            HStack { Text(t("presets")).font(Fonts.text(14 * u, .semibold)); Spacer(); if !searching { Text(t("bank.n", session.bank + 1)).font(Fonts.mono(12 * u)).foregroundColor(Palette.soft) } }
            SearchField(text: $session.query, prompt: t("q.hint"), label: t("q.label"))
            if !searching {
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
                    ForEach(session.found, id: \.self) { row($0, t) }
                    if session.found.isEmpty { Text(t("list.none")).foregroundColor(Palette.soft) }
                }
            }
        }
        .padding(.horizontal, 12 * u).padding(.vertical, 14 * u).frame(maxHeight: .infinity, alignment: .top).panel()
    }

    private func row(_ i: Int, _ t: Texts) -> some View {
        let p = editor.preset(i), chosen = i == editor.index, lit = i == editor.pedalIndex ?? editor.index
        let on = p.order.filter(p.isOn), wide = on.reduce(CGFloat(on.count - 1) * 4) { $0 + UnitDrawing.of($1).width * 0.15 }
        return Button { session.start { await $0.go(i) } } label: {
            VStack(alignment: .leading, spacing: 8 * u) {
                HStack(spacing: 9 * u) {
                    Text(Preset.label(i)).font(Fonts.mono(13 * u)).foregroundColor(chosen ? Palette.ink : Palette.soft)
                    Text(p.name.isEmpty ? t("noname") : p.name).font(Fonts.text(14 * u, .medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    if chosen && editor.unsaved != nil { Circle().fill(Palette.accent).frame(width: 8 * u, height: 8 * u).help(t("state.dirty")) }
                    Footswitch(isLit: lit, size: 28 * u).padding(.vertical, -5 * u)
                }
                // Many pedals become a little smaller, so they stay on one line.
                HStack(spacing: 4 * u) { ForEach(on) { UnitView(block: $0, isOn: true, height: 25 * u * min(1, 204 / max(wide, 1))) } }.frame(height: 25 * u)
            }
            .padding(10 * u).background(RoundedRectangle(cornerRadius: 8 * u).fill(chosen ? Palette.chosen : Palette.raised))
            .overlay(RoundedRectangle(cornerRadius: 8 * u).strokeBorder(chosen ? Palette.accent : .clear)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel("\(Preset.label(i)) \(p.name)").accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
    }
}

private struct SoundView: View {
    @ObservedObject var session: Session
    let editor: Editor
    @Environment(\.unit) private var u
    var body: some View {
        let t = session.texts, preset = editor.now, seen = editor.visible, b = seen.contains(session.block) ? session.block : seen.first ?? .amp
        GeometryReader { g in
            let layout = BoardView.layout(seen, room: max(200, g.size.width - 24 * u), most: g.size.height * 0.42)
            VStack(spacing: 12 * u) {
                TitleRow(session: session, editor: editor)
                VStack(alignment: .leading, spacing: 6 * u) {
                    tools(b, preset, t).frame(height: 32 * u).padding(.horizontal, 6 * u)
                    BoardView(layout: layout, session: session, editor: editor).frame(maxWidth: .infinity)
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
                        .foregroundColor(Palette.ink).padding(.horizontal, 10 * u).frame(height: 30 * u).overlay(RoundedRectangle(cornerRadius: 7 * u).strokeBorder(Palette.line)).contentShape(Rectangle())
                }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            }
            Button { editor.toggle(b) } label: {
                HStack(spacing: 8 * u) { Circle().fill(on ? Palette.lamp : Palette.lampOff).frame(width: 8 * u, height: 8 * u); Text(t(on ? "on" : "off")).font(Fonts.text(12 * u, .medium)).frame(minWidth: 22 * u, alignment: .leading) }
                    .padding(.horizontal, 12 * u).frame(height: 30 * u).overlay(Capsule().strokeBorder(Palette.line)).contentShape(Capsule())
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
        Button(action: action) { Image(systemName: name).font(.system(size: 13 * u, weight: .medium)).foregroundColor(Color(hex: 0xC3C7CC)).frame(width: 30 * u, height: 30 * u).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

/// The name plate, volume, tempo, and what you can do with the preset.
private struct TitleRow: View {
    @ObservedObject var session: Session
    let editor: Editor
    @State private var name = ""
    /// The preset in which you are typing a name, so that one undo takes back the whole name.
    @State private var typing: Int?
    @State private var focused = false
    @Environment(\.unit) private var u
    var body: some View {
        let t = session.texts, p = editor.now, mine = editor.compared != nil, changed = editor.unsaved != nil
        HStack(spacing: 6 * u) {
            Plate {
                HStack(spacing: 11 * u) {
                    Text(Preset.label(editor.index)).fixedSize()
                    Field(text: $name, prompt: t("noname"), label: t("name.label"), hint: t("name.hint"), face: .plate, size: 24 * u, height: 40 * u, color: Palette.dark, promptColor: Palette.dark.opacity(0.5), isOnLight: true, onFocus: { focused = $0; if !$0 { typing = nil } }, onReturn: Field.leave)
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
                .font(Fonts.plate(24 * u)).frame(height: 44 * u)
            }
            .frame(width: 262 * u)
            Spacer(minLength: 0)
            top("volume", { $0.volume }, 0, 100, t) { editor.setVolume($0, more: $1) }
            top("tempo", { $0.tempo }, 40, 240, t) { editor.setTempo($0, more: $1) }
            Button(t("tap")) { editor.tap() }.buttonStyle(EditorButton())
            Button(t("undo")) { session.undo() }.buttonStyle(EditorButton()).opacity(editor.canUndo ? 1 : 0.5)
            Button(t(mine ? "mine" : "compare")) { session.start { await $0.compare() } }.buttonStyle(EditorButton())
            Button(t("discard")) { session.start { await $0.discard() } }.buttonStyle(EditorButton())
            Button(t("save")) { Field.leave(); session.save() }.buttonStyle(EditorButton(main: changed))
        }
        .disabled(!session.isReady)
    }

    private func top(_ key: String, _ get: @escaping (Preset) -> Int, _ low: Int, _ high: Int, _ t: Texts, _ set: @escaping (Int, Bool) -> Void) -> some View {
        let v = get(editor.now)
        return HStack(spacing: 4 * u) {
            TurnDial(label: t(key), shown: "\(v)", value: v, low: low, high: high, size: 46 * u, set: set) { editor.isTurning = $0 }
            VStack(alignment: .leading, spacing: 0) { NumberField(label: t("as.number", t(key)), value: v, now: { get(editor.now) }) { set($0, false) }; Text(t(key)).font(Fonts.text(12 * u)).foregroundColor(Palette.soft).fixedSize() }
        }
    }
}

private struct ModelList: View {
    @ObservedObject var session: Session
    let editor: Editor, block: Block
    @Environment(\.unit) private var u
    var body: some View {
        let t = session.texts, c = Catalog.standard, q = session.modelQuery.trimmingCharacters(in: .whitespaces).lowercased(), now = editor.now.model(block)
        let list = (0..<c.count(block)).map { (id: $0, name: c.modelName(block, model: $0, names: editor.names, t)) }.filter { q.isEmpty || $0.name.lowercased().contains(q) }
        VStack(spacing: 6 * u) {
            SearchField(text: $session.modelQuery, prompt: t("trial.search", c.count(block)), label: t("model.search"))
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 1 * u) {
                        ForEach(list, id: \.id) { m in
                            Button { session.start { await $0.setModel(block, m.id) } } label: {
                                Text(m.name).font(Fonts.mono(12 * u)).lineLimit(1).padding(.horizontal, 10 * u).frame(maxWidth: .infinity, minHeight: 28 * u, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 5 * u).fill(m.id == now ? Color(hex: 0x2B2F35) : .clear)).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).id(m.id).accessibilityAddTraits(m.id == now ? .isSelected : [])
                        }
                        if list.isEmpty { Text(t("model.none")).foregroundColor(Palette.soft).padding(12 * u) }
                    }
                }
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
private struct DialGrid: View {
    @ObservedObject var session: Session
    let editor: Editor, block: Block
    @Environment(\.unit) private var u
    var body: some View {
        let b = block, list = Array(Catalog.standard.parameters(b, model: editor.now.model(b), session.texts).enumerated())
        GeometryReader { g in
            let fit = stride(from: 100.0, through: 40, by: -2).lazy.map { k -> (size: CGFloat, across: Int, high: CGFloat) in
                let size: CGFloat = k * u, gap: CGFloat = 4 * u, cell: CGFloat = size * 1.7 + gap   // as wide as drawn below
                let most = max(1, min(list.count, Int((g.size.width + gap) / cell))), rows = (list.count + most - 1) / most
                return (size, (list.count + rows - 1) / max(rows, 1), CGFloat(rows) * (size + 36 * u) + CGFloat(rows - 1) * 12 * u)
            }
            let best = fit.first { $0.high <= g.size.height } ?? (40 * u, 6, 0)
            VStack(spacing: 12 * u) {
                ForEach(Array(stride(from: 0, to: list.count, by: max(1, best.across))), id: \.self) { from in
                    HStack(spacing: 4 * u) {
                        ForEach(list[from..<min(list.count, from + best.across)], id: \.offset) { k, p in one(b, k, p, best.size).frame(width: best.size * 1.7) }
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
            Text(label).font(Fonts.text(12 * u)).foregroundColor(Palette.soft).frame(height: 16 * u)
        }
    }
}
