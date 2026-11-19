import AppKit
import SwiftUI

struct InstalledPackage: Identifiable, Hashable {
    let name: String
    let version: String
    var id: String { PackageManager.normalize(name) }
}

struct PyPIInfo: Equatable {
    let name: String
    let version: String
    let summary: String
    let homePage: URL?
    let requiresPython: String?
}

/// pip-based package management for the embedded Python (Thonny's "Manage
/// packages"). Packages go to ~/Library/Application Support/EgePy/python —
/// never into the signed app bundle — and the backend adds that
/// site-packages directory to sys.path for every Run / Debug.
final class PackageManager: ObservableObject {
    @Published private(set) var installed: [InstalledPackage] = []
    @Published private(set) var busyText: String?
    @Published private(set) var log = ""
    @Published private(set) var status: (ok: Bool, text: String)?
    @Published private(set) var info: [String: PyPIInfo] = [:]
    @Published private(set) var lookupError: [String: String] = [:]

    /// Called after packages were installed/removed (`removed` = something
    /// may still be loaded in the running Shell).
    var onPackagesChanged: ((_ removed: Bool) -> Void)?

    private let python: URL
    private let bootstrap: URL

    static let prefix: URL = {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EgePy/python", isDirectory: true)
    }()

    /// <prefix>/lib/python3.X/site-packages for the bundled interpreter.
    static let sitePackages: URL = {
        let lib = Bundle.main.resourceURL!.appendingPathComponent("python/lib")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: lib.path)) ?? []
        let version = names.first { $0.hasPrefix("python3.") && !$0.hasSuffix(".dylib") } ?? "python3"
        let url = prefix.appendingPathComponent("lib/\(version)/site-packages", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    init(python: URL, resources: URL) {
        self.python = python
        self.bootstrap = resources.appendingPathComponent("Backend/egepy_pip.py")
        _ = Self.sitePackages
    }

    static func normalize(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: "_", with: "-").replacingOccurrences(of: ".", with: "-")
    }

    /// Package specs like `numpy`, `requests[socks]`, `pandas==2.2.3`. Anything
    /// starting with "-" (a pip option) or containing other characters is refused.
    static func validSpecs(_ text: String) -> [String]? {
        let parts = text.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
        guard !parts.isEmpty else { return nil }
        let pattern = #"^[A-Za-z0-9][A-Za-z0-9._-]*(\[[A-Za-z0-9._,-]+\])?((==|>=|<=|~=|!=|>|<)[A-Za-z0-9.*+!-]+)?$"#
        for p in parts where p.range(of: pattern, options: .regularExpression) == nil { return nil }
        return parts
    }

    var isBusy: Bool { busyText != nil }

    // MARK: Operations

    @MainActor func refresh() async {
        let (code, out) = await runPip(["list", "--path", Self.sitePackages.path, "--format", "json"], capture: true)
        guard code == 0, let data = out.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        installed = rows.compactMap { r in
            guard let n = r["name"] as? String, let v = r["version"] as? String else { return nil }
            return InstalledPackage(name: n, version: v)
        }.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    @MainActor @discardableResult
    func install(_ text: String, upgrade: Bool = false) async -> Bool {
        guard !isBusy else { return false }
        guard let specs = Self.validSpecs(text) else {
            status = (false, "“\(text)” is not a valid package name.")
            return false
        }
        let names = specs.joined(separator: " ")
        busyText = (upgrade ? "Upgrading " : "Installing ") + names + "…"
        appendLog("$ pip install \(upgrade ? "--upgrade " : "")\(names)\n")
        var args = ["install", "--prefix", Self.prefix.path, "--no-warn-script-location", "--progress-bar", "off"]
        if upgrade { args.append("--upgrade") }
        let (code, _) = await runPip(args + specs, capture: false)
        busyText = nil
        status = code == 0 ? (true, (upgrade ? "Upgraded " : "Installed ") + names)
                           : (false, "pip failed (exit code \(code)) — see the log for details.")
        await refresh()
        if code == 0 { onPackagesChanged?(upgrade) }
        return code == 0
    }

    @MainActor @discardableResult
    func uninstall(_ name: String) async -> Bool {
        // Only packages from EgePy's own directory (never the bundled pip etc.).
        guard !isBusy, installed.contains(where: { $0.id == Self.normalize(name) }),
              Self.validSpecs(name)?.count == 1 else { return false }
        busyText = "Removing \(name)…"
        appendLog("$ pip uninstall \(name)\n")
        let (code, _) = await runPip(["uninstall", "-y", name], capture: false)
        busyText = nil
        status = code == 0 ? (true, "Removed \(name)") : (false, "pip failed (exit code \(code)) — see the log.")
        await refresh()
        if code == 0 { onPackagesChanged?(true) }
        return code == 0
    }

    /// Latest version / summary from PyPI's JSON API.
    @MainActor func fetchInfo(_ name: String) async {
        let key = Self.normalize(name)
        guard info[key] == nil, Self.validSpecs(name)?.count == 1,
              let url = URL(string: "https://pypi.org/pypi/\(name)/json") else { return }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                lookupError[key] = "No package named “\(name)” on PyPI."
                return
            }
            let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let i = obj?["info"] as? [String: Any] else { return }
            // project_urls keys vary in case ("Homepage", "homepage", "Home").
            var urls: [String: String] = [:]
            for (k, v) in i["project_urls"] as? [String: String] ?? [:] { urls[k.lowercased()] = v }
            let home = (i["home_page"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? urls["homepage"] ?? urls["home"] ?? urls["documentation"] ?? urls["source"]
                ?? (i["project_url"] as? String)
            info[key] = PyPIInfo(name: i["name"] as? String ?? name,
                                 version: i["version"] as? String ?? "?",
                                 summary: i["summary"] as? String ?? "",
                                 homePage: home.flatMap(URL.init(string:)),
                                 requiresPython: i["requires_python"] as? String)
            lookupError[key] = nil
        } catch {
            lookupError[key] = "Could not reach PyPI: \(error.localizedDescription)"
        }
    }

    func clearLog() { log = "" }

    private func appendLog(_ text: String) {
        log += text
        if log.count > 200_000 { log = String(log.suffix(150_000)) }
    }

    // MARK: Running pip

    @MainActor
    private func runPip(_ args: [String], capture: Bool) async -> (Int32, String) {
        let process = Process()
        process.executableURL = python
        process.arguments = ["-I", "-B", "-u", bootstrap.path, Self.sitePackages.path] + args
        var env = ProcessInfo.processInfo.environment
        for key in env.keys where key.hasPrefix("PYTHON") || key.hasPrefix("PIP_") { env.removeValue(forKey: key) }
        env["PIP_DISABLE_PIP_VERSION_CHECK"] = "1"
        env["PIP_NO_INPUT"] = "1"
        process.environment = env
        return await Self.execute(process, capture: capture) { [weak self] text in self?.appendLog(text) }
    }

    /// Runs `process` without ever blocking the main thread. Every pipe is
    /// drained by its own handler until EOF - a pipe nobody reads blocks the
    /// process once it is full (64 KB). The result comes when the process has
    /// exited and its pipes are at EOF, or 3 s after the exit if a child
    /// process keeps one open. capture: stdout is returned (stderr drained and
    /// dropped); otherwise both stream to `log` (on the main queue).
    @MainActor
    static func execute(_ process: Process, capture: Bool,
                        log: @escaping (String) -> Void) async -> (Int32, String) {
        let pipe = Pipe()
        let errPipe = capture ? Pipe() : pipe
        process.standardOutput = pipe
        process.standardError = errPipe
        final class Buffer: @unchecked Sendable {   // guarded by `lock`
            var data = Data()
        }
        let captured = Buffer()
        let lock = NSLock()
        let group = DispatchGroup()
        func drain(_ p: Pipe, keep: Bool) {
            group.enter()
            p.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else {             // EOF
                    handle.readabilityHandler = nil
                    group.leave()
                    return
                }
                guard keep else { return }
                if capture {
                    lock.withLock { captured.data.append(data) }
                } else {
                    let text = String(decoding: data, as: UTF8.self)
                    DispatchQueue.main.async { log(text) }
                }
            }
        }
        drain(pipe, keep: true)
        if errPipe !== pipe { drain(errPipe, keep: false) }
        var started = true
        let code: Int32 = await withCheckedContinuation { cont in
            process.terminationHandler = { p in cont.resume(returning: p.terminationStatus) }
            do { try process.run() } catch {
                started = false
                process.terminationHandler = nil
                DispatchQueue.main.async { log("Could not start pip: \(error.localizedDescription)\n") }
                cont.resume(returning: -1)
            }
        }
        if !started {                              // no process: no EOF will come
            pipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
        } else {
            _ = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                let once = NSLock()
                var resumed = false
                func finish(_ eof: Bool) {
                    once.lock(); defer { once.unlock() }
                    if resumed { return }
                    resumed = true
                    cont.resume(returning: eof)
                }
                group.notify(queue: .main) { finish(true) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    finish(false)
                }
            }
        }
        try? await Task.sleep(nanoseconds: 50_000_000)   // let queued log appends land
        return (code, lock.withLock { String(decoding: captured.data, as: UTF8.self) })
    }
}

// MARK: - Window

final class PackagesWindowController {
    private(set) var window: NSWindow?
    private let manager: PackageManager
    let ui = PackagesUIState()

    init(manager: PackageManager) { self.manager = manager }

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: PackagesView(manager: manager, ui: ui))
            let w = NSWindow(contentViewController: hosting)
            w.title = "Manage Packages"
            w.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            w.setContentSize(NSSize(width: 780, height: 560))
            w.minSize = NSSize(width: 600, height: 420)
            w.isReleasedWhenClosed = false
            w.setFrameAutosaveName("PackagesWindow")
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        Task { @MainActor in await manager.refresh() }
    }
}

/// UI state of the Packages window. (The Command Line Tools ship no SwiftUI
/// macro plugin, so `@State` is not available; this object stands in.)
final class PackagesUIState: ObservableObject {
    @Published var query = ""
    @Published var selection: String?
    @Published var showLog = false
    @Published var confirmRemove: InstalledPackage?
}

struct PackagesView: View {
    @ObservedObject var manager: PackageManager
    @ObservedObject var ui: PackagesUIState

    private var query: String { ui.query }
    private var selection: String? { ui.selection }

    var body: some View {
        VStack(spacing: 0) {
            installBar
            Divider()
            HSplitView {
                installedList
                    .frame(minWidth: 220, idealWidth: 260, maxWidth: 360)
                detail
                    .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            logArea
        }
        .confirmationDialog("Remove \(ui.confirmRemove?.name ?? "")?", isPresented: Binding(
            get: { ui.confirmRemove != nil }, set: { if !$0 { ui.confirmRemove = nil } })) {
            Button("Remove", role: .destructive) {
                if let p = ui.confirmRemove { Task { await manager.uninstall(p.name); ui.selection = nil } }
            }
        } message: {
            Text("Programs that import it will no longer work until you install it again.")
        }
    }

    // MARK: Install bar

    private var installBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "shippingbox")
                .foregroundStyle(.secondary)
            TextField("Package to install, e.g. numpy or matplotlib", text: $ui.query)
                .textFieldStyle(.roundedBorder)
                .onSubmit { lookUp() }
            Button("Look Up") { lookUp() }
                .disabled(PackageManager.validSpecs(query)?.count != 1)
            Button("Install") { install(query) }
                .keyboardShortcut(.defaultAction)
                .disabled(manager.isBusy || PackageManager.validSpecs(query) == nil)
        }
        .padding(12)
    }

    private func lookUp() {
        guard let specs = PackageManager.validSpecs(query), specs.count == 1 else { return }
        ui.selection = nil
        Task { await manager.fetchInfo(baseName(specs[0])) }
    }

    private func install(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespaces)
        Task {
            if await manager.install(t) { ui.query = "" }
        }
    }

    private func baseName(_ spec: String) -> String {
        String(spec.prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." })
    }

    // MARK: Installed list

    private var installedList: some View {
        List(selection: $ui.selection) {
            Section("Installed (\(manager.installed.count))") {
                ForEach(manager.installed) { p in
                    HStack {
                        Text(p.name)
                        Spacer()
                        Text(p.version)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .tag(p.id)
                }
            }
        }
        .overlay {
            if manager.installed.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text("No packages yet")
                        .foregroundStyle(.secondary)
                    Text("Type a name above and press Install.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .onChange(of: ui.selection) { _, id in
            if let p = manager.installed.first(where: { $0.id == id }) {
                Task { await manager.fetchInfo(p.name) }
            }
        }
    }

    // MARK: Detail

    @ViewBuilder private var detail: some View {
        if let id = selection, let p = manager.installed.first(where: { $0.id == id }) {
            packageCard(name: p.name, installedVersion: p.version, key: id)
        } else if let specs = PackageManager.validSpecs(query), specs.count == 1 {
            let name = baseName(specs[0])
            packageCard(name: name, installedVersion: nil, key: PackageManager.normalize(name))
        } else {
            VStack(spacing: 8) {
                Image(systemName: "cube.box")
                    .font(.system(size: 34))
                    .foregroundStyle(.tertiary)
                Text("Select a package or type a name to look it up on PyPI.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func packageCard(name: String, installedVersion: String?, key: String) -> some View {
        let i = manager.info[key]
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(i?.name ?? name)
                        .font(.title2.weight(.semibold))
                    if let v = installedVersion {
                        Text(v)
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                }
                if let i {
                    if !i.summary.isEmpty { Text(i.summary) }
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                        GridRow {
                            Text("Latest on PyPI").foregroundStyle(.secondary)
                            Text(i.version).monospacedDigit()
                        }
                        if let r = i.requiresPython {
                            GridRow {
                                Text("Requires Python").foregroundStyle(.secondary)
                                Text(r)
                            }
                        }
                        if let url = i.homePage {
                            GridRow {
                                Text("Home page").foregroundStyle(.secondary)
                                Link(url.host ?? url.absoluteString, destination: url)
                            }
                        }
                    }
                    .font(.callout)
                } else if let err = manager.lookupError[key] {
                    Label(err, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                }
                HStack {
                    if let v = installedVersion {
                        if let latest = i?.version, latest != v {
                            Button("Upgrade to \(latest)") { Task { await manager.install(name, upgrade: true) } }
                                .disabled(manager.isBusy)
                        }
                        Button("Remove…", role: .destructive) {
                            ui.confirmRemove = manager.installed.first { $0.id == key }
                        }
                        .disabled(manager.isBusy)
                    } else {
                        Button("Install \(i?.name ?? name)") { install(name) }
                            .buttonStyle(.borderedProminent)
                            .disabled(manager.isBusy || manager.lookupError[key] != nil)
                    }
                }
                .padding(.top, 4)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Log / status

    private var logArea: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if let busy = manager.busyText {
                    ProgressView().controlSize(.small)
                    Text(busy)
                } else if let s = manager.status {
                    Image(systemName: s.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(s.ok ? .green : .red)
                    Text(s.text)
                } else {
                    Text("Packages are available to programs you Run or Debug in EgePy.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([PackageManager.sitePackages])
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.borderless)
                .help("Show the packages folder in Finder")
                Toggle(isOn: $ui.showLog) { Text("Log") }
                    .toggleStyle(.button)
                    .controlSize(.small)
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .frame(height: 34)
            if ui.showLog {
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(manager.log.isEmpty ? "pip output appears here." : manager.log)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(manager.log.isEmpty ? .tertiary : .primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(height: 170)
                    .background(Color(nsColor: .textBackgroundColor))
                    .onChange(of: manager.log) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                }
            }
        }
        .onChange(of: manager.busyText) { _, busy in if busy != nil { ui.showLog = true } }
    }
}
