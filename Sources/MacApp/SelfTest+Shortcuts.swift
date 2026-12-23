import AppKit
import ScintillaKit
import EditorCore

extension SelfTest {
    /// M6 part 2: the Shortcut Mapper, changed shortcuts in menus and editors, and shortcuts.xml import.
    static func shortcutTests(dir: URL) {
        let c = MainWindowController()
        MenuBuilder.controller = c
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 1200, height: 760), display: false)
        c.newDocument()
        let users = c.macros.users
        let savedMacros = users.macros, savedCommands = users.runCommands
        let recent = RecentMenuDelegate(), windows = WindowMenuDelegate()
        NSApp.mainMenu = MenuBuilder.mainMenu(appName: AppFolders.appName, recentDelegate: recent, windowDelegate: windows)
        Shortcuts.applyMenus()
        let cm = KeyMods.command, sh = KeyMods.shift, op = KeyMods.option, ct = KeyMods.control
        func item(_ id: String) -> NSMenuItem? { Shortcuts.menuCommands(NSApp.mainMenu, fill: true).first { $0.id == id }?.item }

        // Menu commands.
        let cmds = Shortcuts.menuCommands(NSApp.mainMenu, fill: true)
        check(cmds.count > 400 && Set(cmds.map(\.id)).count == cmds.count, "Main menu tab lists every menu command once (\(cmds.count))")
        check(cmds.first { $0.id == "newDocumentAction:#0" }.map { $0.category == "File" && Shortcuts.binding(of: $0.item) == KeyBinding(key: "n", modifiers: cm) } == true,
              "File › New is listed with ⌘N")
        check(cmds.contains { $0.id == "sortTabs:#0" }, "Window menu commands are listed too")
        check(!cmds.contains { $0.item.action == #selector(MainWindowController.runSavedMacro(_:)) }, "saved macros have their own tab")
        let settings = NSApp.mainMenu?.items.first { $0.title == "Settings" }?.submenu?.items.map(\.title) ?? []
        check(settings.starts(with: ["Preferences…", "Style Configurator…", "Shortcut Mapper…", "Import"]), "Settings › Shortcut Mapper…")
        let macroTitles = NSApp.mainMenu?.items.first { $0.title == "Macro" }?.submenu?.items.map(\.title) ?? []
        let runTitles = NSApp.mainMenu?.items.first { $0.title == "Run" }?.submenu?.items.map(\.title) ?? []
        check(macroTitles.contains("Modify Shortcut/Delete Macro…") && runTitles.contains("Modify Shortcut/Delete Command…"),
              "Macro and Run menus open the mapper")

        // The window.
        let m = ShortcutMapper.shared
        m.main = c
        m.reload(); m.select(tab: .menu)
        let red = m.rows.indices.filter { !m.conflicts(row: $0).isEmpty }
        check(red.isEmpty, "no shortcut conflicts out of the box" + (red.isEmpty ? "" : ": " + red.prefix(6).map { m.rows[$0].name }.joined(separator: ", ")))
        guard let newRow = m.rows.firstIndex(where: { $0.ref == .menu("newDocumentAction:#0") }),
              let openRow = m.rows.firstIndex(where: { $0.ref == .menu("openDocumentAction:#0") }) else { check(false, "New and Open rows"); return }
        let alt = KeyBinding(key: "n", modifiers: cm | op | sh)
        m.change(row: newRow, keys: [alt])
        check(item("newDocumentAction:#0").flatMap(Shortcuts.binding) == alt, "a new shortcut reaches the menu at once")
        check(KeyBindingFile.read(from: Shortcuts.fileURL)?.menu["newDocumentAction:#0"]?.key == alt, "…and is saved in keyBindings.json")
        m.change(row: openRow, keys: [alt])
        check(item("openDocumentAction:#0").flatMap(Shortcuts.binding) == alt && item("newDocumentAction:#0")?.keyEquivalent == "",
              "a shortcut another command has moves to the new one")
        check(m.conflicts(row: openRow).isEmpty && m.rows[newRow].keys.isEmpty, "…so no conflict is left")
        m.select(row: openRow); m.clearSelected()
        check(item("openDocumentAction:#0")?.keyEquivalent == "", "Clear removes the shortcut")
        check(Shortcuts.file.menu["openDocumentAction:#0"].map { $0.key == nil } == true, "a cleared default is remembered as cleared")
        m.change(row: openRow, keys: [KeyBinding(key: "o", modifiers: cm)])
        check(Shortcuts.file.menu["openDocumentAction:#0"] == nil, "going back to the default stores nothing")
        m.change(row: newRow, keys: [alt])

        Shortcuts.setMenu("setLanguageAction:#0@python", KeyBinding(key: "p", modifiers: cm | ct))
        MenuBuilder.rebuildLanguageMenu()
        check(item("setLanguageAction:#0@python").flatMap(Shortcuts.binding) == KeyBinding(key: "p", modifiers: cm | ct), "shortcuts survive a menu rebuild")
        m.filter.stringValue = "trailing"; m.applyFilter()
        check(!m.shown.isEmpty && m.shown.allSatisfy { m.rows[$0].name.lowercased().contains("trailing") }, "Filter narrows the list")
        m.filter.stringValue = ""; m.applyFilter()

        // Macros and Run commands.
        m.select(tab: .macros)
        check(m.rows.count == users.macros.count, "Macros tab lists the saved macros")
        m.change(row: 0, name: "Trim and Save", keys: [KeyBinding(key: "9", modifiers: cm | ct | op)])
        let macroItem = NSApp.mainMenu?.items.first { $0.title == "Macro" }?.submenu?.items.first { $0.title == "Trim and Save" }
        check(users.macros[0].name == "Trim and Save" && macroItem?.keyEquivalent == "9", "a macro can be renamed and given a shortcut")
        m.select(tab: .run)
        let runCount = m.rows.count
        m.select(row: 0); m.deleteSelected(confirm: false)
        check(users.runCommands.count == runCount - 1 && m.rows.count == runCount - 1, "Delete removes a Run command")
        m.select(tab: .plugins)
        check(m.rows.isEmpty && m.message.stringValue.contains("Main menu"), "Plugin commands tab points to the Main menu tab")

        // Editor commands.
        let undo = EditorKeyCommands.command(message: 2176)!
        check(!Shortcuts.editorDefaults(undo).contains { $0.same(as: KeyBinding(key: "z", modifiers: cm)) }, "editor keys a menu takes are left out")
        m.select(tab: .editor)
        check(m.rows.count == EditorKeyCommands.all.count, "Scintilla commands tab lists the editor commands")
        let dup = EditorKeyCommands.all.firstIndex { $0.name == "SCI_LINEDUPLICATE" }!
        m.change(row: dup, keys: [KeyBinding(key: "d", modifiers: ct | sh), KeyBinding(key: "d", modifiers: ct | op)])
        check(Shortcuts.file.editor["SCI_LINEDUPLICATE"]?.count == 2 && m.rows[dup].keys.count == 2, "an editor command takes several shortcuts")
        let lineUp = EditorKeyCommands.all.firstIndex { $0.name == "SCI_LINEUP" }!
        m.change(row: lineUp, keys: [KeyBinding(key: SpecialKey.up, modifiers: 0), KeyBinding(key: "d", modifiers: ct | op)])
        check(m.rows[dup].keys == [KeyBinding(key: "d", modifiers: ct | sh)] && m.conflicts(row: lineUp).isEmpty, "an editor key moves between editor commands")
        m.change(row: lineUp, keys: [KeyBinding(key: SpecialKey.up, modifiers: 0)])
        check(Shortcuts.file.editor["SCI_LINEUP"] == nil, "back to the default stores nothing")
        c.editor.send(SCI_SETTEXT, 0, string: "one\n"); c.editor.send(SCI_GOTOPOS, 0)
        c.editor.send(SCI_LINEDUPLICATE)
        check(c.editor.text == "one\none\n", "the editor still runs the command")

        // The sheet.
        let sheet = ShortcutSheet(name: "X", keys: [], nameEditable: false, multiple: false, defaults: []) { k in
            m.conflicts(for: k, except: nil)
        }
        sheet.recorder.key = alt
        check(sheet.status.stringValue.hasPrefix("CONFLICT FOUND!") && sheet.status.stringValue.contains("New"), "the sheet warns of a conflict")
        sheet.recorder.key = KeyBinding(key: "a", modifiers: op)
        check(sheet.status.stringValue.contains("need ⌘ or ⌃"), "the sheet refuses ⌥ with a letter")
        let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0, windowNumber: 0, context: nil,
                                  characters: "K", charactersIgnoringModifiers: "K", isARepeat: false, keyCode: 40)!
        check(KeyRecorder.binding(from: ev) == KeyBinding(key: "k", modifiers: cm | sh), "the recorder reads ⇧⌘K")

        // Import a Notepad++ shortcuts.xml.
        let xml = """
        <?xml version="1.0" encoding="UTF-8" ?>
        <NotepadPlus>
            <InternalCommands>
                <Shortcut id="41002" Ctrl="yes" Alt="yes" Shift="no" Key="79" />
                <Shortcut id="99999" Ctrl="yes" Alt="no" Shift="no" Key="81" />
            </InternalCommands>
            <Macros>
                <Macro name="Upper line" Ctrl="yes" Alt="no" Shift="yes" Key="85">
                    <Action type="0" message="2013" wParam="0" lParam="0" sParam="" />
                    <Action type="2" message="0" wParam="42016" lParam="0" sParam="" />
                </Macro>
                <Macro name="Searchy" Ctrl="no" Alt="no" Shift="no" Key="0">
                    <Action type="3" message="1601" wParam="0" lParam="0" sParam="x" />
                </Macro>
            </Macros>
            <UserDefinedCommands>
                <Command name="Echo" Ctrl="no" Alt="no" Shift="no" Key="0">echo $(FILE_NAME)</Command>
            </UserDefinedCommands>
            <ScintillaKeys>
                <ScintKey ScintID="2469" menuCmdID="0" Ctrl="yes" Alt="yes" Shift="no" Key="68" />
            </ScintillaKeys>
        </NotepadPlus>
        """
        let xmlURL = dir.appendingPathComponent("shortcuts.xml")
        try? xml.write(to: xmlURL, atomically: true, encoding: .utf8)
        let r = Shortcuts.importNpp(xmlURL, users: users)
        check(r == Shortcuts.ImportReport(menu: 1, macros: 1, commands: 1, editor: 1, skippedMenu: 1, skippedMacros: ["Searchy"], skippedKeys: 0),
              "shortcuts.xml import counts what it took and skipped")
        check(item("openDocumentAction:#0").flatMap(Shortcuts.binding) == KeyBinding(key: "o", modifiers: cm | op), "imported menu shortcut (Ctrl+Alt+O → ⌥⌘O)")
        check(users.macros.last.map { $0.name == "Upper line" && $0.key == KeyBinding(key: "u", modifiers: cm | sh)
            && $0.steps == [.editor(message: 2013, wParam: 0, lParam: 0, text: nil), .command("convertCase:", tag: 0)] } == true,
              "imported macro runs the app's own commands")
        check(users.runCommands.last?.command == "echo $(FILE_NAME)", "imported Run command")
        check(Shortcuts.file.editor["SCI_SELECTIONDUPLICATE"] == [KeyBinding(key: "d", modifiers: cm | op)], "imported editor key")
        check(users.isTrusted, "imported macros and commands are trusted (the user chose the file)")
        c.editor.send(SCI_SETTEXT, 0, string: "abc\n"); c.editor.send(SCI_GOTOPOS, 2)
        c.macros.playSaved(users.macros.count - 1)
        check(c.editor.text == "ABC\n", "the imported macro plays: \(c.editor.text)")

        // Clean up.
        Shortcuts.resetAll()
        users.macros = savedMacros; users.runCommands = savedCommands
        check(!FileManager.default.fileExists(atPath: Shortcuts.fileURL.path) && item("newDocumentAction:#0")?.keyEquivalent == "n",
              "resetting restores the defaults")
        NSApp.mainMenu = nil
        withExtendedLifetime((recent, windows)) {}
    }
}
