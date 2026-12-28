import SwiftUI
import TankCore
import TankMIDI
import TankUI
import UIKit
#if DEBUG
import TankSim
#endif

@MainActor private let session: Session = {
    var midi: MIDIPorts?
    let air = BluetoothPedals(); var found: [BluetoothPedals.Found] = []
    func ports() throws -> MIDIPorts { if let midi { return midi }; let m = try MIDIPorts(); midi = m; return m }
    func words(_ error: Error) -> Error {
        switch error {
        case MIDIError.gone: return Surroundings.Problem("mac.outGone")
        case MIDIError.noInput: return Surroundings.Problem("link.noInput")
        case AirError.off: return Surroundings.Problem("air.off")
        case AirError.notAllowed: return Surroundings.Problem("air.notAllowed")
        case AirError.failed: return Surroundings.Problem("air.failed")
        case let AirError.otherKind(services): return Surroundings.Problem("air.otherKind", services)
        default: return error
        }
    }
    let kept = UserDefaults.standard, known = Texts.languages
    let language = kept.string(forKey: "language") ?? Locale.preferredLanguages.map { String($0.prefix(2)) }.first(where: known.contains) ?? "en"
    var around = Surroundings(
        ports: { try ports().list().map { .init(id: $0.id, name: $0.name, isLikely: $0.isLikely) } },
        open: { p in
            do {
                if p.isWireless { return try await air.open(found[Int(p.id)].id) }
                return try ports().open(p.id)
            } catch { throw words(error) }
        },
        keptPedals: { kept.string(forKey: "pedalen") }, keepPedals: { kept.set($0, forKey: "pedalen") },
        saveFile: saveInDocuments, language: language, keepLanguage: { kept.set($0, forKey: "language") })
    around.controllers = { (try? ports().controllers()) ?? [] }
    around.listen = { name, hear in try? ports().listen(to: name, hear) }
    around.watchPorts = { f in (try? ports())?.onChange = f }
    around.search = {
        do { found = try await air.find() } catch { throw words(error) }
        return found.enumerated().map { .init(id: Int32($0.offset), name: $0.element.name, isLikely: true, isWireless: true) }
    }
    around.watchAir = { air.onLost = $0 }
    around.keptLinks = { kept.string(forKey: "midi") }
    around.keepLinks = { kept.set($0, forKey: "midi") }
    #if DEBUG
    Trial.prepare(&around)
    #endif
    return Session(around)
}()

/// The folder of this app in the Files app. Never overwrites an existing file.
private func saveInDocuments(_ name: String, _ data: Data) throws {
    let folder = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true), stem = name.hasSuffix(".json") ? String(name.dropLast(5)) : name
    for n in 1...999 {
        let url = folder.appendingPathComponent(n == 1 ? "\(stem).json" : "\(stem)-\(n).json")
        if FileManager.default.fileExists(atPath: url.path) { continue }
        return try data.write(to: url, options: .withoutOverwriting)
    }
    throw Surroundings.Problem("mac.tooMany")
}

#if DEBUG
/// Only for the checks in the simulator: a made-up pedal in place of a real one.
@MainActor private enum Trial {
    static let arguments = ProcessInfo.processInfo.arguments
    static func prepare(_ around: inout Surroundings) {
        guard arguments.contains("-simulate"), let file = ProcessInfo.processInfo.environment["FIXTURE"], let x = try? Fixture.load(file) else { return }
        let pedal = SimulatedPedal(x.pedal, ram: x.manage.ram, index: Int(ProcessInfo.processInfo.environment["PRESET"] ?? "") ?? 8)
        pedal.setGeneral()
        around.ports = { [.init(id: 1, name: "Simulated TANK", isLikely: true)] }
        around.open = { _ in pedal }
        // Nothing on a cable, but a pedal in the air
        around.search = arguments.contains("-wireless") ? { try? await Task.sleep(nanoseconds: 1_500_000_000); return [.init(id: 0, name: "Simulated TANK (Bluetooth)", isLikely: true, isWireless: true)] } : nil
        if arguments.contains("-wireless") { around.ports = { [] } }
        around.watchAir = { _ in }
        around.controllers = { [] }; around.listen = { _, _ in nil }; around.watchPorts = { _ in }
        around.keptPedals = { nil }; around.keepPedals = { _ in }; around.language = arguments.contains("-english") ? "en" : "nl"; around.keepLanguage = { _ in }
    }
    static func begin(_ s: Session) {
        guard arguments.contains("-all"), s.editor == nil else { return }
        s.openSample(); if let e = s.editor { Block.allCases.forEach(e.reveal) }
    }
}
#endif

// An own key, because MARKETING_VERSION in the project wins from CFBundleShortVersionString in Info.plist. For TestFlight, set both the same.
private let version = Bundle.main.infoDictionary?["EditorVersion"] as? String ?? "test"

final class AppDelegate: NSObject, UIApplicationDelegate {
    /// A phone only turns on its side for the stage; an iPad turns whenever it likes.
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        UIDevice.current.userInterfaceIdiom == .pad ? .all : MainActor.assumeIsolated { session.tab == .stage && session.editor != nil } ? .allButUpsideDown : .portrait
    }
}

@main struct PedalEditorApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase
    init() { Fonts.register(in: Bundle.main.resourceURL) }

    var body: some Scene {
        WindowGroup {
            RootView(session: session, version: version)
                .onReceive(session.$tab) { tab in
                    // With both hands on the guitar the screen has to stay on.
                    UIApplication.shared.isIdleTimerDisabled = [.stage, .tuner, .drums, .looper].contains(tab)
                    // The new value counts only after this
                    DispatchQueue.main.async { turn() }
                }
                #if DEBUG
                .onAppear { Trial.begin(session) }
                #endif
        }
        .onChange(of: phase) { now in
            // The tuner may mute the pedal, so it is closed there when you leave the app and opened again when you come back.
            if now == .background { rest() } else if now == .active, isResting { isResting = false; session.open(session.tab) }
        }
    }
    @State private var isResting = false

    private func turn() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { scene.windows.forEach { $0.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() } }
    }
    private func rest() {
        guard session.hasOpenScreen else { return }
        isResting = true
        let app = UIApplication.shared; var id = UIBackgroundTaskIdentifier.invalid
        func done() { if id != .invalid { app.endBackgroundTask(id); id = .invalid } }
        id = app.beginBackgroundTask { done() }
        Task { @MainActor in await session.finish(); done() }
    }
}
