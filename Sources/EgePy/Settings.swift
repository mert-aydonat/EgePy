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
            AssistanceSettingsSection(assist: AssistSettings.shared)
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
        .frame(width: 500)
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
        // Only the real app moves the user's old settings; test copies never do.
        guard Bundle.main.bundleIdentifier == "app.egepy.EgePy" else { return }
        // The first-launch test plays a new user, who never had PyEditor.
        guard ProcessInfo.processInfo.environment["EGEPY_STATE_ROOT"] == nil else { return }
        let current = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        for (key, value) in defaults.persistentDomain(forName: oldDomain) ?? [:] {
            // Split-view frames used the old autosave names; let the new layout start fresh.
            if key.hasPrefix("NSSplitView Subview Frames") || key.hasPrefix("NSToolbar Configuration") { continue }
            if current[key] == nil { defaults.set(value, forKey: key) }
        }
        defaults.set(true, forKey: doneKey)
    }
}

// MARK: - Assistance (Learning / Pro mode)

/// The help features a mode switches together. Learning = all on, Pro = all
/// off (exam-like, Thonny-plain); anything else shows as "Custom".
/// Changes apply at once; during SelfTest nothing is persisted.
final class AssistSettings: ObservableObject {
    enum Feature: String, CaseIterable, Identifiable {
        case explanations, hover, signature, completion, lint, definition, expressionDebug
        var id: String { rawValue }
        var key: String { "assist." + rawValue }
        var title: String {
            switch self {
            case .explanations: return "Error explanations"
            case .hover: return "Documentation on hover"
            case .signature: return "Parameter hints"
            case .completion: return "Autocomplete (also ⌃Space)"
            case .lint: return "Live error checking"
            case .definition: return "Go to definition (⌘-click, F12)"
            case .expressionDebug: return "Debug by Expressions"
            }
        }
        var detail: String {
            switch self {
            case .explanations: return "Plain-English cards under tracebacks, the red box on the failing part, friendly test messages."
            case .hover: return "Docstrings and signatures when the pointer rests on a name."
            case .signature: return "The parameters of the function being called while typing."
            case .completion: return "Suggestions while typing and on ⌃Space."
            case .lint: return "Underlines undefined names, unused imports and syntax errors while typing."
            case .definition: return "Jump to where a name is defined."
            case .expressionDebug: return "Shows Debug › Debug by Expressions."
            }
        }
    }

    enum Mode: String { case learning, pro, custom
        var title: String { self == .learning ? "Learning" : self == .pro ? "Pro" : "Custom" }
        var symbol: String { self == .learning ? "graduationcap" : self == .pro ? "bolt" : "slider.horizontal.3" }
    }

    static let shared: AssistSettings = {
        guard SelfTest.isActive else { return AssistSettings(defaults: .standard, persists: true) }
        // Tests never read or write the user's choice; `-assistMode pro` starts in Pro.
        let args = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        let s = AssistSettings(defaults: UserDefaults(suiteName: "egepy.selftest.assist.\(getpid())")!, persists: false)
        s.apply(args["assistMode"] as? String == "pro" ? .pro : .learning)
        return s
    }()
    static let autoCloseKey = "editor.autoCloseBrackets"

    @Published private(set) var enabled: Set<Feature>
    @Published var autoCloseBrackets: Bool {
        didSet { persist(autoCloseBrackets, Self.autoCloseKey) }
    }
    private let defaults: UserDefaults
    private let persists: Bool

    init(defaults: UserDefaults, persists: Bool) {
        self.defaults = defaults
        self.persists = persists
        enabled = Set(Feature.allCases.filter { defaults.object(forKey: $0.key) as? Bool ?? true })
        autoCloseBrackets = defaults.object(forKey: Self.autoCloseKey) as? Bool ?? false
    }

    var mode: Mode {
        if enabled.count == Feature.allCases.count { return .learning }
        if enabled.isEmpty { return .pro }
        return .custom
    }

    func isOn(_ f: Feature) -> Bool { enabled.contains(f) }

    func set(_ f: Feature, _ on: Bool) {
        guard isOn(f) != on else { return }
        if on { enabled.insert(f) } else { enabled.remove(f) }
        persist(on, f.key)
    }

    /// The mode is a preset of the switches.
    func apply(_ mode: Mode) {
        guard mode != .custom else { return }
        enabled = mode == .learning ? Set(Feature.allCases) : []
        for f in Feature.allCases { persist(mode == .learning, f.key) }
    }

    /// ⌃⌘M / toolbar: Learning ↔ Pro (Custom goes to Learning).
    func toggleMode() { apply(mode == .learning ? .pro : .learning) }

    func binding(_ f: Feature) -> Binding<Bool> {
        Binding(get: { self.isOn(f) }, set: { self.set(f, $0) })
    }

    private func persist(_ value: Bool, _ key: String) {
        guard persists else { return }
        defaults.set(value, forKey: key)
    }
}

struct AssistanceSettingsSection: View {
    @ObservedObject var assist: AssistSettings

    var body: some View {
        Section {
            Picker("Mode", selection: Binding(get: { assist.mode }, set: { assist.apply($0) })) {
                Text("Learning – all help on").tag(AssistSettings.Mode.learning)
                Text("Pro – plain, like an exam").tag(AssistSettings.Mode.pro)
                if assist.mode == .custom { Text("Custom").tag(AssistSettings.Mode.custom) }
            }
            ForEach(AssistSettings.Feature.allCases) { f in
                Toggle(isOn: assist.binding(f)) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.title)
                        Text(f.detail).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Assistance")
        } footer: {
            Text("A mode is a preset of these switches (⌃⌘M switches Learning ↔ Pro). Syntax colouring, Run, the debugger, the Shell, tests and packages work in every mode.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        Section("Editor") {
            Toggle("Auto-close brackets and quotes", isOn: $assist.autoCloseBrackets)
        }
    }
}
