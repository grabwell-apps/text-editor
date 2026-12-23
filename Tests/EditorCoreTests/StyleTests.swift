import XCTest
@testable import EditorCore

final class StyleTests: XCTestCase {
    /// Our own sample in the UDL 2.1 layout.
    let toyXML = """
    <?xml version="1.0" encoding="UTF-8" ?>
    <NotepadPlus>
        <UserLang name="Toy" ext="toy ty" udlVersion="2.1">
            <Settings>
                <Global caseIgnored="yes" allowFoldOfComments="no" foldCompact="no" forcePureLC="2" decimalSeparator="1" />
                <Prefix Keywords1="no" Keywords2="yes" Keywords3="no" Keywords4="no" Keywords5="no" Keywords6="no" Keywords7="no" Keywords8="no" />
            </Settings>
            <KeywordLists>
                <Keywords name="Comments">00-- 00# 01\\ 02 03{* 04*}</Keywords>
                <Keywords name="Numbers, prefix2">0x</Keywords>
                <Keywords name="Numbers, extras1">A B C D E F</Keywords>
                <Keywords name="Operators1">+ - ( )</Keywords>
                <Keywords name="Folders in code1, open">{</Keywords>
                <Keywords name="Folders in code1, close">}</Keywords>
                <Keywords name="Keywords1">begin end &quot;else if&quot;</Keywords>
                <Keywords name="Keywords2">@</Keywords>
                <Keywords name="Delimiters">00&quot; 01\\ 02&quot; 03` 04 05((EOL `))</Keywords>
            </KeywordLists>
            <Styles>
                <WordsStyle name="DEFAULT" fgColor="112233" bgColor="FFFFFF" colorStyle="0" fontName="" fontStyle="0" nesting="0" />
                <WordsStyle name="KEYWORDS1" fgColor="0000FF" bgColor="FFFFFF" colorStyle="1" fontName="Menlo" fontStyle="3" nesting="0" />
                <WordsStyle name="DELIMITERS1" fgColor="808080" bgColor="EEEEEE" fontName="" fontStyle="0" nesting="1280" />
            </Styles>
        </UserLang>
    </NotepadPlus>
    """

    func testUDLReadsTheXMLLayout() throws {
        let l = try XCTUnwrap(UserLanguage.read(xml: Data(toyXML.utf8)).first)
        XCTAssertEqual(l.name, "Toy")
        XCTAssertEqual(l.extensions, "toy ty")
        XCTAssertTrue(l.ignoreCase)
        XCTAssertEqual(l.lineCommentPosition, 2)
        XCTAssertEqual(l.decimalSeparator, 1)
        XCTAssertEqual(l.prefixMode, [false, true, false, false, false, false, false, false])
        XCTAssertEqual(l.lineCommentOpen, "-- #")
        XCTAssertEqual(l.lineCommentContinue, "\\")
        XCTAssertEqual(l.lineCommentClose, "")
        XCTAssertEqual(l.commentOpen, "{*")
        XCTAssertEqual(l.commentClose, "*}")
        XCTAssertEqual(l.delimiters[0], .init(open: "\"", escape: "\\", close: "\""))
        XCTAssertEqual(l.delimiters[1], .init(open: "`", escape: "", close: "((EOL `))"))
        XCTAssertEqual(l.keywords[0], "begin end \"else if\"")
        XCTAssertEqual(l.styles[0].fgInherit, true)
        XCTAssertEqual(l.styles[4].fg, 0x0000FF)
        XCTAssertFalse(l.styles[4].fgInherit)
        XCTAssertTrue(l.styles[4].bgInherit)
        XCTAssertTrue(l.styles[4].bold && l.styles[4].italic && !l.styles[4].underline)
        XCTAssertEqual(l.styles[16].nesting, 1280)          // Comment + Keyword 1
        XCTAssertFalse(l.styles[16].fgInherit || l.styles[16].bgInherit)
    }

    func testUDLWritesWhatItReads() throws {
        let l = try XCTUnwrap(UserLanguage.read(xml: Data(toyXML.utf8)).first)
        let again = try XCTUnwrap(UserLanguage.read(xml: UserLanguage.xml([l])).first)
        XCTAssertEqual(l, again)
        let text = String(decoding: UserLanguage.xml([l]), as: UTF8.self)
        XCTAssertTrue(text.contains("00-- 00# 01\\ 02 03{* 04*}"), text)
        XCTAssertTrue(text.contains("05((EOL `))"))
        XCTAssertTrue(text.contains("udlVersion=\"2.1\""))
    }

    func testFieldTokensAndLexerSettings() throws {
        XCTAssertEqual(UserLanguage.tokens("a  ((EOL `)) b"), ["a", "((EOL `))", "b"])
        XCTAssertEqual(UserLanguage.wordTokens("if \"else   if\" 'end  do' x"), ["if", "\"else if", "'end do", "x"])
        let l = try XCTUnwrap(UserLanguage.read(xml: Data(toyXML.utf8)).first)
        let p = Dictionary(l.lexerProperties, uniquingKeysWith: { a, _ in a })
        XCTAssertEqual(p["udl.lineComment.open"], "--\n#")
        XCTAssertEqual(p["udl.delimiter.2.close"], "\u{2}\u{1F}`")
        XCTAssertEqual(p["udl.keywords.1"], "begin\nend\n\"else if")
        XCTAssertEqual(p["udl.prefix.2"], "1")
        XCTAssertEqual(p["udl.nesting.16"], "1280")
        XCTAssertEqual(l.comments.line, "--")
        XCTAssertEqual(l.language.id, "udl:Toy")
        XCTAssertEqual(l.language.extensions, ["toy", "ty"])
    }

    func testUDLStoreNamesImportAndSave() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nw-udl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("userDefineLangs"), withIntermediateDirectories: true)
        try Data(toyXML.utf8).write(to: dir.appendingPathComponent("userDefineLangs/toy.xml"))
        let store = UserLanguageStore(folder: dir)
        XCTAssertEqual(store.languages.map(\.name), ["Toy"])
        XCTAssertEqual(store.check(name: "toy"), nil)
        XCTAssertEqual(store.check(name: "Toy"), .taken)
        XCTAssertEqual(store.check(name: String(repeating: "x", count: 64)), .tooLong)
        XCTAssertEqual(store.check(name: "  "), .empty)
        var mine = UserLanguage(name: "Mine"); mine.keywords[0] = "alpha"
        store.put(mine)
        try store.save()
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.mainFile.path))
        let reread = UserLanguageStore(folder: dir)
        XCTAssertEqual(Set(reread.languages.map(\.name)), ["Toy", "Mine"])
        reread.remove(named: "Toy")
        try reread.save()
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("userDefineLangs/toy.xml").path))
        let imported = try reread.importFile(store.mainFile)   // "Mine" is already there
        XCTAssertEqual(imported, 0)
    }

    // MARK: Themes

    func testResolveInheritsAndOverrides() {
        var t = ThemeData(name: "T", dark: false,
                          palette: ["keyword": StyleSpec(fg: 0x0000FF, fontStyle: 1), "comment": StyleSpec(fg: 0x008000)],
                          globals: ["default": StyleSpec(fg: 0x111111, bg: 0xFFFFFF, font: "Menlo", size: 12),
                                    "globalOverride": StyleSpec(fg: 0xFF0000, fontStyle: 2)])
        var r = t.resolve(language: "python", style: 5, meaning: "keyword", bold: false, italic: false)
        XCTAssertEqual(r, ResolvedStyle(fg: 0x0000FF, bg: 0xFFFFFF, font: "Menlo", size: 12, bold: true, italic: false, underline: false))
        r = t.resolve(language: "python", style: 1, meaning: "comment", bold: false, italic: true)
        XCTAssertTrue(r.italic && !r.bold)
        t.languages["python"] = ["5": StyleSpec(bg: 0xEEEEEE, fontStyle: 0)]
        r = t.resolve(language: "python", style: 5, meaning: "keyword", bold: false, italic: false)
        XCTAssertEqual(r.fg, 0x0000FF); XCTAssertEqual(r.bg, 0xEEEEEE); XCTAssertFalse(r.bold)
        r = t.resolve(language: "python", style: 5, meaning: "keyword", bold: false, italic: false, override: [.fg, .italic])
        XCTAssertEqual(r.fg, 0xFF0000); XCTAssertTrue(r.italic); XCTAssertEqual(r.bg, 0xEEEEEE)
        r = t.resolve(language: "python", style: 11, meaning: "identifier", bold: false, italic: false)
        XCTAssertEqual(r.fg, 0x111111)
    }

    func testReadsNotepadPlusPlusThemeFiles() throws {
        let xml = """
        <NotepadPlus><LexerStyles>
          <LexerType name="python" desc="Python" ext="pyw3">
            <WordsStyle name="KEYWORDS" styleID="5" fgColor="FF8000" bgColor="000000" colorStyle="1" fontName="" fontStyle="1" fontSize="" keywordClass="instre1">yield2 await2</WordsStyle>
            <WordsStyle name="COMMENT" styleID="1" fgColor="808080" bgColor="101010" fontName="Courier" fontStyle="2" fontSize="11" />
          </LexerType>
          <LexerType name="bash" desc="bash" ext=""><WordsStyle name="DEFAULT" styleID="0" fgColor="AAAAAA" bgColor="000000" /></LexerType>
          <LexerType name="nonexistent" desc="x" ext=""><WordsStyle name="DEFAULT" styleID="0" fgColor="AAAAAA" bgColor="000000" /></LexerType>
          <LexerType name="searchResult" desc="Search result" ext=""><WordsStyle name="Hit Word" styleID="4" fgColor="FF0000" bgColor="FFFF00" /></LexerType>
        </LexerStyles><GlobalStyles>
          <WidgetStyle name="Default Style" styleID="32" fgColor="EEEEEE" bgColor="202020" fontName="Monaco" fontStyle="0" fontSize="12" />
          <WidgetStyle name="Caret colour" styleID="2069" fgColor="FFFFFF" />
          <WidgetStyle name="Selected text colour" styleID="0" fgColor="000000" bgColor="334455" colorStyle="2" />
        </GlobalStyles></NotepadPlus>
        """
        let t = try ThemeData.readNotepadPlusPlus(xml: Data(xml.utf8), name: "Night", knownLanguages: ["python", "shell"])
        XCTAssertTrue(t.dark)
        XCTAssertEqual(t.globals["default"], StyleSpec(fg: 0xEEEEEE, bg: 0x202020, font: "Monaco", size: 12, fontStyle: 0))
        XCTAssertEqual(t.globals["caret"]?.fg, 0xFFFFFF)
        XCTAssertEqual(t.globals["selection"], StyleSpec(fg: nil, bg: 0x334455, fontStyle: nil))
        XCTAssertEqual(t.languages["python"]?["5"], StyleSpec(fg: 0xFF8000, bg: nil, fontStyle: 1))
        XCTAssertEqual(t.languages["python"]?["1"], StyleSpec(fg: 0x808080, bg: 0x101010, font: "Courier", size: 11, fontStyle: 2))
        XCTAssertEqual(t.userKeywords["python"]?["0"], "yield2 await2")
        XCTAssertEqual(t.userExtensions["python"], "pyw3")
        XCTAssertNotNil(t.languages["shell"])
        XCTAssertNil(t.languages["nonexistent"])
        XCTAssertEqual(t.languages["searchResult"]?["4"]?.bg, 0xFFFF00)
    }

    func testThemeStoreBundledUserResetImport() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nw-themes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ThemeStore(userFolder: dir, knownLanguages: ["python"])
        XCTAssertEqual(store.names.first, "Default")
        XCTAssertTrue(store.names.contains("Default Dark"))
        XCTAssertGreaterThanOrEqual(store.names.count, 8)
        XCTAssertEqual(store.theme(named: "Default Dark")?.dark, true)
        var t = try XCTUnwrap(store.theme(named: "Default"))
        t.palette["keyword"]?.fg = 0x123456
        try store.save(t)
        XCTAssertTrue(store.isModifiedBundled("Default"))
        XCTAssertEqual(ThemeStore(userFolder: dir, knownLanguages: []).theme(named: "Default")?.palette["keyword"]?.fg, 0x123456)
        store.reset("Default")
        XCTAssertFalse(store.isModifiedBundled("Default"))
        let src = FileManager.default.temporaryDirectory.appendingPathComponent("Nightfall-\(UUID().uuidString).xml")
        defer { try? FileManager.default.removeItem(at: src) }
        try Data("<NotepadPlus><GlobalStyles><WidgetStyle name=\"Default Style\" fgColor=\"FFFFFF\" bgColor=\"000000\" /></GlobalStyles></NotepadPlus>".utf8).write(to: src)
        let added = try store.importFiles([src])
        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(store.theme(named: added[0])?.dark, true)
        XCTAssertThrowsError(try store.importFiles([dir.appendingPathComponent("missing.xml")]))
    }

    func testBundledThemesAreComplete() throws {
        let store = ThemeStore(userFolder: FileManager.default.temporaryDirectory.appendingPathComponent("nw-none"), knownLanguages: [])
        for name in store.names {
            let t = try XCTUnwrap(store.theme(named: name))
            for g in GlobalStyle.all { XCTAssertNotNil(t.globals[g.id], "\(name) lacks \(g.id)") }
            for m in ["comment", "keyword", "string", "number", "operator"] { XCTAssertNotNil(t.palette[m], "\(name) lacks \(m)") }
        }
    }
}
