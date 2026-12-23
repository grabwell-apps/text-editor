import Foundation

/// One entry of the Language menu: lexer, keyword lists, what each lexer style means, comment syntax.
public struct Language: Codable, Hashable, Sendable {
    /// Hidden language holding the colours of script inside HTML ("JavaScript (embedded)" in the Style Configurator).
    public static let embeddedJS = "embeddedjsnotinmenu"
    /// MS-DOS Style (.nfo): text read as OEM-US (CP437), drawn in a box-drawing font.
    public static let msDOS = "msdosstyle"
    public struct Style: Codable, Hashable, Sendable {
        public var meaning: String; public var bold: Bool; public var italic: Bool; public var label: String?
    }
    public struct Comments: Codable, Hashable, Sendable { public var line: String; public var start: String; public var end: String }
    public var id: String
    public var name: String
    public var extensions: [String]
    public var lexer: String
    public var keywords: [String]
    public var styles: [String: Style]
    public var comments: Comments
    public var hidden: Bool
}

/// The language table (Resources/Languages.json) and how a file's language is chosen.
public final class LanguageCatalog: @unchecked Sendable {
    public let languages: [Language]
    private let byExtension: [String: Language]
    /// User-defined languages (ahead of built-in languages for their extensions). Set by the app.
    public private(set) var userLanguages: [Language] = []
    private var darkUserIDs: Set<String> = []
    private var userByExtension: [String: [Language]] = [:]
    /// Extra extensions per language (Style Configurator › User ext.), checked before the built-in table.
    private var extraByExtension: [String: Language] = [:]
    /// In dark appearance the dark-mode twin of a UDL wins for a shared extension.
    public var preferDarkVariants = false

    public init(languages: [Language]) {
        self.languages = languages
        var map: [String: Language] = [:]
        for l in languages where !l.hidden { for e in l.extensions where map[e] == nil { map[e] = l } }
        byExtension = map
    }

    public convenience init(contentsOf url: URL) throws {
        struct File: Decodable { var languages: [Language] }
        self.init(languages: try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).languages)
    }

    /// Finds Languages.json: next to the app's resources, or in the source tree when run from `swift run`/tests.
    public static func load() -> LanguageCatalog {
        var candidates: [URL] = []
        if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent("Languages.json")) }
        if let env = ProcessInfo.processInfo.environment["TEXT_EDITOR_RESOURCES"] { candidates.append(URL(fileURLWithPath: env).appendingPathComponent("Languages.json")) }
        // Source tree (tests, `swift run`): debug builds only, so a release app carries no build-machine paths.
        #if DEBUG
        candidates.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/Languages.json").standardizedFileURL)
        #endif
        for c in candidates { if let cat = try? LanguageCatalog(contentsOf: c) { return cat } }
        return LanguageCatalog(languages: [])
    }

    public var normalText: Language {
        languages.first { $0.id == "normal" } ??
            Language(id: "normal", name: "None (Normal Text)", extensions: ["txt"], lexer: "null", keywords: [], styles: [:],
                     comments: .init(line: "", start: "", end: ""), hidden: false)
    }

    public func language(id: String) -> Language? {
        if id.hasPrefix(UserLanguage.idPrefix) { return userLanguages.first { $0.id == id } }
        return languages.first { $0.id == id }
    }

    public func setUserLanguages(_ list: [UserLanguage]) {
        userLanguages = list.map(\.language)
        darkUserIDs = Set(list.filter(\.darkModeTheme).map { $0.language.id })
        userByExtension = [:]
        for l in userLanguages { for e in l.extensions { userByExtension[e, default: []].append(l) } }
    }

    /// Language id → space-separated extra extensions.
    public func setExtraExtensions(_ map: [String: String]) {
        extraByExtension = [:]
        for (id, list) in map {
            guard let l = language(id: id) else { continue }
            for e in list.split(whereSeparator: { $0 == " " || $0 == ";" || $0 == "," }) {
                let ext = e.trimmingCharacters(in: CharacterSet(charactersIn: ".*")).lowercased()
                if !ext.isEmpty && extraByExtension[ext] == nil { extraByExtension[ext] = l }
            }
        }
    }

    private func lookup(_ ext: String) -> Language? {
        if let list = userByExtension[ext], !list.isEmpty {
            return list.first { darkUserIDs.contains($0.id) == preferDarkVariants } ?? list[0]
        }
        return extraByExtension[ext] ?? byExtension[ext]
    }

    /// Menu entries: Normal Text first, then the rest alphabetically.
    public var menuLanguages: [Language] {
        let visible = languages.filter { !$0.hidden && $0.id != "normal" }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return [normalText] + visible
    }

    /// By file name or extension first, then from the first line (shebang, XML/HTML/PHP opening), else the default.
    public func detect(fileName: String, firstLine: String, fallback: Language? = nil) -> Language {
        let lower = fileName.lowercased()
        if let id = Self.specialNames[lower], let l = language(id: id) { return l }
        if let l = lookup(lower) { return l }                                        // names like "makefile", ".bashrc"
        if lower.hasPrefix("."), let l = lookup(String(lower.dropFirst())) { return l }
        if let dot = lower.lastIndex(of: "."), let l = lookup(String(lower[lower.index(after: dot)...])) { return l }
        if let l = detect(firstLine: firstLine) { return l }
        return fallback ?? normalText
    }

    /// Whole file names that identify a language without an extension.
    static let specialNames: [String: String] = ["makefile": "makefile", "gnumakefile": "makefile", "cmakelists.txt": "cmake",
                                                 "rakefile": "ruby", "gemfile": "ruby", "sconstruct": "python", "sconscript": "python"]

    public func detect(firstLine: String) -> Language? {
        let line = firstLine.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("#!") {
            let interpreters: [(String, String)] = [("python", "python"), ("bash", "shell"), ("/sh", "shell"), ("zsh", "shell"),
                                                    ("perl", "perl"), ("ruby", "ruby"), ("php", "php"), ("node", "javascript"),
                                                    ("lua", "lua"), ("tclsh", "tcl"), ("pwsh", "powershell"), ("raku", "raku")]
            for (needle, id) in interpreters where line.contains(needle) { if let l = language(id: id) { return l } }
        }
        let lower = line.lowercased()
        if lower.hasPrefix("<?xml") { return language(id: "xml") }
        if lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") { return language(id: "html") }
        if lower.hasPrefix("<?php") { return language(id: "php") }
        return nil
    }
}
