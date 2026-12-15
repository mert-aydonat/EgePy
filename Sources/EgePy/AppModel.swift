import AppKit
import Combine
import UniformTypeIdentifiers

enum RunState {
    case starting      // backend launching
    case idle          // REPL prompt shown
    case running       // program or shell statement executing
    case waitingInput  // program is blocked in input()
    case paused        // debugger stopped at a line
    case stopped       // backend not running (repeated crash)

    var isBusy: Bool { self == .running || self == .waitingInput || self == .paused }
}

struct AppPaths {
    let web: URL
    let python: URL
    let backendScript: URL
    let caches: URL

    /// ~/Library/Application Support and ~/Library/Caches - or, for the
    /// first-launch test (EGEPY_STATE_ROOT), two empty folders under that root,
    /// so the app starts like for a new user without touching the real state.
    static var supportRoot: URL {
        if let root = ProcessInfo.processInfo.environment["EGEPY_STATE_ROOT"] {
            return URL(fileURLWithPath: root).appendingPathComponent("Application Support", isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static var cachesRoot: URL {
        if let root = ProcessInfo.processInfo.environment["EGEPY_STATE_ROOT"] {
            return URL(fileURLWithPath: root).appendingPathComponent("Caches", isDirectory: true)
        }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }

    static func current() -> AppPaths {
        let res = Bundle.main.resourceURL!
        let caches = cachesRoot.appendingPathComponent("EgePy", isDirectory: true)
        try? FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        return AppPaths(
            web: res.appendingPathComponent("Web", isDirectory: true),
            python: res.appendingPathComponent("python/bin/python3"),
            backendScript: res.appendingPathComponent("Backend/egepy_backend.py"),
            caches: caches
        )
    }
}

final class AppModel: ObservableObject {
    // MARK: Documents (tabs)
    @Published private(set) var documents: [EditorDocument] = []
    @Published private(set) var activeID: String? { didSet { documentChanged() } }
    /// Folder shown in the file navigator.
    @Published var folderURL: URL? { didSet { Session.folder = folderURL } }
    let tabHover = HoverState()

    var active: EditorDocument? { documents.first { $0.id == activeID } }
    var fileURL: URL? { active?.url }
    var isDirty: Bool { active?.isDirty ?? false }
    var displayName: String { active?.title ?? "Untitled" }
    /// Breakpoint lines of the active tab.
    var breakpoints: [Int] { active?.breakpoints ?? [] }

    @Published private(set) var state: RunState = .starting { didSet { onStateChange?() } }
    @Published private(set) var cursorLine = 1
    @Published private(set) var cursorColumn = 1
    @Published private(set) var pythonVersion = ""
    @Published private(set) var fontSize: CGFloat
    @Published private(set) var isDebugging = false
    /// Debug by Expressions: Step Into stops at every sub-expression.
    @Published private(set) var isExpressionDebugging = false
    // Panel visibility (View menu / toolbar), remembered across launches.
    // At least one of editor/Shell and of Call Stack/Variables stays visible.
    @Published var navigatorVisible = AppModel.flag("navigatorVisible", true) {
        didSet { UserDefaults.standard.set(navigatorVisible, forKey: "navigatorVisible") }
    }
    @Published var inspectorVisible = AppModel.flag("inspectorVisible", true) {
        didSet { UserDefaults.standard.set(inspectorVisible, forKey: "inspectorVisible") }
    }
    @Published var editorVisible = AppModel.flag("editorVisible", true) {
        didSet {
            UserDefaults.standard.set(editorVisible, forKey: "editorVisible")
            if !editorVisible && !shellVisible { shellVisible = true }
        }
    }
    @Published var shellVisible = AppModel.flag("shellVisible", true) {
        didSet {
            UserDefaults.standard.set(shellVisible, forKey: "shellVisible")
            if !shellVisible && !editorVisible { editorVisible = true }
        }
    }
    @Published var callStackVisible = AppModel.flag("callStackVisible", true) {
        didSet {
            UserDefaults.standard.set(callStackVisible, forKey: "callStackVisible")
            if !callStackVisible && !variablesVisible { variablesVisible = true }
        }
    }
    @Published var variablesVisible = AppModel.flag("variablesVisible", true) {
        didSet {
            UserDefaults.standard.set(variablesVisible, forKey: "variablesVisible")
            if !variablesVisible && !callStackVisible && !watchesVisible { callStackVisible = true }
        }
    }
    /// Lab tests panel (next to the Shell).
    @Published var testsVisible = AppModel.flag("testsVisible", false) {
        didSet { UserDefaults.standard.set(testsVisible, forKey: "testsVisible") }
    }
    /// Tests of the active file (nil: untitled / no file).
    @Published private(set) var labTests: LabTestsController?
    @Published var watchesVisible = AppModel.flag("watchesVisible", true) {
        didSet {
            UserDefaults.standard.set(watchesVisible, forKey: "watchesVisible")
            if !watchesVisible && !callStackVisible && !variablesVisible { variablesVisible = true }
        }
    }
    /// Watch expressions (Watches panel), remembered across launches.
    @Published private(set) var watchExpressions: [String] = AppModel.storedWatches() {
        didSet { watchesChanged() }
    }
    /// "Spaces: 4" / "Tab Size: 4" from Monaco's indentation detection.
    @Published private(set) var indentText = "Spaces: 4"

    private static func flag(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    var onDocumentChange: (() -> Void)?
    var onStateChange: (() -> Void)?
    /// Opens Tools > Manage Packages with a package name filled in.
    var onShowPackages: ((String) -> Void)?
    /// Last error explanation shown in the Shell (SelfTest).
    private(set) var lastExplanation: [String: Any]?
    /// Observer for backend protocol messages (used by SelfTest).
    var onBackendMessage: ((String) -> Void)?
    weak var window: NSWindow?
    weak var layout: LayoutController?

    let paths = AppPaths.current()
    let editor: EditorController
    let shell: ShellController
    let debug = DebugState()
    let variables = VariablesController()
    let watches = VariablesController(watchList: true)
    let packages: PackageManager
    let language: LanguageService
    let backups = BackupStore()
    /// A "changed on disk" / "no longer on disk" question is showing (DiskSync.swift).
    var diskPromptOpen = false
    /// How many such questions were asked (self-test: no question without a reason).
    var diskPromptCount = 0
    private var appActiveObserver: NSObjectProtocol?
    let assist = AssistSettings.shared
    private var assistObserver: AnyCancellable?

    private var resumeGeneration = 0
    private var labControllers: [String: LabTestsController] = [:]

    /// What a normal Run printed and was given, for "Save Last Run as Test".
    struct RunRecord {
        let url: URL
        var inputs: [String] = []
        var output = ""
        /// The same output without the input() prompts.
        var outputWithoutPrompts = ""
        var hadError = false
    }
    private var recording: RunRecord?
    private(set) var lastRun: RunRecord?
    private var docObservers: [String: AnyCancellable] = [:]
    private var backupTimer: Timer?
    /// The untitled tab being run, and the file it is run from.
    private var runningUntitled: (id: String, path: String)?
    private var runFolder: URL?

    private var backend: BackendProcess?
    private var backendStartedAt = Date()
    private var quickCrashes = 0
    private var showBannerOnHello = true
    private var pumpTimer: Timer?
    private var settingsObserver: NSObjectProtocol?
    private var activationTimer: Timer?

    private enum Keys {
        static let fontSize = "fontSize"
        static let breakpoints = "breakpointsByFile"
        static let conditions = "breakpointConditionsByFile"
        static let watches = "watchExpressions"
    }

    init() {
        let stored = UserDefaults.standard.double(forKey: Keys.fontSize)
        let size = CGFloat(stored >= 9 && stored <= 32 ? stored : 13)
        fontSize = size
        editor = EditorController(webRoot: paths.web, fontSize: size)
        packages = PackageManager(python: paths.python, resources: Bundle.main.resourceURL!)
        language = LanguageService(python: paths.python, resources: Bundle.main.resourceURL!)
        shell = ShellController(fontSize: size)

        editor.onDirtyChange = { [weak self] id, dirty in self?.document(id)?.isDirty = dirty }
        editor.onCursorChange = { [weak self] line, col in
            self?.cursorLine = line
            self?.cursorColumn = col
        }
        editor.onBreakpointsChange = { [weak self] id, lines, conds in self?.breakpointsChanged(id, lines, conds) }
        editor.onEditCondition = { [weak self] id, line, cond, exists in
            self?.editBreakpointCondition(docID: id, line: line, current: cond, exists: exists)
        }
        editor.onCommand = { [weak self] name, body in
            switch name {
            case "runToCursor": self?.runToCursor(line: body["line"] as? Int)
            case "addWatch": self?.addWatch(body["text"] as? String ?? "")
            default: break
            }
        }
        editor.onOpenLocation = { [weak self] path, line in self?.openLocation(path: path, line: line) }
        editor.onLanguageRequest = { [weak self] id, method, params in
            guard let self else { return }
            var params = params
            params["path"] = self.languagePath(docID: params["docId"] as? String)
            params.removeValue(forKey: "docId")
            self.language.request(method, params) { [weak self] result in
                self?.editor.respondToLanguageRequest(id, result: result)
            }
        }
        packages.onPackagesChanged = { [weak self] removed in
            self?.language.restart()          // new/removed packages for completion
            guard let self, removed else { return }
            // Above any pending input() line: a waiting program keeps its input.
            self.shell.appendInfoLine("Packages changed. If the Shell already imported them, press Stop to restart it.",
                                      keepInput: true)
        }
        editor.onIndentChange = { [weak self] spaces, size in
            self?.indentText = spaces ? "Spaces: \(size)" : "Tab Size: \(size)"
        }
        variables.onRequestChildren = { [weak self] ref, start, count in
            self?.backend?.send(["cmd": "children", "ref": ref, "start": start, "count": count])
        }
        variables.setFontSize(size)
        watches.onRequestChildren = variables.onRequestChildren
        watches.onEditWatch = { [weak self] index, text in self?.editWatch(index, text) }
        watches.onRemoveWatches = { [weak self] rows in self?.removeWatches(rows) }
        watches.setFontSize(size)
        watches.showWatches(watchExpressions, items: nil)
        shell.onSubmit = { [weak self] text, mode in self?.shellSubmitted(text, mode: mode) }
        shell.onOpenLocation = { [weak self] path, line in self?.openLocation(path: path, line: line) }
        shell.isLinkable = { [weak self] path in self?.isUserFile(path) ?? false }
        shell.onAction = { [weak self] action, arg in
            if action == "packages" { self?.onShowPackages?(arg) }
        }
        shell.onInterrupt = { [weak self] in self?.interrupt() }
        shell.onEOF = { [weak self] in
            self?.backend?.send(["cmd": "eof"])
            self?.state = .running
        }

        // Settings window edits apply live.
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let lines = AppSettings.shellMaxLines
            if self.shell.maxLines != lines { self.shell.maxLines = lines }
        }

        // Learning / Pro mode switches apply at once (nothing restarts).
        assistObserver = assist.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.applyAssistance() }
        }
        applyAssistance()

        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.pump() }
        RunLoop.main.add(timer, forMode: .common)
        pumpTimer = timer
    }

    func launch() {
        FileLimits.raise()                               // one descriptor per file tab (DiskSync.swift)
        folderURL = Session.folder
        let session = Session.restore()
        for url in session.files { open(url, activate: false) }
        if let a = session.active, let doc = document(url: a) {
            activate(doc.id)
        } else if let first = documents.first {
            activate(first.id)
        } else {
            newTab()
        }
        startBackend(run: nil)
        language.start()
        // Back from another app (an editor, Terminal, Finder): the files may have changed.
        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.checkAllDocumentsOnDisk() }
        }
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.backupDirtyDocuments() }
        RunLoop.main.add(timer, forMode: .common)
        backupTimer = timer
        offerCrashRestoreIfNeeded()
    }

    func shutdown() {
        language.stop()
        pumpTimer?.invalidate()
        backupTimer?.invalidate()
        backend?.terminate()
        backend = nil
        // A normal quit: the user already decided about unsaved changes.
        backups.removeAll()
        if SelfTest.isActive { try? FileManager.default.removeItem(at: backups.folder) }
    }

    // MARK: - Documents

    func document(_ id: String?) -> EditorDocument? {
        guard let id else { return nil }
        return documents.first { $0.id == id }
    }

    /// The tab of a file; paths are compared with symlinks resolved (the
    /// backend reports imported modules by their resolved path, like python3).
    func document(url: URL) -> EditorDocument? {
        let p = url.standardizedFileURL.path
        if let exact = documents.first(where: { $0.url?.standardizedFileURL.path == p }) { return exact }
        let resolved = url.resolvingSymlinksInPath().path
        return documents.first { $0.url?.resolvingSymlinksInPath().path == resolved }
    }

    func documentChanged() {
        objectWillChange.send()
        refreshLabTests()
        onDocumentChange?()
        Session.save(files: documents.compactMap(\.url), active: active?.url)
    }

    private func add(_ doc: EditorDocument, text: String, dirty: Bool = false, after: EditorDocument? = nil) {
        editor.openDocument(id: doc.id, text: text, path: doc.url?.path, breakpoints: doc.breakpoints,
                            conditions: doc.conditions, readOnly: doc.isReadOnly, dirty: dirty)
        if let after, let i = documents.firstIndex(of: after) {
            documents.insert(doc, at: i + 1)
        } else {
            documents.append(doc)
        }
        doc.isDirty = dirty
        docObservers[doc.id] = doc.objectWillChange.sink { [weak self, weak doc] _ in
            DispatchQueue.main.async {
                guard let self, let doc else { return }
                if doc.id == self.activeID { self.documentChanged() }
            }
        }
    }

    func activate(_ id: String) {
        guard let doc = document(id) else { return }
        editor.activate(id: id)
        if activeID != id { activeID = id }
        scheduleDiskCheck(doc, delay: 0)                 // shown again: is it still what is on disk?
    }

    /// ⌘T / ⌘N: a new untitled tab.
    @discardableResult
    func newTab(text: String = "", dirty: Bool = false) -> EditorDocument {
        let n = (documents.filter { $0.url == nil }.map(\.untitledNumber).max() ?? 0) + 1
        let doc = EditorDocument(url: nil, untitledNumber: n)
        add(doc, text: text, dirty: dirty, after: active)
        activate(doc.id)
        return doc
    }

    func newFile() { newTab() }

    /// Opens a file in a tab (or switches to it). A clean, empty untitled
    /// tab is replaced instead of piling up.
    @discardableResult
    func open(_ url: URL, line: Int? = nil, activate shouldActivate: Bool = true) -> EditorDocument? {
        if let existing = document(url: url) {
            if shouldActivate { activate(existing.id) }
            if let line { editor.reveal(line: line) }
            return existing
        }
        let text: String
        let state: DiskState?
        if let (data, s) = DiskFile.read(url) {          // text and its disk state read together
            text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            state = s
        } else {
            do {
                let data = try Data(contentsOf: url)         // not a regular file: the error, as before
                text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                state = nil
            } catch {
                showError("Could not open “\(url.lastPathComponent)”", error)
                return nil
            }
        }
        let replace = active.flatMap { $0.url == nil && !$0.isDirty && $0.backedUpVersion == nil ? $0 : nil }
        let doc = EditorDocument(url: url, readOnly: EditorDocument.isLibraryFile(url))
        doc.breakpoints = storedBreakpoints(for: url)
        doc.conditions = storedConditions(for: url)
        add(doc, text: text, after: active)
        trackDisk(doc, state: state)
        if shouldActivate { activate(doc.id) }
        if let replace, replace.id != doc.id, shouldActivate { closeImmediately(replace) }
        if let line { editor.reveal(line: line) }
        if !SelfTest.isActive && !doc.isReadOnly { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
        documentChanged()
        return doc
    }

    /// Kept for callers/tests that "load" a file: opens it in a tab.
    func load(_ url: URL) { open(url) }

    func openWithPanel() {
        Task { @MainActor in
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.pythonScript, .plainText]
            panel.allowsMultipleSelection = true
            if let dir = fileURL?.deletingLastPathComponent() ?? folderURL { panel.directoryURL = dir }
            guard let window else { return }
            if await panel.beginSheetModal(for: window) == .OK {
                for url in panel.urls { open(url) }
            }
        }
    }

    func openFolderWithPanel() {
        Task { @MainActor in
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.prompt = "Open Folder"
            if let dir = folderURL ?? fileURL?.deletingLastPathComponent() { panel.directoryURL = dir }
            guard let window else { return }
            if await panel.beginSheetModal(for: window) == .OK, let url = panel.url { openFolder(url) }
        }
    }

    func openFolder(_ url: URL) {
        folderURL = url
        navigatorVisible = true
    }

    /// Navigator "New Python File…": asks for a name in that folder.
    func newFile(in folder: URL) {
        Task { @MainActor in
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pythonScript]
            panel.nameFieldStringValue = "untitled.py"
            panel.directoryURL = folder
            guard let window, await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return }
            guard write("", to: url) else { return }
            open(url)
        }
    }

    /// ⌘W: closes the active tab (asks about unsaved changes).
    func closeActiveTab() {
        guard let id = activeID else { return }
        Task { @MainActor in _ = await close(id) }
    }

    @MainActor
    func close(_ id: String) async -> Bool {
        guard let doc = document(id) else { return true }
        if doc.isDirty {
            activate(id)
            guard await confirmDiscardChanges(doc) else { return false }
        }
        closeImmediately(doc)
        return true
    }

    func closeOthers(_ id: String) {
        Task { @MainActor in
            for doc in documents where doc.id != id {
                guard await close(doc.id) else { return }
            }
        }
    }

    private func closeImmediately(_ doc: EditorDocument) {
        guard let i = documents.firstIndex(of: doc) else { return }
        let wasActive = doc.id == activeID
        stopTrackingDisk(doc)                           // closing never writes the file
        editor.closeDocument(id: doc.id)
        documents.remove(at: i)
        docObservers[doc.id] = nil
        backups.remove(id: doc.id)
        if documents.isEmpty {
            newTab()
        } else if wasActive {
            activate(documents[min(i, documents.count - 1)].id)
        }
        documentChanged()
    }

    /// ⌃Tab / ⌃⇧Tab.
    func selectTab(offset: Int) {
        guard documents.count > 1, let i = documents.firstIndex(where: { $0.id == activeID }) else { return }
        let next = (i + offset + documents.count) % documents.count
        activate(documents[next].id)
    }

    // MARK: - Saving

    func save() { Task { @MainActor in _ = await saveDocument() } }
    func saveAs() { Task { @MainActor in _ = await saveDocument(forceNewLocation: true) } }
    func saveAll() { Task { @MainActor in _ = await saveAllDirty(includeUntitled: true) } }

    /// Save: a file tab is written only when the file on disk is still the
    /// one the tab was loaded from (or the user decided); a clean tab is never
    /// written over a newer file (it is reloaded). Untitled / Save As: a new place.
    @MainActor
    func saveDocument(_ target: EditorDocument? = nil, forceNewLocation: Bool = false) async -> Bool {
        guard let doc = target ?? active, !doc.isReadOnly || forceNewLocation else { return false }
        if doc.url != nil && !forceNewLocation {
            let outcome = await syncWithDisk(doc, .save)
            if outcome == .cancelled { return false }
            if outcome == .ok && !doc.isDirty { return true }
            guard documents.contains(doc), doc.url != nil else { return false }
            return await writeDocument(doc)
        }
        guard let snap = await editor.snapshot(id: doc.id) else { return false }
        var url = doc.url
        if let chosen = SelfTest.saveAsURL {
            url = chosen
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pythonScript]
            panel.nameFieldStringValue = doc.url?.lastPathComponent ?? "\(doc.title.lowercased().replacingOccurrences(of: " ", with: "_")).py"
            if let dir = doc.url?.deletingLastPathComponent() ?? folderURL { panel.directoryURL = dir }
            guard let window else { return false }
            guard await panel.beginSheetModal(for: window) == .OK, let chosen = panel.url else { return false }
            url = chosen
        }
        guard let url else { return false }
        let state: DiskState
        switch DiskFile.replace(url, with: Data(snap.text.utf8), stillExpected: { true }) {   // the panel asked about replacing
        case .written(let s): state = s
        case .failed(let error): showError("Could not save “\(url.lastPathComponent)”", error); return false
        case .changedMeanwhile: return false
        }
        editor.markSaved(id: doc.id, version: snap.version)
        if doc.url != url {
            doc.url = url
            doc.isReadOnly = false
            editor.setPath(id: doc.id, path: url.path)
            storeBreakpoints(doc.breakpoints, doc.conditions, for: url)
            if !SelfTest.isActive { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
        }
        doc.isDirty = false
        trackDisk(doc, state: state)
        backups.remove(id: doc.id)
        doc.backedUpVersion = nil
        documentChanged()
        return true
    }

    /// Save All (⌥⌘S); with `under`, only .py files in that folder tree —
    /// before Run/Debug that saves the modules the program can import, so
    /// they run with what is in the editor, without touching unrelated tabs.
    @MainActor
    func saveAllDirty(includeUntitled: Bool = false, under folder: URL? = nil) async -> Bool {
        let root = folder?.standardizedFileURL.path
        for doc in documents where doc.isDirty && !doc.isReadOnly && (doc.url != nil || includeUntitled) {
            if let root {
                guard let p = doc.url?.standardizedFileURL.path, p.hasSuffix(".py"), p.hasPrefix(root + "/") else { continue }
            }
            guard await saveDocument(doc) else { return false }
        }
        return true
    }

    @discardableResult
    private func write(_ text: String, to url: URL) -> Bool {
        do {
            try text.data(using: .utf8)!.write(to: url, options: .atomic)
            return true
        } catch {
            showError("Could not save “\(url.lastPathComponent)”", error)
            return false
        }
    }

    /// Save / Don't Save / Cancel for one document. False when cancelled.
    @MainActor
    func confirmDiscardChanges(_ target: EditorDocument? = nil) async -> Bool {
        guard let doc = target ?? active, doc.isDirty else { return true }
        if let answer = SelfTest.autoAnswer {               // tests never block on a sheet
            switch answer {
            case .save: return await saveDocument(doc)
            case .discard: return true
            case .cancel: return false
            }
        }
        let alert = NSAlert()
        alert.messageText = "Do you want to save the changes made to “\(doc.title)”?"
        alert.informativeText = "Your changes will be lost if you don’t save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let dontSave = alert.addButton(withTitle: "Don’t Save")
        dontSave.hasDestructiveAction = true
        let response: NSApplication.ModalResponse
        if let window {
            response = await alert.beginSheetModal(for: window)
        } else {
            response = alert.runModal()
        }
        switch response {
        case .alertFirstButtonReturn: return await saveDocument(doc)
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    /// Quit: asks about each unsaved tab. False when the user cancels.
    @MainActor
    func confirmQuit() async -> Bool {
        for doc in documents where doc.isDirty {
            activate(doc.id)
            guard await confirmDiscardChanges(doc) else { return false }
        }
        return true
    }

    var hasUnsavedChanges: Bool { documents.contains { $0.isDirty } }

    // MARK: - Backups / crash restore

    private func backupDirtyDocuments() {
        for doc in documents {
            if doc.isDirty {
                Task { @MainActor in
                    guard let snap = await editor.snapshot(id: doc.id), snap.version != doc.backedUpVersion else { return }
                    backups.write(.init(id: doc.id, path: doc.url?.path, title: doc.title, text: snap.text, savedAt: Date(),
                                diskSHA: doc.disk?.sha256))
                    doc.backedUpVersion = snap.version
                }
            } else if doc.backedUpVersion != nil {
                backups.remove(id: doc.id)
                doc.backedUpVersion = nil
            }
        }
    }

    /// Writes backups right away (SelfTest; also used before risky actions).
    @MainActor
    func backupNow() async {
        for doc in documents where doc.isDirty {
            guard let snap = await editor.snapshot(id: doc.id) else { continue }
            backups.write(.init(id: doc.id, path: doc.url?.path, title: doc.title, text: snap.text, savedAt: Date(),
                                diskSHA: doc.disk?.sha256))
            doc.backedUpVersion = snap.version
        }
    }

    private func offerCrashRestoreIfNeeded() {
        let entries = backups.pending()
        guard !entries.isEmpty else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            let restore: Bool
            if let answer = SelfTest.restoreAnswer {
                restore = answer
            } else {
                let alert = NSAlert()
                alert.messageText = "EgePy didn’t quit normally."
                alert.informativeText = "Unsaved changes in \(entries.count == 1 ? "1 document" : "\(entries.count) documents") "
                    + "can be restored: " + entries.map(\.title).joined(separator: ", ") + "."
                alert.addButton(withTitle: "Restore")
                let discard = alert.addButton(withTitle: "Discard")
                discard.hasDestructiveAction = true
                if let window {
                    restore = await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
                } else {
                    restore = alert.runModal() == .alertFirstButtonReturn
                }
            }
            backups.removeAll()
            guard restore else { return }
            for entry in entries { restoreBackup(entry) }
            await backupNow()
        }
    }

    private func restoreBackup(_ entry: BackupStore.Entry) {
        if let path = entry.path {
            let url = URL(fileURLWithPath: path)
            if let open = document(url: url) { closeImmediately(open) }
            let doc = EditorDocument(url: url, readOnly: false)
            doc.breakpoints = storedBreakpoints(for: url)
            doc.conditions = storedConditions(for: url)
            add(doc, text: entry.text, dirty: true, after: active)
            trackDisk(doc, state: restoredDiskState(url: url, backedUpSHA: entry.diskSHA))
            activate(doc.id)
        } else {
            let doc = newTab(text: entry.text, dirty: true)
            doc.backedUpVersion = nil
        }
        // A clean, empty untitled tab from the launch is no longer needed.
        if let blank = documents.first(where: { $0.url == nil && !$0.isDirty }), documents.count > 1 {
            closeImmediately(blank)
        }
        documentChanged()
    }

    // MARK: - Paths

    /// Where an untitled tab is written to when it is run.
    private func untitledRunURL(_ doc: EditorDocument) -> URL {
        paths.caches.appendingPathComponent("untitled", isDirectory: true)
            .appendingPathComponent("\(doc.title.replacingOccurrences(of: " ", with: "_")).py")
    }

    /// Path jedi resolves imports against for a tab.
    private func languagePath(docID: String?) -> String {
        guard let doc = document(docID) ?? active else {
            return paths.caches.appendingPathComponent("untitled/Untitled.py").path
        }
        return doc.url?.path ?? untitledRunURL(doc).path
    }

    /// The tab that shows a file (an untitled tab while it runs from caches).
    private func document(forPath path: String) -> EditorDocument? {
        if let r = runningUntitled, r.path == path { return document(r.id) }
        return document(url: URL(fileURLWithPath: path))
    }

    /// Traceback lines of the user's own files are clickable.
    func isUserFile(_ path: String) -> Bool {
        if document(forPath: path) != nil { return true }
        guard path.hasSuffix(".py"), !path.contains("/site-packages/"),
              FileManager.default.fileExists(atPath: path) else { return false }
        let roots = [runFolder, folderURL].compactMap { $0?.standardizedFileURL.path }
        return roots.contains { path.hasPrefix($0 + "/") }
    }

    // MARK: - Backend lifecycle

    private func startBackend(run: URL?, workingDirectory: URL? = nil, debug: Bool = false,
                              breakpoints: [String: [Any]] = [:], roots: [String] = [],
                              runTo: (path: String, line: Int)? = nil, expressions: Bool = false) {
        backend?.terminate()
        backend = nil
        guard FileManager.default.isExecutableFile(atPath: paths.python.path) else {
            shell.appendInfoLine("Embedded Python not found at \(paths.python.path)", style: .stderr)
            state = .stopped
            return
        }
        let cwd = workingDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        let b = BackendProcess(python: paths.python, script: paths.backendScript, runPath: run,
                               workingDirectory: cwd, debug: debug, breakpoints: breakpoints, roots: roots,
                               runTo: runTo, watches: watchExpressions, expressions: expressions)
        do {
            try b.start()
        } catch {
            shell.appendInfoLine("Could not start Python: \(error.localizedDescription)", style: .stderr)
            state = .stopped
            return
        }
        backend = b
        backendStartedAt = Date()
        state = run == nil ? .starting : .running
        if run != nil { allowProgramWindowsToFront(pid: b.pid) }
    }

    private func pump() {
        guard let b = backend else { return }
        let events = b.queue.take(budget: 160_000)
        guard !events.isEmpty else { return }
        shell.batch {
            for event in events {
                handle(event)
                if backend !== b { break }   // restarted while handling
            }
        }
    }

    private func handle(_ event: BackendEvent) {
        switch event {
        case .output(let kind, let text):
            shell.appendOutput(text, kind: kind)
            if kind == .stdout, recording != nil {
                recording?.output += text
                recording?.outputWithoutPrompts += text
            }
        case .message(let msg):
            switch msg["t"] as? String {
            case "hello":
                pythonVersion = msg["version"] as? String ?? ""
                if showBannerOnHello && backend?.runPath == nil {
                    shell.appendInfoLine("Python \(pythonVersion) (embedded)")
                }
                showBannerOnHello = false
                quickCrashes = 0
            case "prompt" where msg["paused"] as? Bool == true:
                // The debugger is stopped: Shell input runs in the selected frame.
                if state != .paused { state = .paused }
                shell.showPrompt("(paused) " + (msg["p"] as? String ?? ">>> "), provisional: true)
            case "prompt":
                state = .idle
                shell.showPrompt(msg["p"] as? String ?? ">>> ")
                // Thonny-like: the Variables panel shows the program's globals.
                if !isDebugging { backend?.send(["cmd": "globals"]) }
            case "explain":
                lastExplanation = msg
                recording?.hadError = true
                if assist.isOn(.explanations) { shell.appendExplanation(msg) }
            case "stopped":
                debuggerStopped(msg)
            case "resumed":
                debuggerResumed()
            case "run_end":
                if isDebugging { endDebugSession() }
                // sys.exit(3) prints nothing (like Python); EgePy says the code.
                if msg["by"] as? String == "exit", let code = msg["exit"] as? Int, code != 0 {
                    shell.appendMetaNote("Exit code \(code)")
                }
                if let r = recording { lastRun = r; recording = nil }
            case "scopes":
                variables.show(scopes: msg["scopes"] as? [[String: Any]] ?? [])
                if let items = msg["watches"] as? [[String: Any]] { watches.showWatches(watchExpressions, items: items) }
            case "watches":
                watches.showWatches(watchExpressions, items: msg["items"] as? [[String: Any]] ?? [])
            case "children":
                // Refs are unique per stop across both panels; each ignores the other's.
                for c in [variables, watches] {
                    c.receive(ref: msg["ref"] as? Int ?? 0, start: msg["start"] as? Int ?? 0,
                              total: msg["total"] as? Int ?? 0, items: msg["items"] as? [[String: Any]] ?? [])
                }
            case "input_request":
                state = .waitingInput
                if let prompt = msg["prompt"] as? String, !prompt.isEmpty,
                   recording?.outputWithoutPrompts.hasSuffix(prompt) == true {
                    recording?.outputWithoutPrompts.removeLast(prompt.count)
                }
                shell.beginStdinInput()
                window?.makeFirstResponder(shell.textView)
                shell.moveCaretToEnd()
                shell.scrollToBottom()
            default:
                break
            }
            if let t = msg["t"] as? String {
                onBackendMessage?(t == "prompt" && msg["paused"] as? Bool == true ? "paused_prompt" : t)
            }
        case .terminated(let status, let signaled):
            backendTerminated(status: status, signaled: signaled)
        }
    }

    private func backendTerminated(status: Int32, signaled: Bool) {
        backend = nil
        recording = nil
        endDebugSession()
        let quick = Date().timeIntervalSince(backendStartedAt) < 2
        if signaled {
            let name = String(cString: strsignal(status))
            shell.appendInfoLine("Python process was killed by signal \(status) (\(name)).", style: .stderr)
        } else if status != 0 {
            shell.appendInfoLine("Python process exited with code \(status).", style: .stderr)
        } else {
            shell.appendInfoLine("Python process exited.")
        }
        quickCrashes = quick && (signaled || status != 0) ? quickCrashes + 1 : 0
        if quickCrashes >= 3 {
            shell.appendInfoLine("The backend keeps crashing at startup; press Stop to try again.", style: .stderr)
            state = .stopped
            return
        }
        showBannerOnHello = true
        startBackend(run: nil)
    }

    // MARK: - Run / Stop

    func run() { start(debug: false) }

    /// Self-test: receives the Terminal command instead of a Terminal window.
    var terminalCommandForTest: ((String) -> Void)?

    /// Run in Terminal (⌃⌘R): saves first (an untitled tab gets a name),
    /// then runs the file in a new Terminal window with EgePy's Python.
    func runInTerminal() {
        Task { @MainActor in
            guard let doc = active else { return }
            if doc.url == nil {
                guard await saveDocument(doc), doc.url != nil else { return }
            }
            guard await prepareToRun(doc) else { return }
            if doc.isDirty { guard await saveDocument(doc) else { return } }
            guard let url = doc.url else { return }
            let command = TerminalRunner.command(python: paths.python, userBase: PackageManager.prefix, file: url)
            if let hook = terminalCommandForTest { hook(command); return }
            explainTerminalPermissionOnce()
            TerminalRunner.open(command) { [weak self] outcome in
                guard let self else { return }
                switch outcome {
                case .opened:
                    break
                case .openedWithoutPermission(let detail):
                    let alert = NSAlert()
                    alert.messageText = "Terminal opened without Automation permission"
                    alert.informativeText = """
                        macOS did not let EgePy control Terminal, so the program was started from a small                         .command file instead. It runs the same way, but that window's shell ends with the                         program (no ↑ to run it again).

                        To allow it: System Settings → Privacy & Security → Automation → EgePy → Terminal.

                        (\(detail.isEmpty ? "no details" : detail))
                        """
                    if let window = self.window { alert.beginSheetModal(for: window) } else { alert.runModal() }
                case .failed(let detail):
                    let alert = NSAlert()
                    alert.messageText = "Could not open Terminal"
                    alert.informativeText = detail
                    if let window = self.window { alert.beginSheetModal(for: window) } else { alert.runModal() }
                }
            }
        }
    }

    /// Before the first Run in Terminal: macOS will ask whether EgePy may
    /// control Terminal - say what that is and why, once.
    private func explainTerminalPermissionOnce() {
        let key = "terminalPermissionExplained"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let alert = NSAlert()
        alert.messageText = "Run in Terminal"
        alert.informativeText = """
            EgePy opens a new Terminal window and types the command that runs your file with EgePy's             Python - you see the command, and ↑ runs it again.

            The first time, macOS asks whether “EgePy” may control “Terminal”. Click OK (Allow).             If you don't, EgePy still opens Terminal another way, and you can change your answer later             in System Settings → Privacy & Security → Automation.
            """
        alert.runModal()
    }

    /// Debug: runs to the first breakpoint, or pauses on the first line when
    /// there are none.
    func debugRun() { start(debug: true) }

    /// Thonny-style: F7 walks through every sub-expression, showing values.
    func debugByExpressions() {
        guard assist.isOn(.expressionDebug) else { NSSound.beep(); return }
        start(debug: true, expressions: true)
    }

    /// The menu item stays while an expression session runs, even if the mode
    /// changed meanwhile: the change applies when the session ends.
    var showsDebugByExpressions: Bool { assist.isOn(.expressionDebug) || isExpressionDebugging }

    private func applyAssistance() {
        editor.setAssistance([
            "completion": assist.isOn(.completion), "hover": assist.isOn(.hover),
            "signature": assist.isOn(.signature), "definition": assist.isOn(.definition),
            "lint": assist.isOn(.lint), "autoClose": assist.autoCloseBrackets,
        ])
        objectWillChange.send()
    }

    private func start(debug: Bool, runToLine: Int? = nil, expressions: Bool = false) {
        Task { @MainActor in
            guard let doc = active else { return }
            if doc.url != nil {
                guard await prepareToRun(doc) else { return }   // what runs is what the tabs show
            }
            guard let snap = await editor.snapshot(id: doc.id) else { return }
            let target: URL
            var cwd: URL
            if let url = doc.url {
                if doc.isDirty {                       // not a .py file, or read-only edge cases
                    if doc.isReadOnly {
                        guard write(snap.text, to: url) else { return }
                        editor.markSaved(id: doc.id, version: snap.version)
                    } else {
                        guard await writeDocument(doc) else { return }
                    }
                }
                target = url
                cwd = url.deletingLastPathComponent()
                runningUntitled = nil
            } else {
                target = untitledRunURL(doc)
                try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard write(snap.text, to: target) else { return }
                cwd = FileManager.default.homeDirectoryForCurrentUser
                runningUntitled = (doc.id, target.path)
            }
            if !FileManager.default.fileExists(atPath: cwd.path) { cwd = FileManager.default.homeDirectoryForCurrentUser }
            runFolder = target.deletingLastPathComponent()
            showBannerOnHello = false
            backend?.terminate()
            backend = nil
            endDebugSession()
            if AppSettings.clearShellOnRun { shell.clear() }
            shell.announceRun(doc.url == nil ? "<\(doc.title.lowercased())>" : target.lastPathComponent, debug: debug)
            if debug { beginDebugSession(); isExpressionDebugging = expressions }
            recording = !debug && doc.url != nil ? RunRecord(url: target) : nil
            watches.markStale()
            var roots: [String] = []
            if let folder = folderURL?.standardizedFileURL.path, target.standardizedFileURL.path.hasPrefix(folder + "/") {
                roots.append(folder)
            }
            startBackend(run: target, workingDirectory: cwd, debug: debug, breakpoints: breakpointMap(), roots: roots,
                         runTo: runToLine.map { (target.path, $0) }, expressions: expressions)
        }
    }

    /// Breakpoints of every open tab, by the path the program runs them from:
    /// a line, or {line, cond} for a conditional breakpoint.
    private func breakpointMap() -> [String: [Any]] {
        var map: [String: [Any]] = [:]
        for doc in documents where !doc.breakpoints.isEmpty {
            let entries: [Any] = doc.breakpoints.map { line in
                if let cond = doc.conditions[line] { return ["line": line, "cond": cond] as [String: Any] }
                return line
            }
            if let path = runPath(of: doc) { map[path] = entries }
        }
        return map
    }

    /// The path a document is run/debugged from (untitled tabs: a cache file).
    private func runPath(of doc: EditorDocument) -> String? {
        if let url = doc.url { return url.path }
        if let r = runningUntitled, r.id == doc.id { return r.path }
        return nil
    }

    /// Stop the program (or restart an idle backend), Thonny's "Stop/Restart".
    func stop() {
        recording = nil
        let wasBusy = state.isBusy
        backend?.terminate()
        backend = nil
        endDebugSession()
        shell.appendInfoLine(wasBusy ? "Stopped." : "Backend restarted.")
        showBannerOnHello = !wasBusy
        quickCrashes = 0
        startBackend(run: nil)
    }

    func interrupt() {
        guard let b = backend else { return }
        b.interrupt()
        if state == .waitingInput { state = .running }
    }

    private func shellSubmitted(_ text: String, mode: ShellController.InputMode) {
        guard let b = backend else { return }
        switch mode {
        case .repl:
            b.send(["cmd": "exec", "d": text])
            if state == .paused { state = .running; return }      // back to .paused with the next prompt
        case .stdin:
            b.send(["cmd": "input", "d": text])
            recording?.inputs += text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        case .none: return
        }
        state = .running
    }

    func clearShell() { shell.clear() }

    /// macOS 14 "cooperative activation": an app only comes to the front if
    /// the active app yields to it. Once the user's program creates a window
    /// (matplotlib, tkinter...), EgePy yields so that window is not stuck
    /// behind the editor.
    private func allowProgramWindowsToFront(pid: pid_t) {
        activationTimer?.invalidate()
        var ticks = 0
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] t in
            ticks += 1
            guard let self, self.backend?.pid == pid, ticks < 600 else { t.invalidate(); return }
            if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular {
                if #available(macOS 14.0, *) { NSApp.yieldActivation(to: app) }
                t.invalidate()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        activationTimer = timer
    }

    /// PID of the running Python backend (SelfTest window checks).
    var backendPID: pid_t? { backend?.pid }
    /// A raw protocol command to the running backend (self-test only).
    func sendCommandForTest(_ command: [String: Any]) { backend?.send(command) }
    /// Output bytes queued for the Shell (self-test: is there backpressure?).
    var backendQueuedBytesForTest: Int { backend?.queue.pendingBytes ?? 0 }

    // MARK: - Debugger

    private func beginDebugSession() {
        isDebugging = true
        debug.reset()
        variables.clear()
        editor.setReadOnly(true)
        inspectorVisible = true
    }

    private func endDebugSession() {
        guard isDebugging else { return }
        shell.discardPrompt()
        isExpressionDebugging = false
        isDebugging = false
        debug.reset()
        editor.setExecutionLine(id: nil, nil)
        editor.setReadOnly(false)
        resumeGeneration += 1
        Task { @MainActor in await checkAllDocumentsOnDisk() }   // changes held back while debugging
    }

    /// Shows a frame's line: switches to (or opens) its file's tab.
    private func showFrame(_ frame: StackFrame, kind: EditorController.LineKind) {
        var doc = frame.path.flatMap { document(forPath: $0) }
        if doc == nil, let path = frame.path, FileManager.default.fileExists(atPath: path) {
            doc = open(URL(fileURLWithPath: path))
        }
        guard let doc else { return }
        if doc.id != activeID { activate(doc.id) }
        editor.setExecutionLine(id: doc.id, frame.line, kind: kind)
    }

    private func debuggerStopped(_ msg: [String: Any]) {
        state = .paused
        resumeGeneration += 1
        let frames = (msg["frames"] as? [[String: Any]] ?? []).map {
            StackFrame(id: $0["id"] as? Int ?? 0, name: $0["name"] as? String ?? "?",
                       line: $0["line"] as? Int ?? 0, file: $0["file"] as? String ?? "",
                       path: $0["path"] as? String)
        }
        debug.frames = frames
        debug.selectedFrame = frames.isEmpty ? nil : 0
        debug.stopReason = msg["reason"] as? String ?? ""
        debug.exception = msg["exception"] as? String
        debug.thread = msg["thread"] as? String
        if let top = frames.first {
            showFrame(top, kind: debug.exception != nil ? .exception : .current)
        }
        showExpressionMarks(msg, top: frames.first)
        variables.show(scopes: msg["scopes"] as? [[String: Any]] ?? [])
        watches.showWatches(watchExpressions, items: msg["watches"] as? [[String: Any]] ?? [])
        if let message = msg["message"] as? String { shell.appendInfoLine(message, style: .stderr) }
    }

    /// The expression being evaluated (yellow box; green once its value is
    /// known), finished values of the statement, or the failing
    /// sub-expression after an error (red box).
    private func showExpressionMarks(_ msg: [String: Any], top: StackFrame?) {
        var marks: [String: Any] = [:]
        var path = top?.path
        if let expr = msg["expr"] as? [String: Any], let range = expr["range"] as? [Int] {
            marks["box"] = ["range": range, "kind": expr["phase"] as? String ?? "before"]
            path = expr["path"] as? String ?? path
        }
        if let err = msg["error_range"] as? [String: Any], let range = err["range"] as? [Int],
           assist.isOn(.explanations) || isExpressionDebugging {
            marks["box"] = ["range": range, "kind": "error"]
            path = err["path"] as? String ?? path
        }
        if let values = msg["values"] as? [[String: Any]], !values.isEmpty { marks["values"] = values }
        let doc = path.flatMap { document(forPath: $0) }
        editor.setExpressionMarks(id: marks.isEmpty ? nil : doc?.id, marks)
    }

    private func debuggerResumed() {
        state = .running
        shell.discardPrompt()                 // the paused "(paused) >>>" prompt
        watches.markStale()
        debug.exception = nil
        variables.markStale()
        // Keep the highlight during quick steps; clear it if still running.
        resumeGeneration += 1
        let generation = resumeGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.resumeGeneration == generation, self.state != .paused else { return }
            self.debug.frames = []
            self.debug.selectedFrame = nil
            self.debug.stopReason = ""
            self.editor.setExecutionLine(id: nil, nil)
        }
    }

    enum DebugCommand: String { case `continue`, stepOver = "step_over", stepInto = "step_into", stepOut = "step_out" }

    func debugCommand(_ command: DebugCommand) {
        guard state == .paused, let b = backend else { return }
        b.send(["cmd": command.rawValue])
    }

    /// ⌃⌘Y: Continue when paused, Pause when running under the debugger.
    func continueOrPause() {
        if state == .paused {
            debugCommand(.continue)
        } else if isDebugging {
            backend?.send(["cmd": "pause"])
        }
    }

    func selectFrame(_ index: Int) {
        guard state == .paused, index < debug.frames.count else { return }
        debug.selectedFrame = index
        let kind: EditorController.LineKind = index == 0 ? (debug.exception != nil ? .exception : .current) : .frame
        showFrame(debug.frames[index], kind: kind)
        backend?.send(["cmd": "frame", "frame": index])
    }

    func toggleBreakpointAtCursor() { editor.toggleBreakpointAtCursor() }

    /// Run to Cursor: paused → continue to that line (one-shot); not running
    /// → start debugging and stop there (no entry stop).
    func runToCursor(line: Int? = nil) {
        guard let doc = active else { return }
        let target = line ?? cursorLine
        if state == .paused, isDebugging {
            guard let path = runPath(of: doc) else { NSSound.beep(); return }
            backend?.send(["cmd": "run_to", "path": path, "line": target])
        } else if !state.isBusy {
            start(debug: true, runToLine: target)
        } else {
            NSSound.beep()
        }
    }

    /// Editor right-click in the gutter / Debug > Edit Breakpoint Condition….
    func editBreakpointCondition(docID: String, line: Int, current: String, exists: Bool) {
        if SelfTest.isActive { NSLog("[selftest] condition editor for line %d", line); onBackendMessage?("conditionEditor"); return }
        let alert = NSAlert()
        alert.messageText = exists ? "Breakpoint Condition – Line \(line)" : "Add Conditional Breakpoint – Line \(line)"
        alert.informativeText = "The program stops on this line only when the condition is true, for example  i == 500. Leave it empty to always stop."
        let field = NSTextField(string: current)
        field.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        field.placeholderString = "i == 500"
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: exists ? "Set" : "Add")
        alert.addButton(withTitle: "Cancel")
        if exists { alert.addButton(withTitle: "Remove Breakpoint") }
        alert.window.initialFirstResponder = field
        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            switch response {
            case .alertFirstButtonReturn:
                self?.editor.setBreakpointCondition(id: docID, line: line, field.stringValue)
            case .alertThirdButtonReturn:
                self?.editor.removeBreakpoint(id: docID, line: line)
            default: break
            }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: handle) } else { handle(alert.runModal()) }
    }

    func editConditionAtCursor() { editor.trigger("egepy.editCondition") }

    // MARK: - Lab tests

    private func refreshLabTests() {
        guard let url = active?.url, ["py", "pyw"].contains(url.pathExtension.lowercased()),
              !(active?.isReadOnly ?? true) else {
            if labTests != nil { labTests = nil }
            return
        }
        let key = url.standardizedFileURL.path
        let controller = labControllers[key] ?? {
            let c = LabTestsController(program: url, python: paths.python,
                                       harness: paths.backendScript.deletingLastPathComponent()
                                           .appendingPathComponent("egepy_testrun.py"))
            c.prepare = { [weak self] in
                guard let self else { return false }
                if let doc = self.document(url: url) { return await self.prepareToRun(doc) }
                return await self.saveAllDirty(under: url.deletingLastPathComponent())
            }
            c.onFinished = { [weak self] _ in self?.onBackendMessage?("tests_finished") }
            labControllers[key] = c
            return c
        }()
        if labTests !== controller { labTests = controller }
    }

    /// ⌘U: runs the active file's tests; with none, opens the panel to add the first.
    func runTests() {
        if !testsVisible { testsVisible = true }
        guard let tests = labTests else { NSSound.beep(); return }
        guard !tests.tests.isEmpty else { return }       // the panel shows "Add First Test"
        tests.run()
    }

    /// Turns the last normal Run of the active file (its Shell inputs and its
    /// output) into a test, after showing it for confirmation.
    func saveLastRunAsTest() {
        if !testsVisible { testsVisible = true }
        guard let tests = labTests, let url = active?.url else { NSSound.beep(); return }
        guard let run = lastRun, run.url.standardizedFileURL == url.standardizedFileURL else {
            let alert = NSAlert()
            alert.messageText = "No run to save yet"
            alert.informativeText = "Run \(url.lastPathComponent) with ⌘R and answer its input() questions in the Shell. "
                + "Then its inputs and its output can become a test."
            if SelfTest.isActive { NSLog("[selftest] no last run"); onBackendMessage?("no_last_run"); return }
            if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
            return
        }
        let expected = tests.data.options.ignorePrompts ? run.outputWithoutPrompts : run.output
        let input = run.inputs.joined(separator: "\n")
        let name = "Run \(tests.tests.count + 1)"
        if SelfTest.isActive {
            if SelfTest.autoAnswer != .cancel { tests.addTest(name: name, input: input, expected: expected) }
            onBackendMessage?("run_saved_as_test")
            return
        }
        let alert = NSAlert()
        alert.messageText = "Save Last Run as Test?"
        var info = "The test will give the program these input lines and expect this output"
        info += tests.data.options.ignorePrompts ? " (input() prompts left out)." : "."
        if run.hadError { info += "\n\nThis run ended with an error: only what it printed before is expected." }
        alert.informativeText = info
        let nameField = NSTextField(string: name)
        let stack = NSStackView(views: [
            Self.caption("Name"), nameField,
            Self.caption("Input (\(run.inputs.count) line\(run.inputs.count == 1 ? "" : "s"))"), Self.textBox(input, height: 70),
            Self.caption("Expected output"), Self.textBox(expected, height: 130),
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.frame = NSRect(x: 0, y: 0, width: 440, height: 290)
        for v in stack.arrangedSubviews { v.widthAnchor.constraint(equalToConstant: 440).isActive = true }
        alert.accessoryView = stack
        alert.addButton(withTitle: "Add Test")
        alert.addButton(withTitle: "Cancel")
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            let n = nameField.stringValue.trimmingCharacters(in: .whitespaces)
            tests.addTest(name: n.isEmpty ? name : n, input: input, expected: expected)
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: handle) } else { handle(alert.runModal()) }
    }

    private static func caption(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        return label
    }

    private static func textBox(_ text: String, height: CGFloat) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.string = text.isEmpty ? "(empty)" : text
        tv.isEditable = false
        tv.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        scroll.borderType = .bezelBorder
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
        return scroll
    }

    // MARK: - Watches

    private static func storedWatches() -> [String] {
        SelfTest.isActive ? [] : UserDefaults.standard.stringArray(forKey: Keys.watches) ?? []
    }

    func addWatch(_ text: String) {
        let expr = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !watchesVisible { watchesVisible = true }
        if !inspectorVisible { inspectorVisible = true }
        guard !expr.isEmpty else { watches.beginAddingWatch(); return }
        watchExpressions.append(expr)
    }

    /// index nil: a new expression; empty text removes.
    func editWatch(_ index: Int?, _ text: String) {
        let expr = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var list = watchExpressions
        if let index, list.indices.contains(index) {
            if expr.isEmpty { list.remove(at: index) } else { list[index] = expr }
        } else if !expr.isEmpty {
            list.append(expr)
        }
        if list != watchExpressions { watchExpressions = list }
    }

    func removeWatches(_ rows: IndexSet) {
        watchExpressions = watchExpressions.enumerated().filter { !rows.contains($0.offset) }.map(\.element)
    }

    func removeAllWatches() { watchExpressions = [] }

    private func watchesChanged() {
        if !SelfTest.isActive { UserDefaults.standard.set(watchExpressions, forKey: Keys.watches) }
        watches.showWatches(watchExpressions, items: nil)
        guard let b = backend else { return }
        b.send(["cmd": "set_watches", "exprs": watchExpressions])
        switch state {
        case .paused: b.send(["cmd": "watch", "frame": debug.selectedFrame ?? 0])
        case .idle where !isDebugging: b.send(["cmd": "globals"])
        default: break                       // evaluated at the next stop / prompt
        }
    }
    func clearBreakpoints() { editor.clearBreakpoints() }

    /// A traceback line, "Go to line" or a go-to-definition target: opens the
    /// file in a tab (read-only for library code) and reveals the line.
    func openLocation(path: String, line: Int) {
        let doc: EditorDocument?
        if let open = document(forPath: path) {
            doc = open
            activate(open.id)
        } else if FileManager.default.fileExists(atPath: path) {
            doc = open(URL(fileURLWithPath: path))
        } else {
            NSSound.beep()
            return
        }
        guard doc != nil else { return }
        // Post-mortem / paused: select the matching call-stack frame too.
        if state == .paused, let i = debug.frames.firstIndex(where: {
            $0.line == line && ($0.path == path || $0.path.flatMap { self.document(forPath: $0) } === doc)
        }) {
            selectFrame(i)
        }
        window?.makeFirstResponder(editor.webView)
        editor.reveal(line: line)
    }

    private func breakpointsChanged(_ docID: String, _ lines: [Int], _ conditions: [Int: String]) {
        guard let doc = document(docID) else { return }
        doc.breakpoints = lines
        doc.conditions = conditions
        storeBreakpoints(lines, conditions, for: doc.url)
        if isDebugging { backend?.send(["cmd": "set_breakpoints", "files": breakpointMap()]) }
    }

    private func storedBreakpoints(for url: URL?) -> [Int] {
        guard let url else { return [] }
        let all = UserDefaults.standard.dictionary(forKey: Keys.breakpoints) as? [String: [Int]] ?? [:]
        return all[url.path] ?? []
    }

    private func storedConditions(for url: URL?) -> [Int: String] {
        guard let url else { return [:] }
        let all = UserDefaults.standard.dictionary(forKey: Keys.conditions) as? [String: [String: String]] ?? [:]
        return EditorController.conditions(all[url.path])
    }

    func storeBreakpoints(_ lines: [Int], _ conditions: [Int: String], for url: URL?) {
        guard let url, !SelfTest.isActive else { return }
        var all = UserDefaults.standard.dictionary(forKey: Keys.breakpoints) as? [String: [Int]] ?? [:]
        all[url.path] = lines.isEmpty ? nil : lines
        UserDefaults.standard.set(all, forKey: Keys.breakpoints)
        var conds = UserDefaults.standard.dictionary(forKey: Keys.conditions) as? [String: [String: String]] ?? [:]
        let kept = conditions.filter { lines.contains($0.key) }
        conds[url.path] = kept.isEmpty ? nil : EditorController.jsConditions(kept)
        UserDefaults.standard.set(conds, forKey: Keys.conditions)
    }

    func copyShellOutput() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(shell.copyableText, forType: .string)
    }

    // MARK: - Font size

    func adjustFontSize(_ delta: CGFloat?) {
        let newSize = delta.map { min(32, max(9, fontSize + $0)) } ?? 13
        fontSize = newSize
        UserDefaults.standard.set(Double(newSize), forKey: Keys.fontSize)
        editor.setFontSize(newSize)
        shell.setFontSize(newSize)
        variables.setFontSize(newSize)
        watches.setFontSize(newSize)
    }

    func showError(_ title: String, _ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        if SelfTest.isActive { NSLog("[selftest] error alert: %@ — %@", title, error.localizedDescription); return }
        if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }
}

/// Which tab the mouse is over (SwiftUI `@State` is unavailable with the
/// Command Line Tools; this object stands in).
final class HoverState: ObservableObject {
    @Published var id: String?
}
