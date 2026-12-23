import Foundation

/// Script extensions (M8): the app's counterpart of Notepad++'s plugins. An extension is a folder holding
/// `manifest.json` and a JavaScript file; it runs in JavaScriptCore with the `app` object and nothing
/// else (no files, no network), and can be switched on and off without relaunching.
public struct ExtensionManifest: Codable, Equatable, Sendable {
    /// Stable id: the manifest's `id`, else the folder name.
    public var id: String
    public var name: String
    public var version: String
    public var description: String
    public var author: String
    /// The oldest version of the app that can run it (row 148@5).
    public var minAppVersion: String?
    /// The script, relative to the folder.
    public var main: String
    public var homepage: String?

    public init(id: String, name: String, version: String = "1.0", description: String = "", author: String = "",
                minAppVersion: String? = nil, main: String = "main.js", homepage: String? = nil) {
        self.id = id; self.name = name; self.version = version; self.description = description; self.author = author
        self.minAppVersion = minAppVersion; self.main = main; self.homepage = homepage
    }

    enum CodingKeys: String, CodingKey { case id, name, version, description, author, minAppVersion, main, homepage }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try c.decode(String.self, forKey: .name)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? "1.0"
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? ""
        minAppVersion = try c.decodeIfPresent(String.self, forKey: .minAppVersion)
        main = try c.decodeIfPresent(String.self, forKey: .main) ?? "main.js"
        homepage = try c.decodeIfPresent(String.self, forKey: .homepage)
    }
}

/// One extension folder on disk, read or not.
public struct ExtensionPackage: Equatable, Sendable {
    public var folder: URL
    public var manifest: ExtensionManifest
    /// Why it can't be used, if it can't (unreadable manifest, missing script).
    public var problem: String?
    public var id: String { manifest.id }
    public var script: URL { folder.appendingPathComponent(manifest.main) }

    public static let manifestName = "manifest.json"

    /// Reads a folder; a folder without a readable manifest still gives a package (with a problem) so it can be listed.
    public static func read(_ folder: URL) -> ExtensionPackage {
        let fallbackID = folder.lastPathComponent
        let url = folder.appendingPathComponent(manifestName)
        guard let data = try? Data(contentsOf: url) else {
            return .init(folder: folder, manifest: .init(id: fallbackID, name: fallbackID), problem: "manifest.json is missing")
        }
        do {
            var m = try JSONDecoder().decode(ExtensionManifest.self, from: data)
            if m.id.trimmingCharacters(in: .whitespaces).isEmpty { m.id = fallbackID }
            var p = ExtensionPackage(folder: folder, manifest: m, problem: nil)
            if !FileManager.default.fileExists(atPath: p.script.path) { p.problem = "\(m.main) is missing" }
            return p
        } catch {
            let why = ConfigCheck.problem(in: data, json: true) ?? "manifest.json has no \"name\""
            return .init(folder: folder, manifest: .init(id: fallbackID, name: fallbackID), problem: "manifest.json: \(why)")
        }
    }

    /// Needs a newer version of the app than `appVersion`.
    public func needsNewerApp(than appVersion: String) -> Bool {
        guard let min = manifest.minAppVersion, !min.isEmpty else { return false }
        return UpdateCheck.isNewer(min, than: appVersion)
    }
}

public enum ExtensionStoreError: Error, Equatable, LocalizedError {
    case notAnExtension(String), cantUnpack
    public var errorDescription: String? {
        switch self {
        case let .notAnExtension(why): return why
        case .cantUnpack: return "The archive couldn't be unpacked."
        }
    }
}

/// The extensions folder (AppFolders.userData/extensions): listing, installing, removing.
public struct ExtensionStore {
    public let folder: URL
    public init(folder: URL = AppFolders.userData.appendingPathComponent("extensions", isDirectory: true)) { self.folder = folder }

    /// Every extension folder, by name.
    public func packages() -> [ExtensionPackage] {
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(ExtensionPackage.read)
            .sorted { $0.manifest.name.localizedCaseInsensitiveCompare($1.manifest.name) == .orderedAscending }
    }

    /// Names, sizes and dates of every file, so a hand change anywhere shows.
    public func signature() -> String {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { return "" }
        var parts: [String] = []
        for case let u as URL in e {
            let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            parts.append("\(u.path):\(v?.fileSize ?? -1):\(v?.contentModificationDate?.timeIntervalSince1970 ?? 0)")
        }
        return parts.sorted().joined(separator: "|")
    }

    /// Installs from an extension folder, a single .js file (its own extension, named after the file) or a .zip
    /// holding either. Replaces an installed copy with the same id. Returns the installed package.
    @discardableResult
    public func install(from source: URL) throws -> ExtensionPackage {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let staging = fm.temporaryDirectory.appendingPathComponent("text-editor-ext-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        var root = source
        switch source.pathExtension.lowercased() {
        case "zip":
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            p.arguments = ["-x", "-k", source.path, staging.path]
            try p.run(); p.waitUntilExit()
            guard p.terminationStatus == 0 else { throw ExtensionStoreError.cantUnpack }
            let found = Self.firstManifestFolder(in: staging)
            if let found { root = found }
            else if let js = ((try? fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)) ?? []).first(where: { $0.pathExtension == "js" }) {
                root = try Self.wrap(script: js, in: staging)
            } else { throw ExtensionStoreError.notAnExtension("The archive holds no manifest.json or .js file.") }
        case "js":
            root = try Self.wrap(script: source, in: staging)
        default:
            break
        }
        let package = ExtensionPackage.read(root)
        if let why = package.problem { throw ExtensionStoreError.notAnExtension(why) }
        let target = folder.appendingPathComponent(Self.folderName(for: package.id), isDirectory: true)
        // The same id in another folder (installed by hand) is replaced too.
        for old in packages() where old.id == package.id { try? fm.removeItem(at: old.folder) }
        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.copyItem(at: root, to: target)
        return ExtensionPackage.read(target)
    }

    public func remove(_ p: ExtensionPackage) throws {
        try FileManager.default.removeItem(at: p.folder)
    }

    /// A lone script becomes a folder with a generated manifest.
    static func wrap(script: URL, in staging: URL) throws -> URL {
        let name = script.deletingPathExtension().lastPathComponent
        let dir = staging.appendingPathComponent("wrapped-\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: script, to: dir.appendingPathComponent("main.js"))
        let m = ExtensionManifest(id: folderName(for: name), name: name)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(m).write(to: dir.appendingPathComponent(ExtensionPackage.manifestName))
        return dir
    }

    static func firstManifestFolder(in dir: URL) -> URL? {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return nil }
        for case let u as URL in e where u.lastPathComponent == ExtensionPackage.manifestName && !u.path.contains("__MACOSX") {
            return u.deletingLastPathComponent()
        }
        return nil
    }

    /// A folder name from an id (characters Finder or the shell trip over become "-").
    public static func folderName(for id: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>| ").union(.controlCharacters)
        let s = String(id.unicodeScalars.map { bad.contains($0) ? "-" : Character($0) })
        return s.isEmpty ? "extension" : s
    }
}

extension KeyBinding {
    /// A shortcut written as text in an extension ("cmd+shift+J", "ctrl+alt+F5", "⌘⇧J"). nil when it isn't one.
    public static func parse(_ text: String) -> KeyBinding? {
        var mods: UInt = 0
        var s = text.trimmingCharacters(in: .whitespaces)
        for (sym, m) in [("⌘", KeyMods.command), ("⇧", KeyMods.shift), ("⌥", KeyMods.option), ("⌃", KeyMods.control)] where s.contains(sym) {
            mods |= m; s = s.replacingOccurrences(of: sym, with: "+")
        }
        let parts = s.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let last = parts.last else { return nil }
        for p in parts.dropLast() {
            switch p.lowercased() {
            case "cmd", "command", "meta": mods |= KeyMods.command
            case "shift": mods |= KeyMods.shift
            case "alt", "option", "opt": mods |= KeyMods.option
            case "ctrl", "control": mods |= KeyMods.control
            default: return nil
            }
        }
        let named: [String: String] = ["up": SpecialKey.up, "down": SpecialKey.down, "left": SpecialKey.left, "right": SpecialKey.right,
                                       "home": SpecialKey.home, "end": SpecialKey.end, "pageup": SpecialKey.pageUp, "pagedown": SpecialKey.pageDown,
                                       "delete": SpecialKey.forwardDelete, "backspace": SpecialKey.backspace, "tab": SpecialKey.tab,
                                       "enter": SpecialKey.returnKey, "return": SpecialKey.returnKey, "escape": SpecialKey.escape, "esc": SpecialKey.escape,
                                       "space": " "]
        let l = last.lowercased()
        let key: String
        if let n = named[l] { key = n }
        else if l.count >= 2, l.first == "f", let n = Int(l.dropFirst()), (1...20).contains(n) { key = SpecialKey.f(n) }
        else if last.count == 1 { key = l }
        else { return nil }
        guard mods != 0 || key.unicodeScalars.first.map({ $0.value >= 0xF700 }) == true else { return nil }
        return KeyBinding(key: key, modifiers: mods)
    }
}
