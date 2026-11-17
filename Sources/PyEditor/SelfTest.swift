import AppKit

/// End-to-end regression test of the real app, driven from the command line:
///
///   PYEDITOR_SELFTEST=/tmp/result.txt PyEditor.app/Contents/MacOS/PyEditor \
///       -shellMaxLines 5000 -clearShellOnRun YES
///
/// (`-key value` launch arguments override settings without persisting them.)
/// Covers open/save, Run, stdout/stderr order, input(), the REPL, the Shell
/// line limit, clear-on-Run, copy, Stop (while running and while in input()).
/// Writes PASS/FAIL lines to the result file and quits. Inactive unless the
/// environment variable is set; it never touches the user's last-opened file.
final class SelfTest {
    static var isActive: Bool { ProcessInfo.processInfo.environment["PYEDITOR_SELFTEST"] != nil }

    private static var current: SelfTest?
    private let model: AppModel
    private let output: URL
    private let started = Date()
    private var log: [String] = []
    private var failures = 0

    private var events: [String] = []
    private var cursor = 0
    private var waiter: (type: String, cont: CheckedContinuation<Void, Never>)?

    static func startIfRequested(model: AppModel) {
        guard let path = ProcessInfo.processInfo.environment["PYEDITOR_SELFTEST"] else { return }
        let test = SelfTest(model: model, output: URL(fileURLWithPath: path))
        current = test
        model.onBackendMessage = { [weak test] t in test?.received(t) }
        Timer.scheduledTimer(withTimeInterval: 180, repeats: false) { _ in test.finish(timeout: true) }
        Task { @MainActor in await test.run() }
    }

    private init(model: AppModel, output: URL) {
        self.model = model
        self.output = output
    }

    // MARK: - Event plumbing

    private func received(_ type: String) {
        note(String(format: "%.2fs event %@", Date().timeIntervalSince(started), type))
        events.append(type)
        // Resume on the next main-loop turn, like a user reacting to the UI.
        DispatchQueue.main.async { self.deliver() }
    }

    private func deliver() {
        guard let w = waiter else { return }
        while cursor < events.count {
            let e = events[cursor]
            cursor += 1
            if e == w.type {
                waiter = nil
                w.cont.resume()
                return
            }
        }
    }

    /// Waits until the backend sends `type` (events already received count).
    @MainActor private func next(_ type: String) async {
        await withCheckedContinuation { cont in
            waiter = (type, cont)
            deliver()
        }
    }

    @MainActor private func pause(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
    }

    private func note(_ s: String) {
        log.append(s)
        NSLog("[selftest] %@", s)
    }

    private func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
        if !ok { failures += 1 }
        note((ok ? "PASS " : "FAIL ") + name + (ok ? "" : " — " + detail()))
    }

    private var shellText: String { model.shell.allText }

    // MARK: - Scenario

    private static let script = """
    import sys
    print("stdout 1")
    print("stderr 1", file=sys.stderr)
    print("stdout 2")
    name = input("Adınız: ")
    print(f"Merhaba, {name}!")
    """

    @MainActor private func run() async {
        let dir = model.paths.caches.appendingPathComponent("selftest", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        await next("prompt")
        note("settings: maxLines=\(model.shell.maxLines) clearOnRun=\(AppSettings.clearShellOnRun)")

        // --- Open / edit / save -------------------------------------------
        let fileA = dir.appendingPathComponent("open_save.py")
        try? "x = 1\n".write(to: fileA, atomically: true, encoding: .utf8)
        model.load(fileA)
        await pause(0.4)
        let loaded = await model.editor.snapshot()?.text
        check(loaded == "x = 1\n", "open: editor shows file content", "got \(String(describing: loaded))")
        check(!model.isDirty && model.fileURL == fileA, "open: clean document with URL")
        _ = try? await model.editor.webView.callAsyncJavaScript("""
            const e = monaco.editor.getEditors()[0], m = e.getModel(), l = m.getLineCount();
            e.executeEdits('selftest', [{ range: new monaco.Range(l, 1, l, 1), text: 'y = 2\\n' }]);
            return true;
            """, arguments: [:], in: nil, contentWorld: .page)
        await pause(0.3)
        check(model.isDirty, "edit: document becomes dirty")
        let saved = await model.saveDocument()
        let onDisk = try? String(contentsOf: fileA, encoding: .utf8)
        check(saved && onDisk == "x = 1\ny = 2\n", "save: file written", "disk=\(String(describing: onDisk))")
        check(!model.isDirty, "save: document clean again")

        // --- Run with input() ---------------------------------------------
        let fileB = dir.appendingPathComponent("demo.py")
        try? Self.script.write(to: fileB, atomically: true, encoding: .utf8)
        model.load(fileB)
        await pause(0.4)
        model.run()
        await next("input_request")
        check(model.state == .waitingInput, "run: waiting for input", "\(model.state)")
        model.shell.typeAndSubmit("Mert")
        await next("run_end")
        await next("prompt")
        let expected = "stdout 1\nstderr 1\nstdout 2\nAdınız: Mert\nMerhaba, Mert!\n"
        check(shellText.contains(expected), "run: ordered stdout/stderr + input()", shellText)
        if AppSettings.clearShellOnRun {
            check(shellText.hasPrefix(">>> %Run demo.py\n"), "clear on Run: banner removed", String(shellText.prefix(80)))
        }

        // --- REPL in the script namespace ----------------------------------
        model.shell.typeAndSubmit("name.upper() + '!'")
        await next("prompt")
        check(shellText.contains("'MERT!'"), "repl: script globals available")

        // --- Print flood + line limit ----------------------------------------
        let floodStart = Date()
        model.shell.typeAndSubmit("for i in range(300000): print(i)")
        await next("prompt")              // "... "
        model.shell.typeAndSubmit("")
        await next("prompt")
        note(String(format: "flood: 300k lines in %.2fs", Date().timeIntervalSince(floodStart)))
        let maxLines = model.shell.maxLines
        let actualLines = Shell.newlines(shellText)
        check(actualLines <= maxLines + max(200, maxLines / 20) + 2,
              "limit: Shell keeps about \(maxLines) lines", "has \(actualLines)")
        check(actualLines == model.shell.lineCount, "limit: line counter exact",
              "counter \(model.shell.lineCount) vs actual \(actualLines)")
        check(shellText.contains("299999\n"), "limit: newest output kept")

        // --- Copy all ----------------------------------------------------------
        let pb = NSPasteboard.general
        let previousClipboard = pb.string(forType: .string)
        model.copyShellOutput()
        check(pb.string(forType: .string) == shellText, "copy: all output on clipboard")
        pb.clearContents()
        if let previousClipboard { pb.setString(previousClipboard, forType: .string) }

        // --- Second run: clear on Run, then Stop while in input() --------------
        model.run()
        await next("input_request")
        if AppSettings.clearShellOnRun {
            check(!shellText.contains("299999"), "clear on Run: old output gone")
        } else {
            check(shellText.contains("299999"), "no clear on Run: old output kept")
        }
        model.stop()
        await next("prompt")
        check(shellText.contains("Stopped.") && model.state == .idle, "stop: during input()")

        // --- Stop an infinite loop ---------------------------------------------
        model.shell.typeAndSubmit("import time\nwhile True: time.sleep(0.05)")
        await next("prompt")
        model.shell.typeAndSubmit("")
        await pause(0.6)
        check(model.state == .running, "loop: running", "\(model.state)")
        model.stop()
        await next("prompt")
        check(model.state == .idle, "stop: infinite loop")

        // --- Clear Shell -----------------------------------------------------------
        model.clearShell()
        check(shellText == ">>> ", "clear: only the prompt remains", shellText)
        check(model.shell.lineCount == 0, "clear: line counter reset")

        finish(timeout: false)
    }

    private func finish(timeout: Bool) {
        let status = timeout ? "TIMEOUT" : (failures == 0 ? "OK" : "FAILED (\(failures))")
        let text = shellText
        let report = "STATUS: \(status)\n" + log.joined(separator: "\n") +
            "\n----- SHELL TAIL -----\n" + String(text.suffix(1500)) + "\n"
        try? report.write(to: output, atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}

private enum Shell {
    static func newlines(_ s: String) -> Int { ShellController.newlines(in: s) }
}
