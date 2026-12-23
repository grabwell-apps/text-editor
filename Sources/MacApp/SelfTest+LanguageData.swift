import AppKit
import ScintillaKit
import EditorCore

extension SelfTest {
    /// M7 part 5: own keyword lists and style meanings, JavaScript (embedded), ErrorList colours, MS-DOS Style.
    static func languageDataTests(dir: URL) {
        let app = AppState.shared, cat = app.catalog
        // A user-defined language's Function List rules can be a file named after the language alone.
        do {
            let parsers = FunctionParsers.shared, folder = parsers.userFolder
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("Selftest Lang.json")
            let rule = FunctionParser(id: "udl:Selftest Lang", function: .init(mainExpr: "^proc \\w+", nameExprs: ["\\w+$"]))
            try? JSONEncoder().encode(rule).write(to: file)
            parsers.reload()
            check(parsers.parser(for: "udl:Selftest Lang")?.function?.mainExpr == "^proc \\w+", "Function List takes a UDL's rules from a file named after the language")
            try? FileManager.default.removeItem(at: file)
            parsers.reload()
            check(parsers.parser(for: "udl:Selftest Lang") == nil, "Without that file a UDL has no Function List rules")
        }
        // Every language has keywords where its lexer uses them, and style meanings.
        for id in ["coffeescript", "css", "haskell", "fortranfixedform", "microsofttransactsql", "gui4cli", "structuredtext", "toml", Language.embeddedJS] {
            check(cat.language(id: id).map { !$0.keywords.isEmpty } == true, "\(id) has a keyword list")
        }
        for id in ["gui4cli", "microsofttransactsql", "gdscript", "structuredtext", "toml"] {
            check(cat.language(id: id).map { $0.styles.count > 8 } == true, "\(id) has style meanings")
        }
        check(cat.language(id: "toml")?.comments.line == "#" && cat.language(id: "haskell")?.comments.start == "{-", "comment syntax for TOML and Haskell")
        check(cat.languages.filter { !$0.hidden && $0.lexer != "null" }.allSatisfy { !$0.styles.isEmpty }, "every highlighted language has style meanings")

        let c = MainWindowController()
        MenuBuilder.controller = c
        defer { c.window?.orderOut(nil) }
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 1000, height: 640), display: false)
        let v = c.editor
        func style(_ n: Int) -> StyledText.Style { StyledText.style(v, n) }

        // JavaScript (embedded): script inside HTML takes its own colour set.
        c.newDocument()
        if let html = cat.language(id: "html"), let doc = c.current, let js = cat.language(id: Language.embeddedJS) {
            v.send(SCI_SETTEXT, 0, string: "<script>var x = 1;</script>")
            var data = c.theme.data
            data.languages[js.id, default: [:]]["47"] = StyleSpec(fg: 0x123456)
            EditorLook.apply(html, theme: Theme(data: data), to: v, attachLexer: true)
            check(v.send(SCI_STYLEGETFORE, 47) == sciColor(0x123456), "HTML's script keywords take the JavaScript (embedded) colours")
            check(js.styles.keys.compactMap { Int($0) }.allSatisfy { (40...54).contains($0) }, "JavaScript (embedded) holds HTML's script styles")
            c.setLanguage(html, for: doc)
        }

        // ErrorList: ANSI colour codes colour the text after them; the codes hide with control characters.
        if let el = cat.language(id: "errorlist"), let doc = c.current {
            v.send(SCI_SETTEXT, 0, string: "\u{1b}[31mred text\u{1b}[0m\n")
            c.setLanguage(el, for: doc)
            v.send(SCI_COLOURISE, 0, -1)
            let redStyle = v.send(SCI_GETSTYLEAT, 6)
            check(redStyle == 41 && v.send(SCI_STYLEGETFORE, 41) == sciColor(0xAA0000), "ErrorList colours text after \\e[31m red (style \(redStyle))")
            check(v.send(SCI_STYLEGETVISIBLE, 23) == (app.settings.showControlChars ? 1 : 0), "escape codes show only with control characters shown")
            let saved = app.settings.showControlChars
            app.settings.showControlChars = !saved
            EditorLook.applySymbols(app.settings, to: v)
            check(v.send(SCI_STYLEGETVISIBLE, 23) == (saved ? 0 : 1), "toggling control characters hides or shows the codes")
            app.settings.showControlChars = saved
            EditorLook.applySymbols(app.settings, to: v)
        }

        // MS-DOS Style: .nfo files read as OEM-US and draw in a box-drawing font.
        let nfo = dir.appendingPathComponent("art.nfo")
        try? Data([0xC9, 0xCD, 0xBB, 0x0A, 0xC8, 0xCD, 0xBC]).write(to: nfo)
        c.open([nfo])
        check(c.current?.language.id == Language.msDOS && c.current?.encoding == .oemUS && v.text == "╔═╗\n╚═╝",
              "an .nfo file opens as MS-DOS Style, read as OEM-US: \(v.text)")
        check(style(Int(STYLE_DEFAULT)).font == EditorLook.msDOSFont, "MS-DOS Style uses a box-drawing font")
        if let doc = c.current {
            c.setLanguage(cat.normalText, for: doc)
            c.reload(doc, encoding: .charset("windows-1252"))
            c.setLanguage(cat.language(id: Language.msDOS)!, for: doc)
            check(doc.encoding == .oemUS && v.text == "╔═╗\n╚═╝", "choosing MS-DOS Style re-reads an unchanged file as OEM-US")
        }
    }
}
