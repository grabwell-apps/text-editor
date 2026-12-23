import Foundation

/// Text transformations behind Edit › Convert Case, Line Operations, Blank Operations, Comment/Uncomment and
/// On Selection › Redact. Pure functions on strings and line arrays; the app applies them to the document.
public enum CaseConversion: Int, CaseIterable, Sendable {
    case upper, lower, proper, properBlend, sentence, sentenceBlend, invert, random

    public func apply(_ s: String, random rng: inout some RandomNumberGenerator) -> String {
        switch self {
        case .upper: return s.uppercased()
        case .lower: return s.lowercased()
        case .invert:
            return String(s.map { c in c.isUppercase ? Character(c.lowercased()) : c.isLowercase ? Character(c.uppercased()) : c })
        case .random:
            return String(s.map { c in c.isLetter ? Character(Bool.random(using: &rng) ? c.uppercased() : c.lowercased()) : c })
        case .proper, .properBlend:
            var out = "", inWord = false
            let chars = Array(s)
            for (i, c) in chars.enumerated() {
                // An apostrophe between letters stays inside the word ("don't" → "Don't").
                let apostrophe = (c == "'" || c == "’") && inWord && i + 1 < chars.count && chars[i + 1].isLetter
                if c.isLetter || c.isNumber || apostrophe {
                    if !inWord { out += c.uppercased() } else { out += self == .proper ? c.lowercased() : String(c) }
                    inWord = true
                } else { out.append(c); inWord = false }
            }
            return out
        case .sentence, .sentenceBlend:
            var out = "", start = true, sawEnd = false
            for c in s {
                if c.isLetter {
                    out += start ? c.uppercased() : (self == .sentence ? c.lowercased() : String(c))
                    start = false; sawEnd = false
                } else {
                    out.append(c)
                    if c == "." || c == "!" || c == "?" { sawEnd = true }
                    else if c.isWhitespace { if sawEnd { start = true } }
                    else if !c.isPunctuation { sawEnd = false }
                }
            }
            return out
        }
    }

    public func apply(_ s: String) -> String {
        var g = SystemRandomNumberGenerator()
        return apply(s, random: &g)
    }
}

public enum LineSort: Int, CaseIterable, Sendable {
    case lexicographic, lexicographicIgnoreCase, locale, length, integer, decimalComma, decimalDot

    /// Sorts `lines` (stable). `keys`, when given, are the sort keys (column selection); otherwise the lines are.
    public func sort(_ lines: [String], keys: [String]? = nil, ascending: Bool) -> [String] {
        let k = keys ?? lines
        var idx = Array(lines.indices)
        let cmp: (Int, Int) -> Int = { a, b in self.compare(k[a], k[b]) }
        idx = Self.stableSort(idx) { a, b in
            let c = cmp(a, b)
            return ascending ? c < 0 : c > 0
        }
        return idx.map { lines[$0] }
    }

    private static func stableSort(_ a: [Int], by less: (Int, Int) -> Bool) -> [Int] {
        a.enumerated().sorted { x, y in less(x.element, y.element) || (!less(y.element, x.element) && x.offset < y.offset) }.map(\.element)
    }

    func compare(_ a: String, _ b: String) -> Int {
        switch self {
        case .lexicographic: return Self.scalarCompare(a, b)
        case .lexicographicIgnoreCase: return Self.scalarCompare(a.lowercased(), b.lowercased())
        case .locale:
            switch a.localizedStandardCompare(b) { case .orderedAscending: return -1; case .orderedDescending: return 1; default: return 0 }
        case .length: return a.count == b.count ? 0 : (a.count < b.count ? -1 : 1)
        case .integer: return Self.naturalCompare(a, b)
        case .decimalComma, .decimalDot:
            let x = Self.leadingDecimal(a, comma: self == .decimalComma), y = Self.leadingDecimal(b, comma: self == .decimalComma)
            return x == y ? 0 : (x < y ? -1 : 1)
        }
    }

    static func scalarCompare(_ a: String, _ b: String) -> Int {
        var i = a.unicodeScalars.makeIterator(), j = b.unicodeScalars.makeIterator()
        while true {
            switch (i.next(), j.next()) {
            case (nil, nil): return 0
            case (nil, _): return -1
            case (_, nil): return 1
            case let (x?, y?): if x != y { return x.value < y.value ? -1 : 1 }
            }
        }
    }

    /// Runs of digits compare by value ("xyz9" < "xyz11", IP addresses part by part); a leading "-" makes the first
    /// number negative; everything else compares by character code (so leading spaces come first).
    static func naturalCompare(_ a: String, _ b: String) -> Int {
        let x = chunks(a), y = chunks(b)
        for (p, q) in zip(x, y) {
            switch (p, q) {
            case let (.number(m), .number(n)): if m != n { return m < n ? -1 : 1 }
            case let (.text(s), .text(t)): let c = scalarCompare(s, t); if c != 0 { return c }
            case (.number, .text): return -1
            case (.text, .number): return 1
            }
        }
        return x.count == y.count ? 0 : (x.count < y.count ? -1 : 1)
    }

    enum Chunk { case text(String), number(Double) }
    static func chunks(_ s: String) -> [Chunk] {
        var out: [Chunk] = [], cur = "", digits = false
        let chars = Array(s)
        var i = 0
        if chars.first == "-", chars.count > 1, chars[1].isASCII, chars[1].isNumber {
            var j = 1; var n = ""
            while j < chars.count, chars[j].isASCII, chars[j].isNumber { n.append(chars[j]); j += 1 }
            out.append(.number(-(Double(n) ?? 0))); i = j
        }
        func flush() { if !cur.isEmpty { out.append(digits ? .number(Double(cur) ?? 0) : .text(cur)); cur = "" } }
        while i < chars.count {
            let c = chars[i], d = c.isASCII && c.isNumber
            if d != digits { flush(); digits = d }
            cur.append(c); i += 1
        }
        flush()
        return out
    }

    /// The number at the start of the line (after spaces); lines without one sort first.
    static func leadingDecimal(_ s: String, comma: Bool) -> Double {
        let t = s.drop { $0 == " " || $0 == "\t" }
        var num = ""
        for (i, c) in t.enumerated() {
            if c.isASCII && c.isNumber { num.append(c) }
            else if (c == "-" || c == "+") && i == 0 { num.append(c) }
            else if c == (comma ? "," : ".") && !num.contains(".") { num.append(".") }
            else if c == (comma ? "." : ",") { continue }   // thousands separator
            else { break }
        }
        return Double(num) ?? -.infinity
    }
}

public enum LineOps {
    public static func removeDuplicates(_ lines: [String]) -> [String] {
        var seen = Set<String>(); return lines.filter { seen.insert($0).inserted }
    }
    public static func removeConsecutiveDuplicates(_ lines: [String]) -> [String] {
        var out: [String] = []; for l in lines where out.last != l { out.append(l) }; return out
    }
    public static func removeEmpty(_ lines: [String], blankToo: Bool) -> [String] {
        lines.filter { blankToo ? !$0.allSatisfy { $0 == " " || $0 == "\t" } : !$0.isEmpty }
    }
    public static func trimTrailing(_ l: String) -> String { String(l.reversed().drop { $0 == " " || $0 == "\t" }.reversed()) }
    public static func trimLeading(_ l: String) -> String { String(l.drop { $0 == " " || $0 == "\t" }) }

    /// Tabs become spaces up to the next tab stop.
    public static func tabsToSpaces(_ l: String, tabWidth: Int) -> String {
        var out = "", col = 0
        for c in l {
            if c == "\t" { let n = tabWidth - col % tabWidth; out += String(repeating: " ", count: n); col += n }
            else { out.append(c); col += 1 }
        }
        return out
    }

    /// Runs of spaces that reach a tab stop become tabs (anywhere, or only in the leading indentation).
    public static func spacesToTabs(_ l: String, tabWidth: Int, leadingOnly: Bool) -> String {
        var out = "", col = 0, pendingSpaces = 0, leading = true
        func flushSpaces() { out += String(repeating: " ", count: pendingSpaces); pendingSpaces = 0 }
        for c in l {
            let active = !leadingOnly || leading
            if c == " " && active {
                pendingSpaces += 1; col += 1
                if col % tabWidth == 0 { out += pendingSpaces > 1 || tabWidth == 1 ? "\t" : " "; pendingSpaces = 0 }
            } else if c == "\t" && active {
                pendingSpaces = 0; out += "\t"; col += tabWidth - col % tabWidth
            } else {
                flushSpaces()
                if c != " " && c != "\t" { leading = false }
                out.append(c); col = c == "\t" ? col + tabWidth - col % tabWidth : col + 1
            }
        }
        flushSpaces()
        return out
    }

    /// On Selection › Redact: every character except line breaks becomes `mask`.
    public static func redact(_ s: String, mask: Character) -> String {
        String(s.map { $0 == "\n" || $0 == "\r" || $0 == "\r\n" ? $0 : mask })
    }
}

/// Comment / Uncomment on whole lines. Markers go at each line's indentation, followed by a space; empty lines are
/// left alone. Languages with only block comments wrap each line ("/* line */").
public enum Comments {
    public enum Mode: Sendable { case toggle, comment, uncomment }

    public static func apply(_ mode: Mode, lines: [String], line marker: String, blockStart: String, blockEnd: String) -> [String] {
        let useLine = !marker.isEmpty
        guard useLine || (!blockStart.isEmpty && !blockEnd.isEmpty) else { return lines }
        return lines.map { l in
            let indentEnd = l.firstIndex { $0 != " " && $0 != "\t" } ?? l.endIndex
            let indent = String(l[..<indentEnd]), body = String(l[indentEnd...])
            if body.isEmpty { return l }
            let commented = useLine ? body.hasPrefix(marker) : (body.hasPrefix(blockStart) && body.hasSuffix(blockEnd))
            let wantComment: Bool
            switch mode { case .comment: wantComment = true; case .uncomment: wantComment = false; case .toggle: wantComment = !commented }
            if wantComment {
                return useLine ? indent + marker + " " + body : indent + blockStart + " " + body + " " + blockEnd
            }
            guard commented else { return l }
            if useLine {
                var rest = body.dropFirst(marker.count)
                if rest.first == " " { rest = rest.dropFirst() }
                return indent + rest
            }
            var rest = body.dropFirst(blockStart.count).dropLast(blockEnd.count)
            if rest.first == " " { rest = rest.dropFirst() }
            if rest.last == " " { rest = rest.dropLast() }
            return indent + rest
        }
    }

    /// Block Uncomment: removes the start/end markers around `text` (and the spaces just inside them).
    public static func removeBlock(_ text: String, start: String, end: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !start.isEmpty, !end.isEmpty, t.hasPrefix(start), t.hasSuffix(end), t.count >= start.count + end.count else { return nil }
        let lead = text.prefix { $0.isWhitespace || $0.isNewline }, trail = String(text.reversed().prefix { $0.isWhitespace || $0.isNewline }.reversed())
        var inner = t.dropFirst(start.count).dropLast(end.count)
        if inner.first == " " { inner = inner.dropFirst() }
        if inner.last == " " { inner = inner.dropLast() }
        return lead + inner + trail
    }
}
