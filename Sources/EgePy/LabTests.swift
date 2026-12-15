import AppKit
import Combine
import SwiftUI

// MARK: - Model (<file>.egepy-tests.json next to the program)

struct LabTestOptions: Codable, Equatable {
    var ignoreTrailingWhitespace = true
    /// input() prompts ("Enter a number: ") are left out of the output.
    var ignorePrompts = true
    /// Default per-test time limit, seconds.
    var timeout: Double = 5
    /// Off by default: programs that write files must not trip over each other.
    var parallel = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ignoreTrailingWhitespace = try c.decodeIfPresent(Bool.self, forKey: .ignoreTrailingWhitespace) ?? true
        ignorePrompts = try c.decodeIfPresent(Bool.self, forKey: .ignorePrompts) ?? true
        timeout = try c.decodeIfPresent(Double.self, forKey: .timeout) ?? 5
        parallel = try c.decodeIfPresent(Bool.self, forKey: .parallel) ?? false
    }
}

struct LabTestCase: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// One line per input() call.
    var input: String
    var expected: String
    /// nil: the file's default.
    var timeout: Double?
    /// Optional random.seed() value applied before the program starts.
    var seed: String?

    init(name: String, input: String = "", expected: String = "", timeout: Double? = nil, seed: String? = nil) {
        self.name = name
        self.input = input
        self.expected = expected
        self.timeout = timeout
        self.seed = seed
    }

    enum CodingKeys: String, CodingKey { case name, input, expected, timeout, seed }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Test"
        input = try c.decodeIfPresent(String.self, forKey: .input) ?? ""
        expected = try c.decodeIfPresent(String.self, forKey: .expected) ?? ""
        timeout = try c.decodeIfPresent(Double.self, forKey: .timeout)
        seed = try c.decodeIfPresent(String.self, forKey: .seed)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(input, forKey: .input)
        try c.encode(expected, forKey: .expected)
        try c.encodeIfPresent(timeout, forKey: .timeout)
        if let seed, !seed.trimmingCharacters(in: .whitespaces).isEmpty { try c.encode(seed, forKey: .seed) }
    }

    /// The input box, one entry per line (a final newline adds no empty input).
    var inputLines: [String] {
        var lines = input.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    var effectiveSeed: String? {
        guard let s = seed?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        return s
    }
}

struct LabTestFile: Codable {
    var version = 1
    var options = LabTestOptions()
    var tests: [LabTestCase] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        options = try c.decodeIfPresent(LabTestOptions.self, forKey: .options) ?? LabTestOptions()
        tests = try c.decodeIfPresent([LabTestCase].self, forKey: .tests) ?? []
    }

    /// lab.py -> lab.egepy-tests.json
    static func url(for program: URL) -> URL {
        program.deletingPathExtension().appendingPathExtension("egepy-tests.json")
    }
}

// MARK: - Results

enum LabStatus: Equatable {
    case notRun, queued, running, passed, failed, error, timeout

    var symbol: String {
        switch self {
        case .notRun: return "circle"
        case .queued: return "clock"
        case .running: return "circle.dotted"
        case .passed: return "checkmark.circle.fill"
        case .failed: return "xmark.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        case .timeout: return "timer"
        }
    }

    var color: Color {
        switch self {
        case .passed: return .green
        case .failed: return .red
        case .error, .timeout: return .orange
        default: return .secondary
        }
    }

    var title: String {
        switch self {
        case .notRun: return "Not run"
        case .queued: return "Waiting"
        case .running: return "Running…"
        case .passed: return "Passed"
        case .failed: return "Failed"
        case .error: return "Error"
        case .timeout: return "Timed out"
        }
    }
}

struct DiffLine: Hashable, Identifiable {
    enum Kind { case same, expected, actual }
    let id: Int
    let kind: Kind
    let text: String
}

struct LabResult: Equatable {
    var status: LabStatus = .notRun
    var actual = ""
    var stderr = ""
    var duration: Double = 0
    /// Why it did not pass, in plain words (timeout, input overrun, crash).
    var message: String?
    /// Passed or not, something worth knowing (unused input lines).
    var warning: String?
    var diff: [DiffLine] = []
}

/// What one harness run produced.
struct LabRawRun {
    var stdout = ""
    var stderr = ""
    var status: Int32 = 0
    var signaled = false
    var timedOut = false
    var truncated = false
    var duration: Double = 0
    var inputCalls = 0
    var inputLines = 0
    var uncaught: String?
}

enum LabCompare {
    /// \r\n -> \n; optionally drops trailing spaces of every line and
    /// trailing empty lines.
    static func normalize(_ text: String, ignoreTrailingWhitespace: Bool) -> String {
        let t = text.replacingOccurrences(of: "\r\n", with: "\n")
        guard ignoreTrailingWhitespace else { return t }
        var lines = t.components(separatedBy: "\n").map { line -> String in
            var s = Substring(line)
            while let last = s.last, last == " " || last == "\t" || last == "\r" { s = s.dropLast() }
            return String(s)
        }
        while lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    /// Line diff (LCS); expected lines first where they differ.
    static func diff(expected: String, actual: String) -> [DiffLine] {
        let a = expected.components(separatedBy: "\n")
        let b = actual.components(separatedBy: "\n")
        var out: [DiffLine] = []
        func add(_ kind: DiffLine.Kind, _ text: String) { out.append(DiffLine(id: out.count, kind: kind, text: text)) }
        guard a.count * b.count <= 4_000_000 else {        // huge: no alignment, just both sides
            a.forEach { add(.expected, $0) }
            b.forEach { add(.actual, $0) }
            return out
        }
        let n = a.count, m = b.count
        var lcs = [[Int32]](repeating: [Int32](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                lcs[i][j] = a[i] == b[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
            }
        }
        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] {
                add(.same, a[i]); i += 1; j += 1
            } else if j >= m || (i < n && lcs[i + 1][j] >= lcs[i][j + 1]) {
                add(.expected, a[i]); i += 1
            } else {
                add(.actual, b[j]); j += 1
            }
        }
        return out
    }

    static func ordinal(_ n: Int) -> String {
        let suffix: String
        switch (n % 100, n % 10) {
        case (11...13, _): suffix = "th"
        case (_, 1): suffix = "st"
        case (_, 2): suffix = "nd"
        case (_, 3): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }

    static func plural(_ n: Int, _ word: String) -> String { n == 1 ? "1 \(word)" : "\(n) \(word)s" }

    static func evaluate(_ raw: LabRawRun, test: LabTestCase, options: LabTestOptions, timeout: Double) -> LabResult {
        var r = LabResult()
        r.actual = raw.stdout
        r.stderr = raw.stderr
        r.duration = raw.duration
        let overrun = raw.uncaught == "EOFError" && raw.inputCalls > raw.inputLines
        if raw.timedOut {
            r.status = .timeout
            r.message = "Stopped after \(timeout.formatted()) s. An endless loop, or a program waiting for something?"
        } else if overrun {
            r.status = .error
            r.message = "The test gave \(plural(raw.inputLines, "input")), but the program asked for a "
                + "\(ordinal(raw.inputLines + 1)) one. Add more lines to the test's input."
        } else if raw.uncaught != nil || raw.status != 0 || raw.signaled {
            r.status = .error
            if let exc = raw.uncaught {
                r.message = "The program stopped with \(exc)."
            } else if raw.signaled {
                r.message = "The program was killed by signal \(raw.status)."
            } else {
                r.message = "The program exited with code \(raw.status)."
            }
        } else {
            let e = normalize(test.expected, ignoreTrailingWhitespace: options.ignoreTrailingWhitespace)
            let a = normalize(raw.stdout, ignoreTrailingWhitespace: options.ignoreTrailingWhitespace)
            r.status = e == a ? .passed : .failed
        }
        if r.status == .failed || r.status == .error || r.status == .timeout {
            r.diff = diff(expected: normalize(test.expected, ignoreTrailingWhitespace: options.ignoreTrailingWhitespace),
                          actual: normalize(raw.stdout, ignoreTrailingWhitespace: options.ignoreTrailingWhitespace))
        }
        if raw.truncated { r.warning = "The output was cut at 1 MB." }
        if (r.status == .passed || r.status == .failed) && raw.inputCalls < raw.inputLines {
            r.warning = "Only \(raw.inputCalls) of the \(plural(raw.inputLines, "input line")) were used."
        }
        return r
    }
}

// MARK: - Running one test (separate process, never the Shell's)

final class LabTestProcess {
    static let outputLimit = 1 << 20

    private let process = Process()
    private let lock = NSLock()
    private var timedOut = false
    private var finished = false

    /// Starts the harness; `completion` runs on the main queue.
    init?(python: URL, harness: URL, file: URL, test: LabTestCase, options: LabTestOptions,
          completion: @escaping (LabRawRun) -> Void) {
        let lines = test.inputLines
        let timeout = test.timeout ?? options.timeout
        let report = FileManager.default.temporaryDirectory
            .appendingPathComponent("egepy-test-\(UUID().uuidString).json")
        var args = BackendProcess.launchFlags + ["-u", "-c", BackendProcess.boot, harness.path,
                                                 "--input-lines", String(lines.count),
                    "--report", report.path]
        if options.ignorePrompts { args.append("--hide-prompts") }
        if let seed = test.effectiveSeed { args += ["--seed", seed] }
        args.append(file.path)
        process.executableURL = python
        process.arguments = args
        process.currentDirectoryURL = file.deletingLastPathComponent()
        var env = ProcessInfo.processInfo.environment
        for key in env.keys where key.hasPrefix("PYTHON") { env.removeValue(forKey: key) }
        env["PYTHONIOENCODING"] = "utf-8"
        env["EGEPY"] = "1"
        env["EGEPY_TEST"] = "1"
        env["MPLBACKEND"] = "Agg"                 // plots never open windows during tests
        env["EGEPY_SITE_PACKAGES"] = PackageManager.sitePackages.path
        FileLimits.restoreEnvironment(&env)
        process.environment = env
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        let group = DispatchGroup()
        // Each reader thread writes only its own variables; they are read
        // after group.notify (the group orders the accesses).
        var out = Data(), err = Data(), outCut = false, errCut = false
        func drain(_ pipe: Pipe, into keep: @escaping (Data, Bool) -> Void) {
            group.enter()
            let fd = pipe.fileHandleForReading.fileDescriptor
            Thread {
                var collected = Data()
                var cut = false
                let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 65536)
                defer { buffer.deallocate() }
                while true {
                    let n = read(fd, buffer, 65536)
                    if n < 0 { if errno == EINTR { continue } else { break } }
                    if n == 0 { break }
                    if collected.count < Self.outputLimit {
                        collected.append(buffer, count: min(n, Self.outputLimit - collected.count))
                        if collected.count >= Self.outputLimit { cut = true }
                    }
                }
                keep(collected, cut)
                group.leave()
            }.start()
        }
        drain(stdout) { out = $0; outCut = $1 }
        drain(stderr) { err = $0; errCut = $1 }
        group.enter()
        process.terminationHandler = { _ in group.leave() }
        let started = Date()
        do {
            try process.run()
        } catch {
            return nil
        }
        let pid = process.processIdentifier
        // Input: written off the main thread, then closed (EOF after the last line).
        let data = Data(lines.map { $0 + "\n" }.joined().utf8)
        DispatchQueue.global().async {
            try? stdin.fileHandleForWriting.write(contentsOf: data)
            try? stdin.fileHandleForWriting.close()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let alive = !self.finished
            if alive { self.timedOut = true }
            self.lock.unlock()
            if alive { Self.kill(pid) }
        }
        group.notify(queue: .main) { [self] in
            lock.lock()
            finished = true
            let wasTimedOut = timedOut
            lock.unlock()
            var raw = LabRawRun()
            raw.stdout = String(decoding: out, as: UTF8.self)
            raw.stderr = String(decoding: err, as: UTF8.self)
            raw.status = process.terminationStatus
            raw.signaled = process.terminationReason == .uncaughtSignal
            raw.timedOut = wasTimedOut
            raw.truncated = outCut || errCut
            raw.duration = Date().timeIntervalSince(started)
            raw.inputLines = lines.count
            if let d = try? Data(contentsOf: report),
               let json = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                raw.inputCalls = json["input_calls"] as? Int ?? 0
                raw.uncaught = json["uncaught"] as? String
            }
            try? FileManager.default.removeItem(at: report)
            completion(raw)
        }
    }

    /// The whole process group (the harness made itself its leader).
    private static func kill(_ pid: pid_t) {
        if Darwin.kill(-pid, SIGKILL) != 0 { Darwin.kill(pid, SIGKILL) }
    }

    func cancel() {
        lock.lock()
        let alive = !finished
        lock.unlock()
        if alive { Self.kill(process.processIdentifier) }
    }
}

// MARK: - Tests of one program file

final class LabTestsController: ObservableObject {
    let program: URL
    @Published var data = LabTestFile() { didSet { if !loading { scheduleSave() } } }
    @Published private(set) var results: [UUID: LabResult] = [:]
    @Published var selection: UUID?
    @Published private(set) var isRunning = false
    @Published private(set) var loadError: String?
    /// Saves the program (and its folder's modules) before running; false cancels.
    var prepare: (() async -> Bool)?
    var onFinished: ((LabTestsController) -> Void)?

    private let python: URL
    private let harness: URL
    private var loading = false
    private var saveWork: DispatchWorkItem?
    private var queue: [UUID] = []
    private var running: [UUID: LabTestProcess] = [:]

    init(program: URL, python: URL, harness: URL) {
        self.program = program
        self.python = python
        self.harness = harness
        reload()
    }

    var fileURL: URL { LabTestFile.url(for: program) }
    var tests: [LabTestCase] { data.tests }

    func reload() {
        loading = true
        defer { loading = false }
        loadError = nil
        guard let d = try? Data(contentsOf: fileURL) else { data = LabTestFile(); return }
        do {
            data = try JSONDecoder().decode(LabTestFile.self, from: d)
        } catch {
            data = LabTestFile()
            loadError = "\(fileURL.lastPathComponent) could not be read: \(error.localizedDescription)"
        }
    }

    // MARK: Editing

    func index(of id: UUID) -> Int? { data.tests.firstIndex { $0.id == id } }

    func update(_ id: UUID, _ change: (inout LabTestCase) -> Void) {
        guard let i = index(of: id) else { return }
        change(&data.tests[i])
        if results[id] != nil, results[id]?.status != .running, results[id]?.status != .queued {
            results[id]?.status = .notRun            // edited: the old verdict no longer applies
        }
    }

    @discardableResult
    func addTest(name: String? = nil, input: String = "", expected: String = "", seed: String? = nil) -> UUID {
        let test = LabTestCase(name: name ?? "Test \(data.tests.count + 1)", input: input, expected: expected, seed: seed)
        data.tests.append(test)
        selection = test.id
        return test.id
    }

    func duplicate(_ id: UUID) {
        guard let i = index(of: id) else { return }
        var copy = data.tests[i]
        copy.id = UUID()
        copy.name += " copy"
        data.tests.insert(copy, at: i + 1)
        selection = copy.id
    }

    func remove(_ id: UUID) {
        guard let i = index(of: id) else { return }
        running[id]?.cancel()
        data.tests.remove(at: i)
        results[id] = nil
        if selection == id { selection = data.tests.indices.contains(i) ? data.tests[i].id : data.tests.last?.id }
    }

    // MARK: Saving

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        // No file for a program that never had tests.
        if data.tests.isEmpty && !FileManager.default.fileExists(atPath: fileURL.path) { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let d = try? encoder.encode(data) else { return }
        try? d.write(to: fileURL, options: .atomic)
    }

    // MARK: Running

    var summary: String {
        let done = data.tests.compactMap { results[$0.id]?.status }.filter { ![.notRun, .queued, .running].contains($0) }
        guard !done.isEmpty else { return data.tests.isEmpty ? "" : LabCompare.plural(data.tests.count, "test") }
        let passed = done.filter { $0 == .passed }.count
        return "\(passed)/\(data.tests.count) passed"
    }

    var counts: (passed: Int, failed: Int, total: Int) {
        let statuses = data.tests.compactMap { results[$0.id]?.status }
        let passed = statuses.filter { $0 == .passed }.count
        let failed = statuses.filter { [.failed, .error, .timeout].contains($0) }.count
        return (passed, failed, data.tests.count)
    }

    func run(_ ids: [UUID]? = nil) {
        guard !isRunning else { return }
        let list = ids ?? data.tests.map(\.id)
        guard !list.isEmpty else { return }
        isRunning = true
        Task { @MainActor in
            saveNow()
            if let prepare, !(await prepare()) { isRunning = false; return }
            for id in list { results[id] = LabResult(status: .queued) }
            queue = list
            pump()
        }
    }

    func stop() {
        queue.forEach { results[$0] = LabResult() }
        queue = []
        running.values.forEach { $0.cancel() }
    }

    private func pump() {
        let limit = data.options.parallel ? min(4, max(1, ProcessInfo.processInfo.activeProcessorCount)) : 1
        while running.count < limit, !queue.isEmpty {
            let id = queue.removeFirst()
            guard let test = data.tests.first(where: { $0.id == id }) else { continue }
            let options = data.options
            results[id] = LabResult(status: .running)
            let p = LabTestProcess(python: python, harness: harness, file: program, test: test, options: options) {
                [weak self] raw in
                guard let self else { return }
                self.running[id] = nil
                if self.data.tests.contains(where: { $0.id == id }) {
                    self.results[id] = LabCompare.evaluate(raw, test: test, options: options,
                                                           timeout: test.timeout ?? options.timeout)
                }
                self.pump()
            }
            if let p {
                running[id] = p
            } else {
                results[id] = LabResult(status: .error, message: "Python could not be started.")
            }
        }
        if running.isEmpty && queue.isEmpty && isRunning {
            isRunning = false
            onFinished?(self)
        }
    }
}

// MARK: - Tests panel

struct TestsPanel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if let tests = model.labTests {
                TestsContent(model: model, tests: tests)
            } else {
                PanelHeader(title: "Tests", symbol: "checkmark.diamond")
                placeholder(model.active == nil ? "No file open"
                            : "Save the file to add tests. Tests are stored next to it.")
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct TestsContent: View {
    @ObservedObject var model: AppModel
    @ObservedObject var tests: LabTestsController

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "Tests", symbol: "checkmark.diamond") {
                Text(tests.summary)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if tests.isRunning {
                    HeaderButton(symbol: "stop.fill", help: "Stop Tests") { tests.stop() }
                } else {
                    HeaderButton(symbol: "play.fill", help: "Run All Tests (⌘U)") { model.runTests() }
                        .disabled(tests.tests.isEmpty)
                }
                HeaderButton(symbol: "plus", help: "Add Test") { tests.addTest() }
                HeaderButton(symbol: "square.and.arrow.down.on.square", help: "Save Last Run as Test…") {
                    model.saveLastRunAsTest()
                }
                optionsMenu
            }
            if let error = tests.loadError {
                Text(error).font(.system(size: 11)).foregroundStyle(.red).padding(8)
            }
            if tests.tests.isEmpty {
                emptyState
            } else {
                VSplitView {
                    list.frame(minHeight: 70, idealHeight: 130)
                    detail.frame(minHeight: 120, maxHeight: .infinity)
                }
            }
        }
    }

    private var optionsMenu: some View {
        Menu {
            Toggle("Ignore input() Prompts in Output", isOn: Binding(
                get: { tests.data.options.ignorePrompts }, set: { tests.data.options.ignorePrompts = $0 }))
            Toggle("Ignore Trailing Whitespace", isOn: Binding(
                get: { tests.data.options.ignoreTrailingWhitespace },
                set: { tests.data.options.ignoreTrailingWhitespace = $0 }))
            Toggle("Run Tests in Parallel", isOn: Binding(
                get: { tests.data.options.parallel }, set: { tests.data.options.parallel = $0 }))
            Picker("Default Time Limit", selection: Binding(
                get: { tests.data.options.timeout }, set: { tests.data.options.timeout = $0 })) {
                ForEach([1.0, 2, 5, 10, 30, 60], id: \.self) { Text("\($0.formatted()) s").tag($0) }
            }
            Divider()
            Button("Reveal Test File in Finder") {
                tests.saveNow()
                NSWorkspace.shared.activateFileViewerSelecting([tests.fileURL])
            }
        } label: {
            Image(systemName: "gearshape").font(.system(size: 11))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Test Options")
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.diamond")
                .font(.system(size: 26))
                .foregroundStyle(.tertiary)
            Text("No tests for \(tests.program.lastPathComponent) yet")
                .font(.system(size: 12, weight: .medium))
            Text("A test gives the program its input lines and checks what it prints.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack {
                Button("Add First Test") { tests.addTest() }
                    .keyboardShortcut(.defaultAction)
                Button("Save Last Run as Test…") { model.saveLastRunAsTest() }
            }
            .controlSize(.small)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        List(selection: Binding(get: { tests.selection }, set: { tests.selection = $0 })) {
            ForEach(tests.tests) { test in
                let result = tests.results[test.id] ?? LabResult()
                HStack(spacing: 6) {
                    Group {
                        if result.status == .running {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: result.status.symbol).foregroundStyle(result.status.color)
                        }
                    }
                    .frame(width: 14)
                    .help(result.status.title)
                    Text(test.name).lineLimit(1)
                    if result.warning != nil {
                        Image(systemName: "exclamationmark.bubble").foregroundStyle(.yellow).help(result.warning ?? "")
                    }
                    Spacer()
                    if [.passed, .failed, .error].contains(result.status) {
                        Text("\(Int((result.duration * 1000).rounded())) ms")
                            .font(.system(size: 10)).foregroundStyle(.tertiary).monospacedDigit()
                    }
                    Button { tests.run([test.id]) } label: { Image(systemName: "play.circle") }
                        .buttonStyle(.borderless)
                        .disabled(tests.isRunning)
                        .help("Run This Test")
                }
                .font(.system(size: 12))
                .tag(test.id)
                .contextMenu {
                    Button("Run") { tests.run([test.id]) }.disabled(tests.isRunning)
                    Button("Duplicate") { tests.duplicate(test.id) }
                    Divider()
                    Button("Delete") { tests.remove(test.id) }
                }
            }
            .onDelete { rows in rows.map { tests.tests[$0].id }.forEach(tests.remove) }
        }
        .listStyle(.plain)
        .onDeleteCommand { if let id = tests.selection { tests.remove(id) } }
    }

    @ViewBuilder private var detail: some View {
        if let id = tests.selection, let test = tests.tests.first(where: { $0.id == id }) {
            TestDetail(tests: tests, test: test, result: tests.results[id] ?? LabResult())
        } else {
            Text("Select a test")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct TestDetail: View {
    @ObservedObject var tests: LabTestsController
    @ObservedObject var assist = AssistSettings.shared
    let test: LabTestCase
    let result: LabResult

    private func binding<T>(_ key: WritableKeyPath<LabTestCase, T>) -> Binding<T> {
        Binding(get: { tests.tests.first { $0.id == test.id }?[keyPath: key] ?? test[keyPath: key] },
                set: { value in tests.update(test.id) { $0[keyPath: key] = value } })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField("Name", text: binding(\.name))
                        .textFieldStyle(.roundedBorder)
                    TextField("Seed", text: Binding(get: { test.seed ?? "" },
                                                    set: { v in tests.update(test.id) { $0.seed = v.isEmpty ? nil : v } }))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 70)
                        .help("Optional: random.seed(value) before the program starts")
                    TextField("\(tests.data.options.timeout.formatted()) s", text: Binding(
                        get: { test.timeout.map { $0.formatted() } ?? "" },
                        set: { v in tests.update(test.id) { $0.timeout = Double(v.replacingOccurrences(of: ",", with: ".")) } }))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 56)
                        .help("Time limit in seconds (empty: the default)")
                }
                resultView
                field("Input – one line per input()", binding(\.input), height: 64)
                field("Expected output", binding(\.expected), height: 84)
            }
            .padding(10)
        }
    }

    private func field(_ title: String, _ text: Binding<String>, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            TextEditor(text: text)
                .font(.system(size: 12, design: .monospaced))
                .frame(height: height)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(nsColor: .separatorColor)))
        }
    }

    @ViewBuilder private var resultView: some View {
        if result.status != .notRun {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: result.status.symbol).foregroundStyle(result.status.color)
                    Text(result.status.title).font(.system(size: 12, weight: .semibold))
                    if result.status == .passed { Text("Output matches.").font(.system(size: 11)).foregroundStyle(.secondary) }
                }
                // Pro mode: no friendly explanation, just the status and the traceback.
                if let message = result.message, assist.isOn(.explanations) {
                    Text(message).font(.system(size: 11)).textSelection(.enabled)
                }
                if let warning = result.warning {
                    Label(warning, systemImage: "exclamationmark.bubble")
                        .font(.system(size: 11)).foregroundStyle(.orange)
                }
                if !result.diff.isEmpty {
                    HStack(spacing: 10) {
                        legend("−", "expected", .red)
                        legend("+", "actual output", .green)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(result.diff) { line in diffRow(line) }
                    }
                    .padding(4)
                    .background(Color(nsColor: .textBackgroundColor))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(nsColor: .separatorColor)))
                }
                if !result.stderr.isEmpty {
                    Text("Error output").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    Text(result.stderr)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func legend(_ mark: String, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Text(mark).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(color)
            Text(text).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    private func diffRow(_ line: DiffLine) -> some View {
        let (mark, color): (String, Color) = {
            switch line.kind {
            case .same: return (" ", .clear)
            case .expected: return ("−", .red)
            case .actual: return ("+", .green)
            }
        }()
        return HStack(spacing: 6) {
            Text(mark).foregroundStyle(color == .clear ? .secondary : color).frame(width: 10)
            Text(line.text.isEmpty ? " " : visibleTrailingSpaces(line.text))
                .foregroundStyle(line.kind == .same ? .secondary : .primary)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .font(.system(size: 11.5, design: .monospaced))
        .padding(.horizontal, 3)
        .background(color.opacity(line.kind == .same ? 0 : 0.14))
    }

    /// Trailing spaces are shown as "·" so an invisible difference is visible.
    private func visibleTrailingSpaces(_ s: String) -> String {
        let body = s.reversed().drop { $0 == " " }
        let spaces = s.count - body.count
        return spaces == 0 ? s : String(body.reversed()) + String(repeating: "·", count: spaces)
    }
}
