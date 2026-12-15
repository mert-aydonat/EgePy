import AppKit
import SwiftUI

/// End-to-end regression test of the real app, driven from the command line:
///
///   EGEPY_SELFTEST=/tmp/result.txt EgePy.app/Contents/MacOS/EgePy \
///       -shellMaxLines 5000 -clearShellOnRun YES
///
/// (`-key value` launch arguments override settings without persisting them.)
/// Covers open/save, Run, stdout/stderr order, input(), the REPL, the Shell
/// line limit, clear-on-Run, copy, Stop (while running and while in input()).
/// Writes PASS/FAIL lines to the result file and quits. Inactive unless the
/// environment variable is set; it never touches the user's last-opened file.
final class SelfTest {
    static var isActive: Bool { ProcessInfo.processInfo.environment["EGEPY_SELFTEST"] != nil }

    enum Answer { case save, discard, cancel }
    /// How unsaved-changes prompts are answered during tests (never a sheet).
    static var autoAnswer: Answer? = SelfTest.isActive ? .discard : nil
    /// Answers to "changed by another program" / "no longer on disk" (never a sheet).
    static var conflictAnswer: AppModel.ConflictChoice = .cancel
    static var missingAnswer: AppModel.MissingChoice = .cancel
    /// Save As… without the panel.
    static var saveAsURL: URL?
    /// Crash-restore prompt answer during tests (EGEPY_RESTORE=restore|discard).
    static var restoreAnswer: Bool? {
        guard isActive else { return nil }
        return ProcessInfo.processInfo.environment["EGEPY_RESTORE"] != "discard"
    }

    private static var current: SelfTest?
    /// Keeps the display on while the test runs: with the display off every
    /// window is "not visible" and WebKit stops drawing the editor, so checks
    /// of what the editor shows would fail (seen: display sleep after 10 min).
    private static var displayActivity: NSObjectProtocol?
    private let model: AppModel
    private let output: URL
    private let started = Date()
    private var log: [String] = []
    private var failures = 0

    private var events: [String] = []
    private var cursor = 0
    private var waiter: (type: String, cont: CheckedContinuation<Void, Never>)?

    static func startIfRequested(model: AppModel) {
        guard let path = ProcessInfo.processInfo.environment["EGEPY_SELFTEST"] else { return }
        let test = SelfTest(model: model, output: URL(fileURLWithPath: path))
        current = test
        displayActivity = ProcessInfo.processInfo.beginActivity(
            options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled, .userInitiated], reason: "EgePy self-test")
        model.onBackendMessage = { [weak test] t in test?.received(t) }
        Timer.scheduledTimer(withTimeInterval: ProcessInfo.processInfo.environment["EGEPY_FLOOD_RUNS"] != nil ? 1800 :
                             ProcessInfo.processInfo.environment["EGEPY_SELFTEST_PACKAGES"] != nil ? 390 : 360, repeats: false) { _ in test.finish(timeout: true) }
        Task { @MainActor in
            if let phase = ProcessInfo.processInfo.environment["EGEPY_CRASH_TEST"] {
                await test.crashScenario(phase: phase)
            } else if let check = ProcessInfo.processInfo.environment["EGEPY_CHECK"] {
                switch check {
                case "firstlaunch": await test.firstLaunchCheck()
                case "bigfile": await test.bigFileCheck()
                case "longsession": await test.longSessionCheck()
                case "webcalls": await test.webCallsCheck()
                case "disksync": await test.diskSyncCheck()
                case "manytabs": await test.manyTabsCheck()
                default: test.check(false, "unknown EGEPY_CHECK \(check)")
                }
                test.finish(timeout: false)
            } else if let runs = Int(ProcessInfo.processInfo.environment["EGEPY_FLOOD_RUNS"] ?? "") {
                switch ProcessInfo.processInfo.environment["EGEPY_FLOOD_MODE"] ?? "repl" {
                case "stop": await test.stopFloodRounds(runs: runs, backpressure: false)
                case "bp_stop": await test.stopFloodRounds(runs: runs, backpressure: true)
                case "bp_input": await test.backpressureInputRounds(runs: runs)
                case "halfline": await test.halfLineRounds(runs: runs)
                case "sleepsim": await test.sleepSimRounds(runs: runs)
                default: await test.floodBenchmark(runs: runs)
                }
            } else {
                await test.run()
            }
        }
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
    /// Returns false on timeout (the scenario then continues and fails checks).
    @MainActor @discardableResult
    private func next(_ type: String, timeout: Double = 20) async -> Bool {
        var timedOut = false
        let timer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { [weak self] _ in
            guard let self, let w = self.waiter, w.type == type else { return }
            timedOut = true
            self.waiter = nil
            self.note("TIMEOUT waiting for \(type)")
            w.cont.resume()
        }
        await withCheckedContinuation { cont in
            waiter = (type, cont)
            deliver()
        }
        timer.invalidate()
        return !timedOut
    }

    /// Sends a function key through the window like a real key press.
    @MainActor private func press(functionKey: Int, keyCode: UInt16) {
        guard let window = model.window else { return }
        window.makeFirstResponder(model.editor.webView)
        let chars = String(UnicodeScalar(functionKey)!)
        if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function],
                                        timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: window.windowNumber, context: nil,
                                        characters: chars, charactersIgnoringModifiers: chars,
                                        isARepeat: false, keyCode: keyCode) {
            NSApp.sendEvent(event)
        }
    }

    @MainActor private func js(_ code: String) async {
        _ = try? await model.editor.webView.callAsyncJavaScript(code, arguments: [:], in: nil, contentWorld: .page)
    }

    @MainActor private func toggleBreakpoint(line: Int) async {
        await js("monaco.editor.getEditors()[0].setPosition({lineNumber: \(line), column: 1}); editorAPI.toggleBreakpointAtCursor(); return 1;")
        await pause(0.3)
    }

    private func rows() -> [String] { model.variables.visibleRows() }

    private var stepItemsInToolbar: Int {
        let ids: Set<String> = ["continue", "stepOver", "stepInto", "stepOut"]
        return model.window?.toolbar?.items.filter { ids.contains($0.itemIdentifier.rawValue) }.count ?? -1
    }

    private var callStackHeight: CGFloat {
        model.layout?.callStackItem.viewController.view.frame.height ?? -1
    }

    @MainActor private func layoutChecks() async {
        guard let layout = model.layout else { check(false, "layout: controller exists"); return }
        let saved = (model.shellVisible, model.inspectorVisible, model.editorVisible)
        model.shellVisible = true; model.inspectorVisible = true; model.editorVisible = true
        await pause(0.5)
        check(!layout.shellItem.isCollapsed && !layout.inspectorItem.isCollapsed, "layout: panels visible")
        check(abs(callStackHeight - PanelHeader<EmptyView>.height) < 2,
              "layout: Call Stack is header-only when not debugging", "\(callStackHeight)")
        check(stepItemsInToolbar == 0, "toolbar: no step buttons when not debugging", "\(stepItemsInToolbar)")
        model.shellVisible = false
        model.inspectorVisible = false
        await pause(0.6)
        check(layout.shellItem.isCollapsed && layout.inspectorItem.isCollapsed, "layout: Shell and Inspector hide")
        await snapshot("panels_hidden")
        model.editorVisible = false
        await pause(0.4)
        check(model.shellVisible && !layout.shellItem.isCollapsed, "layout: hiding the editor keeps the Shell visible")
        model.editorVisible = true
        model.shellVisible = true
        model.inspectorVisible = true
        await pause(0.6)
        check(!layout.shellItem.isCollapsed && !layout.inspectorItem.isCollapsed && !layout.editorItem.isCollapsed,
              "layout: panels come back")
        if !SelfTest.snapshotsRequested {
            (model.shellVisible, model.inspectorVisible, model.editorVisible) = saved
        }
    }

    static var snapshotsRequested: Bool { ProcessInfo.processInfo.environment["EGEPY_SNAPSHOT_DIR"] != nil }

    /// Saves a picture of the window content (the WKWebView renders into
    /// cacheDisplay too) when
    /// EGEPY_SNAPSHOT_DIR is set. Needs no screen-recording permission.
    @MainActor private func snapshot(_ name: String) async {
        guard let dir = ProcessInfo.processInfo.environment["EGEPY_SNAPSHOT_DIR"],
              let window = model.window, let content = window.contentView else { return }
        await pause(0.4)
        // The theme frame (content's superview) also draws title bar + toolbar.
        let view = content.superview ?? content
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)
        let url = URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        note("snapshot: \(url.path)")
    }

    /// Forgets events that arrived but were never waited for, so the next
    /// `next(...)` only sees what happens from now on.
    @MainActor private func drainEvents() {
        cursor = events.count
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

    /// Shell print flood benchmark (scripts/bench_flood.sh): the REPL prints
    /// 300k lines `runs` times in a row; each time is measured from pressing
    /// Return until the next prompt is shown and the Shell has been drawn.
    /// The Shell is not cleared in between, so from the 2nd run on the line
    /// limit trims on every batch (the steady state of a long session).
    @MainActor func floodBenchmark(runs: Int) async {
        await next("prompt")
        note("settings: maxLines=\(model.shell.maxLines) clearOnRun=\(AppSettings.clearShellOnRun)")
        model.shell.typeAndSubmit("print('warm-up')")
        await next("prompt")
        if let wait = Double(ProcessInfo.processInfo.environment["EGEPY_FLOOD_HIDDEN"] ?? "") {
            // Like a window covered by other apps: macOS may "nap" a hidden app.
            NSApp.hide(nil)
            await pause(wait)
            note("hidden for \(wait)s before measuring")
        }
        for i in 1...max(1, runs) {
            let firstEvent = events.count
            model.shell.typeAndSubmit("for i in range(300000): print(i)")
            await next("prompt")              // "... "
            let t0 = Date()
            model.shell.typeAndSubmit("")
            let ok = await next("prompt")
            let tOut = Date().timeIntervalSince(t0)
            if let lm = model.shell.textView.layoutManager, let tc = model.shell.textView.textContainer {
                lm.ensureLayout(forBoundingRect: model.shell.textView.visibleRect, in: tc)
            }
            model.shell.textView.display()
            let total = Date().timeIntervalSince(t0)
            note(String(format: "flood run %d: %.3fs (output %.3fs, drawing %.3fs)", i, total, tOut, total - tOut))
            if total > Self.floodLimit {
                note("slow run \(i), events: " + eventSummary(since: firstEvent))
                if let dir = ProcessInfo.processInfo.environment["EGEPY_FLOOD_SAMPLE_DIR"] {
                    captureStacks(dir: dir)
                    break
                }
            }
            check(ok && shellText.hasSuffix("299999\n>>> "), "flood \(i): all output shown, then the prompt",
                  String(shellText.suffix(40)))
            let lines = Shell.newlines(shellText)
            check(lines <= model.shell.maxLines + max(200, model.shell.maxLines / 20) + 2,
                  "flood \(i): Shell keeps about \(model.shell.maxLines) lines", "has \(lines)")
        }
        finish(timeout: false)
    }

    /// Seconds a 300k-line flood may take (EGEPY_FLOOD_LIMIT; the Thread
    /// Sanitizer build is several times slower).
    static var floodLimit: Double { Double(ProcessInfo.processInfo.environment["EGEPY_FLOOD_LIMIT"] ?? "") ?? 1.0 }

    private func floodDir() -> URL {
        let dir = model.paths.caches.appendingPathComponent("selftest_flood", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// No protocol text and no broken characters ever reach the Shell.
    private func shellIsClean() -> Bool {
        let s = shellText
        return !s.contains("{\"t\"") && !s.contains("\"t\": \"") && !s.contains("\u{FFFD}")
    }

    /// Stop in the middle of a flood (Run prints 10^8 lines). With
    /// `backpressure`, first wait until the app's event queue is full and the
    /// backend waits under its channel lock, and send a 300 KB command (it must
    /// not block the main thread). Each round: Stop -> the new backend's
    /// prompt within 1 s, "Stopped." shown, no half protocol line in the Shell.
    @MainActor func stopFloodRounds(runs: Int, backpressure: Bool) async {
        await next("prompt")
        let file = floodDir().appendingPathComponent("flood_stop.py")
        try? "for i in range(100_000_000):\n    print(i)\n".write(to: file, atomically: true, encoding: .utf8)
        model.load(file)
        await pause(0.4)
        let big = String(repeating: "A", count: 300_000)
        let label = backpressure ? "bp_stop" : "stop"
        for i in 1...max(1, runs) {
            model.run()
            await next("hello")
            await pause(backpressure ? 0.8 : 0.15)        // 0.8 s: the 4 MB queue is long full
            if backpressure {
                let queued = model.backendQueuedBytesForTest
                check(queued > 4 * 1024 * 1024, "\(label) \(i): the app's queue is full (backpressure)",
                      "\(queued) bytes")
                let s0 = Date()
                model.sendCommandForTest(["cmd": "input", "d": big])
                let sendTime = Date().timeIntervalSince(s0)
                check(sendTime < 0.05, "\(label) \(i): a 300 KB command does not block the main thread",
                      String(format: "%.3fs", sendTime))
            }
            let firstEvent = events.count
            let t0 = Date()
            model.stop()
            let ok = await next("prompt")
            let dt = Date().timeIntervalSince(t0)
            note(String(format: "flood run %d: %.3fs (output %.3fs, drawing 0.000s)", i, dt, dt))
            if dt > Self.floodLimit { note("slow run \(i), events: " + eventSummary(since: firstEvent)) }
            check(ok && shellText.contains("Stopped."), "\(label) \(i): Stop -> new prompt", String(shellText.suffix(60)))
            check(shellIsClean(), "\(label) \(i): no half protocol line / broken text in the Shell",
                  String(shellText.suffix(200)))
        }
        finish(timeout: false)
    }

    /// A flood (1.1M lines, ~7.6 MB: more than the app's 4 MB queue) and then
    /// input(); once the queue is full - the backend waits under its channel
    /// lock - the 300 KB answer is sent. A round's time is how long the end
    /// takes beyond showing the backlog at the Shell's pace (160 KB a frame).
    @MainActor func backpressureInputRounds(runs: Int) async {
        await next("prompt")
        let file = floodDir().appendingPathComponent("flood_input.py")
        try? "for i in range(1_100_000):\n    print(i)\nname = input('name: ')\nprint(len(name))\n"
            .write(to: file, atomically: true, encoding: .utf8)
        model.load(file)
        await pause(0.4)
        let big = String(repeating: "A", count: 300_000)
        for i in 1...max(1, runs) {
            let firstEvent = events.count
            model.run()
            await next("hello")
            let w0 = Date()
            while model.backendQueuedBytesForTest <= 4 * 1024 * 1024 && Date().timeIntervalSince(w0) < 3 {
                await pause(0.01)
            }
            let queued = model.backendQueuedBytesForTest
            check(queued > 4 * 1024 * 1024, "bp_input \(i): the app's queue is full (backpressure)", "\(queued) bytes")
            let t0 = Date()
            model.sendCommandForTest(["cmd": "input", "d": big])
            let sendTime = Date().timeIntervalSince(t0)
            let ok = await next("run_end")
            let backlog = Double(queued) / (160_000 * 60)
            let dt = Date().timeIntervalSince(t0) - backlog
            note(String(format: "flood run %d: %.3fs (output %.3fs, drawing 0.000s)", i, dt, dt))
            if dt > Self.floodLimit { note("slow run \(i), events: " + eventSummary(since: firstEvent)) }
            check(sendTime < 0.05, "bp_input \(i): a 300 KB answer does not block the main thread",
                  String(format: "%.3fs", sendTime))
            check(ok && shellText.contains("1099999\n") && shellText.contains("300000\n"),
                  "bp_input \(i): all output and the answer's length", String(shellText.suffix(80)))
            check(shellIsClean(), "bp_input \(i): clean Shell")
            await next("prompt")
        }
        finish(timeout: false)
    }

    /// The app's reader with a half protocol line: a fake backend writes two
    /// whole lines and half of a third, then is stopped (Stop) or exits. Only
    /// the whole lines may come out; no error, nothing of the half line.
    @MainActor func halfLineRounds(runs: Int) async {
        await next("prompt")
        let dir = floodDir()
        let head = "import os, time\nos.write(1, b'{\"t\": \"hello\", \"version\": \"x\", \"protocol\": 3}\\n"
            + "{\"t\": \"out\", \"s\": \"stdout\", \"d\": \"ok\\\\n\"}\\n{\"t\": \"out\", \"s\": \"stdout\", \"d\": \"PART')\n"
        let hang = dir.appendingPathComponent("half_hang.py"), exit = dir.appendingPathComponent("half_exit.py")
        try? (head + "time.sleep(30)\n").write(to: hang, atomically: true, encoding: .utf8)
        try? head.write(to: exit, atomically: true, encoding: .utf8)
        for i in 1...max(1, runs) {
            for (name, script) in [("stop", hang), ("exit", exit)] {
                let t0 = Date()
                let b = BackendProcess(python: model.paths.python, script: script, runPath: nil, workingDirectory: dir)
                do { try b.start() } catch { check(false, "halfline: start"); continue }
                var got: [BackendEvent] = []
                var ended = false
                while Date().timeIntervalSince(t0) < 1.0 && !ended {
                    for e in b.queue.take(budget: 160_000) {
                        got.append(e)
                        if case .terminated = e { ended = true }
                    }
                    let whole = got.filter { if case .terminated = $0 { return false } else { return true } }.count
                    if name == "stop" && whole >= 2 { await pause(0.05); break }
                    await pause(0.01)
                }
                if name == "stop" {
                    for e in b.queue.take(budget: 160_000) { got.append(e) }
                    b.terminate()                       // Stop: the half line is still in the pipe
                }
                let texts = got.map { e -> String in
                    switch e {
                    case .output(_, let s): return "out:" + s
                    case .message(let m): return "msg:" + (m["t"] as? String ?? "?")
                    case .terminated: return "end"
                    }
                }
                let want = name == "stop" ? ["msg:hello", "out:ok\n"] : ["msg:hello", "out:ok\n", "end"]
                check(texts == want && !texts.joined().contains("PART"),
                      "halfline \(name) \(i): only the whole lines", texts.joined(separator: " | "))
                let dt = Date().timeIntervalSince(t0)
                note(String(format: "flood run %d: %.3fs (output %.3fs, drawing 0.000s)", i, dt, dt))
            }
        }
        finish(timeout: false)
    }

    /// Like a Mac going to sleep: the app and its backend (process group) are
    /// frozen together with SIGSTOP for `seconds`, then continued - by a helper
    /// shell, since a stopped process cannot wake itself. Wall-clock time moves
    /// on meanwhile, as during sleep.
    private func freezeAppAndBackend(after delay: Double, seconds: Int) {
        guard let backend = model.backendPID else { return }
        let me = getpid()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep \(delay); kill -STOP -\(backend) \(backend) \(me); sleep \(seconds); "
                       + "kill -CONT -\(backend) \(backend) \(me)"]
        try? p.run()
    }

    /// Sleep/wake while a program is (a) in the middle of a flood, (b) waiting
    /// in input(), (c) paused at a breakpoint: afterwards everything goes on
    /// as if nothing happened. A run's time: from the wake-up to the end.
    @MainActor func sleepSimRounds(runs: Int) async {
        await next("prompt")
        let dir = floodDir()
        let flood = dir.appendingPathComponent("sleep_flood.py")
        try? "for i in range(600_000):\n    print(i)\nprint('done')\n".write(to: flood, atomically: true, encoding: .utf8)
        let ask = dir.appendingPathComponent("sleep_input.py")
        try? "name = input('name: ')\nprint('hello', name)\n".write(to: ask, atomically: true, encoding: .utf8)
        let dbg = dir.appendingPathComponent("sleep_debug.py")
        try? "total = 0\nfor i in range(3):\n    total += i\nprint('total', total)\n".write(to: dbg, atomically: true, encoding: .utf8)
        let freeze = 5
        func ran(_ i: Int, _ what: String, _ t0: Date, frozen: Bool = true) {
            let dt = Date().timeIntervalSince(t0) - (frozen ? Double(freeze) : 0)
            note(String(format: "flood run %d: %.3fs (output %.3fs, drawing 0.000s)", i, dt, dt))
            note("sleep \(what): \(String(format: "%.3f", dt))s after waking")
        }
        for i in 1...max(1, runs) {
            // (a) a flood: frozen 0.3 s into it
            model.load(flood)
            await pause(0.4)
            model.run()
            await next("hello")
            var t0 = Date()
            freezeAppAndBackend(after: 0.3, seconds: freeze)
            var ok = await next("run_end", timeout: 30)
            await next("prompt")
            ran(i, "flood", t0)
            check(ok && shellText.contains("599999\ndone\n") && shellIsClean(), "sleep \(i): a flood goes on to its end",
                  String(shellText.suffix(60)))
            // (b) waiting in input()
            model.load(ask)
            await pause(0.4)
            model.run()
            ok = await next("input_request")
            freezeAppAndBackend(after: 0.1, seconds: freeze)
            await pause(Double(freeze) + 0.5)                 // frozen, then awake again
            t0 = Date()
            model.shell.typeAndSubmit("Ayşe")
            ok = await next("run_end", timeout: 10) && ok
            await next("prompt")
            ran(i, "input", t0, frozen: false)
            check(ok && shellText.contains("hello Ayşe\n"), "sleep \(i): input() takes the answer after waking",
                  String(shellText.suffix(60)))
            // (c) paused at a breakpoint
            model.load(dbg)
            await pause(0.4)
            if model.breakpoints != [3] { await toggleBreakpoint(line: 3) }
            model.debugRun()
            ok = await next("stopped")
            ok = await next("paused_prompt") && ok       // (its prompt too: never answer a stale one)
            freezeAppAndBackend(after: 0.1, seconds: freeze)
            await pause(Double(freeze) + 0.5)
            t0 = Date()
            model.shell.typeAndSubmit("total * 10")          // the paused Shell still works
            ok = await next("paused_prompt", timeout: 10) && ok
            let shellOK = shellText.contains("0\n(paused) >>> ") || shellText.contains("\n0\n")
            for _ in 0..<3 {                               // continue past the breakpoint (3 times in the loop)
                model.continueOrPause()
                let ev = await nextOf(["stopped", "run_end"], timeout: 10)
                if ev == "run_end" { break }
                await next("paused_prompt")
            }
            await next("prompt")
            ran(i, "debug", t0, frozen: false)
            check(ok && shellOK && shellText.contains("total 3\n"), "sleep \(i): a paused debug session goes on",
                  String(shellText.suffix(80)))
        }
        finish(timeout: false)
    }

    /// A stuck flood: native stacks of the backend and the app (`sample`), and
    /// the Python stacks of every backend thread (SIGUSR1 -> faulthandler, set
    /// up by the backend when EGEPY_STACK_DUMP is in its environment).
    private func captureStacks(dir: String) {
        if let pid = model.backendPID { kill(pid, SIGUSR1) }
        for (name, pid) in [("backend", model.backendPID ?? 0), ("app", getpid())] where pid > 0 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
            p.arguments = [String(pid), "2", "-file", dir + "/sample_\(name).txt"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
        }
        note("stacks written to \(dir)")
    }

    /// "out×13, prompt, scopes" - what the backend sent since `index` (diagnosis of a slow or stuck step).
    private func eventSummary(since index: Int) -> String {
        var parts: [(String, Int)] = []
        for e in events[min(index, events.count)...] {
            if let last = parts.last, last.0 == e { parts[parts.count - 1].1 += 1 } else { parts.append((e, 1)) }
        }
        return parts.map { $0.1 > 1 ? "\($0.0)×\($0.1)" : $0.0 }.joined(separator: ", ")
            + " | shell input mode: \(model.shell.mode)"
    }

    @MainActor private func run() async {
        let dir = model.paths.caches.appendingPathComponent("selftest", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        await next("prompt")
        if ProcessInfo.processInfo.environment["EGEPY_SNAPSHOT_DIR"] != nil, let w = model.window {
            w.setContentSize(NSSize(width: 1180, height: 760))   // same size for every snapshot
        }
        note("settings: maxLines=\(model.shell.maxLines) clearOnRun=\(AppSettings.clearShellOnRun)")
        // Above other apps' windows (without taking the focus): a covered
        // window is "not visible" too, and WebKit would not draw the editor.
        model.window?.level = .floating
        model.window?.orderFrontRegardless()
        await pause(0.5)
        let visible = model.window?.occlusionState.contains(.visible) ?? false
        note("window: visible=\(visible) onActiveSpace=\(model.window?.isOnActiveSpace ?? false) app active=\(NSApp.isActive)")
        check(visible, "window: visible for the UI checks (not covered, display on)",
              "the window is not visible - display asleep or covered; checks of what the editor draws would fail")

        // Covered by another window (as by another app, or with the display
        // off), then uncovered: what changed meanwhile is drawn then.
        if let window = model.window {
            let cover = NSWindow(contentRect: window.frame, styleMask: .borderless, backing: .buffered, defer: false)
            cover.isReleasedWhenClosed = false
            cover.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
            cover.backgroundColor = .black
            cover.isOpaque = true
            cover.orderFrontRegardless()
            await pause(0.8)
            note("covered: window visible=\(window.occlusionState.contains(.visible))")
            await js("editorAPI.setBreakpointCondition(null, 1, 'True'); return 1;")
            await pause(0.3)
            cover.orderOut(nil)
            await pause(0.8)
        }
        let drawnLater = (try? await model.editor.webView.callAsyncJavaScript(
            "return document.querySelectorAll('.pye-bp-cond').length", arguments: [:], in: nil, contentWorld: .page)) as? Int
        check(drawnLater == 1, "window: a change made while hidden is drawn when it shows again", "\(String(describing: drawnLater))")
        await js("editorAPI.removeBreakpoint(null, 1); return 1;")
        await pause(0.2)

        // --- Open / edit / save -------------------------------------------
        let fileA = dir.appendingPathComponent("open_save.py")
        try? "x = 1\n".write(to: fileA, atomically: true, encoding: .utf8)
        model.load(fileA)
        await pause(0.4)
        let loaded = await model.editor.snapshot(id: model.activeID ?? "")?.text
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
        await next("scopes")
        await snapshot("idle_after_run")
        await layoutChecks()

        // --- Print flood + line limit ----------------------------------------
        let floodStart = Date()
        let floodEvents = events.count
        model.shell.typeAndSubmit("for i in range(300000): print(i)")
        await next("prompt")              // "... "
        model.shell.typeAndSubmit("")
        await next("prompt")
        let floodTime = Date().timeIntervalSince(floodStart)
        note(String(format: "flood: 300k lines in %.2fs", floodTime))
        check(floodTime <= Self.floodLimit, "flood: 300k lines within \(Self.floodLimit) s",
              String(format: "%.2fs; events: ", floodTime) + eventSummary(since: floodEvents))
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

        await debuggerScenario(dir: dir)
        await advancedDebuggerScenario(dir: dir)
        await outputFidelityScenario(dir: dir)
        note("assistance mode at start: \(AssistSettings.shared.mode.title)")
        // Help features are what these scenarios test: they run in Learning
        // mode even when the whole test starts in Pro (-assistMode pro).
        await inLearningMode { await self.expressionScenario(dir: dir) }
        await labTestsScenario(dir: dir)
        await inLearningMode { await self.codeIntelligenceScenario(dir: dir) }
        await inLearningMode { await self.explanationScenario(dir: dir) }
        await inLearningMode { await self.tabsScenario(dir: dir) }
        await pipeScenario()
        await terminalScenario(dir: dir)
        await inLearningMode { await self.turkishScenario(dir: dir) }
        // Files changed by other programs, in the mode the test runs in (Learning / Pro).
        check(model.diskPromptCount == 0, "disk: no \"changed on disk\" question during the other scenarios",
              "\(model.diskPromptCount) asked")
        let diskDir = dir.appendingPathComponent("disksync", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
        await diskReproScenario(dir: diskDir)
        await diskScenarios(dir: diskDir)
        await modeScenario(dir: dir)
        if ProcessInfo.processInfo.environment["EGEPY_SELFTEST_PACKAGES"] != nil {
            await packagesScenario(dir: dir)
        }
        finish(timeout: false)
    }

    private static let plotScript = """
    import numpy as np
    import matplotlib
    import matplotlib.pyplot as plt
    print("numpy", np.__version__, "sum", int(np.arange(5).sum()))
    print("backend", matplotlib.get_backend())
    x = np.linspace(0, 2 * np.pi, 200)
    fig, ax = plt.subplots()
    ax.plot(x, np.sin(x))
    ax.set_title("EgePy + matplotlib")
    # plt.show() blocks until the user closes the window; a programmatic close
    # only returns at the next user event (macOS backend), so the unattended
    # test uses a non-blocking show and lets the event loop run for 3 s.
    plt.show(block=False)
    plt.pause(3)
    plt.close("all")
    print("program continued after the plot")
    """

    /// On-screen windows that belong to the Python backend process.
    private func backendWindows() -> Int {
        guard let pid = model.backendPID,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]
        else { return 0 }
        return list.filter {
            ($0[kCGWindowOwnerPID as String] as? Int32) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
        }.count
    }

    /// The package manager's process runner (PackageManager.execute) with the
    /// two pipe traps it once had: a process writing far more to stderr than
    /// a pipe holds while only stdout was read (it blocked forever), and a
    /// child process keeping the pipe open after the process exited (the
    /// final read blocked the main thread). Plus `pip list`, offline.
    @MainActor private func pipeScenario() async {
        func python(_ code: String) -> Process {
            let p = Process()
            p.executableURL = model.paths.python
            p.arguments = ["-I", "-c", code]
            return p
        }
        var t0 = Date()
        var (code, out) = await PackageManager.execute(
            python("import sys; sys.stderr.write('x' * 500_000); sys.stderr.flush(); print('ok')"),
            capture: true) { _ in }
        check(code == 0 && out == "ok\n" && Date().timeIntervalSince(t0) < 5,
              "pipes: 500 KB on stderr while capturing stdout does not block",
              String(format: "code %d, %.1fs, %@", code, Date().timeIntervalSince(t0), out))
        t0 = Date()
        var ticks = 0
        let ticker = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in ticks += 1 }
        (code, out) = await PackageManager.execute(
            python("import subprocess; subprocess.Popen(['/bin/sleep', '20']); print('ok', flush=True)"),
            capture: true) { _ in }
        ticker.invalidate()
        let dt = Date().timeIntervalSince(t0)
        check(code == 0 && out == "ok\n" && dt < 5, "pipes: a child keeping the pipe open does not hang the result",
              String(format: "code %d, %.1fs", code, dt))
        check(Double(ticks) > dt / 0.05 * 0.5, "pipes: the main thread kept running meanwhile", "\(ticks) ticks in \(dt)s")
        t0 = Date()
        await model.packages.refresh()
        check(Date().timeIntervalSince(t0) < 30, "pipes: pip list (offline) completes",
              String(format: "%.1fs", Date().timeIntervalSince(t0)))
    }

    // MARK: - v1.0 checks

    /// Turkish everywhere: folder and file name, identifiers, text in the
    /// code, input() typed in the Shell, upper()/lower() with ı/İ - Run must
    /// print what plain python3 prints; Debug's Variables show it as repr();
    /// lab tests compare it (a passing and a failing test, with its diff).
    @MainActor private func turkishScenario(dir: URL) async {
        let folder = dir.appendingPathComponent("Türkçe Ödevler ğüşiöç", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("öğrenci notları.py")
        let source = """
            öğrenci = input("Adınız: ")
            şehir = "Iğdır"
            print(f"Merhaba {öğrenci}! İyi çalışmalar.")
            print(öğrenci.upper(), şehir.lower(), "İ".lower() == "i\\u0307", len("ğüşiöç"))
            notlar = {"Çağrı": 90, "Işıl": 85}
            for ad, puan in notlar.items():
                print(ad, puan)
            print("bitti")
            """
        try? source.write(to: file, atomically: true, encoding: .utf8)
        let answer = "ayşe ığdır"
        // What plain python3 prints for it.
        let p = Process()
        p.executableURL = model.paths.python
        p.arguments = ["-I", "-X", "utf8", file.path]
        p.currentDirectoryURL = folder
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out
        p.standardInput = inp
        try? p.run()
        try? inp.fileHandleForWriting.write(contentsOf: Data((answer + "\n").utf8))
        try? inp.fileHandleForWriting.close()
        let expected = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        check(expected.contains("AYŞE IĞDIR iğdır True 6"), "turkish: python3's own answer", expected)

        model.load(file)
        await pause(0.5)
        check(model.active?.title == "öğrenci notları.py", "turkish: tab title", model.active?.title ?? "-")
        model.clearShell()
        model.run()
        await next("input_request")
        model.shell.typeAndSubmit(answer)
        await next("run_end")
        await next("prompt")
        let shown = (shellText.components(separatedBy: "%Run öğrenci notları.py\n").last ?? "")
            .replacingOccurrences(of: "Adınız: " + answer + "\n", with: "Adınız: ")
        check(shown.hasPrefix(expected), "turkish: Run prints exactly what python3 prints",
              "\(shown.prefix(200)) <> \(expected)")

        // Debug: the Variables panel at line 8 (repr of Turkish text and keys)
        await toggleBreakpoint(line: 8)
        model.debugRun()
        await next("input_request")
        model.shell.typeAndSubmit(answer)
        await next("stopped")
        await next("paused_prompt")
        let r = rows()
        check(r.contains("Globals/öğrenci='ayşe ığdır'") && r.contains("Globals/şehir='Iğdır'")
              && r.contains { $0.hasPrefix("Globals/notlar={'Çağrı': 90, 'Işıl': 85}") },
              "turkish: Variables show the Turkish values (repr)", "\(r.prefix(10))")
        model.stop()
        await next("prompt")
        await toggleBreakpoint(line: 8)

        // Lab tests with Turkish input and expected output (prompts hidden)
        model.runTests()                                     // opens the panel (no tests yet)
        await pause(0.5)
        guard let tests = model.labTests else { check(false, "turkish: tests panel"); return }
        let program = expected.replacingOccurrences(of: "Adınız: ", with: "")
        let good = tests.addTest(name: "Türkçe çıktı", input: answer, expected: program)
        let bad = tests.addTest(name: "yanlış beklenti", input: answer,
                                expected: program.replacingOccurrences(of: "Işıl 85", with: "Işıl 95"))
        _ = await runLabTests([good, bad])
        check(labResult(good).status == .passed, "turkish: a lab test with Turkish text passes",
              "\(labResult(good).status) \(labResult(good).actual.prefix(120))")
        let diff = labResult(bad).diff
        check(labResult(bad).status == .failed && diff.contains { $0.kind == .expected && $0.text == "Işıl 95" }
              && diff.contains { $0.kind == .actual && $0.text == "Işıl 85" },
              "turkish: the failing one shows the Turkish difference", "\(diff.map(\.text).prefix(12))")
        tests.data.tests.removeAll()
    }

    /// First launch as a new user (Tests/first_launch_test.sh: an app copy
    /// with its own, empty settings domain and EGEPY_STATE_ROOT): the window,
    /// the defaults, a working Shell and Run, no package list error.
    @MainActor func firstLaunchCheck() async {
        await next("prompt")
        let root = ProcessInfo.processInfo.environment["EGEPY_STATE_ROOT"] ?? ""
        check(!root.isEmpty && AppPaths.supportRoot.path.hasPrefix(root), "first: state under the test root",
              AppPaths.supportRoot.path)
        let defaults = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "") ?? [:]
        note("first: bundle \(Bundle.main.bundleIdentifier ?? "?"), settings keys at start: \(defaults.keys.sorted())")
        if let w = model.window, let screen = w.screen ?? NSScreen.main {
            let f = w.frame, v = screen.visibleFrame
            check(v.contains(f) && f.width >= 800 && f.height >= 500, "first: the window fits the screen",
                  "frame \(f) screen \(v)")
        } else { check(false, "first: a window") }
        check(model.documents.count == 1 && model.active?.url == nil, "first: one untitled tab",
              "\(model.documents.map(\.title))")
        check(AssistSettings.shared.mode == .learning, "first: Learning mode", AssistSettings.shared.mode.title)
        check(model.shell.maxLines == 10_000 && !AppSettings.clearShellOnRun, "first: Shell defaults")
        check(model.shellVisible && model.editorVisible && model.inspectorVisible, "first: editor, Shell and inspector shown")
        check(shellText.contains("Python 3.13") && shellText.hasSuffix(">>> "), "first: the Shell's banner and prompt",
              String(shellText.suffix(80)))
        // The editor (Monaco in the web view) may still be loading: until when?
        let e0 = Date()
        var editors = 0
        repeat {
            editors = await jsValue("return (window.monaco && monaco.editor.getEditors().length) || 0;") as? Int ?? 0
            if editors == 0 { await pause(0.05) }
        } while editors == 0 && Date().timeIntervalSince(e0) < 15
        note(String(format: "measure first launch: the editor is ready %.2f s after the Shell's first prompt", Date().timeIntervalSince(e0)))
        check(editors > 0, "first: the editor loads")
        // Typed like a user: keystrokes into the editor of the first, untitled tab.
        let typed = await jsValue("""
            const e = monaco.editor.getEditors()[0];
            e.focus();
            for (const ch of 'print("merhaba", 6 * 7)') e.trigger('keyboard', 'type', {text: ch});
            return [String(e.getModel() && e.getModel().uri), e.getModel() ? e.getModel().getValue() : null];
            """) as? [Any] ?? []
        await pause(0.3)
        let snap = await model.editor.snapshot(id: model.activeID ?? "")
        note("first: swift tab id \(model.activeID ?? "-"), editor model \(typed.first ?? "-"), editor text "
             + "\(typed.count > 1 ? typed[1] : "-"), snapshot of the tab \(String(describing: snap?.text))")
        check(snap?.text == "print(\"merhaba\", 6 * 7)", "first: what is typed into the first tab is that tab's text",
              String(describing: snap?.text))
        model.run()
        await next("run_end")
        await next("prompt")
        check(shellText.contains("merhaba 42\n"), "first: Run works", String(shellText.suffix(80)))
        await model.packages.refresh()
        check(model.packages.installed.isEmpty, "first: no packages, and listing them works",
              "\(model.packages.installed.map(\.name))")
    }

    /// 5,000 lines: typing (keystroke -> next painted frame), completion and
    /// the live error check, measured.
    @MainActor func bigFileCheck() async {
        await next("prompt")
        model.window?.level = .floating
        model.window?.orderFrontRegardless()
        var lines = ["import math", "import random", ""]
        var i = 0
        while lines.count < 4990 {
            lines += ["def function_\(i)(values, factor=\(i % 7 + 1)):",
                      "    \"\"\"Scale the values; part \(i).\"\"\"",
                      "    total = 0",
                      "    for v in values:",
                      "        total += math.sqrt(abs(v)) * factor",
                      "    return round(total, 2)", ""]
            i += 1
        }
        lines += ["class Report:", "    def __init__(self, name):", "        self.name = name", "",
                  "result = function_1([1, 4, 9])", "print(result)"]
        while lines.count < 5000 { lines.append("") }
        let dir = floodDir()
        let file = dir.appendingPathComponent("big.py")
        try? lines.joined(separator: "\n").appending("\n").write(to: file, atomically: true, encoding: .utf8)
        let t0 = Date()
        model.load(file)
        var count = 0
        repeat {
            await pause(0.05)
            count = await jsValue("return monaco.editor.getEditors()[0].getModel().getLineCount();") as? Int ?? 0
        } while count < 5000 && Date().timeIntervalSince(t0) < 10
        let loadTime = Date().timeIntervalSince(t0)
        note(String(format: "measure big file: %d lines open in %.2f s", count, loadTime))
        check(count >= 5000, "big: 5,000 lines in the editor", "\(count)")
        await pause(1.5)

        // Typing in the middle: 60 keystrokes, each until the next painted frame.
        let typing = await jsValue("""
            const e = monaco.editor.getEditors()[0];
            e.setPosition({lineNumber: 2495, column: 1});   // an empty line between two functions
            e.focus();
            const times = [];
            const text = 'value = 6 * 7  # typing test, still a comment: ';
            for (let k = 0; k < 60; k++) {
                const t = performance.now();
                e.trigger('keyboard', 'type', {text: text[k % text.length]});
                await new Promise(r => requestAnimationFrame(() => r()));
                times.push(performance.now() - t);
            }
            times.sort((a, b) => a - b);
            return [times[Math.floor(times.length / 2)], times[Math.floor(times.length * 0.95)], times[times.length - 1]];
            """) as? [Double] ?? []
        if typing.count == 3 {
            note(String(format: "measure big file typing: median %.1f ms, 95%% %.1f ms, max %.1f ms per keystroke (to the next frame)",
                        typing[0], typing[1], typing[2]))
            check(typing[1] < 50, "big: typing stays fluid (95% of keystrokes under 50 ms)", "\(typing)")
        } else { check(false, "big: typing measured") }

        // Completion at the end: `math.` -> the suggest widget's jedi items.
        var completions: [Double] = []
        for k in 0..<5 {
            _ = await jsValue("""
                const e = monaco.editor.getEditors()[0];
                const m = e.getModel();
                const last = m.getLineCount(), end = m.getLineMaxColumn(last);
                e.executeEdits('measure', [{ range: new monaco.Range(last, 1, last, end), text: 'x\(k) = math.' }]);
                e.setPosition({ lineNumber: last, column: m.getLineMaxColumn(last) });
                e.focus();
                return 1;
                """)
            let s0 = Date()
            _ = await jsValue("monaco.editor.getEditors()[0].trigger('measure', 'editor.action.triggerSuggest', {}); return 1;")
            var shown: [String] = []
            repeat {
                await pause(0.02)
                shown = await jsValue("""
                    return Array.from(document.querySelectorAll('.suggest-widget .monaco-list-row .label-name')).map(n => n.textContent);
                    """) as? [String] ?? []
            } while !shown.contains("sqrt") && !shown.contains("acos") && Date().timeIntervalSince(s0) < 5
            if shown.contains("sqrt") || shown.contains("acos") { completions.append(Date().timeIntervalSince(s0)) }
            _ = await jsValue("monaco.editor.getEditors()[0].trigger('measure', 'hideSuggestWidget', {}); return 1;")
            await pause(0.2)
        }
        let cs = completions.sorted()
        if cs.count == 5 {
            note(String(format: "measure big file completion: fastest %.0f ms, median %.0f ms, slowest %.0f ms",
                        cs[0] * 1000, cs[2] * 1000, cs[4] * 1000))
        }
        check(cs.count == 5 && cs[4] < 1.5, "big: completion within 1.5 s", "\(cs)")

        // The completion test leaves `x4 = math.` on the last line: finish it -
        // with a syntax error, pyflakes reports only that, not undefined names.
        _ = await jsValue("""
            const e = monaco.editor.getEditors()[0], m = e.getModel(), last = m.getLineCount();
            e.executeEdits('measure', [{ range: new monaco.Range(last, 1, last, m.getLineMaxColumn(last)), text: 'x4 = math.pi' }]);
            return 1;
            """)
        await pause(2.0)
        // The file is valid Python again (a syntax error would hide undefined names).
        let syntaxOK = (await jsValue("return editorAPI.markers();") as? [[String: Any]] ?? [])
            .allSatisfy { ($0["code"] as? String) != "SyntaxError" }
        check(syntaxOK, "big: no syntax error after typing")
        // Live error check: an undefined name typed in the middle gets its mark.
        _ = await jsValue("""
            const e = monaco.editor.getEditors()[0];
            e.executeEdits('measure', [{ range: new monaco.Range(2496, 1, 2496, 1), text: 'print(undefined_xyz)\\n' }]);
            return 1;
            """)
        let l0 = Date()
        var marked = false
        repeat {
            await pause(0.05)
            let markers = await jsValue("return editorAPI.markers();") as? [[String: Any]] ?? []
            marked = markers.contains { ($0["code"] as? String) == "UndefinedName" && ($0["line"] as? Int) == 2496 }
        } while !marked && Date().timeIntervalSince(l0) < 8
        let lint = Date().timeIntervalSince(l0)
        if !marked {
            let diag = await jsValue("""
                const m = monaco.editor.getEditors()[0].getModel();
                const all = editorAPI.markers();
                return [m.getLineContent(2495), m.getLineContent(2496), all.length,
                        JSON.stringify(all.filter(x => x.code === 'UndefinedName').slice(0, 8))];
                """) as? [Any] ?? []
            note("big diag: \(diag) lint round trips \(model.language.roundTrips["lint"]?.count ?? 0)")
            let source = await model.editor.snapshot(id: model.activeID ?? "")?.text ?? ""
            let d0 = Date()
            let result: Any? = await withCheckedContinuation { cont in
                model.language.request("lint", ["source": source, "path": file.path]) { cont.resume(returning: $0) }
            }
            let items = result as? [[String: Any]]
            note(String(format: "big diag: direct lint answered in %.2f s: %@", Date().timeIntervalSince(d0),
                        items.map { "\($0.count) items, UndefinedName lines \($0.filter { ($0["code"] as? String) == "UndefinedName" }.compactMap { $0["line"] as? Int }.prefix(5))" } ?? "nil"))
        }
        note(String(format: "measure big file live error check: mark after %.2f s (0.35 s typing pause + pyflakes on the whole file)", lint))
        check(marked && lint < 3, "big: the live error check marks it within 3 s", String(format: "%.2fs", lint))
        let rt = model.language.roundTrips
        for m in ["lint", "complete"] {
            if let v = rt[m]?.sorted(), !v.isEmpty {
                note(String(format: "measure language process %@: median %.0f ms over %d calls", m, v[v.count / 2], v.count))
            }
        }
    }

    /// Diagnosis: the editor calls one Debug session makes, 600 times, alone.
    @MainActor func webCallsCheck() async {
        await next("prompt")
        func footprint(_ pid: pid_t) -> Double {
            var info = rusage_info_v4()
            let r = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            return r == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : -1
        }
        let wv = model.editor.webView
        let web = wv.responds(to: NSSelectorFromString("_webProcessIdentifier"))
            ? pid_t(wv.value(forKey: "_webProcessIdentifier") as? Int ?? 0) : 0
        let file = floodDir().appendingPathComponent("calls.py")
        try? "total = 0\nfor i in range(3):\n    total += i\nprint(total)\n".write(to: file, atomically: true, encoding: .utf8)
        model.load(file)
        await pause(1)
        let variant = ProcessInfo.processInfo.environment["EGEPY_WEB_VARIANT"] ?? "all"
        let id = model.activeID ?? ""
        note(String(format: "measure web calls %@: start %.1f MB", variant, footprint(web)))
        let rounds = Int(ProcessInfo.processInfo.environment["EGEPY_WEB_N"] ?? "") ?? 600
        for k in 1...rounds {
            switch variant {
            case "all":
                model.editor.setReadOnly(true); model.editor.setExecutionLine(id: id, 3)
                model.editor.setExecutionLine(id: nil, nil); model.editor.setReadOnly(false)
            case "readonly": model.editor.setReadOnly(true); model.editor.setReadOnly(false)
            case "execpause":
                model.editor.setExecutionLine(id: id, 3); await pause(0.02); model.editor.setExecutionLine(id: nil, nil)
            case "ropause":
                model.editor.setReadOnly(true); await pause(0.02); model.editor.setReadOnly(false)
            case "j1", "j2":
                let msg = variant == "j1" ? ", readOnlyMessage: { value: 'Editing is disabled while debugging.' }" : ""
                _ = await jsValue("""
                    const e = monaco.editor.getEditors()[0], m = e.getModel();
                    e.updateOptions({ readOnly: true\(msg) });
                    const ids = m.deltaDecorations([], [{ range: new monaco.Range(3, 1, 3, 1), options: { isWholeLine: true,
                        className: 'pye-exec-line', glyphMarginClassName: 'pye-exec-arrow',
                        overviewRuler: { color: '#F5C400', position: monaco.editor.OverviewRulerLane.Full } } }]);
                    await new Promise(r => setTimeout(r, 20));
                    m.deltaDecorations(ids, []);
                    e.updateOptions({ readOnly: false\(msg) });
                    return 1;
                    """)
            case "snaponly": _ = await model.editor.snapshot(id: id)
            case "marksonly": model.editor.setExpressionMarks(id: nil, [:])
            case "debugseq", "debugfocus":
                _ = await model.editor.snapshot(id: id)
                model.editor.setReadOnly(true)
                if variant == "debugfocus" { model.window?.makeFirstResponder(model.shell.textView) }
                model.editor.setExecutionLine(id: id, 3)
                model.editor.setExpressionMarks(id: nil, [:])
                await pause(0.02)
                model.editor.setExecutionLine(id: nil, nil)
                model.editor.setReadOnly(false)
                if variant == "debugfocus" { model.window?.makeFirstResponder(model.editor.webView) }
            case "execline": model.editor.setExecutionLine(id: id, 3); model.editor.setExecutionLine(id: nil, nil)
            case "opts_msg":
                _ = await jsValue("""
                    const e = monaco.editor.getEditors()[0];
                    for (const ro of [true, false]) e.updateOptions({ readOnly: ro, readOnlyMessage: { value: 'Editing is disabled.' } });
                    return 1;
                    """)
            case "opts_plain":
                _ = await jsValue("""
                    const e = monaco.editor.getEditors()[0];
                    for (const ro of [true, false]) e.updateOptions({ readOnly: ro });
                    return 1;
                    """)
            default: break
            }
            await pause(rounds > 1000 ? 0.01 : 0.03)
            if k % max(150, rounds / 10) == 0 { note(String(format: "measure web calls %@: after %d: %.1f MB", variant, k, footprint(web))) }
        }
    }

    /// 200 Runs and 100 Debug sessions: the memory of the app, its backend
    /// and the editor's web process, at the start and along the way.
    @MainActor func longSessionCheck() async {
        await next("prompt")
        func footprint(_ pid: pid_t) -> Double {
            var info = rusage_info_v4()
            let r = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            return r == 0 ? Double(info.ri_phys_footprint) / 1_048_576 : -1
        }
        let web: pid_t = {
            let wv = model.editor.webView
            if wv.responds(to: NSSelectorFromString("_webProcessIdentifier")),
               let n = wv.value(forKey: "_webProcessIdentifier") as? Int { return pid_t(n) }
            return 0
        }()
        let dir = floodDir()
        let file = dir.appendingPathComponent("session.py")
        try? "import random\ndata = [random.random() for _ in range(20000)]\nprint('run', len(data), sum(1 for x in data if x < 2))\n"
            .write(to: file, atomically: true, encoding: .utf8)
        model.load(file)
        await pause(0.5)
        var samples: [(String, Double, Double, Double)] = []
        func sample(_ label: String) {
            let s = (label, footprint(getpid()), model.backendPID.map(footprint) ?? -1, web > 0 ? footprint(web) : -1)
            samples.append(s)
            note(String(format: "measure memory %@: app %.1f MB, backend %.1f MB, web %.1f MB", label, s.1, s.2, s.3))
        }
        func oneRun() async -> Bool {
            model.run()
            let ok = await next("run_end", timeout: 20)
            await next("prompt")
            return ok
        }
        for _ in 0..<10 { _ = await oneRun() }               // warm up (first runs load caches)
        sample("start (after 10 warm-up runs)")
        var failures = 0
        for k in 1...200 {
            if !(await oneRun()) { failures += 1 }
            if k % 50 == 0 { sample("after \(k) runs") }
        }
        var webFrames: [String] = []
        let wv = model.editor.webView
        wv.postsFrameChangedNotifications = true
        let frameObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: wv,
                                                                   queue: .main) { _ in
            MainActor.assumeIsolated { webFrames.append("\(Int(wv.frame.width))x\(Int(wv.frame.height))") }
        }
        defer { NotificationCenter.default.removeObserver(frameObserver) }
        let debugSessions = Int(ProcessInfo.processInfo.environment["EGEPY_LONG_DEBUG"] ?? "") ?? 100
        switch ProcessInfo.processInfo.environment["EGEPY_LONG_VARIANT"] {          // diagnosis only
        case "nocallstack": model.callStackVisible = false
        case "novariables": model.variablesVisible = false
        case "noexpandable":
            try? "print('run', 20000, 20000)\n".write(to: file, atomically: true, encoding: .utf8)
        default: break
        }
        let clearEvery = ProcessInfo.processInfo.environment["EGEPY_LONG_CLEAR"] != nil     // experiment: Shell text out
        for k in 1...debugSessions {
            if clearEvery && k % 25 == 1 { model.clearShell() }
            model.debugRun()
            let stopped = await next("stopped", timeout: 20)
            await next("paused_prompt")
            model.continueOrPause()
            let ended = await next("run_end", timeout: 20)
            await next("prompt")
            if !(stopped && ended) { failures += 1 }
            if k % (debugSessions > 300 ? 150 : 25) == 0 { sample("after 200 runs + \(k) debug sessions") }
            if ProcessInfo.processInfo.environment["EGEPY_LONG_DIAG"] != nil && k == 100 {
                note("long diag: editor frame changes in 100 Debug sessions: \(webFrames.count), sizes \(Array(Set(webFrames)).sorted())")
                note("long diag: editor bridge calls so far: \(model.editor.callCounts.sorted { $0.value > $1.value }.map { "\($0.value)× \($0.key.prefix(60))" })")
            }
            if ProcessInfo.processInfo.environment["EGEPY_LONG_DIAG"] != nil && (k == 100 || k == 300) {
                note("long diag: heap point \(k) - pausing 25 s")
                await pause(25)
            }
        }
        if ProcessInfo.processInfo.environment["EGEPY_LONG_DIAG"] != nil {
            let js = await jsValue("""
                const m = monaco.editor.getEditors()[0].getModel();
                return [monaco.editor.getModels().length, m ? m.getAllDecorations().length : -1,
                        document.querySelectorAll('*').length];
                """) as? [Int] ?? []
            note("long diag: monaco models / decorations on the model / DOM nodes: \(js); Shell \(shellText.count) characters, "
                 + "\(model.shell.lineCount) lines")
            let before = footprint(web)
            let pool = model.editor.webView.configuration.processPool
            let gc = NSSelectorFromString("_garbageCollectJavaScriptObjects")
            if pool.responds(to: gc) {
                pool.perform(gc)
                await pause(3)
                note(String(format: "long diag: web %.1f MB -> %.1f MB after a forced JavaScript garbage collection", before, footprint(web)))
            } else { note("long diag: no forced GC available") }
            note("long diag: app pid \(getpid()) - pausing 40 s for `leaks`")
            await pause(40)
        }
        check(failures == 0, "long: 200 Runs + 100 Debug sessions all finished", "\(failures) failed")
        // Debug's first sessions allocate once (panels, call stack); after that it must stay flat.
        if samples.count >= 9 {
            let d1 = samples[5].1, d4 = samples[8].1
            check(d4 - d1 < 8, "long: flat across Debug sessions 25 -> 100", String(format: "%.1f -> %.1f MB", d1, d4))
        }
        check(clearEvery || shellText.components(separatedBy: "run 20000 20000\n").count > 50, "long: the program's output shown")
        let first = samples[0], last = samples[samples.count - 1]
        check(last.1 - first.1 < 40, "long: the app's memory does not keep growing (under +40 MB)",
              String(format: "%.1f -> %.1f MB", first.1, last.1))
        check(last.2 < first.2 + 20, "long: the backend's memory does not keep growing", String(format: "%.1f -> %.1f MB", first.2, last.2))
        if web > 0 {
            check(last.3 - first.3 < 60, "long: the editor's memory does not keep growing", String(format: "%.1f -> %.1f MB", first.3, last.3))
        }
    }

    /// Run in Terminal: the command (caught instead of opening Terminal) is run
    /// as Terminal would run it - zsh and bash - in a folder and file whose
    /// names have spaces and Turkish letters; what the program sees (argv,
    /// folder, the whole sys.path, UTF-8 mode, Turkish text in and out) must
    /// be what it sees under the Run button.
    @MainActor private func terminalScenario(dir: URL) async {
        let folder = dir.appendingPathComponent("Ödev Klasörü çğıİöşü", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("şekil ödevi.py")
        try? """
            import os, sys
            print("Merhaba çğıİöşü ÇĞÖŞÜ")
            name = input("Adın: ")
            print("Selam", name, len(name))
            print("ARGV", sys.argv[0])
            print("CWD", os.path.basename(os.getcwd()))
            print("PATH", sys.path)
            print("FLAGS", sys.flags.utf8_mode, sys.flags.dont_write_bytecode)
            """.write(to: file, atomically: true, encoding: .utf8)
        model.load(file)
        await pause(0.4)
        var command: String?
        model.terminalCommandForTest = { command = $0 }
        defer { model.terminalCommandForTest = nil }
        press("r", keyCode: 15, modifiers: [.control, .command])          // ⌃⌘R
        for _ in 0..<40 where command == nil { await pause(0.05) }
        check(command != nil, "terminal: ⌃⌘R asks for Run in Terminal")
        let menu = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items)
            .first { $0.action == #selector(AppDelegate.runInTerminal(_:)) }
        check(menu?.title == "Run in Terminal" && menu?.keyEquivalent == "r"
              && menu?.keyEquivalentModifierMask == [.control, .command], "terminal: Run menu item with ⌃⌘R")
        guard let command else { return }
        check(command.contains(TerminalRunner.quote(folder.path)) && command.contains(TerminalRunner.quote(file.path))
              && command.contains(model.paths.python.path), "terminal: the command (visible in Terminal)", command)

        func lines(_ text: String) -> [String] {
            text.components(separatedBy: "\n").filter { l in
                ["Merhaba", "Selam", "ARGV", "CWD", "PATH", "FLAGS"].contains { l.hasPrefix($0) || l.contains("Adın: Selam") }
            }.map { $0.replacingOccurrences(of: "Adın: ", with: "") }
        }
        // As Terminal runs it: the command line typed into a shell.
        var terminalOut: [String: [String]] = [:]
        for shell in ["/bin/zsh", "/bin/bash"] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: shell)
            p.arguments = ["-c", command]
            let out = Pipe(), inp = Pipe()
            p.standardOutput = out
            p.standardInput = inp
            p.standardError = FileHandle.nullDevice
            try? p.run()
            try? inp.fileHandleForWriting.write(contentsOf: Data("Ayşe\n".utf8))
            try? inp.fileHandleForWriting.close()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            terminalOut[shell] = lines(String(decoding: data, as: UTF8.self))
        }
        // The same file under the Run button.
        model.clearShell()
        model.run()
        await next("input_request")
        model.shell.typeAndSubmit("Ayşe")
        await next("run_end")
        await next("prompt")
        let runLines = lines(shellText.components(separatedBy: "%Run şekil ödevi.py").last ?? "")
        check(runLines.count == 6 && runLines.contains("Selam Ayşe 4") && runLines.contains("ARGV " + file.path)
              && runLines.contains("CWD Ödev Klasörü çğıİöşü") && runLines.contains("FLAGS 1 1"),
              "terminal: the file runs under Run (Turkish names and text)", runLines.joined(separator: " | "))
        for (shell, got) in terminalOut.sorted(by: { $0.key < $1.key }) {
            check(got == runLines, "terminal: \(shell) sees what Run sees (argv, folder, sys.path, UTF-8, text)",
                  "\(got.joined(separator: " | ")) <> \(runLines.joined(separator: " | "))")
        }
        // The fallback (.command file) shows the command, then runs it.
        let script = TerminalRunner.script(for: command)
        check(script.hasPrefix("#!/bin/sh\nprintf '%s\\n' '$ cd ") && script.hasSuffix(command + "\n"),
              "terminal: the .command fallback shows the command, then runs it", script)
    }

    @MainActor private func packagesScenario(dir: URL) async {
        let pm = model.packages
        check(PackageManager.validSpecs("--index-url http://x") == nil && PackageManager.validSpecs("numpy; rm -rf ~") == nil,
              "packages: pip options / shell text refused as names")
        check(PackageManager.validSpecs("numpy matplotlib==3.10.*")?.count == 2, "packages: valid specs accepted")

        let t0 = Date()
        let ok = await pm.install("numpy matplotlib")
        note(String(format: "install numpy+matplotlib: %.1fs", Date().timeIntervalSince(t0)))
        let names = Set(pm.installed.map(\.id))
        check(ok && names.contains("numpy") && names.contains("matplotlib"), "packages: numpy + matplotlib installed",
              String(pm.log.suffix(600)))
        check(!pm.installed.contains { $0.id == "pip" }, "packages: list shows only EgePy's packages")

        // matplotlib window during Run
        let file = dir.appendingPathComponent("plot_me.py")
        try? Self.plotScript.write(to: file, atomically: true, encoding: .utf8)
        model.load(file)
        await pause(0.4)
        let before = shellText.count
        drainEvents()
        model.run()
        var sawWindow = false
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if backendWindows() > 0 { sawWindow = true; break }
            let fresh = String(shellText.dropFirst(before))      // only this Run's output
            if fresh.contains("program continued") || fresh.contains("Traceback") { break }
            await pause(0.25)
        }
        check(sawWindow, "packages: matplotlib window opens during Run", String(shellText.suffix(500)))
        await next("run_end", timeout: 60)
        await next("prompt")
        check(shellText.contains("sum 10") && shellText.contains("backend macosx"), "packages: numpy works, macosx backend",
              String(shellText.suffix(400)))
        check(shellText.contains("program continued after the plot"), "packages: program continues after showing a plot")

        // Install -> import -> remove -> import fails
        let installedTabulate = await pm.install("tabulate")
        check(installedTabulate && pm.installed.contains { $0.id == "tabulate" }, "packages: small package installed")
        let probe = dir.appendingPathComponent("probe.py")
        try? "import tabulate\nprint('tabulate', tabulate.__version__)\n".write(to: probe, atomically: true, encoding: .utf8)
        model.load(probe)
        await pause(0.3)
        drainEvents()
        model.run()
        await next("run_end"); await next("prompt")
        check(shellText.contains("tabulate 0."), "packages: installed package imports in Run")
        if let w = (NSApp.delegate as? AppDelegate)?.packagesWindow {
            w.show()
            w.ui.selection = "numpy"
            await pm.fetchInfo("numpy")
            await snapshotWindow(w.window, "packages_window")
        }
        let removed = await pm.uninstall("tabulate")
        check(removed && !pm.installed.contains { $0.id == "tabulate" }, "packages: package removed")
        drainEvents()
        model.run()
        await next("run_end"); await next("prompt")
        check(shellText.contains("ModuleNotFoundError: No module named 'tabulate'"), "packages: removed package no longer imports")
        let bundle = Bundle.main.bundleURL.path
        check(!pm.installed.isEmpty && !PackageManager.sitePackages.path.hasPrefix(bundle), "packages: stored outside the app bundle")
    }

    @MainActor private func snapshotWindow(_ window: NSWindow?, _ name: String) async {
        guard let dir = ProcessInfo.processInfo.environment["EGEPY_SNAPSHOT_DIR"],
              let view = window?.contentView?.superview ?? window?.contentView else { return }
        await pause(0.6)
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let url = URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        note("snapshot: \(url.path)")
    }

    // MARK: - Tabs, folders, multi-file (Stage 3)

    /// Sends a key with modifiers through the window, like a real key press.
    @MainActor private func press(_ chars: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        guard let window = model.window else { return }
        window.makeFirstResponder(model.editor.webView)
        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                    context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                    isARepeat: false, keyCode: keyCode) {
            NSApp.sendEvent(e)
        }
    }

    @MainActor private func typeInActive(_ text: String) async {
        await js("""
            const e = monaco.editor.getEditors()[0], m = e.getModel(), l = m.getLineCount();
            e.executeEdits('selftest', [{ range: new monaco.Range(l, m.getLineMaxColumn(l), l, m.getLineMaxColumn(l)), text: \(Self.jsString(text)) }]);
            return 1;
            """)
        await pause(0.3)
    }

    @MainActor private func tabsScenario(dir: URL) async {
        let proj = dir.appendingPathComponent("proj", isDirectory: true)
        try? FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        let main = proj.appendingPathComponent("main.py"), helper = proj.appendingPathComponent("helper.py")
        try? "import helper\n\nresult = helper.add(2, 3)\nprint('result', result)\n".write(to: main, atomically: true, encoding: .utf8)
        try? "def add(a, b):\n    s = a + b\n    return s\n".write(to: helper, atomically: true, encoding: .utf8)

        // Toolbar defaults include New / Open / Save.
        let ids = Set(model.window?.toolbar?.items.map(\.itemIdentifier.rawValue) ?? [])
        check(ids.isSuperset(of: ["new", "open", "save"]), "toolbar: New / Open / Save shown by default", "\(ids)")

        // ⌘T new tab, ⌃Tab / ⌃⇧Tab switching, ⌘W close.
        model.load(main)
        await pause(0.3)
        let before = model.documents.count
        press("t", keyCode: 17, modifiers: [.command])
        await pause(0.4)
        check(model.documents.count == before + 1 && model.fileURL == nil, "keys: ⌘T opens a new tab",
              "\(model.documents.count) tabs")
        let newID = model.activeID
        let order = model.documents.map(\.id)
        let i = order.firstIndex(of: newID ?? "") ?? 0
        press("\t", keyCode: 48, modifiers: [.control])
        await pause(0.3)
        check(model.activeID == order[(i + 1) % order.count], "keys: ⌃Tab shows the next tab")
        press("\t", keyCode: 48, modifiers: [.control, .shift])
        await pause(0.3)
        press("\t", keyCode: 48, modifiers: [.control, .shift])
        await pause(0.3)
        check(model.activeID == order[(i - 1 + order.count) % order.count], "keys: ⌃⇧Tab shows the previous tab")
        press("\t", keyCode: 48, modifiers: [.control])
        await pause(0.3)
        check(model.activeID == newID, "keys: back to the new tab")
        press("w", keyCode: 13, modifiers: [.command])
        await pause(0.4)
        check(model.documents.count == before && model.document(newID) == nil, "keys: ⌘W closes the tab")

        // Per-tab dirty state and breakpoints; a cancelled close keeps the tab.
        model.load(helper)
        await pause(0.3)
        await toggleBreakpoint(line: 2)
        model.load(main)
        await pause(0.3)
        await typeInActive("\n# edited")
        let mainDoc = model.document(url: main), helperDoc = model.document(url: helper)
        check(mainDoc?.isDirty == true && helperDoc?.isDirty == false, "tabs: dirty state per tab")
        check(helperDoc?.breakpoints == [2] && model.breakpoints.isEmpty, "tabs: breakpoints per tab",
              "\(helperDoc?.breakpoints ?? []) / \(model.breakpoints)")
        SelfTest.autoAnswer = .cancel
        _ = await model.close(mainDoc!.id)
        check(model.document(url: main) != nil, "tabs: cancelling the save prompt keeps the tab")
        SelfTest.autoAnswer = .discard
        if let a = model.document(url: main) { _ = await model.close(a.id) }
        model.load(main)
        await pause(0.3)

        // Folder in the navigator; clicking a file opens it.
        model.openFolder(proj)
        await pause(0.6)
        check(model.layout?.fileTree.root?.url == proj && model.navigatorVisible, "navigator: folder shown")
        model.layout?.fileTree.onOpenFile?(helper)
        await pause(0.3)
        check(model.fileURL == helper, "navigator: clicking a file opens its tab")
        await snapshot("tabs_navigator")

        // Debugger stops in the imported module and switches tabs.
        model.load(main)
        await pause(0.3)
        model.debugRun()
        await next("stopped")
        check(model.debug.frames.map(\.file) == ["helper.py", "main.py"] && model.fileURL == helper,
              "debug: breakpoint in an imported module opens its tab",
              "\(model.debug.frames.map(\.file)) active \(model.fileURL?.lastPathComponent ?? "-")")
        await snapshot("debug_other_file")
        model.selectFrame(1)
        await pause(0.3)
        check(model.fileURL == main, "debug: selecting the caller frame switches back")
        model.stop()
        await next("prompt")
        if let h = model.document(url: helper) { model.activate(h.id); await toggleBreakpoint(line: 2) }

        // An unsaved edit in the imported module is what runs.
        model.load(helper)
        await pause(0.3)
        await js("""
            const m = monaco.editor.getEditors()[0].getModel();
            m.pushEditOperations([], [{ range: new monaco.Range(2, 1, 2, m.getLineMaxColumn(2)), text: '    s = a * b' }], () => null);
            return 1;
            """)
        await pause(0.3)
        model.load(main)
        await pause(0.3)
        model.run()
        await next("run_end"); await next("prompt")
        check(shellText.contains("result 6"), "run: edited (unsaved) module is saved and used",
              String(shellText.suffix(120)))

        // Traceback in the module: the link opens that tab.
        try? "def add(a, b):\n    return a / 0\n".write(to: helper, atomically: true, encoding: .utf8)
        if let h = model.document(url: helper) { _ = await model.close(h.id) }
        model.load(main)
        await pause(0.3)
        model.run()
        await next("explain"); await next("prompt")
        check(clickShellLink(containing: "helper.py"), "traceback: link into the imported module")
        await pause(0.5)
        let line = await cursorLine()
        check(model.fileURL == helper && line == 2, "traceback: opens the module's tab at the line",
              "\(model.fileURL?.lastPathComponent ?? "-"):\(line)")

        // Library files (go to definition into Python itself) open read-only.
        let osFile = Bundle.main.resourceURL!.appendingPathComponent("python/lib/python3.13/os.py")
        model.openLocation(path: osFile.path, line: 10)
        await pause(0.5)
        let ro = await jsValue("return monaco.editor.getEditors()[0].getRawOptions().readOnly;") as? Bool
        check(model.active?.isReadOnly == true && ro == true, "definition: library files open read-only")

        // Unsaved work is backed up for crash recovery.
        let scratch = model.newTab(text: "print('backup me')", dirty: true)
        await model.backupNow()
        let entries = model.backups.pending()
        check(entries.contains { $0.id == scratch.id && $0.text.contains("backup me") }, "backup: unsaved tab written")
        _ = await model.close(scratch.id)
        check(!model.backups.pending().contains { $0.id == scratch.id }, "backup: removed when the tab is closed")

        // File > Open Recent menu builds.
        let recent = NSMenu(title: "Open Recent")
        (NSApp.delegate as? AppDelegate)?.menuNeedsUpdate(recent)
        check(recent.items.contains { $0.title == "Clear Menu" }, "menu: Open Recent builds")
        model.navigatorVisible = true
    }

    // MARK: - Crash restore (Tests/crash_restore_test.sh)

    @MainActor func crashScenario(phase: String) async {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["EGEPY_CRASH_FILE"] else { finish(timeout: false); return }
        let file = URL(fileURLWithPath: path)
        await next("prompt")
        if phase == "prepare" {
            model.load(file)
            await pause(0.4)
            await typeInActive("\nprint('edited before crash')")
            _ = model.newTab(text: "print('rescued untitled')", dirty: true)
            await model.backupNow()
            note("prepared \(model.backups.pending().count) backups; killing myself")
            try? (log.joined(separator: "\n") + "\n").write(to: output, atomically: true, encoding: .utf8)
            kill(getpid(), SIGKILL)
        } else {
            await pause(2.0)                       // the restore prompt (auto-accepted) runs after launch
            let fileDoc = model.document(url: file)
            let fileText = fileDoc.flatMap { _ in nil as String? }
            _ = fileText
            var restoredFile = false, restoredUntitled = false
            if let d = fileDoc, let snap = await model.editor.snapshot(id: d.id) {
                restoredFile = d.isDirty && snap.text.contains("edited before crash")
            }
            for d in model.documents where d.url == nil {
                if let snap = await model.editor.snapshot(id: d.id), snap.text.contains("rescued untitled") {
                    restoredUntitled = d.isDirty
                }
            }
            let onDisk = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            check(restoredFile, "crash: edited file restored (unsaved)")
            check(restoredUntitled, "crash: untitled tab restored")
            check(!onDisk.contains("edited before crash"), "crash: the file on disk was not overwritten")
            // Save after the restore: asks only when the file changed while EgePy was not running.
            if let d = fileDoc {
                model.activate(d.id)
                await pause(0.6)
                let asked = model.diskPromptCount
                SelfTest.conflictAnswer = .cancel
                press("s", keyCode: 1, modifiers: [.command])
                await pause(1.0)
                let after = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
                if env["EGEPY_CRASH_EXPECT"] == "conflict" {
                    check(model.diskPromptCount == asked + 1 && after == onDisk && d.isDirty,
                          "crash: file changed while closed - the first Save asks (Cancel keeps both)",
                          "\(model.diskPromptCount - asked) questions, disk \(after.debugDescription)")
                } else {
                    check(model.diskPromptCount == 0 && after.contains("edited before crash") && !d.isDirty,
                          "crash: file unchanged while closed - Save writes without a question",
                          "\(model.diskPromptCount) questions")
                }
            }
            finish(timeout: false)
        }
    }

    // MARK: - Error explanations (Stage 2)

    private static let explainScript = """
    def average(scores):
        total = 0
        for i in range(len(scores) + 1):
            total += scores[i]
        return total / len(scores)

    marks = [90, 72, 85, 64, 99]
    print(average(marks))
    """

    /// Clicks the first Shell link whose text contains `text` (or whose URL contains it).
    @MainActor private func clickShellLink(containing text: String) -> Bool {
        let storage = model.shell.textView.textStorage!
        var hit: (URL, Int)?
        storage.enumerateAttribute(.link, in: NSRange(location: 0, length: storage.length), options: .reverse) { value, range, stop in
            guard let url = value as? URL else { return }
            let label = (storage.string as NSString).substring(with: range)
            if label.contains(text) || url.absoluteString.contains(text) { hit = (url, range.location); stop.pointee = true }
        }
        guard let (url, index) = hit else { return false }
        _ = model.shell.textView.delegate?.textView?(model.shell.textView, clickedOnLink: url, at: index)
        return true
    }

    @MainActor private func cursorLine() async -> Int {
        await jsValue("return monaco.editor.getEditors()[0].getPosition().lineNumber;") as? Int ?? -1
    }

    @MainActor private func explanationScenario(dir: URL) async {
        let file = dir.appendingPathComponent("explain_me.py")
        try? Self.explainScript.write(to: file, atomically: true, encoding: .utf8)
        model.load(file)
        await pause(0.4)
        model.clearShell()
        model.run()
        await next("explain")
        await next("prompt")
        let what = model.lastExplanation?["what"] as? String ?? ""
        check(what.contains("The list `scores` has 5 items, so its valid indexes are 0 to 4") && what.contains("(`i` is 5)"),
              "explain: real values in the explanation", what)
        check(shellText.contains("💡 IndexError") && shellText.contains("WHAT HAPPENED") && shellText.contains("HOW TO FIX"),
              "explain: card shown in the Shell")
        if SelfTest.snapshotsRequested {          // show the whole card: Shell gets the full height
            model.editorVisible = false
            await pause(0.5)
            model.shell.scrollToBottom()
            await snapshot("explain_card")
            model.editorVisible = true
            await pause(0.5)
        }

        // Traceback line -> editor line.
        check(clickShellLink(containing: "line 4"), "traceback: line is a link")
        await pause(0.4)
        let l1 = await cursorLine()
        check(l1 == 4, "traceback: click jumps to the line", "cursor at \(l1)")
        check(clickShellLink(containing: "Go to line"), "explain: 'Go to line' link")

        // Post-mortem (Debug): explanation + clicking selects the frame.
        model.debugRun()
        await next("stopped")                      // entry (no breakpoints)
        model.debugCommand(.continue)
        await next("explain")
        await next("stopped")
        check(model.debug.stopReason == "exception" && model.debug.frames.map(\.line) == [4, 8],
              "post-mortem: stopped at the error", "\(model.debug.frames.map(\.line))")
        _ = clickShellLink(containing: "line 8")
        await pause(0.4)
        let l2 = await cursorLine()
        check(model.debug.selectedFrame == 1 && l2 == 8, "post-mortem: traceback click selects the frame",
              "frame \(String(describing: model.debug.selectedFrame)), cursor \(l2)")
        model.stop()
        await next("prompt")

        // ModuleNotFoundError -> Manage Packages with the right name.
        let mod = dir.appendingPathComponent("needs_package.py")
        try? "import cv2\n".write(to: mod, atomically: true, encoding: .utf8)
        model.load(mod)
        await pause(0.3)
        model.run()
        await next("explain")
        await next("prompt")
        check(clickShellLink(containing: "egepy-action"), "explain: package action link")
        await pause(0.4)
        let pw = (NSApp.delegate as? AppDelegate)?.packagesWindow
        check(pw?.window?.isVisible == true && pw?.ui.query == "opencv-python",
              "explain: opens Manage Packages with the package name", pw?.ui.query ?? "-")
        pw?.window?.orderOut(nil)
    }

    // MARK: - Code intelligence (Stage 1)

    @MainActor private func jsValue(_ code: String) async -> Any? {
        try? await model.editor.webView.callAsyncJavaScript(code, arguments: [:], in: nil, contentWorld: .page)
    }

    /// Completion labels through the real bridge (Monaco -> Swift -> egepy_lsp).
    @MainActor private func complete(_ source: String) async -> [String] {
        let lines = source.components(separatedBy: "\n")
        let js = """
            const r = await editorAPI.lspCall('complete', {source: \(Self.jsString(source)), line: \(lines.count), column: \(lines.last!.count)});
            return r ? r.items.map(i => i.label) : null;
            """
        return await jsValue(js) as? [String] ?? []
    }

    private static func jsString(_ s: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: [s])
        return String(data: data, encoding: .utf8)!.dropFirst().dropLast().description
    }

    private static let intelScript = """
    import os
    import math

    def area(width, height):
        \"\"\"Area of a rectangle.\"\"\"
        return width * height

    unused_local = 1
    print(area(2, 3), undefined_thing)
    """

    @MainActor private func codeIntelligenceScenario(dir: URL) async {
        let file = dir.appendingPathComponent("intel.py")
        try? Self.intelScript.write(to: file, atomically: true, encoding: .utf8)
        model.load(file)
        await pause(1.6)                        // debounced lint + language process warm-up

        // Live diagnostics are on the model as Monaco markers.
        let markers = await jsValue("return editorAPI.markers();") as? [[String: Any]] ?? []
        let codes = Set(markers.compactMap { $0["code"] as? String })
        check(codes.isSuperset(of: ["UnusedImport", "UndefinedName"]), "lint: unused import + undefined name marked",
              "\(markers)")
        check(!codes.contains("UnusedVariable"), "lint: module-level variables are not 'unused'")

        // The real suggest widget, filled by the jedi provider.
        _ = await jsValue("""
            const e = monaco.editor.getEditors()[0];
            const m = e.getModel();
            const last = m.getLineCount(), end = m.getLineMaxColumn(last);
            e.executeEdits('selftest', [{ range: new monaco.Range(last, end, last, end), text: '\\nmath.' }]);
            e.setPosition({ lineNumber: last + 1, column: 6 });
            e.focus();
            e.trigger('selftest', 'editor.action.triggerSuggest', {});
            return true;
            """)
        var shown: [String] = []
        let s0 = Date()
        repeat {                                 // usually ~0.1 s; much longer in the Thread Sanitizer build
            await pause(0.2)
            shown = await jsValue("""
                return Array.from(document.querySelectorAll('.suggest-widget .monaco-list-row .label-name'))
                    .map(n => n.textContent);
                """) as? [String] ?? []
        } while !(shown.contains("sqrt") || shown.contains("acos")) && Date().timeIntervalSince(s0) < 6
        check(shown.contains("sqrt") || shown.contains("acos"), "complete: suggest widget shows jedi items", "\(shown.prefix(8))")
        await snapshot("intel_suggest")
        _ = await jsValue("monaco.editor.getEditors()[0].trigger('selftest', 'hideSuggestWidget', {}); return 1;")

        // Hover over the call of `area` (line 9).
        _ = await jsValue("""
            const e = monaco.editor.getEditors()[0];
            e.setPosition({ lineNumber: 9, column: 8 });
            e.trigger('selftest', 'editor.action.showHover', {});
            return 1;
            """)
        await pause(1.2)
        let hover = await jsValue("return Array.from(document.querySelectorAll('.monaco-hover-content')).map(n => n.textContent).join(' | ');") as? String ?? ""
        check(hover.contains("area(width, height)") && hover.contains("Area of a rectangle"), "hover: signature + docstring",
              String(hover.prefix(200)))
        await snapshot("intel_hover")

        // Signature help and definition through the bridge.
        let sig = await jsValue("""
            const r = await editorAPI.lspCall('signature', {source: 'def box(w, h):\\n    pass\\nbox(1, ', line: 3, column: 7});
            return r && r.length ? r[0].active : -1;
            """) as? Int
        check(sig == 1, "signature: active parameter", "\(String(describing: sig))")
        let def = await jsValue("""
            const r = await editorAPI.lspCall('definition', {source: 'def helper():\\n    pass\\nhelper()', line: 3, column: 2});
            return r && r.length ? r[0].line : -1;
            """) as? Int
        check(def == 1, "definition: same file", "\(String(describing: def))")

        // Latency through the whole bridge.
        var times: [Double] = []
        let src = Self.intelScript + "\nos.path."
        for _ in 0..<30 {
            let t = Date()
            _ = await complete(src)
            times.append(Date().timeIntervalSince(t) * 1000)
        }
        times.sort()
        let p50 = times[times.count / 2], p95 = times[Int(Double(times.count) * 0.95) - 1]
        note(String(format: "completion round trip (app bridge, 30 requests): p50 %.1f ms, p95 %.1f ms", p50, p95))
        check(p50 < 100, "complete: typical latency under 100 ms", String(format: "p50 %.1f", p50))

        if FileManager.default.fileExists(atPath: PackageManager.sitePackages.appendingPathComponent("numpy").path) {
            let np = await complete("import numpy as np\nnp.ar")
            check(np.contains("array") && np.contains("arange"), "complete: numpy from EgePy site-packages")
        }

        // Still works while a program runs...
        let loop = dir.appendingPathComponent("busy.py")
        try? "import time\nwhile True:\n    time.sleep(0.05)\n".write(to: loop, atomically: true, encoding: .utf8)
        model.load(loop)
        await pause(0.3)
        model.run()
        await pause(0.8)
        let whileRunning = await complete("import math\nmath.fl")
        check(model.state == .running && whileRunning.contains("floor"), "complete: while a program runs")
        model.stop()
        await next("prompt")

        // ...and while paused in the debugger. (The tab still holds the
        // "math." typed above: close it without saving, reopen from disk.)
        if let edited = model.document(url: file) { _ = await model.close(edited.id) }
        try? Self.intelScript.write(to: file, atomically: true, encoding: .utf8)
        model.load(file)
        await pause(0.4)
        await toggleBreakpoint(line: 6)
        model.debugRun()
        await next("stopped")
        let whilePaused = await complete("import math\nmath.fl")
        check(model.state == .paused && whilePaused.contains("floor"), "complete: while paused in the debugger")
        model.stop()
        await next("prompt")
        await toggleBreakpoint(line: 6)
    }

    private static let debugScript = """
    def fact(n):
        if n <= 1:
            return 1
        return n * fact(n - 1)

    items = list(range(1000))
    name = input("Name: ")
    r = fact(4)
    print(name, r)
    1 / 0
    """

    @MainActor private func debuggerScenario(dir: URL) async {
        let file = dir.appendingPathComponent("debug_me.py")
        try? Self.debugScript.write(to: file, atomically: true, encoding: .utf8)
        model.load(file)
        await pause(0.4)
        await toggleBreakpoint(line: 3)
        check(model.breakpoints == [3], "debug: breakpoint set from the editor", "\(model.breakpoints)")

        // Globals after a normal Run (F5 key through the window)
        press(functionKey: NSF5FunctionKey, keyCode: 96)
        check(await next("input_request", timeout: 8), "keys: F5 runs the script")
        model.shell.typeAndSubmit("Ada")
        await next("prompt")
        await next("scopes")
        check(rows().contains("Globals/r=24"), "variables: globals after Run", "\(rows().prefix(8))")

        // Debug to the breakpoint, answering input() on the way
        model.debugRun()
        await next("input_request")
        check(model.isDebugging && model.state == .waitingInput, "debug: input() while debugging")
        model.shell.typeAndSubmit("Ada")
        await next("stopped")
        check(model.state == .paused && model.debug.stopReason == "breakpoint", "debug: stopped at breakpoint")
        check(model.debug.frames.map(\.line) == [3, 4, 4, 4, 8], "debug: call stack of recursion",
              "\(model.debug.frames.map(\.line))")
        check(rows().contains("Locals/n=1"), "debug: locals of top frame", "\(rows().prefix(6))")
        await snapshot("paused_breakpoint")
        check(stepItemsInToolbar == 4, "toolbar: step buttons while debugging", "\(stepItemsInToolbar)")
        check(callStackHeight >= 70, "layout: Call Stack expands while debugging", "\(callStackHeight)")

        // Select the module frame: its globals, then expand the big list lazily
        model.selectFrame(4)
        await next("scopes")
        check(rows().contains("Globals/name='Ada'"), "frames: selecting a frame shows its variables")
        model.variables.expand(path: "Globals/items")
        await next("children")
        await pause(0.1)
        let r = rows()
        check(r.contains("Globals/items/[0]=0") && r.contains("Globals/items/… 900 more="),
              "variables: lazy paged children", "\(r.filter { $0.contains("items") }.prefix(4))")

        // Remove the breakpoint, then F6 (step over) twice and hit the exception
        await toggleBreakpoint(line: 3)
        check(model.breakpoints.isEmpty, "debug: breakpoint removed")
        press(functionKey: NSF6FunctionKey, keyCode: 97)
        check(await next("stopped", timeout: 8), "keys: F6 steps over")
        check(model.debug.frames.map(\.line) == [9], "step over: returns to line 9",
              "\(model.debug.frames.map(\.line))")
        check(rows().contains("Globals/r=24 *"), "variables: changed value highlighted",
              "\(rows().filter { $0.hasPrefix("Globals/r") })")
        press(functionKey: NSF6FunctionKey, keyCode: 97)
        await next("stopped")
        press(functionKey: NSF6FunctionKey, keyCode: 97)
        await next("stopped")
        check(model.debug.stopReason == "exception" && (model.debug.exception ?? "").contains("ZeroDivisionError"),
              "exception: program stops at the failing line", "\(model.debug.stopReason) \(model.debug.exception ?? "-")")
        check(model.debug.frames.first?.line == 10, "exception: line 10")
        await snapshot("paused_exception")
        model.continueOrPause()
        await next("run_end")
        await next("prompt")
        check(!model.isDebugging && model.state == .idle, "debug: session ends after Continue")

        // No breakpoints: pause on entry, F7 step into, then Stop while paused
        model.debugRun()
        await next("stopped")
        check(model.debug.stopReason == "entry" && model.debug.frames.first?.line == 1, "debug: entry stop without breakpoints")
        press(functionKey: NSF7FunctionKey, keyCode: 98)
        check(await next("stopped", timeout: 8), "keys: F7 steps into")
        check(model.debug.frames.first?.line == 6, "step into: next line", "\(model.debug.frames.map(\.line))")
        model.stop()
        await next("prompt")
        check(!model.isDebugging && model.state == .idle, "stop: while paused in the debugger")
    }

    private static let advancedScript = """
    def total(n):
        s = 0
        for i in range(n):
            s += i
        return s

    data = [3, 1, 2]
    result = total(1000)
    data.sort()
    print("result", result, data)
    """

    private func watchRows() -> [String] { model.watches.visibleRows() }

    @MainActor private func setCursor(line: Int) async {
        await js("monaco.editor.getEditors()[0].setPosition({lineNumber: \(line), column: 1}); return 1;")
        await pause(0.2)
    }

    /// Stage 4: conditional breakpoints, watches, Shell in the paused frame,
    /// Run to Cursor.
    @MainActor private func advancedDebuggerScenario(dir: URL) async {
        let file = dir.appendingPathComponent("advanced.py")
        try? Self.advancedScript.write(to: file, atomically: true, encoding: .utf8)
        model.load(file)
        await pause(0.4)
        let docID = model.activeID ?? ""

        // Conditional breakpoint from the editor API (same path as the dialog)
        await js("editorAPI.setBreakpointCondition(null, 4, 'i == 500'); return 1;")
        await pause(0.3)
        check(model.breakpoints == [4] && model.active?.conditions == [4: "i == 500"],
              "condition: conditional breakpoint stored", "\(model.breakpoints) \(model.active?.conditions ?? [:])")
        let condGlyph = (try? await model.editor.webView.callAsyncJavaScript(
            "return document.querySelectorAll('.pye-bp-cond').length", arguments: [:], in: nil, contentWorld: .page)) as? Int
        check(condGlyph == 1, "condition: distinct gutter marker", "\(String(describing: condGlyph)); window visible="
              + "\(model.window?.occlusionState.contains(.visible) ?? false)")
        model.editConditionAtCursor()
        check(await next("conditionEditor", timeout: 5), "condition: editor action reaches the condition dialog")

        // Watches (before running: listed without values)
        model.editWatch(nil, "s")
        model.editWatch(nil, "i * 2")
        model.editWatch(nil, "missing_name")
        await pause(0.2)
        // The idle Shell evaluates them in its (empty) globals right away.
        check(watchRows().prefix(3).map { $0.components(separatedBy: "=").first ?? "" } == ["s", "i * 2", "missing_name"],
              "watches: listed before running", "\(watchRows())")
        check(model.layout.map { !$0.watchesItem.isCollapsed } ?? false, "watches: panel visible")

        model.debugRun()
        await next("stopped")
        check(model.debug.stopReason == "breakpoint" && rows().contains("Locals/i=500"),
              "condition: stops only when i == 500", "\(rows().prefix(6))")
        let w = watchRows()
        check(w.contains("s=124750") && w.contains("i * 2=1000"), "watches: evaluated in the paused frame", "\(w)")
        check(w.contains { $0.hasPrefix("missing_name=NameError") && $0.hasSuffix(" !") }, "watches: errors shown as values", "\(w)")

        // Shell runs in the paused frame
        await next("paused_prompt")
        check(shellText.hasSuffix("(paused) >>> "), "shell: paused prompt", String(shellText.suffix(40)))
        model.shell.typeAndSubmit("s = 0")
        await next("scopes")
        await next("paused_prompt")
        check(rows().contains("Locals/s=0 *") && watchRows().contains("s=0 *"),
              "shell: assignment changes the program's local", "\(rows().prefix(6)) \(watchRows())")
        model.shell.typeAndSubmit("print('in frame', i)")
        await next("paused_prompt")
        check(shellText.contains("in frame 500"), "shell: expressions use the frame's variables")
        check(rows().contains("Locals/s=0 *"), "shell: change stays highlighted until the next step")
        check(model.state == .paused, "shell: still paused after Shell input")
        await snapshot("paused_watches")

        // Change the condition while paused; Continue honours the new one
        await js("editorAPI.setBreakpointCondition(null, 4, 'i == 900'); return 1;")
        await pause(0.3)
        model.debugCommand(.continue)
        await next("stopped")
        check(rows().contains("Locals/i=900 *") && watchRows().contains("s=279800 *"),
              "condition: edited while paused", "\(rows().prefix(5)) \(watchRows())")
        // Typed commands stay in the history; unused prompts from earlier stops do not.
        let emptyPrompts = shellText.components(separatedBy: "\n").dropLast().filter { $0 == "(paused) >>> " }.count
        check(emptyPrompts == 0 && shellText.hasSuffix("(paused) >>> "), "shell: old paused prompts removed on resume",
              "\(emptyPrompts)")

        // Run to Cursor (one-shot) after removing the breakpoint
        model.editor.removeBreakpoint(id: docID, line: 4)
        await pause(0.3)
        await setCursor(line: 9)
        model.runToCursor()
        await next("stopped")
        check(model.debug.stopReason == "cursor" && model.debug.frames.first?.line == 9,
              "run to cursor: stops at the caret line", "\(model.debug.stopReason) \(model.debug.frames.map(\.line))")
        model.debugCommand(.continue)
        await next("run_end")
        await next("prompt")
        check(shellText.contains("result 374750 [1, 2, 3]"), "shell: program saw the value set while paused")
        check(!shellText.components(separatedBy: "\n").contains("(paused) >>> ") && shellText.hasSuffix(">>> ")
              && !shellText.hasSuffix("(paused) >>> "), "shell: no paused prompt left after the session")

        // Idle: watches evaluate in the program's globals (the prompt's own
        // globals refresh comes first)
        await next("scopes")
        model.editWatch(nil, "data")
        await next("scopes")
        check(watchRows().contains("data=[1, 2, 3]"), "watches: evaluated after the run (globals)", "\(watchRows())")

        // Run to Cursor from idle: debug session without the entry stop
        await setCursor(line: 8)
        model.runToCursor()
        await next("stopped")
        check(model.debug.stopReason == "cursor" && model.debug.frames.first?.line == 8,
              "run to cursor: starts debugging and skips the entry stop",
              "\(model.debug.stopReason) \(model.debug.frames.map(\.line))")
        model.stop()
        await next("prompt")
        model.removeAllWatches()
        await pause(0.2)
        check(watchRows() == ["Add expression…="], "watches: remove all", "\(watchRows())")
    }

    private static let expressionScript = """
    def tax(p):
        return p * 0.18

    price, qty = 10, 3
    total = price * qty + tax(price)
    print("total", total)
    n = int(input("n? "))
    """

    @MainActor private func expressionMarks() async -> [[String: Any]] {
        let v = try? await model.editor.webView.callAsyncJavaScript("return editorAPI.expressionMarks()", arguments: [:],
                                                                     in: nil, contentWorld: .page)
        return v as? [[String: Any]] ?? []
    }

    /// Stage 4: Debug by Expressions (F7 through sub-expressions, value labels,
    /// red box on the failing sub-expression, Stop during input()).
    @MainActor private func expressionScenario(dir: URL) async {
        let file = dir.appendingPathComponent("expressions.py")
        try? Self.expressionScript.write(to: file, atomically: true, encoding: .utf8)
        model.load(file)
        await pause(0.4)
        model.debugByExpressions()
        await next("stopped")
        check(model.isExpressionDebugging && model.debug.stopReason == "entry", "expressions: session starts")
        var found: [[String: Any]] = []
        for _ in 0..<12 {
            model.debugCommand(.stepInto)    // (F7 key path: debuggerScenario)
            await next("stopped")
            await pause(0.1)
            let marks = await expressionMarks()
            if marks.contains(where: { ($0["after"] as? String ?? "").hasSuffix("→ 30") }) { found = marks; break }
        }
        check(!found.isEmpty, "expressions: F7 shows the value of price * qty", "\(found)")
        check(found.contains { $0["cls"] as? String == "pye-expr-done" }, "expressions: finished expression boxed")
        await snapshot("expression_step")
        // F7 at the call of tax(): into the user's function
        var enteredTax = false
        for _ in 0..<6 {
            model.debugCommand(.stepInto)    // (F7 key path: debuggerScenario)
            await next("stopped")
            if model.debug.frames.first?.name == "tax" { enteredTax = true; break }
        }
        check(enteredTax, "expressions: F7 enters the user's function", "\(model.debug.frames.map(\.name))")
        // Continue to input(), then Stop while it waits
        model.debugCommand(.continue)
        check(await next("input_request"), "expressions: int(input()) asks for input")
        await pause(0.2)
        model.stop()
        await next("prompt")
        check(!model.isDebugging && !model.isExpressionDebugging && model.state == .idle,
              "expressions: Stop while input() waits", "\(model.state)")
        check((await expressionMarks()).isEmpty, "expressions: marks cleared after the session")

        // Error: the failing sub-expression gets a red box (also in plain Debug)
        try? "values = [1, 2]\nidx = 5\nprint(values[0] + values[idx])\n".write(to: file, atomically: true, encoding: .utf8)
        if let doc = model.document(url: file) { model.editor.setText(id: doc.id, try! String(contentsOf: file, encoding: .utf8)) }
        await pause(0.3)
        model.debugByExpressions()
        await next("stopped")
        model.debugCommand(.continue)
        await next("stopped")
        let err = await expressionMarks()
        check(model.debug.stopReason == "exception" && err.contains {
            $0["cls"] as? String == "pye-expr-error" && ($0["range"] as? [Int]) == [3, 19, 3, 30] },
              "expressions: failing sub-expression boxed in red", "\(err)")
        await snapshot("expression_error")
        model.stop()
        await next("prompt")
    }

    private static let labScript = """
    import random
    a = int(input("First number: "))
    b = int(input("Second number: "))
    if a < 0:
        while True:
            pass
    print("Sum:", a + b)
    if a == 7:
        print("Dice:", random.randint(1, 6), random.randint(1, 6))
    """

    @MainActor private func runLabTests(_ ids: [UUID]? = nil) async -> Double {
        let started = Date()
        model.labTests?.run(ids)
        await next("tests_finished", timeout: 60)
        return Date().timeIntervalSince(started)
    }

    private func labResult(_ id: UUID) -> LabResult { model.labTests?.results[id] ?? LabResult() }

    /// Stage 5: lab test runner.
    @MainActor private func labTestsScenario(dir: URL) async {
        let lab = dir.appendingPathComponent("lab.py")
        try? Self.labScript.write(to: lab, atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: LabTestFile.url(for: lab))
        model.testsVisible = false
        model.load(lab)
        await pause(0.4)
        let ids = Set(model.window?.toolbar?.items.map(\.itemIdentifier.rawValue) ?? [])
        check(ids.contains("runTests"), "tests: Run Tests button in the toolbar", "\(ids)")

        // ⌘U with no tests: the panel opens on its "add the first test" state
        press("u", keyCode: 32, modifiers: [.command])
        await pause(0.5)
        check(model.testsVisible && model.layout.map { !$0.testsItem.isCollapsed } == true
              && model.labTests?.tests.isEmpty == true, "tests: ⌘U without tests opens the panel",
              "visible=\(model.testsVisible) collapsed=\(String(describing: model.layout?.testsItem.isCollapsed)) "
              + "bottom=\(String(describing: model.layout?.bottomItem.isCollapsed)) tests=\(String(describing: model.labTests?.tests.count))")
        guard let tests = model.labTests else { check(false, "tests: controller for lab.py"); return }

        let pass = tests.addTest(name: "adds", input: "2\n3", expected: "Sum: 5")
        let fail = tests.addTest(name: "wrong expectation", input: "2\n3", expected: "Sum: 6")
        let spaces = tests.addTest(name: "trailing spaces", input: "2\n3\n", expected: "Sum: 5   \n\n")
        let overrun = tests.addTest(name: "too little input", input: "2", expected: "Sum: 2")
        let unused = tests.addTest(name: "extra input", input: "2\n3\n4", expected: "Sum: 5")
        let loop = tests.addTest(name: "endless loop", input: "-1\n1", expected: "")
        tests.update(loop) { $0.timeout = 1 }
        let crash = tests.addTest(name: "not a number", input: "x\n1", expected: "")
        let seeded = tests.addTest(name: "seeded dice", input: "7\n0", expected: "Sum: 7\nDice: 2 5", seed: "1")
        tests.selection = fail
        let took = await runLabTests()
        let bottomShare = (model.layout?.bottomItem.viewController.view.frame.height ?? 0)
            / max(1, model.layout?.editorItem.viewController.view.superview?.frame.height ?? 1)
        check(bottomShare > 0.4, "tests: panel opens with room", String(format: "%.2f", bottomShare))
        check(labResult(pass).status == .passed, "tests: passing test", "\(labResult(pass))")
        let f = labResult(fail)
        check(f.status == .failed && f.diff.contains { $0.kind == .expected && $0.text == "Sum: 6" }
              && f.diff.contains { $0.kind == .actual && $0.text == "Sum: 5" }, "tests: failing test with a diff", "\(f)")
        check(labResult(spaces).status == .passed, "tests: trailing whitespace ignored by default")
        let o = labResult(overrun)
        check(o.status == .error && (o.message ?? "").contains("gave 1 input, but the program asked for a 2nd"),
              "tests: clear message when input runs out", "\(o.message ?? "-")")
        let u = labResult(unused)
        check(u.status == .passed && (u.warning ?? "").contains("Only 2 of the 3 input lines"),
              "tests: warning for unused input lines", "\(u.warning ?? "-")")
        check(labResult(loop).status == .timeout, "tests: time limit stops an endless loop", "\(labResult(loop))")
        check(labResult(crash).status == .error && labResult(crash).stderr.contains("ValueError"),
              "tests: crash reported as error with the traceback")
        check(labResult(seeded).status == .passed, "tests: random seed per test", "\(labResult(seeded))")
        check(tests.summary == "4/8 passed", "tests: summary", tests.summary)
        note(String(format: "lab tests: 8 tests (one 1 s timeout) sequentially in %.2fs", took))
        await snapshot("tests_panel")

        // Stored next to the program
        let json = (try? Data(contentsOf: LabTestFile.url(for: lab))).flatMap { try? JSONDecoder().decode(LabTestFile.self, from: $0) }
        check(json?.tests.count == 8 && json?.tests.last?.seed == "1" && json?.options.ignorePrompts == true,
              "tests: saved as lab.egepy-tests.json", "\(String(describing: json?.tests.count))")

        // One test on its own; prompts included when the option is off
        tests.data.options.ignorePrompts = false
        tests.update(pass) { $0.expected = "First number: Second number: Sum: 5" }
        _ = await runLabTests([pass])
        check(labResult(pass).status == .passed && labResult(fail).status == .failed,
              "tests: single test run, prompts included when asked")
        tests.data.options.ignorePrompts = true
        tests.update(pass) { $0.expected = "Sum: 5" }

        // Save Last Run as Test: Shell inputs + output, prompts left out
        model.run()
        await next("input_request")
        model.shell.typeAndSubmit("4")
        await next("input_request")
        model.shell.typeAndSubmit("5")
        await next("run_end")
        await next("prompt")
        let before = tests.tests.count
        model.saveLastRunAsTest()
        await next("run_saved_as_test", timeout: 5)
        let saved = tests.tests.last
        check(tests.tests.count == before + 1 && saved?.input == "4\n5" && saved?.expected == "Sum: 9\n",
              "tests: last run saved as a test", "\(String(describing: saved))")
        if let saved { _ = await runLabTests([saved.id]); check(labResult(saved.id).status == .passed, "tests: saved run passes") }

        // Sequential by default, parallel as an option (4 tests × 0.4 s)
        let sleepy = dir.appendingPathComponent("sleepy.py")
        try? "import time\ntime.sleep(0.4)\nprint(input())\n".write(to: sleepy, atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(at: LabTestFile.url(for: sleepy))
        model.load(sleepy)
        await pause(0.3)
        model.saveLastRunAsTest()                       // never run: nothing to save
        check(await next("no_last_run", timeout: 5), "tests: no last run to save yet")
        guard let s = model.labTests, s !== tests else { check(false, "tests: controller per file"); return }
        for i in 1...4 { s.addTest(name: "t\(i)", input: "\(i)", expected: "\(i)") }
        let sequential = await runLabTests()
        s.data.options.parallel = true
        let parallel = await runLabTests()
        check(s.counts.passed == 4 && sequential >= 1.6 && parallel < sequential * 0.75,
              "tests: sequential by default, parallel option", String(format: "%.2fs vs %.2fs", sequential, parallel))
        note(String(format: "lab tests: 4 × 0.4 s sequential %.2fs, parallel %.2fs", sequential, parallel))
        s.data.options.parallel = false
        for i in 5...20 { s.addTest(name: "t\(i)", input: "\(i)", expected: "\(i)") }
        try? "print(input())\n".write(to: sleepy, atomically: true, encoding: .utf8)
        if let doc = model.document(url: sleepy) { model.editor.setText(id: doc.id, "print(input())\n") }
        await pause(0.3)
        let twenty = await runLabTests()
        check(s.counts.passed == 20, "tests: 20 tests pass")
        note(String(format: "lab tests: 20 tests sequentially in %.2fs", twenty))
        model.testsVisible = false
    }

    @MainActor private func inLearningMode(_ body: () async -> Void) async {
        let saved = AssistSettings.shared.mode
        if saved != .learning { AssistSettings.shared.apply(.learning); await pause(0.3) }
        await body()
        if saved != .learning { AssistSettings.shared.apply(saved); await pause(0.3) }
    }

    @MainActor private func editorAssistance() async -> [String: Any] {
        await jsValue("return editorAPI.assistance()") as? [String: Any] ?? [:]
    }

    /// ⌃Space as a key event inside the editor (Monaco's own keybinding path).
    @MainActor private func ctrlSpaceShowsSuggestions() async -> Bool {
        await js("""
            const e = monaco.editor.getEditors()[0];
            e.trigger('t', 'hideSuggestWidget', null); e.focus();
            const ta = document.querySelector('#editor textarea');
            ta.dispatchEvent(new KeyboardEvent('keydown', { key: ' ', code: 'Space', keyCode: 32, ctrlKey: true, bubbles: true }));
            return 1;
            """)
        await pause(1.2)
        return (await editorAssistance())["suggestVisible"] as? Bool ?? false
    }

    private static let modeScript = """
    import math
    def area(r):
        return math.pi * r * r
    scores = []
    print(scores[0])
    if False:
        print(undefined_name)   # never runs; the live checker still marks it
    """

    /// Stage 6: Learning / Pro mode.
    @MainActor private func modeScenario(dir: URL) async {
        let assist = AssistSettings.shared
        let file = dir.appendingPathComponent("modes.py")
        try? Self.modeScript.write(to: file, atomically: true, encoding: .utf8)
        model.load(file)
        await pause(0.5)
        let ids = Set(model.window?.toolbar?.items.map(\.itemIdentifier.rawValue) ?? [])
        check(ids.contains("assistMode"), "mode: toolbar button", "\(ids)")

        // Learning: everything on
        assist.apply(.learning)
        await pause(0.8)
        var a = await editorAssistance()
        check(a["hover"] as? Bool == true && a["parameterHints"] as? Bool == true && a["quickSuggestions"] as? Bool == true
              && a["suggestOnTrigger"] as? Bool == true,
              "mode: Learning turns the editor help on", "\(a)")
        check(a["autoClosingBrackets"] as? String == "never", "mode: auto-close brackets off by default", "\(a)")
        await setCursor(line: 4)
        await js("const e = monaco.editor.getEditors()[0]; e.setPosition({lineNumber: 3, column: 23}); return 1;")
        check(await ctrlSpaceShowsSuggestions(), "mode: ⌃Space suggests in Learning mode")
        await pause(0.6)
        let learningMarkers = (await jsValue("return editorAPI.markers()") as? [[String: Any]])?.count ?? 0
        check(learningMarkers > 0, "mode: live error checking in Learning mode", "\(learningMarkers)")
        check(model.showsDebugByExpressions, "mode: Debug by Expressions in the menu (Learning)")

        // ⌃⌘M → Pro (instant, nothing restarts)
        let backendBefore = model.backendPID
        press("m", keyCode: 46, modifiers: [.control, .command])
        await pause(0.8)
        check(assist.mode == .pro, "mode: ⌃⌘M switches to Pro", assist.mode.title)
        a = await editorAssistance()
        check(a["hover"] as? Bool == false && a["parameterHints"] as? Bool == false && a["quickSuggestions"] as? Bool == false
              && a["suggestOnTrigger"] as? Bool == false,
              "mode: Pro turns hover, hints and autocomplete off", "\(a)")
        check(!(await ctrlSpaceShowsSuggestions()), "mode: ⌃Space does nothing in Pro mode")
        let proMarkers = (await jsValue("return editorAPI.markers()") as? [[String: Any]])?.count ?? -1
        check(proMarkers == 0, "mode: no live error marks in Pro mode", "\(proMarkers)")
        check(!model.showsDebugByExpressions, "mode: Debug by Expressions hidden in Pro mode")
        check(model.backendPID == backendBefore, "mode: switching does not restart the backend")
        let menuItem = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items)
            .first { $0.action == #selector(AppDelegate.debugByExpressions(_:)) }
        if let menuItem, let menu = menuItem.menu { menu.update() }
        check(menuItem?.isHidden == true, "mode: menu item really hidden", "\(String(describing: menuItem?.isHidden))")

        // Pro: raw traceback only (no explanation card), Run still works
        model.run()
        await next("run_end")
        await next("prompt")
        let proRun = shellText.components(separatedBy: "%Run modes.py").last ?? ""
        check(proRun.contains("IndexError: list index out of range") && !proRun.contains("💡"),
              "mode: Pro shows the raw traceback without a card", String(proRun.suffix(300)))
        await snapshot("mode_pro")

        // One switch changed → Custom; the toggle then goes to Learning
        assist.set(.lint, true)
        await pause(0.3)
        check(assist.mode == .custom, "mode: changing one switch shows Custom", assist.mode.title)
        assist.toggleMode()
        await pause(0.3)
        check(assist.mode == .learning, "mode: Custom → Learning")
        model.run()
        await next("run_end")
        await next("prompt")
        check((shellText.components(separatedBy: "%Run modes.py").last ?? "").contains("💡"),
              "mode: Learning shows the explanation card again")

        // Auto-close brackets and quotes: its own setting, reaching Monaco.
        // (Monaco auto-closes only real key presses, which cannot be sent
        // into WebKit here; real typing was checked by hand in the browser.)
        assist.autoCloseBrackets = true
        await pause(0.4)
        let on = (await editorAssistance()).filter { $0.key.hasPrefix("autoClosing") }
        assist.autoCloseBrackets = false
        await pause(0.4)
        let off = (await editorAssistance()).filter { $0.key.hasPrefix("autoClosing") }
        check(on["autoClosingBrackets"] as? String == "languageDefined" && on["autoClosingQuotes"] as? String == "languageDefined"
              && off["autoClosingBrackets"] as? String == "never" && off["autoClosingQuotes"] as? String == "never"
              && assist.mode == .learning,
              "mode: auto-close setting on/off, independent of the mode", "\(on) \(off)")

        // Mode switch during Debug by Expressions: the session keeps working
        model.debugByExpressions()
        await next("stopped")
        assist.apply(.pro)
        await pause(0.3)
        check(model.showsDebugByExpressions, "mode: expression session keeps its menu item until it ends")
        var exprStop = false
        for _ in 0..<4 {
            model.debugCommand(.stepInto)
            await next("stopped")
            if model.isExpressionDebugging, (await expressionMarks()).contains(where: { ($0["cls"] as? String ?? "").hasPrefix("pye-expr") }) {
                exprStop = true; break
            }
        }
        check(exprStop && model.isExpressionDebugging, "mode: switching to Pro does not break the running session")
        model.stop()
        await next("prompt")
        check(!model.showsDebugByExpressions, "mode: the change applies when the session ends")

        // The Settings window's Assistance section, drawn off screen.
        if let dir = ProcessInfo.processInfo.environment["EGEPY_SNAPSHOT_DIR"] {
            assist.set(.definition, false)                    // shows "Custom"
            let host = NSHostingView(rootView: SettingsView())
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false        // ARC owns it
            window.contentView = host
            window.appearance = model.window?.effectiveAppearance
            host.layoutSubtreeIfNeeded()
            await pause(0.3)
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: dir).appendingPathComponent("settings_assistance.png"))
            }
            window.close()
            assist.apply(.learning)
        }

        // Remembered across launches (same storage, a fresh settings object)
        let suite = "egepy.selftest.persist.\(getpid())"
        let store = UserDefaults(suiteName: suite)!
        AssistSettings(defaults: store, persists: true).apply(.pro)
        let reloaded = AssistSettings(defaults: store, persists: true)
        check(reloaded.mode == .pro && !reloaded.autoCloseBrackets, "mode: remembered after relaunch")
        store.removePersistentDomain(forName: suite)
        assist.apply(.learning)
        await pause(0.2)
    }

    /// The next of several event types (consumes events up to it).
    @MainActor private func nextOf(_ types: Set<String>, timeout: Double = 30) async -> String? {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            while cursor < events.count {
                let e = events[cursor]
                cursor += 1
                if types.contains(e) { return e }
            }
            await pause(0.005)
        }
        note("TIMEOUT waiting for \(types)")
        return nil
    }

    enum RunMode: String, CaseIterable {
        case run, debug, debugStepInto = "debug-step-into", debugStepOver = "debug-step-over"
        case expr, exprStep = "expr-step"
    }

    /// Runs the active file the way a user would in `mode` - answering
    /// input() in the Shell, waiting for each paused prompt before stepping -
    /// and returns what the Shell shows between the %Run/%Debug line and the
    /// final prompt.
    @MainActor private func shellTranscript(_ mode: RunMode, inputs: [String],
                                            atStop: ((Int) async -> Void)? = nil) async -> (text: String, stops: Int) {
        model.clearShell()
        _ = await nextOf(["scopes"], timeout: 0.3)             // let any idle refresh pass
        cursor = events.count
        // Debug by Expressions is a Learning-mode feature; this test needs it in Pro too.
        let exprWasOff = !AssistSettings.shared.isOn(.expressionDebug)
        if exprWasOff, mode == .expr || mode == .exprStep { AssistSettings.shared.set(.expressionDebug, true) }
        defer { if exprWasOff { AssistSettings.shared.set(.expressionDebug, false) } }
        switch mode {
        case .run: model.run()
        case .debug, .debugStepInto, .debugStepOver: model.debugRun()
        case .expr, .exprStep: model.debugByExpressions()
        }
        var answers = inputs
        var stops = 0
        loop: while true {
            switch await nextOf(["stopped", "input_request", "run_end"], timeout: 30) {
            case "input_request":
                await pause(0.02)
                model.shell.typeAndSubmit(answers.isEmpty ? "" : answers.removeFirst())
            case "stopped":
                stops += 1
                _ = await nextOf(["paused_prompt"], timeout: 10)     // the prompt is on screen
                await atStop?(stops)
                let step: AppModel.DebugCommand
                switch mode {
                case .debugStepInto, .exprStep: step = .stepInto
                case .debugStepOver: step = .stepOver
                default: step = .continue
                }
                model.debugCommand(model.debug.stopReason == "exception" ? .continue : step)
            case "run_end":
                break loop
            default:
                note("transcript \(mode.rawValue): no event"); break loop
            }
        }
        _ = await nextOf(["prompt"], timeout: 10)
        await pause(0.05)
        var text = shellText
        if let nl = text.firstIndex(of: "\n") { text = String(text[text.index(after: nl)...]) }   // the %Run line
        if text.hasSuffix(">>> ") { text.removeLast(4) }
        return (text, stops)
    }

    /// Stage 6 follow-up: the Shell shows exactly what a normal Run shows, in
    /// every run mode (paused prompts used to close the program's
    /// unfinished line, e.g. after print("*", end="")).
    @MainActor private func outputFidelityScenario(dir: URL) async {
        guard let path = ProcessInfo.processInfo.environment["EGEPY_OUTPUT_CORPUS"],
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let corpus = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            check(false, "output: corpus Tests/output_corpus.json readable"); return
        }
        let file = dir.appendingPathComponent("output_fidelity.py")
        var total = 0
        var savedRunProblems: [String] = []
        for program in corpus {
            let name = program["name"] as? String ?? "?"
            let source = program["source"] as? String ?? ""
            let inputs = program["inputs"] as? [String] ?? []
            try? source.write(to: file, atomically: true, encoding: .utf8)
            if let doc = model.document(url: file) { model.editor.setText(id: doc.id, source) } else { model.load(file) }
            await pause(0.3)
            let expected = await shellTranscript(.run, inputs: inputs).text
            // The same Run, saved as a lab test (checked when all are run below)
            model.labTests.map { $0.data.options.ignorePrompts = true }
            model.saveLastRunAsTest()
            _ = await nextOf(["run_saved_as_test"], timeout: 5)
            if let tests = model.labTests, let saved = tests.tests.last {
                tests.run([saved.id])
                _ = await nextOf(["tests_finished"], timeout: 30)
                let status = tests.results[saved.id]?.status
                if status != (name == "error_after_partial_line" ? .error : .passed) {
                    savedRunProblems.append("\(name): \(String(describing: status)) \(tests.results[saved.id]?.diff.map(\.text) ?? [])")
                }
            } else {
                savedRunProblems.append("\(name): not saved")
            }
            if name == "stars_end_empty" {
                check(expected == "Height:4\n*\n**\n***\n****\n", "output: Run shows the stars and Height:4 in place", expected)
            }
            var differing: [String] = []
            var stopCounts: [String] = []
            for mode in RunMode.allCases where mode != .run {
                let (got, stops) = await shellTranscript(mode, inputs: inputs)
                total += stops
                stopCounts.append("\(mode.rawValue) \(stops)")
                if got != expected { differing.append("\(mode.rawValue): \(got.debugDescription)") }
            }
            check(differing.isEmpty, "output: \(name) looks the same in the Shell in every mode",
                  "run: \(expected.debugDescription)\n" + differing.joined(separator: "\n"))
            note("output \(name): " + stopCounts.joined(separator: ", "))
        }
        note("output fidelity: \(corpus.count) programs × 6 modes, \(total) stops with the paused prompt shown")

        // Every Run, saved as a lab test, passes (the crashing one is an error).
        check(savedRunProblems.isEmpty, "output: every saved Run passes as a lab test", savedRunProblems.joined(separator: "; "))
        model.testsVisible = false

        // Using the paused prompt mid-line keeps the transcript sane: the
        // typed command stays, the program's output carries on below it.
        let stars = corpus.first { $0["name"] as? String == "stars_end_empty" }
        try? (stars?["source"] as? String ?? "").write(to: file, atomically: true, encoding: .utf8)
        if let doc = model.document(url: file) { model.editor.setText(id: doc.id, stars?["source"] as? String ?? "") }
        await pause(0.3)
        var typed = false
        let (text, _) = await shellTranscript(.debugStepInto, inputs: ["4"]) { [self] _ in
            if !typed, shellText.contains("Height:4\n*\n**"), !shellText.contains("***") {
                typed = true
                model.shell.typeAndSubmit("print('row', row)")
                _ = await nextOf(["paused_prompt"], timeout: 10)
            }
        }
        // A note that comes while the program waits in input() (e.g. Manage
        // Packages finished) goes above the prompt; the input still works.
        try? "h = int(input(\"Height:\"))\nprint(\"*\" * h)\n".write(to: file, atomically: true, encoding: .utf8)
        if let doc = model.document(url: file) { model.editor.setText(id: doc.id, "h = int(input(\"Height:\"))\nprint(\"*\" * h)\n") }
        await pause(0.3)
        model.clearShell()
        cursor = events.count
        model.run()
        _ = await nextOf(["input_request"])
        model.packages.onPackagesChanged?(true)     // (the note follows a removal/upgrade)
        await pause(0.1)
        model.shell.typeAndSubmit("3")
        let ended = await nextOf(["run_end"], timeout: 10) == "run_end"
        _ = await nextOf(["prompt"], timeout: 10)
        check(ended && shellText.contains("Packages changed.") && shellText.contains("Height:3\n***\n")
              && (shellText.range(of: "Packages changed.")?.lowerBound ?? shellText.endIndex)
                 < (shellText.range(of: "Height:3")?.lowerBound ?? shellText.startIndex),
              "output: a note during input() goes above it, input still works", shellText.debugDescription)

        // sys.exit(n): nothing on stderr (like Python); a dim "Exit code n"
        // note for n != 0 that Copy All and saved tests leave out.
        for (code, expectNote) in [("import sys\nprint('a')\nsys.exit(3)\n", "Exit code 3"),
                                   ("print('b')\nexit()\n", nil), ("import sys\nsys.exit(0)\n", nil),
                                   ("import sys\nsys.exit('bad input')\n", "Exit code 1")] {
            try? code.write(to: file, atomically: true, encoding: .utf8)
            if let doc = model.document(url: file) { model.editor.setText(id: doc.id, code) }
            await pause(0.3)
            let t = await shellTranscript(.run, inputs: []).text
            let copied = model.shell.copyableText
            if let note = expectNote {
                check(t.contains(note + "\n") && !copied.contains("Exit code") && !t.contains("SystemExit"),
                      "output: \(note) shown, not copied", t.debugDescription)
            } else {
                check(!t.contains("Exit code"), "output: no exit note for code 0", t.debugDescription)
            }
        }
        if let tests = model.labTests, let last = tests.tests.last {
            check(!last.expected.contains("Exit code"), "output: exit note never part of a saved test")
        }

        // A breakpoint in another thread: the Call Stack says which thread.
        let threaded = "import threading\ndef work():\n    x = 1\n    return x\nt = threading.Thread(target=work, name=\"worker-1\")\nt.start()\nt.join()\n"
        try? threaded.write(to: file, atomically: true, encoding: .utf8)
        if let doc = model.document(url: file) { model.editor.setText(id: doc.id, threaded) }
        await pause(0.3)
        await toggleBreakpoint(line: 3)
        cursor = events.count
        model.debugRun()
        _ = await nextOf(["stopped"])
        check(model.debug.thread == "worker-1" && model.debug.frames.first?.name == "work",
              "debug: breakpoint in another thread names the thread", "\(String(describing: model.debug.thread))")
        model.debugCommand(.continue)
        _ = await nextOf(["run_end"])
        _ = await nextOf(["prompt"])
        await toggleBreakpoint(line: 3)

        check(typed && text.contains("(paused) >>> print('row', row)\nrow 2\n") && text.filter { $0 == "*" }.count == 10
              && text.hasSuffix("****\n"), "output: Shell use while paused mid-line", text.debugDescription)
    }

    // MARK: - Files changed on disk (v1.1.0)

    /// The toolbar button `id` is clicked (its action through the responder chain).
    @MainActor private func clickToolbar(_ id: String) {
        guard let item = model.window?.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == id }),
              let action = item.action else { check(false, "toolbar: \(id) button present"); return }
        NSApp.sendAction(action, to: item.target, from: item)
    }

    @MainActor private func editorText(_ doc: EditorDocument?) async -> String? {
        guard let doc else { return nil }
        return await model.editor.snapshot(id: doc.id)?.text
    }

    private func disk(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    /// Another program replaces the file: a sibling written, then renamed over it.
    private func replaceByRename(_ url: URL, _ text: String) {
        let tmp = url.appendingPathExtension("new")
        try? text.write(to: tmp, atomically: false, encoding: .utf8)
        _ = rename(tmp.path, url.path)
    }

    /// The bug report of 15 December 2026, step by step: a clean background
    /// tab, the file replaced by rename, the tab shown again, toolbar Run,
    /// toolbar Save, the tab closed.
    @MainActor private func diskReproScenario(dir: URL) async {
        let probe = dir.appendingPathComponent("refresh_probe.py")
        let other = dir.appendingPathComponent("other.py")
        try? "VERSION = \"original\"\nprint(\"Refresh probe:\", VERSION)\n".write(to: probe, atomically: true, encoding: .utf8)
        try? "pass\n".write(to: other, atomically: true, encoding: .utf8)
        model.load(probe)
        await pause(0.4)
        let doc = model.document(url: probe)
        let first = await editorText(doc)
        check(first?.hasPrefix("VERSION = \"original\"") == true && doc?.isDirty == false, "repro: probe opens clean",
              String(describing: first))
        model.load(other)                                // the probe goes to the background
        await pause(0.4)
        replaceByRename(probe, "VERSION = \"external\"\nprint(\"Refresh probe:\", VERSION)\n")
        await pause(1.0)
        check(disk(probe)?.hasPrefix("VERSION = \"external\"") == true, "repro: disk holds the external version")
        if let doc { model.activate(doc.id) }
        await pause(0.8)
        let shown = await editorText(doc)
        check(shown?.hasPrefix("VERSION = \"external\"") == true, "repro: the tab shows the file's new content when shown again",
              String(describing: shown))
        model.clearShell()
        drainEvents()
        clickToolbar("run")
        await next("run_end"); await next("prompt")
        let ran = shellText.contains("Refresh probe: external")
        let visible = await editorText(doc)
        check(ran && visible?.hasPrefix("VERSION = \"external\"") == true,
              "repro: Run runs the version the editor shows",
              "shell \(shellText.suffix(60)) / editor \(String(describing: visible))")
        clickToolbar("save")
        await pause(0.8)
        if let doc { _ = await model.close(doc.id) }
        await pause(0.5)
        check(disk(probe)?.hasPrefix("VERSION = \"external\"") == true,
              "repro: Save and closing the tab keep the external edit on disk",
              "disk: \(String(describing: disk(probe)))")
        if let o = model.document(url: other) { _ = await model.close(o.id) }
    }

    @MainActor private func waitUntil(_ timeout: Double = 3, _ condition: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if await condition() { return true }
            await pause(0.1)
        }
        return await condition()
    }

    private func fileStat(_ url: URL) -> stat? {
        var st = stat()
        return stat(url.path, &st) == 0 ? st : nil
    }

    /// A fresh file opened in its own tab (clean).
    @MainActor private func openFresh(_ dir: URL, _ name: String, _ text: String) async -> (URL, EditorDocument?) {
        let url = dir.appendingPathComponent(name)
        try? text.write(to: url, atomically: true, encoding: .utf8)
        model.load(url)
        await pause(0.4)
        return (url, model.document(url: url))
    }

    @MainActor private func closeQuietly(_ doc: EditorDocument?) async {
        SelfTest.autoAnswer = .discard
        if let doc, model.document(doc.id) != nil { _ = await model.close(doc.id) }
    }

    /// Every case of the bug report's table, the others asked for, and the
    /// things that must not change (no question without a reason).
    @MainActor private func diskScenarios(dir: URL) async {
        let other = dir.appendingPathComponent("elsewhere.py")
        try? "pass\n".write(to: other, atomically: true, encoding: .utf8)
        let prompts0 = model.diskPromptCount

        // 1. Clean tab, external change, then ⌘S directly (no Run): the newer file survives.
        do {
            let (url, doc) = await openFresh(dir, "save_direct.py", "A = 1\n")
            replaceByRename(url, "A = 2\n")
            press("s", keyCode: 1, modifiers: [.command])
            await pause(0.8)
            let shown = await editorText(doc)
            check(disk(url) == "A = 2\n" && shown == "A = 2\n" && doc?.isDirty == false,
                  "disk: clean tab + external change + ⌘S keeps the newer file (and shows it)",
                  "disk \(String(describing: disk(url))) editor \(String(describing: shown))")
            await closeQuietly(doc)
        }

        // 2. Clean tab, external change, closed without saving (⌘W): nothing written.
        do {
            let (url, doc) = await openFresh(dir, "close_clean.py", "B = 1\n")
            model.load(other); await pause(0.3)
            replaceByRename(url, "B = 2\n")
            let before = fileStat(url)
            if let doc { model.activate(doc.id) }
            await pause(0.2)
            press("w", keyCode: 13, modifiers: [.command])
            await pause(0.8)
            let after = fileStat(url)
            check(model.document(url: url) == nil && disk(url) == "B = 2\n"
                  && before?.st_ino == after?.st_ino && before?.st_mtimespec.tv_nsec == after?.st_mtimespec.tv_nsec,
                  "disk: closing a clean tab never writes its file", "disk \(String(describing: disk(url)))")
        }

        // 3. Unsaved edits + external replacement: Cancel keeps both, each choice works.
        do {
            let (url, doc) = await openFresh(dir, "conflict.py", "C = 1\n")
            await typeInActive("# mine")
            let mine = await editorText(doc)
            replaceByRename(url, "C = 2  # theirs\n")
            await pause(0.8)
            let kept = await editorText(doc)
            check(doc?.isDirty == true && kept == mine, "conflict: unsaved edits are never replaced on their own")
            SelfTest.conflictAnswer = .cancel
            let n = model.diskPromptCount
            press("s", keyCode: 1, modifiers: [.command])
            await pause(0.8)
            check(model.diskPromptCount == n + 1, "conflict: Save asks first", "\(model.diskPromptCount - n) questions")
            let afterCancel = await editorText(doc)
            check(disk(url) == "C = 2  # theirs\n" && afterCancel == mine && doc?.isDirty == true,
                  "conflict: Cancel leaves the file and the tab as they were",
                  "disk \(String(describing: disk(url)))")
            model.clearShell(); drainEvents()
            press("r", keyCode: 15, modifiers: [.command])
            await pause(1.0)
            check(model.diskPromptCount == n + 2 && !shellText.contains("%Run conflict.py"),
                  "conflict: ⌘R asks first; Cancel runs nothing", String(shellText.suffix(80)))
            // Looking again (tab shown, app in front) does not ask again for the same disk version.
            model.load(other); await pause(0.3)
            if let doc { model.activate(doc.id) }
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
            await pause(0.8)
            check(model.diskPromptCount == n + 2, "conflict: a cancelled question is not repeated on looking")
            check(doc?.diskNote?.contains("Changed on disk") == true, "conflict: the status bar says so",
                  String(describing: doc?.diskNote))

            // Load Disk Version: shows the file, clean; Undo brings mine back.
            SelfTest.conflictAnswer = .loadDisk
            clickToolbar("save")
            await pause(0.8)
            let loaded = await editorText(doc)
            check(loaded == "C = 2  # theirs\n" && doc?.isDirty == false && disk(url) == "C = 2  # theirs\n",
                  "conflict: Load Disk Version shows the file (nothing written)")
            model.editor.undo()
            await pause(0.5)
            let undone = await editorText(doc)
            check(undone == mine && doc?.isDirty == true, "conflict: Undo brings the unsaved version back")

            // Keep Mine and Overwrite (the visible tab may be asked as soon as the file changes).
            SelfTest.conflictAnswer = .keepMine
            replaceByRename(url, "C = 3  # theirs again\n")
            await pause(0.6)
            press("s", keyCode: 1, modifiers: [.command])
            await pause(0.8)
            check(disk(url) == mine && doc?.isDirty == false, "conflict: Keep Mine and Overwrite writes the tab's text",
                  "disk \(String(describing: disk(url)))")

            // Save Mine As…: both versions stay, the tab moves to the new file.
            await typeInActive("\n# mine 2")
            let mine2 = await editorText(doc)
            let copy = dir.appendingPathComponent("conflict_mine.py")
            SelfTest.saveAsURL = copy
            SelfTest.conflictAnswer = .saveAs
            replaceByRename(url, "C = 4  # theirs\n")
            await pause(0.6)
            press("s", keyCode: 1, modifiers: [.command])
            await pause(0.8)
            SelfTest.saveAsURL = nil
            check(disk(url) == "C = 4  # theirs\n" && disk(copy) == mine2 && doc?.url == copy && doc?.isDirty == false,
                  "conflict: Save Mine As keeps both versions", "tab \(doc?.url?.lastPathComponent ?? "-")")
            SelfTest.conflictAnswer = .cancel
            await closeQuietly(doc)
        }

        // 4. Same-length edit in place, mtime put back (coarse timestamps): found by content.
        do {
            let (url, doc) = await openFresh(dir, "same_len.py", "VERSION = \"original\"\n")
            let st0 = fileStat(url)
            if let h = FileHandle(forWritingAtPath: url.path) {
                h.write(Data("VERSION = \"external\"\n".utf8)); try? h.close()
            }
            if let st0 {
                var times = [timeval(tv_sec: st0.st_atimespec.tv_sec, tv_usec: Int32(st0.st_atimespec.tv_nsec / 1000)),
                             timeval(tv_sec: st0.st_mtimespec.tv_sec, tv_usec: Int32(st0.st_mtimespec.tv_nsec / 1000))]
                utimes(url.path, &times)
            }
            let st1 = fileStat(url)
            note("same length: size \(st0?.st_size ?? -1) -> \(st1?.st_size ?? -1), inode same \(st0?.st_ino == st1?.st_ino), mtime \(st0?.st_mtimespec.tv_sec ?? 0) -> \(st1?.st_mtimespec.tv_sec ?? 0)")
            let ok = await waitUntil { (await self.editorText(doc)) == "VERSION = \"external\"\n" }
            check(ok && doc?.isDirty == false, "disk: a same-length edit in place with the old time is reloaded")
            check(doc?.diskNote?.hasPrefix("Reloaded") == true, "disk: the status bar says it was reloaded",
                  String(describing: doc?.diskNote))
            await closeQuietly(doc)
        }

        // 5. Rapid replacements, then another one after the reload: every one is seen.
        do {
            let (url, doc) = await openFresh(dir, "rapid.py", "n = 0\n")
            for i in 1...12 { replaceByRename(url, "n = \(i)\n") }
            let first = await waitUntil { (await self.editorText(doc)) == "n = 12\n" }
            let last = await editorText(doc)
            check(first, "disk: rapid replacements end with the last version shown", String(describing: last))
            replaceByRename(url, "n = 13\n")
            let second = await waitUntil { (await self.editorText(doc)) == "n = 13\n" }
            try? "n = 14\n".write(to: url, atomically: false, encoding: .utf8)     // in place, after a replacement
            let third = await waitUntil { (await self.editorText(doc)) == "n = 14\n" }
            check(second && third, "disk: changes after a reload are seen (the watcher moved to the new file)")
            model.clearShell(); drainEvents()
            model.run()
            await next("run_end"); await next("prompt")
            await closeQuietly(doc)
        }

        // 6. Background tab changed, app comes back to the front: reloaded there and then.
        do {
            let (url, doc) = await openFresh(dir, "background.py", "print('old')\n")
            model.load(other); await pause(0.3)
            doc?.watcher?.cancel()                            // only the app activation can notice now
            replaceByRename(url, "print('new')\n")
            await pause(0.5)
            let stale = await editorText(doc)
            NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
            let ok = await waitUntil { (await self.editorText(doc)) == "print('new')\n" }
            check(stale == "print('old')\n" && ok, "disk: coming back to EgePy reloads changed background tabs")
            // Debug runs what is shown, too.
            if let doc { model.activate(doc.id) }
            await pause(0.3)
            doc?.watcher?.cancel()
            replaceByRename(url, "print('debugged')\n")
            model.clearShell(); drainEvents()
            model.debugRun()
            await next("stopped")
            let shown = await editorText(doc)
            model.debugCommand(.continue)
            await next("prompt")
            check(shown == "print('debugged')\n" && shellText.contains("debugged"), "disk: Debug runs the version shown",
                  "\(String(describing: shown)) / \(shellText.suffix(60))")
            await closeQuietly(doc)
        }

        // 7. Deleted: said in the status bar; Save asks; Re-create writes the tab's text.
        do {
            let (url, doc) = await openFresh(dir, "deleted.py", "D = 1\n")
            unlink(url.path)
            let noted = await waitUntil { doc?.diskNote?.contains("Not on disk") == true }
            check(noted && doc?.missing == true, "missing: deleted file is shown as not on disk", String(describing: doc?.diskNote))
            await typeInActive("# kept")
            let text = await editorText(doc)
            SelfTest.missingAnswer = .cancel
            let n = model.diskPromptCount
            press("s", keyCode: 1, modifiers: [.command])
            await pause(0.6)
            check(model.diskPromptCount == n + 1 && !FileManager.default.fileExists(atPath: url.path),
                  "missing: Save asks (Cancel creates nothing)")
            SelfTest.missingAnswer = .recreate
            press("s", keyCode: 1, modifiers: [.command])
            await pause(0.6)
            check(disk(url) == text && doc?.isDirty == false && doc?.missing == false && doc?.diskNote == nil,
                  "missing: Re-create writes the tab's text", "disk \(String(describing: disk(url)))")
            SelfTest.missingAnswer = .cancel
            // A clean tab of a deleted file closes without creating it.
            unlink(url.path)
            await pause(0.6)
            await closeQuietly(doc)
            check(!FileManager.default.fileExists(atPath: url.path), "missing: closing the tab does not create the file")
        }

        // 8. Renamed in Finder: the tab follows; Save writes the new name, never a copy under the old one.
        do {
            let (url, doc) = await openFresh(dir, "before_rename.py", "R = 1\n")
            let renamed = dir.appendingPathComponent("after_rename.py")
            _ = rename(url.path, renamed.path)
            let followed = await waitUntil { doc?.url == renamed }
            check(followed && doc?.diskNote?.contains("after_rename.py") == true,
                  "rename: the tab follows the file to its new name", "\(doc?.url?.lastPathComponent ?? "-") / \(String(describing: doc?.diskNote))")
            await typeInActive("# edited")
            press("s", keyCode: 1, modifiers: [.command])
            await pause(0.6)
            check(disk(renamed)?.contains("# edited") == true && !FileManager.default.fileExists(atPath: url.path),
                  "rename: Save writes the renamed file (no copy under the old name)")
            // Moved to the Trash (a rename into a .Trash folder): gone for the tab, not followed.
            let trash = dir.appendingPathComponent(".Trash", isDirectory: true)
            try? FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            _ = rename(renamed.path, trash.appendingPathComponent("after_rename.py").path)
            let gone = await waitUntil { doc?.missing == true }
            check(gone && doc?.url == renamed, "rename: moved to the Trash counts as deleted")
            await closeQuietly(doc)
        }

        // 9. No external change: edit, ⌘S, ⌘R, toolbar Run: no question, no note, own writes not "external".
        do {
            let (url, doc) = await openFresh(dir, "ordinary.py", "print('ordinary')\n")
            let n = model.diskPromptCount
            await typeInActive("\nprint('saved')")
            press("s", keyCode: 1, modifiers: [.command])
            await pause(1.0)                                  // the watcher sees EgePy's own write
            model.clearShell(); drainEvents()
            press("r", keyCode: 15, modifiers: [.command])
            await next("run_end"); await next("prompt")
            clickToolbar("run")
            await next("run_end"); await next("prompt")
            check(disk(url)?.contains("print('saved')") == true && shellText.contains("saved\n") && doc?.isDirty == false,
                  "ordinary: ⌘S, ⌘R and toolbar Run work", String(shellText.suffix(80)))
            check(model.diskPromptCount == n && doc?.diskNote == nil,
                  "ordinary: no question and no note without an external change", String(describing: doc?.diskNote))
            // An untitled tab runs and saves as before.
            let untitled = model.newTab(text: "print('untitled ok')")
            model.clearShell(); drainEvents()
            model.run()
            await next("run_end"); await next("prompt")
            check(shellText.contains("untitled ok") && model.diskPromptCount == n, "ordinary: untitled tabs run as before")
            SelfTest.autoAnswer = .discard
            _ = await model.close(untitled.id)
            await closeQuietly(doc)
        }

        if let o = model.document(url: other) { _ = await model.close(o.id) }
        note("disk questions asked in these scenarios: \(model.diskPromptCount - prompts0)")
    }

    /// Open descriptors of this process (counted, not estimated).
    private func openDescriptors() -> Int {
        let top = Int32(min(FileLimits.current, 10_240))
        return (0..<top).filter { fcntl($0, F_GETFD) != -1 }.count
    }

    /// 120 file tabs in two folders: open, switch, external changes, Run,
    /// Save; descriptors stay at one per tab plus one per folder.
    @MainActor func manyTabsCheck() async {
        await next("prompt")
        model.window?.level = .floating
        model.window?.orderFrontRegardless()
        let root = model.paths.caches.appendingPathComponent("manytabs", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        let a = root.appendingPathComponent("a", isDirectory: true), b = root.appendingPathComponent("b", isDirectory: true)
        for d in [a, b] { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        var files: [URL] = []
        for i in 0..<120 {
            let url = (i < 100 ? a : b).appendingPathComponent(String(format: "tab_%03d.py", i))
            try? "print('tab \(i)')\n".write(to: url, atomically: true, encoding: .utf8)
            files.append(url)
        }
        let limit = FileLimits.current, original = FileLimits.originalSoft
        note("measure fd limit: started with \(original.map(String.init) ?? "(not raised)"), raised to "
             + "\(FileLimits.raisedTo.map(String.init) ?? "-"), now \(limit)")
        check(limit >= 4096 || original == nil, "tabs: the open file limit is raised at launch", "\(limit)")
        let before = openDescriptors()
        let t0 = Date()
        for url in files { model.open(url, activate: false) }
        await pause(1.0)
        let opened = model.documents.filter { $0.url != nil }.count
        let afterOpen = openDescriptors()
        note(String(format: "measure 120 tabs: opened in %.2f s; descriptors %d -> %d (+%d); folders watched %d",
                    Date().timeIntervalSince(t0), before, afterOpen, afterOpen - before, FolderWatchers.shared.count))
        check(opened == 120, "tabs: 120 file tabs open", "\(opened)")
        check(FolderWatchers.shared.count == 2, "tabs: one shared watcher per folder", "\(FolderWatchers.shared.count)")
        check(afterOpen - before <= 120 + 2 + 8, "tabs: one descriptor per tab plus one per folder",
              "+\(afterOpen - before)")

        // Switching: every tab once, then ⌃Tab.
        let t1 = Date()
        for doc in model.documents where doc.url != nil { model.activate(doc.id) }
        await pause(0.5)
        for _ in 0..<10 { press("\t", keyCode: 48, modifiers: [.control]); await pause(0.05) }
        note(String(format: "measure 120 tabs: switched through all in %.2f s", Date().timeIntervalSince(t1)))

        // External changes in both folders (replaced by rename and in place): all reloaded.
        let changed = [3, 50, 99, 100, 119]
        for i in changed {
            if i % 2 == 1 { replaceByRename(files[i], "print('changed \(i)')\n") }
            else { try? "print('changed \(i)')\n".write(to: files[i], atomically: false, encoding: .utf8) }
        }
        let reloaded = await waitUntil(5) {
            for i in changed {
                guard let doc = self.model.document(url: files[i]),
                      (await self.editorText(doc)) == "print('changed \(i)')\n" else { return false }
            }
            return true
        }
        check(reloaded, "tabs: external changes in both folders are reloaded")

        // Run and Save among 120 tabs.
        if let doc = model.document(url: files[50]) { model.activate(doc.id) }
        await pause(0.3)
        model.clearShell(); drainEvents()
        press("r", keyCode: 15, modifiers: [.command])
        await next("run_end"); await next("prompt")
        check(shellText.contains("changed 50\n"), "tabs: Run runs the reloaded text", String(shellText.suffix(60)))
        await typeInActive("\nprint('saved 50')")
        press("s", keyCode: 1, modifiers: [.command])
        await pause(0.8)
        check(disk(files[50])?.contains("saved 50") == true && model.diskPromptCount == 0,
              "tabs: Save works, no question")

        // The program sees the limit EgePy was started with; a user's resource.py still wins.
        let probe = root.appendingPathComponent("c", isDirectory: true)
        try? FileManager.default.createDirectory(at: probe, withIntermediateDirectories: true)
        try? "VALUE = 'mine'\n".write(to: probe.appendingPathComponent("resource.py"), atomically: true, encoding: .utf8)
        let main = probe.appendingPathComponent("limits.py")
        try? """
            import os, sys
            sys.path.remove(os.path.dirname(os.path.abspath(__file__)))
            sys.modules.pop('resource', None)
            import resource as r
            print('soft', r.getrlimit(r.RLIMIT_NOFILE)[0], 'env', 'EGEPY_NOFILE' in os.environ)
            sys.modules.pop('resource')
            sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
            import resource
            print('user', getattr(resource, 'VALUE', 'stdlib'))
            """.write(to: main, atomically: true, encoding: .utf8)
        model.load(main)
        await pause(0.4)
        model.clearShell(); drainEvents()
        model.run()
        await next("run_end"); await next("prompt")
        // What plain python3 imports there (`resource` is built into this Python: never the user's file).
        let plain = Process()
        plain.executableURL = model.paths.python
        plain.arguments = ["-E", "-s", "-B", main.path]
        plain.currentDirectoryURL = probe
        let out = Pipe()
        plain.standardOutput = out
        try? plain.run()
        plain.waitUntilExit()
        let plainUser = (String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")
            .split(separator: "\n").first { $0.hasPrefix("user ") }.map(String.init) ?? "?"
        let expected = original ?? limit
        note("limits probe in EgePy: \(shellText.split(separator: "\n").filter { $0.hasPrefix("soft") || $0.hasPrefix("user") }); plain python3: \(plainUser)")
        check(shellText.contains("soft \(expected) env False") && shellText.contains(plainUser + "\n"),
              "tabs: programs get the open file limit EgePy was started with (\(expected)), no trace left, imports as python3",
              String(shellText.suffix(80)))

        // Closing every tab gives the descriptors and folder watchers back.
        SelfTest.autoAnswer = .discard
        for doc in model.documents where doc.url != nil { _ = await model.close(doc.id) }
        await pause(0.5)
        let afterClose = openDescriptors()
        note("measure 120 tabs: descriptors after closing all: \(afterClose) (before opening: \(before))")
        check(afterClose <= before + 4 && FolderWatchers.shared.count == 0, "tabs: closing returns every descriptor",
              "\(afterClose) vs \(before), folders \(FolderWatchers.shared.count)")
    }

    @MainActor func diskSyncCheck() async {
        await next("prompt")
        model.window?.level = .floating
        model.window?.orderFrontRegardless()
        let dir = model.paths.caches.appendingPathComponent("disksync", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        await diskReproScenario(dir: dir)
        await diskScenarios(dir: dir)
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
