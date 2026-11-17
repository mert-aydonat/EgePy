import SwiftUI
import AppKit

struct ContentView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                VSplitView {
                    HostedView(view: model.editor.webView)
                        .frame(minHeight: 120, idealHeight: 460, maxHeight: .infinity)
                    VStack(spacing: 0) {
                        ShellHeader(model: model)
                        Divider()
                        HostedView(view: model.shell.scrollView)
                    }
                    .frame(minHeight: 90, idealHeight: 230, maxHeight: .infinity)
                }
                .frame(minWidth: 360, maxWidth: .infinity)
                if model.inspectorVisible {
                    InspectorView(model: model, debug: model.debug)
                        .frame(minWidth: 220, idealWidth: 300, maxWidth: 700)
                }
            }
            Divider()
            StatusBar(model: model)
        }
        .frame(minWidth: 560, minHeight: 360)
    }
}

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

private struct ShellHeader: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Text("Shell")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                model.copyShellOutput()
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11))
            }
            .buttonStyle(.borderless)
            .help("Copy All Shell Output (⌥⌘C)")
            Button {
                model.clearShell()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
            }
            .buttonStyle(.borderless)
            .help("Clear Shell (⌘K)")
        }
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(.bar)
    }
}

private struct StatusBar: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                Circle()
                    .fill(stateColor)
                    .frame(width: 7, height: 7)
                Text(stateText)
            }
            Spacer()
            Text("Ln \(model.cursorLine), Col \(model.cursorColumn)")
                .monospacedDigit()
            Text("UTF-8")
            if !model.pythonVersion.isEmpty {
                Text("Python \(model.pythonVersion)")
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(height: 22)
        .background(.bar)
    }

    private var stateText: String {
        switch model.state {
        case .starting: return "Starting…"
        case .idle: return "Ready"
        case .running: return model.isDebugging ? "Debugging" : "Running"
        case .waitingInput: return "Waiting for input"
        case .paused: return "Paused"
        case .stopped: return "Backend stopped"
        }
    }

    private var stateColor: Color {
        switch model.state {
        case .starting: return .gray
        case .idle: return .green
        case .running: return model.isDebugging ? .purple : .orange
        case .waitingInput: return .blue
        case .paused: return .yellow
        case .stopped: return .red
        }
    }
}
