import AppKit

/// "Run in Terminal": the current file in a new macOS Terminal window, with
/// EgePy's embedded Python and EgePy's packages - the same interpreter and
/// sys.path as the Run button, but plain `python3 file.py` in a real terminal
/// (a reference for "does EgePy behave like Python here?").
///
/// The command is typed into the window, so it is visible and can be run
/// again with ↑. EgePy's packages come in through Python's own user-site
/// mechanism (PYTHONUSERBASE): like Run, it adds them at the end of sys.path
/// with site.addsitedir. PYTHONPATH / PYTHONHOME from the shell are dropped,
/// as Run ignores them too.
enum TerminalRunner {
    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// The file by its full path, like Run: sys.argv[0], __file__ and the
    /// traceback's file names are then the same as under the Run button.
    static func command(python: URL, userBase: URL, file: URL) -> String {
        "cd \(quote(file.deletingLastPathComponent().path)) && env -u PYTHONPATH -u PYTHONHOME "
            + "PYTHONUSERBASE=\(quote(userBase.path)) \(quote(python.path)) -B -X utf8 \(quote(file.path))"
    }

    /// A script that shows the command, then runs it (the fallback, and what the self-test runs).
    static func script(for command: String) -> String {
        "#!/bin/sh\nprintf '%s\\n' \(quote("$ " + command))\n\(command)\n"
    }

    static func appleScript(for command: String) -> String {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "tell application \"Terminal\"\nactivate\ndo script \"\(escaped)\"\nend tell"
    }

    enum Outcome { case opened, openedWithoutPermission(String), failed(String) }

    /// Opens a Terminal window running `command`; `done` on the main queue.
    /// First AppleScript (`do script` - needs macOS's Automation permission,
    /// asked once); if that is refused, a .command file opened by Terminal
    /// (no permission needed; that window's shell ends with the program).
    static func open(_ command: String, done: @escaping (Outcome) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", appleScript(for: command)]
            let err = Pipe()
            p.standardError = err
            p.standardOutput = FileHandle.nullDevice
            var message = ""
            do {
                try p.run()
                let data = err.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                message = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if p.terminationStatus == 0 {
                    DispatchQueue.main.async { done(.opened) }
                    return
                }
            } catch {
                message = error.localizedDescription
            }
            DispatchQueue.main.async {
                if let url = writeCommandFile(command) {
                    let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
                    NSWorkspace.shared.open([url], withApplicationAt: terminal, configuration: .init()) { _, error in
                        DispatchQueue.main.async {
                            done(error == nil ? .openedWithoutPermission(message) : .failed(error!.localizedDescription))
                        }
                    }
                } else {
                    done(.failed(message))
                }
            }
        }
    }

    static func writeCommandFile(_ command: String) -> URL? {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EgePy/terminal", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Old ones go (each run writes a new file; Terminal reads it at once).
        for old in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let date = (try? old.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(date) > 3600 { try? FileManager.default.removeItem(at: old) }
        }
        let url = dir.appendingPathComponent("run-\(UUID().uuidString.prefix(8)).command")
        do {
            try script(for: command).write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url
        } catch {
            return nil
        }
    }
}
