import AppKit
import ScintillaKit
import EditorCore

extension SelfTest {
    /// M6 part 7: the menu bar extra (Notepad++'s system tray).
    static func menuBarTests(dir: URL) {
        let s = AppState.shared.settings
        let m = MenuBarExtra.shared
        m.createsIcon = false; m.changesPolicy = false
        let c = MainWindowController()
        let saved = AppDelegate.shared.controller
        AppDelegate.shared.controller = c
        MenuBuilder.controller = c
        defer { m.reset(); AppDelegate.shared.controller = saved; s.menuBarIconMode = 0; c.window?.orderOut(nil) }
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 900, height: 600), display: false)
        c.newDocument()
        c.window!.orderFront(nil)

        check(m.menu.items.map(\.title) == ["Activate \(AppFolders.appName)", "New", "New and Paste", "Open…", "Find in Files…", "", "Close Menu Bar Icon"],
              "menu bar icon menu: Activate / New / New and Paste / Open… / Find in Files… / Close Menu Bar Icon")
        check((c.window as? MainWindow)?.isPrimary == true, "the main window is the one that can go to the menu bar")

        s.menuBarIconMode = 0
        check(!m.interceptMinimize() && !m.interceptClose() && !m.hidden, "No action: Minimize and Close behave as usual")

        s.menuBarIconMode = 1
        check(!m.interceptClose(), "Minimize to: Close still quits")
        check(m.interceptMinimize() && m.hidden && m.iconShown && !c.window!.isVisible, "Minimize to: the window goes to the menu bar and the icon appears")
        m.restore(activate: false)
        check(!m.hidden && !m.iconShown && c.window!.isVisible, "Activate brings the window back and removes the icon")

        s.menuBarIconMode = 2
        check(!m.interceptMinimize(), "Close to: Minimize goes to the Dock as usual")
        check(m.interceptClose() && m.hidden, "Close to: closing keeps \(AppFolders.appName) running in the menu bar")
        // New and Paste: a new tab holding the clipboard.
        let before = c.documents.count
        let pb = NSPasteboard(name: .init("texteditor.selftest.menubar"))
        pb.clearContents(); pb.setString("pasted text", forType: .string)
        m.pasteboard = pb
        m.newAndPaste(nil)
        m.pasteboard = .general
        pb.releaseGlobally()
        check(!m.hidden && c.documents.count == before + 1 && c.editor.text == "pasted text", "New and Paste: the window returns with a new tab holding the clipboard")

        s.menuBarIconMode = 0
        check(!m.interceptQuit(), "Quit isn't intercepted without -systemtray")
        m.startHidden()
        check(m.hidden && m.iconShown && m.interceptQuit() && m.interceptMinimize(), "-systemtray: starts in the menu bar; Quit and Minimize hide there")
        m.restore(activate: false)
        check(!m.hidden && m.iconShown, "-systemtray: the icon stays after the window comes back")
        check(m.interceptClose() && m.hidden, "-systemtray: Close hides to the menu bar")
        m.restoreForOpen()
        check(!m.hidden && c.window!.isVisible, "opening a file from outside brings the window back")
    }
}

extension SelfTest {
    /// M6 part 7: Services › Open in <app name> / New <app name> Document with Selection.
    static func serviceTests(dir: URL) {
        let c = MainWindowController()
        let saved = AppDelegate.shared.controller
        AppDelegate.shared.controller = c
        MenuBuilder.controller = c
        let sp = ServiceProvider.shared, savedOpen = sp.open
        sp.activates = false; sp.open = { c.open($0) }
        defer { AppDelegate.shared.controller = saved; c.window?.orderOut(nil); sp.activates = true; sp.open = savedOpen }
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 900, height: 600), display: false)
        c.newDocument()
        let pb = NSPasteboard(name: .init("texteditor.selftest.services"))
        defer { pb.releaseGlobally() }
        var err: NSString?
        let file = dir.appendingPathComponent("service.txt")
        try? "from Finder".write(to: file, atomically: true, encoding: .utf8)
        pb.clearContents(); pb.writeObjects([file as NSURL, dir as NSURL])
        ServiceProvider.shared.openFiles(pb, userData: nil, error: &err)
        check(err == nil && c.current?.url?.standardizedFileURL == file.standardizedFileURL && c.editor.text == "from Finder",
              "Services › Open in \(AppFolders.appName) opens the selected files (folders skipped)")
        pb.clearContents(); pb.setString("selected words", forType: .string)
        let n = c.documents.count
        ServiceProvider.shared.newDocumentWithText(pb, userData: nil, error: &err)
        check(c.documents.count == n + 1 && c.editor.text == "selected words", "Services › New \(AppFolders.appName) Document with Selection")
        pb.clearContents()
        ServiceProvider.shared.openFiles(pb, userData: nil, error: &err)
        check(err != nil, "Open in \(AppFolders.appName) with nothing to open reports an error")
    }
}

extension SelfTest {
    /// M6 part 7: small items (Close All but Pinned, folders as workspace).
    static func smallItemTests(dir: URL) {
        let c = MainWindowController()
        MenuBuilder.controller = c
        defer { c.window?.orderOut(nil) }
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 1000, height: 640), display: false)
        c.panelContent(PanelID.folderWorkspace, as: FolderWorkspacePanel.self)?.removeAllRoots()
        let files = (1...3).map { dir.appendingPathComponent("pin\($0).txt") }
        for f in files { try? "x".write(to: f, atomically: true, encoding: .utf8) }
        c.open(files)
        c.documents.first { $0.url?.lastPathComponent == "pin2.txt" }?.pinned = true
        c.closeAllButPinned(nil)
        check(c.documents.compactMap { $0.url?.lastPathComponent } == ["pin2.txt"], "Close All but Pinned Documents keeps only pinned tabs")
        let recentKeep = RecentMenuDelegate(), windowKeep = WindowMenuDelegate()
        let file = MenuBuilder.mainMenu(appName: AppFolders.appName, recentDelegate: recentKeep, windowDelegate: windowKeep)
            .items.first { $0.title == "File" }?.submenu
        let titles = file?.items.map(\.title) ?? []
        let folder = file?.items.first { $0.title == "Open Containing Folder" }?.submenu?.items.map(\.title) ?? []
        check(titles.contains("Open Folder as Workspace…") && folder.contains("Folder as Workspace"), "File › Open Folder as Workspace… and Open Containing Folder › Folder as Workspace")
        c.containingFolderAsWorkspace(nil)
        let panel = c.panelContent(PanelID.folderWorkspace, as: FolderWorkspacePanel.self)
        check(c.dock.isVisible(PanelID.folderWorkspace) && panel?.roots.contains { $0.url.standardizedFileURL.path == dir.standardizedFileURL.path } == true,
              "Folder as Workspace adds the file's folder and shows the panel")
        panel?.removeAllRoots()
    }
}
