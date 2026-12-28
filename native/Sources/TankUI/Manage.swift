import SwiftUI
import TankCore

/// One thing to choose, and things that belong together under one name.
struct Item: Identifiable { let id: String, name: String }
struct Items: Identifiable { let id: String, name: String?, list: [Item] }

/// A field that shows what is chosen and opens a menu with all the rest.
struct ChoiceField: View {
    let label: String, chosen: String, groups: [Items]
    /// What to show when the choice is not in the list.
    var other: String?
    let set: (String) -> Void
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        let name = groups.lazy.flatMap(\.list).first { $0.id == chosen }?.name ?? other ?? "–"
        Menu {
            ForEach(groups) { g in
                if let n = g.name { Menu(n) { items(g) } } else { items(g) }
            }
        } label: {
            // Drawn here in full, because the standard label does not scale with the window.
            HStack(spacing: 6 * u) { Text(name).font(Fonts.text(13 * u, .medium)).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading); Image(systemName: "chevron.down").font(.system(size: 9 * u, weight: .semibold)) }
                .foregroundColor(Palette.ink).padding(.horizontal, 9 * u).frame(maxWidth: .infinity, minHeight: device.field * u, maxHeight: device.field * u)
                .background(RoundedRectangle(cornerRadius: 6 * u).fill(Palette.back)).overlay(RoundedRectangle(cornerRadius: 6 * u).strokeBorder(Palette.field)).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel(label).accessibilityValue(name)
    }
    private func items(_ g: Items) -> some View {
        ForEach(g.list) { i in Button { set(i.id) } label: { if i.id == chosen { Label(i.name, systemImage: "checkmark") } else { Text(i.name) } } }
    }
}

/// A name above a field.
private struct Named<Content: View>: View {
    let name: String
    @ViewBuilder let content: Content
    @Environment(\.unit) private var u
    var body: some View { VStack(alignment: .leading, spacing: 5 * u) { Text(name).font(Fonts.text(12 * u)).foregroundColor(Palette.soft).lineLimit(1).accessibilityHidden(true); content } }
}

private struct Heading: View {
    let text: String
    init(_ text: String) { self.text = text }
    @Environment(\.unit) private var u
    var body: some View { Text(text).font(Fonts.text(14 * u, .semibold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader) }
}

@MainActor private extension Editor {
    /// Every setting of the models in this preset, by block. The id is the number of the block and that of the setting.
    func settings(_ t: Texts) -> [Items] {
        Block.allCases.map { b in Items(id: b.code, name: t("block." + b.code), list: Catalog.standard.parameters(b, model: now.model(b), t).enumerated().map { Item(id: "\(b.rawValue):\($0)", name: "\(t("block." + b.code)), \(Catalog.standard.label(b, $1))") }) }.filter { !$0.list.isEmpty }
    }
}
private func pair(_ id: String) -> (Block, Int)? {
    let p = id.split(separator: ":").compactMap { Int($0) }
    return p.count == 2 ? Block(rawValue: p[0]).map { ($0, p[1]) } : nil
}

// MARK: Controls

/// The footswitches, the three knobs and the expression pedal of the Tank Pro itself.
struct ControlsPage: View {
    @ObservedObject var session: Session
    let editor: Editor
    @Environment(\.unit) private var u
    var body: some View {
        let t = session.texts, p = editor.now, settings = editor.settings(t)
        Sheet(title: t("feet.title", Preset.label(editor.index), p.name), session: session) { Button(t("feet.bank")) { session.start { await $0.copyFootswitches() } }.buttonStyle(EditorButton()).disabled(!session.isReady) } content: {
            VStack(alignment: .leading, spacing: 12 * u) {
                Across(alignment: .center) { ForEach(0..<4, id: \.self) { foot($0, p, t) } }.fixedSize(horizontal: false, vertical: true)
                Across {
                    Card {
                        Heading(t("feet.knobs"))
                        HStack(alignment: .top, spacing: 12 * u) { ForEach(0..<3, id: \.self) { knob($0, p, settings, t) } }
                    }
                    ForEach(0..<2, id: \.self) { i in Card { expression(i, p, settings, t) }.wide(262) }
                }
                Quiet(t("feet.help"))
            }
            .disabled(!session.isReady)
        }
    }

    private func foot(_ i: Int, _ p: Preset, _ t: Texts) -> some View {
        let letter = String(Array("ABCD")[i]), here = i == editor.index % 4
        func field(_ k: Int, _ key: String, _ list: [String]) -> some View {
            Named(name: t(key)) {
                ChoiceField(label: "\(letter), \(t(key))", chosen: "\(p.footswitch(k))", groups: [Items(id: "all", name: nil, list: list.enumerated().map { Item(id: "\($0)", name: $1) })], other: t("unknown.n", p.footswitch(k))) { v in Int(v).map { editor.setFootswitch(k, $0) } }
            }
        }
        return HStack(spacing: 12 * u) {
            VStack(spacing: 6 * u) { Footswitch(isLit: here, size: 74 * u); Text(letter).font(Fonts.plate(20 * u)).foregroundColor(Palette.cream) }
            VStack(spacing: 8 * u) { field(i, "feet.short", Array(Assignment.short)); field(i + 4, "feet.long", Assignment.long) }
        }
        .padding(14 * u).frame(maxWidth: .infinity).background(RoundedRectangle(cornerRadius: 10 * u).fill(Palette.raised))
    }

    private func knob(_ i: Int, _ p: Preset, _ settings: [Items], _ t: Texts) -> some View {
        let k = p.knob(i), b = Block(rawValue: k.block), list = b.map { Catalog.standard.parameters($0, model: p.model($0), t) } ?? [], q = list.indices.contains(k.setting) ? list[k.setting] : nil
        return VStack(spacing: 14 * u) {
            if let b, let q {
                let v = p.value(b, k.setting), shown = Catalog.standard.display(b, q, v, t)
                VStack(spacing: 0) {
                    TurnDial(label: Catalog.standard.label(b, q), shown: shown, value: v, low: q.low, high: q.high, normal: q.normal, size: 76 * u, set: { editor.setValue(b, k.setting, $0, more: $1) }) { editor.isTurning = $0 }
                    Text(shown).font(Fonts.mono(13.5 * u)).frame(height: 18 * u)
                    Text(Catalog.standard.label(b, q)).font(Fonts.text(12 * u)).foregroundColor(Palette.soft).lineLimit(1).frame(height: 16 * u)
                }
            } else { VStack(spacing: 0) { Dial(fraction: 0, size: 76 * u).opacity(0.4); Text("–").frame(height: 34 * u) } }
            Named(name: t("knob.n", i + 1)) { ChoiceField(label: t("knob.n", i + 1), chosen: "\(k.block):\(k.setting)", groups: settings) { id in pair(id).map { editor.setKnob(i, $0.0, $0.1) } } }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func expression(_ i: Int, _ p: Preset, _ settings: [Items], _ t: Texts) -> some View {
        let x = p.expression(i), r = editor.reach(i), special = Items(id: "special", name: nil, list: [Item(id: "\(Assignment.presetVolume)", name: t("exp.presetVol")), Item(id: "\(Assignment.master)", name: t("exp.master")), Item(id: "\(Assignment.tempo)", name: t("tempo"))])
        Heading(t("exp.title", i + 1))
        HStack(spacing: 0) {
            end(t("exp.min"), { $0.expression(i).low }, r) { editor.setExpressionLow(i, $0, more: $1) }
            end(t("exp.max"), { $0.expression(i).high }, r) { editor.setExpressionHigh(i, $0, more: $1) }
        }
        Named(name: t("exp.to")) {
            ChoiceField(label: t("exp.to"), chosen: Block(rawValue: x.target) == nil ? "\(x.target)" : "\(x.target):\(x.setting)", groups: [special] + settings) { id in
                if let (b, k) = pair(id) { editor.setExpression(i, b.rawValue, k) } else if let n = Int(id) { editor.setExpression(i, n) }
            }
        }
    }
    private func end(_ name: String, _ get: @escaping (Preset) -> Int, _ r: ClosedRange<Int>, _ set: @escaping (Int, Bool) -> Void) -> some View {
        let v = get(editor.now)
        return VStack(spacing: 0) {
            TurnDial(label: name, shown: "\(v)", value: v, low: r.lowerBound, high: r.upperBound, size: 76 * u, set: set) { editor.isTurning = $0 }
            NumberField(label: name, value: v, isCentered: true, now: { get(editor.now) }) { set($0, false) }.frame(height: 18 * u)
            Text(name).font(Fonts.text(12 * u)).foregroundColor(Palette.soft).lineLimit(1).fixedSize().frame(height: 16 * u)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: Captures and IRs

struct LibraryPage: View {
    @ObservedObject var session: Session
    let editor: Editor
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        let t = session.texts, b = session.libraryKind
        Sheet(title: t("lib.title"), session: session) {
            Link(destination: URL(string: "https://www.tone3000.com/")!) { HStack(spacing: 5 * u) { Text(verbatim: "TONE3000"); Image(systemName: "arrow.up.right").font(.system(size: 10 * u, weight: .semibold)) } }.buttonStyle(EditorButton()).help(t("t3k.hint"))
        } content: {
            VStack(spacing: 12 * u) {
                Across(alignment: .center, spacing: 8) { Row {
                    ForEach([(Block.amp, "lib.amps"), (.cab, "lib.cabs"), (.drive, "lib.drives")], id: \.1) { k, key in Button(t(key)) { session.libraryKind = k }.buttonStyle(ChoiceButton(isChosen: b == k)).accessibilityAddTraits(b == k ? .isSelected : []) } }
                    SearchField(text: $session.libraryQuery, prompt: t("model.search"), label: t("model.search"))
                }
                Across(spacing: 14) { slots(b, t).tallOnPhone(300); Card { chosen(b, t) }.wide(380) }
            }
            .disabled(!session.isReady)
        }
    }

    private func slots(_ b: Block, _ t: Texts) -> some View {
        var count = [Int](repeating: 0, count: 256)
        for i in editor.saved.indices { let p = editor.preset(i); if p.isOn(b) { count[p.model(b)] += 1 } }
        let q = session.libraryQuery.trimmingCharacters(in: .whitespaces).lowercased(), n = b == .drive ? 42 : ModelSlots.count
        let list = (0..<n).map { (id: $0, name: Catalog.standard.modelName(b, model: $0, names: editor.names, t)) }.filter { q.isEmpty || $0.name.lowercased().contains(q) }
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 1 * u) {
                    ForEach(list, id: \.id) { m in
                        Button { session.librarySlot = m.id } label: {
                            HStack(spacing: 10 * u) {
                                Text("\(m.id + 1)").foregroundColor(Palette.soft).frame(width: 28 * u, alignment: .leading); Text(m.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                if count[m.id] > 0 { Text(t(count[m.id] == 1 ? "count.1" : "count.n", count[m.id])).font(Fonts.text(12 * u)).foregroundColor(Palette.soft) }
                            }
                            .font(Fonts.mono(12 * u)).padding(.horizontal, 10 * u).frame(maxWidth: .infinity, minHeight: device.line * u)
                            .background(RoundedRectangle(cornerRadius: 5 * u).fill(m.id == session.librarySlot ? Color(hex: 0x32373E) : .clear)).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).id(m.id).accessibilityAddTraits(m.id == session.librarySlot ? .isSelected : [])
                    }
                    if list.isEmpty { Text(t("model.none")).foregroundColor(Palette.soft).padding(12 * u) }
                }
            }
            .onAppear { reader.scrollTo(session.librarySlot, anchor: .center) }
        }
        .id(b.code).padding(8 * u).background(RoundedRectangle(cornerRadius: 10 * u).fill(Palette.raised))
    }

    @ViewBuilder private func chosen(_ b: Block, _ t: Texts) -> some View {
        let i = session.librarySlot, name = Catalog.standard.modelName(b, model: i, names: editor.names, t), used = editor.saved.indices.filter { let p = editor.preset($0); return p.isOn(b) && p.model(b) == i }
        Text(name).font(Fonts.text(18 * u, .semibold)).lineLimit(2)
        if used.isEmpty { Text(t("used.none")) } else {
            Text(t("used.in"))
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6 * u), count: 6), spacing: 6 * u) {
                    ForEach(used, id: \.self) { n in
                        Button { session.block = b; session.open(.sound); session.start { await $0.go(n) } } label: { Text(Preset.label(n)).font(Fonts.mono(12 * u)).frame(maxWidth: .infinity, minHeight: 28 * u).overlay(RoundedRectangle(cornerRadius: 6 * u).strokeBorder(Palette.line)).contentShape(Rectangle()) }
                            .buttonStyle(.plain).help(editor.preset(n).name).accessibilityLabel("\(Preset.label(n)) \(editor.preset(n).name)")
                    }
                }
            }
            .frame(height: CGFloat(min(4, (used.count + 5) / 6)) * 34 * u)
        }
        Button(t("use.in", Preset.label(editor.index))) { session.useSlot() }.buttonStyle(EditorButton()).disabled(i >= Catalog.standard.count(b))
        Palette.hair.frame(height: 1)
        if b == .drive { Quiet(t("own.noDrives")) } else if let no = editor.modelObstacle { Quiet(t(no)) } else if let x = session.incoming { replace(x, name, !used.isEmpty, t) } else {
            Button(t("replace.file")) { session.picking = .model }.buttonStyle(EditorButton(main: true))
            Quiet(t(b == .cab ? "own.pickIr" : "own.pickNam"))
        }
        Spacer(minLength: 0)
    }

    @ViewBuilder private func replace(_ x: Session.Incoming, _ old: String, _ isUsed: Bool, _ t: Texts) -> some View {
        Named(name: t("own.name")) { SearchField(text: Binding { session.incoming?.file.name ?? "" } set: { session.incoming?.file.name = $0 }, prompt: "", label: t("own.name")) }
        Text(t(isUsed ? "own.replaces2" : "own.replaces", old, x.slot + 1) + " " + t(x.withoutCopy ? "own.noCopy" : "own.copyFirst")).fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8 * u) {
            Button(t(x.withoutCopy ? "replace.anyway" : "replace")) { session.loadModel() }.buttonStyle(EditorButton(main: true))
            Button(t("cancel")) { session.incoming = nil }.buttonStyle(EditorButton())
        }
    }
}

// MARK: Presets, files and backups

struct ManagePage: View {
    @ObservedObject var session: Session
    let editor: Editor
    /// The preset of the backup to look at.
    @State private var one: Int?
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        let t = session.texts, here = Preset.label(editor.index)
        Sheet(title: t("files.title"), session: session) { EmptyView() } content: {
            VStack(alignment: .leading, spacing: 12 * u) {
                // Elsewhere this is in the bottom line of the window
                if device == .phone, !editor.before.isEmpty { Button(t("slot.undo")) { session.start { await $0.undoSlots() } }.buttonStyle(EditorButton(main: true)) }
                Across {
                    Card {
                        Heading(t("files.copyTitle", here, editor.now.name))
                        Named(name: t("files.to")) {
                            ChoiceField(label: t("files.to"), chosen: "\(session.target)", groups: (0..<(Preset.count / 4)).map { b in Items(id: "\(b)", name: t("bank.n", b + 1), list: (b * 4..<(b * 4 + 4)).map { Item(id: "\($0)", name: "\(Preset.label($0)) \(editor.saved[$0].name)") }) }) { v in Int(v).map { session.target = $0 } }
                        }
                        HStack(spacing: 8 * u) {
                            Button(t("copy")) { let i = session.target; session.start { await $0.copy(to: i) } }.buttonStyle(EditorButton())
                            Button(t("swap")) { let i = session.target; session.start { await $0.swap(with: i) } }.buttonStyle(EditorButton())
                        }
                        Quiet(t("files.copyHelp"))
                    }
                    Card {
                        Heading(t("files.single"))
                        Row { Button(t("files.export", here)) { session.savePreset() }; Button(t("files.import")) { session.picking = .preset } }.buttonStyle(EditorButton())
                        Quiet(t("files.importHelp", here))
                    }
                    Card {
                        Heading(t("files.backup"))
                        Row { Button(t("files.saveAll")) { editor.makeBackup() }; Button(t("files.restore")) { session.picking = .restore } }.buttonStyle(EditorButton())
                        if session.source == .pedal { Button(t("files.reread")) { session.start { await $0.reread() } }.buttonStyle(EditorButton()) }
                        Quiet(t("files.backupHelp"))
                        if let b = session.backup { restore(b, here, t) }
                    }
                }
                if device == .phone { Quiet(t("about")) } else { HStack { Quiet(t("about")); Spacer(); Button(t("source")) { session.leave() }.buttonStyle(EditorButton()) } }
            }
            .disabled(!session.isReady)
        }
    }

    @ViewBuilder private func restore(_ b: Backup, _ here: String, _ t: Texts) -> some View {
        let off = editor.differences(b), chosen = one.flatMap { off.contains($0) ? $0 : nil } ?? off.first
        Palette.hair.frame(height: 1)
        Heading(t("backup.of", b.day(t)))
        if let chosen {
            Text(t(off.count == 1 ? "files.diff1" : "files.diff", off.count))
            Named(name: t("files.one")) { ChoiceField(label: t("files.one"), chosen: "\(chosen)", groups: [Items(id: "all", name: nil, list: off.map { Item(id: "\($0)", name: "\(Preset.label($0)) \(b.presets[$0].name)") })]) { one = Int($0) } }
            Button(t("files.loadOne", here)) { session.start { [session] in if await $0.open(chosen, from: b) { session.open(.sound) } } }.buttonStyle(EditorButton())
            Row {
                if session.isSure {
                    Button(t("cancel")) { session.isSure = false }.buttonStyle(EditorButton())
                    Button(t("files.yes", off.count)) { session.isSure = false; session.start { await $0.restore(b) } }.buttonStyle(EditorButton(main: true))
                } else { Button(t("files.all")) { session.isSure = true }.buttonStyle(EditorButton()) }
            }
        } else { Text(t("files.same")) }
    }
}

// MARK: MIDI

struct MIDIPage: View {
    @ObservedObject var session: Session
    let editor: Editor
    @Environment(\.unit) private var u
    @Environment(\.device) private var device
    var body: some View {
        let t = session.texts
        Sheet(title: t("midi"), session: session) {
            Button(t("midi.onPedal")) { session.showsRemote = false }.buttonStyle(ChoiceButton(isChosen: !session.showsRemote))
            Button(t("midi.onMac")) { session.showsRemote = true }.buttonStyle(ChoiceButton(isChosen: session.showsRemote))
        } content: {
            VStack(alignment: .leading, spacing: 12 * u) {
                Across(spacing: 14) { if session.showsRemote { Card { source(t) }; Card { links(t) } } else { Card { own(t) }; Card { fixed(t) } } }
                Quiet(t(session.showsRemote ? "ctl.help" : "play.save"))
            }
            .disabled(!session.isReady)
        }
    }

    // On the pedal

    @ViewBuilder private func own(_ t: Texts) -> some View {
        let i = session.controller, c = editor.controller(i), known = c.map { $0.isHere && Catalog.standard.parameters($0.block, model: $0.model, t).indices.contains($0.setting) } ?? false
        // Three zeros mean "not set", so the first setting of the first wah cannot be chosen.
        let groups = editor.settings(t).map { g in Items(id: g.id, name: g.name, list: g.list.filter { item in guard let (b, _) = pair(item.id) else { return false }; let m = editor.now.model(b); return m < Catalog.standard.count(b) && (item.id != "0:0" || m != 0) }) }.filter { !$0.list.isEmpty }
        Heading(t("midi.own"))
        Named(name: "CC \(i + Controllers.first)") {
            ChoiceField(label: "CC \(i + Controllers.first)", chosen: known ? "\(c!.block.rawValue):\(c!.setting)" : c == nil ? "" : "other", groups: [Items(id: "none", name: nil, list: [Item(id: "", name: t("midi.none"))])] + groups, other: editor.controllerName(i, t)) { id in let to = pair(id); session.start { await $0.setController(i, to) } }
        }
        Quiet(c.map { t($0.isHere ? "midi.active" : "midi.inactive", t("block." + $0.block.code), Catalog.standard.modelName($0.block, model: $0.model, names: editor.names, t)) } ?? t("midi.choose"))
        ScrollView {
            LazyVStack(spacing: 1 * u) {
                ForEach(0..<Controllers.count, id: \.self) { n in
                    let name = editor.controllerName(n, t)
                    Button { session.controller = n } label: {
                        HStack(spacing: 10 * u) { Text("\(n + Controllers.first)").font(Fonts.mono(12 * u)).foregroundColor(Palette.soft).frame(width: 28 * u, alignment: .leading); Text(name ?? t("midi.none")).font(Fonts.text(13 * u)).foregroundColor(name == nil ? Palette.soft : Palette.ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
                            .padding(.horizontal, 10 * u).frame(maxWidth: .infinity, minHeight: device.line * u).background(RoundedRectangle(cornerRadius: 5 * u).fill(n == i ? Color(hex: 0x32373E) : .clear)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(n == i ? .isSelected : [])
                }
            }
        }
        .tallOnPhone(300)
    }

    @ViewBuilder private func fixed(_ t: Texts) -> some View {
        Heading(t("midi.fixed"))
        Text(t("midi.this", Preset.label(editor.index), editor.index))
        ScrollView {
            VStack(alignment: .leading, spacing: 7 * u) {
                ForEach(Controllers.fixed, id: \.1) { number, key in
                    HStack(alignment: .firstTextBaseline, spacing: 10 * u) { Text(number).font(Fonts.mono(12 * u)).foregroundColor(Palette.soft).frame(width: 110 * u, alignment: .leading); Text(t(key)).fixedSize(horizontal: false, vertical: true) }.accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tallOnPhone(300)
        Quiet(t("midi.channel"))
    }

    // On this device

    @ViewBuilder private func source(_ t: Texts) -> some View {
        let r = session.remote, away = !r.name.isEmpty && !session.remotes.contains(r.name)
        let list = [Item(id: "", name: t("ctl.nothing"))] + session.remotes.map { Item(id: $0, name: $0) } + (away ? [Item(id: r.name, name: t("ctl.away", r.name))] : [])
        Heading(t("ctl.which"))
        HStack(spacing: 8 * u) {
            ChoiceField(label: t("ctl.which"), chosen: r.name, groups: [Items(id: "all", name: nil, list: list)]) { session.chooseRemote($0) }
            Button(t("ctl.find")) { session.attach() }.buttonStyle(EditorButton())
        }
        HStack(spacing: 6 * u) { Text(t("ctl.heard")); Text(r.heard?(t) ?? "–").fontWeight(.semibold) }
        HStack { Text(t("ctl.pc")).fixedSize(horizontal: false, vertical: true); Spacer(); Button(t(r.usesPrograms ? "on" : "off")) { r.setUsesPrograms(!r.usesPrograms) }.buttonStyle(ChoiceButton(isChosen: r.usesPrograms)).accessibilityLabel(t("ctl.pc")).accessibilityValue(t(r.usesPrograms ? "on" : "off")) }
        Palette.hair.frame(height: 1)
        Heading(t("ctl.new"))
        Named(name: t("ctl.does")) {
            ChoiceField(label: t("ctl.does"), chosen: session.linkTo, groups: targets(t)) { id in session.linkTo = id; if r.learning != nil { r.learn(id) } }
        }
        HStack(spacing: 10 * u) {
            Button(t(r.learning == nil ? "ctl.learn" : "ctl.cancel")) { session.learn() }.buttonStyle(EditorButton(main: r.learning == nil))
            if r.learning != nil { Text(t("ctl.now")) }
        }
    }
    private func targets(_ t: Texts) -> [Items] {
        func group(_ key: String, _ ids: [String]) -> Items { Items(id: key, name: t(key), list: ids.map { Item(id: $0, name: session.remote.targetName($0, t)) }) }
        let settings = editor.settings(t).map { g in Items(id: g.id, name: g.name, list: g.list.map { Item(id: "par:" + $0.id, name: $0.name) }) }
        return [group("presets", Remote.steps), group("ctl.blocks", Block.allCases.map { "sw:\($0.rawValue)" }), group("ctl.turns", Remote.levels), group("ctl.play", Remote.playing)] + settings + [group("ctl.presets", (0..<Preset.count).map { "preset:\($0)" })]
    }

    @ViewBuilder private func links(_ t: Texts) -> some View {
        let r = session.remote
        Heading(t("ctl.links"))
        if r.links.isEmpty { Quiet(t("ctl.empty")) } else {
            ScrollView {
                LazyVStack(spacing: 6 * u) {
                    ForEach(r.links, id: \.from) { l in
                        HStack { VStack(alignment: .leading, spacing: 2 * u) { Text(Remote.sourceName(l.from, t)).font(Fonts.mono(12 * u)).foregroundColor(Palette.soft); Text(r.targetName(l.to, t)).lineLimit(1) }; Spacer(); Button(t("ctl.remove")) { r.remove(l) }.buttonStyle(EditorButton()) }
                    }
                }
            }
            .tallOnPhone(min(300, CGFloat(r.links.count) * 52))
        }
    }
}
