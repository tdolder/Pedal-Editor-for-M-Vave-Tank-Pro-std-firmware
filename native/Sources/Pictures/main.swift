// Draws the screens into PNG files, with sample data and with a simulated pedal. It never touches a real device.
// swift run Pictures <folder> [part 0 to 3]; part 3 drags pedals over the board
import AppKit
import SwiftUI
import TankCore
import TankSim
import TankUI

let folder = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "pictures")
/// The work can be split over four runs at the same time.
let part = CommandLine.arguments.dropFirst(2).first.flatMap { Int($0) }

@MainActor func draw(_ s: Session, _ name: String, _ w: Double = 1400, _ h: Double = 760) async { await draw(RootView(session: s, version: "1.1"), name, w, h) }
@MainActor func both(_ s: Session, _ name: String) async { await draw(s, name); await draw(s, name + "-960", 960, 600) }
@MainActor func draw(_ content: some View, _ name: String, _ w: Double, _ h: Double) async {
    let view = NSHostingView(rootView: content)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false; window.contentView = view
    view.frame = NSRect(x: 0, y: 0, width: w, height: h); view.layoutSubtreeIfNeeded()
    try? await Task.sleep(nanoseconds: 700_000_000)
    view.layoutSubtreeIfNeeded()
    await picture(view, name)
}
@MainActor func picture(_ view: NSView, _ name: String) async {
    let w = view.bounds.width, h = view.bounds.height
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w * 2), pixelsHigh: Int(h * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
    rep.size = view.bounds.size
    view.cacheDisplay(in: view.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("native-\(name).png"))
}

@MainActor func sample(_ language: String) -> Session {
    let s = Session(Surroundings(ports: { [] }, open: { _ in throw Surroundings.Problem("err.closed") }, language: language)); s.openSample(); return s
}

@MainActor func sounds() async {
    await draw(Session(Surroundings(ports: { [] }, open: { _ in throw Surroundings.Problem("err.closed") })), "start")
    let s = sample("en")
    for (name, w, h) in [("sound", 1400.0, 760.0), ("small", 960, 600), ("tall", 1100, 1000)] { await draw(s, name, w, h) }
    // Every pedal, also those that are off in the sample presets
    for b in Block.allCases { s.editor?.reveal(b); s.block = b; await draw(s, "\(b.code.lowercased())-960", 960, 600) }
}

@MainActor func pages() async {
    let s = sample("en"); s.editor?.player.setPattern(14)
    for p in Session.Tab.allCases where p != .sound { s.open(p); await both(s, p.rawValue) }
    for (name, tuner) in [("ok", Player.Tuner(note: 7, offset: 2)), ("low", .init(note: 1, offset: -70)), ("closed", .init(note: nil, offset: 0, isOpen: false))] {
        await draw(TunerFace(tuner: tuner, isConnected: true, texts: Texts("nl")).padding(20).background(Color.black).foregroundColor(.white), "tuner-face-\(name)", 760, 420)
    }
    let d = sample("nl")
    d.editor?.setValue(.amp, 0, 88); d.editor?.toggle(.mod); await draw(d, "nl-changed"); await draw(d, "nl-changed-small", 960, 600)
    await d.editor?.go(2); await draw(d, "nl-question", 960, 600)
    d.editor?.stay(); d.editor?.player.setSynced(false)
    for p in Session.Tab.allCases where p != .sound && p != .tuner { d.open(p); await draw(d, "nl-\(p.rawValue)-960", 960, 600) }
}

/// Drags pedals with made-up mouse events in a window of its own, as a hand would, and checks where they land.
@MainActor func dragging() async {
    let s = sample("nl"), w = 1400.0, h = 760.0; guard let e = s.editor else { return }
    for b in Block.allCases { e.reveal(b) }
    let view = NSHostingView(rootView: RootView(session: s, version: "1.1")), window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.borderless], backing: .buffered, defer: false)
    // SwiftUI only hears the mouse in a window that is open, so it opens far outside the screen
    window.setFrameOrigin(NSPoint(x: -20000, y: -20000)); window.orderBack(nil)
    window.isReleasedWhenClosed = false; window.contentView = view; view.frame = NSRect(x: 0, y: 0, width: w, height: h); view.layoutSubtreeIfNeeded(); try? await Task.sleep(nanoseconds: 700_000_000)
    func send(_ t: NSEvent.EventType, _ p: CGPoint) { if let v = NSEvent.mouseEvent(with: t, location: NSPoint(x: p.x, y: h - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: t == .leftMouseUp ? 0 : 1) { window.sendEvent(v) } }
    func rest(_ ms: UInt64 = 16) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    /// How far the footswitch is from the middle of the pedal; only that of the amp is at the right.
    func aside(_ item: BoardLayout.Item) -> Double { item.block == .amp ? item.width / 2 - 37 : 0 }
    var wrong = 0, slowest = 0.0, steps = 0, total = 0.0
    func check(_ ok: Bool, _ what: String) { if !ok { wrong += 1; print("WRONG:", what) } }
    for turn in 0..<24 {
        guard let frame = s.hand.frame, let l = s.hand.layout else { check(false, "no board on screen"); break }
        let z = l.scale, was = e.visible, i = (turn * 7 + 3) % was.count, slot = (turn * 5) % (was.count + 1), item = l.items[i]
        // Every third time the pedal is taken by its footswitch
        let grip = turn % 3 == 0 ? aside(item) : 0, from = CGPoint(x: frame.minX + (item.x + item.width / 2 + grip) * z, y: frame.minY + (item.y + (turn % 3 == 0 ? 130 : 50)) * z)
        let near = slot < was.count && (slot == 0 || l.items[slot].y == l.items[max(0, slot - 1)].y) ? l.items[slot].x - 16 : l.items[slot - 1].x + l.items[slot - 1].width + 16, row = l.items[min(slot, was.count - 1)]
        let y = slot < was.count ? row.y : l.items[slot - 1].y, to = CGPoint(x: frame.minX + (near + grip) * z, y: frame.minY + (y + (turn % 3 == 0 ? 130 : 50)) * z)
        var want = was; let b = want.remove(at: i); want.insert(b, at: slot > i ? slot - 1 : slot); let on = e.now.isOn(b)
        send(.leftMouseDown, from); await rest()
        for k in 1...20 {
            let began = Date(); send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * Double(k) / 20, y: from.y + (to.y - from.y) * Double(k) / 20)); view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
            let ms = Date().timeIntervalSince(began) * 1000; slowest = max(slowest, ms); total += ms; steps += 1; await rest(4)
        }
        check(s.hand.block == b, "turn \(turn): in the hand is \(String(describing: s.hand.block)), not \(b)"); check(s.hand.slot != nil, "turn \(turn): no line")
        if turn == 4 { await picture(view, "dragging") }
        send(.leftMouseUp, to); await rest(260)
        check(e.visible == want, "turn \(turn): \(e.visible) and not \(want)"); check(s.hand.block == nil, "turn \(turn): still in the hand"); check(e.now.isOn(b) == on, "turn \(turn): \(b) went on or off")
    }
    if let frame = s.hand.frame, let l = s.hand.layout {
        // Let go far from the board: nothing moves. A click chooses, a click on the footswitch turns the pedal on or off.
        let z = l.scale, item = l.items[1], p = CGPoint(x: frame.minX + (item.x + item.width / 2) * z, y: frame.minY + (item.y + 50) * z), order = e.visible
        send(.leftMouseDown, p); await rest(); for k in 1...10 { send(.leftMouseDragged, CGPoint(x: p.x, y: p.y + Double(k) * 45)); await rest(4) }; check(s.hand.slot == nil, "a line while far away"); send(.leftMouseUp, CGPoint(x: p.x, y: p.y + 450)); await rest(200)
        check(e.visible == order, "moved while let go outside")
        send(.leftMouseDown, p); await rest(); send(.leftMouseUp, p); await rest(100); check(s.block == item.block, "a click no longer chooses")
        for item in l.items {
            let f = CGPoint(x: frame.minX + (item.x + item.width / 2 + aside(item)) * z, y: frame.minY + (item.y + 130) * z), on = e.now.isOn(item.block); send(.leftMouseDown, f); await rest(); send(.leftMouseUp, f); await rest(100); check(e.now.isOn(item.block) != on, "a click on the footswitch of \(item.block) no longer works")
        }
        check(e.visible == order, "moved by a click")
    }
    print(wrong == 0 ? "DRAGGING OK:" : "WRONG: \(wrong) faults;", "24 drags, \(steps) steps, on average \(String(format: "%.1f", total / Double(max(1, steps)))) ms, slowest \(String(format: "%.1f", slowest)) ms")
}

/// Everything that needs a pedal: the pages with the simulated one, step by step as someone would use them.
@MainActor func connected() async {
    guard let x = try? Fixture.load("Fixtures/editor-0.25.json") else { return print("WRONG: no Fixtures/editor-0.25.json here") }
    let pedal = SimulatedPedal(x.pedal, ram: x.manage.ram, index: 8); var files: [String] = [], kept = "", ear: (([UInt8]) -> Void)?
    var around = Surroundings(ports: { [.init(id: 1, name: "Simulated TANK", isLikely: true)] }, open: { _ in pedal }, saveFile: { n, _ in files.append(n) }, language: "nl")
    around.controllers = { ["Voetpedaal"] }; around.listen = { _, hear in ear = hear; return pedal }; around.keepLinks = { kept = $0 }
    let s = Session(around)
    func wait(_ what: String, _ f: () -> Bool) async { for _ in 0..<600 where !f() { try? await Task.sleep(nanoseconds: 20_000_000) }; print(f() ? "ok" : "WRONG:", what, f() ? "" : s.status) }
    s.connect(); await wait("connected") { s.editor != nil && s.isReady }
    guard let e = s.editor else { return }
    await draw(s, "pedal"); s.open(.controls); await both(s, "pedal-controls")
    s.open(.general); for (o, v) in [(0x3C, 1), (0x2C, 2), (0x2D, 0xFD), (0x2F, 3), (0x38, 60), (0x39, 0), (3, 1)] { pedal.turnGeneral(o, UInt8(v)) }
    await wait("general settings follow the pedal") { e.generalSettings?.isEQOn == true && e.generalSettings?.lowCut == 60 }; await both(s, "pedal-general")
    s.open(.midi); await e.setController(0, (.amp, 1)); s.controller = 0; await both(s, "pedal-midi")
    s.showsRemote = true; s.chooseRemote("Voetpedaal"); s.learn(); await draw(s, "pedal-learning"); ear?([0xB0, 20, 90]); ear?([0xB0, 21, 0])
    await wait("linked") { s.remote.links.count == 1 && s.remote.learning == nil && kept.contains("cc:0:20") }; await both(s, "pedal-remote"); s.remote.remove(s.remote.links[0])
    s.open(.library); s.librarySlot = 88; s.take(Data(x.manage.nam.utf8), named: "Mijn versterker.nam", for: .model); await both(s, "pedal-model"); s.loadModel()
    await wait("own capture loaded") { s.incoming == nil && s.isReady && files.contains("tank-pro-AMP-89-original.json") }; await draw(s, "pedal-loaded")
    pedal.set(fault: .hideModels); s.take(Data(x.manage.nam.utf8), named: "Nog een.nam", for: .model); s.loadModel(); await wait("asks before replacing without a copy") { s.isReady && s.incoming != nil && s.status == s.texts("model.noCopy") }; await draw(s, "pedal-nocopy", 960, 600); pedal.set(); s.incoming = nil
    await e.copy(to: 3); await e.swap(with: 5); s.open(.manage); s.take(Data(x.manage.backup.utf8), named: "b.json", for: .restore); await both(s, "pedal-restore"); s.isSure = true; await draw(s, "pedal-restore-sure", 960, 600)
    if let b = s.backup { await e.restore(b); await wait("restored") { e.differences(b).isEmpty && pedal.state.flash == [UInt8](x.manage.ram) } }; await draw(s, "pedal-restored", 960, 600)
    // The backup opened without a pedal
    s.take(Data(x.manage.backup.utf8), named: "b.json", for: .open); await wait("opened") { s.isReady && s.editor !== e }; await draw(s, "file")
}

NSApplication.shared.setActivationPolicy(.prohibited); NSApp.appearance = NSAppearance(named: .darkAqua)
Fonts.register(in: URL(fileURLWithPath: "Fonts")); try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
Task { @MainActor in
    if part == nil || part == 0 { await sounds() }
    if part == nil || part == 1 { await pages() }
    if part == nil || part == 2 { await connected() }
    if part == nil || part == 3 { await dragging() }
    exit(0)
}
NSApp.run()
