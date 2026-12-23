import Foundation

/// Interface text (M9). Every string a user reads goes through `L(…)` (or a builder that calls it, such as the menu
/// builder), keyed by its English text in Resources/Localizable.xcstrings. A translation is an added language in that
/// catalog; until one exists the English key is shown. Interpolations become `%@` in the key, so
/// `L("Load \(name) failed")` looks up "Load %@ failed" and fills in the name.
public struct UIText: ExpressibleByStringInterpolation, CustomStringConvertible, Sendable {
    public let key: String
    public let args: [String]
    /// Verbatim text (a file name, a language name): shown as is, never looked up.
    let verbatim: Bool

    public init(stringLiteral value: String) { key = value.replacingOccurrences(of: "%", with: "%%"); args = []; verbatim = false }
    public init(stringInterpolation s: StringInterpolation) { key = s.key; args = s.args; verbatim = false }
    public init(verbatim text: String) { key = text; args = []; verbatim = true }
    /// A key built elsewhere (a menu title passed as a String).
    public init(key: String) { self.key = key; args = []; verbatim = false }

    public struct StringInterpolation: StringInterpolationProtocol, Sendable {
        var key = "", args: [String] = []
        public init(literalCapacity: Int, interpolationCount: Int) {}
        public mutating func appendLiteral(_ literal: String) { key += literal.replacingOccurrences(of: "%", with: "%%") }
        public mutating func appendInterpolation<T>(_ value: T) { key += "%@"; args.append(String(describing: value)) }
    }

    /// The text in the chosen language.
    public var resolved: String {
        if verbatim { return key }
        let format = Localization.lookup(key)
        if args.isEmpty { return format.replacingOccurrences(of: "%%", with: "%") }
        return String(format: format, locale: Localization.locale, arguments: args.map { $0 as NSString as CVarArg })
    }
    public var description: String { resolved }
}

/// The text of `t` in the interface language.
public func L(_ t: UIText) -> String { t.resolved }

public enum Localization {
    /// The bundle holding the chosen language's Localizable.strings (the app's own choice of system languages
    /// unless -L or Preferences picked one).
    public private(set) static var bundle: Bundle = .main
    public private(set) static var language: String?
    public static var locale: Locale { language.map { Locale(identifier: $0) } ?? .current }
    /// Self-tests: keys asked for that the bundle doesn't have, when recording.
    public static var recordMisses = false
    public private(set) static var misses: Set<String> = []

    static func lookup(_ key: String) -> String {
        let s = bundle.localizedString(forKey: key, value: "\u{1}", table: "Localizable")
        if s == "\u{1}" {
            if recordMisses { misses.insert(key) }
            return key
        }
        return s
    }

    /// The .lproj name for a Notepad++-style language code (-L): "fr", "zh-CN" → "zh-Hans", "pt_BR" → "pt-BR".
    public static func lprojName(for code: String) -> String {
        let c = code.replacingOccurrences(of: "_", with: "-")
        switch c.lowercased() {
        case "zh-cn", "zh-sg", "zh-hans": return "zh-Hans"
        case "zh-tw", "zh-hk", "zh-hant": return "zh-Hant"
        default:
            let parts = c.split(separator: "-")
            guard parts.count == 2 else { return c.lowercased() }
            return "\(parts[0].lowercased())-\(parts[1].uppercased())"
        }
    }

    /// The languages the app has text for: the catalog's languages compiled into the app (English always).
    public static func available(in folders: [URL] = searchFolders) -> [String] {
        var out: Set<String> = ["en"]
        for f in folders {
            for u in (try? FileManager.default.contentsOfDirectory(at: f, includingPropertiesForKeys: nil)) ?? [] where u.pathExtension == "lproj" {
                let name = u.deletingPathExtension().lastPathComponent
                if name != "Base", FileManager.default.fileExists(atPath: u.appendingPathComponent("Localizable.strings").path) { out.insert(name) }
            }
        }
        return out.sorted()
    }

    /// A folder a language was picked from (tests) counts as one of the places with languages.
    private static var pickedFolder: URL?

    public static var searchFolders: [URL] {
        var f: [URL] = pickedFolder.map { [$0] } ?? []
        if let r = Bundle.main.resourceURL { f.append(r) }
        if let env = ProcessInfo.processInfo.environment["TEXT_EDITOR_RESOURCES"] { f.append(URL(fileURLWithPath: env)) }
        return f
    }

    /// Uses `code` for the interface (-L or the Preferences choice); nil or "" goes back to the system's choice.
    /// Returns false when the app has no text in that language (English is then shown).
    @discardableResult
    public static func select(_ code: String?, in folders: [URL] = searchFolders) -> Bool {
        guard let code, !code.isEmpty else { bundle = .main; language = nil; pickedFolder = nil; return true }
        let name = lprojName(for: code)
        for f in folders {
            let dir = f.appendingPathComponent("\(name).lproj")
            if let b = Bundle(path: dir.path), FileManager.default.fileExists(atPath: dir.appendingPathComponent("Localizable.strings").path) {
                bundle = b; language = name
                pickedFolder = f == Bundle.main.resourceURL ? nil : f
                return true
            }
        }
        bundle = .main; language = name == "en" ? "en" : nil
        return name == "en"
    }

    /// Self-tests: a bundle made on the fly.
    public static func use(bundle b: Bundle, language l: String) { bundle = b; language = l }
}
