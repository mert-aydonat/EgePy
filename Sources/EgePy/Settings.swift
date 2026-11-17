import AppKit
import SwiftUI

/// User preferences (UserDefaults). Launch arguments such as
/// `-shellMaxLines 2000` override them without being persisted (SelfTest).
enum AppSettings {
    static let clearShellOnRunKey = "clearShellOnRun"
    static let shellMaxLinesKey = "shellMaxLines"
    static let shellMaxLinesChoices = [1_000, 5_000, 10_000, 50_000, 100_000]

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            clearShellOnRunKey: false,
            shellMaxLinesKey: 10_000,
        ])
    }

    static var clearShellOnRun: Bool { UserDefaults.standard.bool(forKey: clearShellOnRunKey) }

    static var shellMaxLines: Int {
        let v = UserDefaults.standard.integer(forKey: shellMaxLinesKey)
        return v >= 100 ? v : 10_000
    }
}

struct SettingsView: View {
    @AppStorage(AppSettings.clearShellOnRunKey) private var clearShellOnRun = false
    @AppStorage(AppSettings.shellMaxLinesKey) private var shellMaxLines = 10_000

    var body: some View {
        Form {
            Section("Shell") {
                Toggle("Clear Shell on every Run", isOn: $clearShellOnRun)
                Picker("Keep at most", selection: $shellMaxLines) {
                    ForEach(AppSettings.shellMaxLinesChoices, id: \.self) { n in
                        Text("\(n.formatted()) lines").tag(n)
                    }
                }
                Text("Older lines are removed so long-running programs never use unbounded memory.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize()
    }
}

/// The single Settings window (⌘,).
final class SettingsWindowController {
    private var window: NSWindow?

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView())
            let w = NSWindow(contentViewController: hosting)
            w.title = "Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
    }
}

/// The app was called "PyEditor" (bundle id app.pyeditor.PyEditor) before it
/// became EgePy. Copies the old preferences once so nothing is lost.
enum LegacyMigration {
    static let oldDomain = "app.pyeditor" + ".PyEditor"
    private static let doneKey = "migratedFromPyEditor"

    static func run() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }
        let current = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        for (key, value) in defaults.persistentDomain(forName: oldDomain) ?? [:] {
            // Split-view frames used the old autosave names; let the new layout start fresh.
            if key.hasPrefix("NSSplitView Subview Frames") || key.hasPrefix("NSToolbar Configuration") { continue }
            if current[key] == nil { defaults.set(value, forKey: key) }
        }
        defaults.set(true, forKey: doneKey)
    }
}
