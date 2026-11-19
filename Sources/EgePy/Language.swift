import Foundation

/// Owns the long-lived language process (Resources/Backend/egepy_lsp.py:
/// jedi + pyflakes). It is separate from the user-code backend, so editor
/// intelligence keeps working while a program runs or is paused.
final class LanguageService {
    private let python: URL
    private let script: URL
    private let tools: URL

    private var process: Process?
    private var input: FileHandle?
    private var nextID = 0
    private var callbacks: [Int: (method: String, started: Date, done: (Any?) -> Void)] = [:]
    private var restarts: [Date] = []
    private var stopping = false
    /// Requests are written here, never on the main thread (a full pipe
    /// would freeze the editor while the language process is busy).
    private let writer = DispatchQueue(label: "egepy.lsp.requests")

    /// Round-trip times in ms per method (SelfTest / diagnostics).
    private(set) var roundTrips: [String: [Double]] = [:]

    init(python: URL, resources: URL) {
        self.python = python
        self.script = resources.appendingPathComponent("Backend/egepy_lsp.py")
        self.tools = resources.appendingPathComponent("Tools/site-packages")
    }

    func start() {
        stopping = false
        let p = Process()
        p.executableURL = python
        p.arguments = ["-I", "-B", "-u", script.path]
        var env = ProcessInfo.processInfo.environment
        for key in env.keys where key.hasPrefix("PYTHON") { env.removeValue(forKey: key) }
        env["EGEPY_TOOLS"] = tools.path
        env["EGEPY_SITE_PACKAGES"] = PackageManager.sitePackages.path
        p.environment = env
        p.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        let stdin = Pipe(), stdout = Pipe()
        p.standardInput = stdin
        p.standardOutput = stdout
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async { self?.terminated(proc) }
        }
        do { try p.run() } catch {
            NSLog("[lsp] could not start: %@", error.localizedDescription)
            return
        }
        process = p
        input = stdin.fileHandleForWriting
        let fd = stdout.fileHandleForReading.fileDescriptor
        let reader = Thread { [weak self] in Self.readLoop(fd: fd) { msg in
            DispatchQueue.main.async { self?.received(msg) }
        } }
        reader.name = "egepy.lsp.reader"
        reader.start()
    }

    func stop() {
        stopping = true
        process?.terminate()
        process = nil
        if let input {
            writer.async { try? input.close() }     // after any write still waiting there
        }
        input = nil
        failAll()
    }

    /// Restarts so new / removed packages are picked up from a clean state.
    func restart() {
        stop()
        start()
    }

    /// Sends a request; `done` runs on the main thread with the result, or
    /// nil when the request failed, timed out or was superseded.
    func request(_ method: String, _ params: [String: Any], done: @escaping (Any?) -> Void) {
        guard let input, process?.isRunning == true else { done(nil); return }
        nextID += 1
        let id = nextID
        guard var data = try? JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
        else { done(nil); return }
        data.append(0x0A)
        callbacks[id] = (method, Date(), done)
        writer.async { [weak self] in
            do { try input.write(contentsOf: data) } catch {
                DispatchQueue.main.async {
                    if let cb = self?.callbacks.removeValue(forKey: id) { cb.done(nil) }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            if let cb = self?.callbacks.removeValue(forKey: id) { cb.done(nil) }
        }
    }

    // MARK: - Internals

    private func received(_ msg: [String: Any]) {
        guard let id = msg["id"] as? Int, let cb = callbacks.removeValue(forKey: id) else { return }
        if msg["cancelled"] == nil && msg["error"] == nil {
            let ms = Date().timeIntervalSince(cb.started) * 1000
            roundTrips[cb.method, default: []].append(ms)
            if roundTrips[cb.method]!.count > 500 { roundTrips[cb.method]!.removeFirst(100) }
        } else if let err = msg["error"] as? String {
            NSLog("[lsp] %@ failed: %@", cb.method, err)
        }
        cb.done(msg["cancelled"] != nil ? nil : (msg["result"] is NSNull ? nil : msg["result"]))
    }

    private func terminated(_ proc: Process) {
        guard proc === process else { return }
        process = nil
        input = nil
        failAll()
        guard !stopping else { return }
        // Restart, but give up after repeated crashes in a short time.
        let now = Date()
        restarts = restarts.filter { now.timeIntervalSince($0) < 60 } + [now]
        if restarts.count <= 3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.start() }
        } else {
            NSLog("[lsp] language process keeps crashing; code intelligence disabled")
        }
    }

    private func failAll() {
        let pending = callbacks
        callbacks = [:]
        pending.values.forEach { $0.done(nil) }
    }

    private static func readLoop(fd: Int32, deliver: @escaping ([String: Any]) -> Void) {
        let capacity = 256 * 1024
        let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        defer { chunk.deallocate() }
        var pending = Data()
        while true {
            let n = read(fd, chunk, capacity)
            if n < 0 { if errno == EINTR { continue } else { break } }
            if n == 0 { break }
            pending.append(chunk, count: n)
            var start = pending.startIndex
            while let nl = pending[start...].firstIndex(of: 0x0A) {
                if let obj = try? JSONSerialization.jsonObject(with: pending[start..<nl]) as? [String: Any] {
                    deliver(obj)
                }
                start = pending.index(after: nl)
            }
            if start > pending.startIndex { pending = Data(pending[start...]) }
        }
    }
}
