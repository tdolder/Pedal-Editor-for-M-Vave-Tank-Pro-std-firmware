// Compares the Swift core with editor 0.25 (Fixtures) and lets it talk to a simulated pedal. No real device is involved.
// swift run CoreCheck
import Foundation
import TankCore
import TankSim

var failures = 0, checks = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String) { checks += 1; if !ok { failures += 1; if failures <= 30 { print("WRONG:", what()) } } }
func hex(_ s: String) -> [UInt8] { stride(from: 0, to: s.utf8.count, by: 2).map { i in UInt8(s.dropFirst(i).prefix(2), radix: 16)! } }
@MainActor func section(_ name: String, _ body: @MainActor () async throws -> Void) async {
    let before = failures
    do { try await body() } catch { check(false, "\(name): \(error)") }
    print(failures == before ? "ok" : "FAILED", name)
}

let file = CommandLine.arguments.dropFirst().first ?? "Fixtures/editor-0.25.json"
let x = try Fixture.load(file)
let en = Texts("en"), catalog = Catalog.standard

await section("messages are byte for byte the same") {
    for m in x.messages {
        let f = Frame(command: 0x23, payload: hex(m.data))
        check(SysEx.pack(f.bytes) == hex(m.packed), "packing \(m.data.count / 2) bytes")
        check(SysEx.unpack(hex(m.packed)).flatMap(Frame.init(bytes:)) == f, "unpacking \(m.data.count / 2) bytes")
    }
}
await section("nothing leaves the app except the known list") {
    func w(_ area: UInt8, _ offset: UInt32, _ d: [UInt8]) -> [UInt8] { SysEx.pack(Frame(command: 0x22, payload: [area] + (0..<4).map { UInt8(truncatingIfNeeded: offset >> (8 * $0)) } + [UInt8(d.count & 255), UInt8(d.count >> 8), 0] + d).bytes) }
    let good = [UInt8](x.work.ram.prefix(Preset.size))
    for m in [SysEx.pack(Request.identify.frame.bytes), SysEx.pack(Request.read(area: 4, offset: 0, count: 9).frame.bytes)] + [.select(119), .commit, .store(119, good), .edit(offset: 0x14, bytes: [100, 0]), .edit(offset: 0x40, bytes: [249, 255]), .edit(offset: 0x22, bytes: Array(0..<10))].map({ (c: Change) in SysEx.pack(c.frame.bytes) }) { check(Outgoing.isAllowed(m), "allowed \(m.prefix(12))") }
    for c in UInt8.min...UInt8.max where ![0x11, 0x22, 0x23].contains(c) { check(!Outgoing.isAllowed(SysEx.pack(Frame(command: c, payload: [4, 0, 0, 0, 0xE0, 1, 0, 0, 1]).bytes)), "command \(c)") }
    var noName = good, odd = good, wild = good; noName[0] = 0; odd[0x22] = 3; wild[0x14] = 101
    let bad: [[UInt8]] = [w(4, 0, noName), w(4, 0, odd), w(4, 0, wild), w(4, 1, good), w(4, 0, Array(good.dropLast())), w(4, UInt32(120 * Preset.size), good), w(4, 0xE000_0078, [1]), w(4, 0xE000_0000, [0]), w(4, 0xF000_0000, [0]), w(4, 0xF000_0001, []),
        w(4, 0x1000_0014, [101, 0]), w(4, 0x1000_0016, [39, 0]), w(4, 0x1000_0016, [241, 0]), w(4, 0x1000_0022, [0, 0, 1, 2, 3, 4, 5, 6, 7, 8]), w(4, 0x1000_002C, [2]), w(4, 0x1000_0036, [200]), w(4, 0x1000_0041, [1, 0]), w(4, 0x1000_0130, [1, 0]), w(4, 0x1000_0000, [65]),
        w(4, 0x2000_0000, [1]), w(5, 1, [1]), w(5, 0xF000_005A, [0]), w(5, 0xF000_00FF, [0]), w(5, 0xF000_015A, [0]), w(5, 0xF000_0000, [1]), w(5, 0xF000_0000, []), w(5, 0xA000_0000, [0]), w(5, 0xA000_0000, [3]), w(5, 0xA000_0001, [1]), w(5, 0x7000_0000, [0]), w(5, 0, []), w(5, 1015 * 7, [UInt8](repeating: 0, count: 832)), w(5, 0x1F00, [1]), w(5, 0, [UInt8](repeating: 0, count: 1016)), w(4, 0x2000_003F, [0, 0, 0]), w(4, 0x2000_003E, [10, 0, 0]), w(4, 0x2000_003E, [4, 200, 0]), w(4, 0x2000_003E, [4, 0, 30]), w(4, 0x2000_00D4, [0, 0, 0]), w(4, 0x2000_003E, [0, 0]), w(6, 0, [0]), w(0, 0, []), [0xC0, 1], [0xB0, 12], [0xB0, 12, 127, 0], [0xB1, 12, 127], [0x90, 12, 127], w(4, 0x2000_0016, [101]), w(4, 0x2000_0016, [1, 0]), w(4, 0x2000_0018, [39]), w(4, 0x2000_0018, [241]), w(4, 0x2000_0017, [1]), [0xF0, 0xF7], []]
    for m in bad { check(!Outgoing.isAllowed(m), "\(m.prefix(16))") }
    for m in [Change.drumVolume(100), .drumTempo(40), .drumTempo(240)].map({ SysEx.pack($0.frame.bytes) }) { check(Outgoing.isAllowed(m), "allowed \(m.prefix(12))") }
    for m in [Change.controller(0, [0, 0, 0]), .controller(49, [4, 1, 1]), .modelPart(offset: 0, bytes: [UInt8](repeating: 1, count: 1015)), .modelPart(offset: 1015 * 7, bytes: [UInt8](repeating: 1, count: 831)), .hearModel(.amp), .hearModel(.cab), .keepModel(.amp, 0), .keepModel(.cab, 89)].map({ SysEx.pack($0.frame.bytes) }) { check(Outgoing.isAllowed(m), "allowed \(m.prefix(12))") }
    for m in [Change.controller(50, [0, 0, 0]), .keepModel(.amp, 90), .modelPart(offset: 1014, bytes: [1])].map({ SysEx.pack($0.frame.bytes) }) { check(!Outgoing.isAllowed(m), "refused \(m.prefix(12))") }
    // Every controller and value, against the rule of editor 0.25
    for n in UInt8.min...127 { for v in UInt8.min...255 {
        let ok = n == 11 ? v < 100 : n == 18 || n == 19 ? v < 128 : n == 20 ? [0, 32, 64, 96].contains(v) : [15, 16, 17].contains(n) ? v == 127 : [12, 13, 22, 23, 24, 40, 41, 42].contains(n) && (v == 0 || v == 127)
        check(Outgoing.isAllowed([0xB0, n, v]) == ok, "controller \(n) \(v)")
    } }
    var short = Frame(command: 0x22, payload: [4, 0x14, 0, 0, 0x10, 3, 0, 0, 1, 0]).bytes; check(!Outgoing.isAllowed(SysEx.pack(short)), "wrong length"); short[0] = 1; check(!Outgoing.isAllowed(SysEx.pack(short)), "damaged")
}

func compare(_ presets: [Preset], _ names: ModelNames) {
    for (i, (p, e)) in zip(presets, x.presets).enumerated() {
        check(p.name == e.name && p.isKnownFormat == e.good && p.volume == e.volume && p.tempo == e.tempo && p.order.map(\.rawValue) == e.order && Preset.label(i) == e.label, "preset \(e.label)")
        for b in Block.allCases {
            let v = e.blocks[b.rawValue], list = catalog.parameters(b, model: p.model(b), en)
            check(p.isOn(b) == e.on[b.rawValue], "\(e.label) \(b) on")
            check(catalog.modelName(b, model: p.model(b), names: names, en) == v.model, "\(e.label) \(b) model: \(catalog.modelName(b, model: p.model(b), names: names, en)) and \(v.model)")
            check(list.count == v.values.count, "\(e.label) \(b) settings")
            for (k, (q, w)) in zip(list, v.values).enumerated() {
                let shown = catalog.display(b, q, p.value(b, k), en)
                check(catalog.label(b, q) == w[0].text && shown == w[1].text, "\(e.label) \(b) \(q.name): \(shown) and \(w[1].text)")
                check(abs(q.fraction(p.value(b, k)) - w[2].number) < 1e-9, "\(e.label) \(b) \(q.name) position")
            }
        }
    }
}

let device = SimulatedPedal(x.pedal)
await section("reading everything gives what the current editor shows") {
    let link = PedalLink(device); await link.open()
    check(try await link.firmware() == "40", "firmware")
    let presets = try await link.presets(), names = try await link.modelNames(), index = try await link.currentIndex(), now = try await link.sounding()
    check(presets.count == 120, "120 presets"); compare(presets, names)
    check(index == x.sounding.index && now.volume == x.sounding.volume && now.name == x.sounding.name, "the preset that sounds")
    let mine = Set(device.asked.map { [$0.command] + $0.payload }), theirs = Set(x.asked.map(hex))
    check(Set(theirs.filter { $0[0] == 0x11 || ($0[0] == 0x23 && $0[1] == 4 && $0[5] == 0) }).isSubset(of: mine), "the same questions for the presets")
    check(device.asked.allSatisfy { $0.command == 0x11 || $0.command == 0x23 }, "only questions")
    await link.close()
}
await section("general settings are read from the right places") {
    var b = [UInt8](repeating: 0, count: 0xEE); check(GeneralSettings([]) == nil && GeneralSettings(Array(b[..<0xD4])) == nil, "nothing there")
    // The values mvave-re read from its pedal
    for (o, v) in [(4, 2), (0x28, 7), (0x29, 7), (0x2A, 7), (0x2B, 7), (0x30, 100), (0x32, 0xEE), (0x33, 2), (0x34, 0x40), (0x35, 6), (0x36, 0xA0), (0x37, 0x0F), (0x38, 19), (0x3A, 0x14), (0x3B, 0x50), (0xD4, 50), (0xD6, 15), (0xD7, 0x12), (0xD8, 0xFF), (0xE0, 0xB0), (0xE1, 80)] { b[o] = UInt8(v) }
    let g = GeneralSettings(b)!; check(g.bands.map(\.frequency) == [100, 750, 1600, 4000] && g.bands.allSatisfy { $0.q == 0.7 && $0.gain == 0 } && !g.isEQOn && g.lowCut == nil && g.highCut == nil, "\(g)")
    check(g.usb == 0 && g.usbLevel == 50 && g.right == 0 && g.tails == 2 && !g.isTunerMuted && g.colour == [0x12, 0xFF, 0] && g.inputGain == 0 && !g.isSynced && g.tempo == 80, "\(g)"); for f in [20.0, 750, 20000] { check(abs(g.response(at: f)) < 1e-9, "flat at \(f)") }
    b[0x2D] = 0xFA; b[0x38] = 80; let h = GeneralSettings(b)!; check(h.bands[1].gain == -6 && h.lowCut == 80 && abs(h.response(at: 750) + 6) < 0.05 && abs(h.response(at: 80) + 3) < 0.3, "\(h.response(at: 750)) \(h.response(at: 80))")
    let d = SimulatedPedal(x.pedal), link = PedalLink(d); await link.open(); let e = Editor(saved: try await link.presets(), general: try await link.general(), firmware: try await link.firmware(), link: link); d.set()
    d.turnGeneral(5, 3); try await e.pollGeneral(); check(e.generalSettings?.usb == 3 && d.asked.allSatisfy { $0.command == 0x23 }, "follows and never writes")
    e.setEQ(true); for v in 1...5 { e.setGain(1, -v) }; e.setGain(2, 99); e.setFrequency(3, 5000); e.setQ(0, 12); await e.player.flush(); let kept = try await link.general(), s = GeneralSettings(kept)!
    check(s.isEQOn && s.bands.map(\.gain) == [0, -5, 15, 0] && s.bands[3].frequency == 5000 && s.bands[0].q == 1.2 && s == e.generalSettings, "the equalizer arrives: \(s.bands)")
    e.setGlobalSync(true); e.setGlobalTempo(90); await e.player.flush(); let bare = try await link.general(); check(bare[0xE0] == kept[0xE0] && bare[0xE1] == kept[0xE1] || kept[0xE0] & 0xF0 == 0xB0, "no tempo where the pedal keeps none")
    d.setGeneral(); try await Task.sleep(nanoseconds: 1_100_000_000); try await e.pollGeneral()
    e.setUSB(2); e.setUSB(9); e.setUSBLevel(140); e.setRight(5); e.setRight(4); e.setTails(2); e.setTunerMuted(false); e.setInputGain(-40); e.setGlobalSync(false); e.setGlobalTempo(300); e.setTheme(6); e.setTheme(7); e.setColour(0, 200); e.setColour(2, 300); await e.player.flush()
    let all = try await link.general(), a = GeneralSettings(all)!
    check(a == e.generalSettings && a.usb == 2 && a.usbLevel == 100 && a.right == 5 && a.tails == 2 && !a.isTunerMuted && a.inputGain == -15 && !a.isSynced && a.tempo == 240 && a.theme == 6 && a.colour == [200, 255, 255], "everything arrives: \(a)")
    if let r = await e.measureGeneral() { let l = r.split(separator: "\n"); check(l.count == 19 && l.last == "end -" && !r.contains("NO") && !r.contains("stopped"), "measuring: \(r)") } else { check(false, "no measuring") }
    for (o, b) in [(0x05, [4]), (0x2C, [20]), (0x30, [0, 0]), (0x38, [80, 0]), (0x03, [2]), (0x04, [3]), (0x20, [7]), (0xD4, [101]), (0xD5, [0x26]), (0xD6, [31]), (0xD7, [1]), (0xDA, [0]), (0xDD, [4]), (0xDE, [0]), (0xE0, [1]), (0xE1, [39]), (0x0B, [1])] as [(Int, [UInt8])] {
        check(!Outgoing.isAllowed(SysEx.pack(Change.general(offset: o, bytes: b).frame.bytes)), "not allowed in that memory: \(o) \(b)")
    }
    e.stop(); await link.close()
}
/// The simulated pedal behind Bluetooth: the messages go through the air in pieces and are put together at the other end.
final class ThroughTheAir: PedalTransport, @unchecked Sendable {
    let pedal: SimulatedPedal, size: Int; var there = Wireless.Gatherer(), here = Wireless.Gatherer(), pieces = 0, largest = 0
    init(_ p: SimulatedPedal, size: Int) { pedal = p; self.size = size }
    func send(_ m: [UInt8]) throws {
        switch Wireless.parcel(m) {
        case nil: throw PedalError.blocked
        case let .midi(b)?: check(b.prefix(2) == [0x80, 0x80], "time in front"); try pedal.send(Array(b[2...]))
        case let .message(b)?: here.reset(); for p in Wireless.pieces(b, of: size) { pieces += 1; largest = max(largest, p.count); for whole in there.take(p) { try pedal.send(whole) } }
        }
    }
    func setReceiver(_ r: @escaping @Sendable ([UInt8]) -> Void) {
        pedal.setReceiver { [weak self] m in guard let self else { return }; for p in Wireless.pieces(SysEx.unpack(m)!, of: self.size) { for whole in self.here.take(p) { r(whole) } } }
    }
}
await section("over Bluetooth everything is the same") {
    for size in [20, 182, 244, 512] {
        let d = SimulatedPedal(x.pedal), air = ThroughTheAir(d, size: size), link = PedalLink(air); await link.open()
        check(try await link.firmware() == "40", "firmware"); compare(try await link.presets(), try await link.modelNames())
        try await link.write(.store(3, Array(d.state.ram[..<Preset.size]))); check(Array(d.state.ram[(3 * Preset.size)..<(4 * Preset.size)]) == Array(d.state.ram[..<Preset.size]), "stored in pieces of \(size)")
        try await link.control(Control(42, 127)); check(d.isTunerOpen, "tuner"); check(air.largest <= size, "piece of \(air.largest)"); await link.close()
    }
    var g = Wireless.Gatherer(); let a = Frame(command: 0x11, payload: []).bytes, b = Frame(command: 0, payload: [1]).bytes
    check(g.take([9, 9, 9]).isEmpty && g.take(a + b) == [SysEx.pack(a), SysEx.pack(b)], "two at once, after rubbish"); check(g.take([0]).isEmpty && g.take(Array(a[1...])) == [SysEx.pack(a)], "one byte first")
    check(g.take([0, 0x59, 0x23, 255, 255, 255]).isEmpty && g.take(a) == [SysEx.pack(a)], "an impossible length is dropped")
    check(Wireless.parcel([0xB0, 119, 1]) == nil && Wireless.parcel(SysEx.pack(Frame(command: 0x21, payload: [0, 0, 0, 0, 0]).bytes)) == nil, "the same list of what may go out")
    check(Wireless.isLikely(name: "TANK PRO_BLE", maker: []) && Wireless.isLikely(name: "", maker: [0x73, 0x69, 0x6E, 0x63, 0x6F]) && !Wireless.isLikely(name: "TV", maker: [0x4C, 0]), "which devices")
}
await section("lost answers, noise and many questions at once") {
    let link = PedalLink(device, timeout: 0.1); await link.open()
    device.set(lose: 2, noisy: true)
    check(try await link.preset(3).name == x.presets[3].name, "after two lost answers")
    check(device.asked.count == 3, "three attempts, not \(device.asked.count)")
    let all = try await withThrowingTaskGroup(of: (Int, String).self) { g -> [Int: String] in
        for i in 0..<120 { g.addTask { (i, try await link.preset(i).name) } }
        return try await g.reduce(into: [:]) { $0[$1.0] = $1.1 }
    }
    check((0..<120).allSatisfy { all[$0] == x.presets[$0].name }, "120 questions at once")
    device.set(fault: .mute)
    do { _ = try await link.currentIndex(); check(false, "a silent pedal") } catch { check(error as? PedalError == .silent, "\(error)") }
    let hanging = Task { try await link.currentIndex() }
    try await Task.sleep(nanoseconds: 20_000_000); await link.close()
    do { _ = try await hanging.value; check(false, "closing") } catch { check(error as? PedalError == .closed, "\(error)") }
}
await section("another device is left alone") {
    let other = SimulatedPedal(x.pedal.named("TANK-Gv2_099"))
    let link = PedalLink(other); await link.open()
    do { _ = try await link.firmware(); check(false, "other device") } catch { check(error as? PedalError == .otherDevice("TANK-Gv2_099"), "\(error)") }
    check(other.asked.count == 1, "one question")
}
await section("a pedal lands where the line is") {
    for i in 0..<5 { for slot in 0...5 {
        let e = Editor(saved: SampleData.presets(en)); e.toggle(.reverb); e.toggle(.reverb); let was = e.visible; guard was.count >= 2, i < was.count, slot <= was.count else { continue }
        var want = was; let b = want.remove(at: i); want.insert(b, at: slot > i ? slot - 1 : slot)
        let order = e.now.order; e.move(b, toSlot: slot)
        check(e.visible == want, "\(i) to \(slot): \(e.visible) and not \(want)"); check(e.now.order.count == 10 && Set(e.now.order).count == 10, "all ten blocks stay")
        if want == was { check(e.now.order == order, "\(i) to \(slot) should change nothing") }
    } }
}
await section("the board has the same layout") {
    let widths = Dictionary(uniqueKeysWithValues: Block.allCases.map { ($0, UnitDrawing.of($0).width) })
    for (n, b) in x.boards.enumerated() {
        let l = BoardLayout(blocks: b.blocks.map { Block(rawValue: $0)! }, drawings: widths, room: b.room, most: b.most)
        check(abs(l.scale - b.scale) < 0.012 && abs(l.width - b.width) < 12 && l.height == b.height, "board \(n): \(l.scale) \(l.width) \(l.height) and \(b.scale) \(b.width) \(b.height)")
        check(zip(l.items, b.items).allSatisfy { abs($0.x - $1[0]) < 8 && $0.y == $1[1] } && l.items.count == b.items.count, "board \(n) places: \(l.items.map { Int($0.x) }) and \(b.items.map { Int($0[0]) })")
        check(l.cables.count == b.blocks.count + 1, "cables")
        // Every place where a pedal can land, and the pedal itself: its own two sides leave it where it is
        for (i, it) in l.items.enumerated() {
            let y = it.y + 70, left = l.slot(x: it.x + 1, y: y), right = l.slot(x: it.x + it.width - 1, y: y)
            check(left?.index == i && right?.index == i + 1, "board \(n), sides of \(i): \(String(describing: left)) \(String(describing: right))")
            check(left!.x < it.x && right!.x > it.x + it.width && left!.y == it.y && right!.y == it.y, "board \(n), lines beside \(i)")
        }
        check(l.slot(x: 0, y: 0)?.index == 0 && l.slot(x: l.width, y: l.height)?.index == l.items.count && l.slot(x: 50, y: l.height + 90) == nil && l.slot(x: -90, y: 50) == nil, "board \(n), ends and outside")
    }
    // The board of the phone, with every number of pedals, in several orders and widths
    for room in [320.0, 381, 428] { for count in 1...10 { for shift in 0..<10 {
        let blocks = (0..<count).map { Block(rawValue: ($0 * 3 + shift) % 10)! }, l = BoardLayout(compact: blocks, drawings: widths, room: room), name = "phone \(Int(room)), \(count) from \(shift)"
        check(l.rows == (count > 5 ? 2 : 1) && l.items.map(\.block) == blocks && l.cables.count == count + 1 && abs(l.width * l.scale - room) < 0.01 && l.scale > 0.24 && l.scale <= 0.46, "\(name): \(l.rows) rows, scale \(l.scale)")
        for (i, it) in l.items.enumerated() {
            let left = l.slot(x: it.x + 1, y: it.y + 70), right = l.slot(x: it.x + it.width - 1, y: it.y + 70), next = l.items.dropFirst(i + 1).first
            check(left?.index == i && right?.index == i + 1 && left!.x < it.x && right!.x > it.x + it.width, "\(name), sides of \(i)")
            check(it.x >= 39.9 && it.x + it.width <= l.width - 39.9 && (next == nil || next!.y > it.y || next!.x - it.x - it.width >= 21.9), "\(name), place of \(i)")
        }
        check(l.items[0].x >= 83.9 && l.items[count - 1].x + l.items[count - 1].width <= l.width - 83.9, "\(name), room for the plates")
    } } }
}
await section("every drawing can be read") {
    func walk(_ n: SVGNode) {
        for p in [n.attributes["fill"], n.attributes["stroke"]].compactMap({ $0 }) where p.hasPrefix("url(#") { check(UnitDrawing.definitions[String(p.dropFirst(5).dropLast())]?.children.isEmpty == false, "nothing is called \(p)") }
        if let d = n.attributes["d"] { check(!(SVG.path(d) ?? []).isEmpty, "path \(d.prefix(60))") }; n.children.forEach(walk)
    }
    check(UnitDrawing.definitions.count == 7, "definitions: \(UnitDrawing.definitions.keys)")
    for s in Block.allCases.flatMap({ [UnitDrawing.of($0).svg(), UnitDrawing.of($0).svg { _ in 0.25 }] }) + UnitDrawing.plates.map({ "<g>\($0)</g>" }) {
        check(!s.contains("{"), "values filled in")
        for part in [s] { if let n = SVG.parse("<g>\(part)</g>") { walk(n); check(!n.children.isEmpty, "empty") } else { check(false, "SVG \(s.prefix(60))") } }
    }
    check(SVG.path("M1 2h3v-4q1 1 2 0t2 0s1.5.5 2-1zl5 5") == [.move(1, 2), .line(4, 2), .line(4, -2), .quad(5, -1, 6, -2), .quad(7, -3, 8, -2), .cubic(8, -2, 9.5, -1.5, 10, -3), .close, .line(6, 7)], "path arithmetic")
}
/// An editor connected to a simulated pedal.
@MainActor func connected(_ d: SimulatedPedal, timeout: Double = 0.3) async throws -> (Editor, PedalLink) {
    let l = PedalLink(d, timeout: timeout); await l.open()
    let f = try await l.firmware()
    return (Editor(saved: try await l.presets(), names: try await l.modelNames(), general: try await l.general(), firmware: f, index: try await l.currentIndex(), sounding: try await l.sounding(), link: l), l)
}
func hexed(_ f: Frame) -> String { f.payload.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined() }

await section("the same work gives the same result as in the current editor") {
    let w = x.work, d = SimulatedPedal(x.pedal, ram: w.ram, index: w.index), (e, link) = try await connected(d)
    var files: [(String, Data)] = [], writesBefore = -1
    e.writeBackup = { files.append(($0, $1)); writesBefore = d.asked.filter { $0.command == 0x22 && $0.payload[4] < 0x10 }.count }
    d.set()
    let sync = catalog.parameters(.delay, model: w.steps[0].shown.count > 0 ? Preset([UInt8](w.steps[0].shown))!.model(.delay) : 0, en).firstIndex { $0.name == "Sync" }!
    let act: [String: () async throws -> Void] = [
        "go 2": { await e.go(2) }, "value": { e.setValue(.amp, 1, 73); await e.flush(); e.setValue(.amp, 1, 75, more: true) }, "toggle": { e.toggle(.delay) }, "model": { await e.setModel(.amp, 7) },
        "tempo": { e.setValue(.delay, sync, 1); e.toggle(.delay); e.setTempo(133); try await Task.sleep(nanoseconds: 1_200_000_000) },
        "order": { e.move(e.now.order[1], to: e.now.order[4]) }, "beside": { e.move(.cab, by: -1) }, "volume": { e.setVolume(41) }, "name": { e.setName("Nieuw geluid") },
        "undo": { await e.undo() }, "undo 2": { await e.undo() }, "compare": { await e.compare() }, "refused": { e.setValue(.amp, 0, 1) }, "mine": { await e.compare() }, "reset": { e.setDefaults(.reverb) },
        "hide": { e.hide(.reverb) }, "rename": { e.setName("Klaar") }, "save": { await e.save() }, "value 2": { e.setValue(.amp, 0, 5) }, "discard": { await e.discard() },
        "negative": { e.setValue(.eq, 0, -7) }, "guard": { await e.go(40) }, "drop": { check(e.next == 40, "waiting for an answer"); await e.dropAndGo() }, "own": { e.setValue(.amp, 2, 9); await e.flush(); await e.go(3) }, "save and go": { await e.saveAndGo() }]
    for s in w.steps {
        guard let f = act[s.name] else { check(false, "unknown step \(s.name)"); continue }
        try await f(); await e.flush()
        func parts(_ a: [UInt8], _ b: [UInt8]) -> String { zip(a, b).enumerated().filter { $1.0 != $1.1 }.prefix(6).map { "\(String($0, radix: 16)): \($1.0) \($1.1)" }.joined(separator: ", ") }
        check(e.now.bytes == [UInt8](s.shown), "\(s.name), on screen: \(parts(e.now.bytes, [UInt8](s.shown)))")
        check(d.state.edit == [UInt8](s.edit), "\(s.name), in the pedal: \(parts(d.state.edit, [UInt8](s.edit)))")
        check(e.index == s.index && d.state.index == s.on && e.isChanged == s.dirty, "\(s.name), preset \(e.index) \(s.index), changed \(e.isChanged) \(s.dirty)")
        check(e.visible.map(\.rawValue) == s.seen, "\(s.name), visible \(e.visible) \(s.seen)")
    }
    check(d.state.ram == [UInt8](w.ramAfter) && d.state.flash == [UInt8](w.flashAfter), "stored presets")
    let mine = d.asked.filter { $0.command == 0x22 }.map(hexed)
    check(Set(mine) == Set(w.writes), "the same changes were sent; extra \(Set(mine).subtracting(w.writes)), missing \(Set(w.writes).subtracting(mine))")
    check(mine.filter { $0.dropFirst(8).first != "1" } == w.writes.filter { $0.dropFirst(8).first != "1" }, "saving and switching in the same order")
    check(e.visibility == Visibility(kept: w.views), "kept pedals \(e.visibility.text.prefix(300))")
    check(files.count == 1 && writesBefore == 0, "one backup, made before the first save")
    if let f = files.first { try f.1.write(to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("backup-from-native.json")); check(f.0.hasPrefix("tank-pro-backup-20") && f.0.hasSuffix(".json") && f.0.count == 37, f.0) }
    await link.close()
}
await section("nothing is lost silently when saving goes wrong") {
    let w = x.work
    // No backup, no save
    var d = SimulatedPedal(x.pedal, ram: w.ram, index: 2), (e, link) = try await connected(d); d.set()
    e.setValue(.amp, 0, 7); await e.save()
    check(d.state.ram == [UInt8](w.ram) && e.isChanged && !d.asked.contains { $0.command == 0x22 && $0.payload[4] & 0xF0 != 0x10 }, "without a backup nothing is stored")
    e.writeBackup = { _, _ in }
    // The pedal says yes but keeps something else
    d.set(fault: .ignoreStore); await e.save()
    check(e.isChanged && e.message(en).contains("not confirmed"), e.message(en)); check(!e.isLocked, "free again")
    // Refused
    d.set(fault: .refuseChanges); e.setValue(.amp, 0, 8); await e.flush(); check(e.message(en).hasPrefix("The last change"), e.message(en))
    d.set(); await e.save(); check(d.state.flash == d.state.ram && !e.isChanged && e.message(en).contains("saved"), e.message(en))
    // The pedal went to another preset while you worked
    e.setValue(.amp, 0, 30); await e.flush(); d.press(9); let before = d.state.ram; await e.save()
    check(d.state.ram == before && e.message(en) == en("save.moved"), e.message(en))
    try await e.poll(); check(e.index == 9 && !e.isChanged && e.canUndo == false, "follows the pedal")
    d.turn(0x14, 22); try await e.poll(); check(e.now.volume == 60 || e.now.volume == 22, "waits a moment"); await link.close()
    // Unknown firmware: looking only
    d = SimulatedPedal(x.pedal.named("TANK PRO_041"), ram: w.ram, index: 2); (e, link) = try await connected(d); d.set()
    e.setValue(.amp, 0, 1); e.toggle(.amp); e.setName("x"); e.showOnPedal(.amp); await e.setModel(.amp, 3); await e.save(); await e.go(5); try await e.poll()
    check(e.index == 5 && e.pedalIndex == 2 && !d.asked.contains { $0.command == 0x22 }, "firmware 41 is only read")
    do { try await link.write(.select(1)); check(false, "writing on 41") } catch { check(error as? PedalError == .blocked, "\(error)") }
    await link.close()
    // The connection breaks while there is unsaved work
    d = SimulatedPedal(x.pedal, ram: w.ram, index: 2); (e, link) = try await connected(d, timeout: 0.05)
    e.setValue(.amp, 0, 66); e.setName("Bijna kwijt"); await e.flush(); let kept = e.unsaved!
    d.set(fault: .mute); do { try await e.poll(); check(false, "silent") } catch { check(error as? PedalError == .silent, "\(error)") }
    e.stop(); await link.close(); d.press(20); d.set()
    (e, link) = try await connected(d); check(e.index == 20, "starts where the pedal is"); await e.putBack(kept)
    check(e.index == 2 && d.state.index == 2 && e.now.name == "Bijna kwijt" && e.now.value(.amp, 0) == 66 && d.state.edit[0x40 + 4 * 24] == 66 && e.isChanged, "put back"); await link.close()
}
await section("turning fast, tapping and sample data") {
    let d = SimulatedPedal(x.pedal, ram: x.work.ram, index: 2), (e, link) = try await connected(d); d.set()
    for v in 0...100 { e.setValue(.amp, 0, v, more: v > 0) }
    await e.flush(); check(d.state.edit[0x40 + 96] == 100 && d.asked.count < 5, "only the last position: \(d.asked.count) messages")
    await e.undo(); check(e.now.bytes == e.saved[2].bytes && d.state.edit == e.saved[2].bytes, "one undo for the whole turn")
    let t0 = Date(); for i in 0..<5 { e.tap(at: t0.addingTimeInterval(Double(i) * 0.5)) }
    check(e.now.tempo == 120, "tapped \(e.now.tempo)"); await e.flush(); await link.close()
    let s = Editor(saved: SampleData.presets(en)); let old = s.now
    s.setValue(.amp, 0, 12); await s.setModel(.amp, 3); s.setName("Mijn"); await s.undo(); await s.undo(); await s.undo(); check(s.now == old && !s.isChanged && !s.canUndo, "undo without a pedal")
    s.setVolume(10); await s.save(); check(s.saved[0].volume == 10 && !s.isChanged, "saved in memory"); await s.go(1); check(s.index == 1 && s.now.name == "Edge of crunch", "next")
    s.hide(.drive); check(!s.now.isOn(.drive) && !s.visible.contains(.drive), "hidden and off"); s.reveal(.wah); check(s.visible.contains(.wah), "on the board")
    let kept = Visibility(kept: "[{\"n\":\"\(SampleData.presets(en)[0].name)\",\"m\":18},null,{\"n\":\"old name\",\"m\":1}]")
    let v = Editor(saved: SampleData.presets(en), visibility: kept); check(v.visible == [.fx1, .amp, .cab, .mod, .reverb], "chosen and on"); await v.go(2); check(v.visible.count == 7, "a choice for an older name does not count")
    check(Visibility(kept: kept.text) == kept, "kept text"); for bad in [nil, "", "{}", "[1]", "[{\"n\":\"a\",\"m\":-3}]"] { check(Editor(saved: SampleData.presets(en), visibility: Visibility(kept: bad)).visible.count == 5, "\(bad ?? "nil")") }
}
await section("drums, looper and tuner do the same as in the current editor") {
    let w = x.work, d = SimulatedPedal(x.pedal, ram: w.ram, index: w.index), (e, link) = try await connected(d), p = e.player; d.set()
    let act: [String: () async throws -> Void] = [
        "drums": { p.show(.drums); for _ in 0..<200 where p.patterns.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) } }, "pattern": { p.setPattern(20) }, "start": { p.startDrums() }, "volume": { p.setDrumVolume(37) }, "own tempo": { p.setDrumTempo(88) }, "sync": { p.setSynced(true) },
        "shared tempo": { p.setDrumTempo(133); try await Task.sleep(nanoseconds: 1_200_000_000) }, "preset tempo": { e.setTempo(140); try await Task.sleep(nanoseconds: 1_200_000_000) }, "no sync": { p.setSynced(false) }, "own again": { p.setDrumTempo(70); try await Task.sleep(nanoseconds: 700_000_000) }, "stop": { p.stopDrums() }, "screen": { p.showOnPedal() },
        "looper": { p.show(.looper) }, "levels": { p.setLoopLevel(60); p.setRecordLevel(33) }, "end": { p.setAtEnd(true) }, "auto": { p.setAutoRecord(2) }, "drums on": { p.setLoopDrums(1) }, "drums stop": { p.setLoopDrums(2) }, "drums off": { p.setLoopDrums(0) },
        "record": { p.record() }, "stop loop": { p.stopLoop() }, "clear": { p.clearLoop() }, "looper screen": { p.showOnPedal() }, "tuner": { p.show(.tuner); try await Task.sleep(nanoseconds: 200_000_000) }, "sound": { p.show(nil) }]
    var controls = 0, asked = 0
    for s in x.play.steps {
        guard let f = act[s.name] else { check(false, "unknown step \(s.name)"); continue }
        try await f(); await e.flush(); await p.flush()
        check(p.settings == [UInt8](s.shown), "\(s.name), on screen: \(p.settings) and \([UInt8](s.shown))")
        check(d.play == [UInt8](s.pedal), "\(s.name), in the pedal: \(d.play) and \([UInt8](s.pedal))")
        check(e.now.tempo == s.tempo && Int(d.state.edit[0x16]) == s.edit && d.isTunerOpen == s.tuner, "\(s.name), tempo \(e.now.tempo) \(d.state.edit[0x16]), tuner \(d.isTunerOpen)")
        let sent = d.controls[controls...].map { [$0.number, $0.value] }, log = d.asked, writes = log[asked...].filter { $0.command == 0x22 && $0.payload[4] == 0x20 }.map(hexed)
        controls += sent.count; asked = log.count
        check(sent == s.controls && writes == s.writes, "\(s.name), sent \(sent) \(writes) and \(s.controls) \(s.writes)")
    }
    check((0..<100).map { p.patternName($0, en) } == x.play.patterns, "names of the patterns")
    await link.close()
}
await section("the tuner follows the pedal, and nothing stays open on it") {
    let d = SimulatedPedal(x.pedal), (e, link) = try await connected(d), p = e.player; d.set()
    @MainActor func wait(_ what: String, _ f: @MainActor () -> Bool) async throws { for _ in 0..<100 where !f() { try await Task.sleep(nanoseconds: 20_000_000) }; let ok = f(), t = p.tuner; check(ok, "\(what): \(String(describing: t))") }
    var heard = 0; p.onTuner = { _ in heard += 1 }
    d.pluck(7, 128); p.show(.tuner); try await wait("in tune") { p.tuner?.note == 7 && p.tuner!.isInTune }
    d.pluck(0, 60); try await wait("low") { p.tuner?.note == 0 && p.tuner!.offset == -68 && !p.tuner!.isInTune }
    d.pluck(255, 0); try await wait("silence") { p.tuner?.note == nil && p.tuner!.isOpen }; check(heard >= 3, "told")
    try await Task.sleep(nanoseconds: 1_500_000_000); d.closeTuner(); try await wait("closed on the pedal") { p.tuner?.isOpen == false }
    p.openTuner(); try await wait("open again") { d.isTunerOpen && p.tuner?.isOpen == true }
    p.show(.drums); p.showOnPedal(); await p.finish(); check(!d.isTunerOpen && p.page == nil && d.controls.suffix(3) == [Control(42, 0), Control(40, 127), Control(40, 0)], "closed \(d.controls)")
    let before = d.controls.count; p.record(); p.record(); p.setLoopLevel(1); p.setLoopLevel(2); p.setLoopLevel(3); await p.flush()
    check(d.controls[before...] == [Control(15, 127), Control(15, 127), Control(18, 4)], "every press counts, of a dial only the last: \(d.controls[before...])")
    p.show(.looper); try await Task.sleep(nanoseconds: 1_200_000_000); d.turnGeneral(0x12, 11); try await p.poll(); check(p.recordLevel == 11, "follows the pedal")
    await link.close(); p.record(); await p.flush()
}
await section("drums and looper on other firmware and without a pedal") {
    for (n, writes) in [("038", true), ("041", false)] {
        let d = SimulatedPedal(x.pedal.named("TANK PRO_" + n)), (e, link) = try await connected(d), p = e.player; d.set()
        let volume = p.drumVolume; p.setDrumVolume(volume + 1); await p.flush(); check(p.drumVolume == volume && e.message(en) == en("drums.fw"), "\(n) volume")
        p.startDrums(); p.show(.tuner); await p.finish(); check(d.controls.isEmpty == !writes && !d.asked.contains { $0.command == 0x22 }, "\(n) \(d.controls)")
        if !writes { do { try await link.control(Control(12, 127)); check(false, "control on 41") } catch { check(error as? PedalError == .blocked, "\(error)") } }
        do { try await link.write(.drumVolume(3)); check(false, "drum volume on \(n)") } catch { check(error as? PedalError == .blocked, "\(error)") }
        await link.close()
    }
    let s = Editor(saved: SampleData.presets(en)), p = s.player
    check(p.isSynced && p.drumTempo == s.now.tempo, "sample settings"); p.setDrumTempo(99); check(s.now.tempo == 99, "shared"); p.setSynced(false); p.setDrumTempo(150); check(p.drumTempo == 150 && s.now.tempo == 99, "apart")
    p.setPattern(-1); check(p.pattern == 99 && p.patternName(99, en) == "Pattern 100", "around the end"); p.show(.looper); p.record(); check(s.message(en) == en("play.demo"), "needs a pedal"); p.show(.tuner); check(p.tuner == nil, "no tuner")
    for v in 0...100 { p.setLoopLevel(v); check(p.loopLevel == v, "level \(v) becomes \(p.loopLevel)") }
}
func hash(_ b: some Sequence<UInt8>) -> String { String(b.reduce(UInt32(0x811c9dc5)) { ($0 ^ UInt32($1)) &* 0x01000193 }, radix: 16) }
func loose(_ s: String) -> NSDictionary? { (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? NSDictionary }
await section("captures and IRs become the same files") {
    let m = x.manage
    check(try ModelFile.read(Data(m.nam.utf8), named: "x.nam", for: .amp).model.bytes[18...] == [UInt8](m.converted["nam"]!)[18...], "nam")
    for (n, w) in m.wavs {
        if let no = m.refused[n] { do { _ = try ModelFile.read(w, named: "x.wav", for: .cab); check(false, n) } catch { check(describe(error)(en) == no, "\(n): \(describe(error)(en))") }; continue }
        let r = try ModelFile.read(w, named: "x.wav", for: .cab), a = r.model.bytes, b = [UInt8](m.converted[n]!)
        func sample(_ b: [UInt8], _ i: Int) -> Int { Int(b[20 + i * 3]) | Int(b[21 + i * 3]) << 8 | Int(Int8(bitPattern: b[22 + i * 3])) << 16 }
        // Two sine functions may differ in the last bit.
        let off = (0..<2048).map { abs(sample(a, $0) - sample(b, $0)) }.max()!
        check(a.count == b.count && a[..<4] == b[..<4] && a[18..<20] == b[18..<20] && off <= 1 && r.isStereo == n.contains("stereo"), "\(n): \(off)")
    }
    // Damaged files must never bring the app down.
    let w = [UInt8](m.wavs["48000 24"]!)
    for n in [0, 3, 11, 12, 20, 35, 43, 44, 45, 46, 47, 50] { _ = try? ModelFile.read(Data(w[..<n]), named: "x.wav", for: .cab) }
    for i in 0..<60 { for v: UInt8 in [0, 1, 127, 128, 255] { var b = Array(w[..<200]); b[i] = v; _ = try? ModelFile.read(Data(b), named: "x.wav", for: .cab); _ = try? ModelFile.read(Data(b), named: "x.nam", for: .amp); _ = try? ModelFile.read(Data(b), named: "x.json", for: .amp) } }
}
await section("footswitches, slots, files, controllers and models do the same as in the current editor") {
    check(SampleData.presets(en).flatMap(\.bytes) == [UInt8](x.sample), "sample data")
    let m = x.manage, d = SimulatedPedal(x.pedal, ram: m.ram, index: 8), (e, link) = try await connected(d), p = e.player; d.set()
    var files: [(name: String, data: Data)] = [], preset = Data(), kept = Data(), pickup: ModelFile?, said: String?
    e.writeBackup = { files.append(($0, $1)) }
    let backup = try Backup(Data(m.backup.utf8)), r = Remote(kept: nil); r.editor = e
    check(backup.day(en) == "26 December 2026" && backup.day(Texts("nl")) == "26 december 2026", backup.day(en))
    @MainActor func choose(_ data: Data, _ name: String, _ s: ModelSlots) { do { let f = try ModelFile.read(data, named: name, for: s); pickup = f.model; said = en("model.confirm") + (f.isStereo ? en("wav.stereo") : "") } catch { said = describe(error)(en) } }
    @MainActor func teach(_ to: String, _ b: [UInt8]) { r.learn(to); r.hear(b) }
    @MainActor func moment() async throws { try await Task.sleep(nanoseconds: 100_000_000) }
    let act: [String: () async throws -> Void] = [
        "feet": { e.setFootswitch(0, 16); e.setFootswitch(6, 20) }, "knob": { e.setKnob(1, .delay, 0) }, "pedal 1": { e.setExpression(0, 4, 0); e.setExpressionHigh(0, 70) },
        "pedal 2": { e.setExpression(1, Assignment.tempo); e.setExpressionLow(1, 60); e.setExpressionLow(1, 75, more: true) }, "undo range": { await e.undo() }, "beyond": { e.setExpressionHigh(1, 900) },
        "dirty copy": { await e.copy(to: 10) }, "save feet": { await e.save() }, "bank feet": { await e.copyFootswitches() }, "feet back": { await e.undoSlots() }, "same slot": { await e.copy(to: 8) }, "view": { e.reveal(.reverb); said = en("copy.same", "3A") },
        "copy": { await e.copy(to: 10) }, "copy back": { await e.undoSlots() }, "swap": { await e.swap(with: 11) }, "swap back": { await e.undoSlots() }, "swap again": { await e.swap(with: 12) },
        "export": { e.setValue(.amp, 0, 33); let f = try e.presetFile(); files.append(f); preset = f.data; said = en("preset.exported") }, "drop": { await e.discard() }, "go": { await e.go(20) }, "import": { check(await e.open(presetFile: preset), "import") }, "save import": { await e.save() },
        "bad file": { check(!(await e.open(presetFile: Data(#"{"format":"tank-pro-editor-preset","data":"AAAA"}"#.utf8))), "bad file") }, "no file": { await e.open(presetFile: Data("nonsense".utf8)) },
        "open backup": { said = en("backup.ready") }, "one": { await e.open(e.differences(backup)[0], from: backup) }, "dirty restore": { await e.restore(backup) }, "drop 2": { await e.discard() }, "restore": { await e.restore(backup); check(e.differences(backup).isEmpty, "the same as the backup") }, "undo restore": { await e.undoSlots() },
        "bad backup": { do { _ = try Backup(preset); check(false, "bad backup") } catch { said = describe(error)(en) } }, "reread": { d.write(40 * Preset.size + 0x14, 11); await e.reread(); check(e.saved[40].volume == 11, "read again") },
        "cc": { await e.setController(3, (.amp, 1)) }, "cc last": { await e.setController(49, (.delay, 0)) }, "cc off": { await e.setController(3, nil) },
        "nam chosen": { choose(Data(m.nam.utf8), "A long name.for a capture.nam", .amp); check(pickup?.name == "A long name.f", pickup?.name ?? "nothing") }, "nam": { pickup!.name = "Test amp"; let l = await e.load(pickup!, slot: 88); check(l == .done, "loaded"); kept = files.last!.data }, "used": { e.reveal(.amp); await e.setModel(.amp, 88) },
        "dirty load": { choose(kept, "k.json", .amp); said = nil; let l = await e.load(pickup!, slot: 88); check(l == .failed, "waits") }, "drop 3": { await e.discard() }, "old model": { _ = await e.load(pickup!, slot: 88) }, "a1": { choose(Data(#"{"architecture":"WaveNet"}"#.utf8), "a.nam", .amp) }, "no nam": { choose(Data("RIFF".utf8), "a.nam", .amp) },
        "other json": { choose(preset, "a.json", .amp) }, "other kind": { choose(kept, "a.json", .cab) }, "stereo": { choose(m.wavs["96000 16 stereo"]!, "Room.wav", .cab) }, "ir": { _ = await e.load(pickup!, slot: 57) },
        "learn": { teach("vol", [0xB2, 20, 5]); teach("sw:4", [0xB0, 21, 127]); teach("next", [0x90, 60, 100]); teach("par:4:0", [0xB0, 22, 1]); teach("looprec", [0xB0, 23, 127]); teach("patprev", [0xC1, 5]) },
        "turn": { for v in UInt8.min..<128 { r.hear([0xB2, 20, v]) }; try await moment() }, "switch": { r.hear([0xB0, 21, 0]); r.hear([0xB0, 21, 127]) }, "hold": { r.hear([0xB0, 23, 0]); r.hear([0xB0, 23, 127]); r.hear([0xB0, 23, 100]) }, "value": { r.hear([0xB0, 22, 100]); try await moment() }, "not linked": { r.hear([0xB0, 99, 127]) }, "pattern": { r.hear([0xC1, 5]) },
        "two steps": { r.hear([0x90, 60, 90]); r.hear([0x80, 60, 0]); r.hear([0x90, 60, 90]); r.hear([0x90, 60, 0]) }, "program": { r.hear([0xC0, 40]) }, "last one": { for i: UInt8 in 1...4 { r.hear([0xC0, i]) } }, "undo turn": { for v: UInt8 in 60..<90 { r.hear([0xB2, 20, v]) }; try await moment(); await e.flush(); await e.undo() }]
    var before = "120 presets read.", mine = "", asked = 0, pressed = 0, saved = 0
    for s in m.steps {
        guard let f = act[s.name] else { check(false, "unknown step \(s.name)"); continue }
        // Of quick presses only the last one goes to the pedal here; 0.25 still sent the first one too.
        let quick = ["two steps", "last one"].contains(s.name)
        said = nil; try await f(); await r.flush(); await e.flush(); await p.flush()
        func parts(_ a: [UInt8], _ b: [UInt8]) -> String { zip(a, b).enumerated().filter { $1.0 != $1.1 }.prefix(6).map { "\(String($0, radix: 16)): \($1.0) \($1.1)" }.joined(separator: ", ") }
        check(e.now.bytes == [UInt8](s.shown), "\(s.name), on screen: \(parts(e.now.bytes, [UInt8](s.shown)))"); check(d.state.edit == [UInt8](s.edit), "\(s.name), in the pedal: \(parts(d.state.edit, [UInt8](s.edit)))")
        check(hash(d.state.ram) == s.ram && hash(d.state.flash) == s.flash, "\(s.name), presets in the pedal"); check(e.controllers == [UInt8](s.controllers) && d.controllers == e.controllers, "\(s.name), controllers")
        if ["nam", "old model"].contains(s.name) { check(hash(d.modelMemory) == s.models, "\(s.name), models in the pedal") }
        check(e.index == s.index && e.isChanged == s.dirty && e.visible.map(\.rawValue) == s.seen, "\(s.name), \(e.index) \(e.isChanged) \(e.visible)")
        let views = (0..<120).compactMap { i in e.visibility.bits(i, name: e.saved[i].name).map { [i, $0] } }; check(views == s.views, "\(s.name), pedals \(views) and \(s.views)")
        let now = said ?? e.message(en); if s.message != before { check(now == s.message || quick && now.hasPrefix(s.message), "\(s.name), says: \(now) and \(s.message)") } else { check(now == mine, "\(s.name), says: \(now)") }; before = s.message; mine = now
        let log = d.asked, writes = log[asked...].filter { $0.command == 0x22 }.map { $0.payload.count > 30 ? hash($0.payload) : hexed($0) }, sent = d.controls[pressed...].map { [$0.number, $0.value] }; asked = log.count; pressed += sent.count
        if !["ir"].contains(s.name) { check(writes == s.writes || Set(writes) == Set(s.writes) && ["turn", "undo turn", "drop 3"].contains(s.name) || s.name.contains("turn") && writes.last == s.writes.last || quick && writes == s.writes.suffix(1), "\(s.name), sent \(writes) and \(s.writes)") } else { check(writes.count == s.writes.count, "ir: \(writes.count) messages") }
        check(sent == s.controls, "\(s.name), controls \(sent) and \(s.controls)")
        let new = files.count > saved ? files.last : nil; saved = files.count
        // A backup carries the time in its name.
        check(new.map { $0.name.contains("backup") ? "backup" : $0.name } == s.file.map { $0.contains("backup") ? "backup" : $0 }, "\(s.name), file \(new?.name ?? "none")")
        if let c = s.content, let n = new { check(loose(String(decoding: n.data, as: UTF8.self)) == loose(c), "\(s.name), contents of the file") }
    }
    var keep = ""; r.keep = { keep = $0 }; r.setUsesPrograms(true); check(loose(keep) == loose(m.links), "links \(keep)")
    let again = Remote(kept: m.links); check(again.links == r.links, "links read again"); r.remove(r.links[0]); check(r.links.count == 5, "removed")
    check(Remote(kept: #"{"links":[{"from":"x","to":"vol"},{"from":"cc:0:1","to":"wis alles"},{"from":"cc:0:1","to":"sw:12"},{"from":"cc:0:1","to":"preset:120"},{"from":"cc:0:1","to":"par:4"},{"from":"cc:0:-1","to":"vol"},3]}"#).links.isEmpty, "only known links"); for bad in ["", "[]", "{}", "{\"links\":4}"] { check(Remote(kept: bad).links.isEmpty, bad) }
    var c = ChannelMessages(); check(c.take([0xF0, 1, 2, 0xF7, 5, 0xB0, 7, 0xF8, 100, 8, 1, 0xC3, 9, 10, 0x90, 60]) == [[0xB0, 7, 100], [0xB0, 8, 1], [0xC3, 9], [0xC3, 10]] && c.take([1]) == [[0x90, 60, 1]], "messages of a controller")
    await link.close()
}
await section("a model that cannot be saved or checked is never replaced silently") {
    let model = try ModelFile.read(Data(x.manage.nam.utf8), named: "Mine.nam", for: .amp).model
    var d = SimulatedPedal(x.pedal, ram: x.manage.ram, index: 8), (e, link) = try await connected(d); let before = d.modelMemory
    func unchanged(_ what: String) { check(d.modelMemory == before && !d.asked.contains { $0.command == 0x22 && $0.payload[0] == 5 }, what) }
    d.set(); var l = await e.load(model, slot: 3); check(l == .failed, "without a place for the copy"); unchanged("no copy written, nothing sent")
    e.writeBackup = { _, _ in }; d.set(fault: .hideModels); l = await e.load(model, slot: 3); check(l == .noCopy && e.message(en) == en("model.noCopy"), "unreadable: \(e.message(en))"); unchanged("unreadable, nothing sent")
    d.set(); d.setModelMemory(0x5A000 + 3 * 0x3000, Array("ODD!".utf8)); l = await e.load(model, slot: 3); check(l == .noCopy, "unknown contents"); l = await e.load(model, slot: 3, withoutCopy: true); check(l == .done && e.message(en).contains("Mine is now in slot 4") && e.names.byBlock[.amp]?[3] == "Mine", "anyway: \(e.message(en))")
    d.setModelMemory(0x5A000 + 4 * 0x3000, [255, 255, 255, 255]); l = await e.load(model, slot: 4); check(l == .done, "an empty slot needs no copy")
    d.set(fault: .forgetModels); l = await e.load(model, slot: 5); check(e.message(en) == en("model.unsure", 6), "not confirmed: \(e.message(en))"); check(!e.isLocked, "free again")
    for s in [-1, 90, 400] { d.set(); l = await e.load(model, slot: s); check(l == .failed && d.asked.isEmpty, "slot \(s)") }
    await link.close()
    for n in ["038", "041"] {
        d = SimulatedPedal(x.pedal.named("TANK PRO_" + n), ram: x.manage.ram, index: 8); (e, link) = try await connected(d); e.writeBackup = { _, _ in }; d.set()
        l = await e.load(model, slot: 3); await e.setController(0, (.amp, 0)); check(l == .failed && e.modelObstacle == "own.fw" && e.message(en) == en("midi.fw") && !d.asked.contains { $0.command == 0x22 }, "\(n) \(e.message(en))")
        for c in [Change.controller(0, [0, 0, 0]), .hearModel(.amp), .keepModel(.amp, 0), .modelPart(offset: 0, bytes: [1])] { do { try await link.write(c); check(false, "\(n) \(c)") } catch { check(error as? PedalError == .blocked, "\(error)") } }
        await link.close()
    }
}
await section("restoring goes safely, also when it goes wrong") {
    let m = x.manage, d = SimulatedPedal(x.pedal, ram: m.ram, index: 8), (e, link) = try await connected(d), backup = try Backup(Data(m.backup.utf8)); d.set()
    e.setVolume(7); await e.flush(); var files = 0; e.writeBackup = { _, _ in files += 1 }; await e.save(); for i in [3, 5, 70] { await e.copy(to: i) }
    check(files == 1 && e.differences(backup).count == 4, "one backup, \(e.differences(backup))"); let kept = d.state.ram
    d.set(fault: .refuseChanges); await e.restore(backup); check(e.message(en).contains("not confirmed") && d.state.ram == kept && e.differences(backup).count == 4, e.message(en))
    d.set(fault: .ignoreStore); await e.restore(backup); check(e.message(en).contains("not confirmed") && e.differences(backup).count == 4, e.message(en))
    d.set(); await e.restore(backup); check(d.state.flash == [UInt8](m.ram) && e.differences(backup).isEmpty, e.message(en)); await e.restore(backup)
    await e.reread(); check(e.index == 8 && !e.isLocked, "read again"); e.setVolume(9); await e.reread(); check(e.now.volume == 9 && e.message(en) == en("dirty.any"), "keeps your changes"); await link.close()
    // A backup without a pedal
    let o = backup.editor(); check(o.index == 8 && !o.isKeptHereOnly && o.modelObstacle == "own.link", "opened"); o.setVolume(3); await o.save(); check(o.isKeptHereOnly && o.message(en).hasSuffix(en("local.file")), o.message(en))
    var written = Data(); o.writeBackup = { written = $1 }; o.makeBackup(); check(try Backup(written).presets == o.saved, "saved again"); for bad in ["", "{}", "[]", m.links, m.backup.replacingOccurrences(of: "\"version\":1", with: "\"version\":2")] { do { _ = try Backup(Data(bad.utf8)); check(false, "bad backup") } catch { check(describe(error)(en) == en("backup.bad"), "\(error)") } }
    let s = Editor(saved: SampleData.presets(en)); await s.swap(with: 4); check(s.now.name == "Heavy riff" && !s.isKeptHereOnly, s.message(en)); await s.undoSlots(); check(s.saved == SampleData.presets(en), "sample data back"); s.setExpression(0, 77); s.setKnob(3, .amp, 0); s.setFootswitch(4, 25); s.setFootswitch(8, 0); check(!s.isChanged, "only what exists")
}
print(failures == 0 ? "ALL OK, \(checks) checks" : "\(failures) of \(checks) checks failed")
exit(failures == 0 ? 0 : 1)
