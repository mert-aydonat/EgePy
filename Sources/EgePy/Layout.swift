import AppKit
import Combine
import SwiftUI

/// Split view controller that reports user-driven resizes/collapses.
final class ObservedSplitViewController: NSSplitViewController {
    var onLayoutChange: (() -> Void)?

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        onLayoutChange?()
    }
}

/// Window layout built from native NSSplitViews (sizes remembered through
/// autosave names, panes collapse with animation):
///
///   ┌──────────────────────────┬──────────────┐
///   │ Editor                   │ Call Stack   │
///   ├──────────────────────────┼──────────────┤
///   │ Shell        │ Tests     │ Variables    │
///   │                          ├──────────────┤
///   │                          │ Watches      │
///   └──────────────────────────┴──────────────┘
///   Status bar
final class LayoutController {
    let rootViewController = NSViewController()
    private let model: AppModel
    private let outer = ObservedSplitViewController()
    private let center = ObservedSplitViewController()
    /// Bottom of the center column: Shell | Tests side by side.
    private let bottom = ObservedSplitViewController()
    private let inspector = ObservedSplitViewController()

    let navigatorItem: NSSplitViewItem
    let fileTree = FileTreeController()
    let editorItem: NSSplitViewItem
    let shellItem: NSSplitViewItem
    let testsItem: NSSplitViewItem
    let bottomItem: NSSplitViewItem
    let inspectorItem: NSSplitViewItem
    let callStackItem: NSSplitViewItem
    let variablesItem: NSSplitViewItem
    let watchesItem: NSSplitViewItem

    private var bag: Set<AnyCancellable> = []
    private var applying = false
    private let callStackHeightKey = "callStackHeight"

    init(model: AppModel) {
        self.model = model

        func host<V: View>(_ view: V) -> NSHostingController<V> {
            let h = NSHostingController(rootView: view)
            h.sizingOptions = []          // the split view owns the size
            return h
        }
        navigatorItem = NSSplitViewItem(viewController: host(NavigatorPanel(model: model, tree: fileTree)))
        navigatorItem.minimumThickness = 170
        navigatorItem.maximumThickness = 450
        navigatorItem.canCollapse = true
        navigatorItem.holdingPriority = NSLayoutConstraint.Priority(270)

        editorItem = NSSplitViewItem(viewController: host(EditorPane(model: model)))
        editorItem.minimumThickness = 80
        editorItem.canCollapse = true
        editorItem.holdingPriority = NSLayoutConstraint.Priority(240)   // grows first

        shellItem = NSSplitViewItem(viewController: host(ShellPanel(model: model)))
        shellItem.minimumThickness = 70
        shellItem.canCollapse = true
        shellItem.holdingPriority = NSLayoutConstraint.Priority(250)
        shellItem.minimumThickness = 200

        testsItem = NSSplitViewItem(viewController: host(TestsPanel(model: model)))
        testsItem.minimumThickness = 280
        testsItem.canCollapse = true
        testsItem.holdingPriority = NSLayoutConstraint.Priority(255)

        bottomItem = NSSplitViewItem(viewController: bottom)
        bottomItem.minimumThickness = 70
        bottomItem.canCollapse = true
        bottomItem.holdingPriority = NSLayoutConstraint.Priority(260)

        callStackItem = NSSplitViewItem(viewController: host(CallStackPanel(model: model, debug: model.debug)))
        callStackItem.canCollapse = true
        callStackItem.holdingPriority = NSLayoutConstraint.Priority(260)

        variablesItem = NSSplitViewItem(viewController: host(
            VariablesPanel(model: model, debug: model.debug, variables: model.variables)))
        variablesItem.minimumThickness = 80
        variablesItem.canCollapse = true
        variablesItem.holdingPriority = NSLayoutConstraint.Priority(240)

        watchesItem = NSSplitViewItem(viewController: host(WatchesPanel(model: model)))
        watchesItem.minimumThickness = 70
        watchesItem.canCollapse = true
        watchesItem.holdingPriority = NSLayoutConstraint.Priority(255)

        let centerItem = NSSplitViewItem(viewController: center)
        centerItem.minimumThickness = 320
        centerItem.holdingPriority = NSLayoutConstraint.Priority(240)
        inspectorItem = NSSplitViewItem(viewController: inspector)
        inspectorItem.minimumThickness = 220
        inspectorItem.maximumThickness = 700
        inspectorItem.canCollapse = true
        inspectorItem.holdingPriority = NSLayoutConstraint.Priority(270)

        // "Inspector3": the inspector gained a third pane (Watches) in Stage 4;
        // frames saved for two panes would not fit.
        for (controller, vertical, name) in [(outer, true, "Outer"), (center, false, "Center2"), (bottom, true, "Bottom"),
                                             (inspector, false, "Inspector3")] {
            controller.splitView.isVertical = vertical
            controller.splitView.dividerStyle = .thin
            controller.splitView.autosaveName = "EgePy.Split.\(name)"
        }
        bottom.addSplitViewItem(shellItem)
        bottom.addSplitViewItem(testsItem)
        center.addSplitViewItem(editorItem)
        center.addSplitViewItem(bottomItem)
        inspector.addSplitViewItem(callStackItem)
        inspector.addSplitViewItem(variablesItem)
        inspector.addSplitViewItem(watchesItem)
        outer.addSplitViewItem(navigatorItem)
        outer.addSplitViewItem(centerItem)
        outer.addSplitViewItem(inspectorItem)

        // Root: split views above, status bar below.
        let root = NSView()
        let status = NSHostingView(rootView: StatusBar(model: model, debug: model.debug))
        rootViewController.view = root
        rootViewController.addChild(outer)
        for v in [outer.view, status] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            outer.view.topAnchor.constraint(equalTo: root.topAnchor),
            outer.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            outer.view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            outer.view.bottomAnchor.constraint(equalTo: status.topAnchor),
            status.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            status.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            status.heightAnchor.constraint(equalToConstant: 24),
            root.widthAnchor.constraint(greaterThanOrEqualToConstant: 600),
            root.heightAnchor.constraint(greaterThanOrEqualToConstant: 380),
        ])

        for c in [outer, center, bottom, inspector] {
            c.onLayoutChange = { [weak self] in self?.layoutChangedByUser() }
        }
        applyCallStackMode(animated: false)
        applyVisibility(animated: false)

        fileTree.onOpenFile = { [weak model] url in model?.open(url) }
        fileTree.onNewFile = { [weak model] folder in model?.newFile(in: folder) }
        fileTree.setRoot(model.folderURL)
        model.$folderURL.dropFirst().removeDuplicates().sink { [weak self] url in
            self?.fileTree.setRoot(url)
        }.store(in: &bag)
        model.$activeID.sink { [weak self, weak model] _ in
            DispatchQueue.main.async { if let url = model?.fileURL { self?.fileTree.reveal(url) } }
        }.store(in: &bag)
        model.$navigatorVisible.dropFirst().sink { [weak self] _ in self?.later { $0.applyVisibility(animated: true) } }.store(in: &bag)
        model.$editorVisible.dropFirst().sink { [weak self] _ in self?.later { $0.applyVisibility(animated: true) } }.store(in: &bag)
        model.$shellVisible.dropFirst().sink { [weak self] _ in self?.later { $0.applyVisibility(animated: true) } }.store(in: &bag)
        model.$inspectorVisible.dropFirst().sink { [weak self] _ in self?.later { $0.applyVisibility(animated: true) } }.store(in: &bag)
        model.$callStackVisible.dropFirst().sink { [weak self] _ in self?.later { $0.applyVisibility(animated: true) } }.store(in: &bag)
        model.$variablesVisible.dropFirst().sink { [weak self] _ in self?.later { $0.applyVisibility(animated: true) } }.store(in: &bag)
        model.$testsVisible.dropFirst().sink { [weak self] _ in self?.later { $0.applyVisibility(animated: true) } }.store(in: &bag)
        model.$watchesVisible.dropFirst().sink { [weak self] _ in self?.later { $0.applyVisibility(animated: true) } }.store(in: &bag)
        model.$isDebugging.dropFirst().removeDuplicates().sink { [weak self] _ in
            self?.later { $0.applyCallStackMode(animated: true) }
        }.store(in: &bag)
    }

    /// @Published fires in willSet; apply on the next turn so values are current.
    private func later(_ body: @escaping (LayoutController) -> Void) {
        DispatchQueue.main.async { [weak self] in if let self { body(self) } }
    }

    static func container(for view: NSView) -> NSView {
        let c = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        c.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: c.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: c.trailingAnchor),
            view.topAnchor.constraint(equalTo: c.topAnchor),
            view.bottomAnchor.constraint(equalTo: c.bottomAnchor),
        ])
        return c
    }

    // MARK: Visibility

    private func set(_ item: NSSplitViewItem, visible: Bool, animated: Bool) {
        guard item.isCollapsed == visible else { return }
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.2
                ctx.allowsImplicitAnimation = true
                item.animator().isCollapsed = !visible
            }, completionHandler: { [weak self] in
                if visible { self?.fixProportions() }
            })
        } else {
            item.isCollapsed = !visible
            if visible { fixProportions() }
        }
    }

    static let inspectorWidth: CGFloat = 330

    /// First launch (nothing autosaved yet): editor ~2/3, Shell ~1/3,
    /// Inspector 330 pt. Call after the window is on screen.
    func applyInitialSizesIfNeeded() {
        let saved = UserDefaults.standard.object(forKey: "NSSplitView Subview Frames EgePy.Split.Outer") != nil
        let centerSaved = UserDefaults.standard.object(forKey: "NSSplitView Subview Frames EgePy.Split.Center2") != nil
        rootViewController.view.layoutSubtreeIfNeeded()
        if !saved {
            applying = true
            let w = outer.splitView.bounds.width
            outer.splitView.setPosition(220, ofDividerAt: 0)
            outer.splitView.setPosition(w - Self.inspectorWidth, ofDividerAt: 1)
            applying = false
        }
        if !centerSaved {
            applying = true
            let h = center.splitView.bounds.height
            center.splitView.setPosition((h * 0.66).rounded(), ofDividerAt: 0)
            applying = false
        }
        if UserDefaults.standard.object(forKey: "NSSplitView Subview Frames EgePy.Split.Bottom") == nil {
            applying = true
            let w = bottom.splitView.bounds.width
            if w > 600 { bottom.splitView.setPosition((w * 0.5).rounded(), ofDividerAt: 0) }
            applying = false
        }
        if UserDefaults.standard.object(forKey: "NSSplitView Subview Frames EgePy.Split.Inspector3") == nil {
            applying = true
            let h = inspector.splitView.bounds.height
            if h > 360 { inspector.splitView.setPosition(h - 190, ofDividerAt: 1) }
            applying = false
        }
        fixProportions()
        applyCallStackMode(animated: false)
    }

    /// Guards against panes coming back unusably small (e.g. an editor that
    /// was collapsed while the window changed size).
    func fixProportions() {
        applying = true
        defer { applying = false }
        if model.editorVisible && !bottomItem.isCollapsed && !editorItem.isCollapsed {
            let h = center.splitView.bounds.height
            let editorH = editorItem.viewController.view.frame.height
            if h > 300, editorH < h * 0.35 || h - editorH < 110 {
                center.splitView.setPosition((h * 0.66).rounded(), ofDividerAt: 0)
            }
        }
        if model.inspectorVisible && !inspectorItem.isCollapsed {
            let w = outer.splitView.bounds.width
            let inspectorW = inspectorItem.viewController.view.frame.width
            if w > 700, inspectorW < 240 || inspectorW > w * 0.55 {
                outer.splitView.setPosition(w - Self.inspectorWidth, ofDividerAt: 1)
            }
        }
    }

    /// The Tests panel needs height for its list, input/expected boxes and
    /// diff: the bottom row gets at least half of the column when it opens.
    private func makeRoomForTests() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.model.editorVisible, !self.editorItem.isCollapsed else { return }
            let h = self.center.splitView.bounds.height
            let bottomH = self.bottomItem.viewController.view.frame.height
            guard h > 300, bottomH < h * 0.45 else { return }
            self.applying = true
            self.center.splitView.setPosition((h * 0.48).rounded(), ofDividerAt: 0)
            self.applying = false
        }
    }

    func applyVisibility(animated: Bool) {
        applying = true
        defer { applying = false }
        set(navigatorItem, visible: model.navigatorVisible, animated: animated)
        set(editorItem, visible: model.editorVisible, animated: animated)
        // The bottom row is there while the Shell or the Tests panel is.
        if model.shellVisible || model.testsVisible { set(bottomItem, visible: true, animated: animated) }
        set(shellItem, visible: model.shellVisible, animated: animated)
        let showingTests = model.testsVisible && testsItem.isCollapsed
        set(testsItem, visible: model.testsVisible, animated: animated)
        if showingTests { makeRoomForTests() }
        if !model.shellVisible && !model.testsVisible { set(bottomItem, visible: false, animated: animated) }
        set(inspectorItem, visible: model.inspectorVisible, animated: animated)
        set(callStackItem, visible: model.callStackVisible, animated: animated)
        set(variablesItem, visible: model.variablesVisible, animated: animated)
        set(watchesItem, visible: model.watchesVisible, animated: animated)
    }

    /// Not debugging: the Call Stack shrinks to its header so Variables gets
    /// the room. Debugging: it gets its remembered height back.
    func applyCallStackMode(animated: Bool) {
        let header = PanelHeader<EmptyView>.height
        applying = true
        defer { applying = false }
        if model.isDebugging {
            callStackItem.minimumThickness = 70
            callStackItem.maximumThickness = NSSplitViewItem.unspecifiedDimension
            let saved = UserDefaults.standard.double(forKey: callStackHeightKey)
            let height = saved >= 70 ? saved : 170
            inspector.splitView.setPosition(height, ofDividerAt: 0)
        } else {
            callStackItem.minimumThickness = header
            callStackItem.maximumThickness = header
            inspector.splitView.setPosition(header, ofDividerAt: 0)
        }
    }

    /// Keeps the model in sync when the user collapses a pane by dragging or
    /// double-clicking a divider, and remembers the Call Stack height.
    private func layoutChangedByUser() {
        guard !applying else { return }
        if bottomItem.isCollapsed && (model.shellVisible || model.testsVisible) {
            // The whole bottom row was dragged shut.
            if model.testsVisible { model.testsVisible = false }
            if model.shellVisible && model.editorVisible { model.shellVisible = false }
            return
        }
        let pairs: [(NSSplitViewItem, ReferenceWritableKeyPath<AppModel, Bool>)] = [
            (navigatorItem, \.navigatorVisible), (editorItem, \.editorVisible), (shellItem, \.shellVisible),
            (testsItem, \.testsVisible),
            (inspectorItem, \.inspectorVisible),
            (callStackItem, \.callStackVisible), (variablesItem, \.variablesVisible), (watchesItem, \.watchesVisible),
        ]
        for (item, key) in pairs where model[keyPath: key] == item.isCollapsed {
            model[keyPath: key] = !item.isCollapsed
        }
        if model.isDebugging, !callStackItem.isCollapsed {
            let h = callStackItem.viewController.view.frame.height
            if h >= 70 { UserDefaults.standard.set(Double(h), forKey: callStackHeightKey) }
        }
    }
}
