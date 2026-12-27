// Draws the screens into PNG files, with sample data and with a simulated pedal. It never touches a real device.
// swift run Pictures <folder> [part 0 to 2]
import AppKit
import SwiftUI
import TankCore
import TankSim
import TankUI

let folder = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "pictures")
/// The work can be split over three runs at the same time.
let part = CommandLine.arguments.dropFirst(2).first.flatMap { Int($0) }

@MainActor func draw(_ s: Session, _ name: String, _ w: Double = 1400, _ h: Double = 760) async { await draw(RootView(session: s, version: "1.0"), name, w, h) }
@MainActor func both(_ s: Session, _ name: String) async { await draw(s, name); await draw(s, name + "-960", 960, 600) }
@MainActor func draw(_ content: some View, _ name: String, _ w: Double, _ h: Double) async {
    let view = NSHostingView(rootView: content)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false; window.contentView = view
    view.frame = NSRect(x: 0, y: 0, width: w, height: h); view.layoutSubtreeIfNeeded()
    try? await Task.sleep(nanoseconds: 700_000_000)
    view.layoutSubtreeIfNeeded()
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
    exit(0)
}
NSApp.run()
