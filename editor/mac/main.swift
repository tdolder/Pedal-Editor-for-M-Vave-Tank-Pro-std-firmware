// Pedal Editor by Mr.Tee for macOS: a window with the editor and a bridge to CoreMIDI.
import Cocoa
import CoreMIDI
import WebKit

/// The visible texts, from the same language file as the editor.
let allTexts: [String: [String: String]] = {
    guard let url = Bundle.main.url(forResource: "lang", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [:] }
    return (try? JSONDecoder().decode([String: [String: String]].self, from: data)) ?? [:]
}()
var language = UserDefaults.standard.string(forKey: "language") ?? ""
func L(_ key: String, _ values: String...) -> String {
    var t = (allTexts[language] ?? allTexts["en"])?[key] ?? key
    for (i, v) in values.enumerated() { t = t.replacingOccurrences(of: "{\(i)}", with: v) }
    return t
}

struct AppError: LocalizedError { let text: String; var errorDescription: String? { text } }

/// Talks to the MIDI devices of macOS and passes on complete messages.
final class Midi {
    private var client = MIDIClientRef(), inPort = MIDIPortRef(), outPort = MIDIPortRef()
    private var partial: [UInt32: [UInt8]] = [:]   // SysEx so far; only used on the main thread
    private var short: [UInt32: [UInt8]] = [:]     // a note, controller or program change so far
    private var opened: [UInt32: MIDIEndpointRef] = [:]
    var onMessage: (UInt32, Data) -> Void = { _, _ in }
    var onChange: () -> Void = {}

    init() throws {
        try check(MIDIClientCreateWithBlock("Pedal Editor by Mr.Tee" as CFString, &client) { [weak self] note in
            if note.pointee.messageID == .msgSetupChanged { DispatchQueue.main.async { self?.setupChanged() } }
        }, L("mac.midi"))
        try check(MIDIInputPortCreateWithBlock(client, "in" as CFString, &inPort) { [weak self] list, ref in
            let id = UInt32(truncatingIfNeeded: Int(bitPattern: ref)), bytes = Midi.bytes(in: list)
            DispatchQueue.main.async { self?.receive(id, bytes) }
        }, L("mac.in"))
        try check(MIDIOutputPortCreate(client, "out" as CFString, &outPort), L("mac.out"))
    }

    private func check(_ status: OSStatus, _ what: String) throws {
        if status != noErr { throw AppError(text: L("mac.failed", what, String(status))) }
    }

    private static func bytes(in list: UnsafePointer<MIDIPacketList>) -> [UInt8] {
        var out: [UInt8] = []
        let dataAt = MemoryLayout<MIDIPacket>.offset(of: \.data)!, lengthAt = MemoryLayout<MIDIPacket>.offset(of: \.length)!
        var packet = UnsafeRawPointer(list).advanced(by: MemoryLayout<MIDIPacketList>.offset(of: \.packet)!).assumingMemoryBound(to: MIDIPacket.self)
        for _ in 0..<list.pointee.numPackets {
            let raw = UnsafeRawPointer(packet), length = Int(raw.loadUnaligned(fromByteOffset: lengthAt, as: UInt16.self))
            out.append(contentsOf: UnsafeRawBufferPointer(start: raw + dataAt, count: length))
            packet = UnsafePointer(MIDIPacketNext(packet))
        }
        return out
    }

    private func receive(_ id: UInt32, _ bytes: [UInt8]) {
        for b in bytes where b < 0xF8 {
            if b == 0xF0 { partial[id] = [b]; short[id] = nil; continue }
            if partial[id] != nil {
                if b == 0xF7 { onMessage(id, Data(partial.removeValue(forKey: id)! + [b])); continue }
                if b < 0x80 && partial[id]!.count <= 100_000 { partial[id]!.append(b); continue }
                partial[id] = nil
            }
            if b >= 0x80 { short[id] = b < 0xF0 ? [b] : nil; continue }
            guard var s = short[id] else { continue }
            s.append(b); short[id] = s
            // The first byte stays, because a device may leave it out the next time.
            if s.count == (s[0] & 0xE0 == 0xC0 ? 2 : 3) { onMessage(id, Data(s)); short[id] = [s[0]] }
        }
    }

    private func setupChanged() {
        let present = Set(endpoints(input: true).map { $0.id })
        for id in opened.keys where !present.contains(id) { opened[id] = nil; partial[id] = nil; short[id] = nil }
        onChange()
    }

    private func text(_ e: MIDIObjectRef, _ key: CFString) -> String {
        var v: Unmanaged<CFString>?
        return MIDIObjectGetStringProperty(e, key, &v) == noErr ? (v?.takeRetainedValue() as String? ?? "") : ""
    }

    private func endpoints(input: Bool) -> [(id: UInt32, ref: MIDIEndpointRef)] {
        (0..<(input ? MIDIGetNumberOfSources() : MIDIGetNumberOfDestinations())).compactMap { i in
            let ref = input ? MIDIGetSource(i) : MIDIGetDestination(i)
            var offline: Int32 = 0, id: Int32 = 0
            MIDIObjectGetIntegerProperty(ref, kMIDIPropertyOffline, &offline)
            guard ref != 0, offline == 0, MIDIObjectGetIntegerProperty(ref, kMIDIPropertyUniqueID, &id) == noErr else { return nil }
            return (UInt32(bitPattern: id), ref)
        }
    }

    func ports() -> [[String: String]] {
        [true, false].flatMap { input in
            endpoints(input: input).map { e in
                ["id": String(e.id), "type": input ? "input" : "output", "name": text(e.ref, kMIDIPropertyDisplayName), "manufacturer": text(e.ref, kMIDIPropertyManufacturer)]
            }
        }
    }

    func open(_ id: UInt32) throws {
        guard let e = endpoints(input: true).first(where: { $0.id == id }) else { throw AppError(text: L("mac.inGone")) }
        if opened[id] == e.ref { return }
        try check(MIDIPortConnectSource(inPort, e.ref, UnsafeMutableRawPointer(bitPattern: Int(id))), L("mac.open"))
        opened[id] = e.ref
    }

    func send(_ id: UInt32, _ data: Data) throws {
        guard let e = endpoints(input: false).first(where: { $0.id == id }) else { throw AppError(text: L("mac.outGone")) }
        // A SysEx message, or one controller on channel 1 for the drums and the looper.
        guard (data.count > 2 && data.count < 60_000 && data.first == 0xF0 && data.last == 0xF7) || (data.count == 3 && data.first == 0xB0 && data.dropFirst().allSatisfy { $0 < 0x80 }) else { throw AppError(text: L("mac.badMidi")) }
        let size = data.count + 256, raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: MIDIPacketList.self, capacity: 1), bytes = [UInt8](data)
        // A long message goes into the same list in parts of 256 bytes.
        var packet: UnsafeMutablePointer<MIDIPacket>? = MIDIPacketListInit(list), at = 0
        while at < bytes.count, let p = packet {
            let n = min(256, bytes.count - at)
            packet = bytes.withUnsafeBufferPointer { MIDIPacketListAdd(list, size, p, 0, n, $0.baseAddress! + at) }
            at += n
        }
        if packet == nil { throw AppError(text: L("mac.longMidi")) }
        try check(MIDISend(outPort, e.ref, list), L("mac.send"))
    }
}

/// Without "Reload" in the context menu, because that would lose changes.
final class EditorView: WKWebView {
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        menu.items.removeAll { $0.identifier?.rawValue == "WKMenuItemIdentifierReload" }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKUIDelegate, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
    private var window: NSWindow!, web: EditorView!, midi: Midi?, midiError = ""
    private var mayClose = false
    private let page = Bundle.main.url(forResource: "tank-pro-editor", withExtension: "html")!

    func applicationDidFinishLaunching(_ note: Notification) {
        do { midi = try Midi() } catch { midiError = error.localizedDescription }
        midi?.onMessage = { [weak self] id, data in self?.call("tankApp.receive(id, data)", ["id": String(id), "data": data.base64EncodedString()]) }
        midi?.onChange = { [weak self] in guard let self, let midi = self.midi else { return }; self.call("tankApp.ports(list)", ["list": midi.ports()]) }

        let config = WKWebViewConfiguration()
        let bridge = try! String(contentsOf: Bundle.main.url(forResource: "bridge", withExtension: "js")!, encoding: .utf8)
        if allTexts[language] != nil { config.userContentController.addUserScript(WKUserScript(source: "window.tankLanguage = '\(language)'", injectionTime: .atDocumentStart, forMainFrameOnly: true)) }
        config.userContentController.addUserScript(WKUserScript(source: bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "app")
        let dark = NSColor(srgbRed: 13/255, green: 14/255, blue: 16/255, alpha: 1)
        web = EditorView(frame: .zero, configuration: config)
        web.uiDelegate = self; web.navigationDelegate = self; web.underPageBackgroundColor = dark

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1360, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Pedal Editor by Mr.Tee"; window.appearance = NSAppearance(named: .darkAqua); window.backgroundColor = dark; window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 960, height: 600); window.isReleasedWhenClosed = false; window.delegate = self; window.contentView = web
        window.collectionBehavior = [.fullScreenPrimary]
        window.center(); window.setFrameAutosaveName("editor")
        web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        window.makeKeyAndOrderFront(nil); window.makeFirstResponder(web); NSApp.activate(ignoringOtherApps: true)
    }

    private func call(_ js: String, _ arguments: [String: Any]) {
        web.callAsyncJavaScript(js, arguments: arguments, in: nil, in: .page) { _ in }
    }

    // MARK: Requests from the editor
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        do {
            guard let m = message.body as? [String: Any], let kind = m["kind"] as? String else { throw AppError(text: L("mac.request")) }
            if kind == "save" { return replyHandler(try save(m["name"] as? String ?? "", m["text"] as? String ?? ""), nil) }
            // Which pedals are visible per preset ("pedalen") and the links with a MIDI controller ("midi"); these belong to this computer, not to the pedal.
            let key = m["key"] as? String == "midi" ? "midi" : "pedalen"
            if kind == "kept" { return replyHandler(UserDefaults.standard.string(forKey: key) ?? "", nil) }
            if kind == "keep" { UserDefaults.standard.set(m["text"] as? String ?? "", forKey: key); return replyHandler(true, nil) }
            if kind == "language" {
                guard let t = m["text"] as? String, allTexts[t] != nil else { throw AppError(text: L("mac.request")) }
                language = t; UserDefaults.standard.set(t, forKey: "language"); NSApp.mainMenu = buildMenu(); return replyHandler(true, nil)
            }
            guard let midi else { throw AppError(text: midiError) }
            let id = UInt32(m["id"] as? String ?? "")
            switch kind {
            case "ports": replyHandler(midi.ports(), nil)
            case "open": guard let id else { throw AppError(text: L("mac.port")) }; try midi.open(id); replyHandler(true, nil)
            case "send": guard let id, let s = m["data"] as? String, let d = Data(base64Encoded: s) else { throw AppError(text: L("mac.port")) }; try midi.send(id, d); replyHandler(true, nil)
            default: throw AppError(text: L("mac.request"))
            }
        } catch { replyHandler(nil, error.localizedDescription) }
    }

    /// Saves in Downloads and never overwrites an existing file.
    private func save(_ name: String, _ text: String) throws -> String {
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
        guard !safe.isEmpty, !safe.hasPrefix("."), safe.hasSuffix(".json") else { throw AppError(text: L("mac.badName")) }
        let folder = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true), stem = String(safe.dropLast(5))
        for n in 1...999 {
            let url = folder.appendingPathComponent(n == 1 ? safe : "\(stem)-\(n).json")
            if FileManager.default.fileExists(atPath: url.path) { continue }
            try Data(text.utf8).write(to: url, options: .withoutOverwriting)
            return url.path
        }
        throw AppError(text: L("mac.tooMany"))
    }

    func webView(_ webView: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = p.allowsMultipleSelection; panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { done($0 == .OK ? panel.urls : nil) }
    }

    /// Only the editor itself is loaded. The TONE3000 and M-VAVE links open in the normal browser, and nothing else.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .linkActivated, let url = action.request.url, url.scheme == "https", ["www.tone3000.com", "www.m-vave.com"].contains(url.host ?? "") { NSWorkspace.shared.open(url); return decisionHandler(.cancel) }
        decisionHandler(action.request.url?.standardizedFileURL == page.standardizedFileURL ? .allow : .cancel)
    }

    // MARK: Closing
    private func askToClose(_ then: @escaping (Bool) -> Void) {
        web.evaluateJavaScript("closeState()") { [weak self] state, _ in
            guard let self, let s = state as? String, !s.isEmpty else { return then(true) }
            let a = NSAlert()
            if s == "busy" {
                a.messageText = L("mac.busy"); a.informativeText = L("mac.busy2")
                a.beginSheetModal(for: self.window) { _ in then(false) }
            } else {
                a.messageText = L("mac.unsaved"); a.informativeText = L("mac.unsaved2")
                a.addButton(withTitle: L("mac.stay")); a.addButton(withTitle: L("mac.leave"))
                a.beginSheetModal(for: self.window) { then($0 == .alertSecondButtonReturn) }
            }
        }
    }
    func windowShouldClose(_ w: NSWindow) -> Bool {
        if mayClose { return true }
        askToClose { [weak self] ok in if ok { self?.mayClose = true; self?.window.close() } }
        return false
    }
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        if mayClose { return .terminateNow }
        askToClose { [weak self] ok in self?.mayClose = ok; app.reply(toApplicationShouldTerminate: ok) }
        return .terminateLater
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
}

func buildMenu() -> NSMenu {
    let bar = NSMenu(), name = "Pedal Editor by Mr.Tee"
    func add(_ title: String, _ items: [(String, Selector?, String, NSEvent.ModifierFlags)]) {
        let holder = NSMenuItem(), menu = NSMenu(title: title); holder.submenu = menu; bar.addItem(holder)
        for (t, action, key, mods) in items {
            if t == "-" { menu.addItem(.separator()); continue }
            let i = NSMenuItem(title: t, action: action, keyEquivalent: key); i.keyEquivalentModifierMask = mods; menu.addItem(i)
        }
    }
    add(name, [(L("mac.about", name), #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "", []), ("-", nil, "", []),
               (L("mac.hide", name), #selector(NSApplication.hide(_:)), "h", .command), ("-", nil, "", []), (L("mac.quit", name), #selector(NSApplication.terminate(_:)), "q", .command)])
    add(L("mac.edit"), [(L("mac.cut"), #selector(NSText.cut(_:)), "x", .command), (L("mac.copy"), #selector(NSText.copy(_:)), "c", .command),
                   (L("mac.paste"), #selector(NSText.paste(_:)), "v", .command), (L("mac.all"), #selector(NSText.selectAll(_:)), "a", .command)])
    add(L("mac.window"), [(L("mac.min"), #selector(NSWindow.performMiniaturize(_:)), "m", .command), (L("mac.full"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]), (L("mac.close"), #selector(NSWindow.performClose(_:)), "w", .command)])
    return bar
}

let app = NSApplication.shared, delegate = AppDelegate()
app.setActivationPolicy(.regular); app.delegate = delegate; app.mainMenu = buildMenu()
app.run()
