import AppKit

/// The interactive Shell: program output plus an editable input region at the
/// end (REPL line or the answer to `input()`), Thonny style.
final class ShellController: NSObject, NSTextViewDelegate {
    enum InputMode { case none, repl, stdin }

    let scrollView: NSScrollView
    let textView: ShellTextView

    private(set) var mode: InputMode = .none
    /// Start of the prompt (">>> " or the `input()` prompt end).
    private var promptStart = 0
    /// Start of the user-editable region.
    private var inputStart = 0

    var onSubmit: ((String, InputMode) -> Void)?
    var onInterrupt: (() -> Void)?
    var onEOF: (() -> Void)?
    /// Traceback "File ..., line N" click (path, line).
    var onOpenLocation: ((String, Int) -> Void)?
    /// Explanation card action (action, argument), e.g. ("packages", "numpy").
    var onAction: ((String, String) -> Void)?
    /// Which files' traceback lines become links (the user's own files).
    var isLinkable: (String) -> Bool = { _ in false }

    /// Non-monospaced runs (explanation cards) keep their role across font size changes.
    static let fontRole = NSAttributedString.Key("EgePyFontRole")
    /// EgePy's own notes about a run ("Exit code 3"): shown, but not part of
    /// the program's output (left out of Copy All Shell Output).
    static let metaNote = NSAttributedString.Key("EgePyMetaNote")

    private var history: [String] = []
    private var historyIndex = 0
    private var historyDraft = ""
    private var batchDepth = 0
    private var wasAtBottom = true
    /// Older lines beyond this are dropped (Settings → Shell).
    var maxLines = AppSettings.shellMaxLines { didSet { if maxLines != oldValue { batch {} } } }
    /// Safety net for programs that print huge lines without newlines.
    private let maxCharacters = 4_000_000
    /// Number of "\n" in the storage, maintained by the mutation helpers below.
    private(set) var lineCount = 0

    private(set) var font: NSFont

    private var storage: NSTextStorage { textView.textStorage! }

    init(fontSize: CGFloat) {
        font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        scrollView = ShellTextView.scrollableTextView()
        textView = scrollView.documentView as! ShellTextView
        super.init()

        textView.shell = self
        textView.delegate = self
        textView.isRichText = false
        textView.allowsUndo = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.backgroundColor = .textBackgroundColor
        textView.drawsBackground = true
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.typingAttributes = attributes(for: .input)
        textView.linkTextAttributes = [.underlineStyle: NSUnderlineStyle.single.rawValue,
                                       .cursor: NSCursor.pointingHand]
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
    }

    // MARK: - Styling

    enum Style { case stdout, stderr, info, prompt, input }

    private func attributes(for style: Style) -> [NSAttributedString.Key: Any] {
        let color: NSColor
        var f = font
        switch style {
        case .stdout: color = .textColor
        case .stderr: color = .systemRed
        case .info: color = .secondaryLabelColor
        case .prompt:
            color = .systemBlue
            f = .monospacedSystemFont(ofSize: font.pointSize, weight: .semibold)
        case .input: color = NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.45, green: 0.85, blue: 0.55, alpha: 1)
                    : NSColor(srgbRed: 0.0, green: 0.45, blue: 0.15, alpha: 1)
            }
        }
        // An explicit (plain) paragraph style: text after an explanation card
        // must never inherit the card's text block.
        return [.font: f, .foregroundColor: color, .paragraphStyle: NSParagraphStyle.default]
    }

    private func style(for kind: StreamKind) -> Style {
        switch kind {
        case .stdout: return .stdout
        case .stderr: return .stderr
        case .info: return .info
        }
    }

    func setFontSize(_ size: CGFloat) {
        font = .monospacedSystemFont(ofSize: size, weight: .regular)
        let bold = NSFont.monospacedSystemFont(ofSize: size, weight: .semibold)
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let role = storage.attribute(Self.fontRole, at: range.location, effectiveRange: nil) as? String {
                storage.addAttribute(.font, value: cardFont(role), range: range)
                return
            }
            let isBold = (value as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) ?? false
            storage.addAttribute(.font, value: isBold ? bold : font, range: range)
        }
        storage.endEditing()
        textView.typingAttributes = attributes(for: .input)
    }

    // MARK: - Batching / scrolling

    /// Groups many appends into one layout pass and keeps the view pinned to
    /// the bottom if it was at the bottom before.
    /// Caret/scroll changes requested inside a batch are applied after
    /// endEditing: touching layout while the storage is editing crashes AppKit.
    func batch(_ body: () -> Void) {
        if batchDepth == 0 {
            wasAtBottom = isAtBottom()
            storage.beginEditing()
        }
        batchDepth += 1
        body()
        batchDepth -= 1
        if batchDepth == 0 {
            trimIfNeeded()
            storage.endEditing()
            if pendingCaretToEnd || (mode != .none && textView.selectedRange().location < inputStart) {
                textView.setSelectedRange(NSRange(location: storage.length, length: 0))
            }
            pendingCaretToEnd = false
            if wasAtBottom || pendingScroll { textView.scrollRangeToVisible(NSRange(location: storage.length, length: 0)) }
            pendingScroll = false
        }
    }

    private var pendingCaretToEnd = false
    private var pendingScroll = false

    func moveCaretToEnd() {
        if batchDepth > 0 { pendingCaretToEnd = true; return }
        textView.setSelectedRange(NSRange(location: storage.length, length: 0))
    }

    private func isAtBottom() -> Bool {
        let visible = scrollView.contentView.bounds
        return visible.maxY >= textView.frame.height - 30
    }

    func scrollToBottom() {
        if batchDepth > 0 { pendingScroll = true; return }
        textView.scrollRangeToVisible(NSRange(location: storage.length, length: 0))
    }

    /// Drops the oldest lines once the Shell holds noticeably more than
    /// `maxLines` (the slack keeps this from running on every frame).
    private func trimIfNeeded() {
        let slack = max(200, maxLines / 20)
        let ns = storage.string as NSString
        var cut = 0
        if lineCount > maxLines + slack {
            var remaining = lineCount - maxLines
            var searchFrom = 0
            while remaining > 0 {
                let r = ns.range(of: "\n", options: .literal,
                                 range: NSRange(location: searchFrom, length: ns.length - searchFrom))
                if r.location == NSNotFound { break }
                searchFrom = r.location + 1
                remaining -= 1
            }
            cut = searchFrom
        }
        if storage.length - cut > maxCharacters {
            cut = storage.length - maxCharacters * 3 / 4
            let searchLen = min(4096, ns.length - cut)
            if searchLen > 0 {
                let nl = ns.range(of: "\n", options: .literal, range: NSRange(location: cut, length: searchLen))
                if nl.location != NSNotFound { cut = nl.location + 1 }
            }
        }
        if mode != .none { cut = min(cut, promptStart) }
        guard cut > 0 else { return }
        let removedLines = Self.newlines(in: ns.substring(to: cut))
        storage.deleteCharacters(in: NSRange(location: 0, length: cut))
        lineCount = max(0, lineCount - removedLines)
        promptStart = max(0, promptStart - cut)
        inputStart = max(0, inputStart - cut)
        if let p = provisionalNewline { provisionalNewline = p >= cut ? p - cut : nil }
    }

    static func newlines(in text: String) -> Int {
        var n = 0
        for b in text.utf8 where b == 0x0A { n += 1 }
        return n
    }

    /// All programmatic appends go through here so `lineCount` stays exact.
    private func appendText(_ text: String, style: Style) {
        guard !text.isEmpty else { return }
        storage.append(NSAttributedString(string: text, attributes: attributes(for: style)))
        lineCount += Self.newlines(in: text)
    }

    /// Replaces the user input region (its newlines are counted at submit).
    private func replaceInputRegion(with text: String, style: Style) {
        storage.replaceCharacters(in: NSRange(location: inputStart, length: storage.length - inputStart),
                                  with: NSAttributedString(string: text, attributes: attributes(for: style)))
    }

    /// Everything shown in the Shell, as plain text.
    var allText: String { storage.string }

    /// The Shell's text without EgePy's meta notes (Copy All Shell Output).
    var copyableText: String {
        var out = ""
        let ns = storage.string as NSString
        storage.enumerateAttribute(Self.metaNote, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if value == nil { out += ns.substring(with: range) }
        }
        return out
    }

    /// A meta note on its own line (dim; not program output, not copied).
    func appendMetaNote(_ text: String) {
        batch {
            freezeInput()
            ensureNewline()
            var attrs = attributes(for: .info)
            attrs[Self.metaNote] = true
            storage.append(NSAttributedString(string: text + "\n", attributes: attrs))
            lineCount += 1
        }
    }

    // MARK: - Output

    private func insert(_ text: String, style: Style) {
        guard !text.isEmpty else { return }
        let s = NSMutableAttributedString(string: text, attributes: attributes(for: style))
        if style == .stderr { addTracebackLinks(to: s) }
        insertAttributed(s)
    }

    /// Inserts before the prompt while input is pending, else appends.
    private func insertAttributed(_ s: NSAttributedString) {
        if let p = provisionalNewline, mode != .none {
            // Output while a paused prompt is shown continues the program's
            // own (unfinished) line, i.e. it goes before the provisional break.
            storage.insert(s, at: p)
            provisionalNewline = p + s.length
            promptStart += s.length
            inputStart += s.length
            if s.string.hasSuffix("\n") { dropProvisionalNewline() }    // the line is finished now
        } else if mode != .none {
            storage.insert(s, at: promptStart)
            promptStart += s.length
            inputStart += s.length
        } else {
            storage.append(s)
        }
        lineCount += Self.newlines(in: s.string)
    }

    // MARK: - Traceback links

    private static let tracebackLine = try! NSRegularExpression(pattern: #"File "([^"]+)", line (\d+)"#)

    private func addTracebackLinks(to s: NSMutableAttributedString) {
        let ns = s.string as NSString
        for m in Self.tracebackLine.matches(in: s.string, range: NSRange(location: 0, length: ns.length)) {
            let path = ns.substring(with: m.range(at: 1))
            guard isLinkable(path), let line = Int(ns.substring(with: m.range(at: 2))),
                  let url = Self.locationURL(path: path, line: line) else { continue }
            s.addAttribute(.link, value: url, range: m.range)
            s.addAttribute(.toolTip, value: "Go to line \(line)", range: m.range)
        }
    }

    static func locationURL(path: String, line: Int) -> URL? {
        var c = URLComponents()
        c.scheme = "egepy-goto"
        c.path = "location"
        c.queryItems = [URLQueryItem(name: "path", value: path), URLQueryItem(name: "line", value: String(line))]
        return c.url
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let url = link as? URL ?? (link as? String).flatMap(URL.init(string:)),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return false }
        let value = { (name: String) in items.first { $0.name == name }?.value ?? "" }
        switch url.scheme {
        case "egepy-goto":
            if let line = Int(value("line")) { onOpenLocation?(value("path"), line) }
            return true
        case "egepy-action":
            onAction?(value("action"), value("arg"))
            return true
        default:
            return false
        }
    }

    // MARK: - Explanation card

    private func cardFont(_ role: String) -> NSFont {
        let size = font.pointSize
        switch role {
        case "title": return .systemFont(ofSize: size, weight: .semibold)
        case "heading": return .systemFont(ofSize: size - 1.5, weight: .semibold)
        case "code": return .monospacedSystemFont(ofSize: size - 0.5, weight: .medium)
        default: return .systemFont(ofSize: size)
        }
    }

    private static let cardBackground = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 1.0, green: 0.80, blue: 0.25, alpha: 0.10)
            : NSColor(srgbRed: 1.0, green: 0.97, blue: 0.86, alpha: 1)
    }

    private static let codeColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.55, green: 0.80, blue: 1.0, alpha: 1)
            : NSColor(srgbRed: 0.10, green: 0.35, blue: 0.70, alpha: 1)
    }

    /// Text with `inline code` rendered in monospace.
    private func cardRuns(_ text: String, role: String, color: NSColor, paragraph: NSParagraphStyle) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (i, part) in text.components(separatedBy: "`").enumerated() where !part.isEmpty {
            let isCode = i % 2 == 1
            out.append(NSAttributedString(string: part, attributes: [
                .font: cardFont(isCode ? "code" : role), Self.fontRole: isCode ? "code" : role,
                .foregroundColor: isCode ? Self.codeColor : color, .paragraphStyle: paragraph]))
        }
        return out
    }

    /// Beginner-friendly explanation of an uncaught error, shown under the
    /// traceback (see Resources/Backend/egepy_explain.py).
    func appendExplanation(_ info: [String: Any]) {
        let block = NSTextBlock()
        // Without an explicit width a text block is laid out zero-wide
        // (one character per line); make it span the Shell.
        block.setValue(100, type: .percentageValueType, for: .width)
        block.backgroundColor = Self.cardBackground
        block.setWidth(12, type: .absoluteValueType, for: .padding)
        block.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
        block.setBorderColor(.systemOrange, for: .minX)
        block.setWidth(6, type: .absoluteValueType, for: .margin, edge: .minY)
        block.setWidth(6, type: .absoluteValueType, for: .margin, edge: .maxY)
        func para(spacingBefore: CGFloat = 0, indent: CGFloat = 0) -> NSParagraphStyle {
            let p = NSMutableParagraphStyle()
            p.textBlocks = [block]
            p.paragraphSpacingBefore = spacingBefore
            p.headIndent = indent
            p.lineSpacing = 1.5
            return p
        }
        let card = NSMutableAttributedString()
        let title = (info["title"] as? String) ?? (info["kind"] as? String) ?? "Error"
        card.append(cardRuns("💡 " + title + "\n", role: "title", color: .labelColor, paragraph: para()))
        for (heading, key) in [("What happened", "what"), ("Why", "why")] {
            guard let text = info[key] as? String, !text.isEmpty else { continue }
            card.append(cardRuns(heading.uppercased() + "\n", role: "heading", color: .secondaryLabelColor,
                                 paragraph: para(spacingBefore: 6)))
            card.append(cardRuns(text + "\n", role: "body", color: .labelColor, paragraph: para()))
        }
        let fixes = info["fix"] as? [String] ?? []
        if !fixes.isEmpty {
            card.append(cardRuns("HOW TO FIX\n", role: "heading", color: .secondaryLabelColor,
                                 paragraph: para(spacingBefore: 6)))
            for fix in fixes {
                card.append(cardRuns("•  " + fix + "\n", role: "body", color: .labelColor, paragraph: para(indent: 14)))
            }
        }
        var links: [(String, URL)] = []
        if let path = info["file"] as? String, let line = info["line"] as? Int, isLinkable(path),
           let url = Self.locationURL(path: path, line: line) {
            links.append(("Go to line \(line) →", url))
        }
        for action in info["actions"] as? [[String: Any]] ?? [] {
            var c = URLComponents()
            c.scheme = "egepy-action"
            c.path = "run"
            c.queryItems = [URLQueryItem(name: "action", value: action["action"] as? String ?? ""),
                            URLQueryItem(name: "arg", value: action["arg"] as? String ?? "")]
            if let url = c.url, let label = action["label"] as? String { links.append((label, url)) }
        }
        if !links.isEmpty {
            let row = NSMutableAttributedString()
            for (i, (label, url)) in links.enumerated() {
                if i > 0 { row.append(cardRuns("     ", role: "body", color: .labelColor, paragraph: para(spacingBefore: 8))) }
                row.append(NSAttributedString(string: label, attributes: [
                    .font: cardFont("title"), Self.fontRole: "title", .link: url,
                    .foregroundColor: NSColor.linkColor, .paragraphStyle: para(spacingBefore: 8)]))
            }
            row.append(cardRuns("\n", role: "body", color: .labelColor, paragraph: para(spacingBefore: 8)))
            card.append(row)
        }
        batch {
            if mode == .none { ensureNewline() }
            insertAttributed(card)
        }
    }

    func appendOutput(_ text: String, kind: StreamKind) {
        batch { insert(text, style: style(for: kind)) }
    }

    private var endsWithNewline: Bool {
        let len = storage.length
        guard len > 0 else { return true }
        return (storage.string as NSString).character(at: len - 1) == 0x0A
    }

    private func ensureNewline() {
        if !endsWithNewline { appendText("\n", style: .stdout) }
    }

    /// Writes a line on its own (e.g. "Stopped.") after freezing any input.
    /// `keepInput`: a note that may come at any time (not caused by the
    /// program): it goes above a pending input()/prompt line instead of
    /// ending it, so the user can still answer.
    func appendInfoLine(_ text: String, style: Style = .info, keepInput: Bool) {
        guard keepInput, mode != .none else { appendInfoLine(text, style: style); return }
        batch {
            let ns = storage.string as NSString
            let lineStart = ns.lineRange(for: NSRange(location: promptStart, length: 0)).location
            // The note goes before the line holding the prompt; that line (the
            // program's own prompt text, e.g. "Height:") stays with the input.
            let s = NSAttributedString(string: text + "\n", attributes: attributes(for: style))
            storage.insert(s, at: lineStart)
            if let p = provisionalNewline {
                // A note after the program's unfinished line: that line break is real now.
                provisionalNewline = p >= lineStart ? p + s.length : nil
            }
            promptStart += s.length
            inputStart += s.length
            lineCount += 1
        }
    }

    func appendInfoLine(_ text: String, style: Style = .info) {
        batch {
            freezeInput()
            ensureNewline()
            appendText(text + "\n", style: style)
        }
    }

    // MARK: - Input

    /// Where the Shell put a line break only so that a debugger prompt starts
    /// on its own line while the program's output ends mid-line (e.g. after
    /// `print("*", end="")`). It is not program output: it goes away with the
    /// prompt when the program resumes, so the next output continues that line.
    private(set) var provisionalNewline: Int?

    /// Shows the REPL prompt and starts accepting a statement. `provisional`:
    /// the debugger's paused prompt (it never changes the program's output).
    func showPrompt(_ prompt: String, provisional: Bool = false) {
        batch {
            freezeInput()
            let before = storage.length
            ensureNewline()
            if provisional && storage.length > before { provisionalNewline = before }
            // AppKit paints a text block's background through the line that
            // follows it: keep one empty line after an explanation card.
            if storage.length > 0,
               let p = storage.attribute(.paragraphStyle, at: storage.length - 1, effectiveRange: nil) as? NSParagraphStyle,
               !p.textBlocks.isEmpty {
                appendText("\n", style: .stdout)
            }
            promptStart = storage.length
            appendText(prompt, style: .prompt)
            inputStart = storage.length
            mode = .repl
            historyIndex = history.count
            historyDraft = ""
        }
        prepareForTyping()
    }

    /// The program called input(): whatever it printed is the prompt.
    func beginStdinInput() {
        batch {
            freezeInput()
            promptStart = storage.length
            inputStart = storage.length
            mode = .stdin
        }
        prepareForTyping()
    }

    private func prepareForTyping() {
        textView.typingAttributes = attributes(for: .input)
        if textView.window?.firstResponder === textView { moveCaretToEnd() }
    }

    /// Makes the current input region read-only (keeps what was typed).
    func freezeInput() {
        guard mode != .none else { return }
        provisionalNewline = nil            // the prompt stays in the transcript: so does its line break
        mode = .none
        promptStart = storage.length
        inputStart = storage.length
    }

    /// Removes a pending REPL prompt and anything typed after it - the
    /// debugger's "(paused) >>>" prompt once the program resumes, so stepping
    /// does not leave a trail of prompts.
    func discardPrompt() {
        guard mode == .repl else { provisionalNewline = nil; return }
        batch {
            storage.deleteCharacters(in: NSRange(location: promptStart, length: storage.length - promptStart))
            mode = .none
            dropProvisionalNewline()
            promptStart = storage.length
            inputStart = storage.length
        }
    }

    private func dropProvisionalNewline() {
        defer { provisionalNewline = nil }
        guard let p = provisionalNewline, p < storage.length,
              (storage.string as NSString).character(at: p) == 0x0A else { return }
        storage.deleteCharacters(in: NSRange(location: p, length: 1))
        lineCount = max(0, lineCount - 1)
        if promptStart > p { promptStart -= 1 }
        if inputStart > p { inputStart -= 1 }
    }

    /// Thonny-like "%Run file.py" line.
    func announceRun(_ name: String, debug: Bool = false) {
        let command = debug ? "%Debug" : "%Run"
        batch {
            if mode == .repl {
                replaceInputRegion(with: "\(command) \(name)\n", style: .input)
                lineCount += 1
                mode = .none
            } else {
                freezeInput()
                ensureNewline()
                appendText(">>> ", style: .prompt)
                appendText("\(command) \(name)\n", style: .input)
            }
            promptStart = storage.length
            inputStart = storage.length
        }
        scrollToBottom()
    }

    var currentInput: String {
        guard mode != .none, inputStart <= storage.length else { return "" }
        return (storage.string as NSString).substring(from: inputStart)
    }

    private func replaceInput(with text: String) {
        guard mode != .none else { return }
        replaceInputRegion(with: text, style: .input)
        moveCaretToEnd()
        scrollToBottom()
    }

    func submit() {
        guard mode != .none else { NSSound.beep(); return }
        let submitted = mode
        let text = currentInput
        provisionalNewline = nil            // typed at the paused prompt: now part of the transcript
        batch {
            lineCount += Self.newlines(in: text)
            appendText("\n", style: .input)
            mode = .none
            promptStart = storage.length
            inputStart = storage.length
        }
        if submitted == .repl, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, history.last != text {
            history.append(text)
            if history.count > 500 { history.removeFirst(history.count - 500) }
        }
        historyIndex = history.count
        scrollToBottom()
        onSubmit?(text, submitted)
    }

    func userInterrupt() {
        if mode != .none {
            batch {
                lineCount += Self.newlines(in: currentInput)
                appendText("\n", style: .input)
                mode = .none
                promptStart = storage.length
                inputStart = storage.length
            }
        }
        onInterrupt?()
    }

    func userEOF() {
        guard mode == .stdin else { NSSound.beep(); return }
        submitEOF()
    }

    private func submitEOF() {
        batch {
            lineCount += Self.newlines(in: currentInput)
            appendText("\n", style: .input)
            mode = .none
            promptStart = storage.length
            inputStart = storage.length
        }
        onEOF?()
    }

    func historyStep(_ delta: Int) -> Bool {
        guard mode == .repl, !history.isEmpty else { return false }
        // Only when the caret is on the input line.
        guard textView.selectedRange().location >= inputStart else { return false }
        if historyIndex == history.count { historyDraft = currentInput }
        let next = historyIndex + delta
        guard next >= 0, next <= history.count else { NSSound.beep(); return true }
        historyIndex = next
        replaceInput(with: next == history.count ? historyDraft : history[next])
        return true
    }

    /// Types `text` into the input region and presses Return (SelfTest).
    func typeAndSubmit(_ text: String) {
        textView.setSelectedRange(NSRange(location: storage.length, length: 0))
        textView.insertText(text, replacementRange: NSRange(location: storage.length, length: 0))
        submit()
    }

    func clear() {
        batch {
            let keepFrom = mode != .none ? promptStart : storage.length
            storage.deleteCharacters(in: NSRange(location: 0, length: keepFrom))
            provisionalNewline = nil
            lineCount = Self.newlines(in: storage.string)
            promptStart -= keepFrom
            inputStart -= keepFrom
        }
    }

    // MARK: - Editing rules

    /// Only the input region is editable; typing elsewhere jumps to the end.
    func allowChange(in range: NSRange, replacement: String?) -> Bool {
        guard mode != .none else {
            if let r = replacement, !r.isEmpty { NSSound.beep() }
            return false
        }
        if range.location >= inputStart { return true }
        if let r = replacement, !r.isEmpty {
            let end = NSRange(location: storage.length, length: 0)
            textView.setSelectedRange(end)
            textView.typingAttributes = attributes(for: .input)
            textView.insertText(r, replacementRange: end)
            return false
        }
        if NSMaxRange(range) > inputStart, (replacement ?? "").isEmpty {
            // Deleting a selection that crosses into the input: delete the input part.
            let part = NSRange(location: inputStart, length: NSMaxRange(range) - inputStart)
            if textView.shouldChangeText(in: part, replacementString: "") {
                storage.replaceCharacters(in: part, with: "")
                textView.didChangeText()
            }
        }
        return false
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        textView.typingAttributes = attributes(for: .input)
    }
}

final class ShellTextView: NSTextView {
    weak var shell: ShellController?

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard let shell else { return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString) }
        guard shell.allowChange(in: affectedCharRange, replacement: replacementString) else { return false }
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .control, let c = event.charactersIgnoringModifiers?.lowercased() {
            if c == "c" { shell?.userInterrupt(); return }
            if c == "d" { shell?.userEOF(); return }
        }
        super.keyDown(with: event)
    }

    override func insertNewline(_ sender: Any?) { shell?.submit() }
    override func insertNewlineIgnoringFieldEditor(_ sender: Any?) { shell?.submit() }

    override func moveUp(_ sender: Any?) {
        if shell?.historyStep(-1) == true { return }
        super.moveUp(sender)
    }

    override func moveDown(_ sender: Any?) {
        if shell?.historyStep(1) == true { return }
        super.moveDown(sender)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        menu.addItem(.separator())
        menu.addItem(withTitle: "Copy All Output", action: #selector(AppDelegate.copyShellOutput(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Clear Shell", action: #selector(AppDelegate.clearShell(_:)), keyEquivalent: "")
        return menu
    }
}
