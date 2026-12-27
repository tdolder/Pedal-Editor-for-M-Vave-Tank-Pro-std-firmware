import AppKit
import SwiftUI
import TankCore
import TankMIDI
import TankUI

/// The current editor. This app only looks at whether it is open, and at the choices it keeps; it changes nothing there.
private let currentEditor = "local.tankpro.editor"

@MainActor private let session: Session = {
    var midi: MIDIPorts?
    func ports() throws -> MIDIPorts { if let midi { return midi }; let m = try MIDIPorts(); midi = m; return m }
    func words(_ error: Error) -> Error {
        switch error {
        case MIDIError.gone: return Surroundings.Problem("mac.outGone")
        case MIDIError.noInput: return Surroundings.Problem("link.noInput")
        default: return error
        }
    }
    let theirs = UserDefaults(suiteName: currentEditor), known = Texts.languages
    let language = UserDefaults.standard.string(forKey: "language") ?? theirs?.string(forKey: "language") ?? Locale.preferredLanguages.map { String($0.prefix(2)) }.first(where: known.contains) ?? "en"
    var around = Surroundings(
        ports: { try ports().list().map { .init(id: $0.id, name: $0.name, isLikely: $0.isLikely) } },
        open: { p in do { return try ports().open(p.id) } catch { throw words(error) } },
        otherEditor: {
            NSRunningApplication.runningApplications(withBundleIdentifier: currentEditor).first.map { $0.bundleURL.flatMap(Bundle.init(url:))?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
        },
        // Starts with the choice made in 0.25 and then keeps its own.
        keptPedals: { UserDefaults.standard.string(forKey: "pedalen") ?? theirs?.string(forKey: "pedalen") },
        keepPedals: { UserDefaults.standard.set($0, forKey: "pedalen") },
        saveFile: saveInDownloads,
        language: language,
        keepLanguage: { UserDefaults.standard.set($0, forKey: "language") })
    around.controllers = { (try? ports().controllers()) ?? [] }
    around.listen = { name, hear in try? ports().listen(to: name, hear) }
    around.watchPorts = { f in (try? ports())?.onChange = f }
    around.keptLinks = { UserDefaults.standard.string(forKey: "midi") ?? theirs?.string(forKey: "midi") }
    around.keepLinks = { UserDefaults.standard.set($0, forKey: "midi") }
    return Session(around)
}()
/// Never overwrites an existing file.
private func saveInDownloads(_ name: String, _ data: Data) throws {
    let folder = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true), stem = name.hasSuffix(".json") ? String(name.dropLast(5)) : name
    for n in 1...999 {
        let url = folder.appendingPathComponent(n == 1 ? "\(stem).json" : "\(stem)-\(n).json")
        if FileManager.default.fileExists(atPath: url.path) { continue }
        return try data.write(to: url, options: .withoutOverwriting)
    }
    throw Surroundings.Problem("mac.tooMany")
}
private let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "test"

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }

    /// Closing the window means quitting, so that the question about unsaved changes comes while the window is still there.
    @objc private func closeWindow() { NSApp.terminate(nil) }
    func applicationDidBecomeActive(_ note: Notification) { hookCloseButtons() }
    private func hookCloseButtons() { for w in NSApp.windows { if let b = w.standardWindowButton(.closeButton) { b.target = self; b.action = #selector(closeWindow) } } }

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            let t = session.texts, a = NSAlert()
            switch session.closing {
            case .free: return leave()
            case .busy: a.messageText = t("mac.busy"); a.informativeText = t("mac.busy2"); a.runModal(); return .terminateCancel
            case .unsaved:
                a.messageText = t("mac.unsaved"); a.informativeText = t("mac.unsaved2"); a.addButton(withTitle: t("mac.stay")); a.addButton(withTitle: t("mac.leave"))
                return a.runModal() == .alertSecondButtonReturn ? leave() : .terminateCancel
            }
        }
    }
    /// The tuner may mute the pedal, so it is closed there first. A pedal that does not answer holds this up for two seconds at most.
    @MainActor private func leave() -> NSApplication.TerminateReply {
        guard session.hasOpenScreen else { return .terminateNow }
        var done = false
        func reply() { if !done { done = true; NSApp.reply(toApplicationShouldTerminate: true) } }
        // Not in a Task for the limit: while the app waits here, only the run loop is sure to go on.
        let limit = Timer(timeInterval: 2, repeats: false) { _ in MainActor.assumeIsolated { reply() } }
        RunLoop.main.add(limit, forMode: .common)
        Task { @MainActor in await session.finish(); reply() }
        return .terminateLater
    }
    func applicationDidFinishLaunching(_ note: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        DispatchQueue.main.async { self.hookCloseButtons() }
    }
}

@main struct PedalEditorNativeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    init() { Fonts.register(in: Bundle.main.resourceURL) }
    var body: some Scene {
        Window("Pedal Editor by Mr.Tee", id: "editor") {
            RootView(session: session, version: version).frame(minWidth: 960, minHeight: 600)
        }
        .defaultSize(width: 1400, height: 788)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .saveItem) { Button(session.texts("save")) { session.save() }.keyboardShortcut("s") }
            CommandGroup(replacing: .undoRedo) { Button(session.texts("undo")) { session.undo() }.keyboardShortcut("z") }
        }
    }
}
