import Foundation

/// A user-defined language (UDL): the fields of the User Defined Language window, read from and written to the
/// UDL XML format Notepad++ users already have (so their files load, and exports work in both apps).
public struct UserLanguage: Codable, Equatable, Sendable {
    public struct Delimiter: Codable, Equatable, Sendable {
        public var open = "", escape = "", close = ""
        public init(open: String = "", escape: String = "", close: String = "") { self.open = open; self.escape = escape; self.close = close }
    }
    /// One Styler: colours (with "inherit" switches), font, decorations, and for comments and delimiters the nesting flags.
    public struct Style: Codable, Equatable, Sendable {
        public var fg = 0x000000, bg = 0xFFFFFF
        public var fgInherit = true, bgInherit = true
        public var font = "", size = 0
        public var bold = false, italic = false, underline = false
        public var nesting = 0
        public init() {}
        public var fontStyle: Int { (bold ? 1 : 0) | (italic ? 2 : 0) | (underline ? 4 : 0) }
    }

    public var name: String
    public var extensions = ""
    public var darkModeTheme = false
    public var ignoreCase = false
    public var allowFoldOfComments = false
    public var foldCompact = false
    /// 0 allow anywhere, 1 force at beginning of line, 2 allow preceding whitespace.
    public var lineCommentPosition = 0
    /// 0 dot, 1 comma, 2 both.
    public var decimalSeparator = 0
    public var prefixMode = [Bool](repeating: false, count: 8)
    public var keywords = [String](repeating: "", count: 8)
    public var operators1 = "", operators2 = ""
    /// Open, middle, close.
    public var foldCode1 = ["", "", ""], foldCode2 = ["", "", ""], foldComment = ["", "", ""]
    public var lineCommentOpen = "", lineCommentContinue = "", lineCommentClose = ""
    public var commentOpen = "", commentClose = ""
    public var numberPrefix1 = "", numberPrefix2 = "", numberExtras1 = "", numberExtras2 = ""
    public var numberSuffix1 = "", numberSuffix2 = "", numberRange = ""
    public var delimiters = [Delimiter](repeating: Delimiter(), count: 8)
    /// Indexed by lexer style (see `styleNames`).
    public var styles = [Style](repeating: Style(), count: 24)

    public init(name: String) { self.name = name }

    /// Style slots in lexer order, with their names in the XML file and in the window.
    public static let styleNames = ["DEFAULT", "COMMENTS", "LINE COMMENTS", "NUMBERS", "KEYWORDS1", "KEYWORDS2", "KEYWORDS3",
        "KEYWORDS4", "KEYWORDS5", "KEYWORDS6", "KEYWORDS7", "KEYWORDS8", "OPERATORS", "FOLDER IN CODE1", "FOLDER IN CODE2",
        "FOLDER IN COMMENT", "DELIMITERS1", "DELIMITERS2", "DELIMITERS3", "DELIMITERS4", "DELIMITERS5", "DELIMITERS6",
        "DELIMITERS7", "DELIMITERS8"]
    public static let styleLabels = ["Default", "Comment", "Comment line", "Numbers", "Keywords 1", "Keywords 2", "Keywords 3",
        "Keywords 4", "Keywords 5", "Keywords 6", "Keywords 7", "Keywords 8", "Operators", "Folding in code 1",
        "Folding in code 2", "Folding in comment", "Delimiter 1", "Delimiter 2", "Delimiter 3", "Delimiter 4",
        "Delimiter 5", "Delimiter 6", "Delimiter 7", "Delimiter 8"]
    /// Nesting check boxes in flag order: Delimiter 1–8, Comment, Comment line, Keyword 1–8, Operators 1, Operators 2, Numbers.
    public static let nestingLabels = (1...8).map { "Delimiter \($0)" } + ["Comment", "Comment line"]
        + (1...8).map { "Keyword \($0)" } + ["Operators 1", "Operators 2", "Numbers"]
    /// Styles whose Styler offers nesting.
    public static func allowsNesting(_ style: Int) -> Bool { style == 1 || style == 2 || (16...23).contains(style) }

    public static let maxCount = 30
    public static let maxNameLength = 63

    // MARK: Field syntax

    /// Splits a field into tokens: whitespace separates them, except inside a `(( … ))` group.
    public static func tokens(_ field: String) -> [String] {
        var out: [String] = []
        let chars = Array(field)
        var i = 0
        while i < chars.count {
            if chars[i].isWhitespace { i += 1; continue }
            if i + 1 < chars.count, chars[i] == "(", chars[i + 1] == "(" {
                // A group runs to the first "))" that ends a token.
                var j = i + 2
                var end: Int?
                while j + 1 < chars.count {
                    if chars[j] == ")" && chars[j + 1] == ")" && (j + 2 == chars.count || chars[j + 2].isWhitespace) { end = j + 2; break }
                    j += 1
                }
                if let end { out.append(String(chars[i..<end])); i = end; continue }
            }
            var j = i
            while j < chars.count && !chars[j].isWhitespace { j += 1 }
            out.append(String(chars[i..<j]))
            i = j
        }
        return out
    }

    /// Keyword-style tokens: words, plus `"multi word"` (whitespace may include line breaks) and `'multi word'` (one line).
    public static func wordTokens(_ field: String) -> [String] {
        var out: [String] = []
        let chars = Array(field)
        var i = 0
        while i < chars.count {
            if chars[i].isWhitespace { i += 1; continue }
            let q = chars[i]
            if q == "\"" || q == "'", let close = chars[(i + 1)...].firstIndex(of: q), close > i + 1 {
                let inner = String(chars[(i + 1)..<close]).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if !inner.isEmpty { out.append(String(q) + inner) }
                i = close + 1
                continue
            }
            var j = i
            while j < chars.count && !chars[j].isWhitespace { j += 1 }
            out.append(String(chars[i..<j]))
            i = j
        }
        return out
    }

    /// One position of an aligned list for the lexer: alternatives separated by U+001F, "\u{2}" for a line ending.
    static func lexerEntry(_ token: String) -> String {
        if token == "((EOL))" { return "\u{2}" }
        if token.hasPrefix("(("), token.hasSuffix("))"), token.count > 4 {
            let inner = token.dropFirst(2).dropLast(2).split(whereSeparator: \.isWhitespace).map(String.init)
            return inner.map { $0 == "EOL" ? "\u{2}" : $0 }.joined(separator: "\u{1F}")
        }
        return token
    }

    /// The lexer configuration (SCI_SETPROPERTY keys understood by our UDL lexer).
    public var lexerProperties: [(String, String)] {
        func symbols(_ f: String) -> String { Self.tokens(f).joined(separator: "\n") }
        func words(_ f: String) -> String { Self.wordTokens(f).joined(separator: "\n") }
        func entries(_ f: String) -> String { Self.tokens(f).map(Self.lexerEntry).joined(separator: "\n") }
        var p: [(String, String)] = [
            ("udl.ignoreCase", ignoreCase ? "1" : "0"), ("udl.foldCompact", foldCompact ? "1" : "0"),
            ("udl.foldComments", allowFoldOfComments ? "1" : "0"),
            ("udl.lineCommentPosition", String(lineCommentPosition)), ("udl.decimal", String(decimalSeparator)),
            ("udl.operators1", symbols(operators1)), ("udl.operators2", words(operators2)),
            ("udl.lineComment.open", entries(lineCommentOpen)), ("udl.lineComment.continue", entries(lineCommentContinue)),
            ("udl.lineComment.close", entries(lineCommentClose)),
            ("udl.comment.open", entries(commentOpen)), ("udl.comment.close", entries(commentClose)),
            ("udl.number.prefix1", symbols(numberPrefix1)), ("udl.number.prefix2", symbols(numberPrefix2)),
            ("udl.number.extras1", symbols(numberExtras1)), ("udl.number.extras2", symbols(numberExtras2)),
            ("udl.number.suffix1", symbols(numberSuffix1)), ("udl.number.suffix2", symbols(numberSuffix2)),
            ("udl.number.range", symbols(numberRange)),
        ]
        for (i, part) in ["open", "middle", "close"].enumerated() {
            p.append(("udl.fold1.\(part)", symbols(foldCode1[i])))
            p.append(("udl.fold2.\(part)", words(foldCode2[i])))
            p.append(("udl.foldComment.\(part)", words(foldComment[i])))
        }
        for g in 0..<8 {
            p.append(("udl.keywords.\(g + 1)", words(keywords[g])))
            p.append(("udl.prefix.\(g + 1)", prefixMode[g] ? "1" : "0"))
            p.append(("udl.delimiter.\(g + 1).open", entries(delimiters[g].open)))
            p.append(("udl.delimiter.\(g + 1).escape", entries(delimiters[g].escape)))
            p.append(("udl.delimiter.\(g + 1).close", entries(delimiters[g].close)))
        }
        for s in [1, 2] + Array(16...23) { p.append(("udl.nesting.\(s)", String(styles[s].nesting))) }
        return p
    }

    /// The comment markers Edit › Comment/Uncomment uses.
    public var comments: Language.Comments {
        func first(_ f: String) -> String { Self.tokens(f).first { !$0.hasPrefix("((") } ?? "" }
        return .init(line: first(lineCommentOpen), start: first(commentOpen), end: first(commentClose))
    }

    /// The language entry the app's menus, detection and documents use for this UDL.
    public var language: Language {
        var styles: [String: Language.Style] = [:]
        let meanings = ["default", "comment", "comment", "number"] + Array(repeating: "keyword", count: 8)
            + ["operator", "keyword", "keyword", "comment"] + Array(repeating: "string", count: 8)
        for (i, label) in Self.styleLabels.enumerated() {
            styles[String(i)] = .init(meaning: meanings[i], bold: self.styles[i].bold, italic: self.styles[i].italic, label: label)
        }
        let words = keywords.flatMap { Self.wordTokens($0).filter { !$0.hasPrefix("\"") && !$0.hasPrefix("'") } }
        return Language(id: Self.idPrefix + name, name: name.isEmpty ? "User-Defined" : name, extensions: Self.tokens(extensions).map { $0.lowercased() },
                        lexer: Self.lexerName, keywords: words.isEmpty ? [] : [words.joined(separator: " ")], styles: styles,
                        comments: comments, hidden: false)
    }
    public static let idPrefix = "udl:"
    public static let lexerName = "udl"

    // MARK: XML (UDL 2.1)

    static let keywordNames: [String] = ["Comments", "Numbers, prefix1", "Numbers, prefix2", "Numbers, extras1", "Numbers, extras2",
        "Numbers, suffix1", "Numbers, suffix2", "Numbers, range", "Operators1", "Operators2",
        "Folders in code1, open", "Folders in code1, middle", "Folders in code1, close",
        "Folders in code2, open", "Folders in code2, middle", "Folders in code2, close",
        "Folders in comment, open", "Folders in comment, middle", "Folders in comment, close"]
        + (1...8).map { "Keywords\($0)" } + ["Delimiters"]

    /// Tokens of a prefixed list ("00// 01 02((EOL)) 03/*"), grouped by their two-digit slot.
    static func slots(_ text: String) -> [Int: [String]] {
        var out: [Int: [String]] = [:]
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            if chars[i].isWhitespace { i += 1; continue }
            guard i + 1 < chars.count, let a = chars[i].wholeNumberValue, let b = chars[i + 1].wholeNumberValue else {
                while i < chars.count && !chars[i].isWhitespace { i += 1 }
                continue
            }
            let slot = a * 10 + b
            var j = i + 2
            if j + 1 < chars.count, chars[j] == "(", chars[j + 1] == "(" {
                var k = j + 2
                while k + 1 < chars.count {
                    if chars[k] == ")" && chars[k + 1] == ")" && (k + 2 == chars.count || chars[k + 2].isWhitespace) { break }
                    k += 1
                }
                j = min(chars.count, k + 2)
            } else {
                while j < chars.count && !chars[j].isWhitespace { j += 1 }
            }
            let tok = String(chars[(i + 2)..<j])
            out[slot, default: []].append(contentsOf: tok.isEmpty ? [] : [tok])
            i = j
        }
        return out
    }

    static func prefixed(_ fields: [String]) -> String {
        fields.enumerated().map { i, f in
            let t = tokens(f)
            return t.isEmpty ? String(format: "%02d", i) : t.map { String(format: "%02d", i) + $0 }.joined(separator: " ")
        }.joined(separator: " ")
    }

    /// Every UDL in a file (`<NotepadPlus><UserLang …>`). Throws when the file isn't XML.
    public static func read(xml data: Data) throws -> [UserLanguage] {
        let doc = try XMLDocument(data: data, options: [])
        return (try doc.nodes(forXPath: "//UserLang")).compactMap { ($0 as? XMLElement).map(Self.init(element:)) }
    }

    init(element e: XMLElement) {
        func attr(_ el: XMLElement?, _ n: String) -> String? { el?.attribute(forName: n)?.stringValue }
        self.init(name: attr(e, "name") ?? "Untitled")
        extensions = attr(e, "ext") ?? ""
        darkModeTheme = attr(e, "darkModeTheme") == "yes"
        let settings = e.elements(forName: "Settings").first
        let global = settings?.elements(forName: "Global").first
        ignoreCase = attr(global, "caseIgnored") == "yes"
        allowFoldOfComments = attr(global, "allowFoldOfComments") == "yes"
        foldCompact = attr(global, "foldCompact") == "yes"
        lineCommentPosition = Int(attr(global, "forcePureLC") ?? "0") ?? 0
        decimalSeparator = Int(attr(global, "decimalSeparator") ?? "0") ?? 0
        let pre = settings?.elements(forName: "Prefix").first
        for g in 0..<8 { prefixMode[g] = attr(pre, "Keywords\(g + 1)") == "yes" }
        var lists: [String: String] = [:]
        for k in e.elements(forName: "KeywordLists").first?.elements(forName: "Keywords") ?? [] {
            if let n = attr(k, "name") { lists[n] = k.stringValue ?? "" }
        }
        let comments = Self.slots(lists["Comments"] ?? "")
        func join(_ v: [String]?) -> String { (v ?? []).joined(separator: " ") }
        lineCommentOpen = join(comments[0]); lineCommentContinue = join(comments[1]); lineCommentClose = join(comments[2])
        commentOpen = join(comments[3]); commentClose = join(comments[4])
        numberPrefix1 = lists["Numbers, prefix1"] ?? ""; numberPrefix2 = lists["Numbers, prefix2"] ?? ""
        numberExtras1 = lists["Numbers, extras1"] ?? ""; numberExtras2 = lists["Numbers, extras2"] ?? ""
        numberSuffix1 = lists["Numbers, suffix1"] ?? ""; numberSuffix2 = lists["Numbers, suffix2"] ?? ""
        numberRange = lists["Numbers, range"] ?? ""
        operators1 = lists["Operators1"] ?? ""; operators2 = lists["Operators2"] ?? ""
        for (i, part) in ["open", "middle", "close"].enumerated() {
            foldCode1[i] = lists["Folders in code1, \(part)"] ?? ""
            foldCode2[i] = lists["Folders in code2, \(part)"] ?? ""
            foldComment[i] = lists["Folders in comment, \(part)"] ?? ""
        }
        for g in 0..<8 { keywords[g] = lists["Keywords\(g + 1)"] ?? "" }
        let delims = Self.slots(lists["Delimiters"] ?? "")
        for d in 0..<8 {
            delimiters[d] = Delimiter(open: join(delims[d * 3]), escape: join(delims[d * 3 + 1]), close: join(delims[d * 3 + 2]))
        }
        for s in e.elements(forName: "Styles").first?.elements(forName: "WordsStyle") ?? [] {
            guard let n = attr(s, "name"), let i = Self.styleNames.firstIndex(of: n) else { continue }
            var st = Style()
            st.fg = Int(attr(s, "fgColor") ?? "", radix: 16) ?? 0
            st.bg = Int(attr(s, "bgColor") ?? "", radix: 16) ?? 0xFFFFFF
            // colorStyle: 1 = foreground used, 2 = background used; absent = both used.
            let cs = attr(s, "colorStyle").flatMap { Int($0) } ?? 3
            st.fgInherit = cs & 1 == 0
            st.bgInherit = cs & 2 == 0
            st.font = attr(s, "fontName") ?? ""
            st.size = Int(attr(s, "fontSize") ?? "") ?? 0
            let fs = Int(attr(s, "fontStyle") ?? "0") ?? 0
            st.bold = fs & 1 != 0; st.italic = fs & 2 != 0; st.underline = fs & 4 != 0
            st.nesting = Int(attr(s, "nesting") ?? "0") ?? 0
            styles[i] = st
        }
    }

    public var element: XMLElement {
        func el(_ name: String, _ attrs: [(String, String)], text: String? = nil) -> XMLElement {
            let e = XMLElement(name: name)
            for (k, v) in attrs { e.addAttribute(XMLNode.attribute(withName: k, stringValue: v) as! XMLNode) }
            if let text { e.stringValue = text }
            return e
        }
        func yn(_ b: Bool) -> String { b ? "yes" : "no" }
        var top: [(String, String)] = [("name", name), ("ext", extensions)]
        if darkModeTheme { top.append(("darkModeTheme", "yes")) }
        top.append(("udlVersion", "2.1"))
        let root = el("UserLang", top)
        let settings = el("Settings", [])
        settings.addChild(el("Global", [("caseIgnored", yn(ignoreCase)), ("allowFoldOfComments", yn(allowFoldOfComments)),
                                        ("foldCompact", yn(foldCompact)), ("forcePureLC", String(lineCommentPosition)),
                                        ("decimalSeparator", String(decimalSeparator))]))
        settings.addChild(el("Prefix", (0..<8).map { ("Keywords\($0 + 1)", yn(prefixMode[$0])) }))
        root.addChild(settings)
        let lists = el("KeywordLists", [])
        var values: [String: String] = [
            "Comments": Self.prefixed([lineCommentOpen, lineCommentContinue, lineCommentClose, commentOpen, commentClose]),
            "Numbers, prefix1": numberPrefix1, "Numbers, prefix2": numberPrefix2, "Numbers, extras1": numberExtras1,
            "Numbers, extras2": numberExtras2, "Numbers, suffix1": numberSuffix1, "Numbers, suffix2": numberSuffix2,
            "Numbers, range": numberRange, "Operators1": operators1, "Operators2": operators2,
            "Delimiters": Self.prefixed(delimiters.flatMap { [$0.open, $0.escape, $0.close] }),
        ]
        for (i, part) in ["open", "middle", "close"].enumerated() {
            values["Folders in code1, \(part)"] = foldCode1[i]
            values["Folders in code2, \(part)"] = foldCode2[i]
            values["Folders in comment, \(part)"] = foldComment[i]
        }
        for g in 0..<8 { values["Keywords\(g + 1)"] = keywords[g] }
        for n in Self.keywordNames { lists.addChild(el("Keywords", [("name", n)], text: values[n] ?? "")) }
        root.addChild(lists)
        let styleList = el("Styles", [])
        for (i, n) in Self.styleNames.enumerated() {
            let s = styles[i]
            var a: [(String, String)] = [("name", n), ("fgColor", String(format: "%06X", s.fg)), ("bgColor", String(format: "%06X", s.bg))]
            let cs = (s.fgInherit ? 0 : 1) | (s.bgInherit ? 0 : 2)
            if cs != 3 { a.append(("colorStyle", String(cs))) }
            a.append(("fontName", s.font))
            if s.size > 0 { a.append(("fontSize", String(s.size))) }
            a.append(("fontStyle", String(s.fontStyle)))
            a.append(("nesting", String(s.nesting)))
            styleList.addChild(el("WordsStyle", a))
        }
        root.addChild(styleList)
        return root
    }

    /// A UDL file holding `languages` (`<NotepadPlus>` root, UTF-8 without BOM).
    public static func xml(_ languages: [UserLanguage]) -> Data {
        let root = XMLElement(name: "NotepadPlus")
        for l in languages { root.addChild(l.element) }
        let doc = XMLDocument(rootElement: root)
        doc.version = "1.0"; doc.characterEncoding = "UTF-8"
        return doc.xmlData(options: [.nodePrettyPrint])
    }
}

/// Every UDL the app knows: created and imported ones in `userDefineLang.xml`, plus one file each in `userDefineLangs/`.
public final class UserLanguageStore: @unchecked Sendable {
    public private(set) var languages: [UserLanguage] = []
    /// Which file each UDL came from (by name).
    private var sources: [String: URL] = [:]
    public let folder: URL
    public var mainFile: URL { folder.appendingPathComponent("userDefineLang.xml") }
    public var separateFolder: URL { folder.appendingPathComponent("userDefineLangs") }
    /// Files that failed to load, for one warning at startup.
    public private(set) var failed: [URL] = []

    public init(folder: URL = AppFolders.userData) {
        self.folder = folder
        reload()
    }

    public func reload() {
        languages = []; sources = [:]; failed = []
        var files = [mainFile]
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: separateFolder, includingPropertiesForKeys: nil) {
            files += items.filter { $0.pathExtension.lowercased() == "xml" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        for f in files where fm.fileExists(atPath: f.path) {
            guard let data = try? Data(contentsOf: f), let list = try? UserLanguage.read(xml: data) else { failed.append(f); continue }
            for l in list where !languages.contains(where: { $0.name == l.name }) && languages.count < UserLanguage.maxCount {
                languages.append(l); sources[l.name] = f
            }
        }
    }

    public func language(named name: String) -> UserLanguage? { languages.first { $0.name == name } }

    /// A file name for a language's own file (characters Finder or the shell trip over become "_").
    static func fileName(for name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let cleaned = String(name.unicodeScalars.map { bad.contains($0) ? "_" : Character($0) })
        return cleaned.trimmingCharacters(in: .whitespaces).isEmpty ? "language" : cleaned
    }

    public enum NameProblem: Error, Equatable { case empty, tooLong, taken, full }
    public func check(name: String, except: String? = nil) -> NameProblem? {
        let n = name.trimmingCharacters(in: .whitespaces)
        if n.isEmpty { return .empty }
        if n.count > UserLanguage.maxNameLength { return .tooLong }
        if n != except && languages.contains(where: { $0.name == n }) { return .taken }
        if except == nil && languages.count >= UserLanguage.maxCount { return .full }
        return nil
    }

    /// Adds or replaces (by name); new ones go to `userDefineLang.xml`.
    public func put(_ l: UserLanguage, replacing old: String? = nil) {
        if let old, let i = languages.firstIndex(where: { $0.name == old }) {
            languages[i] = l
            if old != l.name, let src = sources.removeValue(forKey: old) { sources[l.name] = src }
        } else if let i = languages.firstIndex(where: { $0.name == l.name }) {
            languages[i] = l
        } else {
            // A main file that didn't read is the user's to fix: a new language goes to its own file instead.
            languages.append(l)
            sources[l.name] = failed.contains(mainFile) ? separateFolder.appendingPathComponent("\(Self.fileName(for: l.name)).xml") : mainFile
        }
    }

    public func remove(named name: String) {
        languages.removeAll { $0.name == name }
        if let src = sources.removeValue(forKey: name) { emptied.insert(src) }
    }
    /// Files that lost a UDL since the last save (rewritten, or deleted when nothing is left in them).
    private var emptied: Set<URL> = []

    /// Adds every UDL of a file to `userDefineLang.xml` (names already used are skipped). Returns how many.
    @discardableResult
    public func importFile(_ url: URL) throws -> Int {
        let list = try UserLanguage.read(xml: Data(contentsOf: url))
        var n = 0
        for l in list where check(name: l.name) == nil { languages.append(l); sources[l.name] = mainFile; n += 1 }
        return n
    }

    /// Writes every source file (each with the UDLs that live in it).
    public func save() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var byFile: [URL: [UserLanguage]] = [mainFile: []]
        for l in languages { byFile[sources[l.name] ?? mainFile, default: []].append(l) }
        for u in emptied where byFile[u] == nil { byFile[u] = [] }
        // Files that failed to read are never written over (their text would be lost).
        for (url, list) in byFile where !failed.contains(url) {
            if list.isEmpty && url != mainFile { try? FileManager.default.removeItem(at: url); continue }
            if list.isEmpty && !FileManager.default.fileExists(atPath: url.path) { continue }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try UserLanguage.xml(list).write(to: url, options: .atomic)
        }
        emptied = []
    }
}
