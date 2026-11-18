import AppKit
import SwiftUI

struct StackFrame: Identifiable, Equatable {
    let id: Int
    let name: String
    let line: Int
    let file: String
    var path: String? = nil
}

/// Observable debugger state for the Call Stack panel and status bar.
final class DebugState: ObservableObject {
    @Published var frames: [StackFrame] = []
    @Published var selectedFrame: Int?
    @Published var stopReason = ""
    @Published var exception: String?

    func reset() {
        frames = []
        selectedFrame = nil
        stopReason = ""
        exception = nil
    }
}

// MARK: - Variables tree

final class VarNode {
    enum Kind { case scope, value, more, loading }

    let kind: Kind
    let name: String
    let value: String
    let type: String
    let ref: Int
    let count: Int?
    let changed: Bool
    let path: String
    weak var parent: VarNode?
    var children: [VarNode]?
    var total = 0
    var loading = false
    lazy var placeholder = VarNode(kind: .loading, name: "Loading…", parent: self)

    init(kind: Kind, name: String, value: String = "", type: String = "", ref: Int = 0,
         count: Int? = nil, changed: Bool = false, parent: VarNode?) {
        self.kind = kind
        self.name = name
        self.value = value
        self.type = type
        self.ref = ref
        self.count = count
        self.changed = changed
        self.parent = parent
        self.path = (parent.map { $0.path + "/" } ?? "") + name
    }

    convenience init(item: [String: Any], parent: VarNode) {
        self.init(kind: .value,
                  name: item["name"] as? String ?? "?",
                  value: item["value"] as? String ?? "",
                  type: item["type"] as? String ?? "",
                  ref: item["ref"] as? Int ?? 0,
                  count: item["count"] as? Int,
                  changed: item["changed"] as? Bool ?? false,
                  parent: parent)
    }

    var loadedCount: Int { children?.filter { $0.kind == .value }.count ?? 0 }
}

/// The Variables panel: an NSOutlineView whose children are fetched lazily,
/// page by page, from the backend (`children` command).
final class VariablesController: NSObject, ObservableObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    static let page = 100
    static let morePage = 500

    let scrollView = NSScrollView()
    let outlineView = VariablesOutlineView()
    /// (ref, start, count)
    var onRequestChildren: ((Int, Int, Int) -> Void)?

    @Published private(set) var isEmpty = true
    private var roots: [VarNode] = [] { didSet { isEmpty = roots.allSatisfy { $0.total == 0 } } }
    private var refNodes: [Int: VarNode] = [:]
    /// Expanded value nodes, by path; restored after every stop.
    private var expandedPaths: Set<String> = []
    private var collapsedScopes: Set<String> = []
    private var restoring = false
    private var fontSize: CGFloat = 12

    override init() {
        super.init()
        let columns: [(String, String, CGFloat)] = [("name", "Name", 130), ("value", "Value", 220), ("type", "Type", 70)]
        for (id, title, width) in columns {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title
            c.width = width
            c.minWidth = 40
            c.resizingMask = id == "value" ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            outlineView.addTableColumn(c)
        }
        outlineView.outlineTableColumn = outlineView.tableColumns[0]
        // Widths are computed in fitColumns(): Value takes the free space.
        outlineView.columnAutoresizingStyle = .noColumnAutoresizing
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.usesAlternatingRowBackgroundColors = true
        outlineView.style = .inset
        outlineView.rowSizeStyle = .small
        outlineView.allowsMultipleSelection = true
        outlineView.autosaveExpandedItems = false
        outlineView.target = self
        outlineView.action = #selector(rowClicked(_:))
        outlineView.controller = self
        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        outlineView.backgroundColor = .textBackgroundColor
        scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(fitColumns),
                                               name: NSView.frameDidChangeNotification, object: scrollView.contentView)
    }

    /// Name ~30 % (90–170 pt), Type 78 pt, Value gets the rest.
    @objc private func fitColumns() {
        let total = scrollView.contentView.bounds.width - 6
        guard total > 120, outlineView.tableColumns.count == 3 else { return }
        let showType = total > 300
        let name = min(170, max(90, (total * 0.3).rounded()))
        let type: CGFloat = showType ? 78 : 0
        outlineView.tableColumns[2].isHidden = !showType
        outlineView.tableColumns[0].width = name
        outlineView.tableColumns[2].width = type
        outlineView.tableColumns[1].width = max(60, total - name - type - outlineView.intercellSpacing.width * 3)
    }

    func setFontSize(_ size: CGFloat) {
        fontSize = max(10, size - 1)
        outlineView.reloadData()
        restoreExpansion(roots)
    }

    // MARK: Data in

    func clear() {
        roots = []
        refNodes = [:]
        outlineView.alphaValue = 1
        outlineView.reloadData()
    }

    /// Greys the tree out while the program runs (refs become invalid).
    func markStale() { outlineView.alphaValue = 0.5 }

    func show(scopes: [[String: Any]]) {
        refNodes = [:]
        roots = scopes.map { s in
            let total = s["total"] as? Int ?? 0
            let node = VarNode(kind: .scope, name: s["name"] as? String ?? "Scope",
                               value: total == 1 ? "1 item" : "\(total) items",
                               ref: s["ref"] as? Int ?? 0, count: total, parent: nil)
            refNodes[node.ref] = node
            node.total = total
            fill(node, start: 0, total: total, items: s["items"] as? [[String: Any]] ?? [])
            return node
        }
        outlineView.alphaValue = 1
        restoring = true
        outlineView.reloadData()
        for scope in roots where !collapsedScopes.contains(scope.name) {
            outlineView.expandItem(scope)
        }
        restoreExpansion(roots)
        restoring = false
    }

    func receive(ref: Int, start: Int, total: Int, items: [[String: Any]]) {
        guard let node = refNodes[ref] else { return }
        node.loading = false
        fill(node, start: start, total: total, items: items)
        restoring = true
        outlineView.reloadItem(node, reloadChildren: true)
        if expandedPaths.contains(node.path) && !outlineView.isItemExpanded(node) {
            outlineView.expandItem(node)
        }
        restoreExpansion(node.children ?? [])
        restoring = false
    }

    private func fill(_ node: VarNode, start: Int, total: Int, items: [[String: Any]]) {
        var kids = start == 0 ? [] : (node.children ?? []).filter { $0.kind == .value }
        for item in items {
            let child = VarNode(item: item, parent: node)
            if child.ref != 0 { refNodes[child.ref] = child }
            kids.append(child)
        }
        node.total = total
        if kids.count < total {
            let rest = total - kids.count
            kids.append(VarNode(kind: .more, name: "… \(rest.formatted()) more", parent: node))
        }
        node.children = kids
    }

    /// Re-expands nodes the user had open (fetching their children if needed).
    private func restoreExpansion(_ nodes: [VarNode]) {
        for node in nodes where node.kind == .value && node.ref != 0 && expandedPaths.contains(node.path) {
            if node.children == nil {
                request(node)
            } else {
                outlineView.expandItem(node)
                restoreExpansion(node.children ?? [])
            }
        }
    }

    private func request(_ node: VarNode, start: Int = 0, count: Int = VariablesController.page) {
        guard node.ref != 0, !node.loading else { return }
        node.loading = true
        onRequestChildren?(node.ref, start, count)
    }

    // MARK: Interaction

    @objc private func rowClicked(_ sender: Any?) {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? VarNode,
              node.kind == .more, let parent = node.parent else { return }
        request(parent, start: parent.loadedCount, count: Self.morePage)
    }

    func outlineViewItemWillExpand(_ notification: Notification) {
        guard let node = notification.userInfo?["NSObject"] as? VarNode else { return }
        if node.kind == .scope {
            collapsedScopes.remove(node.name)
        } else {
            expandedPaths.insert(node.path)
        }
        if node.children == nil { request(node) }
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        guard !restoring, let node = notification.userInfo?["NSObject"] as? VarNode else { return }
        if node.kind == .scope {
            collapsedScopes.insert(node.name)
        } else {
            expandedPaths.remove(node.path)
        }
    }

    // MARK: Introspection (SelfTest)

    /// Visible rows as "path=value".
    func visibleRows() -> [String] {
        (0..<outlineView.numberOfRows).compactMap { outlineView.item(atRow: $0) as? VarNode }
            .map { "\($0.path)=\($0.value)" + ($0.changed ? " *" : "") }
    }

    func expand(path: String) {
        for row in 0..<outlineView.numberOfRows {
            if let node = outlineView.item(atRow: row) as? VarNode, node.path == path {
                outlineView.expandItem(node)
                return
            }
        }
    }

    func copySelection() {
        let lines = outlineView.selectedRowIndexes.compactMap { outlineView.item(atRow: $0) as? VarNode }
            .filter { $0.kind == .value }
            .map { "\($0.name) = \($0.value)" }
        guard !lines.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    // MARK: Data source

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? VarNode else { return roots.count }
        if let kids = node.children { return kids.count }
        return node.ref != 0 ? 1 : 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? VarNode else { return roots[index] }
        if let kids = node.children { return kids[index] }
        return node.placeholder
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? VarNode else { return false }
        return (node.kind == .scope || node.kind == .value) && node.ref != 0
    }

    // MARK: Delegate

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? VarNode, let column = tableColumn else { return nil }
        let id = column.identifier
        let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let c = NSTableCellView()
            c.identifier = id
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            c.addSubview(label)
            c.textField = label
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 2),
                label.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -2),
                label.centerYAnchor.constraint(equalTo: c.centerYAnchor),
            ])
            return c
        }()
        let label = cell.textField!
        let mono = NSFont.monospacedSystemFont(ofSize: fontSize, weight: node.changed ? .semibold : .regular)
        let ui = NSFont.systemFont(ofSize: fontSize, weight: node.kind == .scope ? .semibold : .regular)
        label.toolTip = nil
        switch (id.rawValue, node.kind) {
        case ("name", .value):
            label.stringValue = node.name
            label.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            label.textColor = .labelColor
        case ("name", _):
            label.stringValue = node.name
            label.font = ui
            label.textColor = node.kind == .scope ? .labelColor : .secondaryLabelColor
        case ("value", .value):
            label.stringValue = node.value
            label.font = mono
            label.textColor = node.changed ? .systemOrange : .labelColor
            label.toolTip = node.value
        case ("value", .scope):
            label.stringValue = node.value
            label.font = ui
            label.textColor = .secondaryLabelColor
        case ("type", .value):
            label.stringValue = node.count.map { "\(node.type) [\($0.formatted())]" } ?? node.type
            label.font = NSFont.systemFont(ofSize: fontSize - 1)
            label.textColor = .secondaryLabelColor
        default:
            label.stringValue = ""
        }
        return cell
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        (item as? VarNode)?.kind != .loading
    }
}

final class VariablesOutlineView: NSOutlineView {
    weak var controller: VariablesController?

    @objc func copy(_ sender: Any?) { controller?.copySelection() }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)) { return selectedRow >= 0 }
        return super.validateUserInterfaceItem(item)
    }
}

// MARK: - Inspector panels (Call Stack, Variables)

struct CallStackPanel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var debug: DebugState

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "Call Stack", symbol: "square.stack.3d.down.right") {
                Text(trailingText)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            if debug.frames.isEmpty {
                // No minimum height here: when not debugging this panel is
                // exactly one header tall.
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay {
                        if model.isDebugging {
                            Text("Running…").font(.system(size: 11)).foregroundStyle(.tertiary)
                        }
                    }
            } else {
                List(selection: Binding(
                    get: { debug.selectedFrame },
                    set: { if let i = $0 { model.selectFrame(i) } })) {
                    ForEach(debug.frames) { frame in
                        HStack(spacing: 6) {
                            Image(systemName: frame.id == 0 ? "arrowtriangle.right.fill" : "function")
                                .font(.system(size: max(8, model.fontSize - 4)))
                                .foregroundStyle(frame.id == 0 ? Color.yellow : Color.secondary)
                                .frame(width: 12)
                            Text(frame.name)
                                .font(.system(size: max(10, model.fontSize - 1), design: .monospaced))
                                .lineLimit(1)
                            Spacer()
                            Text("line \(frame.line)")
                                .font(.system(size: max(9, model.fontSize - 2)))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .tag(frame.id)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var trailingText: String {
        guard model.isDebugging else { return "Not debugging" }
        switch debug.stopReason {
        case "": return ""
        case "breakpoint": return "Breakpoint"
        case "exception": return "Exception"
        case "entry": return "Program start"
        case "pause": return "Paused"
        default: return "Step"
        }
    }
}

struct VariablesPanel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var debug: DebugState
    @ObservedObject var variables: VariablesController

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: "Variables", symbol: "list.bullet.rectangle")
            if let exc = debug.exception {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                    Text(exc)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color(nsColor: .labelColor))
                        .textSelection(.enabled)
                        .lineLimit(3)
                    Spacer(minLength: 0)
                }
                .padding(8)
                .background(Color(nsColor: .systemRed).opacity(0.18))
                Divider()
            }
            ZStack {
                HostedView(view: model.variables.scrollView)
                if variables.isEmpty {
                    Text("No Variables")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .allowsHitTesting(false)
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}
