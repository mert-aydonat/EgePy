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
        return [.font: f, .foregroundColor: color]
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

    // MARK: - Output

    private func insert(_ text: String, style: Style) {
        guard !text.isEmpty else { return }
        let s = NSAttributedString(string: text, attributes: attributes(for: style))
        if mode != .none {
            storage.insert(s, at: promptStart)
            promptStart += s.length
            inputStart += s.length
        } else {
            storage.append(s)
        }
        lineCount += Self.newlines(in: text)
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
    func appendInfoLine(_ text: String, style: Style = .info) {
        batch {
            freezeInput()
            ensureNewline()
            appendText(text + "\n", style: style)
        }
    }

    // MARK: - Input

    /// Shows the REPL prompt and starts accepting a statement.
    func showPrompt(_ prompt: String) {
        batch {
            freezeInput()
            ensureNewline()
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
        mode = .none
        promptStart = storage.length
        inputStart = storage.length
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
