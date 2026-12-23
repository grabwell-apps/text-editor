import Foundation

/// One style's settings in a theme. Every field may be left out, meaning "inherit": colours, font and size from
/// Global Styles › Default Style; bold/italic/underline from the language's own defaults.
public struct StyleSpec: Codable, Equatable, Hashable, Sendable {
    public var fg: Int?
    public var bg: Int?
    public var font: String?
    public var size: Int?
    /// Bold 1, italic 2, underline 4.
    public var fontStyle: Int?

    public init(fg: Int? = nil, bg: Int? = nil, font: String? = nil, size: Int? = nil, fontStyle: Int? = nil) {
        self.fg = fg; self.bg = bg; self.font = font; self.size = size; self.fontStyle = fontStyle
    }

    enum CodingKeys: String, CodingKey { case fg, bg, font, size, fontStyle = "style" }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        fg = try c.decodeIfPresent(String.self, forKey: .fg).flatMap(Self.parseHex)
        bg = try c.decodeIfPresent(String.self, forKey: .bg).flatMap(Self.parseHex)
        font = try c.decodeIfPresent(String.self, forKey: .font).flatMap { $0.isEmpty ? nil : $0 }
        size = try c.decodeIfPresent(Int.self, forKey: .size)
        fontStyle = try c.decodeIfPresent(Int.self, forKey: .fontStyle)
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(fg.map(Self.hex), forKey: .fg)
        try c.encodeIfPresent(bg.map(Self.hex), forKey: .bg)
        try c.encodeIfPresent(font, forKey: .font)
        try c.encodeIfPresent(size, forKey: .size)
        try c.encodeIfPresent(fontStyle, forKey: .fontStyle)
    }
    public static func hex(_ v: Int) -> String { String(format: "#%06X", v & 0xFFFFFF) }
    public static func parseHex(_ s: String) -> Int? { Int(s.hasPrefix("#") ? String(s.dropFirst()) : s, radix: 16) }

    public var isEmpty: Bool { fg == nil && bg == nil && font == nil && size == nil && fontStyle == nil }
    /// `other`'s fields where set, else ours.
    public func overlaid(by other: StyleSpec?) -> StyleSpec {
        guard let o = other else { return self }
        return StyleSpec(fg: o.fg ?? fg, bg: o.bg ?? bg, font: o.font ?? font, size: o.size ?? size, fontStyle: o.fontStyle ?? fontStyle)
    }
}

/// A style with nothing left to inherit.
public struct ResolvedStyle: Equatable, Sendable {
    public var fg: Int, bg: Int, font: String, size: Int
    public var bold: Bool, italic: Bool, underline: Bool
    public init(fg: Int, bg: Int, font: String, size: Int, bold: Bool, italic: Bool, underline: Bool) {
        self.fg = fg; self.bg = bg; self.font = font; self.size = size; self.bold = bold; self.italic = italic; self.underline = underline
    }
}

/// Global Styles: the theme's non-language colours (Style Configurator › Global Styles).
public struct GlobalStyle: Sendable {
    public struct Uses: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let fg = Uses(rawValue: 1), bg = Uses(rawValue: 2), font = Uses(rawValue: 4)
        public static let both: Uses = [.fg, .bg], all: Uses = [.fg, .bg, .font]
    }
    public let id: String
    /// The label in the Style Configurator, which is also the style's name in Notepad++ theme files.
    public let label: String
    public let uses: Uses
    /// The Preferences page that owns the setting this colour belongs to (the "Go to settings" link), if any.
    public let settingsPage: String?

    public static let all: [GlobalStyle] = {
        func g(_ id: String, _ label: String, _ uses: Uses, _ page: String? = nil) -> GlobalStyle {
            GlobalStyle(id: id, label: label, uses: uses, settingsPage: page)
        }
        var list = [
            g("default", "Default Style", .all), g("indentGuide", "Indent guideline style", .both),
            g("braceHighlight", "Brace highlight style", .all), g("badBrace", "Bad brace colour", .all),
            g("currentLine", "Current line background colour", .bg, "Editing 1"),
            g("selection", "Selected text colour", .both), g("multiSelection", "Multi-selected text color", .bg, "Editing 2"),
            g("caret", "Caret colour", .fg, "Editing 1"), g("multiCaret", "Multi-edit carets color", .fg, "Editing 2"),
            g("edge", "Edge colour", .fg, "Margins/Border/Edge"), g("lineNumber", "Line number margin", .both, "Margins/Border/Edge"),
            g("bookmarkMargin", "Bookmark margin", .bg, "Margins/Border/Edge"),
            g("changeHistoryMargin", "Change History margin", .bg, "Margins/Border/Edge"),
            g("changeModified", "Change History modified", .both, "Margins/Border/Edge"),
            g("changeRevertModified", "Change History revert modified", .both, "Margins/Border/Edge"),
            g("changeRevertOrigin", "Change History revert origin", .both, "Margins/Border/Edge"),
            g("changeSaved", "Change History saved", .both, "Margins/Border/Edge"),
            g("fold", "Fold", .both, "Margins/Border/Edge"), g("foldActive", "Fold active", .fg, "Margins/Border/Edge"),
            g("foldMargin", "Fold margin", .both, "Margins/Border/Edge"), g("whitespace", "White space symbol", .fg),
            g("smartHighlight", "Smart Highlighting", .bg, "Highlighting"), g("findMark", "Find Mark Style", .bg),
            g("findNotFound", "Find status: Not found", .fg), g("findMessage", "Find status: Message", .fg),
            g("findEndReached", "Find status: Search end reached", .fg),
        ]
        list += (1...5).map { g("mark\($0)", "Mark Style \($0)", .bg, "Highlighting") }
        list += [
            g("incrementalAll", "Find matches highlight all", .bg), g("tagMatch", "Tags match highlighting", .bg, "Highlighting"),
            g("tagAttribute", "Tags attribute", .bg, "Highlighting"),
            g("tabFocused", "Active tab focused indicator", .fg, "Tab Bar"), g("tabUnfocused", "Active tab unfocused indicator", .fg, "Tab Bar"),
            g("tabText", "Active tab text", .fg, "Tab Bar"), g("inactiveTabs", "Inactive tabs", .both, "Tab Bar"),
        ]
        list += (1...5).map { g("tabColor\($0)", "Tab color \($0)", .bg) }
        list += (1...5).map { g("tabColorDark\($0)", "Tab color dark mode \($0)", .bg) }
        list += [
            g("urlHovered", "URL hovered", .fg, "Cloud & Link"), g("documentMap", "Document map", .both),
            g("eolColor", "EOL custom color", .fg, "Editing 2"), g("nonPrinting", "Non-printing characters custom color", .fg, "Editing 2"),
            g("globalOverride", "Global override", .all),
        ]
        return list
    }()
    public static func named(_ id: String) -> GlobalStyle? { all.first { $0.id == id } }
}

/// The styles of the Search results panel ("Search result" in the Style Configurator).
public enum SearchResultStyle {
    public static let languageID = "searchResult"
    public static let labels: [(Int, String)] = [(1, "Search Header"), (2, "File Header"), (3, "Line Number"), (4, "Hit Word"),
                                                (5, "Current line background colour")]
}

/// Global override switches (Style Configurator › Global Styles › Global override).
public struct OverrideFlags: OptionSet, Codable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let fg = OverrideFlags(rawValue: 1), bg = OverrideFlags(rawValue: 2), font = OverrideFlags(rawValue: 4),
                      size = OverrideFlags(rawValue: 8), bold = OverrideFlags(rawValue: 16), italic = OverrideFlags(rawValue: 32),
                      underline = OverrideFlags(rawValue: 64)
    public static let labels: [(OverrideFlags, String)] = [(.fg, "Enable global foreground colour"), (.bg, "Enable global background colour"),
        (.font, "Enable global font"), (.size, "Enable global font size"), (.bold, "Enable global bold font style"),
        (.italic, "Enable global italic font style"), (.underline, "Enable global underline font style")]
}

/// A colour theme: our own JSON format. Languages are coloured by what each style means (a palette), and any
/// language style can be set individually on top of that.
public struct ThemeData: Codable, Equatable, Sendable {
    public var name: String
    public var dark: Bool
    /// By style meaning: comment, commentDoc, keyword, keyword2, string, character, number, operator, preprocessor,
    /// error, tag, attribute, label, regex, identifier, default.
    public var palette: [String: StyleSpec]
    public var globals: [String: StyleSpec]
    /// Language id → lexer style number → settings that replace the palette's.
    public var languages: [String: [String: StyleSpec]]
    /// Language id → extra extensions (space-separated, no dots).
    public var userExtensions: [String: String]
    /// Language id → keyword set index → extra words.
    public var userKeywords: [String: [String: String]]

    public init(name: String, dark: Bool, palette: [String: StyleSpec] = [:], globals: [String: StyleSpec] = [:],
                languages: [String: [String: StyleSpec]] = [:], userExtensions: [String: String] = [:],
                userKeywords: [String: [String: String]] = [:]) {
        self.name = name; self.dark = dark; self.palette = palette; self.globals = globals
        self.languages = languages; self.userExtensions = userExtensions; self.userKeywords = userKeywords
    }

    enum CodingKeys: String, CodingKey { case name, dark, palette, globals, languages, userExtensions, userKeywords }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        dark = try c.decodeIfPresent(Bool.self, forKey: .dark) ?? false
        palette = try c.decodeIfPresent([String: StyleSpec].self, forKey: .palette) ?? [:]
        globals = try c.decodeIfPresent([String: StyleSpec].self, forKey: .globals) ?? [:]
        languages = try c.decodeIfPresent([String: [String: StyleSpec]].self, forKey: .languages) ?? [:]
        userExtensions = try c.decodeIfPresent([String: String].self, forKey: .userExtensions) ?? [:]
        userKeywords = try c.decodeIfPresent([String: [String: String]].self, forKey: .userKeywords) ?? [:]
    }

    /// Default Style with every field filled in.
    public var defaultStyle: ResolvedStyle {
        let d = globals["default"] ?? StyleSpec()
        let fs = d.fontStyle ?? 0
        return ResolvedStyle(fg: d.fg ?? (dark ? 0xD6D8DC : 0x1F2328), bg: d.bg ?? (dark ? 0x1E1F22 : 0xFFFFFF),
                             font: d.font ?? "Menlo", size: d.size ?? 13, bold: fs & 1 != 0, italic: fs & 2 != 0, underline: fs & 4 != 0)
    }

    /// The palette's settings for a language style, before any per-language setting.
    public func paletteSpec(meaning: String, bold: Bool, italic: Bool) -> StyleSpec {
        var s = palette[meaning] ?? StyleSpec()
        if s.fontStyle == nil { s.fontStyle = (bold ? 1 : 0) | (italic ? 2 : 0) }
        return s
    }

    /// What a language style looks like: Default Style, then the palette (or the language's own setting), then
    /// Global override where switched on.
    public func resolve(language: String, style: Int, meaning: String, bold: Bool, italic: Bool,
                        override flags: OverrideFlags = []) -> ResolvedStyle {
        let base = defaultStyle
        let spec = paletteSpec(meaning: meaning, bold: bold, italic: italic).overlaid(by: languages[language]?[String(style)])
        var fs = spec.fontStyle ?? 0
        var r = ResolvedStyle(fg: spec.fg ?? base.fg, bg: spec.bg ?? base.bg, font: spec.font ?? base.font,
                              size: spec.size ?? base.size, bold: false, italic: false, underline: false)
        if !flags.isEmpty, let o = globals["globalOverride"] {
            if flags.contains(.fg), let v = o.fg { r.fg = v }
            if flags.contains(.bg), let v = o.bg { r.bg = v }
            if flags.contains(.font), let v = o.font { r.font = v }
            if flags.contains(.size), let v = o.size { r.size = v }
            let ofs = o.fontStyle ?? 0
            if flags.contains(.bold) { fs = (fs & ~1) | (ofs & 1) }
            if flags.contains(.italic) { fs = (fs & ~2) | (ofs & 2) }
            if flags.contains(.underline) { fs = (fs & ~4) | (ofs & 4) }
        }
        r.bold = fs & 1 != 0; r.italic = fs & 2 != 0; r.underline = fs & 4 != 0
        return r
    }

    /// A global colour, or `fallback` when the theme leaves it out.
    public func globalFG(_ id: String, _ fallback: Int) -> Int { globals[id]?.fg ?? fallback }
    public func globalBG(_ id: String, _ fallback: Int) -> Int { globals[id]?.bg ?? fallback }

    public func json() throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }
}

// MARK: - Notepad++ theme files

extension ThemeData {
    /// Lexer names used in Notepad++ theme files that differ from the app's language ids.
    public static let nppLexerAliases: [String: String] = [
        "asm": "assembly", "avs": "avisynth", "bash": "shell", "cs": "csharp", "escseq": "escapesequenceansi",
        "fcST": "structuredtext", "fortran": "fortranfreeform", "fortran77": "fortranfixedform", "ihex": "intelhex",
        "ini": "inifile", "inno": "innosetup", "javascript.js": "javascript", "javascript": "embeddedjsnotinmenu",
        "kix": "kixtart", "mssql": "microsofttransactsql", "nfo": "msdosstyle", "objc": "objectivec", "props": "properties",
        "rc": "resourcefile", "srec": "srecord", "tehex": "tektronixextendedhex", "vb": "visualbasic",
    ]
    /// Keyword classes of Notepad++ theme files, in keyword-set order.
    static let keywordClasses = ["instre1", "instre2", "type1", "type2", "type3", "type4", "type5", "type6", "type7"]
    /// Search results styles in Notepad++ theme files (lexer "searchResult") by style number.
    static let nppSearchStyles: [Int: Int] = [1: 1, 2: 2, 3: 3, 4: 4, 6: 5]

    /// Reads a Notepad++ theme (stylers) file the user has. Languages the app doesn't have are skipped.
    public static func readNotepadPlusPlus(xml data: Data, name: String, knownLanguages: Set<String>) throws -> ThemeData {
        let doc = try XMLDocument(data: data, options: [])
        func attr(_ e: XMLElement, _ n: String) -> String? { e.attribute(forName: n)?.stringValue }
        func spec(_ e: XMLElement) -> StyleSpec {
            // colorStyle: 1 = foreground used, 2 = background used; absent = both.
            let cs = attr(e, "colorStyle").flatMap { Int($0) } ?? 3
            var s = StyleSpec()
            if cs & 1 != 0 { s.fg = attr(e, "fgColor").flatMap { Int($0, radix: 16) } }
            if cs & 2 != 0 { s.bg = attr(e, "bgColor").flatMap { Int($0, radix: 16) } }
            if let f = attr(e, "fontName"), !f.isEmpty { s.font = f }
            if let z = attr(e, "fontSize").flatMap({ Int($0) }), z > 0 { s.size = z }
            if let fs = attr(e, "fontStyle").flatMap({ Int($0) }) { s.fontStyle = fs }
            return s
        }
        var t = ThemeData(name: name, dark: false)
        for e in try doc.nodes(forXPath: "//GlobalStyles/WidgetStyle").compactMap({ $0 as? XMLElement }) {
            guard let label = attr(e, "name"), let g = GlobalStyle.all.first(where: { $0.label.caseInsensitiveCompare(label) == .orderedSame }) else { continue }
            var s = spec(e)
            if g.id != "default" && g.id != "globalOverride" && !g.uses.contains(.font) { s.font = nil; s.size = nil }
            t.globals[g.id] = s
        }
        for lex in try doc.nodes(forXPath: "//LexerStyles/LexerType").compactMap({ $0 as? XMLElement }) {
            guard let raw = attr(lex, "name") else { continue }
            let id = nppLexerAliases[raw] ?? raw
            let styles = lex.elements(forName: "WordsStyle")
            if id == SearchResultStyle.languageID {
                for w in styles { if let n = attr(w, "styleID").flatMap({ Int($0) }), let ours = nppSearchStyles[n] { t.languages[id, default: [:]][String(ours)] = spec(w) } }
                continue
            }
            guard knownLanguages.contains(id) else { continue }
            if let ext = attr(lex, "ext"), !ext.trimmingCharacters(in: .whitespaces).isEmpty { t.userExtensions[id] = ext }
            for w in styles {
                guard let n = attr(w, "styleID").flatMap({ Int($0) }) else { continue }
                t.languages[id, default: [:]][String(n)] = spec(w)
                if let cls = attr(w, "keywordClass"), let k = keywordClasses.firstIndex(of: cls),
                   let words = w.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty {
                    t.userKeywords[id, default: [:]][String(k)] = words
                }
            }
        }
        let bg = t.globals["default"]?.bg ?? 0xFFFFFF
        let lum = 0.299 * Double((bg >> 16) & 0xFF) + 0.587 * Double((bg >> 8) & 0xFF) + 0.114 * Double(bg & 0xFF)
        t.dark = lum < 128
        return t
    }
}

// MARK: - Theme files on disk

/// The app's bundled themes (Resources/Themes) plus the user's own folder, where a theme with the same name as a
/// bundled one replaces it (that's how edits to a bundled theme are kept).
public final class ThemeStore: @unchecked Sendable {
    public let userFolder: URL
    private let bundledFolder: URL?
    private let knownLanguages: Set<String>
    public private(set) var bundled: [String: ThemeData] = [:]
    public private(set) var user: [String: ThemeData] = [:]
    /// User theme files that couldn't be read, for a warning.
    public private(set) var failed: [URL] = []

    public init(userFolder: URL = AppFolders.userData.appendingPathComponent("themes"),
                bundledFolder: URL? = Resources.url("Themes"), knownLanguages: Set<String>) {
        self.userFolder = userFolder
        self.bundledFolder = bundledFolder
        self.knownLanguages = knownLanguages
        reload()
    }

    public static let defaultLight = "Default", defaultDark = "Default Dark"

    public func reload() {
        bundled = [:]; user = [:]; failed = []
        let fm = FileManager.default
        if let b = bundledFolder, let items = try? fm.contentsOfDirectory(at: b, includingPropertiesForKeys: nil) {
            for u in items where u.pathExtension == "json" {
                if let d = try? Data(contentsOf: u), let t = try? JSONDecoder().decode(ThemeData.self, from: d) { bundled[t.name] = t }
            }
        }
        if let items = try? fm.contentsOfDirectory(at: userFolder, includingPropertiesForKeys: nil) {
            // XML first, so a JSON copy saved from the app wins over the file it came from.
            for u in items.sorted(by: { ($0.pathExtension == "xml" ? 0 : 1, $0.lastPathComponent) < ($1.pathExtension == "xml" ? 0 : 1, $1.lastPathComponent) }) {
                let name = u.deletingPathExtension().lastPathComponent
                switch u.pathExtension.lowercased() {
                case "json":
                    if let d = try? Data(contentsOf: u), var t = try? JSONDecoder().decode(ThemeData.self, from: d) { t.name = name; user[name] = t }
                    else { failed.append(u) }
                case "xml":
                    if let d = try? Data(contentsOf: u), let t = try? ThemeData.readNotepadPlusPlus(xml: d, name: name, knownLanguages: knownLanguages) { user[name] = t }
                    else { failed.append(u) }
                default: break
                }
            }
        }
    }

    /// Theme names for the chooser: Default first, then the rest alphabetically.
    public var names: [String] {
        let all = Set(bundled.keys).union(user.keys)
        return all.sorted { a, b in
            if a == Self.defaultLight { return true }; if b == Self.defaultLight { return false }
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }
    }
    public func theme(named n: String) -> ThemeData? { user[n] ?? bundled[n] }
    public func isBundled(_ n: String) -> Bool { bundled[n] != nil }
    /// A bundled theme the user has changed (Reset brings back the original).
    public func isModifiedBundled(_ n: String) -> Bool { bundled[n] != nil && user[n] != nil }

    public func save(_ t: ThemeData) throws {
        try FileManager.default.createDirectory(at: userFolder, withIntermediateDirectories: true)
        try t.json().write(to: userFolder.appendingPathComponent(t.name + ".json"), options: .atomic)
        user[t.name] = t
    }

    /// Removes the user's copy of a bundled theme.
    public func reset(_ n: String) {
        guard bundled[n] != nil else { return }
        for ext in ["json", "xml"] { try? FileManager.default.removeItem(at: userFolder.appendingPathComponent(n + "." + ext)) }
        user[n] = nil
    }

    /// Copies theme files (ours or Notepad++'s) into the user folder. Returns the names added; throws on unreadable files.
    public func importFiles(_ urls: [URL]) throws -> [String] {
        try FileManager.default.createDirectory(at: userFolder, withIntermediateDirectories: true)
        var added: [String] = []
        for u in urls {
            let name = u.deletingPathExtension().lastPathComponent
            let d = try Data(contentsOf: u)
            switch u.pathExtension.lowercased() {
            case "json": var t = try JSONDecoder().decode(ThemeData.self, from: d); t.name = name; user[name] = t
            default: user[name] = try ThemeData.readNotepadPlusPlus(xml: d, name: name, knownLanguages: knownLanguages)
            }
            let dest = userFolder.appendingPathComponent(u.lastPathComponent)
            if dest.standardizedFileURL != u.standardizedFileURL {
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.copyItem(at: u, to: dest)
            }
            added.append(name)
        }
        return added
    }
}
