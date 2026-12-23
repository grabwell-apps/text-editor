import XCTest
@testable import EditorCore

final class EditingTests: XCTestCase {
    func testCaseConversions() {
        XCTAssertEqual(CaseConversion.upper.apply("abc Déjà"), "ABC DÉJÀ")
        XCTAssertEqual(CaseConversion.proper.apply("hello wORLD, don't stop"), "Hello World, Don't Stop")
        XCTAssertEqual(CaseConversion.properBlend.apply("hello wORLD"), "Hello WORLD")
        XCTAssertEqual(CaseConversion.sentence.apply("hELLO there. how ARE you? fine"), "Hello there. How are you? Fine")
        XCTAssertEqual(CaseConversion.sentenceBlend.apply("hELLO there. hOW"), "HELLO there. HOW")
        XCTAssertEqual(CaseConversion.invert.apply("aBc1"), "AbC1")
        var g = SplitMix(seed: 1)
        let r = CaseConversion.random.apply("abcdefghij", random: &g)
        XCTAssertEqual(r.lowercased(), "abcdefghij")
    }

    func testSorts() {
        let l = ["b", "B", "a10", "a2", "A"]
        XCTAssertEqual(LineSort.lexicographic.sort(l, ascending: true), ["A", "B", "a10", "a2", "b"])
        XCTAssertEqual(LineSort.lexicographicIgnoreCase.sort(l, ascending: true), ["A", "a10", "a2", "b", "B"])
        XCTAssertEqual(LineSort.integer.sort(["xyz11", "xyz9", "10", "2", "-5", "192.168.1.10", "192.168.1.9"], ascending: true),
                       ["-5", "2", "10", "192.168.1.9", "192.168.1.10", "xyz9", "xyz11"])
        XCTAssertEqual(LineSort.decimalDot.sort(["1.5", "1.25", "-3", "x"], ascending: true), ["x", "-3", "1.25", "1.5"])
        XCTAssertEqual(LineSort.decimalComma.sort(["1,5", "1,25"], ascending: false), ["1,5", "1,25"])
        XCTAssertEqual(LineSort.length.sort(["ccc", "a", "bb", "d"], ascending: true), ["a", "d", "bb", "ccc"])
        XCTAssertEqual(LineSort.locale.sort(["file10", "File2", "file1"], ascending: true), ["file1", "File2", "file10"])
        // Column keys sort whole lines.
        XCTAssertEqual(LineSort.lexicographic.sort(["1 b", "2 a"], keys: ["b", "a"], ascending: true), ["2 a", "1 b"])
    }

    func testLineOps() {
        XCTAssertEqual(LineOps.removeDuplicates(["a", "b", "a", "c", "b"]), ["a", "b", "c"])
        XCTAssertEqual(LineOps.removeConsecutiveDuplicates(["a", "a", "b", "a"]), ["a", "b", "a"])
        XCTAssertEqual(LineOps.removeEmpty(["a", "", " \t", "b"], blankToo: false), ["a", " \t", "b"])
        XCTAssertEqual(LineOps.removeEmpty(["a", "", " \t", "b"], blankToo: true), ["a", "b"])
        XCTAssertEqual(LineOps.trimTrailing("  a b \t"), "  a b")
        XCTAssertEqual(LineOps.trimLeading(" \t a "), "a ")
        XCTAssertEqual(LineOps.tabsToSpaces("a\tb\t\tc", tabWidth: 4), "a   b       c")
        XCTAssertEqual(LineOps.spacesToTabs("        x  y", tabWidth: 4, leadingOnly: true), "\t\tx  y")
        XCTAssertEqual(LineOps.spacesToTabs("ab      x", tabWidth: 4, leadingOnly: false), "ab\t\tx")
        XCTAssertEqual(LineOps.redact("ab\ncd", mask: "█"), "██\n██")
    }

    func testComments() {
        let lines = ["  int a;", "", "// b"]
        XCTAssertEqual(Comments.apply(.toggle, lines: lines, line: "//", blockStart: "/*", blockEnd: "*/"), ["  // int a;", "", "b"])
        XCTAssertEqual(Comments.apply(.comment, lines: lines, line: "//", blockStart: "", blockEnd: ""), ["  // int a;", "", "// // b"])
        XCTAssertEqual(Comments.apply(.uncomment, lines: ["  //x", "// y"], line: "//", blockStart: "", blockEnd: ""), ["  x", "y"])
        XCTAssertEqual(Comments.apply(.toggle, lines: ["p { }"], line: "", blockStart: "/*", blockEnd: "*/"), ["/* p { } */"])
        XCTAssertEqual(Comments.apply(.toggle, lines: ["/* p { } */"], line: "", blockStart: "/*", blockEnd: "*/"), ["p { }"])
        XCTAssertEqual(Comments.removeBlock("/* x */", start: "/*", end: "*/"), "x")
        XCTAssertNil(Comments.removeBlock("x", start: "/*", end: "*/"))
    }

    func testCompletion() {
        XCTAssertEqual(CompletionRules.words(in: "foo bar foo3 x 1.25 _a"), ["_a", "1", "25", "bar", "foo", "foo3"].filter { $0.count >= 2 }.sorted { $0.lowercased() < $1.lowercased() })
        XCTAssertEqual(CompletionRules.matches(["Print", "printf", "pow"], prefix: "pri", ignoreCase: true), ["Print", "printf"])
        XCTAssertTrue(CompletionRules.shouldInsertCloser(open: "(", close: ")", before: "f", after: nil))
        XCTAssertFalse(CompletionRules.shouldInsertCloser(open: "(", close: ")", before: nil, after: "x"))
        XCTAssertFalse(CompletionRules.shouldInsertCloser(open: "'", close: "'", before: "n", after: nil))
        XCTAssertEqual(CompletionRules.tagToClose(lineBefore: "  <div class=\"a\">"), "div")
        XCTAssertNil(CompletionRules.tagToClose(lineBefore: "<br>"))
        XCTAssertNil(CompletionRules.tagToClose(lineBefore: "<x/>"))
        let xml = """
            <?xml version="1.0"?><NotepadPlus><AutoComplete language="t"><Environment ignoreCase="yes" startFunc="(" stopFunc=")" paramSeparator="," />
            <KeyWord name="abs" func="yes"><Overload retVal="int" descr="absolute value"><Param name="int x" /></Overload></KeyWord>
            <KeyWord name="if" /></AutoComplete></NotepadPlus>
            """
        let api = CompletionAPI.parseNotepadPlusPlusXML(Data(xml.utf8))!
        XCTAssertTrue(api.ignoreCase)
        XCTAssertEqual(api.entries.map(\.name), ["abs", "if"])
        XCTAssertEqual(api.callTip(api.entry(named: "ABS")!, overload: 0), "int abs(int x)\nabsolute value")
    }

    func testUserCommands() {
        let d = UserDefaults(suiteName: "texteditor.tests.commands")!
        d.removePersistentDomain(forName: "texteditor.tests.commands")
        let u = UserCommands(defaults: d)
        XCTAssertTrue(u.isTrusted)
        XCTAssertEqual(u.macros.first?.name, "Trim Trailing Space and Save")
        u.runCommands = u.runCommands + [RunCommand(name: "x", command: "echo")]
        XCTAssertTrue(u.isTrusted)
        d.set(try! JSONEncoder().encode([RunCommand(name: "evil", command: "rm")]), forKey: "runCommands")   // edited behind our back
        XCTAssertFalse(u.isTrusted)
        u.trust()
        XCTAssertTrue(u.isTrusted)
        d.removePersistentDomain(forName: "texteditor.tests.commands")

        XCTAssertEqual(RunVariables.expand("open $(FILE_NAME) %HOME%/%NOPE%", variables: ["FILE_NAME": "a.txt"], environment: ["HOME": "/h"]),
                       "open a.txt /h/%NOPE%")
        XCTAssertEqual(RunVariables.fileVariables(path: "/x/y.tar.gz", untitledName: "")["NAME_PART"], "y.tar")
    }

    func testHashesAndNumbers() {
        XCTAssertEqual(HashKind.md5.digest(text: "abc", perLine: false), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(HashKind.sha1.digest(text: "abc", perLine: false), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(HashKind.sha256.digest(text: "a\nb", perLine: true).split(separator: "\n").count, 2)
        XCTAssertEqual(ColumnNumbers.make(rows: 4, start: 8, step: 1, repeat: 1, base: 10, uppercase: false, leading: .zeros), ["08", "09", "10", "11"])
        XCTAssertEqual(ColumnNumbers.make(rows: 4, start: 1, step: 2, repeat: 2, base: 16, uppercase: true, leading: .none), ["1", "1", "3", "3"])
        XCTAssertEqual(ColumnNumbers.make(rows: 2, start: 9, step: 1, repeat: 1, base: 2, uppercase: false, leading: .spaces), ["1001", "1010"])
        XCTAssertFalse(ColumnNumbers.digitsValid("1G", base: 16))
    }

    func testSettingsDefaults() {
        let d = UserDefaults(suiteName: "texteditor.tests.edset")!
        d.removePersistentDomain(forName: "texteditor.tests.edset")
        let s = EditorSettings(defaults: d)
        XCTAssertEqual(s.indent(for: "python"), IndentSettings(useDefault: false, size: 4, useTabs: true))
        s.indentTable = ["python": IndentSettings(useDefault: false, size: 2, useTabs: false)]
        XCTAssertEqual(s.indent(for: "python").size, 2)
        XCTAssertEqual(s.autoIndent, .advanced)
        XCTAssertEqual(s.searchURL(for: "a b")?.absoluteString, "https://www.google.com/search?q=a%20b")
        s.searchEngine = 4; s.searchEngineURL = "ftp://x"
        XCTAssertTrue(s.searchURL(for: "q")!.absoluteString.hasPrefix("https://www.google.com"))
        d.removePersistentDomain(forName: "texteditor.tests.edset")
    }
}

/// Deterministic generator for tests.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
