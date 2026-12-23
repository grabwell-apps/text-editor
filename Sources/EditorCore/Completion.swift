import Foundation

/// Auto-completion data: keywords and functions of a language, with call tips for functions that have overloads.
/// Built from our own data (SciTE keyword lists, our generated API files) or from a user's Notepad++-format
/// auto-completion XML placed in Application Support/<app name>/autoCompletion/<language>.xml.
public struct CompletionAPI: Codable, Sendable, Equatable {
    public struct Overload: Codable, Sendable, Equatable {
        public var returns: String
        public var params: [String]
        public var description: String
        public init(returns: String = "", params: [String] = [], description: String = "") {
            self.returns = returns; self.params = params; self.description = description
        }
    }
    public struct Entry: Codable, Sendable, Equatable {
        public var name: String
        public var isFunction: Bool
        public var overloads: [Overload]
        public init(name: String, isFunction: Bool = false, overloads: [Overload] = []) {
            self.name = name; self.isFunction = isFunction; self.overloads = overloads
        }
    }
    public var ignoreCase = false
    public var startFunc: Character = "("
    public var stopFunc: Character = ")"
    public var separator: Character = ","
    public var terminal: Character? = nil
    public var extraWordChars = ""
    public var entries: [Entry] = []

    enum CodingKeys: String, CodingKey { case ignoreCase, startFunc, stopFunc, separator, extraWordChars, entries }
    public init(entries: [Entry] = [], ignoreCase: Bool = false) { self.entries = entries; self.ignoreCase = ignoreCase }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        ignoreCase = try c.decodeIfPresent(Bool.self, forKey: .ignoreCase) ?? false
        startFunc = (try c.decodeIfPresent(String.self, forKey: .startFunc))?.first ?? "("
        stopFunc = (try c.decodeIfPresent(String.self, forKey: .stopFunc))?.first ?? ")"
        separator = (try c.decodeIfPresent(String.self, forKey: .separator))?.first ?? ","
        extraWordChars = try c.decodeIfPresent(String.self, forKey: .extraWordChars) ?? ""
        entries = try c.decodeIfPresent([Entry].self, forKey: .entries) ?? []
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(ignoreCase, forKey: .ignoreCase); try c.encode(String(startFunc), forKey: .startFunc)
        try c.encode(String(stopFunc), forKey: .stopFunc); try c.encode(String(separator), forKey: .separator)
        try c.encode(extraWordChars, forKey: .extraWordChars); try c.encode(entries, forKey: .entries)
    }

    /// Keywords from a language's keyword lists (space-separated), as plain keyword entries.
    public static func fromKeywords(_ lists: [String], ignoreCase: Bool) -> CompletionAPI {
        var seen = Set<String>(), entries: [Entry] = []
        for l in lists { for w in l.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).map(String.init) where w.count > 1 && seen.insert(w).inserted {
            entries.append(Entry(name: w))
        } }
        return CompletionAPI(entries: entries.sorted { $0.name.lowercased() < $1.name.lowercased() }, ignoreCase: ignoreCase)
    }

    /// Adds entries from `other` (its call tips win for names both have).
    public mutating func merge(_ other: CompletionAPI) {
        var byName = Dictionary(entries.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        for e in other.entries { byName[e.name] = e }
        entries = byName.values.sorted { $0.name.lowercased() < $1.name.lowercased() }
        ignoreCase = ignoreCase || other.ignoreCase
        if !other.extraWordChars.isEmpty { extraWordChars = other.extraWordChars }
        startFunc = other.startFunc; stopFunc = other.stopFunc; separator = other.separator
    }

    public func entry(named n: String) -> Entry? {
        ignoreCase ? entries.first { $0.name.caseInsensitiveCompare(n) == .orderedSame } : entries.first { $0.name == n }
    }

    /// Call tip text for one overload: "ret name(a, b)\ndescription".
    public func callTip(_ e: Entry, overload i: Int) -> String {
        guard e.overloads.indices.contains(i) else { return e.name }
        let o = e.overloads[i]
        var s = (o.returns.isEmpty ? "" : o.returns + " ") + e.name + String(startFunc) + o.params.joined(separator: String(separator) + " ") + String(stopFunc)
        if !o.description.isEmpty { s += "\n" + o.description }
        if s.utf8.count > 2048 { s = String(s.prefix(2040)) + "…" }
        return s
    }

    /// Reads a Notepad++-format auto-completion file (the user's own).
    public static func parseNotepadPlusPlusXML(_ data: Data) -> CompletionAPI? {
        let p = APIXMLParser()
        let xml = XMLParser(data: data)
        xml.delegate = p
        guard xml.parse() else { return nil }
        return p.api
    }
}

private final class APIXMLParser: NSObject, XMLParserDelegate {
    var api = CompletionAPI()
    private var current: CompletionAPI.Entry?
    private var overload: CompletionAPI.Overload?

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        switch name {
        case "Environment":
            api.ignoreCase = a["ignoreCase"]?.lowercased() == "yes"
            if let s = a["startFunc"]?.first { api.startFunc = s }
            if let s = a["stopFunc"]?.first { api.stopFunc = s }
            if let s = a["paramSeparator"]?.first { api.separator = s }
            api.terminal = a["terminal"]?.first
            api.extraWordChars = a["additionalWordChar"] ?? ""
        case "KeyWord":
            current = CompletionAPI.Entry(name: a["name"] ?? "", isFunction: a["func"]?.lowercased() == "yes")
        case "Overload":
            overload = CompletionAPI.Overload(returns: a["retVal"] ?? "", description: a["descr"] ?? "")
        case "Param":
            overload?.params.append(a["name"] ?? "")
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "Overload": if let o = overload { current?.overloads.append(o) }; overload = nil
        case "KeyWord": if let c = current, !c.name.isEmpty { api.entries.append(c) }; current = nil
        default: break
        }
    }
}

public enum CompletionRules {
    /// Words of 2+ characters in `text`, for Word Completion. A dot between digits splits a number into two words.
    public static func words(in text: String, extraWordChars: String = "", minLength: Int = 2) -> [String] {
        let extra = Set(extraWordChars)
        var out = Set<String>(), cur = ""
        func flush() { if cur.count >= minLength { out.insert(cur) }; cur = "" }
        for c in text {
            if c.isLetter || c.isNumber || c == "_" || extra.contains(c) { cur.append(c) } else { flush() }
        }
        flush()
        return out.sorted { $0.lowercased() == $1.lowercased() ? $0 < $1 : $0.lowercased() < $1.lowercased() }
    }

    public static func matches(_ candidates: [String], prefix: String, ignoreCase: Bool) -> [String] {
        guard !prefix.isEmpty else { return candidates }
        return candidates.filter { ignoreCase ? $0.lowercased().hasPrefix(prefix.lowercased()) : $0.hasPrefix(prefix) }
    }

    /// Auto-insert pairs: the closer is added only when the caret sits before nothing / whitespace / a closing bracket,
    /// and (for quotes) the character before it isn't a word character ("don't" stays as typed).
    public static func shouldInsertCloser(open: Character, close: Character, before: Character?, after: Character?) -> Bool {
        let afterOK = after == nil || after!.isWhitespace || [")", "]", "}", ">", ",", ";"].contains(after!)
        guard afterOK else { return false }
        if open == close {   // quotes
            if let b = before, b.isLetter || b.isNumber || b == "_" || b == open { return false }
        }
        return true
    }

    /// HTML/XML close tag: given the text of the line up to and including a typed ">", the tag to close, if any.
    public static func tagToClose(lineBefore: String) -> String? {
        guard lineBefore.hasSuffix(">"), !lineBefore.hasSuffix("/>"), !lineBefore.hasSuffix("->"), !lineBefore.hasSuffix("?>"),
              let open = lineBefore.range(of: "<", options: .backwards) else { return nil }
        let inside = lineBefore[open.upperBound..<lineBefore.index(before: lineBefore.endIndex)]
        guard let first = inside.first, first.isLetter else { return nil }
        let name = inside.prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == ":" || $0 == "_" || $0 == "." }
        let voids: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]
        if voids.contains(name.lowercased()) { return nil }
        return String(name)
    }
}

/// Auto-indent on Enter (Preferences › Indentation › Auto-indent).
public enum AutoIndent: Int, Sendable { case none, basic, advanced
    /// Brace languages get one more level after "{" and align "}" with its opener; Python indents after ":".
    public static let braceLanguages: Set<String> = ["c", "cpp", "java", "csharp", "objectivec", "php", "javascript", "embeddedjsnotinmenu", "jsp", "css",
                                                     "perl", "rust", "powershell", "json", "json5", "typescript", "go", "swift"]
}

/// Finds a file in the app's resources: the app bundle, TEXT_EDITOR_RESOURCES, or the source tree (tests, `swift run`).
public enum Resources {
    public static func url(_ relative: String) -> URL? {
        var c: [URL] = []
        if let r = Bundle.main.resourceURL { c.append(r.appendingPathComponent(relative)) }
        if let env = ProcessInfo.processInfo.environment["TEXT_EDITOR_RESOURCES"] { c.append(URL(fileURLWithPath: env).appendingPathComponent(relative)) }
        // Source tree (tests, `swift run`): debug builds only, so a release app carries no build-machine paths.
        #if DEBUG
        c.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/" + relative).standardizedFileURL)
        #endif
        return c.first { FileManager.default.fileExists(atPath: $0.path) }
    }
}
