import AppKit
import ScintillaKit
import EditorCore

/// `MacApp --selftest`: drives the real window controller off screen through flows that need no dialog.
/// Must run with TEXT_EDITOR_SUPPORT_DIR and TEXT_EDITOR_DEFAULTS_SUITE pointing at scratch places (scripts/selftest.sh).
enum SelfTest {
    static var failures = 0
    static func check(_ ok: Bool, _ what: String) {
        print(ok ? "PASS  \(what)" : "FAIL  \(what)")
        if !ok { failures += 1 }
    }

    /// True while the self-test runs (notices that would stop it with a modal alert stay quiet).
    private(set) static var running = false

    static func run() -> Int32 {
        running = true
        let env = ProcessInfo.processInfo.environment
        guard let support = env["TEXT_EDITOR_SUPPORT_DIR"], env["TEXT_EDITOR_DEFAULTS_SUITE"] != nil else {
            print("set TEXT_EDITOR_SUPPORT_DIR and TEXT_EDITOR_DEFAULTS_SUITE (use scripts/selftest.sh)"); return 2
        }
        NSApplication.shared.setActivationPolicy(.prohibited)
        let dir = URL(fileURLWithPath: support).appendingPathComponent("files")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let s = AppState.shared.settings
        s.defaults.removePersistentDomain(forName: env["TEXT_EDITOR_DEFAULTS_SUITE"]!)
        AppState.shared.recent = RecentFiles()

        let a = dir.appendingPathComponent("ru.txt"), b = dir.appendingPathComponent("script.py")
        try! "Привет\n".data(using: .windowsCP1251)!.write(to: a)
        try! Data("x = 1\r\ny = 2\r\n".utf8).write(to: b)

        let c = MainWindowController()
        MenuBuilder.controller = c
        c.window!.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        c.newDocument()
        check(c.documents.count == 1 && c.current?.displayName == "new 1", "new document is named \"new 1\"")
        c.open(a)
        check(c.documents.count == 1 && c.current?.url == a.standardizedFileURL, "opening a file replaces the untouched \"new 1\"")
        check(c.current?.encoding == .charset("windows-1251"), "Windows-1251 detected")
        check(c.editor.text == "Привет\n", "text decoded")
        c.open(b)
        check(c.documents.count == 2 && c.current?.language.id == "python", "second file opens in a new tab as Python")
        check(c.current?.lineEnding == .crlf, "CR LF detected")
        c.open(a)
        check(c.documents.count == 2 && c.active == 0, "opening an already open file activates its tab")

        // Edit and save keeps CR LF and encoding.
        c.activate(1)
        c.editor.send(SCI_DOCUMENTEND)
        c.editor.send(SCI_NEWLINE)
        c.editor.send(SCI_REPLACESEL, 0, string: "z = 3")
        check(c.current!.isModified, "typing marks the document modified")
        check(c.save(c.current!), "save succeeds")
        check(try! Data(contentsOf: b) == Data("x = 1\r\ny = 2\r\n\r\nz = 3".utf8), "saved bytes keep CR LF")
        check(!c.current!.isModified, "saving clears the modified mark")

        // EOL conversion.
        let lf = NSMenuItem(); lf.tag = LineEnding.allCases.firstIndex(of: .lf)!
        c.setLineEnding(lf)
        c.save(c.current!)
        check(!(try! Data(contentsOf: b)).contains(0x0D) && c.current!.lineEnding == .lf, "Unix (LF) conversion saved")

        // Encoding conversion.
        c.activate(0)
        let toUTF8 = NSMenuItem(); toUTF8.representedObject = TextEncoding.utf8BOM
        c.convertEncoding(toUTF8)
        check(c.current!.isModified, "Convert to UTF-8-BOM marks modified")
        c.save(c.current!)
        check(try! Data(contentsOf: a) == Data([0xEF, 0xBB, 0xBF]) + Data("Привет\n".utf8), "saved as UTF-8 with BOM")

        // Reinterpret.
        let asLatin = NSMenuItem(); asLatin.representedObject = TextEncoding.charset("iso-8859-1")
        c.setEncoding(asLatin)
        check(c.current!.encoding == .charset("iso-8859-1") && c.editor.text.hasPrefix("ï»¿"), "reading as ISO 8859-1 reloads the bytes")
        let asUTF8BOM = NSMenuItem(); asUTF8BOM.representedObject = TextEncoding.utf8BOM
        c.setEncoding(asUTF8BOM)

        // External change, silent reload.
        s.reloadSilently = true
        Thread.sleep(forTimeInterval: 1.1)
        try! Data("changed outside\n".utf8).write(to: a)
        c.checkDisk()
        check(c.editor.text == "changed outside\n", "changed file reloads (Update silently)")
        s.reloadSilently = false

        // Snapshot backup and session.
        c.newDocument()
        c.editor.send(SCI_REPLACESEL, 0, string: "unsaved notes")
        let untitled = c.current!
        c.snapshotTick()
        check(untitled.backupURL.map { FileManager.default.fileExists(atPath: $0.path) } == true, "snapshot writes a backup of the untitled tab")
        check(untitled.backupURL.flatMap { SnapshotBackup.read($0) } == "unsaved notes", "backup holds the unsaved text")
        let session = Session.read(from: AppFolders.session)
        check(session?.entries.count == 3 && session?.entries.last?.backupPath == untitled.backupURL?.path, "session lists all tabs and the backup")

        let c2 = MainWindowController()
        c2.window!.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        c2.restore(session!)
        check(c2.documents.count == 3, "session restores three tabs")
        check(c2.documents.last?.isModified == true && c2.documents.last?.displayName == "new 1", "restored untitled tab is modified and keeps its name")
        c2.activate(2)
        check(c2.editor.text == "unsaved notes", "restored tab shows the unsaved text")
        c2.activate(0)
        check(c2.editor.text == "changed outside\n", "restored file tab shows the file")

        // Close unchanged; recent files.
        c.closeUnchanged(nil)
        check(c.documents.count == 1 && c.current === untitled, "Close All Unchanged leaves only modified tabs")
        check(AppState.shared.recent.paths.first == b.standardizedFileURL.path || AppState.shared.recent.paths.first == a.standardizedFileURL.path,
              "closed files go to Recent Files")
        c.restoreRecentClosed(nil)
        check(c.documents.count == 2, "Restore Recent Closed File reopens it")

        // Tabs: move, sort, read-only.
        c.moveTab(from: 1, to: 0)
        check(c.documents[0].url != nil && c.current === c.documents[c.active], "moving a tab keeps the active document")
        let sort = NSMenuItem(); sort.tag = 0
        c.sortTabs(sort)
        check(c.documents.map(\.displayName) == c.documents.map(\.displayName).sorted { $0.localizedStandardCompare($1) == .orderedAscending },
              "Sort By Name A to Z")
        c.toggleReadOnly(nil)
        check(c.current!.isReadOnly && c.editor.send(SCI_GETREADONLY) == 1, "Read-Only locks the editor")

        // Status bar.
        c.updateStatus()
        check(c.statusBar.caret.stringValue.hasPrefix("Ln : "), "status bar shows the caret position")
        check(c.statusBar.overtype.stringValue == "INS", "status bar shows INS")

        searchTests(dir: dir)
        editingTests(dir: dir)
        viewTests(dir: dir)
        styleTests(dir: dir)
        prefsTests(dir: dir)
        shortcutTests(dir: dir)
        launchTests(dir: dir)
        printTests(dir: dir)
        mimeTests(dir: dir)
        helpTests(dir: dir)
        menuBarTests(dir: dir)
        serviceTests(dir: dir)
        smallItemTests(dir: dir)
        sessionImportTests(dir: dir)
        fileDialogTests(dir: dir)
        findExtrasTests(dir: dir)
        contextMenuTests(dir: dir)
        languageDataTests(dir: dir)
        tabLayoutTests(dir: dir)
        configTests(dir: dir)
        extensionTests(dir: dir)
        localizationTests(dir: dir)
        typingTests(dir: dir)

        print(failures == 0 ? "all self-tests passed" : "\(failures) self-test(s) failed")
        return failures == 0 ? 0 : 1
    }

    /// Runs the main run loop until `done` or the timeout.
    static func wait(_ seconds: Double = 5, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
    }

    static func runs(_ indicator: Int, _ c: MainWindowController) -> [String] {
        SearchController.runs(of: indicator, in: c.editor).map { c.editor.textRange($0) }
    }

    // MARK: M2 search

    static func searchTests(dir: URL) {
        let app = AppState.shared
        app.find = FindState()
        let f = dir.appendingPathComponent("search.txt")
        try! Data("alpha beta\nAlpha gamma\nbeta alpha\n".utf8).write(to: f)
        let c = MainWindowController()
        MenuBuilder.controller = c
        c.window!.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        c.open(f)
        let v = c.editor, sc = c.search

        // Find Next / Previous, Count
        app.find.findText = "alpha"
        v.send(SCI_GOTOPOS, 0)
        sc.findNext()
        check(v.selectionRange == 0..<5, "Find Next selects the first match")
        sc.findNext()
        check(v.selectionRange == 11..<16, "Find Next is case-insensitive by default (Alpha)")
        sc.findNext(backward: true)
        check(v.selectionRange == 0..<5, "Find Previous goes back")
        sc.count()
        check(sc.status.text == "Count: 3 matches in entire file", "Count: 3 matches in entire file")
        app.find.options.matchCase = true
        sc.count()
        check(sc.status.text == "Count: 2 matches in entire file", "Match case narrows the count")
        app.find.findText = "zzz"
        sc.findNext()
        check(sc.status.kind == .notFound && sc.status.text.hasPrefix("Find: Can't find the text \"zzz\"") && sc.status.hint != nil,
              "not found message, with the 'may have forgotten' hint when Match case is on")

        // Replace All as one undo step
        app.find.findText = "alpha"; app.find.replaceText = "ALPHA"
        sc.replaceAll()
        check(v.text == "ALPHA beta\nAlpha gamma\nbeta ALPHA\n", "Replace All (match case)")
        check(sc.status.text == "Replace All: 2 occurrences were replaced in entire file", "Replace All message")
        v.send(SCI_UNDO)
        check(v.text == "alpha beta\nAlpha gamma\nbeta alpha\n", "Replace All undoes in one step")

        // Regex replace with groups
        app.find.options = SearchOptions(mode: .regex)
        app.find.findText = "^(\\w+) (\\w+)$"; app.find.replaceText = "$2 $1"
        sc.replaceAll()
        check(v.text == "beta alpha\ngamma Alpha\nalpha beta\n", "regex Replace All with $2 $1")
        v.send(SCI_UNDO)

        // Single Replace
        app.find.options = SearchOptions()
        app.find.findText = "gamma"; app.find.replaceText = "delta"
        v.send(SCI_GOTOPOS, 0)
        sc.findNext()
        sc.replace()
        check(v.text.contains("Alpha delta") && sc.status.text == "Replace: 1 occurrence was replaced. No more occurrences were found.",
              "Replace replaces the selected match and reports no more")
        v.send(SCI_UNDO)

        // Mark All with bookmarks
        app.find.findText = "beta"; app.find.bookmarkLine = true
        sc.markAll()
        check(runs(Indic.findMark, c) == ["beta", "beta"], "Mark All marks both matches")
        check(v.send(SCI_MARKERNEXT, 0, 1 << Marker.bookmark) == 0 && v.send(SCI_MARKERNEXT, 1, 1 << Marker.bookmark) == 2, "Bookmark line bookmarks lines 1 and 3")
        sc.clearAllMarks()
        check(runs(Indic.findMark, c).isEmpty && v.send(SCI_MARKERNEXT, 0, 1 << Marker.bookmark) == -1, "Clear all marks removes marks and bookmarks")
        app.find.bookmarkLine = false

        // Find All → results panel, navigation
        sc.findAll(allDocuments: false)
        check(c.resultsPanel.hasResults && c.dock.isVisible(PanelID.results) && !c.resultsPanel.isHidden, "Find All shows the Search results panel")
        check(c.resultsPanel.view.text.hasPrefix("Search \"beta\" (2 hits in 1 file of 1 searched) [Normal]"), "results header")
        check(c.resultsPanel.view.text.contains("Line 3: beta alpha"), "results list the found line")
        v.send(SCI_GOTOPOS, 0)
        c.resultsPanel.view.send(SCI_GOTOPOS, 0)
        c.resultsPanel.step(1)
        check(v.selectionRange == 6..<10, "Next Search Result opens the first hit")
        c.resultsPanel.step(1)
        check(v.selectionRange == 23..<27, "Next Search Result moves to the second hit")
        c.resultsPanel.step(1)
        check(v.selectionRange == 6..<10, "Next Search Result wraps within the search")
        app.find.findText = "alpha"
        sc.findAll(allDocuments: false)
        check(c.resultsPanel.view.text.hasPrefix("Search \"alpha\""), "new search goes on top")
        check(c.resultsPanel.view.send(SCI_GETFOLDEXPANDED, c.resultsPanel.current.lines.firstIndex { if case .search = $0 { return true }; return false }
              .map { c.resultsPanel.current.lines[($0 + 1)...].firstIndex { if case .search = $0 { return true }; return false }! }!) == 0,
              "the earlier search is folded")
        c.setResultsVisible(false)

        // Find in Files
        let root = dir.appendingPathComponent("fif")
        try? FileManager.default.removeItem(at: root)
        for (path, text) in [("x.txt", "needle\n"), ("y.md", "needle needle\n"), ("sub/z.txt", "a needle\n"), (".hidden/w.txt", "needle\n"),
                             ("skip/q.txt", "needle\n")] {
            let u = root.appendingPathComponent(path)
            try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! Data(text.utf8).write(to: u)
        }
        app.find.findText = "needle"; app.find.directory = root.path; app.find.filters = "*.txt !/skip"
        let before = c.resultsPanel.current.lines.count
        sc.findInFiles(replace: false)
        wait { c.resultsPanel.current.lines.count > before }
        check(c.resultsPanel.view.text.hasPrefix("Search \"needle\" (2 hits in 2 files of 2 searched)"),
              "Find in Files: filters, excluded folder and hidden folder skipped")
        app.find.hiddenFolders = true; app.find.filters = ""
        let before2 = c.resultsPanel.current.lines.count
        sc.findInFiles(replace: false)
        wait { c.resultsPanel.current.lines.count > before2 }
        check(c.resultsPanel.view.text.hasPrefix("Search \"needle\" (6 hits in 5 files of 5 searched)"), "Find in Files with hidden folders and all files")
        let p = try! SearchPattern("needle", options: SearchOptions())
        let (out, n) = try! SearchController.replacing(p, in: Data("needle, needle!".utf8), with: "pin")
        check(String(decoding: out, as: UTF8.self) == "pin, pin!" && n == 2, "Replace in Files rewrites the bytes")

        // Style tokens, jump, smart highlighting
        v.send(SCI_SETSEL, 6, 10)   // "beta"
        let style1 = NSMenuItem(); style1.tag = 1
        c.styleAllOccurrences(style1)
        check(runs(Indic.token[0], c) == ["beta", "beta"], "Style All Occurrences of Token (1st style)")
        c.jumpDown(style1)
        check(v.selectionRange == 23..<27, "Jump Down selects the next styled token")
        c.jumpDown(style1)
        check(v.selectionRange == 6..<10, "Jump Down wraps around")
        c.smartHighlight()
        check(runs(Indic.smart, c) == ["beta", "beta"], "smart highlighting marks the selected word's occurrences")
        let clear6 = NSMenuItem(); clear6.tag = 6
        c.clearStyle(clear6)
        check(runs(Indic.token[0], c).isEmpty, "Clear all Styles")

        // Bookmarks
        v.send(SCI_GOTOLINE, 1)
        c.toggleBookmarkAction(nil)
        v.send(SCI_GOTOLINE, 0)
        c.nextBookmark(nil)
        check(v.send(SCI_LINEFROMPOSITION, v.currentPos) == 1, "Next Bookmark")
        c.removeNonBookmarkedLines(nil)
        check(v.text == "Alpha gamma\n" || v.text == "Alpha gamma", "Remove Non-Bookmarked Lines")
        v.send(SCI_UNDO)
        check(v.text == "alpha beta\nAlpha gamma\nbeta alpha\n", "bookmark line removal undoes in one step")
        c.clearBookmarks(nil)

        // Braces, Go To, change history
        v.send(SCI_SETTEXT, 0, string: "f(a[b]) + g{x}")
        v.send(SCI_GOTOPOS, 1)
        c.goToMatchingBrace(nil)
        check(v.currentPos == 6, "Go to Matching Brace")
        v.send(SCI_GOTOPOS, 3)
        c.selectInBetween(nil)
        check(v.selectionRange == 3..<6, "Select All In-between includes both braces")
        v.send(SCI_UNDO)
        v.send(SCI_GOTOPOS, 0)
        check(v.text == "alpha beta\nAlpha gamma\nbeta alpha\n", "text restored")
        v.send(SCI_GOTOLINE, 2)
        v.send(SCI_REPLACESEL, 0, string: "new ")
        v.send(SCI_GOTOPOS, 0)
        c.nextChange(nil)
        check(v.send(SCI_LINEFROMPOSITION, v.currentPos) == 2, "Go to Next Change finds the edited line")
        c.clearChangeHistory(nil)
        check(v.send(SCI_CANUNDO) == 0 && (0..<v.lineCount).allSatisfy { v.send(SCI_MARKERGET, $0) & Marker.historyMask == 0 }, "Clear Change History clears marks and undo")

        // Incremental search
        c.incrementalBar.isHidden = false
        c.layoutIncrementalBar()
        c.incrementalBar.field.stringValue = "gam"
        v.send(SCI_GOTOPOS, 0)
        c.incrementalBar.search(forward: true, step: false)
        check(v.textRange(v.selectionRange) == "gam", "incremental search selects as you type")
        c.incrementalBar.field.stringValue = "gamq"
        c.incrementalBar.search(forward: true, step: false)
        check(c.incrementalBar.field.backgroundColor == .systemRed, "incremental search turns red when not found")
        c.incrementalBar.closeClicked()

        // Find window layout: every tab fits, height follows the content, width can't go below content.
        let panel = FindPanel(main: c)
        for t in FindPanel.Tab.allCases {
            panel.show(t)
            let fit = panel.contentView!.fittingSize
            check(panel.contentMinSize.width >= fit.width - 1 && panel.contentMaxSize.height == panel.contentMinSize.height,
                  "Find window \(t.title) tab: min width fits content, height fixed")
        }
        app.find = FindState()
    }

    // MARK: M3 editing

    static func editingTests(dir: URL) {
        let app = AppState.shared
        let st = app.settings
        let c = MainWindowController()
        MenuBuilder.controller = c
        c.window!.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        c.newDocument()
        let v = c.editor
        func set(_ text: String, lang: String = "normal") {
            if c.current!.language.id != lang, let l = app.catalog.language(id: lang) { c.setLanguage(l, for: c.current!) }
            v.send(SCI_SETTEXT, 0, string: text)
            v.send(SCI_GOTOPOS, 0)
        }
        func item(_ tag: Int) -> NSMenuItem { let i = NSMenuItem(); i.tag = tag; return i }

        // Line operations (whole document when nothing is selected).
        set("pear\napple\nfig\napple")
        c.sortLines(item(LineSort.lexicographic.rawValue * 2))
        check(v.text == "apple\napple\nfig\npear", "Sort Lines Lexicographically Ascending")
        c.sortLines(item(LineSort.length.rawValue * 2 + 1))
        check(v.text.hasPrefix("apple\napple\n") && v.text.hasSuffix("fig"), "Sort Lines By Length Descending (stable)")
        c.removeDuplicateLines(nil)
        check(v.text.components(separatedBy: "\n").count == 3, "Remove Duplicate Lines")
        set("10\n9\n-2\nx")
        c.sortLines(item(LineSort.integer.rawValue * 2))
        check(v.text == "-2\n9\n10\nx" || v.text == "x\n-2\n9\n10", "Sort Lines As Integers keeps numeric order")
        set("a\n\n  \nb")
        c.removeEmptyLines(nil)
        check(v.text == "a\n  \nb", "Remove Empty Lines keeps blank ones")
        c.removeBlankLines(nil)
        check(v.text == "a\nb", "Remove Empty Lines (Containing Blank characters)")
        c.reverseLines(nil)
        check(v.text == "b\na", "Reverse Line Order")
        v.send(SCI_GOTOPOS, 0)
        c.insertLineBelow(nil)
        check(v.text == "b\n\na" && v.send(SCI_LINEFROMPOSITION, v.currentPos) == 1, "Insert Blank Line Below Current")
        c.insertLineAbove(nil)
        check(v.text == "b\n\n\na" && v.send(SCI_LINEFROMPOSITION, v.currentPos) == 1, "Insert Blank Line Above Current")
        set("one two three four five six")
        st.verticalEdges = "10"
        c.splitLines(nil)
        check(v.lineCount > 1, "Split Lines wraps at the edge column")
        v.send(SCI_SELECTALL)
        c.joinLines(nil)
        check(v.lineCount == 1 && v.text.contains("one two"), "Join Lines")
        st.verticalEdges = ""

        // Case, indent, blank operations.
        set("hello world")
        v.send(SCI_SETSEL, 0, 5)
        c.convertCase(item(CaseConversion.upper.rawValue))
        check(v.text == "HELLO world" && v.selectionRange == 0..<5, "UPPERCASE converts the selection and keeps it selected")
        v.send(SCI_SELECTALL)
        c.convertCase(item(CaseConversion.proper.rawValue))
        check(v.text == "Hello World", "Proper Case")
        st.indentTable = ["[Default]": IndentSettings(useDefault: false, size: 4, useTabs: false)]
        set("x")
        EditorLook.applyIndent(c.current!.language, to: v)
        c.increaseIndent(nil)
        check(v.text == "    x", "Increase Line Indent uses the indent settings (4 spaces)")
        c.decreaseIndent(nil)
        check(v.text == "x", "Decrease Line Indent")
        set("a  \n\tb \t")
        c.trimTrailingSpace(nil)
        check(v.text == "a\n\tb", "Trim Trailing Space")
        c.tabToSpace(nil)
        check(v.text == "a\n    b", "TAB to Space")
        c.spaceToTabLeading(nil)
        st.indentTable = [:]
        check(v.text == "a\n\tb", "Space to TAB (Leading)")
        set("a\nb\nc")
        c.eolToSpace(nil)
        check(v.text == "a b c", "EOL to Space")

        // Comments.
        set("x = 1\n    y = 2", lang: "python")
        v.send(SCI_SELECTALL)
        c.toggleLineComment(nil)
        check(v.text == "# x = 1\n    # y = 2", "Toggle Single Line Comment adds the marker at the indent")
        v.send(SCI_SELECTALL)
        c.toggleLineComment(nil)
        check(v.text == "x = 1\n    y = 2", "Toggle Single Line Comment removes it again")
        set("int a;", lang: "cpp")
        v.send(SCI_SELECTALL)
        c.blockComment(nil)
        check(v.text == "/* int a; */", "Block Comment wraps the selection")
        c.blockUncomment(nil)
        check(v.text == "int a;", "Block Uncomment unwraps it")

        // Auto-indent (Advanced): brace languages and Python.
        set("int f() {", lang: "cpp")
        v.send(SCI_DOCUMENTEND)
        v.send(SCI_NEWLINE)
        check(v.send(SCI_GETLINEINDENTATION, 1) == 4, "Enter after \"{\" indents one level")
        set("int f() {}", lang: "cpp")
        v.send(SCI_GOTOPOS, 9)
        v.send(SCI_NEWLINE)
        check(v.lineCount == 3 && c.lineText(2) == "}" && v.send(SCI_GETLINEINDENTATION, 1) == 4, "Enter between braces puts \"}\" on its own line")
        set("if x:  # note", lang: "python")
        v.send(SCI_DOCUMENTEND)
        v.send(SCI_NEWLINE)
        check(v.send(SCI_GETLINEINDENTATION, 1) == 4, "Enter after a Python \":\" indents one level")
        set("    a", lang: "normal")
        v.send(SCI_DOCUMENTEND)
        v.send(SCI_NEWLINE)
        check(v.send(SCI_GETLINEINDENTATION, 1) == 4, "other languages keep the previous indent")

        // Auto-pairs and HTML close tag (all off by default; turned on here).
        st.autoPairs = ["(": true, "html": true]
        set("", lang: "normal")
        v.send(SCI_REPLACESEL, 0, string: "(")
        c.completion.charAdded(40)
        check(v.text == "()" && v.currentPos == 1, "auto-insert adds \")\"")
        v.send(SCI_REPLACESEL, 0, string: ")")
        c.completion.charAdded(41)
        check(v.text == "()" && v.currentPos == 2, "typing \")\" steps over the inserted one")
        set("", lang: "html")
        v.send(SCI_REPLACESEL, 0, string: "<div class=\"a\">")
        c.completion.charAdded(62)
        check(v.text == "<div class=\"a\"></div>", "HTML close tag is inserted")
        v.send(SCI_SETTEXT, 0, string: "")
        v.send(SCI_REPLACESEL, 0, string: "<br>")
        c.completion.charAdded(62)
        check(v.text == "<br>", "void tags are not closed")
        st.autoPairs = [:]

        // Completion and call tips (Python data from Resources/Completion).
        set("", lang: "python")
        v.send(SCI_REPLACESEL, 0, string: "isinst")
        c.completion.complete(functions: true)
        check(v.text == "isinstance", "Function Completion inserts the single match")
        v.send(SCI_REPLACESEL, 0, string: "(")
        c.completion.charAdded(40)
        check(v.send(SCI_CALLTIPACTIVE) == 1, "typing \"(\" after a function shows its parameter hint")
        c.completion.cancelTip()
        set("alphabet alpine\nal", lang: "normal")
        v.send(SCI_DOCUMENTEND)
        c.completion.complete(functions: false)
        check(v.send(SCI_AUTOCACTIVE) == 1, "Word Completion lists document words")
        v.send(SCI_AUTOCCANCEL)

        // Multi-select.
        set("foo bar Foo foo")
        v.send(SCI_SETSEL, 0, 3)
        c.multiSelectAll(item(0))
        check(v.send(SCI_GETSELECTIONS) == 3, "Multi-select All (ignore case) selects every match")
        v.send(SCI_SETSEL, 0, 3)
        c.multiSelectAll(item(1))
        check(v.send(SCI_GETSELECTIONS) == 2, "Multi-select All (match case)")
        c.undoLatestMultiSelect(nil)
        check(v.send(SCI_GETSELECTIONS) == 1, "Undo the Latest Added Multi-Select")

        // Column editor: numbers from the caret line down, padded; and a column of text.
        set("a\nbb\nccc")
        v.send(SCI_GOTOPOS, 1)
        c.insertColumn { ColumnNumbers.make(rows: $0, start: 1, step: 1, repeat: 1, base: 10, uppercase: false, leading: .none) }
        check(v.text == "a1\nb2b\nc3cc", "Column Editor numbers every line at the caret column")
        set("x\n\nyy")
        v.send(SCI_GOTOPOS, 1)
        c.insertColumn { Array(repeating: "|", count: $0) }
        check(v.text == "x|\n |\ny|y", "short lines are padded with spaces")

        // Macros: record typing and a menu command, then play back.
        set("")
        c.macros.startRecording()
        v.send(SCI_REPLACESEL, 0, string: "ab  ")
        c.trimTrailingSpace(nil)
        v.send(SCI_NEWLINE)
        c.macros.stopRecording()
        check(c.macros.buffer.count == 3, "a macro records typing, menu commands and editor commands")
        c.macros.playBuffer()
        check(v.text == "ab\nab\n", "Playback repeats the recording")
        v.send(SCI_UNDO)
        check(v.text == "ab\n", "one Undo reverts a whole playback")
        c.macros.play(c.macros.buffer, times: 3)
        check(v.text.components(separatedBy: "ab").count == 5, "Run a Macro Multiple Times runs it N times")
        set("a\nb\nc")
        let down: [MacroStep] = [.editor(message: Int(SCI_VCHOME), wParam: 0, lParam: 0, text: nil),
                                 .editor(message: Int(SCI_REPLACESEL), wParam: 0, lParam: 0, text: "-"),
                                 .editor(message: Int(SCI_LINEDOWN), wParam: 0, lParam: 0, text: nil)]
        c.macros.play(down, untilEndOfFile: true)
        check(v.text == "-a\n-b\n-c", "Run until the end of file stops at the last line")
        check(MacroController.selectorName("convertCase(_:)") == "convertCase:", "commands are stored by selector name")

        // Saved commands: trust record, variables.
        let users = c.macros.users
        check(users.isTrusted, "built-in macros and commands are trusted")
        st.defaults.set(Data("[]".utf8), forKey: "macros")
        check(!users.isTrusted, "macros changed outside \(AppFolders.appName) are not trusted")
        users.trust()
        check(users.isTrusted, "Validate marks them trusted")
        st.defaults.removeObject(forKey: "macros"); st.defaults.removeObject(forKey: "commandsTrust")
        set("open sesame")
        v.send(SCI_GOTOPOS, 7)
        let vars = c.macros.runVariables()
        check(vars["CURRENT_WORD"] == "sesame" && vars["CURRENT_LINE"] == "1" && vars["CURRENT_COLUMN"] == "8", "Run variables follow the caret")

        // Read-only for all documents; preferences reach the editor.
        c.readOnlyAll(nil)
        check(c.documents.allSatisfy(\.lockedInApp) && v.send(SCI_GETREADONLY) == 1, "Read-Only for All Documents")
        c.clearReadOnlyAll(nil)
        check(c.documents.allSatisfy { !$0.lockedInApp } && v.send(SCI_GETREADONLY) == 0, "Clear Read-Only for All Documents")
        st.caretWidth = 4
        EditorLook.applyPreferences(st, to: v)
        check(v.send(SCI_GETCARETSTYLE) & Int(CARETSTYLE_BLOCK) != 0, "caret width setting reaches the editor (block)")
        st.caretWidth = 1
        st.foldMarginStyle = 4
        EditorLook.applyPreferences(st, to: v)
        check(v.send(SCI_GETMARGINWIDTHN, 2) == 0, "fold margin style None hides the fold margin")
        st.foldMarginStyle = 3
        EditorLook.applyPreferences(st, to: v)
        check(MainWindowController.macDateFormat("ddd, dd MMM yyyy tt") == "EEE, dd MMM yyyy a", "custom date letters map to Mac patterns")
        c.textRTL(nil)
        check(v.send(SCI_GETBIDIRECTIONAL) == Int(SC_BIDIRECTIONAL_R2L), "Text Direction RTL")
        c.textLTR(nil)

        // Editing dialogs: everything fits inside each fixed-size window.
        for (name, w) in [("Run", RunWindow.shared.window!), ("Column Editor", ColumnEditorWindow.shared.window!),
                          ("Multiple Times", MultiMacroWindow.shared.window!), ("Hash", HashTextWindow(.sha256).window!),
                          ("Hash files", HashFilesWindow(.md5).window!)] {
            let bounds = w.contentView!.bounds
            check(w.contentView!.subviews.allSatisfy { bounds.contains($0.frame) }, "\(name) window: all controls inside the window")
        }
        let hw = HashTextWindow(.md5)
        hw.input.string = "abc"
        hw.update()
        check(hw.output.string == "900150983cd24fb0d6963f7d28e17f72", "MD5 digest updates from the text")
    }

    // MARK: M4 views and panels

    static func viewTests(dir: URL) {
        let f1 = dir.appendingPathComponent("shapes.py"), f2 = dir.appendingPathComponent("notes.txt"), f3 = dir.appendingPathComponent("log.txt")
        try! Data("class Shape:\n    def area(self):\n        return 0\n\n    def name(self):\n        return 's'\n\ndef main():\n    pass\n".utf8).write(to: f1)
        try! Data((1...40).map { "line \($0)" }.joined(separator: "\n").utf8).write(to: f2)
        try! Data("start\n".utf8).write(to: f3)
        let c = MainWindowController()
        MenuBuilder.controller = c
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 1000, height: 700), display: false)
        c.newDocument()
        c.open(f1); c.open(f2)
        check(c.documents.count == 2 && c.panes[1].container.isHidden, "one view to start with")

        // Second view: clone, edit through it, close it.
        c.activate(0)
        c.moveToOtherView(clone: true)
        check(c.activePaneIndex == 1 && c.panes[1].documents.count == 1 && c.panes[0].documents.count == 2 && c.allDocuments.count == 2,
              "Clone to Other View puts the same document in the second view")
        check(!c.panes[1].container.isHidden && c.bothViewsShown, "the second view appears")
        c.editor.send(SCI_DOCUMENTEND)
        c.editor.send(SCI_REPLACESEL, 0, string: "# end\n")
        check(c.panes[0].editor.text.hasSuffix("# end\n"), "an edit in the clone shows in the main view")
        c.closeTab(0)
        check(c.panes[1].documents.isEmpty && c.panes[1].container.isHidden && c.activePaneIndex == 0 && c.panes[0].documents.count == 2,
              "closing the clone (no prompt) hides the second view and keeps the document")
        c.activate(1)
        c.moveToOtherView(clone: false)
        check(c.panes[0].documents.count == 1 && c.panes[1].documents.count == 1 && c.current?.url == f2.standardizedFileURL,
              "Move to Other View")
        c.open(f2)
        check(c.activePaneIndex == 1 && c.panes[1].documents.count == 1, "opening a file shown in the other view switches to it")
        c.focusOtherView(nil)
        check(c.activePaneIndex == 0, "Focus on Another View")
        let sess = c.makeSession(includeUntitled: false, includeBackups: false)
        check(sess.entries.count == 1 && sess.subEntries?.count == 1 && sess.activeView == 0, "the session keeps both views")
        c.rotateSplit(by: 1)
        check(!c.editorSplit.isVertical && c.editorSplit.arrangedSubviews.first === c.panes[0].container, "Rotate: second view below")
        c.rotateSplit(by: 1)
        check(c.editorSplit.isVertical && c.editorSplit.arrangedSubviews.first === c.panes[1].container, "Rotate: second view on the left")
        c.rotateSplit(by: -2)

        // Pin and colour, remembered in the session.
        c.open(f3)
        let color = NSMenuItem(); color.tag = 3
        c.applyTabColor(color)
        check(c.current?.tabColor == 3, "Apply Color 3")
        c.togglePin(at: c.active)
        check(c.documents.first?.url == f3.standardizedFileURL && c.documents.first?.pinned == true, "a pinned tab moves to the left")
        let sess2 = c.makeSession(includeUntitled: false, includeBackups: false)
        let c2 = MainWindowController(secondary: true)
        c2.window!.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        c2.restore(sess2)
        check(c2.panes[0].documents.count == 2 && c2.panes[1].documents.count == 1, "restoring a session reopens both views")
        check(c2.panes[0].documents.first?.pinned == true && c2.panes[0].documents.first?.tabColor == 3, "pin and colour come back")
        c2.window?.close()

        // Panels and docking.
        c.activate(c.documents.firstIndex { $0.url == f1.standardizedFileURL }!)
        c.dock.show(PanelID.functionList)
        let fl = c.panelContent(PanelID.functionList, as: FunctionListPanel.self)
        wait { (fl?.outline.numberOfRows ?? 0) >= 4 }
        let names = (0..<(fl?.outline.numberOfRows ?? 0)).compactMap { (fl?.outline.item(atRow: $0) as? FunctionListPanel.Node)?.name }
        check(names == ["shapes.py", "Shape", "area", "name", "main"], "Function List: \(names)")
        check(c.dock.areas[.right]?.panels.count == 1 && c.dock.areas[.right]?.isHidden == false, "Function List docks on the right")
        c.dock.show(PanelID.documentMap)
        check(c.dock.areas[.right]?.panels.count == 2, "two panels share the right dock (tabbed)")
        let map = c.panelContent(PanelID.documentMap, as: DocumentMapPanel.self)
        check(map?.map.send(SCI_GETDOCPOINTER) == c.current?.docPointer, "Document Map shows the active document")
        c.dock.move(PanelID.documentMap, to: .left)
        check(c.dock.areas[.left]?.panels.first?.id == PanelID.documentMap && c.dock.areas[.right]?.panels.count == 1, "move a panel to the left")
        c.dock.move(PanelID.documentMap, to: .float)
        check(c.dock.areas[.left]?.isHidden == true && c.dock.isVisible(PanelID.documentMap), "float a panel")
        c.dock.toggleFloat(PanelID.documentMap)
        check(c.dock.areas[.left]?.panels.first?.id == PanelID.documentMap, "double-click title docks it back")
        c.dock.hide(PanelID.documentMap)
        check(c.dock.areas[.left]?.isHidden == true, "closing the last panel hides the dock")
        c.dock.show(PanelID.documentList)
        c.dock.show(PanelID.results)
        c.window?.setContentSize(NSSize(width: 1100, height: 700))
        c.window?.contentView?.layoutSubtreeIfNeeded()
        let l = c.dock.areas[.left]!.frame, r = c.dock.areas[.right]!.frame, b = c.dock.areas[.bottom]!.frame
        let ed = c.dock.editors.frame, mid = c.dock.center.frame
        check(l.width >= DockManager.minDock && r.width >= DockManager.minDock && b.height >= DockManager.minDockHeight
              && ed.width >= DockManager.minEditor && ed.height > 100 && l.maxX <= mid.minX && mid.maxX <= r.minX && ed.maxY <= b.minY,
              "docks on three sides leave the editors room and don't overlap")
        c.dock.hide(PanelID.results)
        let dl = c.panelContent(PanelID.documentList, as: DocumentListPanel.self)
        check(dl?.table.numberOfRows == 5, "Document List: two view groups and three documents")
        if let dl {
            let docRows = (0..<dl.table.numberOfRows).filter { dl.tableView(dl.table, shouldSelectRow: $0) }
            dl.table.selectRowIndexes(IndexSet(docRows.prefix(2)), byExtendingSelection: false)
            let pb = NSPasteboard(name: .init("com.texteditor.selftest.doclist"))
            dl.copySelected(paths: false, to: pb)
            let names = pb.string(forType: .string)?.components(separatedBy: "\n") ?? []
            check(dl.selectedDocuments.count == 2 && names == dl.selectedDocuments.map(\.0.displayName),
                  "Document List: several rows selected, Copy Selected Names gives one per line")
            let menu = dl.table.rowMenu?(docRows[0])
            check(menu?.items.map(\.title) == ["Close Selected", "Close Others", "Copy Selected Names", "Copy Selected Pathnames"],
                  "Document List: menu for several selected documents")
            pb.releaseGlobally()
            dl.reload()
        }
        c.dock.show(PanelID.characters)
        let cp = c.panelContent(PanelID.characters, as: CharacterPanel.self)
        check(cp?.table.numberOfRows == 256, "Character Panel lists 256 values")
        c.dock.show(PanelID.clipboard)
        let ch = c.panelContent(PanelID.clipboard, as: ClipboardHistoryPanel.self)
        ch?.record("one"); ch?.record("two"); ch?.record("one")
        check(ch?.entries.prefix(2) == ["one", "two"], "Clipboard History: newest first, no duplicates")
        check(ClipboardHistoryPanel.display(String(repeating: "x", count: 300)).count == 260, "long clips are cut with \"...\"")
        c.dock.show(PanelID.folderWorkspace)
        let faw = c.panelContent(PanelID.folderWorkspace, as: FolderWorkspacePanel.self)
        faw?.add(dir); faw?.add(dir)
        check(faw?.roots.count == 1 && (faw?.outline.numberOfRows ?? 0) > 1, "Folder as Workspace: a folder added once, expanded")
        let wsFile = dir.appendingPathComponent("demo.workspace")
        try! "<NotepadPlus><Project name=\"Demo\"><Folder name=\"src\"><File name=\"shapes.py\"/></Folder></Project></NotepadPlus>".write(to: wsFile, atomically: true, encoding: .utf8)
        c.dock.show(PanelID.project(1))
        let pp = c.panelContent(PanelID.project(1), as: ProjectPanel.self)
        pp?.open(wsFile)
        check(pp?.allFiles.map { URL(fileURLWithPath: $0).standardizedFileURL } == [f1.standardizedFileURL], "Project panel opens a workspace file")
        let fstate = AppState.shared; let savedFind = fstate.find
        fstate.find.findText = "area"; fstate.find.filters = "*.py"
        let beforeFIP = c.resultsPanel.current.lines.count
        c.search.findInFiles(replace: false, projectFiles: (pp?.allFiles ?? []) + (pp?.allFiles ?? []) + ["/nonexistent/x.py"])
        wait { c.resultsPanel.current.lines.count > beforeFIP }
        check(c.resultsPanel.view.text.hasPrefix("Search \"area\" (1 hit in 1 file of 1 searched)"),
              "Find in Projects searches each project file once and skips missing ones")
        fstate.find = savedFind
        check(Set(c.dock.visibleIDs).isSuperset(of: [PanelID.functionList, PanelID.documentList, PanelID.characters]), "panels stay open")

        // View commands.
        c.toggleSymbol({ let i = NSMenuItem(); i.tag = 0; return i }())
        check(c.panes.allSatisfy { $0.editor.send(SCI_GETVIEWWS) == Int(SCWS_VISIBLEALWAYS) }, "Show Space and Tab in both views")
        c.toggleSymbol({ let i = NSMenuItem(); i.tag = 0; return i }())
        c.focus(c.panes[1])
        let v = c.editor
        v.send(SCI_GOTOLINE, 3); v.send(SCI_LINEDOWNEXTEND); v.send(SCI_LINEDOWNEXTEND)
        c.hideLinesAction(nil)
        check(v.send(SCI_GETLINEVISIBLE, 4) == 0 && v.send(SCI_GETLINEVISIBLE, 2) == 1, "Hide Lines")
        check(c.unhideLines(at: 2) && v.send(SCI_GETLINEVISIBLE, 4) == 1, "clicking the marker shows them again")
        check(c.summaryText(c.current!).contains("Words: 80") && c.summaryText(c.current!).contains("Lines: 40"), "Summary counts words and lines")
        c.focus(c.panes[0])
        c.reveal(c.allDocuments.first { $0.url == f1.standardizedFileURL }!)
        c.foldAll(nil)
        check(c.editor.send(SCI_GETLINEVISIBLE, 1) == 0, "Fold All")
        c.unfoldAll(nil)
        check(c.editor.send(SCI_GETLINEVISIBLE, 1) == 1, "Unfold All")
        c.setWindowMode(.postIt)
        check(c.panes.allSatisfy { $0.tabBar.isHidden } && c.window?.titleVisibility == .hidden, "Post-It hides the title and tab bars")
        c.setWindowMode(.normal)
        check(c.panes.allSatisfy { !$0.tabBar.isHidden }, "and brings them back")

        // Monitoring (tail -f).
        c.reveal(c.allDocuments.first { $0.url == f3.standardizedFileURL }!)
        let log = c.current!
        c.startMonitoring(log, quiet: true)
        check(log.monitoring && log.isReadOnly, "Monitoring makes the document read-only")
        let h = try! FileHandle(forWritingTo: f3); h.seekToEndOfFile(); h.write(Data("more\n".utf8)); try? h.close()
        wait(3) { c.editor.text == "start\nmore\n" }
        check(c.editor.text == "start\nmore\n" && c.editor.currentPos == c.editor.send(SCI_GETLENGTH), "a change on disk reloads and scrolls to the end")
        c.stopMonitoring(log)
        check(!log.monitoring && !log.isReadOnly, "Monitoring off")

        // Windows dialog and moving to a new window.
        let wd = WindowsDialog(main: c)
        check(wd.table.numberOfRows == c.documents.count, "Windows dialog lists the view's documents")
        let before = c.allDocuments.count
        let target = AppDelegate.shared.newWindow()
        target.window?.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        let moving = c.current!
        c.transfer(moving, to: target)
        check(c.allDocuments.count == before - 1 && target.documents.count == 1 && target.current === moving,
              "Move to New Window takes the document (replacing the new window's empty tab)")
        target.window?.close()
        c.window?.close()
    }
}
