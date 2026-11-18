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

    static func current() -> AppPaths {
        let res = Bundle.main.resourceURL!
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EgePy", isDirectory: true)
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
    @Published private(set) var fileURL: URL? { didSet { onDocumentChange?() } }
    @Published private(set) var isDirty = false { didSet { onDocumentChange?() } }
    @Published private(set) var state: RunState = .starting { didSet { onStateChange?() } }
    @Published private(set) var cursorLine = 1
    @Published private(set) var cursorColumn = 1
    @Published private(set) var pythonVersion = ""
    @Published private(set) var fontSize: CGFloat
    @Published private(set) var isDebugging = false
    // Panel visibility (View menu / toolbar), remembered across launches.
    // At least one of editor/Shell and of Call Stack/Variables stays visible.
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
            if !variablesVisible && !callStackVisible { callStackVisible = true }
        }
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
    let packages: PackageManager
    let language: LanguageService

    /// Breakpoint lines of the open document (kept per file across launches).
    private(set) var breakpoints: [Int] = []
    private var resumeGeneration = 0

    private var backend: BackendProcess?
    private var backendStartedAt = Date()
    private var quickCrashes = 0
    private var showBannerOnHello = true
    private var pumpTimer: Timer?
    private var settingsObserver: NSObjectProtocol?

    private enum Keys {
        static let lastFile = "lastFile"
        static let fontSize = "fontSize"
        static let breakpoints = "breakpointsByFile"
    }

    init() {
        let stored = UserDefaults.standard.double(forKey: Keys.fontSize)
        let size = CGFloat(stored >= 9 && stored <= 32 ? stored : 13)
        fontSize = size
        editor = EditorController(webRoot: paths.web, fontSize: size)
        packages = PackageManager(python: paths.python, resources: Bundle.main.resourceURL!)
        language = LanguageService(python: paths.python, resources: Bundle.main.resourceURL!)
        shell = ShellController(fontSize: size)

        editor.onDirtyChange = { [weak self] dirty in self?.isDirty = dirty }
        editor.onCursorChange = { [weak self] line, col in
            self?.cursorLine = line
            self?.cursorColumn = col
        }
        editor.onBreakpointsChange = { [weak self] lines in self?.breakpointsChanged(lines) }
        editor.onLanguageRequest = { [weak self] id, method, params in
            guard let self else { return }
            var params = params
            params["path"] = self.languagePath
            self.language.request(method, params) { [weak self] result in
                self?.editor.respondToLanguageRequest(id, result: result)
            }
        }
        packages.onPackagesChanged = { [weak self] removed in
            self?.language.restart()          // new/removed packages for completion
            guard let self, removed else { return }
            self.shell.appendInfoLine("Packages changed. If the Shell already imported them, press Stop to restart it.")
        }
        editor.onIndentChange = { [weak self] spaces, size in
            self?.indentText = spaces ? "Spaces: \(size)" : "Tab Size: \(size)"
        }
        variables.onRequestChildren = { [weak self] ref, start, count in
            self?.backend?.send(["cmd": "children", "ref": ref, "start": start, "count": count])
        }
        variables.setFontSize(size)
        shell.onSubmit = { [weak self] text, mode in self?.shellSubmitted(text, mode: mode) }
        shell.onOpenLocation = { [weak self] path, line in self?.openLocation(path: path, line: line) }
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

        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.pump() }
        RunLoop.main.add(timer, forMode: .common)
        pumpTimer = timer
    }

    func launch() {
        if !SelfTest.isActive,
           let path = UserDefaults.standard.string(forKey: Keys.lastFile),
           FileManager.default.fileExists(atPath: path) {
            load(URL(fileURLWithPath: path))
        }
        startBackend(run: nil)
        language.start()
    }

    /// Path jedi resolves imports against: the file itself, or where an
    /// untitled buffer is run from.
    private var languagePath: String {
        fileURL?.path ?? paths.caches.appendingPathComponent("untitled/untitled.py").path
    }

    func shutdown() {
        language.stop()
        pumpTimer?.invalidate()
        backend?.terminate()
        backend = nil
    }

    var displayName: String { fileURL?.lastPathComponent ?? "Untitled" }

    // MARK: - Backend lifecycle

    private func startBackend(run: URL?, workingDirectory: URL? = nil, debug: Bool = false) {
        backend?.terminate()
        backend = nil
        guard FileManager.default.isExecutableFile(atPath: paths.python.path) else {
            shell.appendInfoLine("Embedded Python not found at \(paths.python.path)", style: .stderr)
            state = .stopped
            return
        }
        let cwd = workingDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        let b = BackendProcess(python: paths.python, script: paths.backendScript, runPath: run,
                               workingDirectory: cwd, debug: debug, breakpoints: breakpoints)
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
        case .message(let msg):
            switch msg["t"] as? String {
            case "hello":
                pythonVersion = msg["version"] as? String ?? ""
                if showBannerOnHello && backend?.runPath == nil {
                    shell.appendInfoLine("Python \(pythonVersion) (embedded)")
                }
                showBannerOnHello = false
                quickCrashes = 0
            case "prompt":
                state = .idle
                shell.showPrompt(msg["p"] as? String ?? ">>> ")
                // Thonny-like: the Variables panel shows the program's globals.
                if !isDebugging { backend?.send(["cmd": "globals"]) }
            case "explain":
                lastExplanation = msg
                shell.appendExplanation(msg)
            case "stopped":
                debuggerStopped(msg)
            case "resumed":
                debuggerResumed()
            case "run_end":
                if isDebugging { endDebugSession() }
            case "scopes":
                variables.show(scopes: msg["scopes"] as? [[String: Any]] ?? [])
            case "children":
                variables.receive(ref: msg["ref"] as? Int ?? 0, start: msg["start"] as? Int ?? 0,
                                  total: msg["total"] as? Int ?? 0,
                                  items: msg["items"] as? [[String: Any]] ?? [])
            case "input_request":
                state = .waitingInput
                shell.beginStdinInput()
                window?.makeFirstResponder(shell.textView)
                shell.moveCaretToEnd()
                shell.scrollToBottom()
            default:
                break
            }
            if let t = msg["t"] as? String { onBackendMessage?(t) }
        case .terminated(let status, let signaled):
            backendTerminated(status: status, signaled: signaled)
        }
    }

    private func backendTerminated(status: Int32, signaled: Bool) {
        backend = nil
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

    /// Debug: runs to the first breakpoint, or pauses on the first line when
    /// there are none.
    func debugRun() { start(debug: true) }

    private func start(debug: Bool) {
        Task { @MainActor in
            guard let snap = await editor.snapshot() else { return }
            let target: URL
            var cwd: URL
            if let url = fileURL {
                guard write(snap.text, to: url) else { return }
                editor.markSaved(version: snap.version)
                target = url
                cwd = url.deletingLastPathComponent()
            } else {
                let dir = paths.caches.appendingPathComponent("untitled", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                target = dir.appendingPathComponent("untitled.py")
                guard write(snap.text, to: target) else { return }
                cwd = FileManager.default.homeDirectoryForCurrentUser
            }
            if !FileManager.default.fileExists(atPath: cwd.path) { cwd = FileManager.default.homeDirectoryForCurrentUser }
            showBannerOnHello = false
            backend?.terminate()
            backend = nil
            endDebugSession()
            if AppSettings.clearShellOnRun { shell.clear() }
            shell.announceRun(fileURL == nil ? "<untitled>" : target.lastPathComponent, debug: debug)
            if debug { beginDebugSession() }
            shell.linkablePaths = [target.path]
            startBackend(run: target, workingDirectory: cwd, debug: debug)
        }
    }

    /// Stop the program (or restart an idle backend), Thonny's "Stop/Restart".
    func stop() {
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
        case .repl: b.send(["cmd": "exec", "d": text])
        case .stdin: b.send(["cmd": "input", "d": text])
        case .none: return
        }
        state = .running
    }

    func clearShell() { shell.clear() }

    /// PID of the running Python backend (SelfTest window checks).
    var backendPID: pid_t? { backend?.pid }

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
        isDebugging = false
        debug.reset()
        editor.setExecutionLine(nil)
        editor.setReadOnly(false)
        resumeGeneration += 1
    }

    private func debuggerStopped(_ msg: [String: Any]) {
        state = .paused
        resumeGeneration += 1
        let frames = (msg["frames"] as? [[String: Any]] ?? []).map {
            StackFrame(id: $0["id"] as? Int ?? 0, name: $0["name"] as? String ?? "?",
                       line: $0["line"] as? Int ?? 0, file: $0["file"] as? String ?? "")
        }
        debug.frames = frames
        debug.selectedFrame = frames.isEmpty ? nil : 0
        debug.stopReason = msg["reason"] as? String ?? ""
        debug.exception = msg["exception"] as? String
        if let top = frames.first {
            editor.setExecutionLine(top.line, kind: debug.exception != nil ? .exception : .current)
        }
        variables.show(scopes: msg["scopes"] as? [[String: Any]] ?? [])
    }

    private func debuggerResumed() {
        state = .running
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
            self.editor.setExecutionLine(nil)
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
        editor.setExecutionLine(debug.frames[index].line, kind: kind)
        backend?.send(["cmd": "frame", "frame": index])
    }

    func toggleBreakpointAtCursor() { editor.toggleBreakpointAtCursor() }

    /// A traceback line or "Go to line" in the Shell was clicked.
    func openLocation(path: String, line: Int) {
        guard path == languagePath else { NSSound.beep(); return }
        // Post-mortem / paused: select the matching call-stack frame too.
        if state == .paused, let i = debug.frames.firstIndex(where: { $0.line == line }) {
            selectFrame(i)
        }
        window?.makeFirstResponder(editor.webView)
        editor.reveal(line: line)
    }
    func clearBreakpoints() { editor.clearBreakpoints() }

    private func breakpointsChanged(_ lines: [Int]) {
        breakpoints = lines
        storeBreakpoints(lines, for: fileURL)
        if isDebugging { backend?.send(["cmd": "set_breakpoints", "lines": lines]) }
    }

    private func storedBreakpoints(for url: URL?) -> [Int] {
        guard let url else { return [] }
        let all = UserDefaults.standard.dictionary(forKey: Keys.breakpoints) as? [String: [Int]] ?? [:]
        return all[url.path] ?? []
    }

    private func storeBreakpoints(_ lines: [Int], for url: URL?) {
        guard let url, !SelfTest.isActive else { return }
        var all = UserDefaults.standard.dictionary(forKey: Keys.breakpoints) as? [String: [Int]] ?? [:]
        all[url.path] = lines.isEmpty ? nil : lines
        UserDefaults.standard.set(all, forKey: Keys.breakpoints)
    }

    func copyShellOutput() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(shell.allText, forType: .string)
    }

    // MARK: - Font size

    func adjustFontSize(_ delta: CGFloat?) {
        let newSize = delta.map { min(32, max(9, fontSize + $0)) } ?? 13
        fontSize = newSize
        UserDefaults.standard.set(Double(newSize), forKey: Keys.fontSize)
        editor.setFontSize(newSize)
        shell.setFontSize(newSize)
        variables.setFontSize(newSize)
    }

    // MARK: - Files

    func load(_ url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            endDebugSessionIfIdle()
            editor.setText(text)
            breakpoints = storedBreakpoints(for: url)
            editor.setBreakpoints(breakpoints)
            fileURL = url
            isDirty = false
            rememberLastFile(url)
        } catch {
            showError("Could not open “\(url.lastPathComponent)”", error)
        }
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

    /// Opening another file while debugging would desync lines: stop first.
    private func endDebugSessionIfIdle() {
        if isDebugging {
            backend?.terminate()
            backend = nil
            endDebugSession()
            shell.appendInfoLine("Debugging stopped (another file was opened).")
            startBackend(run: nil)
        }
    }

    /// Remembers the file for the next launch (never during SelfTest).
    private func rememberLastFile(_ url: URL?) {
        guard !SelfTest.isActive else { return }
        if let url {
            UserDefaults.standard.set(url.path, forKey: Keys.lastFile)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        } else {
            UserDefaults.standard.removeObject(forKey: Keys.lastFile)
        }
    }

    func newFile() {
        Task { @MainActor in
            guard await confirmDiscardChanges() else { return }
            editor.setText("")
            breakpoints = []
            fileURL = nil
            isDirty = false
            rememberLastFile(nil)
        }
    }

    func openWithPanel() {
        Task { @MainActor in
            guard await confirmDiscardChanges() else { return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.pythonScript, .plainText]
            panel.allowsMultipleSelection = false
            if let dir = fileURL?.deletingLastPathComponent() { panel.directoryURL = dir }
            guard let window else { return }
            let response = await panel.beginSheetModal(for: window)
            if response == .OK, let url = panel.url { load(url) }
        }
    }

    func open(_ url: URL) {
        Task { @MainActor in
            guard url != fileURL || !isDirty else { return }
            guard await confirmDiscardChanges() else { return }
            load(url)
        }
    }

    func save() { Task { @MainActor in _ = await saveDocument() } }
    func saveAs() { Task { @MainActor in _ = await saveDocument(forceNewLocation: true) } }

    @MainActor
    func saveDocument(forceNewLocation: Bool = false) async -> Bool {
        guard let snap = await editor.snapshot() else { return false }
        var target = fileURL
        if target == nil || forceNewLocation {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.pythonScript]
            panel.nameFieldStringValue = fileURL?.lastPathComponent ?? "untitled.py"
            if let dir = fileURL?.deletingLastPathComponent() { panel.directoryURL = dir }
            guard let window else { return false }
            guard await panel.beginSheetModal(for: window) == .OK, let url = panel.url else { return false }
            target = url
        }
        guard let url = target, write(snap.text, to: url) else { return false }
        editor.markSaved(version: snap.version)
        if fileURL != url {
            storeBreakpoints(breakpoints, for: url)
            fileURL = url
            rememberLastFile(url)
        }
        isDirty = false
        return true
    }

    /// Save / Don't Save / Cancel. Returns false when the user cancels.
    @MainActor
    func confirmDiscardChanges() async -> Bool {
        guard isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Do you want to save the changes made to “\(displayName)”?"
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
        case .alertFirstButtonReturn: return await saveDocument()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    private func showError(_ title: String, _ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }
}
