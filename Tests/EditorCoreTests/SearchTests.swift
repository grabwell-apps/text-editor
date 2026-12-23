import XCTest
@testable import EditorCore

final class SearchTests: XCTestCase {
    func all(_ text: String, _ pattern: String, _ o: SearchOptions = SearchOptions()) throws -> [String] {
        let p = try SearchPattern(pattern, options: o)
        let bytes = Array(text.utf8)
        var out: [String] = []
        try bytes.withUnsafeBytes { buf in
            try p.each(in: buf) { r, _ in out.append(String(decoding: bytes[r], as: UTF8.self)); return true }
        }
        return out
    }
    func replaceAll(_ text: String, _ pattern: String, _ rep: String, _ o: SearchOptions) throws -> String {
        let p = try SearchPattern(pattern, options: o)
        var bytes = Array(text.utf8)
        var edits: [(Range<Int>, [UInt8])] = []
        try bytes.withUnsafeBytes { buf in try p.each(in: buf, replacement: rep) { r, b in edits.append((r, b!)); return true } }
        for (r, b) in edits.reversed() { bytes.replaceSubrange(r, with: b) }
        return String(decoding: bytes, as: UTF8.self)
    }
    let regex = SearchOptions(mode: .regex, matchCase: true)

    func testNormalModeIsLiteral() throws {
        XCTAssertEqual(try all("a.b axb a.b", "a.b"), ["a.b", "a.b"])
        XCTAssertEqual(try all("(x) [y] {z} $1 ^", "$1"), ["$1"])
    }
    func testCase() throws {
        XCTAssertEqual(try all("Привет привет ПРИВЕТ", "привет").count, 3)
        XCTAssertEqual(try all("Привет привет ПРИВЕТ", "привет", SearchOptions(matchCase: true)).count, 1)
    }
    func testWholeWord() throws {
        let w = SearchOptions(wholeWord: true)
        XCTAssertEqual(try all("cat concat cat_ cats cat.", "cat", w), ["cat", "cat"])
        XCTAssertEqual(try all("a->b x-> ->->", "->", w).count, 2, "punctuation needs a non-punctuation neighbour")
        XCTAssertEqual(try all("naïve naïveté", "naïve", w), ["naïve"])
    }
    func testExtended() {
        XCTAssertEqual(ExtendedEscapes.decode(#"a\tb\r\nc\\d\x41é\o101\d065\b01000001\q"#), "a\tb\r\nc\\dAéAAA\\q")
    }
    func testExtendedSearchAndReplace() throws {
        let o = SearchOptions(mode: .extended)
        XCTAssertEqual(try replaceAll("a\r\nb\r\n", #"\r\n"#, #"\n"#, o), "a\nb\n")
    }
    func testRegexBasics() throws {
        XCTAssertEqual(try all("x=1 y=22 z=333", #"\d+"#, regex), ["1", "22", "333"])
        XCTAssertEqual(try all("one\ntwo\nthree", "^t\\w+$", regex), ["two", "three"])
        XCTAssertEqual(try all("a\nb", "a.b", regex), [])
        XCTAssertEqual(try all("a\nb", "a.b", SearchOptions(mode: .regex, dotMatchesNewline: true)), ["a\nb"])
        XCTAssertEqual(try all("a\nb", "(?s)a.b", regex), ["a\nb"], "inline flags override")
        XCTAssertEqual(try all("ABC abc", "(?i)abc", regex).count, 2)
    }
    func testUnicodeAware() throws {
        XCTAssertEqual(try all("日本語 é", ".", regex), ["日", "本", "語", " ", "é"])
        XCTAssertEqual(try all("über straße", #"\w+"#, regex), ["über", "straße"])
        XCTAssertEqual(try all("ÄÖÜ äöü", "[[:upper:]]+", regex), ["ÄÖÜ"])
    }
    func testBoostFeatures() throws {
        XCTAssertEqual(try all("price: 42", #"price: \K\d+"#, regex), ["42"])
        XCTAssertEqual(try all("x (a(b)c) y", #"\((?:[^()]++|(?R))*\)"#, regex), ["(a(b)c)"])
        XCTAssertEqual(try all("cat category", #"\<cat\>"#, regex), ["cat"])
        XCTAssertEqual(try all("aaa", "a++a", regex), [])
        XCTAssertEqual(try all("foo bar", #"(?:foo)(*SKIP)(*FAIL)|\w+"#, regex), ["bar"])
        XCTAssertEqual(try all("ab\r\ncd\ref\ngh", #"\R"#, regex).count, 3)
    }
    func testRegexReplacement() throws {
        XCTAssertEqual(try replaceAll("2026-12-17", #"(\d+)-(\d+)-(\d+)"#, #"$3/$2/$1"#, regex), "17/12/2026")
        XCTAssertEqual(try replaceAll("hello world", #"(\w)(\w*)"#, #"\u$1$2"#, regex), "Hello World")
        XCTAssertEqual(try replaceAll("hello", #"\w+"#, #"\U$0"#, regex), "HELLO")
        XCTAssertEqual(try replaceAll("a1 b", #"([a-z])(\d)?"#, #"(?2[$2]:[-])"#, regex), "[1] [-]")
        XCTAssertEqual(try replaceAll("x", "x", #"$$"#, regex), "$")
    }
    func testNormalReplacementIsLiteral() throws {
        XCTAssertEqual(try replaceAll("a b", "a", #"$0\1"#, SearchOptions()), #"$0\1 b"#)
    }
    func testInvalidRegex() {
        XCTAssertThrowsError(try SearchPattern("(unclosed", options: regex)) { e in
            guard case SearchError.invalidRegex(let msg) = e else { return XCTFail() }
            XCTAssertFalse(msg.isEmpty)
        }
        XCTAssertThrowsError(try SearchPattern("", options: SearchOptions()))
    }
    func testFindForwardBackwardAndLimits() throws {
        let p = try SearchPattern("ab", options: SearchOptions())
        let bytes = Array("ab ab ab".utf8)
        try bytes.withUnsafeBytes { buf in
            XCTAssertEqual(try p.find(in: buf, from: 1), 3..<5)
            XCTAssertNil(try p.find(in: buf, from: 7))
            XCTAssertNil(try p.find(in: buf, from: 1, limit: 4))
            XCTAssertEqual(try p.findLast(in: buf, before: 6), 3..<5)
            XCTAssertNil(try p.findLast(in: buf, before: 1))
        }
    }
    func testEmptyMatches() throws {
        let p = try SearchPattern("^", options: regex)
        let bytes = Array("a\nb".utf8)
        try bytes.withUnsafeBytes { buf in
            XCTAssertEqual(try p.find(in: buf, from: 0), 0..<0)
            XCTAssertEqual(try p.find(in: buf, from: 0, notEmptyAtFrom: true), 2..<2)
            XCTAssertTrue(p.matchedEmpty)
        }
        XCTAssertEqual(try all("a\nb", "^", regex).count, 2)
    }
    func testMatchAtForSingleReplace() throws {
        let p = try SearchPattern(#"(\w+)@(\w+)"#, options: regex)
        let bytes = Array("mail bob@host now".utf8)
        try bytes.withUnsafeBytes { buf in
            let m = try p.match(at: 5, in: buf, replacement: "$2:$1")
            XCTAssertEqual(m?.0, 5..<13)
            XCTAssertEqual(m.flatMap { $0.1 }.map { String(decoding: $0, as: UTF8.self) }, "host:bob")
            XCTAssertNil(try p.match(at: 4, in: buf))
        }
    }
    func testLookbehindSeesTextBeforeRange() throws {
        let p = try SearchPattern(#"(?<=x)y"#, options: regex)
        let bytes = Array("xy".utf8)
        try bytes.withUnsafeBytes { buf in XCTAssertEqual(try p.find(in: buf, from: 1), 1..<2) }
    }
    func testFilters() {
        let f = FileFilter("*.swift *.h !*Tests.swift !/build !+/.git")
        XCTAssertTrue(f.accepts(fileName: "Search.swift"))
        XCTAssertTrue(f.accepts(fileName: "X.H"))
        XCTAssertFalse(f.accepts(fileName: "SearchTests.swift"))
        XCTAssertFalse(f.accepts(fileName: "readme.md"))
        XCTAssertTrue(f.skips(folder: "build", depth: 1))
        XCTAssertFalse(f.skips(folder: "build", depth: 2))
        XCTAssertTrue(f.skips(folder: ".git", depth: 3))
        XCTAssertTrue(FileFilter("").accepts(fileName: "anything"))
        XCTAssertTrue(FileFilter.wildcard("a?c*", "abcdef"))
    }
    func testHeaderLabelAndHistory() {
        XCTAssertEqual(SearchOptions(matchCase: true, wholeWord: true).headerLabel, "Normal: Case/Word")
        XCTAssertEqual(SearchOptions(mode: .regex, wholeWord: true, dotMatchesNewline: true).headerLabel, "RegEx.")
        var h = SearchHistory(limit: 2)
        h.add("a"); h.add("b"); h.add("a"); h.add("c")
        XCTAssertEqual(h.items, ["c", "a"])
    }
}

final class HitCollectorTests: XCTestCase {
    func hits(_ text: String, _ pat: String, oneEntry: Bool = true, only: Set<Int>? = nil) throws -> [SearchHit] {
        let p = try SearchPattern(pat, options: SearchOptions())
        return try Array(text.utf8).withUnsafeBytes { try HitCollector.collect(p, in: $0, oneEntryPerLine: oneEntry, onlyLines: only) }
    }
    func testLinesAndHighlights() throws {
        let h = try hits("foo\r\nbar foo foo\rbaz\nfoo", "foo")
        XCTAssertEqual(h.map(\.line), [0, 1, 3])
        XCTAssertEqual(h[1].text, "bar foo foo")
        XCTAssertEqual(h[1].highlights, [4..<7, 8..<11])
        XCTAssertEqual(h[1].matches.count, 2)
        XCTAssertEqual(h[2].lineStart, 21)
        XCTAssertEqual(try hits("foo foo", "foo", oneEntry: false).count, 2)
        XCTAssertEqual(try hits("foo\nfoo\nfoo", "foo", only: [1]).map(\.line), [1])
    }
    func testLongLinesAreCut() throws {
        let long = String(repeating: "é", count: 600) + "needle"
        let h = try hits(long, "needle")
        XCTAssertTrue(h[0].text.hasSuffix("..."))
        XCTAssertEqual(h[0].highlights, [], "match beyond the cut is not emphasised")
        XCTAssertLessThanOrEqual(h[0].text.utf8.count, 1024 + 3)
    }

    // Notepad++ recorded searches (manual's example: mark lines without ABC, bookmark them).
    func testNppSearchSequence() throws {
        typealias A = NppShortcuts.Action
        let acts = [A(type: 3, message: 1700, wParam: 0, lParam: 0, text: ""),
                    A(type: 3, message: 1601, wParam: 0, lParam: 0, text: "^(?-s)(?!.*ABC).*"),
                    A(type: 3, message: 1625, wParam: 0, lParam: 2, text: ""),
                    A(type: 3, message: 1702, wParam: 0, lParam: 786, text: ""),
                    A(type: 3, message: 1701, wParam: 0, lParam: 1615, text: "")]
        let steps = try XCTUnwrap(NppShortcuts.steps(of: .init(name: "m", key: nil, actions: acts), table: [:]))
        guard case let .search(s) = steps.first else { return XCTFail("not a search step") }
        XCTAssertEqual(s.action, .markAll)
        XCTAssertEqual(s.find, "^(?-s)(?!.*ABC).*")
        XCTAssertEqual(s.options.mode, .regex)
        XCTAssertTrue(s.options.matchCase && !s.options.wholeWord && s.bookmarkLine && s.wrap && !s.backward && !s.purge)

        // Backward Find Next becomes Find Previous; projects come from the same bits for project actions.
        let back = SearchStep.fromNpp([(1601, 0, "x"), (1702, 256, ""), (1701, 1, "")])
        XCTAssertEqual(back?.action, .findPrevious)
        let proj = SearchStep.fromNpp([(1601, 0, "x"), (1702, 128 | 512, ""), (1701, 1666, "")])
        XCTAssertEqual(proj?.projects, [true, false, true])
        XCTAssertNil(SearchStep.fromNpp([(1601, 0, "x"), (1701, 4242, "")]), "unknown action")
        // A sequence cut off before its action skips the macro.
        XCTAssertNil(NppShortcuts.steps(of: .init(name: "m", key: nil, actions: Array(acts.dropLast())), table: [:]))
        // Steps survive saving (macros are stored as JSON).
        let data = try JSONEncoder().encode(steps)
        XCTAssertEqual(try JSONDecoder().decode([MacroStep].self, from: data), steps)
    }

    func testHistoryCursor() {
        var c = HistoryCursor()
        let items = ["new", "mid", "old"]
        XCTAssertNil(c.step(older: false, items: items, current: "typed"), "nothing newer than the draft")
        XCTAssertEqual(c.step(older: true, items: items, current: "typed"), "new")
        XCTAssertEqual(c.step(older: true, items: items, current: "new"), "mid")
        XCTAssertEqual(c.step(older: true, items: items, current: "mid"), "old")
        XCTAssertNil(c.step(older: true, items: items, current: "old"), "nothing older")
        XCTAssertEqual(c.step(older: false, items: items, current: "old"), "mid")
        XCTAssertEqual(c.step(older: false, items: items, current: "mid"), "new")
        XCTAssertEqual(c.step(older: false, items: items, current: "new"), "typed", "Up past the newest restores the draft")
        _ = c.step(older: true, items: items, current: "typed"); _ = c.step(older: true, items: items, current: "new")
        XCTAssertEqual(c.removedCurrent(items: ["new", "old"]), "old", "after removing mid, the next older shows")
        XCTAssertEqual(c.removedCurrent(items: ["new"]), "new", "removing the last moves up")
    }
}
