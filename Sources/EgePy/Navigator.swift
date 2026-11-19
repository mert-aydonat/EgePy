import AppKit
import CoreServices
import SwiftUI

final class FileNode {
    let url: URL
    let isDirectory: Bool
    weak var parent: FileNode?
    var children: [FileNode]?

    init(url: URL, isDirectory: Bool, parent: FileNode?) {
        self.url = url
        self.isDirectory = isDirectory
        self.parent = parent
    }

    var name: String { url.lastPathComponent }

    func loadChildren() -> [FileNode] {
        if let children { return children }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isHiddenKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys,
                                                                 options: [.skipsHiddenFiles])) ?? []
        let kids = urls.compactMap { u -> FileNode? in
            let name = u.lastPathComponent
            if name == "__pycache__" || name.hasSuffix(".pyc") || name == ".DS_Store" { return nil }
            let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return FileNode(url: u, isDirectory: isDir, parent: self)
        }.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        children = kids
        return kids
    }
}

/// The folder tree on the left (File > Open Folder…).
final class FileTreeController: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    let scrollView = NSScrollView()
    let outlineView = NSOutlineView()
    var onOpenFile: ((URL) -> Void)?
    var onNewFile: ((URL) -> Void)?
    private(set) var root: FileNode?
    private var stream: FSEventStreamRef?
    private var expanded: Set<String> = []
    private static let textExtensions: Set<String> = ["py", "pyw", "pyi", "txt", "md", "csv", "json", "toml",
                                                      "cfg", "ini", "yaml", "yml", "tsv", "log", "html", "css", "js"]

    override init() {
        super.init()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.headerView = nil
        outlineView.style = .sourceList
        outlineView.rowSizeStyle = .small
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.action = #selector(clicked(_:))
        outlineView.doubleAction = #selector(doubleClicked(_:))
        outlineView.autoresizesOutlineColumn = true
        let menu = NSMenu()
        menu.delegate = self
        outlineView.menu = menu
        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
    }

    deinit { stopWatching() }

    /// New top-level rows. Not reloadData(): with new item objects AppKit
    /// keeps every expandable row's disclosure button (NSButton +
    /// NSOutlineButtonCell, ~15 KB) alive for good - found with `heap` after
    /// long sessions (Variables panel) and reproduced in a bare NSOutlineView;
    /// removing and inserting the rows lets them go.
    private func replaceTree(_ newRoot: FileNode?) {
        let old = outlineView.numberOfChildren(ofItem: nil)
        root = nil
        if old > 0 { outlineView.removeItems(at: IndexSet(integersIn: 0..<old), inParent: nil, withAnimation: []) }
        root = newRoot
        let n = newRoot?.loadChildren().count ?? 0
        if n > 0 { outlineView.insertItems(at: IndexSet(integersIn: 0..<n), inParent: nil, withAnimation: []) }
    }

    func setRoot(_ url: URL?) {
        stopWatching()
        expanded = []
        replaceTree(url.map { FileNode(url: $0, isDirectory: true, parent: nil) })
        if let url { startWatching(url) }
    }

    /// Re-reads the tree, keeping folders that were open.
    func refresh() {
        guard let old = root else { return }
        replaceTree(FileNode(url: old.url, isDirectory: true, parent: nil))
        restore(root!.loadChildren())
    }

    private func restore(_ nodes: [FileNode]) {
        for n in nodes where n.isDirectory && expanded.contains(n.url.path) {
            outlineView.expandItem(n)
            restore(n.loadChildren())
        }
    }

    /// Highlights a file in the tree if it is inside the folder.
    func reveal(_ url: URL) {
        guard let root, url.path.hasPrefix(root.url.path + "/") else { outlineView.deselectAll(nil); return }
        var node: FileNode? = nil
        var level = root.loadChildren()
        let parts = url.path.dropFirst(root.url.path.count + 1).split(separator: "/")
        for (i, part) in parts.enumerated() {
            guard let n = level.first(where: { $0.name == part }) else { return }
            node = n
            if i < parts.count - 1 { outlineView.expandItem(n); level = n.loadChildren() }
        }
        if let node {
            let row = outlineView.row(forItem: node)
            if row >= 0 { outlineView.selectRowIndexes([row], byExtendingSelection: false); outlineView.scrollRowToVisible(row) }
        }
    }

    // MARK: FSEvents

    private func startWatching(_ url: URL) {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let me = Unmanaged<FileTreeController>.fromOpaque(info).takeUnretainedValue()
            DispatchQueue.main.async { me.refresh() }
        }
        stream = FSEventStreamCreate(nil, callback, &context, [url.path] as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagNone))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    private func stopWatching() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    // MARK: Actions

    @objc private func clicked(_ sender: Any?) {
        guard let node = outlineView.item(atRow: outlineView.clickedRow) as? FileNode else { return }
        if node.isDirectory { return }
        if Self.textExtensions.contains(node.url.pathExtension.lowercased()) { onOpenFile?(node.url) }
    }

    @objc private func doubleClicked(_ sender: Any?) {
        guard let node = outlineView.item(atRow: outlineView.clickedRow) as? FileNode else { return }
        if node.isDirectory {
            outlineView.isItemExpanded(node) ? outlineView.collapseItem(node) : outlineView.expandItem(node)
        } else {
            NSWorkspace.shared.open(node.url)        // not a text file: its default app
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let node = outlineView.item(atRow: outlineView.clickedRow) as? FileNode
        let folder = node.map { $0.isDirectory ? $0.url : $0.url.deletingLastPathComponent() } ?? root?.url
        if let folder {
            let item = menu.addItem(withTitle: "New Python File…", action: #selector(newFile(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = folder
        }
        if let url = node?.url ?? root?.url {
            menu.addItem(.separator())
            let reveal = menu.addItem(withTitle: "Reveal in Finder", action: #selector(revealInFinder(_:)), keyEquivalent: "")
            reveal.target = self
            reveal.representedObject = url
            let copy = menu.addItem(withTitle: "Copy Path", action: #selector(copyPath(_:)), keyEquivalent: "")
            copy.target = self
            copy.representedObject = url
        }
    }

    @objc private func newFile(_ sender: NSMenuItem) {
        if let folder = sender.representedObject as? URL { onNewFile?(folder) }
    }
    @objc private func revealInFinder(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
    @objc private func copyPath(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    // MARK: Data source / delegate

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = (item as? FileNode) ?? root else { return 0 }
        return node.loadChildren().count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? FileNode) ?? root)!.loadChildren()[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? FileNode)?.isDirectory ?? false
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        if let n = notification.userInfo?["NSObject"] as? FileNode { expanded.insert(n.url.path) }
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        if let n = notification.userInfo?["NSObject"] as? FileNode { expanded.remove(n.url.path) }
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? FileNode else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = (outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView) ?? {
            let c = NSTableCellView()
            c.identifier = id
            let image = NSImageView()
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingMiddle
            for v in [image, label] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; c.addSubview(v) }
            c.imageView = image
            c.textField = label
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 2),
                image.centerYAnchor.constraint(equalTo: c.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 16),
                image.heightAnchor.constraint(equalToConstant: 16),
                label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 5),
                label.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -2),
                label.centerYAnchor.constraint(equalTo: c.centerYAnchor),
            ])
            return c
        }()
        cell.textField?.stringValue = node.name
        let ext = node.url.pathExtension.lowercased()
        let symbol = node.isDirectory ? "folder" : (ext == "py" ? "chevron.left.forwardslash.chevron.right" :
                                                    Self.textExtensions.contains(ext) ? "doc.text" : "doc")
        cell.imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        cell.imageView?.contentTintColor = node.isDirectory ? .systemBlue : (ext == "py" ? .systemGreen : .secondaryLabelColor)
        cell.textField?.textColor = node.isDirectory || Self.textExtensions.contains(ext) ? .labelColor : .secondaryLabelColor
        return cell
    }
}

struct NavigatorPanel: View {
    @ObservedObject var model: AppModel
    let tree: FileTreeController

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(title: model.folderURL?.lastPathComponent ?? "Files", symbol: "folder") {
                HeaderButton(symbol: "folder.badge.plus", help: "Open Folder… (⇧⌘O)") { model.openFolderWithPanel() }
            }
            if model.folderURL == nil {
                VStack(spacing: 10) {
                    Image(systemName: "folder")
                        .font(.system(size: 28))
                        .foregroundStyle(.tertiary)
                    Text("No Folder Open")
                        .foregroundStyle(.secondary)
                    Button("Open Folder…") { model.openFolderWithPanel() }
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HostedView(view: tree.scrollView)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }
}
