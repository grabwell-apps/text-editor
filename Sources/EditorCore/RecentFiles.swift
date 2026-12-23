import Foundation

/// Recently closed files, most recent first (File › Recent Files, Restore Recent Closed File).
public struct RecentFiles: Equatable, Sendable {
    public private(set) var paths: [String]
    /// "Max. number of entries": default 10, at most 30.
    public var limit: Int { didSet { limit = min(max(limit, 0), 30); trim() } }

    public init(paths: [String] = [], limit: Int = 10) { self.paths = paths; self.limit = min(max(limit, 0), 30); trim() }

    /// A closed file goes to the top.
    public mutating func add(_ path: String) { paths.removeAll { $0 == path }; paths.insert(path, at: 0); trim() }
    /// An opened file leaves the list.
    public mutating func remove(_ path: String) { paths.removeAll { $0 == path } }
    public mutating func clear() { paths.removeAll() }
    /// At launch (unless "Don't check at launch time"), entries whose files are gone are dropped.
    public mutating func dropMissing(fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        paths.removeAll { !fileExists($0) }
    }
    /// Restore Recent Closed File: takes the most recent entry.
    public mutating func popMostRecent() -> String? { paths.isEmpty ? nil : paths.removeFirst() }
    private mutating func trim() { if paths.count > limit { paths.removeLast(paths.count - limit) } }
}

/// Untitled tabs are named "new N", N being the lowest number not in use.
public enum UntitledNames {
    public static func next(existing: [String], prefix: String = "new") -> String {
        let used = Set(existing.compactMap { name -> Int? in
            guard name.hasPrefix(prefix + " ") else { return nil }
            return Int(name.dropFirst(prefix.count + 1))
        })
        var n = 1
        while used.contains(n) { n += 1 }
        return "\(prefix) \(n)"
    }
}
