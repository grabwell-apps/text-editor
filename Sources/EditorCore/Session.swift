import Foundation

/// The open documents at quit time, restored at the next launch ("Remember current session").
public struct Session: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        /// The file on disk; nil for an untitled document.
        public var path: String?
        /// Tab title of an untitled document ("new 1"), or a renamed untitled tab.
        public var untitledName: String?
        /// Snapshot of unsaved text, when the document had changes (session snapshot).
        public var backupPath: String?
        public var encoding: TextEncoding
        public var lineEnding: LineEnding
        public var languageID: String
        public var caret: Int
        public var anchor: Int
        public var firstVisibleLine: Int
        public var readOnly: Bool
        // M4 (absent in older sessions):
        public var pinned: Bool?
        /// Tab colour 1–5 (View › Tab › Apply Color).
        public var tabColor: Int?
        public var rightToLeft: Bool?
        public var monitoring: Bool?
        // M7: bookmarked lines and folded (contracted) header lines; true when the character set is detected on opening.
        public var bookmarks: [Int]?
        public var folds: [Int]?
        public var detectEncoding: Bool?
        public init(path: String?, untitledName: String?, backupPath: String?, encoding: TextEncoding, lineEnding: LineEnding,
                    languageID: String, caret: Int = 0, anchor: Int = 0, firstVisibleLine: Int = 0, readOnly: Bool = false) {
            self.path = path; self.untitledName = untitledName; self.backupPath = backupPath; self.encoding = encoding
            self.lineEnding = lineEnding; self.languageID = languageID; self.caret = caret; self.anchor = anchor
            self.firstVisibleLine = firstVisibleLine; self.readOnly = readOnly
        }
    }
    /// The main view's tabs.
    public var entries: [Entry]
    public var activeIndex: Int
    /// The second view's tabs (a document in both views appears in both lists), its active tab, and which view had focus.
    public var subEntries: [Entry]?
    public var subActiveIndex: Int?
    public var activeView: Int?
    /// M7: Folder as Workspace roots (Save Session › Save Folder as Workspace).
    public var folders: [String]?
    public init(entries: [Entry] = [], activeIndex: Int = 0, subEntries: [Entry]? = nil, subActiveIndex: Int? = nil, activeView: Int? = nil) {
        self.entries = entries; self.activeIndex = activeIndex
        self.subEntries = subEntries; self.subActiveIndex = subActiveIndex; self.activeView = activeView
    }

    public func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: url, options: .atomic)
    }
    public static func read(from url: URL) -> Session? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Session.self, from: d)
    }

    /// Our own session file, or a Notepad++ session (XML). nil when it's neither.
    public static func load(from url: URL, languageID: (String) -> String?) -> NppSession.Result? {
        if let s = read(from: url) {
            let roots = s.folders ?? []
            return NppSession.Result(session: s, folders: roots.filter { FileManager.default.fileExists(atPath: $0) },
                                     missing: roots.filter { !FileManager.default.fileExists(atPath: $0) })
        }
        guard let d = try? Data(contentsOf: url), NppSession.looks(like: d) else { return nil }
        return try? NppSession.parse(d, languageID: languageID)
    }
}

/// Where the app keeps its own files: ~/Library/Application Support/<app name>/.
public enum AppFolders {
    public static var appName: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Grabwell Text Editor"
    public static var root: URL {
        if let dir = ProcessInfo.processInfo.environment["TEXT_EDITOR_SUPPORT_DIR"] { return URL(fileURLWithPath: dir) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(appName)
    }
    /// Preferences › Cloud & Link › Settings on cloud: a folder (e.g. in iCloud Drive) that holds the user's themes,
    /// user-defined languages, function-list and auto-completion files and key bindings. Read once at launch, so a
    /// change takes effect on the next launch. The session and its backups stay on this Mac.
    public static var cloud: String = ""
    public static var userData: URL {
        var isDir: ObjCBool = false
        if !cloud.isEmpty, FileManager.default.fileExists(atPath: cloud, isDirectory: &isDir), isDir.boolValue { return URL(fileURLWithPath: cloud, isDirectory: true) }
        return root
    }
    public static var session: URL { root.appendingPathComponent("session.json") }
    public static var backups: URL { root.appendingPathComponent("backup") }
}

/// Session snapshot backups: unsaved text written every few seconds, so quitting never loses edits.
public enum SnapshotBackup {
    /// `name.ext@2026-12-17_101530` in the backup folder (the timestamp keeps same-named files apart).
    public static func newURL(for name: String, in folder: URL = AppFolders.backups, now: Date = Date()) -> URL {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd_HHmmss"
        var url = folder.appendingPathComponent("\(name)@\(f.string(from: now))")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = folder.appendingPathComponent("\(name)@\(f.string(from: now))-\(n)"); n += 1 }
        return url
    }
    /// Backups are stored as UTF-8 regardless of the document's encoding (the encoding is kept in the session).
    public static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
    }
    public static func read(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }
    public static func remove(_ path: String?) { if let p = path { try? FileManager.default.removeItem(atPath: p) } }
    /// Deletes backups no session entry refers to (left behind by a crash or an old session).
    public static func prune(keeping paths: Set<String>, in folder: URL = AppFolders.backups) {
        let keep = Set(paths.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path })
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for u in items where !keep.contains(u.resolvingSymlinksInPath().path) { try? FileManager.default.removeItem(at: u) }
    }
}
