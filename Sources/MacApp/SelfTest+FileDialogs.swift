import AppKit
import ScintillaKit
import EditorCore
import UniformTypeIdentifiers

extension SelfTest {
    /// M7 part 2: file-type popups, Append extension, Save Folder as Workspace, drops, Locked flag, administrator save.
    static func fileDialogTests(dir: URL) {
        let folder = dir.appendingPathComponent("dialogs", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let c = MainWindowController()
        MenuBuilder.controller = c
        defer { c.window?.orderOut(nil) }
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 1000, height: 640), display: false)
        c.panelContent(PanelID.folderWorkspace, as: FolderWorkspacePanel.self)?.removeAllRoots()

        let types = c.fileTypes()
        check(types.first == .all && types.contains { $0.name == "Python" && $0.title.hasPrefix("Python (*.py") }, "file types: All types, then each language with its extensions")
        let py = types.first { $0.name == "Python" }!
        check(MainWindowController.appendingExtension(folder.appendingPathComponent("s"), type: py, append: true).lastPathComponent == "s.py"
              && MainWindowController.appendingExtension(folder.appendingPathComponent("s.txt"), type: py, append: true).lastPathComponent == "s.txt"
              && MainWindowController.appendingExtension(folder.appendingPathComponent("s"), type: py, append: false).lastPathComponent == "s",
              "Append extension adds the type's first extension to a name without one")
        // The Open dialog's popup (configured, never shown).
        let panel = NSOpenPanel()
        let keep = c.configureOpenPanel(panel)
        if let popup = SelfTest.find(panel.accessoryView!, NSPopUpButton.self), let i = types.firstIndex(of: py) {
            popup.selectItem(at: i); _ = popup.sendAction(popup.action, to: popup.target)
            check(panel.allowedContentTypes.contains(UTType(filenameExtension: "py")!), "Open › Files of type narrows the dialog")
            popup.selectItem(at: 0); _ = popup.sendAction(popup.action, to: popup.target)
            check(panel.allowedContentTypes.isEmpty, "Open › All types shows everything")
        } else { check(false, "Open dialog has a type popup") }
        withExtendedLifetime(keep) {}

        // Drops: files and folders together are refused in Folder as Workspace mode.
        let f1 = folder.appendingPathComponent("d1.txt"); try? "1".write(to: f1, atomically: true, encoding: .utf8)
        let sub = folder.appendingPathComponent("sub", isDirectory: true); try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        AppState.shared.settings.dropFolderAsWorkspace = true
        let n = c.documents.count
        c.openDropped([f1, sub])
        check(MainWindowController.testAlerts.last == "Invalid action" && c.documents.count == n, "dropping files and folders together: Invalid action")
        c.openDropped([f1])
        check(c.current?.url?.lastPathComponent == "d1.txt", "dropping files opens them")

        // Save Folder as Workspace in a session.
        c.addWorkspaceFolder(sub)
        var s = c.makeSession(includeUntitled: false, includeBackups: false)
        s.folders = [sub.path]
        let sf = folder.appendingPathComponent("withfolders.json")
        try? s.write(to: sf)
        let loaded = Session.load(from: sf, languageID: { _ in nil })
        check(loaded?.folders == [sub.path], "a session saved with its Folder as Workspace roots brings them back")
        c.panelContent(PanelID.folderWorkspace, as: FolderWorkspacePanel.self)?.removeAllRoots()

        // Locked in Finder, from the tab menu too.
        let tab = MenuBuilder.tabMenu(for: c.active, document: c.current!).items.map(\.title)
        check(tab.contains("Locked in Finder"), "tab menu: Locked in Finder")
        func isLocked() -> Bool { var u = f1; u.removeAllCachedResourceValues(); return (try? u.resourceValues(forKeys: [.isUserImmutableKey]))?.isUserImmutable == true }
        c.toggleFileLocked(nil)
        let locked = isLocked()
        c.toggleFileLocked(nil)
        let unlocked = !isLocked()
        check(locked && unlocked && c.current?.isReadOnly == false, "Locked in Finder sets and clears the file's Locked flag")

        // A file we may not write: offer administrator rights (recorded only in the self-test).
        let ro = folder.appendingPathComponent("protected.txt")
        try? "old".write(to: ro, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: ro.path)
        let d = c.open(ro)!
        d.fileReadOnly = false   // as if the permission changed after opening
        c.editor.send(SCI_SETREADONLY, 0)
        c.editor.send(SCI_SETTEXT, 0, string: "new")
        let ok = c.save(d)
        check(ok && MainWindowController.testAlerts.last == "The file cannot be saved and it may be protected." && PrivilegedWrite.requests.last?.path == ro.path,
              "saving a protected file offers Save as Administrator…")
        check(PrivilegedWrite.script(source: URL(fileURLWithPath: "/tmp/a \"b\""), target: URL(fileURLWithPath: "/etc/hosts"))
              == #"do shell script "/bin/cat " & quoted form of "/tmp/a \"b\"" & " > " & quoted form of "/etc/hosts" with administrator privileges"#,
              "the administrator command quotes its paths")
        try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: ro.path)
    }
}
