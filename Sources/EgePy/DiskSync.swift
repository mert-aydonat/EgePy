import AppKit
import CryptoKit
import Darwin

// MARK: - What is on disk

/// A file's identity on its volume: stays the same across renames, changes
/// when another program replaces the file (writes a new one, renames it over).
struct FileIdentity: Equatable {
    let device: UInt64
    let inode: UInt64
}

/// What a file held when EgePy last read or wrote it. Changes are decided by
/// the content hash: same-length edits and coarse timestamps cannot hide them.
struct DiskState: Equatable {
    let sha256: String
    let identity: FileIdentity
    let mtime: (seconds: Int, nanoseconds: Int)
    let size: Int64

    static func == (a: DiskState, b: DiskState) -> Bool {
        a.sha256 == b.sha256 && a.identity == b.identity && a.mtime == b.mtime && a.size == b.size
    }
}

enum DiskFile {
    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func identity(_ st: stat) -> FileIdentity {
        FileIdentity(device: UInt64(bitPattern: Int64(st.st_dev)), inode: UInt64(st.st_ino))
    }

    static func state(of data: Data, _ st: stat) -> DiskState {
        DiskState(sha256: hash(data), identity: identity(st),
                  mtime: (Int(st.st_mtimespec.tv_sec), Int(st.st_mtimespec.tv_nsec)), size: Int64(st.st_size))
    }

    /// The bytes of a regular file and its state, through one descriptor (so
    /// the hash, identity and time belong to the same file). Nil when absent.
    static func read(_ url: URL) -> (data: Data, state: DiskState)? {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
              let data = try? (handle.readToEnd() ?? Data()) else { return nil }
        return (data, state(of: data, st))
    }

    static func exists(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    /// Finder's "Move to Trash" is a rename into a Trash folder: that file is gone for the tab.
    static func isInTrash(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    enum WriteResult {
        case written(DiskState)
        case changedMeanwhile
        case failed(Error)
    }

    /// Replaces `url` with `data` in one rename. The new content is written to
    /// a temporary file first; `stillExpected` runs right before the rename,
    /// so the check and the replacement are as close together as the file
    /// system allows. Remaining race: another program writing the file in the
    /// microseconds between that check and rename(2) is overwritten (macOS
    /// has no compare-and-swap for files, and advisory locks bind only
    /// programs that use them); its version is then gone, as it would be
    /// with any editor that saves by rename.
    static func replace(_ url: URL, with data: Data, stillExpected: () -> Bool) -> WriteResult {
        let fm = FileManager.default
        var mode: mode_t = 0o644
        var old = stat()
        if stat(url.path, &old) == 0 { mode = old.st_mode & 0o7777 }
        let tmp: URL
        var scratch: URL?
        if let dir = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                 appropriateFor: url.deletingLastPathComponent(), create: true) {
            scratch = dir
            tmp = dir.appendingPathComponent(url.lastPathComponent)
        } else {
            // No scratch folder on that volume: write next to the file (still one rename).
            tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).egepy-save-\(getpid())")
        }
        defer {
            if let scratch { try? fm.removeItem(at: scratch) } else { unlink(tmp.path) }
        }
        do {
            try data.write(to: tmp)
            chmod(tmp.path, mode)
        } catch {
            return .failed(error)
        }
        guard stillExpected() else { return .changedMeanwhile }
        guard rename(tmp.path, url.path) == 0 else {
            return .failed(POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO))
        }
        var st = stat()
        guard stat(url.path, &st) == 0 else { return .failed(POSIXError(.ENOENT)) }
        return .written(state(of: data, st))
    }
}

// MARK: - Open file limit

/// Every file tab holds one descriptor (its watcher), every folder one more.
/// macOS starts apps with a soft limit of 256: it is raised at launch, and
/// the programs EgePy runs get the original limit back (Backend.boot), so
/// they see what they would see started from the same place.
enum FileLimits {
    static let target: rlim_t = 4096
    /// The soft limit EgePy was started with, when EgePy raised it.
    private(set) static var originalSoft: rlim_t?
    /// The soft limit right after raising it (self-test).
    private(set) static var raisedTo: rlim_t?

    static func raise() {
        var lim = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &lim) == 0, lim.rlim_cur < target else { return }
        let original = lim.rlim_cur
        lim.rlim_cur = min(target, lim.rlim_max)
        if setrlimit(RLIMIT_NOFILE, &lim) == 0, lim.rlim_cur > original {
            originalSoft = original
            raisedTo = current
        }
    }

    static var current: rlim_t {
        var lim = rlimit()
        return getrlimit(RLIMIT_NOFILE, &lim) == 0 ? lim.rlim_cur : 0
    }

    /// For a program's environment: the limit to put back (removed again before the program runs).
    static func restoreEnvironment(_ env: inout [String: String]) {
        if let originalSoft { env["EGEPY_NOFILE"] = String(originalSoft) }
    }
}

// MARK: - Watching a file

/// One watcher per folder, shared by every tab of a file in it (a folder
/// event wakes them all; each looks at its own file).
final class FolderWatchers {
    static let shared = FolderWatchers()
    private struct Entry {
        let source: DispatchSourceFileSystemObject
        var listeners: [ObjectIdentifier: () -> Void]
    }
    private var entries: [String: Entry] = [:]

    /// Folders watched now (self-test).
    var count: Int { entries.count }

    func add(_ folder: String, owner: AnyObject, _ handler: @escaping () -> Void) {
        let key = ObjectIdentifier(owner)
        if entries[folder] != nil { entries[folder]?.listeners[key] = handler; return }
        let fd = open(folder, O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename, .revoke], queue: .main)
        source.setEventHandler { [weak self] in
            guard let listeners = self?.entries[folder]?.listeners.values else { return }
            for handler in Array(listeners) { handler() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        entries[folder] = Entry(source: source, listeners: [key: handler])
    }

    func remove(_ folder: String, owner: AnyObject) {
        guard var entry = entries[folder] else { return }
        entry.listeners[ObjectIdentifier(owner)] = nil
        if entry.listeners.isEmpty {
            entry.source.cancel()
            entries[folder] = nil
        } else {
            entries[folder] = entry
        }
    }
}

/// Watches one file (by its descriptor, so a rename is followed) and, through
/// the shared folder watcher, its folder (so a file replaced, deleted or
/// created again under the same name is noticed). Events arrive on the main queue.
final class FileWatcher {
    private var fileSource: DispatchSourceFileSystemObject?
    private var folder: String?
    private var fd: Int32 = -1
    private(set) var identity: FileIdentity?
    private(set) var url: URL
    private let onEvent: () -> Void

    init(url: URL, onEvent: @escaping () -> Void) {
        self.url = url
        self.onEvent = onEvent
        bind(url)
    }

    deinit { cancel() }

    /// (Re)attaches to the file now at `url` (after it was replaced or renamed).
    func bind(_ url: URL) {
        cancel()
        self.url = url
        let fileFD = open(url.path, O_EVTONLY | O_CLOEXEC)
        if fileFD >= 0 {
            var st = stat()
            identity = fstat(fileFD, &st) == 0 ? DiskFile.identity(st) : nil
            fd = fileFD
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fileFD, eventMask: [.write, .extend, .delete, .rename, .attrib, .link, .revoke], queue: .main)
            source.setEventHandler { [weak self] in self?.onEvent() }
            source.setCancelHandler { close(fileFD) }
            source.resume()
            fileSource = source
        } else {
            identity = nil
        }
        let dir = url.deletingLastPathComponent().standardizedFileURL.path
        folder = dir
        FolderWatchers.shared.add(dir, owner: self) { [weak self] in self?.onEvent() }
    }

    /// Where the watched file is now: its new path after a rename, nil when
    /// it was deleted (no links left) or is not watched.
    func currentPath() -> String? {
        guard fd >= 0, fileSource != nil else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_nlink > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &buf) != -1 else { return nil }
        return String(cString: buf)
    }

    func cancel() {
        fileSource?.cancel()
        fileSource = nil
        if let folder { FolderWatchers.shared.remove(folder, owner: self) }
        folder = nil
        fd = -1
        identity = nil
    }
}

// MARK: - Keeping tabs and files in agreement

extension AppModel {
    /// Why the file is looked at: `look` = the tab or the app came to the
    /// front, or the file changed (asks only about the visible tab, once per
    /// version on disk); `quiet` = never asks; `run` / `save` = before Run,
    /// Debug or Save (always asks when the tab and the file disagree).
    enum DiskPurpose { case look, quiet, run, save }
    /// `mustWrite`: the user chose to keep the tab's text (or to re-create the
    /// file), the caller writes it even if the tab is clean.
    enum DiskOutcome { case ok, mustWrite, cancelled }

    enum ConflictChoice { case loadDisk, keepMine, saveAs, cancel }
    enum MissingChoice { case recreate, saveAs, cancel }

    private enum Status {
        case same
        case changed(Data, DiskState)
        case moved(URL)
        case missing
    }

    /// The tab now shows what is on disk (just opened, saved or reloaded).
    func trackDisk(_ doc: EditorDocument, state: DiskState?) {
        guard let url = doc.url, !doc.isReadOnly else { return }
        doc.disk = state
        doc.missing = state == nil && !DiskFile.exists(url)
        doc.conflictSeenSHA = nil
        if let watcher = doc.watcher {
            if watcher.url != url || watcher.identity != state?.identity { watcher.bind(url) }
        } else {
            doc.watcher = FileWatcher(url: url) { [weak self, weak doc] in
                guard let self, let doc else { return }
                self.scheduleDiskCheck(doc)
            }
        }
        if doc.missing {
            setDiskNote(doc, "Not on disk (deleted or moved)", sticky: true)
        } else if doc.diskNoteSticky {
            setDiskNote(doc, nil)
        }
    }

    /// After a crash: the restored (unsaved) text was based on the file version
    /// in its backup. If the file changed since (while EgePy was not running),
    /// that version stays the point of comparison, so the first Save asks.
    func restoredDiskState(url: URL, backedUpSHA: String?) -> DiskState? {
        guard let now = DiskFile.read(url)?.state else { return nil }
        guard let backedUpSHA, backedUpSHA != now.sha256 else { return now }
        return DiskState(sha256: backedUpSHA, identity: now.identity, mtime: now.mtime, size: now.size)
    }

    func stopTrackingDisk(_ doc: EditorDocument) {
        doc.watcher?.cancel()
        doc.watcher = nil
        doc.pendingDiskCheck?.cancel()
        doc.pendingDiskCheck = nil
    }

    /// File events come in bursts (write, then attributes, then the folder):
    /// one look after they settle.
    func scheduleDiskCheck(_ doc: EditorDocument, delay: Double = 0.25) {
        doc.pendingDiskCheck?.cancel()
        let item = DispatchWorkItem { [weak self, weak doc] in
            guard let self, let doc else { return }
            doc.pendingDiskCheck = nil
            Task { @MainActor in await self.syncWithDisk(doc, .look) }
        }
        doc.pendingDiskCheck = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// The app came to the front / a debug session ended: every file tab is
    /// looked at; only the visible one may ask.
    @MainActor func checkAllDocumentsOnDisk() async {
        for doc in documents where doc.id != activeID { await syncWithDisk(doc, .look) }
        if let doc = active { await syncWithDisk(doc, .look) }
    }

    private func diskStatus(_ doc: EditorDocument, _ url: URL) -> Status {
        if let (data, state) = DiskFile.read(url) {
            guard let base = doc.disk, base.sha256 == state.sha256 else { return .changed(data, state) }
            // Same content: a touch, or a replacement with identical bytes.
            if base != state { doc.disk = state }
            if doc.watcher?.identity != state.identity { doc.watcher?.bind(url) }
            return .same
        }
        if DiskFile.exists(url) { return .same }          // there but unreadable: Save reports the error
        // Renamed (or moved) in Finder: the descriptor still knows the file.
        if let now = doc.watcher?.currentPath(), now != url.path, !DiskFile.isInTrash(now) {
            return .moved(URL(fileURLWithPath: now))
        }
        return .missing
    }

    /// The tab follows its file to a new name or folder.
    private func follow(_ doc: EditorDocument, to newURL: URL) {
        let old = doc.url
        doc.url = newURL
        editor.setPath(id: doc.id, path: newURL.path)
        storeBreakpoints(doc.breakpoints, doc.conditions, for: newURL)
        doc.watcher?.bind(newURL)
        let sameFolder = old?.deletingLastPathComponent().standardizedFileURL == newURL.deletingLastPathComponent().standardizedFileURL
        setDiskNote(doc, sameFolder ? "Renamed on disk to “\(newURL.lastPathComponent)”"
                                    : "Moved on disk to \((newURL.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)")
        documentChanged()
    }

    /// Brings a tab and its file into agreement. Never writes the file itself
    /// unless the user chose "Keep Mine and Overwrite" while looking.
    @MainActor @discardableResult
    func syncWithDisk(_ doc: EditorDocument, _ purpose: DiskPurpose) async -> DiskOutcome {
        guard let url = doc.url, !doc.isReadOnly, documents.contains(doc) else { return .ok }
        if diskPromptOpen && (purpose == .look || purpose == .quiet) { return .ok }
        switch diskStatus(doc, url) {
        case .same:
            if doc.missing { doc.missing = false; setDiskNote(doc, nil) }
            if doc.diskNoteSticky && doc.conflictSeenSHA == nil { setDiskNote(doc, nil) }
            return .ok

        case .moved(let newURL):
            follow(doc, to: newURL)
            return await syncWithDisk(doc, purpose)

        case .missing:
            if !doc.missing {
                doc.missing = true
                setDiskNote(doc, "Not on disk (deleted or moved)", sticky: true)
            }
            guard purpose == .run || purpose == .save else { return .ok }
            switch await askMissing(doc) {
            case .recreate: return .mustWrite
            case .saveAs: return await saveDocument(doc, forceNewLocation: true) ? .ok : .cancelled
            case .cancel: return .cancelled
            }

        case .changed(let data, let state):
            doc.missing = false
            let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            if !doc.isDirty {
                // While the debugger shows a running program, its lines stay put;
                // the tab is brought up to date when the session ends.
                if isDebugging && (purpose == .look || purpose == .quiet) {
                    setDiskNote(doc, "Changed on disk: reloads when debugging ends", sticky: true)
                    return .ok
                }
                if await editor.reloadText(id: doc.id, text, onlyIfClean: true) {
                    trackDisk(doc, state: state)
                    setDiskNote(doc, "Reloaded: the file changed on disk")
                    return .ok
                }
                // Not reloaded: the editor is not ready or the tab closed meanwhile (nothing
                // to do), or the user typed just now (a conflict, below).
                guard documents.contains(doc), await editor.snapshot(id: doc.id) != nil else { return .ok }
                doc.isDirty = true
            }
            if (purpose == .look || purpose == .quiet)
                && (purpose == .quiet || doc.conflictSeenSHA == state.sha256 || !canAskAboutDisk(doc)) {
                setDiskNote(doc, "Changed on disk: your unsaved changes are kept", sticky: true)
                return .ok
            }
            switch await askConflict(doc) {
            case .loadDisk:
                _ = await editor.reloadText(id: doc.id, text, onlyIfClean: false)
                doc.isDirty = false
                doc.backedUpVersion = nil
                backups.remove(id: doc.id)
                trackDisk(doc, state: state)
                setDiskNote(doc, "Loaded the version on disk (⌘Z brings yours back)")
                documentChanged()
                return .ok
            case .keepMine:
                doc.disk = state                            // the version the user decided to replace
                doc.conflictSeenSHA = nil
                if purpose == .look || purpose == .quiet {
                    return await saveDocument(doc) ? .ok : .cancelled
                }
                return .mustWrite
            case .saveAs:
                return await saveDocument(doc, forceNewLocation: true) ? .ok : .cancelled
            case .cancel:
                doc.conflictSeenSHA = state.sha256
                setDiskNote(doc, "Changed on disk: your unsaved changes are kept", sticky: true)
                return .cancelled
            }
        }
    }

    /// Before Run / Debug / Run in Terminal / Run Tests: every file tab shows
    /// what is on disk (or the user decided), and the unsaved modules of the
    /// program's folder are saved, so what runs is what the tabs show.
    @MainActor func prepareToRun(_ doc: EditorDocument) async -> Bool {
        for other in documents where other.id != doc.id { await syncWithDisk(other, .quiet) }
        switch await syncWithDisk(doc, .run) {
        case .cancelled: return false
        case .mustWrite: guard await writeDocument(doc) else { return false }
        case .ok: break
        }
        if let folder = doc.url?.deletingLastPathComponent() {
            guard await saveAllDirty(under: folder) else { return false }
        }
        return true
    }

    /// Writes the tab's text to its file, provided the file is still the one
    /// the tab was loaded from (checked again right before the rename). A
    /// change in between brings the conflict question back.
    @MainActor func writeDocument(_ doc: EditorDocument) async -> Bool {
        guard let url = doc.url else { return false }
        for _ in 0..<3 {
            guard let snap = await editor.snapshot(id: doc.id) else { return false }
            let expected = doc.disk
            let result = DiskFile.replace(url, with: Data(snap.text.utf8)) {
                guard let expected else { return true }
                if let now = DiskFile.read(url) { return now.state.sha256 == expected.sha256 }
                return !DiskFile.exists(url)                 // deleted meanwhile: re-created with this text
            }
            switch result {
            case .written(let state):
                editor.markSaved(id: doc.id, version: snap.version)
                doc.isDirty = false                          // the editor reports any later typing itself
                trackDisk(doc, state: state)
                return true
            case .failed(let error):
                showError("Could not save “\(url.lastPathComponent)”", error)
                return false
            case .changedMeanwhile:
                switch await syncWithDisk(doc, .save) {
                case .cancelled: return false
                case .ok where !doc.isDirty: return true     // the new disk version was loaded
                default: continue
                }
            }
        }
        return false
    }

    private func canAskAboutDisk(_ doc: EditorDocument) -> Bool {
        if SelfTest.isActive { return doc.id == activeID && !diskPromptOpen }
        return NSApp.isActive && window?.attachedSheet == nil && !diskPromptOpen && doc.id == activeID
    }

    func setDiskNote(_ doc: EditorDocument, _ text: String?, sticky: Bool = false) {
        doc.diskNoteToken += 1
        doc.diskNote = text
        doc.diskNoteSticky = sticky && text != nil
        guard let text, !sticky else { return }
        let token = doc.diskNoteToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak doc] in
            guard let doc, doc.diskNoteToken == token, doc.diskNote == text else { return }
            doc.diskNote = nil
        }
    }

    // MARK: Questions

    @MainActor private func ask(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        if let window { return await alert.beginSheetModal(for: window) }
        return alert.runModal()
    }

    @MainActor func askConflict(_ doc: EditorDocument) async -> ConflictChoice {
        diskPromptOpen = true
        defer { diskPromptOpen = false }
        diskPromptCount += 1
        onBackendMessage?("diskPrompt")
        if SelfTest.isActive { return SelfTest.conflictAnswer }
        activate(doc.id)
        let alert = NSAlert()
        alert.messageText = "“\(doc.title)” was changed by another program"
        alert.informativeText = """
            This tab has unsaved changes, and the file on disk has changed since it was opened or saved. \
            Nothing is lost until you choose: load the version on disk (Undo brings yours back), keep yours \
            and overwrite the file, or save yours under another name.
            """
        alert.addButton(withTitle: "Load Disk Version")
        let overwrite = alert.addButton(withTitle: "Keep Mine and Overwrite")
        overwrite.hasDestructiveAction = true
        alert.addButton(withTitle: "Save Mine As…")
        alert.addButton(withTitle: "Cancel")
        switch await ask(alert) {
        case .alertFirstButtonReturn: return .loadDisk
        case .alertSecondButtonReturn: return .keepMine
        case .alertThirdButtonReturn: return .saveAs
        default: return .cancel
        }
    }

    @MainActor func askMissing(_ doc: EditorDocument) async -> MissingChoice {
        diskPromptOpen = true
        defer { diskPromptOpen = false }
        diskPromptCount += 1
        onBackendMessage?("diskPrompt")
        if SelfTest.isActive { return SelfTest.missingAnswer }
        activate(doc.id)
        let alert = NSAlert()
        alert.messageText = "“\(doc.title)” is no longer on disk"
        alert.informativeText = "It was deleted or moved to the Trash. The tab still has its text: "
            + "create the file again at \((doc.url?.deletingLastPathComponent().path as NSString?)?.abbreviatingWithTildeInPath ?? "its place"), "
            + "or save it somewhere else."
        alert.addButton(withTitle: "Re-create")
        alert.addButton(withTitle: "Save As…")
        alert.addButton(withTitle: "Cancel")
        switch await ask(alert) {
        case .alertFirstButtonReturn: return .recreate
        case .alertSecondButtonReturn: return .saveAs
        default: return .cancel
        }
    }
}
