import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSToolbarDelegate,
                         NSMenuItemValidation, NSToolbarItemValidation, NSMenuDelegate {
    private var window: NSWindow!
    private var model: AppModel!
    private var pendingOpen: [URL] = []
    private let settingsWindow = SettingsWindowController()
    private(set) var packagesWindow: PackagesWindowController!
    private var layout: LayoutController!
    private var bag: Set<AnyCancellable> = []
    private var keyMonitor: Any?
    private var assistObserver: AnyCancellable?

    private enum Appearance: String { case system, light, dark }
    private var appearance: Appearance {
        get { Appearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "appearance")
            applyAppearance()
        }
    }

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        LegacyMigration.run()
        AppSettings.registerDefaults()
        applyAppearance()
        model = AppModel()
        packagesWindow = PackagesWindowController(manager: model.packages)
        model.onShowPackages = { [weak self] name in
            self?.packagesWindow.show()
            self?.packagesWindow.ui.query = name
            self?.packagesWindow.ui.selection = nil
        }
        NSApp.mainMenu = buildMainMenu()

        layout = LayoutController(model: model)
        model.layout = layout
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        window.contentViewController = layout.rootViewController
        window.delegate = self
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("MainWindow")
        if !window.setFrameUsingName("MainWindow") {
            window.setContentSize(NSSize(width: 1100, height: 760))
            window.center()
        }

        // v5: mode button (Stage 6); a new id so the default set applies.
        let toolbar = NSToolbar(identifier: "MainToolbar.v5")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        toolbar.centeredItemIdentifiers = [ToolbarID.status]
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        syncDebugToolbarItems()
        model.$isDebugging.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.syncDebugToolbarItems() }
        }.store(in: &bag)

        model.window = window
        model.onDocumentChange = { [weak self] in self?.updateTitle() }
        model.onStateChange = { [weak self] in self?.window.toolbar?.validateVisibleItems() }
        updateTitle()

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        layout.applyInitialSizesIfNeeded()
        // ⌃Tab / ⌃⇧Tab switch tabs from anywhere. AppKit treats Tab as focus
        // navigation and WebKit swallows it, so menu key equivalents alone
        // never see it while the editor has focus.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            // ⌃⌘M: mode switch, wherever the focus is.
            if event.keyCode == 46, flags == [.control, .command], let self, event.window === self.window {
                AssistSettings.shared.toggleMode()
                return nil
            }
            // ⌃⌘R: Run in Terminal, wherever the focus is.
            if event.keyCode == 15, flags == [.control, .command], let self, event.window === self.window {
                self.model.runInTerminal()
                return nil
            }
            // ⌘U: Monaco binds it ("cursor undo") and would swallow it while
            // the editor has focus; Run Tests comes first, as in Xcode.
            if event.keyCode == 32, flags == .command, let self, event.window === self.window {
                if !(self.model.labTests?.isRunning ?? false) { self.model.runTests() }
                return nil
            }
            guard event.keyCode == 48, flags.contains(.control), !flags.contains(.command),
                  let self, event.window === self.window else { return event }
            self.model.selectTab(offset: flags.contains(.shift) ? -1 : 1)
            return nil
        }

        // The mode button's icon follows the mode at once.
        assistObserver = AssistSettings.shared.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.window?.toolbar?.validateVisibleItems() }
        }

        model.launch()
        pendingOpen.forEach { model.open($0) }
        pendingOpen = []
        SelfTest.startIfRequested(model: model)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if let model { model.open(url) } else { pendingOpen = [url] }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.hasUnsavedChanges else { return .terminateNow }
        Task { @MainActor in
            let ok = await model.confirmQuit()
            NSApp.reply(toApplicationShouldTerminate: ok)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.shutdown()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Single-window app: closing the window quits (with the save prompt).
        NSApp.terminate(nil)
        return false
    }

    private func updateTitle() {
        guard let window else { return }
        window.title = model.displayName
        window.subtitle = model.fileURL.map { ($0.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath } ?? ""
        window.representedURL = model.fileURL
        window.isDocumentEdited = model.isDirty
    }

    private func applyAppearance() {
        switch appearance {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    // MARK: - Actions

    @objc func newDocument(_ sender: Any?) { model.newTab() }
    @objc func newTab(_ sender: Any?) { model.newTab() }
    @objc func openDocument(_ sender: Any?) { model.openWithPanel() }
    @objc func openFolder(_ sender: Any?) { model.openFolderWithPanel() }
    @objc func saveDocument(_ sender: Any?) { model.save() }
    @objc func saveDocumentAs(_ sender: Any?) { model.saveAs() }
    @objc func saveAllDocuments(_ sender: Any?) { model.saveAll() }
    @objc func closeTab(_ sender: Any?) { model.closeActiveTab() }
    @objc func closeWindow(_ sender: Any?) { window.performClose(sender) }
    @objc func nextTab(_ sender: Any?) { model.selectTab(offset: 1) }
    @objc func previousTab(_ sender: Any?) { model.selectTab(offset: -1) }
    @objc func toggleNavigator(_ sender: Any?) { model.navigatorVisible.toggle() }
    @objc func openRecent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            model.openFolder(url)
        } else {
            model.open(url)
        }
    }
    @objc func clearRecents(_ sender: Any?) { Session.clearRecents() }

    /// File > Open Recent is rebuilt each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.title == "Open Recent" else { return }
        menu.removeAllItems()
        let files = NSDocumentController.shared.recentDocumentURLs
        let folders = Session.recentFolders
        for url in files {
            let i = menu.addItem(withTitle: url.lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
            i.representedObject = url
            i.toolTip = url.path
            i.image = NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil)
        }
        if !files.isEmpty && !folders.isEmpty { menu.addItem(.separator()) }
        for url in folders {
            let i = menu.addItem(withTitle: url.lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
            i.representedObject = url
            i.toolTip = url.path
            i.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        }
        if files.isEmpty && folders.isEmpty {
            menu.addItem(withTitle: "No Recent Items", action: nil, keyEquivalent: "").isEnabled = false
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Clear Menu", action: #selector(clearRecents(_:)), keyEquivalent: "")
    }
    @objc func runScript(_ sender: Any?) { model.run() }
    @objc func runInTerminal(_ sender: Any?) { model.runInTerminal() }
    @objc func debugScript(_ sender: Any?) { model.debugRun() }
    @objc func debugByExpressions(_ sender: Any?) { model.debugByExpressions() }
    @objc func runTests(_ sender: Any?) { model.runTests() }
    @objc func toggleMode(_ sender: Any?) { AssistSettings.shared.toggleMode() }
    @objc func saveLastRunAsTest(_ sender: Any?) { model.saveLastRunAsTest() }
    @objc func toggleTests(_ sender: Any?) { model.testsVisible.toggle() }
    @objc func continueOrPause(_ sender: Any?) { model.continueOrPause() }
    @objc func stepOver(_ sender: Any?) { model.debugCommand(.stepOver) }
    @objc func stepInto(_ sender: Any?) { model.debugCommand(.stepInto) }
    @objc func stepOut(_ sender: Any?) { model.debugCommand(.stepOut) }
    @objc func toggleBreakpoint(_ sender: Any?) { model.toggleBreakpointAtCursor() }
    @objc func editBreakpointCondition(_ sender: Any?) { model.editConditionAtCursor() }
    @objc func runToCursor(_ sender: Any?) { model.runToCursor() }
    @objc func addWatch(_ sender: Any?) {
        Task { @MainActor in self.model.addWatch(await self.model.editor.selectionOrWord()) }
    }
    @objc func removeAllWatches(_ sender: Any?) { model.removeAllWatches() }
    @objc func toggleWatches(_ sender: Any?) {
        if !model.inspectorVisible { model.inspectorVisible = true; model.watchesVisible = true; return }
        model.watchesVisible.toggle()
    }
    @objc func removeAllBreakpoints(_ sender: Any?) { model.clearBreakpoints() }
    @objc func toggleInspector(_ sender: Any?) { model.inspectorVisible.toggle() }
    @objc func toggleShell(_ sender: Any?) { model.shellVisible.toggle() }
    @objc func toggleEditor(_ sender: Any?) { model.editorVisible.toggle() }
    @objc func toggleCallStack(_ sender: Any?) {
        if !model.inspectorVisible { model.inspectorVisible = true; model.callStackVisible = true; return }
        model.callStackVisible.toggle()
    }
    @objc func toggleVariables(_ sender: Any?) {
        if !model.inspectorVisible { model.inspectorVisible = true; model.variablesVisible = true; return }
        model.variablesVisible.toggle()
    }
    @objc func stopScript(_ sender: Any?) { model.stop() }
    @objc func interruptScript(_ sender: Any?) { model.shell.userInterrupt() }
    @objc func clearShell(_ sender: Any?) { model.clearShell() }
    @objc func copyShellOutput(_ sender: Any?) { model.copyShellOutput() }
    @objc func showSettings(_ sender: Any?) { settingsWindow.show() }
    @objc func showPackages(_ sender: Any?) { packagesWindow.show() }
    @objc func biggerFont(_ sender: Any?) { model.adjustFontSize(1) }
    @objc func smallerFont(_ sender: Any?) { model.adjustFontSize(-1) }
    @objc func resetFont(_ sender: Any?) { model.adjustFontSize(nil) }
    @objc func focusEditor(_ sender: Any?) {
        window.makeFirstResponder(model.editor.webView)
        model.editor.focus()
    }
    @objc func focusShell(_ sender: Any?) {
        window.makeFirstResponder(model.shell.textView)
        model.shell.scrollToBottom()
    }
    @objc func setAppearanceSystem(_ sender: Any?) { appearance = .system }
    @objc func setAppearanceLight(_ sender: Any?) { appearance = .light }
    @objc func setAppearanceDark(_ sender: Any?) { appearance = .dark }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(setAppearanceSystem(_:)): item.state = appearance == .system ? .on : .off
        case #selector(setAppearanceLight(_:)): item.state = appearance == .light ? .on : .off
        case #selector(setAppearanceDark(_:)): item.state = appearance == .dark ? .on : .off
        case #selector(stopScript(_:)): item.title = model.state.isBusy ? "Stop" : "Restart Backend"
        case #selector(interruptScript(_:)): return model.state.isBusy && model.state != .paused
        case #selector(continueOrPause(_:)):
            item.title = model.state == .paused || !model.isDebugging ? "Continue" : "Pause"
            return model.isDebugging
        case #selector(stepInto(_:)):
            item.title = model.isExpressionDebugging ? "Step Into (Next Expression)" : "Step Into"
            return model.state == .paused
        case #selector(stepOver(_:)), #selector(stepOut(_:)):
            return model.state == .paused
        case #selector(runToCursor(_:)):
            return model.state == .paused || !model.state.isBusy
        case #selector(removeAllWatches(_:)):
            return !model.watchExpressions.isEmpty
        case #selector(debugByExpressions(_:)):
            item.isHidden = !model.showsDebugByExpressions
            return model.showsDebugByExpressions && !model.state.isBusy
        case #selector(toggleMode(_:)):
            item.title = AssistSettings.shared.mode == .learning ? "Switch to Pro Mode" : "Switch to Learning Mode"
        case #selector(toggleTests(_:)):
            item.title = model.testsVisible ? "Hide Tests" : "Show Tests"
        case #selector(runTests(_:)):
            return !(model.labTests?.isRunning ?? false)
        case #selector(toggleWatches(_:)):
            item.title = model.inspectorVisible && model.watchesVisible ? "Hide Watches" : "Show Watches"
        case #selector(toggleInspector(_:)):
            item.title = model.inspectorVisible ? "Hide Inspector" : "Show Inspector"
        case #selector(toggleNavigator(_:)):
            item.title = model.navigatorVisible ? "Hide Files" : "Show Files"
        case #selector(nextTab(_:)), #selector(previousTab(_:)):
            return model.documents.count > 1
        case #selector(saveDocument(_:)):
            return !(model.active?.isReadOnly ?? true)
        case #selector(toggleShell(_:)):
            item.title = model.shellVisible ? "Hide Shell" : "Show Shell"
        case #selector(toggleEditor(_:)):
            item.title = model.editorVisible ? "Hide Editor" : "Show Editor"
        case #selector(toggleCallStack(_:)):
            item.title = model.inspectorVisible && model.callStackVisible ? "Hide Call Stack" : "Show Call Stack"
        case #selector(toggleVariables(_:)):
            item.title = model.inspectorVisible && model.variablesVisible ? "Hide Variables" : "Show Variables"
        default: break
        }
        return true
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.action {
        case #selector(stopScript(_:)):
            let enabled = model.state.isBusy
            item.image = NSImage(systemSymbolName: "stop.fill", accessibilityDescription: "Stop")?
                .withSymbolConfiguration(.init(paletteColors: [enabled ? .systemRed : .secondaryLabelColor]))
            return enabled
        case #selector(continueOrPause(_:)), #selector(stepOver(_:)), #selector(stepInto(_:)), #selector(stepOut(_:)):
            return model.state == .paused
        case #selector(toggleMode(_:)):
            let mode = AssistSettings.shared.mode
            item.image = NSImage(systemSymbolName: mode.symbol, accessibilityDescription: mode.title)
            item.label = mode.title
            item.toolTip = mode == .learning ? "Learning mode – click for Pro mode (⌃⌘M)"
                : mode == .pro ? "Pro mode – click for Learning mode (⌃⌘M)" : "Custom assistance – click for Learning mode (⌃⌘M)"
            return true
        default: return true
        }
    }

    // MARK: - Toolbar

    private enum ToolbarID {
        static let new = NSToolbarItem.Identifier("new")
        static let open = NSToolbarItem.Identifier("open")
        static let save = NSToolbarItem.Identifier("save")
        static let run = NSToolbarItem.Identifier("run")
        static let runTests = NSToolbarItem.Identifier("runTests")
        static let mode = NSToolbarItem.Identifier("assistMode")
        static let stop = NSToolbarItem.Identifier("stop")
        static let debug = NSToolbarItem.Identifier("debug")
        static let resume = NSToolbarItem.Identifier("continue")
        static let stepOver = NSToolbarItem.Identifier("stepOver")
        static let stepInto = NSToolbarItem.Identifier("stepInto")
        static let stepOut = NSToolbarItem.Identifier("stepOut")
        static let inspector = NSToolbarItem.Identifier("inspector")
        static let shell = NSToolbarItem.Identifier("shellToggle")
        static let status = NSToolbarItem.Identifier("status")
        static let navigator = NSToolbarItem.Identifier("navigatorToggle")
        static let runInTerminal = NSToolbarItem.Identifier("runInTerminal")
        static let debugControls = [resume, stepOver, stepInto, stepOut]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [ToolbarID.navigator, ToolbarID.new, ToolbarID.open, ToolbarID.save, .space,
         ToolbarID.run, ToolbarID.runTests, ToolbarID.debug, ToolbarID.stop, .flexibleSpace,
         ToolbarID.status, .flexibleSpace, ToolbarID.mode, ToolbarID.shell, ToolbarID.inspector]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + ToolbarID.debugControls + [ToolbarID.runInTerminal, .space, .flexibleSpace]
    }

    /// Step controls live in the toolbar only while a debug session runs.
    private func syncDebugToolbarItems() {
        guard let toolbar = window?.toolbar else { return }
        let present = toolbar.items.enumerated().filter { ToolbarID.debugControls.contains($0.element.itemIdentifier) }
        if model.isDebugging {
            guard present.isEmpty else { return }
            let anchor = toolbar.items.firstIndex { $0.itemIdentifier == ToolbarID.stop }
                ?? toolbar.items.firstIndex { $0.itemIdentifier == ToolbarID.debug } ?? 0
            for (offset, id) in ToolbarID.debugControls.enumerated() {
                toolbar.insertItem(withItemIdentifier: id, at: min(anchor + 1 + offset, toolbar.items.count))
            }
        } else {
            for (index, _) in present.reversed() { toolbar.removeItem(at: index) }
        }
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        func make(_ label: String, _ symbol: String, _ action: Selector, _ tip: String) -> NSToolbarItem {
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = label
            item.paletteLabel = label
            item.toolTip = tip
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            item.target = self
            item.action = action
            item.isBordered = true
            item.autovalidates = true
            return item
        }
        switch id {
        case ToolbarID.new: return make("New", "doc.badge.plus", #selector(newTab(_:)), "New Tab (⌘T)")
        case ToolbarID.navigator:
            return make("Files", "sidebar.left", #selector(toggleNavigator(_:)), "Show/Hide Files (⌃⌘S)")
        case ToolbarID.open: return make("Open", "folder", #selector(openDocument(_:)), "Open… (⌘O)")
        case ToolbarID.save: return make("Save", "square.and.arrow.down", #selector(saveDocument(_:)), "Save (⌘S)")
        case ToolbarID.run:
            let item = make("Run", "play.fill", #selector(runScript(_:)), "Run current script (⌘R / F5)")
            item.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Run")?
                .withSymbolConfiguration(.init(paletteColors: [.systemGreen]))
            return item
        case ToolbarID.mode:
            return make("Mode", AssistSettings.shared.mode.symbol, #selector(toggleMode(_:)),
                        "Learning / Pro mode (⌃⌘M)")
        case ToolbarID.runInTerminal:
            return make("Terminal", "terminal", #selector(runInTerminal(_:)), "Run in Terminal with EgePy's Python (⌃⌘R)")
        case ToolbarID.runTests:
            return make("Run Tests", "checkmark.diamond", #selector(runTests(_:)), "Run the file's tests (⌘U)")
        case ToolbarID.stop:
            let item = make("Stop", "stop.fill", #selector(stopScript(_:)), "Stop (⌘.)")
            item.image = NSImage(systemSymbolName: "stop.fill", accessibilityDescription: "Stop")?
                .withSymbolConfiguration(.init(paletteColors: [.systemRed]))
            return item
        case ToolbarID.debug:
            return make("Debug", "ladybug", #selector(debugScript(_:)), "Debug current script (⇧⌘R)")
        case ToolbarID.shell:
            return make("Shell", "rectangle.bottomthird.inset.filled", #selector(toggleShell(_:)), "Show/Hide Shell (⇧⌘Y)")
        case ToolbarID.status:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Activity"
            item.paletteLabel = "Activity"
            let host = NSHostingView(rootView: StatusPill(model: model, debug: model.debug))
            host.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                host.widthAnchor.constraint(equalToConstant: 330),
                host.heightAnchor.constraint(equalToConstant: 28),
            ])
            item.view = host
            item.visibilityPriority = .high
            return item
        case ToolbarID.resume:
            return make("Continue", "play.circle", #selector(continueOrPause(_:)), "Continue (⌃⌘Y)")
        case ToolbarID.stepOver:
            return make("Step Over", "arrow.uturn.forward", #selector(stepOver(_:)), "Step Over (F6)")
        case ToolbarID.stepInto:
            return make("Step Into", "arrow.down.to.line", #selector(stepInto(_:)), "Step Into (F7)")
        case ToolbarID.stepOut:
            return make("Step Out", "arrow.up.to.line", #selector(stepOut(_:)), "Step Out (F8)")
        case ToolbarID.inspector:
            return make("Inspector", "sidebar.right", #selector(toggleInspector(_:)), "Show/Hide Call Stack & Variables (⌥⌘0)")
        default: return nil
        }
    }

    // MARK: - Menu

    private func buildMainMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            items.forEach { menu.addItem($0) }
            item.submenu = menu
            main.addItem(item)
        }
        func item(_ title: String, _ action: Selector?, _ key: String = "",
                  _ mods: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            return i
        }
        let appName = "EgePy"

        submenu(appName, [
            item("About \(appName)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Settings…", #selector(showSettings(_:)), ","),
            .separator(),
            item("Hide \(appName)", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit \(appName)", #selector(NSApplication.terminate(_:)), "q"),
        ])

        let recentItem = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: "Open Recent")
        recentMenu.delegate = self
        recentItem.submenu = recentMenu
        submenu("File", [
            item("New Tab", #selector(newTab(_:)), "t"),
            item("New File", #selector(newDocument(_:)), "n"),
            .separator(),
            item("Open…", #selector(openDocument(_:)), "o"),
            item("Open Folder…", #selector(openFolder(_:)), "o", [.command, .shift]),
            recentItem,
            .separator(),
            item("Save", #selector(saveDocument(_:)), "s"),
            item("Save As…", #selector(saveDocumentAs(_:)), "s", [.command, .shift]),
            item("Save All", #selector(saveAllDocuments(_:)), "s", [.command, .option]),
            .separator(),
            item("Close Tab", #selector(closeTab(_:)), "w"),
            item("Close Window", #selector(closeWindow(_:)), "w", [.command, .shift]),
        ])

        submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])

        let appearanceItem = NSMenuItem(title: "Appearance", action: nil, keyEquivalent: "")
        let appearanceMenu = NSMenu(title: "Appearance")
        appearanceMenu.addItem(item("System", #selector(setAppearanceSystem(_:))))
        appearanceMenu.addItem(item("Light", #selector(setAppearanceLight(_:))))
        appearanceMenu.addItem(item("Dark", #selector(setAppearanceDark(_:))))
        appearanceItem.submenu = appearanceMenu

        let biggerAlt = item("Bigger", #selector(biggerFont(_:)), "=")
        biggerAlt.isHidden = true
        biggerAlt.allowsKeyEquivalentWhenHidden = true
        submenu("View", [
            appearanceItem,
            .separator(),
            item("Bigger", #selector(biggerFont(_:)), "+"),
            biggerAlt,
            item("Smaller", #selector(smallerFont(_:)), "-"),
            item("Actual Size", #selector(resetFont(_:)), "0"),
            .separator(),
            item("Focus Editor", #selector(focusEditor(_:)), "1"),
            item("Focus Shell", #selector(focusShell(_:)), "2"),
            item("Clear Shell", #selector(clearShell(_:)), "k"),
            item("Copy All Shell Output", #selector(copyShellOutput(_:)), "c", [.command, .option]),
            .separator(),
            item("Hide Files", #selector(toggleNavigator(_:)), "s", [.control, .command]),
            item("Hide Editor", #selector(toggleEditor(_:)), "e", [.command, .option]),
            item("Hide Shell", #selector(toggleShell(_:)), "y", [.command, .shift]),
            item("Hide Inspector", #selector(toggleInspector(_:)), "0", [.command, .option]),
            item("Hide Call Stack", #selector(toggleCallStack(_:)), "1", [.command, .option]),
            item("Hide Variables", #selector(toggleVariables(_:)), "2", [.command, .option]),
            item("Hide Watches", #selector(toggleWatches(_:)), "3", [.command, .option]),
            item("Show Tests", #selector(toggleTests(_:)), "4", [.command, .option]),
            .separator(),
            item("Switch to Pro Mode", #selector(toggleMode(_:)), "m", [.control, .command]),
        ])

        let f5 = item("Run (F5)", #selector(runScript(_:)), String(UnicodeScalar(NSF5FunctionKey)!), [])
        f5.isHidden = true
        f5.allowsKeyEquivalentWhenHidden = true
        let stopAlt = item("Stop (Ctrl+F2)", #selector(stopScript(_:)), String(UnicodeScalar(NSF2FunctionKey)!), [.control])
        stopAlt.isHidden = true
        stopAlt.allowsKeyEquivalentWhenHidden = true
        submenu("Run", [
            item("Run Current Script", #selector(runScript(_:)), "r"),
            f5,
            item("Stop", #selector(stopScript(_:)), "."),
            stopAlt,
            item("Interrupt (KeyboardInterrupt)", #selector(interruptScript(_:)), "c", [.control]),
            .separator(),
            item("Run in Terminal", #selector(runInTerminal(_:)), "r", [.control, .command]),
            .separator(),
            item("Run Tests", #selector(runTests(_:)), "u"),
            item("Save Last Run as Test…", #selector(saveLastRunAsTest(_:))),
        ])

        func fkey(_ key: Int) -> String { String(UnicodeScalar(key)!) }
        submenu("Debug", [
            item("Debug Current Script", #selector(debugScript(_:)), "r", [.command, .shift]),
            item("Debug by Expressions", #selector(debugByExpressions(_:)), "r", [.command, .shift, .option]),
            .separator(),
            item("Continue", #selector(continueOrPause(_:)), "y", [.control, .command]),
            item("Step Over", #selector(stepOver(_:)), fkey(NSF6FunctionKey), []),
            item("Step Into", #selector(stepInto(_:)), fkey(NSF7FunctionKey), []),
            item("Step Out", #selector(stepOut(_:)), fkey(NSF8FunctionKey), []),
            item("Run to Cursor", #selector(runToCursor(_:)), "r", [.command, .option]),
            .separator(),
            item("Toggle Breakpoint", #selector(toggleBreakpoint(_:)), "\\"),
            item("Edit Breakpoint Condition…", #selector(editBreakpointCondition(_:)), "\\", [.command, .option]),
            item("Remove All Breakpoints", #selector(removeAllBreakpoints(_:)), "\\", [.command, .shift]),
            .separator(),
            item("Add to Watches", #selector(addWatch(_:)), "e", [.command, .shift]),
            item("Remove All Watches", #selector(removeAllWatches(_:))),
        ])

        submenu("Tools", [
            item("Manage Packages…", #selector(showPackages(_:)), "p", [.command, .shift]),
        ])

        let windowItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        windowMenu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        windowMenu.addItem(.separator())
        windowMenu.addItem(item("Show Next Tab", #selector(nextTab(_:)), "\t", [.control]))
        windowMenu.addItem(item("Show Previous Tab", #selector(previousTab(_:)), "\t", [.control, .shift]))
        for (key, sel) in [("}", #selector(nextTab(_:))), ("{", #selector(previousTab(_:)))] {
            let alt = item(key == "}" ? "Next Tab" : "Previous Tab", sel, key, [.command, .shift])
            alt.isHidden = true
            alt.allowsKeyEquivalentWhenHidden = true
            windowMenu.addItem(alt)
        }
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu

        return main
    }
}
