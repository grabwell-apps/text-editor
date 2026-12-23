import Foundation
import RegexKit

/// A compiled Perl-style pattern (Boost) run over UTF-8 bytes. Positions are byte offsets, like Scintilla's.
public final class ByteRegex: @unchecked Sendable {
    private let re: OpaquePointer
    public init?(_ pattern: String, ignoreCase: Bool = false, dotAll: Bool = true) {
        var err = [CChar](repeating: 0, count: 256)
        let bytes = Array(pattern.utf8)
        guard let r = bytes.withUnsafeBufferPointer({ p in
            p.baseAddress!.withMemoryRebound(to: CChar.self, capacity: max(1, bytes.count)) {
                rk_compile($0, bytes.count, Int32((ignoreCase ? RK_ICASE : 0) | (dotAll ? RK_DOTALL : 0)), &err, err.count)
            }
        }) else { return nil }
        re = r
    }
    deinit { rk_free(re) }

    /// The first match starting in `from..<limit` (the match may run past `limit` only up to the buffer end).
    public func find(in buf: UnsafeRawBufferPointer, from: Int, limit: Int? = nil) -> Range<Int>? {
        guard let base = buf.baseAddress, from <= buf.count else { return nil }
        var s = 0, e = 0
        let ok = rk_find(re, base.assumingMemoryBound(to: CChar.self), buf.count, from, limit ?? buf.count, 0, &s, &e)
        return ok != 0 ? s..<e : nil
    }

    /// Every non-overlapping match in `lo..<hi`.
    public func all(in buf: UnsafeRawBufferPointer, lo: Int = 0, hi: Int? = nil) -> [Range<Int>] {
        let end = hi ?? buf.count
        var out: [Range<Int>] = [], p = lo
        while p <= end, let r = find(in: buf, from: p, limit: end), r.lowerBound <= end {
            if r.upperBound > end { break }
            out.append(r)
            p = r.isEmpty ? r.upperBound + 1 : r.upperBound
        }
        return out
    }
}

/// Function List rules for one language: functions, classes with their methods, and comments to ignore. Rules are
/// regular expressions; the name expressions narrow a match step by step (each applies to the previous result).
public struct FunctionParser: Codable, Equatable, Sendable {
    public struct Function: Codable, Equatable, Sendable {
        public var mainExpr: String
        public var nameExprs: [String]
        /// For functions defined outside their class ("Class::method"): narrows the match to the class name.
        public var classNameExprs: [String]
        public init(mainExpr: String, nameExprs: [String] = [], classNameExprs: [String] = []) {
            self.mainExpr = mainExpr; self.nameExprs = nameExprs; self.classNameExprs = classNameExprs
        }
    }
    public struct ClassRange: Codable, Equatable, Sendable {
        public var mainExpr: String
        public var openSymbol: String
        public var closeSymbol: String
        public var nameExprs: [String]
        public var function: Function?
        /// Indentation decides the body (Python, Ruby, GDScript): it ends before the next non-blank line indented no
        /// deeper than the class line. The open and close symbols are then unused.
        public var indentBased: Bool?
        public init(mainExpr: String, openSymbol: String = "\\{", closeSymbol: String = "\\}", nameExprs: [String] = [], function: Function? = nil,
                    indentBased: Bool? = nil) {
            self.mainExpr = mainExpr; self.openSymbol = openSymbol; self.closeSymbol = closeSymbol; self.nameExprs = nameExprs; self.function = function
            self.indentBased = indentBased
        }
    }
    public var id: String
    public var commentExpr: String?
    public var classRange: ClassRange?
    public var function: Function?
    public init(id: String, commentExpr: String? = nil, classRange: ClassRange? = nil, function: Function? = nil) {
        self.id = id; self.commentExpr = commentExpr; self.classRange = classRange; self.function = function
    }
}

/// One entry of the Function List tree.
public struct OutlineItem: Equatable, Sendable {
    public enum Kind: Sendable { case `class`, function }
    public var name: String
    public var kind: Kind
    /// Byte offset of the definition (where the match starts).
    public var position: Int
    public var children: [OutlineItem]
    public init(name: String, kind: Kind, position: Int, children: [OutlineItem] = []) {
        self.name = name; self.kind = kind; self.position = position; self.children = children
    }
}

public enum FunctionList {
    /// Builds the tree: classes (with their methods) first found by the class rule, then functions outside them;
    /// "Class::method" functions defined outside join (or create) their class node. Commented-out code is ignored.
    public static func parse(_ text: Data, with p: FunctionParser) -> [OutlineItem] {
        var bytes = [UInt8](text)
        // Blank comments (keeping line breaks) so positions stay the same.
        if let ce = p.commentExpr, !ce.isEmpty, let re = ByteRegex(ce) {
            let ranges = bytes.withUnsafeBytes { re.all(in: $0) }
            for r in ranges { for i in r where bytes[i] != 0x0A && bytes[i] != 0x0D { bytes[i] = 0x20 } }
        }
        return bytes.withUnsafeBytes { buf -> [OutlineItem] in
            func text(_ r: Range<Int>) -> String { String(decoding: UnsafeRawBufferPointer(rebasing: buf[r]), as: UTF8.self) }
            var cache: [String: ByteRegex?] = [:]
            func compiled(_ e: String) -> ByteRegex? {
                if let r = cache[e] { return r }
                let r = ByteRegex(e); cache[e] = r; return r
            }
            /// Applies the name expressions in turn, each to the previous result taken as a string of its own (so ^ and
            /// $ mean its start and end). For names, a step that finds nothing keeps the previous result; for class
            /// names (strict), it means there is no class.
            func narrow(_ r: Range<Int>, _ exprs: [String], strict: Bool = false) -> Range<Int>? {
                var cur = r
                for e in exprs {
                    let piece = Array(buf[cur])
                    let m = compiled(e).flatMap { re in piece.withUnsafeBytes { re.find(in: $0, from: 0) } }
                    guard let m, !m.isEmpty else { if strict { return nil } else { continue } }
                    cur = (cur.lowerBound + m.lowerBound)..<(cur.lowerBound + m.upperBound)
                }
                return cur
            }
            func indent(_ lineStart: Int) -> Int {
                var i = lineStart, w = 0
                while i < buf.count, buf[i] == 0x20 || buf[i] == 0x09 { w += buf[i] == 0x09 ? 8 : 1; i += 1 }
                return w
            }
            func lineStart(_ p: Int) -> Int { var i = p; while i > 0 && buf[i - 1] != 0x0A && buf[i - 1] != 0x0D { i -= 1 }; return i }
            func nextLine(_ p: Int) -> Int {
                var i = p
                while i < buf.count && buf[i] != 0x0A && buf[i] != 0x0D { i += 1 }
                if i < buf.count && buf[i] == 0x0D { i += 1 }
                if i < buf.count && buf[i] == 0x0A { i += 1 }
                return i
            }
            func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
            func functions(_ f: FunctionParser.Function, lo: Int, hi: Int, skipping: [Range<Int>]) -> [(OutlineItem, String?)] {
                guard let re = compiled(f.mainExpr) else { return [] }
                return re.all(in: buf, lo: lo, hi: hi).compactMap { m in
                    if skipping.contains(where: { $0.contains(m.lowerBound) }) { return nil }
                    let name = clean(text(narrow(m, f.nameExprs)!))
                    guard !name.isEmpty else { return nil }
                    let cls = f.classNameExprs.isEmpty ? nil : narrow(m, f.classNameExprs, strict: true).map { clean(text($0)) }
                    return (OutlineItem(name: name, kind: .function, position: m.lowerBound), cls == name ? nil : cls)
                }
            }

            var classes: [OutlineItem] = [], classSpans: [Range<Int>] = []
            if let c = p.classRange, c.indentBased == true, let re = ByteRegex(c.mainExpr) {
                var from = 0
                while let m = re.find(in: buf, from: from) {
                    let ls = lineStart(m.lowerBound), level = indent(ls)
                    let bodyStart = nextLine(m.upperBound)
                    var e = bodyStart
                    while e < buf.count {
                        let ne = nextLine(e)
                        let blank = UnsafeRawBufferPointer(rebasing: buf[e..<ne]).allSatisfy { $0 == 0x20 || $0 == 0x09 || $0 == 0x0A || $0 == 0x0D }
                        if !blank && indent(e) <= level { break }
                        e = ne
                    }
                    let name = clean(text(narrow(m, c.nameExprs)!))
                    let members = c.function.map { functions($0, lo: bodyStart, hi: e, skipping: []).map(\.0) } ?? []
                    classSpans.append(ls..<e)
                    if !members.isEmpty { classes.append(OutlineItem(name: name, kind: .class, position: m.lowerBound, children: members)) }
                    from = max(m.upperBound, bodyStart)
                }
            } else if let c = p.classRange, let re = ByteRegex(c.mainExpr), let open = ByteRegex(c.openSymbol), let close = ByteRegex(c.closeSymbol) {
                var from = 0
                while let m = re.find(in: buf, from: from) {
                    from = max(m.upperBound, m.lowerBound + 1)
                    // The body runs from the first opening symbol to its balanced closing one.
                    guard let o = open.find(in: buf, from: m.lowerBound) else { continue }
                    var depth = 1, p = o.upperBound, bodyEnd = buf.count
                    while depth > 0 {
                        let no = open.find(in: buf, from: p), nc = close.find(in: buf, from: p)
                        guard let c = nc else { bodyEnd = buf.count; break }
                        if let o2 = no, o2.lowerBound < c.lowerBound { depth += 1; p = o2.upperBound }
                        else { depth -= 1; p = c.upperBound; if depth == 0 { bodyEnd = c.lowerBound } }
                    }
                    let name = clean(text(narrow(m, c.nameExprs)!))
                    let members = c.function.map { functions($0, lo: o.upperBound, hi: bodyEnd, skipping: []).map(\.0) } ?? []
                    classSpans.append(m.lowerBound..<min(buf.count, p))
                    if !members.isEmpty { classes.append(OutlineItem(name: name, kind: .class, position: m.lowerBound, children: members)) }
                    from = max(from, p)
                }
            }
            var top: [OutlineItem] = []
            if let f = p.function {
                for (item, cls) in functions(f, lo: 0, hi: buf.count, skipping: classSpans) {
                    if let cls, !cls.isEmpty {
                        if let i = classes.firstIndex(where: { $0.name == cls }) { classes[i].children.append(item) }
                        else { classes.append(OutlineItem(name: cls, kind: .class, position: item.position, children: [item])) }
                    } else {
                        top.append(item)
                    }
                }
            }
            return (classes + top).sorted { $0.position < $1.position }
        }
    }

    /// A-to-Z order, recursively (case-insensitive).
    public static func sorted(_ items: [OutlineItem]) -> [OutlineItem] {
        items.map { var i = $0; i.children = sorted(i.children); return i }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Flat list of names containing `filter` (case-insensitive), for the search box.
    public static func filtered(_ items: [OutlineItem], _ filter: String) -> [OutlineItem] {
        var out: [OutlineItem] = []
        func walk(_ l: [OutlineItem]) {
            for i in l {
                if i.kind == .function && i.name.range(of: filter, options: .caseInsensitive) != nil { out.append(OutlineItem(name: i.name, kind: i.kind, position: i.position)) }
                walk(i.children)
            }
        }
        walk(items)
        return out
    }

    /// The deepest item whose definition starts at or before `position` (the entry the caret is in).
    public static func item(containing position: Int, in items: [OutlineItem]) -> OutlineItem? {
        var best: OutlineItem?
        func walk(_ l: [OutlineItem]) {
            for i in l where i.position <= position {
                if best == nil || i.position >= best!.position { best = i }
                walk(i.children)
            }
        }
        walk(items)
        return best
    }

    /// Reads a parser written in Notepad++'s functionList XML format (the user's own files).
    public static func parseNotepadPlusPlusXML(_ data: Data) -> FunctionParser? {
        final class Reader: NSObject, XMLParserDelegate {
            var parser: FunctionParser?
            var stack: [String] = []
            var fn: FunctionParser.Function?, cls: FunctionParser.ClassRange?
            var inClass = false, inClassName = false, inFunctionName = false
            func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
                stack.append(e)
                switch e {
                case "parser" where parser == nil: parser = FunctionParser(id: a["id"] ?? "", commentExpr: a["commentExpr"])
                case "classRange": inClass = true; cls = FunctionParser.ClassRange(mainExpr: a["mainExpr"] ?? "", openSymbol: a["openSymbole"] ?? "\\{", closeSymbol: a["closeSymbole"] ?? "\\}")
                case "function": fn = FunctionParser.Function(mainExpr: a["mainExpr"] ?? "")
                case "className": inClassName = true
                case "functionName": inFunctionName = true
                case "nameExpr", "funcNameExpr":
                    guard let x = a["expr"] else { break }
                    if inFunctionName { fn?.nameExprs.append(x) }
                    else if inClassName { if fn != nil { fn?.classNameExprs.append(x) } else { cls?.nameExprs.append(x) } }
                default: break
                }
            }
            func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
                stack.removeLast()
                switch e {
                case "className": inClassName = false
                case "functionName": inFunctionName = false
                case "function":
                    if inClass { cls?.function = fn } else { parser?.function = fn }
                    fn = nil
                case "classRange": inClass = false; parser?.classRange = cls; cls = nil
                default: break
                }
            }
        }
        let x = XMLParser(data: data)
        let r = Reader()
        x.delegate = r
        guard x.parse(), let p = r.parser, p.function != nil || p.classRange != nil else { return nil }
        return p
    }
}

/// Function List rules by language id: our own (Resources/FunctionList/parsers.json), overridden by the user's
/// files in Application Support/<app name>/functionList/<language id>.xml (Notepad++'s format) or .json (ours).
public final class FunctionParsers: @unchecked Sendable {
    public static let shared = FunctionParsers()
    private var bundled: [String: FunctionParser] = [:]
    private var cache: [String: FunctionParser?] = [:]
    private let lock = NSLock()

    public init(bundledURL: URL? = Resources.url("FunctionList/parsers.json")) {
        if let u = bundledURL, let d = try? Data(contentsOf: u), let list = try? JSONDecoder().decode([FunctionParser].self, from: d) {
            bundled = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        }
    }

    public var userFolder: URL { AppFolders.userData.appendingPathComponent("functionList") }

    public func parser(for languageID: String) -> FunctionParser? {
        lock.lock(); defer { lock.unlock() }
        if let c = cache[languageID] { return c }
        var p: FunctionParser?
        // A user-defined language ("udl:Name") also takes a file named after the language alone, since a colon
        // can't be typed in Finder.
        var names = [languageID]
        if languageID.hasPrefix(UserLanguage.idPrefix) { names.append(String(languageID.dropFirst(UserLanguage.idPrefix.count))) }
        for name in names where p == nil {
            let xml = userFolder.appendingPathComponent("\(name).xml"), json = userFolder.appendingPathComponent("\(name).json")
            if let d = try? Data(contentsOf: json), let q = try? JSONDecoder().decode(FunctionParser.self, from: d) { p = q }
            else if let d = try? Data(contentsOf: xml), let q = FunctionList.parseNotepadPlusPlusXML(d) { p = q }
        }
        if p == nil { p = bundled[languageID] }
        cache[languageID] = p
        return p
    }

    /// Forget cached user files (the Reload button).
    public func reload() { lock.lock(); cache.removeAll(); lock.unlock() }
    public var languageIDs: [String] { bundled.keys.sorted() }
}
