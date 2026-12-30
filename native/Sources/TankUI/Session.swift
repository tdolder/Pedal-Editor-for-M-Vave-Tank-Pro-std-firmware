import Foundation
import TankCore
import UniformTypeIdentifiers

/// What the screens need from the device they run on. The Mac app fills this in; an iPad app can do the same.
public struct Surroundings {
    public struct Port: Identifiable, Equatable { public let id: Int32, name: String, isLikely: Bool, isWireless: Bool; public init(id: Int32, name: String, isLikely: Bool, isWireless: Bool = false) { self.id = id; self.name = name; self.isLikely = isLikely; self.isWireless = isWireless } }
    /// An error to show, as a key in the language files.
    public struct Problem: Error { public let key: String, detail: String; public init(_ key: String, _ detail: String = "") { self.key = key; self.detail = detail } }

    public var ports: () throws -> [Port]
    public var open: @MainActor (Port) async throws -> PedalTransport
    /// Looks for the pedal over Bluetooth, where the app can do that. Used when there is no pedal on a cable.
    public var search: (@MainActor () async throws -> [Port])?
    /// Calls back on the main thread when a Bluetooth connection breaks.
    public var watchAir: (@escaping () -> Void) -> Void = { _ in }
    /// The version of another editor that is open now, because two apps should not talk to the pedal together.
    public var otherEditor: () -> String?
    /// The choice of visible pedals.
    public var keptPedals: () -> String?
    public var keepPedals: (String) -> Void
    /// Must only return when the file is really there; saving a preset waits for its backup.
    public var saveFile: (_ name: String, _ data: Data) throws -> Void
    public var language: String
    public var keepLanguage: (String) -> Void
    /// MIDI controllers that can work the editor. Listening goes on until the result is released; `hear` comes on the main thread.
    public var controllers: () -> [String] = { [] }
    public var listen: (_ name: String, _ hear: @escaping ([UInt8]) -> Void) -> AnyObject? = { _, _ in nil }
    /// Calls back on the main thread when a device comes or goes.
    public var watchPorts: (@escaping () -> Void) -> Void = { _ in }
    /// What the controller does.
    public var keptLinks: () -> String? = { nil }
    public var keepLinks: (String) -> Void = { _ in }

    public init(ports: @escaping () throws -> [Port], open: @escaping @MainActor (Port) async throws -> PedalTransport, otherEditor: @escaping () -> String? = { nil }, keptPedals: @escaping () -> String? = { nil }, keepPedals: @escaping (String) -> Void = { _ in },
                saveFile: @escaping (String, Data) throws -> Void = { _, _ in throw Problem("err.blocked") }, language: String = "en", keepLanguage: @escaping (String) -> Void = { _ in }) {
        self.ports = ports; self.open = open; self.otherEditor = otherEditor; self.keptPedals = keptPedals; self.keepPedals = keepPedals; self.saveFile = saveFile; self.language = language; self.keepLanguage = keepLanguage
    }
}

/// Everything on screen: the connection and, once there are presets, the editor that works on them.
@MainActor public final class Session: ObservableObject {
    struct Job: Equatable { var text: String, fraction: Double }
    enum Source: Equatable { case nothing, sample, file, pedal, lost }
    public enum Tab: String, CaseIterable {
        case sound, library, drums, looper, tuner, midi, controls, stage, general, manage
        /// The name in the language files.
        var key: String { switch self { case .sound: return "nav.sound"; case .library: return "lib.title"; case .controls: return "nav.feet"; case .manage: return "files.title"; default: return rawValue } }
    }
    /// A file the user is choosing.
    public enum Picking { case model, preset, restore, open }
    /// A capture or IR that is ready to go to the pedal.
    public struct Incoming { public var file: ModelFile; let slot: Int; var withoutCopy = false }
    public enum Closing { case free, busy, unsaved }

    @Published public private(set) var texts: Texts
    @Published public private(set) var editor: Editor?
    @Published private(set) var source = Source.nothing
    @Published private(set) var connecting: Job?
    @Published private(set) var choices: [Surroundings.Port] = []
    /// Unsaved work from before the connection broke.
    @Published private(set) var back: Editor.Version?
    @Published private var message: Message = { $0("idle") }
    @Published public var block = Block.amp
    /// The page on screen. Opening one can also open it on the pedal, so use `open`.
    @Published public private(set) var tab = Tab.sound
    @Published var query = ""
    @Published var patternQuery = ""
    @Published var modelQuery = ""
    @Published var bank = 0

    // Captures and IRs
    @Published public var libraryKind = Block.amp { didSet { if libraryKind != oldValue { librarySlot = 0; libraryQuery = ""; incoming = nil } } }
    @Published public var librarySlot = 0 { didSet { if librarySlot != oldValue { incoming = nil } } }
    @Published var libraryQuery = ""
    @Published public var incoming: Incoming?
    // Controls and MIDI
    @Published public var controller = 0
    @Published public var showsRemote = false { didSet { if showsRemote { attach() } else { remote.stopLearning() } } }
    @Published var linkTo = "next"
    @Published private(set) var remotes: [String] = []
    // Presets and files
    @Published var target = 1
    @Published public var backup: Backup? { didSet { isSure = false } }
    @Published public var isSure = false
    @Published private var opened: Backup?
    @Published var picking: Picking? { didSet { if let picking { pickedFor = picking } } }

    let tuner = TunerModel()
    /// The pedal that is being dragged over the board.
    public let hand = Hand()
    public let remote: Remote
    private var ear: (name: String, listener: AnyObject)?, port: Surroundings.Port?, pickedFor = Picking.preset, sureToLink = false
    private let around: Surroundings
    private var link: PedalLink?
    private var work: Task<Void, Never>?
    private var leaving = false, lastIndex = -1, heard = 0

    public init(_ around: Surroundings) {
        self.around = around; texts = Texts(around.language); remote = Remote(kept: around.keptLinks())
        remote.keep = around.keepLinks
        remote.onChange = { [weak self] in self?.objectWillChange.send() }
        remote.toggleTuner = { [weak self] in if let self { self.open(self.tab == .tuner ? .sound : .tuner) } }
        around.watchPorts { [weak self] in MainActor.assumeIsolated { self?.portsChanged() } }
        around.watchAir { [weak self] in MainActor.assumeIsolated { if let self, self.source == .pedal, self.port?.isWireless == true { self.lose { $0("lost.next", $0("lost.air")) } } } }
    }

    public var status: String { message(texts) }
    /// Dials and buttons work: there is something to edit, and nothing is going on.
    public var isReady: Bool { editor != nil && source != .lost && editor?.isLocked == false && connecting == nil }
    var job: Job? { connecting ?? editor?.job.map { Job(text: editor!.jobText(texts), fraction: $0.fraction) } }
    public var closing: Closing {
        if editor?.isLocked == true { return .busy }
        return source != .sample && (editor?.unsaved != nil || back != nil) ? .unsaved : .free
    }
    var found: [Int] {
        guard let e = editor else { return [] }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return Array(e.saved.indices.filter { $0 / 4 == bank }) }
        return e.saved.indices.filter { e.preset($0).name.lowercased().contains(q) || Preset.label($0).lowercased().hasPrefix(q) }
    }

    func setLanguage(_ l: String) { texts = Texts(l); around.keepLanguage(l) }

    public func open(_ t: Tab) {
        guard let e = editor, editor?.isLocked == false else { return }
        tab = t; patternQuery = ""; leaving = false; isSure = false
        if t != .midi { remote.stopLearning() }
        if source != .lost { e.player.show(page) }
        if t == .general, source == .pedal { Task { try? await e.pollGeneral() } }
        if t == .midi { attach(); if source == .pedal { Task { await e.readControllers() } } }
    }
    private var page: Player.Page? { switch tab { case .drums: return .drums; case .looper: return .looper; case .tuner: return .tuner; default: return nil } }

    /// Before the app stops: closes the tuner or another screen that this app opened on the pedal.
    public var hasOpenScreen: Bool { source == .pedal && editor?.player.page != nil }
    public func finish() async { await editor?.player.finish() }

    // MARK: Editing

    private func use(_ e: Editor, _ s: Source) {
        editor?.stop(); editor?.onChange = {}
        e.onChange = { [weak self, weak e] in if let self, let e { self.changed(e) } }
        let around = around
        e.writeBackup = { name, data in do { try around.saveFile(name, data) } catch let p as Surroundings.Problem { throw EditorError { $0(p.key) } } }
        e.keepVisibility = around.keepPedals
        e.player.onTuner = { [weak self, weak e] t in if let self, let e, self.editor === e { self.tuner.now = t } }
        // While playing live, reconnecting keeps the stage on screen.
        if tab != .stage { tab = .sound }
        tuner.now = nil; incoming = nil; backup = nil; sureToLink = false; target = (e.index + 1) % Preset.count; showsRemote = false
        remote.editor = e; if !remote.name.isEmpty { attach() }
        editor = e; source = s; query = ""; modelQuery = ""; lastIndex = -1; heard = e.messages; leaving = false; changed(e)
    }

    private func changed(_ e: Editor) {
        objectWillChange.send()
        if heard != e.messages { heard = e.messages; if source != .lost { message = e.message } }
        if lastIndex != e.index { lastIndex = e.index; bank = e.index / 4 }
        if !e.visible.contains(block) { block = e.visible.contains(.amp) ? .amp : e.visible.first ?? .amp }
    }

    /// Runs something that takes a while.
    func start(_ f: @escaping (Editor) async -> Void) { guard isReady, let e = editor else { return }; leaving = false; Task { await f(e) } }
    public func save() { start { await $0.save() } }
    public func undo() { start { await $0.undo() } }
    func choose(_ b: Block) { if block != b { modelQuery = "" }; block = b; if isReady { editor?.showOnPedal(b) } }
    func reveal(_ b: Block) { guard isReady, let e = editor else { return }; e.reveal(b); if e.visible.contains(b) { choose(b) } }
    func putBack() { guard let b = back else { return }; start { [weak self] e in if e.unsaved != nil && e.index != b.index { self?.message = { $0("dirty.now") }; return }; await e.putBack(b); if e.index == b.index, e.unsaved != nil { self?.back = nil } } }
    func forgetBack() { back = nil }

    public func openSample() {
        disconnect(); let e = Editor(saved: SampleData.presets(texts)); use(e, .sample); message = { $0("demo.open") }
    }

    /// Back to the first screen; with unsaved changes only at the second click.
    func leave() {
        if closing == .busy { return }
        if closing == .unsaved, !leaving { leaving = true; message = { $0("leave") }; return }
        disconnect(); editor?.stop(); editor?.onChange = {}; editor = nil; remote.editor = nil; opened = nil; source = .nothing; tab = .sound; choices = []; back = nil; leaving = false; message = { $0("idle") }
    }

    private func disconnect() {
        work?.cancel(); work = nil; connecting = nil
        if let l = link { let p = editor?.player; Task { await p?.finish(); await l.close() } }
        link = nil; port = nil
    }

    private func lose(_ m: @escaping Message) {
        if let u = editor?.unsaved { back = u }
        disconnect(); editor?.stop(); remote.editor = nil; remote.stopLearning(); source = .lost; message = m
    }

    // MARK: Files

    /// What is on screen when there is no pedal.
    var label: String { switch source { case .sample: return texts("demo.label"); case .file: return opened.map { texts("backup.of", $0.day(texts)) } ?? ""; default: return texts("state.lost") } }

    var pickTypes: [UTType] {
        guard picking == .model else { return [.json] }
        return [libraryKind == .cab ? .wav : UTType(filenameExtension: "nam") ?? .data, .json]
    }
    func picked(_ result: Result<URL, Error>) {
        do {
            let url = try result.get(), open = url.startAccessingSecurityScopedResource()
            defer { if open { url.stopAccessingSecurityScopedResource() } }
            if let n = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, n > 100_000_000 { message = { $0("trial.tooBig") }; return }
            take(try Data(contentsOf: url), named: url.lastPathComponent, for: pickedFor)
        } catch { message = { $0("file.unreadable") } }
    }
    /// A file that was chosen; nothing goes to the pedal yet, except a preset to listen to.
    public func take(_ data: Data, named name: String, for what: Picking) {
        do {
            switch what {
            case .model:
                guard let s = ModelSlots(libraryKind) else { return }
                let f = try ModelFile.read(data, named: name, for: s); var file = f.model
                if file.name.isEmpty { file.name = texts("model.own") }
                incoming = Incoming(file: file, slot: librarySlot); message = { $0("model.confirm") + (f.isStereo ? $0("wav.stereo") : "") }
            case .preset: start { [weak self] in if await $0.open(presetFile: data) { self?.open(.sound) } }
            case .restore: backup = try Backup(data); message = { $0("backup.ready") }
            case .open:
                let b = try Backup(data); disconnect(); back = nil; choices = []; use(b.editor(), .file); opened = b; message = { $0("backup.opened") }
            }
        } catch { message = describe(error) }
    }

    func savePreset() {
        guard isReady, let e = editor else { return }
        do { let f = try e.presetFile(); try around.saveFile(f.name, f.data); message = { $0("preset.exported") } }
        catch let p as Surroundings.Problem { message = { $0("file.failed", $0(p.key)) } } catch { let m = describe(error); message = { $0("file.failed", m($0)) } }
    }

    // MARK: Captures and IRs

    /// Shows the slot that the chosen pedal uses, to put something of your own there.
    func openLibrary(_ b: Block) { guard let e = editor else { return }; libraryKind = b; librarySlot = min(ModelSlots.count - 1, e.now.model(b)); libraryQuery = ""; open(.library) }
    func useSlot() { let b = libraryKind, i = librarySlot; start { e in if e.compared == nil { e.reveal(b) }; await e.setModel(b, i) } }
    public func loadModel() {
        guard let x = incoming else { return }
        start { [weak self] e in
            switch await e.load(x.file, slot: x.slot, withoutCopy: x.withoutCopy) {
            case .done: self?.incoming = nil
            case .noCopy: self?.incoming?.withoutCopy = true
            case .failed: break
            }
        }
    }

    // MARK: A controller on this device

    /// Finds the controllers and listens to the chosen one, also when it is plugged in later.
    func attach() {
        remotes = around.controllers(); let n = remote.name
        if n.isEmpty || !remotes.contains(n) { ear = nil } else if ear?.name != n {
            ear = nil; ear = around.listen(n) { [weak self] m in MainActor.assumeIsolated { self?.remote.hear(m) } }.map { (n, $0) }
        }
    }
    public func chooseRemote(_ n: String) { remote.choose(n); attach() }
    public func learn() {
        if remote.learning != nil { return remote.stopLearning() }
        if ear == nil { message = { $0("ctl.first") }; return }
        remote.learn(linkTo)
    }

    private func portsChanged() {
        if !remote.name.isEmpty || tab == .midi { attach() }
        guard source == .pedal, let port, !port.isWireless, let now = try? around.ports(), !now.contains(where: { $0.id == port.id }) else { return }
        lose { $0("lost.next", $0("lost.unplugged")) }
    }

    // MARK: Connecting

    public func connect() {
        guard connecting == nil else { return }
        // Presets that were stored in an opened backup are not on the pedal; that takes a second click.
        if editor?.isKeptHereOnly == true, !sureToLink { sureToLink = true; message = { $0("link.mine") }; return }
        if let v = around.otherEditor() { message = { $0("trial.other", v) }; return }
        do {
            let ports = try around.ports(), likely = ports.filter(\.isLikely)
            if likely.count == 1 { connect(to: likely[0]) }
            else if likely.isEmpty, let search = around.search { look(search, ports) }
            else if ports.isEmpty { choices = []; message = { $0("link.noDevice") } }
            else { choices = ports; message = { $0("link.which") } }
        } catch { fail(error) }
    }

    /// No pedal on a cable, so perhaps over Bluetooth. `others` are devices on a cable that do not look like the pedal.
    private func look(_ search: @escaping @MainActor () async throws -> [Surroundings.Port], _ others: [Surroundings.Port]) {
        choices = []; connecting = Job(text: texts("job.search"), fraction: 0)
        work = Task {
            do {
                let found = try await search()
                if Task.isCancelled { return }
                connecting = nil
                if found.count == 1 { connect(to: found[0]) }
                else if found.isEmpty && others.isEmpty { message = { $0("link.noDevice") } }
                else { choices = found + others; message = { $0("link.which") } }
            } catch { if !Task.isCancelled { connecting = nil; fail(error) } }
        }
    }

    /// Nothing was chosen.
    func dropChoices() { choices = [] }

    func connect(to port: Surroundings.Port) {
        guard connecting == nil else { return }
        if let v = around.otherEditor() { message = { $0("trial.other", v) }; return }
        disconnect(); choices = []
        connecting = Job(text: texts("job.link", port.name), fraction: 0)
        work = Task {
            do {
                let cable = try await around.open(port)
                try Task.checkCancellation()
                // Through the air an answer can take longer.
                let l = PedalLink(cable, timeout: port.isWireless ? 4 : 1.5); link = l; await l.open()
                let firmware = try await l.firmware()
                connecting = Job(text: texts("job.read"), fraction: 0)
                let read = try await l.presets { [weak self] f in Task { @MainActor [weak self] in if self?.connecting != nil { self?.connecting?.fraction = f * 0.9 } } }
                connecting = Job(text: texts("job.names"), fraction: 0.9)
                let names = try await l.modelNames(), general = try await l.general(), i = try await l.currentIndex(), now = try await l.sounding()
                try Task.checkCancellation()
                connecting = nil
                let e = Editor(saved: read, names: names, general: general, firmware: firmware, index: i, sounding: now, link: l, visibility: Visibility(kept: around.keptPedals())); self.port = port
                use(e, .pedal)
                let odd = read.filter { !$0.isKnownFormat }.count, known = e.canWrite
                message = { $0("read.done", read.count) + (odd > 0 ? " " + $0("read.odd", odd) : "") + (known ? "" : " " + $0("read.fw", firmware)) }
                await follow(l, e)
            } catch {
                if Task.isCancelled { return }
                // Presets that were on screen stay there, as does work that was not saved.
                disconnect(); if source == .pedal { source = .lost }
                fail(error)
            }
        }
    }

    private func fail(_ error: Error) {
        if let p = error as? Surroundings.Problem { message = { $0("trial.failed", $0(p.key, p.detail)) }; return }
        let m = describe(error)
        if case PedalError.otherDevice = error { message = m } else { message = { $0("trial.failed", m($0)) } }
    }

    /// Looks every second for changes made on the pedal itself. The colours of the lights are among the general settings, so those are also read now and then on the other pages.
    private func follow(_ l: PedalLink, _ e: Editor) async {
        var missed = 0, round = 0
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            if Task.isCancelled { return }
            if !e.isLocked, let v = around.otherEditor() { return lose { $0("trial.other", v) } }
            do { try await e.poll(); try await e.player.poll(); round += 1; if tab == .general || round % 5 == 0 { try await e.pollGeneral() }; missed = 0 } catch {
                if Task.isCancelled { return }
                missed += 1
                if missed == 3 { return lose { $0("lost.next", $0("lost.silent")) } }
            }
        }
    }
}
