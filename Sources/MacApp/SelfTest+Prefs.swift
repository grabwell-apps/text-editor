import AppKit
import ScintillaKit
import EditorCore

extension SelfTest {
    /// First view of a type in a view tree that passes a test.
    static func find<T: NSView>(_ v: NSView, _ type: T.Type, _ ok: (T) -> Bool = { _ in true }) -> T? {
        if let t = v as? T, ok(t) { return t }
        for s in v.subviews { if let f = find(s, type, ok) { return f } }
        return nil
    }
    static func button(_ v: NSView, _ title: String) -> NSButton? { find(v, NSButton.self) { $0.title == title } }

    /// M6 part 1: the Preferences window and what its settings do.
    static func prefsTests(dir: URL) {
        let app = AppState.shared, s = app.settings
        let c = MainWindowController()
        MenuBuilder.controller = c
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 1200, height: 760), display: false)
        c.newDocument()
        let prefs = PreferencesWindowController.shared

        // Pages.
        check(PreferencesWindowController.pages.count == 24, "Preferences has the original's 24 pages")
        check(PreferencesWindowController.pages.allSatisfy { prefs.page($0) != nil }, "every Preferences page builds")
        prefs.show(page: "Margins")
        check(prefs.currentPage == "Margins/Border/Edge", "a link can open a page by its short name")
        prefs.window?.orderOut(nil)

        // General › Status Bar › Hide.
        let general = prefs.page("General")!
        button(general, "Hide")?.performClick(nil)
        Preferences.applyNow()
        check(s.hideStatusBar && c.statusBar.isHidden && c.statusBarHeight.constant == 0, "Hide status bar hides it at once")
        button(general, "Hide")?.performClick(nil)
        Preferences.applyNow()
        check(!c.statusBar.isHidden && c.statusBarHeight.constant == StatusBarView.height, "…and shows it again")

        // Tab Bar.
        let tabs = prefs.page("Tab Bar")!
        button(tabs, "Reduce")?.performClick(nil)
        Preferences.applyNow()
        check(!s.reduceTabBar && c.pane.tabBarHeight?.constant == 34, "Reduce off gives the taller tab bar")
        button(tabs, "Reduce")?.performClick(nil)
        button(tabs, "Hide")?.performClick(nil)
        Preferences.applyNow()
        check(c.pane.tabBar.isHidden && c.pane.tabBarHeight?.constant == 0, "Tab Bar › Hide hides the tab bars")
        check(button(tabs, "Lock (no drag and drop)")?.isEnabled == false, "options of a hidden tab bar are greyed out")
        button(tabs, "Hide")?.performClick(nil)
        Preferences.applyNow()
        check(!c.pane.tabBar.isHidden && c.pane.tabBarHeight?.constant == 28, "…and shows them again")

        // New Document › first line as tab name.
        s.firstLineAsTabName = true
        c.editor.send(SCI_SETTEXT, 0, string: "Shopping list\nmilk")
        check(c.tabName(c.current!) == "Shopping list", "the first line names an untitled tab")
        s.firstLineAsTabName = false
        check(c.tabName(c.current!) == c.current!.untitledName, "…only while the option is on")

        // Recent Files History › Display.
        app.recent.add("/tmp/some folder/notes.txt")
        s.recentDisplay = 0
        let recent = NSMenu()
        MenuBuilder.fillRecentMenu(recent)
        check(recent.items.first?.title == "notes.txt" && recent.items.first?.toolTip == "/tmp/some folder/notes.txt", "recent files can show only the file name")
        s.recentDisplay = 1

        // Language › compact menu and disabled items.
        s.compactLanguageMenu = false
        s.hiddenLanguages = ["python"]
        let flat = MenuBuilder.languageMenu(catalog: app.catalog)
        check(flat.items.contains { $0.title == "C" } && !flat.items.contains { $0.title == "Python" }, "the language menu can be flat, without disabled languages")
        s.compactLanguageMenu = true; s.hiddenLanguages = []
        let compact = MenuBuilder.languageMenu(catalog: app.catalog)
        check(compact.items.contains { $0.title == "P" && $0.submenu != nil }, "the compact language menu groups by letter")

        // Default Directory.
        s.defaultDirectoryMode = 2; s.defaultDirectory = dir.path
        check(c.startDirectory(for: c.current)?.path == dir.path, "Default Directory can be a fixed folder")
        s.defaultDirectoryMode = 0

        // Backup on save.
        let f = dir.appendingPathComponent("backup-me.txt")
        try! Data("first".utf8).write(to: f)
        s.backupOnSave = 1
        let doc = c.open(f)!
        c.editor.send(SCI_SETTEXT, 0, string: "second")
        _ = c.save(doc)
        check((try? String(contentsOf: dir.appendingPathComponent("backup-me.txt.bak"), encoding: .utf8)) == "first", "Simple backup keeps the previous version as .bak")
        s.backupOnSave = 2
        c.editor.send(SCI_SETTEXT, 0, string: "third")
        _ = c.save(doc)
        let verbose = (try? FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("nppBackup").path)) ?? []
        check(verbose.contains { $0.hasPrefix("backup-me.txt.") && $0.hasSuffix(".bak") }, "Verbose backup keeps dated copies in nppBackup")
        s.backupOnSave = 0

        // MISC › full path in the title bar.
        s.fullPathInTitle = true
        c.refreshChrome()
        check(c.window?.title == f.path, "the title bar can show the full path")
        s.fullPathInTitle = false
        c.refreshChrome()
        check(c.window?.title == "backup-me.txt", "…or only the file name (default)")

        // Highlight Matching Tags.
        c.newDocument()
        c.setLanguage(app.catalog.language(id: "html")!, for: c.current!)
        c.editor.send(SCI_SETTEXT, 0, string: "<div class=\"a\"><p>text</p></div>")
        c.editor.send(SCI_GOTOPOS, 2)
        c.updateMatching()
        check(runs(Indic.tagMatch, c) == ["<div", ">", "</div>"], "the caret in a tag marks it and its partner")
        check(runs(Indic.tagAttribute, c) == ["class=\"a\""], "…and its attributes")
        c.editor.send(SCI_GOTOPOS, 20)
        c.updateMatching()
        check(runs(Indic.tagMatch, c) == ["<p>", "</p>"], "the caret in text marks the enclosing tags")
        s.matchTags = false
        c.updateMatching()
        check(runs(Indic.tagMatch, c).isEmpty, "Highlight Matching Tags can be turned off")
        s.matchTags = true

        // Clickable links.
        c.editor.send(SCI_SETTEXT, 0, string: "see https://example.com/page now and svn://host/x")
        c.updateLinks(c.pane)
        check(runs(Indic.link, c) == ["https://example.com/page", "svn://host/x"], "links are marked, custom schemes included")
        check(c.openLink(at: 8) && c.lastOpenedLink?.absoluteString == "https://example.com/page"
              && SystemOpen.requests.last?.absoluteString == "https://example.com/page", "double-clicking a link opens it (recorded only, never opened by the test)")
        s.clickableLinks = false
        c.updateLinks(c.pane)
        check(runs(Indic.link, c).isEmpty && !c.openLink(at: 8), "clickable links can be turned off")
        s.clickableLinks = true

        // SQL backslash escapes.
        s.sqlBackslashEscape = true
        c.setLanguage(app.catalog.language(id: "sql")!, for: c.current!)
        check(c.editor.send(SCI_GETPROPERTYINT, key: "sql.backslash.escapes", 0) == 1, "SQL backslash escapes reach the lexer")
        s.sqlBackslashEscape = false

        // Session file extension.
        s.sessionExtension = "nws"
        let sessionFile = dir.appendingPathComponent("work.nws")
        let other = dir.appendingPathComponent("from-session.txt")
        try! Data("x".utf8).write(to: other)
        let tmpDoc = c.open(other)!
        try! c.makeSession(includeUntitled: false, includeBackups: false).write(to: sessionFile)
        c.closeDocuments([tmpDoc])
        check(!c.allDocuments.contains { $0.url?.lastPathComponent == "from-session.txt" }, "(session file written)")
        check(c.open(sessionFile) == nil && c.allDocuments.contains { $0.url?.lastPathComponent == "from-session.txt" },
              "a file with the session extension loads as a session")
        s.sessionExtension = ""

        // Searching › monospaced find field, history size.
        s.findHistorySize = 3
        Preferences.applyNow()
        check(app.find.findHistory.limit == 3, "Find history size applies to the histories")
        s.findHistorySize = 10
        Preferences.applyNow()

        // Auto-Completion › matched pairs keep a half-entered pair.
        let ac = prefs.page("Auto-Completion")!
        if let open = find(ac, NSTextField.self, { $0.accessibilityLabel() == "Matched pair 1 opening character" }) {
            open.stringValue = "<"
            prefs.form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: open))
        }
        check(s.customPairs.first == "< ", "a matched pair keeps its first character while the second is missing")
        s.customPairs = []

        c.close()
    }
}
