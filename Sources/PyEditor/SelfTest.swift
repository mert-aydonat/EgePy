import AppKit

/// End-to-end smoke test of the real app, driven from the command line:
///
///   PYEDITOR_SELFTEST=/tmp/result.txt PyEditor.app/Contents/MacOS/PyEditor
///
/// Puts a script in the editor, runs it, answers input(), evaluates a REPL
/// statement, runs a print flood, then writes the Shell text to the result
/// file and quits. Inactive unless the environment variable is set.
final class SelfTest {
    private static var current: SelfTest?
    private let model: AppModel
    private let output: URL
    private var step = 0
    private var started = Date()
    private var floodStart = Date()
    private var log: [String] = []

    static func startIfRequested(model: AppModel) {
        guard let path = ProcessInfo.processInfo.environment["PYEDITOR_SELFTEST"] else { return }
        let test = SelfTest(model: model, output: URL(fileURLWithPath: path))
        current = test
        model.onBackendMessage = { [weak test] t in test?.message(t) }
        Timer.scheduledTimer(withTimeInterval: 180, repeats: false) { _ in test.finish("TIMEOUT at step \(test.step)") }
    }

    private init(model: AppModel, output: URL) {
        self.model = model
        self.output = output
    }

    private static let script = """
    import sys
    print("stdout 1")
    print("stderr 1", file=sys.stderr)
    print("stdout 2")
    name = input("Adınız: ")
    print(f"Merhaba, {name}!")
    """

    private func message(_ t: String) {
        log.append(String(format: "%.2fs step %d got %@", Date().timeIntervalSince(started), step, t))
        NSLog("[selftest] %@", log.last!)
        // Act like a user: after the current event has been fully handled.
        DispatchQueue.main.async { self.react(t) }
    }

    private func react(_ t: String) {
        switch (step, t) {
        case (0, "prompt"):           // fresh backend is idle
            step = 1
            model.editor.setText(Self.script)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.model.run() }
        case (1, "input_request"):
            step = 2
            log.append("state at input: \(model.state)")
            model.shell.typeAndSubmit("Mert")
        case (2, "prompt"):           // script finished, REPL in its namespace
            step = 3
            log.append("----- after run -----\n" + model.shell.textView.string + "\n---------------------")
            model.shell.typeAndSubmit("name.upper() + '!'")
        case (3, "prompt"):
            step = 4
            floodStart = Date()
            model.shell.typeAndSubmit("for i in range(300000): print(i)")
        case (4, "prompt"):
            step = 5
            model.shell.typeAndSubmit("")
        case (5, "prompt"):
            let dt = Date().timeIntervalSince(floodStart)
            log.append(String(format: "flood: %.2fs", dt))
            step = 6
            model.shell.typeAndSubmit("import time\nwhile True: time.sleep(0.05)")
        case (6, "prompt"):
            step = 7
            model.shell.typeAndSubmit("")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.model.stop() }
        case (7, "prompt"):
            finish("OK")
        default:
            break
        }
    }

    private func finish(_ status: String) {
        let text = model.shell.textView.string
        let tail = text.count > 6000 ? String(text.suffix(6000)) : text
        let head = String(text.prefix(1500))
        let report = "STATUS: \(status)\n" + log.joined(separator: "\n") +
            "\nshell chars: \(text.count)\n----- HEAD -----\n\(head)\n----- TAIL -----\n\(tail)\n"
        try? report.write(to: output, atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }
}
