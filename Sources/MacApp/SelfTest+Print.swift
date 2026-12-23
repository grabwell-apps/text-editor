import AppKit
import PDFKit
import ScintillaKit
import EditorCore

extension SelfTest {
    /// M6 part 4: printing (pages, header/footer, line numbers, form feeds, colour modes) and HTML/RTF export.
    static func printTests(dir: URL) {
        let s = AppState.shared.settings
        let c = MainWindowController()
        MenuBuilder.controller = c
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 1200, height: 760), display: false)
        c.newDocument()
        let saved = (s.printHeader, s.printFooter, s.printLineNumbers, s.printFormFeedBreaks, s.printColorMode)
        defer { s.printHeader = saved.0; s.printFooter = saved.1; s.printLineNumbers = saved.2; s.printFormFeedBreaks = saved.3; s.printColorMode = saved.4 }

        let file = dir.appendingPathComponent("print-me.py")
        let source = (1...150).map { "def f\($0)(x):  # <tag> & \"q\"\n    return x * \($0)\n" }.joined()
        try? source.write(to: file, atomically: true, encoding: .utf8)
        guard let doc = c.open(file) else { check(false, "open the file to print"); return }
        s.printHeader = ["$(FILE_NAME)", "", "Notes"]; s.printFooter = ["", "Page $(CURRENT_PRINTING_PAGE)", ""]
        s.printLineNumbers = true; s.printColorMode = 3

        let info = NSPrintInfo(dictionary: [:])
        info.paperSize = NSSize(width: 595, height: 842)
        let v = c.printView(for: doc, info: info)
        check(v.pages.count > 3 && v.pages.first?.first?.number == 1, "the document is laid out on pages with line numbers (\(v.pages.count) pages)")
        // The selection only.
        let e = c.editor
        e.send(SCI_SETSEL, e.send(SCI_POSITIONFROMLINE, 9), e.send(SCI_POSITIONFROMLINE, 12))
        let sel = c.printView(for: doc, info: info)
        check(sel.pages.count == 1 && sel.pages[0].first?.number == 10 && sel.pages[0].filter { $0.number != nil }.count == 3,
              "with a selection only the selection prints, numbered from its first line")
        e.send(SCI_SETSEL, 0, 0)

        // Print to a PDF file (no printer, no panel).
        let pdf = dir.appendingPathComponent("print.pdf")
        let pinfo = info.copy() as! NSPrintInfo
        pinfo.jobDisposition = .save
        pinfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = pdf
        check(c.printDocument(doc, panel: false, info: pinfo.copy() as! NSPrintInfo), "Print Now runs without a panel")
        let pd = PDFDocument(url: pdf)
        let page1 = pd?.page(at: 0)?.string ?? "", page2 = pd?.page(at: 1)?.string ?? ""
        check(pd?.pageCount == v.pages.count, "the PDF has every page (\(pd?.pageCount ?? 0))")
        check(page1.contains("print-me.py") && page1.contains("Notes") && page1.contains("Page 1") && page2.contains("Page 2"),
              "header and footer print with their variables")
        check(page1.contains("def f1(x)") && page1.contains("<tag> & \"q\""), "the text prints")

        // Form feeds.
        let ff = c.open(URL(fileURLWithPath: { let u = dir.appendingPathComponent("ff.txt"); try? "one\u{0C}two\nthree\n".write(to: u, atomically: true, encoding: .utf8); return u.path }()))!
        s.printFormFeedBreaks = false
        let one = c.printView(for: ff, info: info).pages.count
        s.printFormFeedBreaks = true
        let two = c.printView(for: ff, info: info).pages.count
        check(one == 1 && two == 2, "Print formfeed as page break starts a new page")

        // Colour modes.
        c.reveal(doc)
        let st = c.styledForExport(doc, selectionOnly: false)
        func attrs(_ m: StyledText.ColorMode) -> [NSAttributedString.Key: Any] {
            let a = st.attributed(mode: m); return a.attributes(at: 0, effectiveRange: nil)
        }
        check(attrs(.wysiwyg)[.backgroundColor] != nil && attrs(.noBackground)[.backgroundColor] == nil
              && (attrs(.blackOnWhite)[.foregroundColor] as? NSColor) == .black, "colour modes: WYSIWYG, No background, Black on white")
        let kw = st.runs.first { st.styles[$0.style]?.bold == true || st.styles[$0.style]?.fore != st.base.fore }
        check(kw != nil, "syntax styles are captured from the editor")

        // Export.
        let html = st.html(title: "print-me.py")
        check(html.contains("<title>print-me.py</title>") && html.contains("<span class=\"s") && html.contains("&lt;tag&gt; &amp; &quot;q&quot;"),
              "HTML export: styled spans, escaped text")
        check(String(data: st.rtf() ?? Data(), encoding: .ascii)?.hasPrefix("{\\rtf1") == true, "RTF export")
        let out = dir.appendingPathComponent("export.html")
        check(c.writeExport(doc, kind: "html", to: out) && FileManager.default.fileExists(atPath: out.path), "Export to HTML writes the file")
        let pb = NSPasteboard(name: .init("text-editor-selftest-\(UUID().uuidString)"))
        MainWindowController.exportPasteboard = pb
        let all = NSMenuItem(); all.tag = 2
        c.copyStyled(all)
        check(pb.data(forType: .rtf) != nil && pb.string(forType: .html) != nil && pb.string(forType: .string) == source,
              "Copy Text with Syntax Highlighting puts RTF, HTML and plain text on the pasteboard")
        MainWindowController.exportPasteboard = .general
        pb.releaseGlobally()

        // -quickPrint.
        let qpdf = dir.appendingPathComponent("quick.pdf")
        let qinfo = info.copy() as! NSPrintInfo
        qinfo.jobDisposition = .save
        qinfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = qpdf
        LaunchCommands.pendingQuickPrint = [file.path]
        LaunchCommands.runQuickPrint(in: c, info: qinfo, quit: false)
        check(FileManager.default.fileExists(atPath: qpdf.path), "-quickPrint prints the named file")

        // Menus.
        let menu = MenuBuilder.mainMenu(appName: AppFolders.appName, recentDelegate: RecentMenuDelegate(), windowDelegate: WindowMenuDelegate())
        let fileMenu = menu.items.first { $0.title == "File" }?.submenu
        check(fileMenu?.items.first { $0.title == "Print…" }?.keyEquivalent == "p" && fileMenu?.item(withTitle: "Print Now") != nil
              && fileMenu?.item(withTitle: "Export")?.submenu?.items.count == 2, "File › Export, Print… (⌘P), Print Now")
    }
}
