import AppKit
import ScintillaKit
import EditorCore

extension SelfTest {
    /// M7 part 4: contextMenu.xml and tabContextMenu.xml, Edit Popup ContextMenu, importing Notepad++ files.
    static func contextMenuTests(dir: URL) {
        let recent = RecentMenuDelegate(), windows = WindowMenuDelegate()
        NSApp.mainMenu = MenuBuilder.mainMenu(appName: AppFolders.appName, recentDelegate: recent, windowDelegate: windows)
        defer { NSApp.mainMenu = nil }
        let c = MainWindowController()
        MenuBuilder.controller = c
        defer { c.window?.orderOut(nil) }
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 1000, height: 640), display: false)
        let fm = FileManager.default
        let editorURL = ContextMenus.url(.editor), tabURL = ContextMenus.url(.tab)
        try? fm.removeItem(at: editorURL); try? fm.removeItem(at: tabURL)
        defer { try? fm.removeItem(at: editorURL); try? fm.removeItem(at: tabURL) }
        c.newDocument()
        let cm = c.contextMenu
        func titles(_ m: NSMenu) -> [String] { m.items.map { $0.isSeparatorItem ? "-" : $0.title } }
        func sub(_ m: NSMenu, _ t: String) -> [String] { m.items.first { $0.title == t }?.submenu.map(titles) ?? [] }

        // Built-in layout: every default entry resolves to a menu-bar command.
        let commands = Shortcuts.menuCommands(NSApp.mainMenu)
        let probe = NSMenu()
        let left = ContextMenus.build(ContextMenus.defaultEditor, into: probe, commands: commands, table: ContextMenus.nppTable, target: c)
        check(left == 0, "every built-in context-menu entry is a menu-bar command (\(left) left out)")
        cm.menuNeedsUpdate(cm.menu)
        let t = titles(cm.menu)
        check(t.prefix(8) == ["Cut", "Copy", "Copy Text with Syntax Highlighting", "Paste", "Delete", "Select All", "Begin/End Select", "Begin/End Select in Column Mode"]
              && t.last == "Hide Lines", "built-in editor menu follows Notepad++'s default: \(t)")
        check(sub(cm.menu, "Style All Occurrences of Token").count == 5 && sub(cm.menu, "Clear Style").count == 6
              && sub(cm.menu, "MIME Tools") == ["Base64 Encode", "Base64 Decode"], "token-style and MIME Tools submenus")
        check(cm.menu.items.first { $0.title == "Cut" }?.target === c, "context-menu commands go to the window")

        // The user's file, in Notepad++'s format: names, numbers, renames, folders, plugin aliases; unknowns left out.
        try? fm.createDirectory(at: editorURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        func writeEditor(_ rename: String) {
            let xml = """
            <?xml version="1.0" encoding="UTF-8" ?>
            <NotepadPlus><ScintillaContextMenu>
                <Item id="0" />
                <Item MenuEntryName="Edit" MenuItemName="Select all" />
                <Item id="0" /><Item id="0" />
                <Item id="42001" ItemNameAs="\(rename)" />
                <Item FolderName="Case" MenuEntryName="Edit" MenuItemName="UPPERCASE" />
                <Item FolderName="Case" MenuEntryName="Edit" MenuItemName="lowercase" />
                <Item PluginEntryName="NppExport" PluginCommandItemName="Copy all formats to clipboard" />
                <Item MenuEntryName="Edit" MenuItemName="No Such Command" />
                <Item id="0" />
            </ScintillaContextMenu></NotepadPlus>
            """
            try? xml.write(to: editorURL, atomically: true, encoding: .utf8)
        }
        writeEditor("Snip")
        cm.menuNeedsUpdate(cm.menu)
        check(titles(cm.menu) == ["Select All", "-", "Snip", "Case", "Copy Text with Syntax Highlighting"] && sub(cm.menu, "Case") == ["UPPERCASE", "lowercase"],
              "contextMenu.xml lays out the editor menu: \(titles(cm.menu))")
        writeEditor("Cut it")
        try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: editorURL.path)
        cm.menuNeedsUpdate(cm.menu)
        check(titles(cm.menu).contains("Cut it"), "a saved change applies the next time the menu opens")

        // Tab menu file: tab commands act on the clicked tab.
        c.newDocument()
        try? """
        <NotepadPlus><TabContextMenu>
            <Item MenuEntryName="File" MenuItemName="Close" />
            <Item Command="copyFileName:#0" ItemNameAs="Name" />
            <Item FolderName="Colour" Command="applyTabColor:#1" />
        </TabContextMenu></NotepadPlus>
        """.write(to: tabURL, atomically: true, encoding: .utf8)
        let tm = c.pane.contextMenu(forTab: 0)
        check(titles(tm) == ["Close", "Name", "Colour"] && tm.items[1].representedObject as? Int == 0 && tm.items[0].representedObject as? Int == 0,
              "tabContextMenu.xml lays out the tab menu; its commands act on the clicked tab: \(titles(tm))")
        try? fm.removeItem(at: tabURL)
        check(titles(c.pane.contextMenu(forTab: 0)).first == "Close" && c.pane.contextMenu(forTab: 0).items.count > 10, "without the file, the built-in tab menu")

        // Edit Popup ContextMenu: made from the built-in menu the first time, opened in a tab.
        try? fm.removeItem(at: editorURL)
        c.editContextMenu(nil)
        let made = (try? Data(contentsOf: editorURL)).flatMap(ContextMenuFile.parse)
        check(made == ContextMenus.defaultEditor && c.current?.url?.standardizedFileURL == editorURL.standardizedFileURL,
              "Edit Popup ContextMenu writes the built-in layout and opens it")
        c.editTabContextMenu(nil)
        let tabMade = (try? Data(contentsOf: tabURL)).flatMap(ContextMenuFile.parse)
        check(tabMade?.kind == .tab && (tabMade?.entries.count ?? 0) > 10, "Edit Tab ContextMenu writes the built-in tab menu")
        try? fm.removeItem(at: tabURL)

        // Import a Notepad++ file: resolved entries become the app's commands, the rest are reported.
        let npp = dir.appendingPathComponent("npp-contextMenu.xml")
        try? """
        <NotepadPlus><ScintillaContextMenu>
            <Item MenuEntryName="Edit" MenuItemName="Copy" />
            <Item id="0" />
            <Item FolderName="Plugin commands" PluginEntryName="MIME Tools" PluginCommandItemName="Base64 Encode" />
            <Item PluginEntryName="Some Plugin" PluginCommandItemName="Do Things" />
        </ScintillaContextMenu></NotepadPlus>
        """.write(to: npp, atomically: true, encoding: .utf8)
        let report = c.importContextMenu(from: npp)
        let imported = (try? Data(contentsOf: editorURL)).flatMap(ContextMenuFile.parse)
        check(imported?.entries == [.init(command: "copyAction:#0"), .separator, .init(command: "mimeTool:#0", folder: "Plugin commands")]
              && report?.contains("Do Things") == true, "Notepad++ contextMenu.xml imports as \(AppFolders.appName) commands")
    }
}
