import AppKit
import ScintillaKit
import EditorCore

extension SelfTest {
    /// M7 part 1: Notepad++ session import; bookmarks and folds in sessions and across tab switches; placeholders.
    static func sessionImportTests(dir: URL) {
        let s = AppState.shared.settings
        let folder = dir.appendingPathComponent("npp-session", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let a = folder.appendingPathComponent("a.c"), b = folder.appendingPathComponent("b.txt"), other = folder.appendingPathComponent("other.txt")
        try? "int f() {\n  x;\n  y;\n}\nint g() {\n  z;\n}\n".write(to: a, atomically: true, encoding: .utf8)
        try? "print(1)\n".write(to: b, atomically: true, encoding: .utf8)
        try? "other\n".write(to: other, atomically: true, encoding: .utf8)
        func win(_ p: String) -> String { "Z:" + p.replacingOccurrences(of: "/", with: "\\") }
        let xml = """
        <?xml version="1.0" encoding="UTF-8" ?>
        <NotepadPlus><Session activeView="0">
          <mainView activeIndex="0">
            <File firstVisibleLine="0" startPos="12" endPos="12" lang="C" encoding="-1" userReadOnly="no" filename="\(win(a.path))" tabPinned="yes"><Mark line="2" /><Fold line="0" /></File>
            <File lang="Normal Text" encoding="-1" filename="C:\\nowhere\\gone.txt" />
          </mainView>
          <subView activeIndex="0"><File lang="Python" encoding="-1" filename="\(win(b.path))" /></subView>
          <FileBrowser latestSelectedItem=""><root foldername="\(win(folder.path))" /></FileBrowser>
        </Session></NotepadPlus>
        """
        let file = folder.appendingPathComponent("session.xml")
        try? xml.write(to: file, atomically: true, encoding: .utf8)

        func fresh() -> MainWindowController {
            let c = MainWindowController()
            MenuBuilder.controller = c
            c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 1100, height: 700), display: false)
            c.panelContent(PanelID.folderWorkspace, as: FolderWorkspacePanel.self)?.removeAllRoots()
            return c
        }
        s.rememberInaccessibleFiles = false
        let c = fresh()
        check(c.loadSessionFile(file, allowNewWindow: false), "a Notepad++ session.xml loads")
        let main = c.panes[0].documents
        check(main.count == 1 && main[0].url?.standardizedFileURL == a.standardizedFileURL && main[0].pinned, "Z: paths map to the Mac; pinned kept")
        check(c.lastMissingFromSession == ["C:\\nowhere\\gone.txt"], "files not on this Mac are left out and reported")
        c.focus(c.panes[0], makeKey: false)
        check(c.editor.bookmarkedLines == [2] && c.editor.contractedFolds == [0] && c.editor.currentPos == 12, "bookmarks, folds and caret come back")
        check(main[0].language.id == "c", "language from the session")
        check(c.panes[1].documents.first?.url?.lastPathComponent == "b.txt" && c.panes[1].documents.first?.language.id == "python",
              "second view and its language (Python on a .txt file)")
        let roots = c.panelContent(PanelID.folderWorkspace, as: FolderWorkspacePanel.self)?.roots.map { $0.url.standardizedFileURL.path } ?? []
        check(roots.contains(folder.standardizedFileURL.path), "Folder as Workspace roots from the session")

        // Folds stay with the tab when switching away and back.
        c.open(other)
        if let i = c.documents.firstIndex(where: { $0.url?.lastPathComponent == "a.c" }) { c.activate(i) }
        check(c.editor.contractedFolds == [0], "a tab's folds survive switching tabs")

        // Our own session keeps bookmarks and folds.
        let saved = c.makeSession(includeUntitled: false, includeBackups: false)
        let entry = saved.entries.first { $0.path?.hasSuffix("a.c") == true }
        check(entry?.bookmarks == [2] && entry?.folds == [0], "our session stores bookmarks and folds")
        let ours = folder.appendingPathComponent("ours.json")
        try? saved.write(to: ours)
        let c2 = fresh()
        c2.loadSessionFile(ours, allowNewWindow: false)
        if let i = c2.documents.firstIndex(where: { $0.url?.lastPathComponent == "a.c" }) { c2.activate(i) }
        check(c2.editor.bookmarkedLines == [2] && c2.editor.contractedFolds == [0], "bookmarks and folds come back from our session")

        // Remember inaccessible files: placeholders.
        s.rememberInaccessibleFiles = true
        let c3 = fresh()
        c3.loadSessionFile(file, allowNewWindow: false)
        let ph = c3.panes[0].documents.first { $0.placeholder }
        check(ph?.placeholder == true && ph?.isReadOnly == true && c3.lastMissingFromSession.isEmpty, "Remember inaccessible files: an empty read-only placeholder")
        s.rememberInaccessibleFiles = false

        // Session files in their own window: ours is saved back when the window closes; Notepad++'s isn't touched.
        let mode = s.multiInstanceMode
        s.multiInstanceMode = 2
        let before = AppDelegate.shared.extraControllers.count
        c2.loadSessionFile(ours)
        if let w = AppDelegate.shared.extraControllers.last, AppDelegate.shared.extraControllers.count == before + 1 {
            w.window?.setFrameOrigin(NSPoint(x: -10000, y: -10000))
            check(w.sessionFile == ours, "a session opened in its own window remembers its file")
            w.open(other)
            _ = w.windowShouldClose(w.window!)
            let back = Session.load(from: ours, languageID: { _ in nil })?.session
            check(back?.entries.contains { $0.path?.hasSuffix("other.txt") == true } == true, "closing that window saves the session back to its file")
            w.window?.close()
        } else { check(false, "a session file opens in a new window under Multi-Instance › session files") }
        let xmlBefore = try? Data(contentsOf: file)
        c2.loadSessionFile(file)
        if let w = AppDelegate.shared.extraControllers.last, w.sessionFile == file {
            w.window?.setFrameOrigin(NSPoint(x: -10000, y: -10000))
            w.open(other)
            _ = w.windowShouldClose(w.window!)
            check((try? Data(contentsOf: file)) == xmlBefore, "a Notepad++ session file is never written over")
            w.window?.close()
        }
        s.multiInstanceMode = mode
        for x in [c, c2, c3] { x.panelContent(PanelID.folderWorkspace, as: FolderWorkspacePanel.self)?.removeAllRoots(); x.window?.orderOut(nil) }
    }
}
