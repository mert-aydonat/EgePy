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
