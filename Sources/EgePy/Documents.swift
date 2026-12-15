import AppKit
import Combine

/// One open tab. The text itself lives in Monaco (one model per document);
/// Swift keeps identity, file, dirty state and breakpoints.
final class EditorDocument: ObservableObject, Identifiable, Hashable {
    let id: String
    @Published var url: URL?
    @Published var isDirty = false
    /// Files that belong to Python or an installed package open read-only.
    @Published var isReadOnly: Bool
    var breakpoints: [Int] = []
    /// Breakpoint conditions by line (e.g. 12: "i == 500").
    var conditions: [Int: String] = [:]
    let untitledNumber: Int
    /// Monaco version last written to the backup store.
    var backedUpVersion: Int?

    // The file on disk (DiskSync.swift).
    /// What the file held when this tab last loaded or saved it.
    var disk: DiskState?
    var watcher: FileWatcher?
    var pendingDiskCheck: DispatchWorkItem?
    /// The file is gone (deleted or moved to the Trash).
    var missing = false
    /// The disk version the user already said "Cancel" to (not asked again on looking).
    var conflictSeenSHA: String?
    /// Shown in the status bar: "Reloaded…", "Not on disk…".
    @Published var diskNote: String?
    var diskNoteSticky = false
    var diskNoteToken = 0

    init(url: URL?, untitledNumber: Int = 0, readOnly: Bool = false) {
        self.id = UUID().uuidString
        self.url = url
        self.untitledNumber = untitledNumber
        self.isReadOnly = readOnly
    }

    var title: String {
        if let url { return url.lastPathComponent }
        return untitledNumber <= 1 ? "Untitled" : "Untitled \(untitledNumber)"
    }

    static func == (a: EditorDocument, b: EditorDocument) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    /// Library code is shown but never edited (it may live inside the signed app).
    static func isLibraryFile(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        let bundle = Bundle.main.bundleURL.standardizedFileURL.path
        return p.hasPrefix(bundle + "/") || p.contains("/site-packages/")
            || p.hasPrefix(PackageManager.prefix.standardizedFileURL.path + "/")
    }
}

/// Crash protection: unsaved documents are copied here every few seconds;
/// a clean quit empties the folder, so anything left at launch means EgePy
/// did not quit normally and can be offered for restore.
final class BackupStore {
    struct Entry: Codable {
        var id: String
        var path: String?
        var title: String
        var text: String
        var savedAt: Date
        /// SHA-256 of the file version the unsaved text was based on (nil:
        /// untitled, or a backup from before v1.1.0).
        var diskSHA: String?
    }

    let folder: URL

    init() {
        if let custom = ProcessInfo.processInfo.environment["EGEPY_BACKUP_DIR"] {
            folder = URL(fileURLWithPath: custom, isDirectory: true)
        } else if SelfTest.isActive {
            // Never touch (or restore) the user's real backups during tests.
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("egepy-selftest-backups-\(getpid())")
        } else {
            folder = AppPaths.supportRoot.appendingPathComponent("EgePy/Backups", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func file(_ id: String) -> URL { folder.appendingPathComponent("\(id).json") }

    func write(_ entry: Entry) {
        guard let data = try? JSONEncoder().encode(entry) else { return }
        try? data.write(to: file(entry.id), options: .atomic)
    }

    func remove(id: String) { try? FileManager.default.removeItem(at: file(id)) }

    func removeAll() {
        for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where url.pathExtension == "json" {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func pending() -> [Entry] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Entry.self, from: Data(contentsOf: $0)) }
            .sorted { $0.savedAt < $1.savedAt }
    }
}

/// Open tabs / folder / recents remembered across launches.
enum Session {
    private static let openFilesKey = "openFiles"
    private static let activeFileKey = "activeFile"
    private static let folderKey = "openFolder"
    private static let recentFoldersKey = "recentFolders"

    static var enabled: Bool { !SelfTest.isActive }

    static func save(files: [URL], active: URL?) {
        guard enabled else { return }
        UserDefaults.standard.set(files.map(\.path), forKey: openFilesKey)
        UserDefaults.standard.set(active?.path, forKey: activeFileKey)
    }

    static func restore() -> (files: [URL], active: URL?) {
        guard enabled else { return ([], nil) }
        var paths = UserDefaults.standard.stringArray(forKey: openFilesKey) ?? []
        if paths.isEmpty, let legacy = UserDefaults.standard.string(forKey: "lastFile") { paths = [legacy] }
        let files = paths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        let active = UserDefaults.standard.string(forKey: activeFileKey).map { URL(fileURLWithPath: $0) }
        return (files, active)
    }

    static var folder: URL? {
        get {
            guard enabled, let p = UserDefaults.standard.string(forKey: folderKey) else { return nil }
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: p, isDirectory: &isDir) && isDir.boolValue
                ? URL(fileURLWithPath: p, isDirectory: true) : nil
        }
        set {
            guard enabled else { return }
            UserDefaults.standard.set(newValue?.path, forKey: folderKey)
            if let newValue {
                var recents = recentFolders.filter { $0 != newValue }
                recents.insert(newValue, at: 0)
                UserDefaults.standard.set(recents.prefix(8).map(\.path), forKey: recentFoldersKey)
            }
        }
    }

    static var recentFolders: [URL] {
        (UserDefaults.standard.stringArray(forKey: recentFoldersKey) ?? [])
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func clearRecents() {
        UserDefaults.standard.removeObject(forKey: recentFoldersKey)
        NSDocumentController.shared.clearRecentDocuments(nil)
    }
}
