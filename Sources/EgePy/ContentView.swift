import SwiftUI
import AppKit

/// Embeds an AppKit view owned by a controller (it outlives SwiftUI updates).
struct HostedView: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.removeFromSuperview()
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: - Panel chrome

/// Shared header for Shell / Call Stack / Variables.
struct PanelHeader<Trailing: View>: View {
    static var height: CGFloat { 28 }
    let title: String
    let symbol: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            trailing()
        }
        .padding(.horizontal, 10)
        .frame(height: Self.height)
        // Content-coloured (not toolbar grey) so a header right under the
        // toolbar reads as part of its panel.
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(alignment: .bottom) { Divider() }
    }
}

extension PanelHeader where Trailing == EmptyView {
    init(title: String, symbol: String) {
        self.init(title: title, symbol: symbol) { EmptyView() }
    }
}

struct HeaderButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(help)
    }
}

struct ShellPanel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "Shell", symbol: "terminal") {
                HeaderButton(symbol: "doc.on.doc", help: "Copy All Shell Output (⌥⌘C)") { model.copyShellOutput() }
                HeaderButton(symbol: "trash", help: "Clear Shell (⌘K)") { model.clearShell() }
            }
            HostedView(view: model.shell.scrollView)
        }
    }
}

// MARK: - Status bar (bottom)

struct StatusBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var debug: DebugState
    @ObservedObject var assist = AssistSettings.shared

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) {
                Circle()
                    .fill(model.statusColor)
                    .frame(width: 7, height: 7)
                Text(model.statusText(debug))
                    .lineLimit(1)
            }
            if model.isDirty {
                Text("● Unsaved")
                    .foregroundStyle(.orange)
                    .help("The file has changes that are not saved (⌘S)")
            }
            if let note = model.active?.diskNote {
                Label(note, systemImage: "arrow.triangle.2.circlepath.doc.on.clipboard")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(note)
            }
            Spacer()
            Text("Ln \(model.cursorLine), Col \(model.cursorColumn)")
                .monospacedDigit()
            Text(model.indentText)
            Text("UTF-8")
            if !model.pythonVersion.isEmpty {
                Text("Python \(model.pythonVersion)")
            }
            ModeBadge(mode: assist.mode)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

/// "Learning" / "Pro" / "Custom" in the status bar; click to switch (⌃⌘M).
struct ModeBadge: View {
    let mode: AssistSettings.Mode

    var body: some View {
        Button { AssistSettings.shared.toggleMode() } label: {
            HStack(spacing: 3) {
                Image(systemName: mode.symbol).font(.system(size: 9, weight: .semibold))
                Text(mode.title).font(.system(size: 10, weight: .semibold))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(mode == .pro ? Color.white : Color.primary.opacity(0.75))
            .background(Capsule().fill(mode == .pro ? Color.accentColor : Color.secondary.opacity(0.18)))
        }
        .buttonStyle(.plain)
        .help(mode == .custom ? "Custom assistance (Settings). Click for Learning mode (⌃⌘M)"
              : "\(mode.title) mode. Click to switch (⌃⌘M)")
    }
}

// MARK: - Toolbar activity view (center)

struct StatusPill: View {
    @ObservedObject var model: AppModel
    @ObservedObject var debug: DebugState

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: model.statusSymbol(debug))
                .foregroundStyle(model.statusColor)
                .font(.system(size: 12, weight: .semibold))
            Text(model.activityText(debug))
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.08)))
        .help(model.activityText(debug))
    }
}

extension AppModel {
    var statusColor: Color {
        switch state {
        case .starting: return .gray
        case .idle: return .green
        case .running: return isDebugging ? .purple : .orange
        case .waitingInput: return .blue
        case .paused: return .yellow
        case .stopped: return .red
        }
    }

    func statusSymbol(_ debug: DebugState) -> String {
        switch state {
        case .starting: return "hourglass"
        case .idle: return "checkmark.circle.fill"
        case .running: return isDebugging ? "ladybug.fill" : "play.circle.fill"
        case .waitingInput: return "keyboard"
        case .paused: return debug.exception != nil ? "exclamationmark.triangle.fill" : "pause.circle.fill"
        case .stopped: return "exclamationmark.triangle.fill"
        }
    }

    /// Short text for the bottom status bar.
    func statusText(_ debug: DebugState) -> String {
        switch state {
        case .starting: return "Starting…"
        case .idle: return "Ready"
        case .running: return isDebugging ? "Debugging" : "Running"
        case .waitingInput: return "Waiting for input"
        case .paused:
            if let top = debug.frames.first { return "Paused · \(top.name), line \(top.line)" }
            return "Paused"
        case .stopped: return "Backend stopped"
        }
    }

    /// Longer text for the toolbar activity view.
    func activityText(_ debug: DebugState) -> String {
        let name = displayName
        switch state {
        case .starting: return "Starting Python…"
        case .idle: return "Ready — \(name)"
        case .running: return isDebugging ? "Debugging \(name)" : "Running \(name)"
        case .waitingInput: return "\(name) is waiting for input in the Shell"
        case .paused:
            guard let top = debug.frames.first else { return "Paused" }
            if let exc = debug.exception {
                return "\(exc.split(separator: ":").first ?? "Exception") at line \(top.line)"
            }
            let why = debug.stopReason == "breakpoint" ? "Breakpoint" : "Paused"
            return "\(why) · \(top.name), line \(top.line)"
        case .stopped: return "Backend stopped — press Stop to restart"
        }
    }
}

// MARK: - Editor pane: tab bar + Monaco

struct EditorPane: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            TabBar(model: model, hover: model.tabHover)
            HostedView(view: model.editor.webView)
        }
    }
}

struct TabBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var hover: HoverState

    var body: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(model.documents) { doc in
                            TabItem(doc: doc, model: model, hover: hover)
                                .id(doc.id)
                            Divider().frame(height: 18)
                        }
                    }
                }
                // The active tab is always scrolled into view.
                .onChange(of: model.activeID) { _, id in
                    guard let id else { return }
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
                }
                .onChange(of: model.documents.count) { _, _ in
                    if let id = model.activeID { proxy.scrollTo(id) }
                }
            }
            Button {
                model.newTab()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("New Tab (⌘T)")
        }
        .frame(height: 30)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct TabItem: View {
    @ObservedObject var doc: EditorDocument
    @ObservedObject var model: AppModel
    @ObservedObject var hover: HoverState

    private var isActive: Bool { model.activeID == doc.id }
    private var isHovered: Bool { hover.id == doc.id }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: doc.isReadOnly ? "lock.fill" : (doc.url == nil ? "doc" : "doc.text"))
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(doc.title)
                .font(.system(size: 12, weight: isActive ? .medium : .regular))
                .foregroundStyle(isActive ? .primary : .secondary)
                .lineLimit(1)
            ZStack {
                if doc.isDirty && !isHovered {
                    Circle().fill(Color.secondary).frame(width: 7, height: 7)
                } else if isHovered || isActive {
                    Button {
                        Task { @MainActor in _ = await model.close(doc.id) }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Close Tab (⌘W)")
                }
            }
            .frame(width: 16, height: 16)
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(height: 30)
        .frame(minWidth: 90, maxWidth: 220)
        .background(isActive ? Color(nsColor: .textBackgroundColor) : Color.clear)
        .overlay(alignment: .top) {
            if isActive { Rectangle().fill(Color.accentColor).frame(height: 2) }
        }
        .contentShape(Rectangle())
        .onTapGesture { model.activate(doc.id) }
        .onHover { inside in
            if inside { hover.id = doc.id } else if hover.id == doc.id { hover.id = nil }
        }
        .help(doc.url?.path ?? doc.title)
        .contextMenu {
            Button("Close Tab") { Task { @MainActor in _ = await model.close(doc.id) } }
            Button("Close Other Tabs") { model.closeOthers(doc.id) }
            if let url = doc.url {
                Divider()
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.path, forType: .string)
                }
            }
        }
    }
}
