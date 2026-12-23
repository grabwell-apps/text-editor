import Foundation
import RegexKit

/// Find window options (shared by Find, Replace, Find in Files, Mark).
public struct SearchOptions: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, Sendable { case normal, extended, regex }
    public var mode: Mode = .normal
    public var matchCase = false
    /// Ignored in regex mode.
    public var wholeWord = false
    /// Regex mode only.
    public var dotMatchesNewline = false
    public init(mode: Mode = .normal, matchCase: Bool = false, wholeWord: Bool = false, dotMatchesNewline: Bool = false) {
        self.mode = mode; self.matchCase = matchCase; self.wholeWord = wholeWord; self.dotMatchesNewline = dotMatchesNewline
    }
    /// The options that find the most: used for the "you may have forgotten…" hint.
    public var isMostLenient: Bool { !matchCase && (!wholeWord || mode == .regex) }

    /// Results-header label, e.g. "Normal: Case/Word".
    public var headerLabel: String {
        let m: String
        switch mode {
        case .normal: m = "Normal"
        case .extended: m = "Extended"
        case .regex: m = dotMatchesNewline ? "RegEx." : "RegEx"
        }
        let word = wholeWord && mode != .regex
        let opts = [matchCase ? "Case" : nil, word ? "Word" : nil].compactMap { $0 }.joined(separator: "/")
        return opts.isEmpty ? m : "\(m): \(opts)"
    }
}

public enum SearchError: Error, Equatable {
    case emptyPattern
    case invalidRegex(String)
    /// The engine gave up during matching (pattern too complex for the text).
    case searchFailed(String)
}

/// Extended-mode escape sequences: \n \r \t \0 \\ \xHH \bBBBBBBBB \oOOO \dDDD \uHHHH. Anything else stays as typed.
public enum ExtendedEscapes {
    public static func decode(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        let chars = Array(s.unicodeScalars)
        var i = 0
        func code(_ count: Int, radix: Int) -> Unicode.Scalar? {
            guard i + 1 + count <= chars.count else { return nil }
            let digits = String(String.UnicodeScalarView(chars[(i + 2)..<(i + 2 + count)]))
            guard let v = UInt32(digits, radix: radix), let sc = Unicode.Scalar(v) else { return nil }
            return sc
        }
        while i < chars.count {
            let c = chars[i]
            guard c == "\\", i + 1 < chars.count else { out.append(c); i += 1; continue }
            let n = chars[i + 1]
            var taken = 2
            switch n {
            case "n": out.append("\n")
            case "r": out.append("\r")
            case "t": out.append("\t")
            case "0": out.append("\0")
            case "\\": out.append("\\")
            case "x": if let v = code(2, radix: 16) { out.append(v); taken = 4 } else { out.append(c); taken = 1 }
            case "b": if let v = code(8, radix: 2) { out.append(v); taken = 10 } else { out.append(c); taken = 1 }
            case "o": if let v = code(3, radix: 8) { out.append(v); taken = 5 } else { out.append(c); taken = 1 }
            case "d": if let v = code(3, radix: 10) { out.append(v); taken = 5 } else { out.append(c); taken = 1 }
            case "u": if let v = code(4, radix: 16) { out.append(v); taken = 6 } else { out.append(c); taken = 1 }
            default: out.append(c); taken = 1
            }
            i += taken
        }
        return String(out)
    }
}

/// A compiled search: the Find what text plus options, ready to run over UTF-8 bytes.
public final class SearchPattern: @unchecked Sendable {
    public let text: String
    public let options: SearchOptions
    private let re: OpaquePointer
    /// Normal and Extended replacements are literal text; regex replacements use Boost's format syntax.
    public let literalReplacement: Bool

    public init(_ text: String, options: SearchOptions) throws {
        guard !text.isEmpty else { throw SearchError.emptyPattern }
        self.text = text
        self.options = options
        let pattern: String
        switch options.mode {
        case .regex:
            pattern = text
            literalReplacement = false
        case .normal, .extended:
            let literal = options.mode == .extended ? ExtendedEscapes.decode(text) : text
            guard !literal.isEmpty else { throw SearchError.emptyPattern }
            pattern = Self.wordBounded(Self.escape(literal), literal: literal, whole: options.wholeWord)
            literalReplacement = true
        }
        var flags: Int32 = 0
        if !options.matchCase { flags |= Int32(RK_ICASE) }
        if options.mode == .regex && options.dotMatchesNewline { flags |= Int32(RK_DOTALL) }
        var err = [CChar](repeating: 0, count: 512)
        let bytes = Array(pattern.utf8)
        guard let r = bytes.withUnsafeBufferPointer({ p in
            p.baseAddress!.withMemoryRebound(to: CChar.self, capacity: max(1, bytes.count)) { rk_compile($0, bytes.count, flags, &err, err.count) }
        }) else {
            throw SearchError.invalidRegex(String(cString: err))
        }
        re = r
    }

    deinit { rk_free(re) }

    /// Whether the last search found an empty match (for the "matches empty strings" note).
    public var matchedEmpty: Bool { rk_matched_empty(re) != 0 }

    static func escape(_ s: String) -> String {
        var out = ""
        for c in s.unicodeScalars {
            if "\\^$.|?*+()[]{}".unicodeScalars.contains(c) { out.append("\\") }
            out.unicodeScalars.append(c)
        }
        return out
    }

    /// Whole word: the characters on either side must be of a different kind (word, space, punctuation) than
    /// the first and last characters of the match.
    static func wordBounded(_ escaped: String, literal: String, whole: Bool) -> String {
        guard whole, let first = literal.unicodeScalars.first, let last = literal.unicodeScalars.last else { return escaped }
        func cls(_ c: Unicode.Scalar) -> String {
            if c == "_" || c.properties.isAlphabetic || c.properties.numericType != nil { return "[[:alnum:]_]" }
            if c.properties.isWhitespace { return "[[:space:]]" }
            return "[^[:alnum:]_[:space:]]"
        }
        return "(?<!\(cls(first)))" + escaped + "(?!\(cls(last)))"
    }

    private func check(_ r: Int32) throws -> Bool {
        if r < 0 { throw SearchError.searchFailed(String(cString: rk_error(re))) }
        return r == 1
    }

    /// First match at or after `from` that ends by `limit`.
    public func find(in buf: UnsafeRawBufferPointer, from: Int, limit: Int? = nil, notEmptyAtFrom: Bool = false) throws -> Range<Int>? {
        var s = 0, e = 0
        let base = buf.baseAddress?.assumingMemoryBound(to: CChar.self) ?? Self.empty
        guard try check(rk_find(re, base, buf.count, from, limit ?? buf.count, notEmptyAtFrom ? 1 : 0, &s, &e)) else { return nil }
        return s..<e
    }

    /// Last match that starts at or after `lo` and ends by `before`.
    public func findLast(in buf: UnsafeRawBufferPointer, lo: Int = 0, before: Int) throws -> Range<Int>? {
        var s = 0, e = 0
        let base = buf.baseAddress?.assumingMemoryBound(to: CChar.self) ?? Self.empty
        guard try check(rk_find_last(re, base, buf.count, lo, before, &s, &e)) else { return nil }
        return s..<e
    }

    /// Every match in `range`; with `replacement`, the formatted replacement bytes too. Return false to stop.
    @discardableResult
    public func each(in buf: UnsafeRawBufferPointer, range: Range<Int>? = nil, replacement: String? = nil,
                     _ body: (Range<Int>, [UInt8]?) -> Bool) throws -> Int {
        final class Box { let body: (Range<Int>, [UInt8]?) -> Bool; init(_ b: @escaping (Range<Int>, [UInt8]?) -> Bool) { body = b } }
        return try withoutActuallyEscaping(body) { body in
            let box = Box(body)
            let ctx = Unmanaged.passUnretained(box).toOpaque()
            let r = range ?? 0..<buf.count
            let base = buf.baseAddress?.assumingMemoryBound(to: CChar.self) ?? Self.empty
            let fmt = replacement.map { options.mode == .extended ? ExtendedEscapes.decode($0) : $0 }
            let n: Int = (fmt.map { Array($0.utf8) }).withUnsafeOptionalBytes { fmtPtr, fmtLen in
                rk_each(re, base, buf.count, r.lowerBound, r.upperBound, fmtPtr, fmtLen, literalReplacement ? 1 : 0, ctx) { ctx, s, e, rep, len in
                    let box = Unmanaged<Box>.fromOpaque(ctx!).takeUnretainedValue()
                    let bytes = rep.map { Array(UnsafeRawBufferPointer(start: $0, count: len)) }
                    return box.body(s..<e, bytes) ? 1 : 0
                }
            }
            if n < 0 { throw SearchError.searchFailed(String(cString: rk_error(re))) }
            return n
        }
    }

    /// The match that starts exactly at `at`, with its formatted replacement when one is given.
    public func match(at: Int, in buf: UnsafeRawBufferPointer, replacement: String? = nil) throws -> (Range<Int>, [UInt8]?)? {
        var end = 0
        var out: UnsafeMutablePointer<CChar>?
        var outLen = 0
        let base = buf.baseAddress?.assumingMemoryBound(to: CChar.self) ?? Self.empty
        let fmt = replacement.map { options.mode == .extended ? ExtendedEscapes.decode($0) : $0 }
        let r: Int32 = (fmt.map { Array($0.utf8) }).withUnsafeOptionalBytes { fmtPtr, fmtLen in
            withUnsafeMutablePointer(to: &out) { outPtr in
                rk_match_at(re, base, buf.count, at, &end, fmtPtr, fmtLen, literalReplacement ? 1 : 0,
                            fmt == nil ? nil : outPtr, &outLen)
            }
        }
        guard try check(r) else { return nil }
        defer { rk_free_string(out) }
        let rep = out.map { Array(UnsafeRawBufferPointer(start: $0, count: outLen)) }
        return (at..<end, fmt == nil ? nil : (rep ?? []))
    }

    private static let empty: UnsafePointer<CChar> = UnsafePointer(strdup(""))!
}

private extension Optional where Wrapped == [UInt8] {
    func withUnsafeOptionalBytes<R>(_ body: (UnsafePointer<CChar>?, Int) -> R) -> R {
        guard let bytes = self else { return body(nil, 0) }
        if bytes.isEmpty { return "".withCString { body($0, 0) } }
        return bytes.withUnsafeBufferPointer { p in
            p.baseAddress!.withMemoryRebound(to: CChar.self, capacity: bytes.count) { body($0, bytes.count) }
        }
    }
}

/// Wording of the Find window's scope suffix.
public enum SearchScope {
    case selection, wholeFile, startToCaret, caretToEnd
    public init(inSelection: Bool, wrap: Bool, backward: Bool) {
        self = inSelection ? .selection : wrap ? .wholeFile : backward ? .startToCaret : .caretToEnd
    }
    public var text: String {
        switch self {
        case .selection: return "in selected text"
        case .wholeFile: return "in entire file"
        case .startToCaret: return "from start-of-file to caret"
        case .caretToEnd: return "from caret to end-of-file"
        }
    }
}

/// Find in Files filters: space-separated wildcards, `!pattern` excludes files, `!/folder` excludes folders
/// directly under the search folder, `!+/folder` at any depth (`\` accepted as well as `/`).
public struct FileFilter: Sendable {
    public var include: [String] = []
    public var exclude: [String] = []
    public var excludeTopFolders: [String] = []
    public var excludeAnyFolders: [String] = []

    public init(_ text: String) {
        for raw in text.split(whereSeparator: { $0 == " " || $0 == ";" }).map(String.init) where !raw.isEmpty {
            if raw.hasPrefix("!+/") || raw.hasPrefix("!+\\") { excludeAnyFolders.append(String(raw.dropFirst(3))) }
            else if raw.hasPrefix("!/") || raw.hasPrefix("!\\") { excludeTopFolders.append(String(raw.dropFirst(2))) }
            else if raw.hasPrefix("!") { exclude.append(String(raw.dropFirst())) }
            else { include.append(raw) }
        }
    }

    public func accepts(fileName: String) -> Bool {
        if exclude.contains(where: { Self.wildcard($0, fileName) }) { return false }
        return include.isEmpty || include.contains { Self.wildcard($0, fileName) }
    }

    public func skips(folder name: String, depth: Int) -> Bool {
        if excludeAnyFolders.contains(where: { Self.wildcard($0, name) }) { return true }
        return depth == 1 && excludeTopFolders.contains { Self.wildcard($0, name) }
    }

    /// `*` any run, `?` one character; case-insensitive like the Mac file system.
    public static func wildcard(_ pattern: String, _ name: String) -> Bool {
        let p = Array(pattern.lowercased()), n = Array(name.lowercased())
        var pi = 0, ni = 0, star = -1, mark = 0
        while ni < n.count {
            if pi < p.count && (p[pi] == "?" || p[pi] == n[ni]) { pi += 1; ni += 1 }
            else if pi < p.count && p[pi] == "*" { star = pi; mark = ni; pi += 1 }
            else if star >= 0 { pi = star + 1; mark += 1; ni = mark }
            else { return false }
        }
        while pi < p.count && p[pi] == "*" { pi += 1 }
        return pi == p.count
    }
}

/// Recently used Find what / Replace with / Filters / Directory entries, newest first.
public struct SearchHistory: Codable, Equatable, Sendable {
    public private(set) var items: [String] = []
    public var limit = 10
    public init(items: [String] = [], limit: Int = 10) { self.items = items; self.limit = limit }
    public mutating func add(_ s: String) {
        guard !s.isEmpty else { return }
        items.removeAll { $0 == s }
        items.insert(s, at: 0)
        if items.count > limit { items.removeLast(items.count - limit) }
    }
    public mutating func remove(_ s: String) { items.removeAll { $0 == s } }

    /// Entries at least this long work during the session but aren't saved for the next one.
    public static let longestSaved = 2046
    /// The history as saved for the next session.
    public var forSaving: SearchHistory { SearchHistory(items: items.filter { $0.count <= Self.longestSaved }, limit: limit) }
}

/// Up/Down in a box with history, without opening the list: Down goes to older entries, Up to newer ones, and Up
/// past the newest brings back what was typed before cycling started (the draft).
public struct HistoryCursor: Equatable, Sendable {
    /// -1 = the draft.
    public private(set) var index = -1
    public private(set) var draft = ""
    public init() {}

    /// The text to show after one step, or nil when there is nowhere to go.
    public mutating func step(older: Bool, items: [String], current: String) -> String? {
        if index == -1 { draft = current }
        if index >= items.count { index = items.count - 1 }
        let next = index + (older ? 1 : -1)
        guard next >= -1, next < items.count else { return nil }
        index = next
        return next == -1 ? draft : items[next]
    }

    /// The user typed or the list changed: cycling starts again from the draft.
    public mutating func reset() { index = -1; draft = "" }

    /// After the entry shown was removed: the same position now holds the next older entry.
    public mutating func removedCurrent(items: [String]) -> String {
        if index >= items.count { index = items.count - 1 }
        return index == -1 ? draft : items[index]
    }
}

/// One line of the Search results: the source line, where the matches are in it, and where they are in the file.
public struct SearchHit: Sendable, Equatable {
    /// 0-based line number.
    public var line: Int
    /// Line text without its line ending, cut to 1024 bytes with "..." when longer.
    public var text: String
    /// Matched parts of `text` (UTF-8 offsets); matches beyond the cut aren't shown.
    public var highlights: [Range<Int>]
    /// The matches themselves, as byte ranges in the file.
    public var matches: [Range<Int>]
    /// Byte offset of the line's start in the file.
    public var lineStart: Int
}

public enum HitCollector {
    public static let maxLineBytes = 1024

    /// Collects hits in `range` (or the whole buffer). `onlyLines` limits the search to those lines (line filter).
    public static func collect(_ p: SearchPattern, in buf: UnsafeRawBufferPointer, range: Range<Int>? = nil,
                               oneEntryPerLine: Bool = true, onlyLines: Set<Int>? = nil, limit: Int = .max) throws -> [SearchHit] {
        var hits: [SearchHit] = []
        var line = 0, lineStart = 0, scan = 0
        let bytes = buf.bindMemory(to: UInt8.self)
        func advance(to pos: Int) {
            while scan < pos {
                let c = bytes[scan]
                if c == 0x0A || (c == 0x0D && (scan + 1 >= bytes.count || bytes[scan + 1] != 0x0A)) {
                    line += 1; lineStart = scan + 1
                }
                scan += 1
            }
        }
        func lineEnd(from s: Int) -> Int {
            var e = s
            while e < bytes.count && bytes[e] != 0x0A && bytes[e] != 0x0D { e += 1 }
            return e
        }
        try p.each(in: buf, range: range) { m, _ in
            advance(to: m.lowerBound)
            if let only = onlyLines, !only.contains(line) { return true }
            let end = lineEnd(from: lineStart)
            let cut = min(end, lineStart + maxLineBytes)
            var cutAt = cut
            while cutAt > lineStart && cutAt < end && (bytes[cutAt] & 0xC0) == 0x80 { cutAt -= 1 }
            let hl = max(m.lowerBound, lineStart) - lineStart
            let hu = min(m.upperBound, cutAt) - lineStart
            let highlight = hl < hu ? [hl..<hu] : (m.isEmpty && hl <= cutAt - lineStart ? [hl..<hl] : [])
            if oneEntryPerLine, var last = hits.last, last.line == line {
                last.highlights += highlight
                last.matches.append(m)
                hits[hits.count - 1] = last
            } else {
                var text = String(decoding: UnsafeRawBufferPointer(rebasing: buf[lineStart..<cutAt]), as: UTF8.self)
                if cutAt < end { text += "..." }
                hits.append(SearchHit(line: line, text: text, highlights: highlight, matches: [m], lineStart: lineStart))
            }
            return hits.count < limit
        }
        return hits
    }
}
