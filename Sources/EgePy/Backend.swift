import Foundation
import Darwin

/// Kind of text shown in the shell.
enum StreamKind: Equatable {
    case stdout, stderr, info
}

enum BackendEvent {
    case output(StreamKind, String)
    case message([String: Any])
    /// Process ended: exit status (or signal number when `signaled`).
    case terminated(status: Int32, signaled: Bool)

    var cost: Int {
        if case .output(_, let s) = self { return s.utf8.count }
        return 64
    }
}

/// Thread-safe, ordered queue between the backend reader threads and the UI.
///
/// The UI drains it with a per-frame budget, so a print flood can never block
/// the main thread. When too much is pending the reader threads block, which
/// in turn blocks the Python process on its pipe write (natural backpressure,
/// bounded memory). Stop still works because it kills the process.
final class EventQueue {
    private let cond = NSCondition()
    private var items: [BackendEvent] = []
    private var head = 0
    private var pendingCost = 0
    private var closed = false
    private let maxPending = 4 * 1024 * 1024

    func push(_ event: BackendEvent) {
        cond.lock()
        defer { cond.unlock() }
        while !closed && pendingCost > maxPending { cond.wait() }
        if closed { return }
        if case .output(let kind, let text) = event,
           items.count > head,
           case .output(let lastKind, let lastText) = items[items.count - 1],
           lastKind == kind, lastText.utf8.count < 256 * 1024 {
            items[items.count - 1] = .output(kind, lastText + text)
        } else {
            items.append(event)
        }
        pendingCost += event.cost
    }

    /// Takes events in order until roughly `budget` bytes of output are taken.
    func take(budget: Int) -> [BackendEvent] {
        cond.lock()
        defer { cond.unlock() }
        var result: [BackendEvent] = []
        var used = 0
        while head < items.count && used < budget {
            let event = items[head]
            if case .output(let kind, let text) = event, used + text.utf8.count > budget, text.count > 1 {
                // Split a big chunk; leave the rest for the next frame.
                let room = max(1024, budget - used)
                let idx = text.index(text.startIndex, offsetBy: room, limitedBy: text.endIndex) ?? text.endIndex
                let first = String(text[..<idx])
                let rest = String(text[idx...])
                result.append(.output(kind, first))
                used += first.utf8.count
                pendingCost -= first.utf8.count
                if rest.isEmpty { head += 1 } else { items[head] = .output(kind, rest) }
                break
            }
            result.append(event)
            used += event.cost
            pendingCost -= event.cost
            head += 1
        }
        if head > 512 && head * 2 > items.count {
            items.removeFirst(head)
            head = 0
        }
        if !result.isEmpty { cond.broadcast() }
        return result
    }

    /// Bytes of output waiting for the UI (above 4 MB the readers wait).
    var pendingBytes: Int {
        cond.lock(); defer { cond.unlock() }
        return pendingCost
    }

    var isEmpty: Bool {
        cond.lock(); defer { cond.unlock() }
        return head >= items.count
    }

    /// Drops everything and releases blocked producers for good.
    func close() {
        cond.lock()
        closed = true
        items = []
        head = 0
        pendingCost = 0
        cond.broadcast()
        cond.unlock()
    }
}

/// One Python backend process (see Resources/Backend/egepy_backend.py).
final class BackendProcess {
    let queue = EventQueue()
    let runPath: URL?
    let isDebug: Bool
    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    /// Commands are written here, never on the main thread: a write blocks
    /// while the pipe is full, and the UI (and its Stop button) must not wait
    /// for the backend. Serial, so the order of commands is kept.
    private let writer = DispatchQueue(label: "egepy.backend.commands")
    private let pendingLock = NSLock()
    private var pendingWrites = 0

    init(python: URL, script: URL, runPath: URL?, workingDirectory: URL,
         debug: Bool = false, breakpoints: [String: [Any]] = [:], roots: [String] = [],
         runTo: (path: String, line: Int)? = nil, watches: [String] = [], expressions: Bool = false) {
        self.runPath = runPath
        self.isDebug = debug && runPath != nil
        process.executableURL = python
        // -I: isolated (ignore PYTHON* env and user site), -B: never write
        // .pyc into the signed app bundle, -X utf8: UTF-8 everywhere.
        var args = Self.launchFlags + ["-c", Self.boot, script.path]
        if let runPath {
            args += [debug ? "--debug" : "--run", runPath.path]
            if debug && !breakpoints.isEmpty,
               let json = try? JSONSerialization.data(withJSONObject: breakpoints),
               let text = String(data: json, encoding: .utf8) {
                args += ["--bp-json", text]
            }
            for root in roots { args += ["--root", root] }
            if debug && expressions { args.append("--expressions") }
            if debug, let runTo,
               let json = try? JSONSerialization.data(withJSONObject: ["path": runTo.path, "line": runTo.line]),
               let text = String(data: json, encoding: .utf8) {
                args += ["--run-to-json", text]
            }
        }
        if !watches.isEmpty, let json = try? JSONSerialization.data(withJSONObject: watches),
           let text = String(data: json, encoding: .utf8) {
            args += ["--watches-json", text]
        }
        process.arguments = args
        process.currentDirectoryURL = workingDirectory
        var env = ProcessInfo.processInfo.environment
        for key in env.keys where key.hasPrefix("PYTHON") { env.removeValue(forKey: key) }
        env["PYTHONIOENCODING"] = "utf-8"
        env["TERM"] = "dumb"
        env["EGEPY"] = "1"
        env["EGEPY_SITE_PACKAGES"] = PackageManager.sitePackages.path
        FileLimits.restoreEnvironment(&env)
        process.environment = env
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
    }

    /// How a user program's Python starts - in the program's folder, like
    /// `python3 main.py` (no -P "safe path"), so Python's own startup-folder
    /// checks behave as for the user's script. `boot` first takes that folder
    /// off sys.path (EgePy's imports never see the user's files); the backend
    /// puts it back in front before running the program. Tests/egepy_launch.py
    /// starts it the same way.
    /// -E: ignore PYTHON* variables, -s: no user site, -B: no .pyc in the bundle.
    static let launchFlags = ["-E", "-s", "-B", "-X", "utf8"]
    /// EGEPY_NOFILE (FileLimits): the open file limit EgePy was started with,
    /// put back before anything else runs; the variable leaves no trace and
    /// `resource` is taken out of sys.modules again (it is not loaded at startup).
    static let boot = "import sys,os\n_v=os.environ.pop('EGEPY_NOFILE',None)\n"
        + "if _v:\n import resource as _r;_r.setrlimit(_r.RLIMIT_NOFILE,(int(_v),_r.getrlimit(_r.RLIMIT_NOFILE)[1]));"
        + "del sys.modules['resource'],_r\ndel _v\n"
        + "sys.path.pop(0);B=sys.argv[1];sys.argv=sys.argv[1:];"
        + "exec(compile(open(B,'rb').read(),B,'exec'),{'__name__':'__main__','__file__':B})"

    var pid: pid_t { process.processIdentifier }

    func start() throws {
        let group = DispatchGroup()
        group.enter() // termination
        group.enter() // event stream EOF
        group.enter() // diagnostics EOF
        process.terminationHandler = { _ in group.leave() }
        try process.run()

        let eventsFD = stdoutPipe.fileHandleForReading.fileDescriptor
        let diagFD = stderrPipe.fileHandleForReading.fileDescriptor
        let queue = self.queue
        let t1 = Thread { BackendProcess.readEvents(fd: eventsFD, into: queue); group.leave() }
        t1.name = "egepy.backend.events"
        t1.start()
        let t2 = Thread { BackendProcess.readDiagnostics(fd: diagFD, into: queue); group.leave() }
        t2.name = "egepy.backend.diag"
        t2.start()

        let process = self.process
        group.notify(queue: .global()) {
            let signaled = process.terminationReason == .uncaughtSignal
            queue.push(.terminated(status: process.terminationStatus, signaled: signaled))
        }
    }

    func send(_ command: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: command) else { return }
        data.append(0x0A)
        let handle = stdinPipe.fileHandleForWriting
        pendingLock.withLock { pendingWrites += 1 }
        writer.async { [pendingLock] in
            try? handle.write(contentsOf: data)
            pendingLock.withLock { self.pendingWrites -= 1 }
        }
    }

    /// Ctrl+C: KeyboardInterrupt in the user program (and its children).
    /// Never ahead of a command sent before it: with commands still being
    /// written it waits behind them (Stop never waits).
    func interrupt() {
        guard process.isRunning else { return }
        let pid = self.pid
        let deliver = { if Darwin.kill(-pid, SIGINT) != 0 { Darwin.kill(pid, SIGINT) } }
        if pendingLock.withLock({ pendingWrites == 0 }) { deliver() } else { writer.async(execute: deliver) }
    }

    /// Kills the process group and discards any queued output.
    func terminate() {
        queue.close()
        let handle = stdinPipe.fileHandleForWriting
        // Closed on the writer queue: a write still waiting there ends with
        // EPIPE once the process is dead, and never hits a reused descriptor.
        writer.async { try? handle.close() }
        guard process.isRunning else { return }
        Darwin.kill(-pid, SIGKILL)
        Darwin.kill(pid, SIGKILL)
    }

    // MARK: - Reader threads

    private static func readEvents(fd: Int32, into queue: EventQueue) {
        let capacity = 256 * 1024
        let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        defer { chunk.deallocate() }
        var pending = Data()
        while true {
            let n = read(fd, chunk, capacity)
            if n < 0 { if errno == EINTR { continue } else { break } }
            if n == 0 { break }
            pending.append(chunk, count: n)
            var lineStart = pending.startIndex
            while let nl = pending[lineStart...].firstIndex(of: 0x0A) {
                handleLine(pending[lineStart..<nl], queue: queue)
                lineStart = pending.index(after: nl)
            }
            if lineStart > pending.startIndex {
                pending = Data(pending[lineStart...])
            }
        }
    }

    private static func handleLine(_ line: Data, queue: EventQueue) {
        guard !line.isEmpty,
              let obj = try? JSONSerialization.jsonObject(with: line),
              let msg = obj as? [String: Any],
              let type = msg["t"] as? String else { return }
        if type == "out" {
            let text = msg["d"] as? String ?? ""
            let kind: StreamKind
            switch msg["s"] as? String {
            case "stderr": kind = .stderr
            case "info": kind = .info
            default: kind = .stdout
            }
            queue.push(.output(kind, text))
        } else {
            queue.push(.message(msg))
        }
    }

    private static func readDiagnostics(fd: Int32, into queue: EventQueue) {
        let capacity = 64 * 1024
        let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
        defer { chunk.deallocate() }
        while true {
            let n = read(fd, chunk, capacity)
            if n < 0 { if errno == EINTR { continue } else { break } }
            if n == 0 { break }
            let text = String(decoding: UnsafeBufferPointer(start: chunk, count: n), as: UTF8.self)
            queue.push(.output(.stderr, text))
        }
    }
}
