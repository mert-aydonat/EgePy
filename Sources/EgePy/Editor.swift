import AppKit
import WebKit

/// Monaco running in a WKWebView, served from the app bundle through a custom
/// URL scheme (no network, no file:// quirks).
final class EditorController: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let scheme = "egepy"

    let webView: EditorWebView
    private(set) var isReady = false
    private var whenReady: [() -> Void] = []
    private var fontSize: CGFloat

    /// (document id, dirty)
    var onDirtyChange: ((String, Bool) -> Void)?
    var onCursorChange: ((Int, Int) -> Void)?
    var onReady: (() -> Void)?
    /// (document id, lines, conditions by line)
    var onBreakpointsChange: ((String, [Int], [Int: String]) -> Void)?
    /// Right-click in the gutter / "Edit Breakpoint Condition…": (document id, line, condition, exists)
    var onEditCondition: ((String, Int, String, Bool) -> Void)?
    /// Editor context-menu commands ("runToCursor", "addWatch") with their message.
    var onCommand: ((String, [String: Any]) -> Void)?
    /// Go to definition landed in another file: (path, line).
    var onOpenLocation: ((String, Int) -> Void)?
    var onIndentChange: ((Bool, Int) -> Void)?
    /// (request id, method, params) from Monaco's language providers.
    var onLanguageRequest: ((Int, String, [String: Any]) -> Void)?

    init(webRoot: URL, fontSize: CGFloat) {
        self.fontSize = fontSize
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(BundleSchemeHandler(root: webRoot), forURLScheme: Self.scheme)
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let controller = WKUserContentController()
        config.userContentController = controller
        webView = EditorWebView(frame: .zero, configuration: config)
        super.init()

        controller.add(WeakScriptHandler(self), name: "bridge")
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsMagnification = false
        if #available(macOS 13.3, *) { webView.isInspectable = true }
        webView.onAppearanceChange = { [weak self] in self?.applyTheme() }
        webView.load(URLRequest(url: URL(string: "\(Self.scheme)://app/index.html")!))
    }

    // MARK: - JS bridge

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            isReady = true
            applyTheme()
            setFontSize(fontSize)
            let queued = whenReady
            whenReady = []
            queued.forEach { $0() }
            onReady?()
        case "dirty":
            if let id = body["id"] as? String { onDirtyChange?(id, (body["dirty"] as? Bool) ?? false) }
        case "openLocation":
            if let path = body["path"] as? String { onOpenLocation?(path, (body["line"] as? Int) ?? 1) }
        case "lsp":
            if let id = body["id"] as? Int, let method = body["method"] as? String {
                onLanguageRequest?(id, method, body["params"] as? [String: Any] ?? [:])
            }
        case "indent":
            onIndentChange?((body["spaces"] as? Bool) ?? true, (body["size"] as? Int) ?? 4)
        case "breakpoints":
            if let id = body["id"] as? String {
                onBreakpointsChange?(id, (body["lines"] as? [Int]) ?? [], Self.conditions(body["conditions"]))
            }
        case "editCondition":
            if let id = body["id"] as? String {
                onEditCondition?(id, (body["line"] as? Int) ?? 1, body["cond"] as? String ?? "", (body["exists"] as? Bool) ?? false)
            }
        case "command":
            if let name = body["name"] as? String { onCommand?(name, body) }
        case "cursor":
            onCursorChange?((body["line"] as? Int) ?? 1, (body["col"] as? Int) ?? 1)
        case "log":
            NSLog("[editor] %@", String(describing: body["message"] ?? ""))
        default:
            break
        }
    }

    /// {"12": "i == 5"} -> [12: "i == 5"]
    static func conditions(_ value: Any?) -> [Int: String] {
        var out: [Int: String] = [:]
        for (k, v) in value as? [String: Any] ?? [:] {
            if let line = Int(k), let cond = v as? String, !cond.isEmpty { out[line] = cond }
        }
        return out
    }

    static func jsConditions(_ conditions: [Int: String]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: conditions.map { (String($0.key), $0.value) })
    }

    /// How often each bridge call was made (self-test diagnosis).
    private(set) var callCounts: [String: Int] = [:]

    private func call(_ js: String, _ args: [String: Any] = [:]) {
        callCounts[js, default: 0] += 1
        let run: () -> Void = { [weak self] in
            self?.webView.callAsyncJavaScript(js, arguments: args, in: nil, in: .page) { result in
                if case .failure(let error) = result { NSLog("[editor] JS error: %@", error.localizedDescription) }
            }
        }
        if isReady { run() } else { whenReady.append(run) }
    }

    // MARK: Documents (one Monaco model per tab)

    func openDocument(id: String, text: String, path: String?, breakpoints: [Int], conditions: [Int: String] = [:],
                      readOnly: Bool, dirty: Bool) {
        call("editorAPI.openDoc(id, text, path, bps, ro, dirty, conds)",
             ["id": id, "text": text, "path": path ?? NSNull(), "bps": breakpoints, "ro": readOnly, "dirty": dirty,
              "conds": Self.jsConditions(conditions)])
    }
    func activate(id: String) { call("editorAPI.activate(id)", ["id": id]) }
    func closeDocument(id: String) { call("editorAPI.closeDoc(id)", ["id": id]) }
    func setText(id: String, _ text: String) { call("editorAPI.setText(id, text)", ["id": id, "text": text]) }
    /// The file changed on disk: the tab shows `text` as saved (one undoable
    /// edit, so ⌘Z brings back what was shown). With `onlyIfClean`, nothing
    /// changes when the tab has unsaved edits (typed just now): false then.
    func reloadText(id: String, _ text: String, onlyIfClean: Bool) async -> Bool {
        guard isReady else { return false }
        callCounts["editorAPI.reloadText", default: 0] += 1
        let value = try? await webView.callAsyncJavaScript("return editorAPI.reloadText(id, text, clean)",
                                                           arguments: ["id": id, "text": text, "clean": onlyIfClean],
                                                           in: nil, contentWorld: .page)
        return value as? Bool ?? false
    }
    func setPath(id: String, path: String) { call("editorAPI.setPath(id, path)", ["id": id, "path": path]) }

    /// Text of a document and the model version it corresponds to (for markSaved).
    func snapshot(id: String) async -> (text: String, version: Int)? {
        guard isReady else { return nil }
        do {
            let value = try await webView.callAsyncJavaScript("return editorAPI.snapshot(id)", arguments: ["id": id], in: nil, contentWorld: .page)
            guard let dict = value as? [String: Any], let text = dict["text"] as? String else { return nil }
            return (text, (dict["version"] as? Int) ?? 0)
        } catch {
            NSLog("[editor] snapshot failed: %@", error.localizedDescription)
            return nil
        }
    }

    func markSaved(id: String, version: Int) { call("editorAPI.markSaved(id, v)", ["id": id, "v": version]) }

    /// Scrolls to a line, puts the caret there and briefly highlights it.
    func reveal(line: Int) { call("editorAPI.revealLine(line); editorAPI.flashLine(line)", ["line": line]) }

    /// Answers a language request made by Monaco (nil -> null).
    func respondToLanguageRequest(_ id: Int, result: Any?) {
        call("editorAPI.lspResponse(id, result)", ["id": id, "result": result ?? NSNull()])
    }

    // MARK: Debugging

    enum LineKind: String { case current, frame, exception }

    func setBreakpoints(id: String, _ lines: [Int], conditions: [Int: String] = [:]) {
        call("editorAPI.setBreakpoints(id, lines, conds)", ["id": id, "lines": lines, "conds": Self.jsConditions(conditions)])
    }
    /// Adds the breakpoint if missing; an empty condition makes it unconditional.
    func setBreakpointCondition(id: String, line: Int, _ condition: String) {
        call("editorAPI.setBreakpointCondition(id, line, cond)", ["id": id, "line": line, "cond": condition])
    }
    func removeBreakpoint(id: String, line: Int) {
        call("editorAPI.removeBreakpoint(id, line)", ["id": id, "line": line])
    }
    /// The selected text, or the word at the caret (for "Add to Watches").
    func selectionOrWord() async -> String {
        guard isReady else { return "" }
        let value = try? await webView.callAsyncJavaScript("return editorAPI.selectionOrWord()", arguments: [:],
                                                           in: nil, contentWorld: .page)
        return value as? String ?? ""
    }
    func toggleBreakpointAtCursor() { call("editorAPI.toggleBreakpointAtCursor()") }
    func clearBreakpoints() { call("editorAPI.clearBreakpoints()") }
    func setReadOnly(_ readOnly: Bool) { call("editorAPI.setReadOnly(ro)", ["ro": readOnly]) }

    /// Highlights a line in a document (nil document clears it everywhere).
    func setExecutionLine(id: String?, _ line: Int?, kind: LineKind = .current) {
        call("editorAPI.setExecutionLine(id, line, kind)",
             ["id": id ?? NSNull(), "line": line ?? 0, "kind": kind.rawValue])
    }
    func focus() { call("editorAPI.focus()") }
    /// Learning / Pro mode switches: completion, hover, signature, definition, lint, autoClose.
    func setAssistance(_ switches: [String: Bool]) { call("editorAPI.setAssistance(a)", ["a": switches]) }
    /// Debug by Expressions / error boxes: {box: {range, kind}, values: [{range, value}]}; nil id clears.
    func setExpressionMarks(id: String?, _ marks: [String: Any]) {
        call("editorAPI.setExpressionMarks(id, marks)", ["id": id ?? NSNull(), "marks": marks])
    }
    /// Runs a Monaco action (e.g. "egepy.editCondition").
    func trigger(_ action: String) { call("editorAPI.trigger(a)", ["a": action]) }
    func undo() { call("editorAPI.trigger('undo')") }
    func redo() { call("editorAPI.trigger('redo')") }

    func setFontSize(_ size: CGFloat) {
        fontSize = size
        call("editorAPI.setFontSize(s)", ["s": Double(size)])
    }

    func applyTheme() {
        let dark = webView.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        call("editorAPI.setTheme(dark)", ["dark": dark])
    }

    // MARK: - Navigation: never leave the bundled page

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = action.request.url, url.scheme == Self.scheme {
            decisionHandler(.allow)
        } else {
            if let url = action.request.url, ["http", "https"].contains(url.scheme ?? "") {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(.cancel)
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // Should not happen; reload so the user is not left with a blank pane.
        isReady = false
        webView.reload()
    }
}

final class EditorWebView: WKWebView {
    var onAppearanceChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }

    // Edit menu Undo/Redo clicks go to Monaco's own undo stack.
    @objc func undo(_ sender: Any?) {
        evaluateJavaScript("editorAPI.trigger('undo')")
    }

    @objc func redo(_ sender: Any?) {
        evaluateJavaScript("editorAPI.trigger('redo')")
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(undo(_:)) || item.action == #selector(redo(_:)) { return true }
        return super.validateUserInterfaceItem(item)
    }
}

/// Breaks the WKUserContentController -> handler retain cycle.
private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(c, didReceive: message)
    }
}

/// Serves files under `root` for egepy://app/<path>.
private final class BundleSchemeHandler: NSObject, WKURLSchemeHandler {
    let root: URL

    init(root: URL) { self.root = root.standardizedFileURL }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        var path = url.path
        if path.isEmpty || path == "/" { path = "/index.html" }
        let file = root.appendingPathComponent(String(path.dropFirst())).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/"), let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let headers = [
            "Content-Type": Self.mimeType(for: file.pathExtension),
            "Content-Length": String(data.count),
            "Cache-Control": "no-cache",
        ]
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    private static func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json"
        case "svg": return "image/svg+xml"
        case "ttf": return "font/ttf"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        default: return "application/octet-stream"
        }
    }
}
