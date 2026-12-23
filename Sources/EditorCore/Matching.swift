import Foundation

/// Highlight Matching Tags (Preferences › Highlighting): which tags to mark for a caret position in HTML/XML text.
/// Our own scanner: it splits the text into tags, skipping comments, processing instructions, CDATA and scripting
/// zones, then pairs tags by name with nesting.
public enum TagMatcher {
    public struct Tag: Equatable, Sendable {
        public var range: Range<Int>        // "<" … ">"
        public var name: String
        public var isClose: Bool
        public var selfClosing: Bool
        /// "<name" (or "</name"), the part that gets marked, plus the closing ">".
        public var nameRange: Range<Int>
        public var end: Range<Int>
        /// Attribute "name=value" spans of an opening tag.
        public var attributes: [Range<Int>]
    }

    public struct Result: Equatable, Sendable {
        /// Ranges to mark as the matching pair (opening and closing tag parts), or a zone's delimiters.
        public var tags: [Range<Int>] = []
        public var attributes: [Range<Int>] = []
    }

    /// Elements that never have a closing tag in HTML.
    public static let voidElements: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta",
                                                   "param", "source", "track", "wbr", "basefont", "frame", "isindex", "keygen"]

    /// Zones: comment, processing instruction / PHP, ASP, CDATA. Their delimiters are marked when the caret is inside.
    static let zones: [(open: [UInt8], close: [UInt8])] = [
        (Array("<!--".utf8), Array("-->".utf8)), (Array("<?".utf8), Array("?>".utf8)),
        (Array("<%".utf8), Array("%>".utf8)), (Array("<![CDATA[".utf8), Array("]]>".utf8)),
    ]

    public static func match(_ b: UnsafeRawBufferPointer, caret: Int, html: Bool, attributes: Bool, zones markZones: Bool) -> Result? {
        var tags: [Tag] = []
        var zoneHit: Result?
        let n = b.count
        var i = 0
        func starts(_ s: [UInt8], at p: Int) -> Bool {
            guard p + s.count <= n else { return false }
            for k in 0..<s.count where b[p + k] != s[k] { return false }
            return true
        }
        func find(_ s: [UInt8], from p: Int) -> Int? {
            var q = p
            while q + s.count <= n { if starts(s, at: q) { return q }; q += 1 }
            return nil
        }
        while i < n {
            guard b[i] == UInt8(ascii: "<") else { i += 1; continue }
            if let z = zones.first(where: { starts($0.open, at: i) }) {
                let closeAt = find(z.close, from: i + z.open.count)
                let end = closeAt.map { $0 + z.close.count } ?? n
                if caret > i && caret < end && markZones {
                    var r = Result(tags: [i..<(i + z.open.count)])
                    if let c = closeAt { r.tags.append(c..<end) }
                    zoneHit = r
                }
                i = end; continue
            }
            if starts(Array("<!".utf8), at: i) {            // <!DOCTYPE …>
                i = (find([UInt8(ascii: ">")], from: i) ?? n - 1) + 1; continue
            }
            if let t = readTag(b, at: i, attributes: attributes) {
                tags.append(t)
                // Script and style contents are not markup.
                if html && !t.isClose && !t.selfClosing && (t.name == "script" || t.name == "style"),
                   let c = findCI(b, "</" + t.name, from: t.range.upperBound) {
                    i = c; continue
                }
                i = t.range.upperBound
            } else {
                i += 1
            }
        }
        if let zoneHit { return zoneHit }

        func same(_ a: String, _ c: String) -> Bool { html ? a.lowercased() == c.lowercased() : a == c }
        func isVoid(_ t: Tag) -> Bool { t.selfClosing || (html && voidElements.contains(t.name.lowercased())) }

        // The tag the caret is in, else the nearest enclosing opening tag before the caret.
        var start: Int? = tags.firstIndex { $0.range.lowerBound < caret && caret < $0.range.upperBound }
        if start == nil {
            var pending: [String] = []
            var k = (tags.lastIndex { $0.range.upperBound <= caret }) ?? -1
            while k >= 0 {
                let t = tags[k]
                if t.isClose { pending.append(t.name) }
                else if !isVoid(t) {
                    if let last = pending.last, same(last, t.name) { pending.removeLast() } else { start = k; break }
                }
                k -= 1
            }
        }
        guard let s = start else { return nil }
        let t = tags[s]
        if isVoid(t) && !t.isClose { return Result(tags: [t.nameRange, t.end], attributes: t.attributes) }
        var depth = 0
        if t.isClose {
            var k = s - 1
            while k >= 0 {
                let o = tags[k]
                if same(o.name, t.name) && !isVoid(o) {
                    if o.isClose { depth += 1 } else if depth == 0 { return Result(tags: [o.nameRange, o.end, t.nameRange, t.end], attributes: o.attributes) } else { depth -= 1 }
                }
                k -= 1
            }
        } else {
            for k in (s + 1)..<tags.count {
                let c = tags[k]
                if same(c.name, t.name) && !isVoid(c) {
                    if !c.isClose { depth += 1 } else if depth == 0 { return Result(tags: [t.nameRange, t.end, c.nameRange, c.end], attributes: t.attributes) } else { depth -= 1 }
                }
            }
        }
        // No partner: the tag alone.
        return Result(tags: [t.nameRange, t.end], attributes: t.isClose ? [] : t.attributes)
    }

    private static func findCI(_ b: UnsafeRawBufferPointer, _ s: String, from p: Int) -> Int? {
        let needle = Array(s.lowercased().utf8)
        var q = p
        while q + needle.count <= b.count {
            var ok = true
            for k in 0..<needle.count {
                var c = b[q + k]; if c >= 65 && c <= 90 { c += 32 }
                if c != needle[k] { ok = false; break }
            }
            if ok { return q }
            q += 1
        }
        return nil
    }

    private static func isNameChar(_ c: UInt8) -> Bool {
        (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x2D || c == 0x5F || c == 0x3A || c == 0x2E || c >= 0x80
    }
    private static func isSpace(_ c: UInt8) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D }

    /// Reads "<name …>" or "</name>" at `p`; nil when it isn't a tag.
    static func readTag(_ b: UnsafeRawBufferPointer, at p: Int, attributes wantAttributes: Bool) -> Tag? {
        let n = b.count
        var i = p + 1
        let close = i < n && b[i] == UInt8(ascii: "/")
        if close { i += 1 }
        let nameStart = i
        while i < n && isNameChar(b[i]) { i += 1 }
        guard i > nameStart else { return nil }
        let name = String(decoding: UnsafeRawBufferPointer(rebasing: b[nameStart..<i]), as: UTF8.self)
        let nameEnd = i
        var attrs: [Range<Int>] = []
        // Attributes: name, optionally = and a quoted or bare value.
        while i < n {
            while i < n && isSpace(b[i]) { i += 1 }
            guard i < n else { return nil }
            let c = b[i]
            if c == UInt8(ascii: ">") { break }
            if c == UInt8(ascii: "<") { return nil }       // unterminated: not a tag
            if c == UInt8(ascii: "/") { i += 1; continue }
            let a = i
            if c == UInt8(ascii: "\"") || c == UInt8(ascii: "'") {
                i += 1; while i < n && b[i] != c { i += 1 }; i += 1; continue
            }
            while i < n && !isSpace(b[i]) && b[i] != UInt8(ascii: "=") && b[i] != UInt8(ascii: ">") && b[i] != UInt8(ascii: "/") && b[i] != UInt8(ascii: "<") { i += 1 }
            var k = i; while k < n && isSpace(b[k]) { k += 1 }
            if k < n && b[k] == UInt8(ascii: "=") {
                k += 1; while k < n && isSpace(b[k]) { k += 1 }
                if k < n && (b[k] == UInt8(ascii: "\"") || b[k] == UInt8(ascii: "'")) {
                    let q = b[k]; k += 1; while k < n && b[k] != q { k += 1 }; k = min(n, k + 1)
                } else {
                    while k < n && !isSpace(b[k]) && b[k] != UInt8(ascii: ">") { k += 1 }
                }
                i = k
            }
            if !close && wantAttributes && i > a { attrs.append(a..<i) }
            if i == a { i += 1 }
        }
        guard i < n else { return nil }
        let selfClosing = !close && b[i - 1] == UInt8(ascii: "/")
        return Tag(range: p..<(i + 1), name: name, isClose: close, selfClosing: selfClosing, nameRange: p..<nameEnd, end: i..<(i + 1),
                   attributes: attrs)
    }
}

/// Clickable links (Preferences › Cloud & Link): URLs in the text.
public enum LinkScanner {
    public static let builtInSchemes = ["http://", "https://", "ftp://", "mailto:", "file://"]

    /// Schemes from the "URI customized schemes" setting plus the built-in ones.
    public static func schemes(custom: String) -> [String] {
        builtInSchemes + custom.split(whereSeparator: { $0 == " " || $0 == "\t" }).map { String($0).lowercased() }.filter { $0.count > 1 }
    }

    /// Byte ranges of links that start inside `range`.
    public static func links(in b: UnsafeRawBufferPointer, range: Range<Int>, schemes: [String]) -> [Range<Int>] {
        let lo = max(0, range.lowerBound), hi = min(b.count, range.upperBound)
        guard lo < hi else { return [] }
        let needles = schemes.map { Array($0.utf8) }
        var out: [Range<Int>] = []
        var i = lo
        func lower(_ c: UInt8) -> UInt8 { c >= 65 && c <= 90 ? c + 32 : c }
        while i < hi {
            // A scheme starts a link only at a word start.
            if i > 0, isWordByte(b[i - 1]) { i += 1; continue }
            var matched = 0
            for s in needles where i + s.count <= b.count {
                var ok = true
                for k in 0..<s.count where lower(b[i + k]) != s[k] { ok = false; break }
                if ok { matched = s.count; break }
            }
            guard matched > 0 else { i += 1; continue }
            var j = i + matched
            while j < b.count, !stops(b[j]) { j += 1 }
            // Trailing punctuation belongs to the sentence, not the link.
            while j > i + matched, ".,;:!?)]}'".utf8.contains(b[j - 1]) {
                if b[j - 1] == UInt8(ascii: ")") && countOf(b, i..<j, "(") >= countOf(b, i..<j, ")") { break }
                j -= 1
            }
            if j > i + matched { out.append(i..<j) }
            i = max(j, i + 1)
        }
        return out
    }

    public static func url(_ text: String) -> URL? { URL(string: text) ?? URL(string: text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "") }

    private static func countOf(_ b: UnsafeRawBufferPointer, _ r: Range<Int>, _ c: Character) -> Int {
        let v = c.asciiValue!
        return r.reduce(0) { $0 + (b[$1] == v ? 1 : 0) }
    }
    private static func isWordByte(_ c: UInt8) -> Bool { (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F }
    private static func stops(_ c: UInt8) -> Bool { c <= 0x20 || c == 0x22 || c == 0x3C || c == 0x3E || c == 0x60 || c == 0x7F || c == 0x7B || c == 0x7D || c == 0x7C || c == 0x5C || c == 0x5E }
}
