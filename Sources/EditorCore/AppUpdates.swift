import Foundation

/// A newer version of the app, as its update feed describes it.
public struct AppUpdate: Equatable, Sendable {
    public var version: String
    /// The file to download (a .zip or .dmg), when the feed names one.
    public var download: URL?
    /// A web page about the release.
    public var page: URL?
    public var notes: String

    public init(version: String, download: URL? = nil, page: URL? = nil, notes: String = "") {
        self.version = version; self.download = download; self.page = page; self.notes = notes
    }

    /// The version without a leading "v".
    public var plainVersion: String { version.lowercased().hasPrefix("v") ? String(version.dropFirst()) : version }
}

/// Reads the update feed and compares versions. The feed (UPDATE_FEED_URL in branding.env) is either our own small JSON
/// file (`version`, `url`, `page`, `notes`) or a GitHub "latest release" answer (`tag_name`, `html_url`, `body`, `assets`).
/// Same format as Grabwell's, so both apps publish the same way.
public enum UpdateCheck {
    public enum Failure: Error, LocalizedError, Equatable {
        case unreadable(String)
        public var errorDescription: String? {
            if case .unreadable(let why) = self { return "The update information couldn't be read: \(why)." }
            return nil
        }
    }

    /// Only http(s) addresses are accepted as a feed or a link.
    public static func webURL(_ s: String?) -> URL? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty, let u = URL(string: s),
              ["https", "http"].contains(u.scheme?.lowercased() ?? ""), u.host != nil else { return nil }
        return u
    }

    public static func fetch(_ feed: URL, timeout: TimeInterval = 20) async throws -> AppUpdate {
        var request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // Ephemeral: no cookies or cache; the system proxy settings apply as for any app.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw Failure.unreadable("the server answered HTTP \(http.statusCode)")
        }
        return try parse(data)
    }

    public static func parse(_ data: Data) throws -> AppUpdate {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.unreadable("not a JSON object") }
        if let tag = json["tag_name"] as? String {
            // GitHub's latest release: prefer a Mac-looking asset (.dmg, then .zip).
            let assets = (json["assets"] as? [[String: Any]] ?? []).compactMap { a -> (String, URL)? in
                guard let name = (a["name"] as? String)?.lowercased(), let u = webURL(a["browser_download_url"] as? String) else { return nil }
                return (name, u)
            }
            let pick = assets.first { $0.0.hasSuffix(".dmg") } ?? assets.first { $0.0.hasSuffix(".zip") && ($0.0.contains("mac") || assets.count == 1) }
                ?? assets.first { $0.0.hasSuffix(".zip") }
            return AppUpdate(version: tag, download: pick?.1, page: webURL(json["html_url"] as? String), notes: json["body"] as? String ?? "")
        }
        guard let version = json["version"] as? String, !version.trimmingCharacters(in: .whitespaces).isEmpty else { throw Failure.unreadable("it names no version") }
        return AppUpdate(version: version, download: webURL(json["url"] as? String), page: webURL(json["page"] as? String), notes: json["notes"] as? String ?? "")
    }

    /// Whether an automatic check is due: `days` after the last one (Notepad++ waits 15 days between automatic checks).
    public static func isDue(last: Date?, days: Int, now: Date = Date()) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= TimeInterval(max(1, days)) * 86_400 || now < last
    }

    /// Whether `candidate` is a later version than `current`: numbers compared part by part ("0.10" > "0.9"),
    /// a leading "v" ignored, and a pre-release ("1.0-beta") earlier than its release.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        compare(candidate, current) == .orderedDescending
    }

    public static func compare(_ a: String, _ b: String) -> ComparisonResult {
        func split(_ v: String) -> ([Int], String) {
            var s = v.trimmingCharacters(in: .whitespaces)
            if s.lowercased().hasPrefix("v") { s.removeFirst() }
            let parts = s.split(separator: "-", maxSplits: 1)
            let numbers = (parts.first ?? "").split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
            return (numbers, parts.count > 1 ? String(parts[1]) : "")
        }
        let (x, xs) = split(a), (y, ys) = split(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        switch (xs.isEmpty, ys.isEmpty) {
        case (true, false): return .orderedDescending
        case (false, true): return .orderedAscending
        default: return xs.compare(ys, options: .numeric)
        }
    }
}
