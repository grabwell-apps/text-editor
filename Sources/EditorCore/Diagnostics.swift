import Foundation

/// Checks a settings file the user may have edited by hand and names the first problem with its line (row 133@5).
public enum ConfigCheck {
    /// nil when the file reads as XML (or JSON); otherwise a short message such as "line 3: Opening and ending tag
    /// mismatch: b line 2 and c".
    public static func problem(in data: Data, json: Bool) -> String? {
        if json {
            do { _ = try JSONSerialization.jsonObject(with: data); return nil } catch {
                let d = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription
                if let r = d.range(of: #"line (\d+)"#, options: .regularExpression) {
                    let msg = d.components(separatedBy: " around ").first ?? d
                    return "\(d[r]): \(msg.trimmingCharacters(in: CharacterSet(charactersIn: ". ")))"
                }
                return d
            }
        }
        do { _ = try XMLDocument(data: data, options: []); return nil } catch {
            let d = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
            return d.hasPrefix("Line ") ? "l" + d.dropFirst() : d
        }
    }

    /// The message for a file that failed to load: its syntax problem, or that it isn't the expected kind of file.
    public static func explain(_ url: URL, kind: String) -> String {
        guard let data = try? Data(contentsOf: url) else { return "the file can't be read" }
        return problem(in: data, json: url.pathExtension.lowercased() == "json") ?? "not a \(kind) file \(AppFolders.appName) understands"
    }
}

/// Logs in ~/Library/Logs/<app> (rows 127 and 132@5): errors always, details only with the diagnostic setting on.
/// Each file stays under 1 MB; the previous one is kept as editor.1.log.
public enum DiagnosticLog {
    /// Preferences › MISC. › Write a diagnostic log.
    public static var detailed = false

    /// Tests point the log somewhere else.
    public static var folderOverride: URL?
    public static var folder: URL {
        if let folderOverride { return folderOverride }
        if let dir = ProcessInfo.processInfo.environment["TEXT_EDITOR_SUPPORT_DIR"] {
            return URL(fileURLWithPath: dir).appendingPathComponent("Logs", isDirectory: true)
        }
        return FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/\(AppFolders.appName)", isDirectory: true)
    }
    public static var file: URL { folder.appendingPathComponent("editor.log") }
    public static var limit = 1 << 20
    private static let queue = DispatchQueue(label: "editor.log")

    public static func error(_ area: String, _ message: String) { write("ERROR", area, message) }
    public static func detail(_ area: String, _ message: String) { if detailed { write("INFO", area, message) } }

    /// Waits until queued lines are on disk (tests, quitting).
    public static func flush() { queue.sync {} }

    private static func write(_ level: String, _ area: String, _ message: String) {
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime, .withFractionalSeconds])
        let line = "\(stamp) \(level) [\(area)] \(message.replacingOccurrences(of: "\n", with: " | "))\n"
        let f = file, dir = folder
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if let size = (try? fm.attributesOfItem(atPath: f.path))?[.size] as? Int, size > limit {
                let old = dir.appendingPathComponent("editor.1.log")
                try? fm.removeItem(at: old); try? fm.moveItem(at: f, to: old)
            }
            if let h = try? FileHandle(forWritingTo: f) {
                h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
            } else {
                try? Data(line.utf8).write(to: f)
            }
        }
    }
}

/// Settings for new users (row 121@5): an administrator (or the app bundle) can supply DefaultSettings.plist, whose
/// values become the defaults until the user changes them, and model files (keyBindings.json, contextMenu.xml,
/// themes/…, userDefineLangs/…) that are copied into the user's settings folder when they aren't there yet.
/// Managed preferences from a configuration profile apply as well, as they do for every Mac app.
public enum ModelSettings {
    public static let plistName = "DefaultSettings.plist"

    /// The bundle's Model folder, then /Library/Application Support/<app>, which wins.
    public static var folders: [URL] {
        if let dir = ProcessInfo.processInfo.environment["TEXT_EDITOR_MODEL_DIR"] { return [URL(fileURLWithPath: dir)] }
        return [Resources.url("Model"),
                URL(fileURLWithPath: "/Library/Application Support").appendingPathComponent(AppFolders.appName)].compactMap { $0 }
    }

    /// Registers the model defaults (nothing is written to the user's settings).
    public static func registerDefaults(in defaults: UserDefaults, from folders: [URL] = folders) {
        var merged: [String: Any] = [:]
        for f in folders {
            guard let d = NSDictionary(contentsOf: f.appendingPathComponent(plistName)) as? [String: Any] else { continue }
            merged.merge(d) { _, new in new }
        }
        if !merged.isEmpty { defaults.register(defaults: merged) }
    }

    /// Copies model files the user doesn't have yet; returns the paths copied (relative to the settings folder).
    @discardableResult
    public static func copyMissingFiles(into userFolder: URL, from folders: [URL] = folders) -> [String] {
        let fm = FileManager.default
        var copied: [String] = []
        for f in folders.reversed() {   // the administrator's copy first, so it wins over the bundle's
            guard let e = fm.enumerator(at: f, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
            for case let u as URL in e {
                let rel = String(u.resolvingSymlinksInPath().path.dropFirst(f.resolvingSymlinksInPath().path.count + 1))
                guard rel != plistName, !rel.hasPrefix("."), (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true else { continue }
                let target = userFolder.appendingPathComponent(rel)
                guard !fm.fileExists(atPath: target.path) else { continue }
                try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? fm.copyItem(at: u, to: target)) != nil { copied.append(rel) }
            }
        }
        return copied
    }
}
