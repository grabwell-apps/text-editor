import AppKit
import ScintillaKit
import EditorCore

extension SelfTest {
    /// M6 part 3: command-line options applied to a window, ghost typing, -nosession panel memory.
    static func launchTests(dir: URL) {
        let c = MainWindowController()
        MenuBuilder.controller = c
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 1200, height: 760), display: false)
        c.newDocument()
        let d = dir.appendingPathComponent("cli")
        try? FileManager.default.createDirectory(at: d.appendingPathComponent("sub"), withIntermediateDirectories: true)
        let files = ["a.txt": "one\ntwo\nthree\n", "b.py": "x = 1\nabcdef\n", "c.log": "start\n", "sub/d.txt": "deep\n", "e.md": "# e\n"]
        for (n, t) in files { try? t.write(to: d.appendingPathComponent(n), atomically: true, encoding: .utf8) }
        func p(_ n: String) -> String { d.appendingPathComponent(n).path }

        // Files, language, read-only, position.
        var opened = LaunchCommands.apply(LaunchOptions.parse(["-n2", "-c3", "-ro", "-lcss", p("a.txt"), p("b.py")]), launching: false)
        check(opened.count == 2 && opened.allSatisfy { $0.language.id == "css" && $0.lockedInApp }, "-l and -ro apply to the opened files")
        let v = c.editor
        check(c.current === opened.last && v.send(SCI_LINEFROMPOSITION, v.currentPos) == 1 && v.send(SCI_GETCOLUMN, v.currentPos) == 2,
              "-n2 -c3 put the caret on line 2, column 3")
        opened = LaunchCommands.apply(LaunchOptions.parse(["-p7", "-lPython", p("e.md")]), launching: false)
        check(opened.first?.language.id == "python" && v.currentPos == 4, "-p goes to a byte position (clamped); -l takes a menu name too")
        opened = LaunchCommands.apply(LaunchOptions.parse(["-monitor", p("c.log")]), launching: false)
        check(opened.first?.monitoring == true, "-monitor opens with live monitoring")
        c.stopMonitoring(opened.first!)

        // Wildcards.
        var o = LaunchOptions.parse(["-r", "*.txt"]); o.cwd = d.path
        check(o.expandedFiles().map { ($0 as NSString).lastPathComponent } == ["a.txt", "d.txt"], "-r finds wildcard matches in subfolders")
        opened = LaunchCommands.apply(o, launching: false)
        check(opened.map { $0.url!.lastPathComponent } == ["a.txt", "d.txt"], "…and opens them (a file already open is reused)")

        // Window options.
        LaunchCommands.titleSuffix = ""
        LaunchCommands.apply(LaunchOptions.parse(["-titleAdd=Work", "-alwaysOnTop"]), launching: false)
        check(c.window!.title.hasSuffix(" - Work") && c.window!.level == .floating, "-titleAdd and -alwaysOnTop")
        LaunchCommands.titleSuffix = ""; c.window!.level = .normal; c.refreshChrome()
        let frame = c.window!.frame
        LaunchCommands.apply(LaunchOptions.parse(["-x40", "-y60"]), launching: false)
        let screen = NSScreen.screens.first!.frame
        check(abs(c.window!.frame.minX - (screen.minX + 40)) < 1 && abs(c.window!.frame.maxY - (screen.maxY - 60)) < 1, "-x -y place the window")
        c.window!.setFrame(frame, display: false)

        // Session file.
        let session = d.appendingPathComponent("s.json")
        try? c.makeSession(includeUntitled: false, includeBackups: false).write(to: session)
        let c2 = MainWindowController()
        MenuBuilder.controller = c2
        c2.window!.setFrame(NSRect(x: -10000, y: -10000, width: 900, height: 600), display: false)
        c2.newDocument()
        LaunchCommands.apply(LaunchOptions.parse(["-openSession", session.path]), launching: false)
        check(c2.allDocuments.contains { $0.url?.lastPathComponent == "b.py" }, "-openSession loads a session file")
        MenuBuilder.controller = c
        c2.window?.close()

        // Read-only for all, saving forbidden.
        LaunchCommands.fullReadOnly = true; LaunchCommands.savingForbidden = true
        try? "x\n".write(to: d.appendingPathComponent("f.txt"), atomically: true, encoding: .utf8)
        let f = c.open(URL(fileURLWithPath: p("f.txt")))!
        let saveItem = NSMenuItem(title: "Save", action: #selector(MainWindowController.saveDocumentAction(_:)), keyEquivalent: "")
        let roItem = NSMenuItem(title: "RO", action: #selector(MainWindowController.toggleReadOnly(_:)), keyEquivalent: "")
        check(f.lockedInApp && !c.validateMenuItem(saveItem) && !c.validateMenuItem(roItem) && !c.save(f)
              && MainWindowController.testAlerts.last == "Cannot save file.",
              "-fullReadOnlySavingForbidden: read-only, no saving (\"Cannot save file.\"), no switching it off")
        LaunchCommands.fullReadOnly = false; LaunchCommands.savingForbidden = false

        // Ghost typing.
        LaunchCommands.apply(LaunchOptions.parse(["-qt=hi\\nthere", "-qSpeed3", "-lpython"]), launching: false)
        check(GhostTyper.current?.isRunning == true, "-qt starts ghost typing in a new document")
        GhostTyper.current?.finish()
        check(c.editor.text == "hi\nthere" && c.current?.language.id == "python", "…which types the text with -l's language")
        LaunchCommands.apply(LaunchOptions.parse(["-qf=" + p("a.txt")]), launching: false)
        GhostTyper.current?.finish()
        check(c.editor.text == files["a.txt"], "-qf types a file's contents")
        LaunchCommands.apply(LaunchOptions.parse(["-qn=typist"]), launching: false)
        GhostTyper.current?.finish()
        check(c.editor.text == EasterEggs.quote("typist"), "-qn types an easter egg")
        c.newDocument()
        c.editor.send(SCI_SETTEXT, 0, string: "bug"); c.editor.send(SCI_SELECTALL)
        AppDelegate.shared.showAbout(nil)
        GhostTyper.current?.finish()
        check(c.editor.text == EasterEggs.quote("bug"), "About with an easter-egg name selected types it out")

        // -openFoldersAsWorkspace (at launch only).
        c.addWorkspaceFolder(d)
        c.panelContent(PanelID.folderWorkspace, as: FolderWorkspacePanel.self)?.removeAllRoots()
        let before = c.allDocuments.count
        LaunchCommands.apply(LaunchOptions.parse(["-openFoldersAsWorkspace", d.appendingPathComponent("sub").path, p("a.txt")]), launching: false)
        let ws = c.panelContent(PanelID.folderWorkspace, as: FolderWorkspacePanel.self)
        check(ws?.roots.contains { $0.url.lastPathComponent == "sub" } != true, "-openFoldersAsWorkspace does nothing in a running app")
        LaunchCommands.apply(LaunchOptions.parse(["-openFoldersAsWorkspace", d.appendingPathComponent("sub").path, p("e.md")]), launching: true)
        check(c.panelContent(PanelID.folderWorkspace, as: FolderWorkspacePanel.self)?.roots.contains { $0.url.lastPathComponent == "sub" } == true
              && c.allDocuments.count == before, "-openFoldersAsWorkspace adds folders to Folder as Workspace and opens no files")
        c.panelContent(PanelID.folderWorkspace, as: FolderWorkspacePanel.self)?.removeAllRoots()

        // -nosession panel memory.
        c.dock.remembered = ["project", PanelID.documentMap]
        check(c.dock.isRemembered("project2") && c.dock.isRemembered(PanelID.documentMap) && !c.dock.isRemembered(PanelID.functionList),
              "-nosession remembers only the chosen panels")
        c.dock.remembered = nil

        // Help and timings.
        check(LaunchClock.format(3723.0456) == "01:02:03.046", "-loadingTime format hh:mm:ss.mmm")
        let help = MenuBuilder.mainMenu(appName: AppFolders.appName, recentDelegate: RecentMenuDelegate(), windowDelegate: WindowMenuDelegate())
            .items.first { $0.title == "Help" }?.submenu?.items.map(\.title) ?? []
        check(help.contains("Command Line Arguments…"), "Help › Command Line Arguments…")
        let text = SelfTest.find(CommandLineHelpWindow.shared.window!.contentView!, NSTextView.self)?.string ?? ""
        check(text.contains("-openFoldersAsWorkspace") && text.contains("ln -s"), "the help window shows the usage and how to link the tool")
    }
}
