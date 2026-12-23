import AppKit
import ScintillaKit
import EditorCore

extension SelfTest {
    /// M8: script extensions — Extensions menu, Manage Extensions (Available / Updates / Installed), install from a
    /// file, commands with shortcuts and one Undo step, events, storage, errors, live reload, -noPlugin, the guide.
    static func extensionTests(dir: URL) {
        let recent = RecentMenuDelegate(), windows = WindowMenuDelegate()
        NSApp.mainMenu = MenuBuilder.mainMenu(appName: AppFolders.appName, recentDelegate: recent, windowDelegate: windows)
        defer { NSApp.mainMenu = nil }
        let c = MainWindowController()
        MenuBuilder.controller = c
        defer { c.window?.orderOut(nil) }
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 1000, height: 640), display: false)
        c.newDocument()
        let host = ExtensionHost.shared, s = AppState.shared.settings, fm = FileManager.default
        try? fm.removeItem(at: host.store.folder)
        defer {
            try? fm.removeItem(at: host.store.folder)
            s.disabledExtensions = []; s.extensionStorage = [:]
            host.skipAll = false
            host.reload()
        }
        host.reload()
        func titles(_ m: NSMenu?) -> [String] { m?.items.map { $0.isSeparatorItem ? "-" : $0.title } ?? [] }
        check(titles(ExtensionsMenu.menu) == ["Manage Extensions…", "Open Extensions Folder…"], "Extensions menu with nothing installed")
        check(MenuBuilder.mainMenu(appName: AppFolders.appName, recentDelegate: recent, windowDelegate: windows).items.map(\.title).suffix(3) == ["Extensions", "Window", "Help"],
              "Extensions menu sits before Window, like Notepad++'s Plugins menu")

        // Manage Extensions: the catalogue, search, install.
        let w = ExtensionsWindow.make()
        w.select(tab: .available)
        check(w.rows.map(\.package.id).sorted() == ["json-tools", "markdown-tables", "trim-on-save", "word-frequency"],
              "Available lists the extensions that come with \(AppFolders.appName)")
        check(w.footer.stringValue.contains("Catalogue: 4 extensions"), "the catalogue's size and version are shown")
        w.filter.stringValue = "json"; w.applyFilter()
        check(w.shown.count == 1 && w.selected?.package.id == "json-tools" && w.details.string.contains("Formats or compacts JSON"),
              "search filters the list; details describe the selection")
        w.installSelected()
        w.filter.stringValue = ""; w.applyFilter()
        check(host.state(of: "json-tools") == .running && w.tab == .installed && w.selected?.package.id == "json-tools", "Install loads the extension at once")
        let jsonMenu = ExtensionsMenu.menu?.item(withTitle: "JSON Tools")?.submenu
        check(titles(jsonMenu) == ["Format JSON", "Compact JSON", "Set Indent Width…", "-", "About JSON Tools…"], "the extension's commands and About item")
        let format = jsonMenu?.item(withTitle: "Format JSON")
        check(format.flatMap { Shortcuts.binding(of: $0) } == KeyBinding.parse("cmd+alt+shift+j"), "a command's default shortcut")

        // Running a command: one Undo step; errors from the script are a message.
        let original = "{\"b\":[1,2],\"a\":true}"
        c.editor.send(SCI_SETTEXT, 0, string: original)
        if let format { c.runExtensionCommand(format) }
        check(c.editor.text == "{\n  \"b\": [\n    1,\n    2\n  ],\n  \"a\": true\n}" && c.current?.language.name == "JSON",
              "Format JSON formats the document and sets the language")
        c.editor.send(SCI_UNDO)
        check(c.editor.text == original, "one Undo reverses an extension command")
        c.editor.send(SCI_SETTEXT, 0, string: "{oops")
        MainWindowController.testAlerts = []
        if let format { c.runExtensionCommand(format) }
        check(MainWindowController.testAlerts.last?.hasPrefix("JSON Tools: This isn't valid JSON") == true, "app.message shows the extension's message (recorded)")
        if let item = jsonMenu?.item(withTitle: "Set Indent Width…") { c.runExtensionCommand(item) }
        check(s.extensionStorage["json-tools"]?["indent"] == "2", "app.prompt and app.storage")

        // Shortcut Mapper › Plugin commands.
        let sm = ShortcutMapper.shared
        sm.reload(); sm.select(tab: .plugins)
        check(sm.rows.contains { $0.name == "Format JSON" && $0.category == "JSON Tools" && $0.keys == [KeyBinding.parse("cmd+alt+shift+j")!] },
              "extension commands are on the Plugin commands tab")
        sm.select(tab: .menu)
        check(!sm.rows.contains { $0.name.contains("Format JSON") }, "…and not on the Main menu tab")

        // Switching off and on, live.
        host.setEnabled("json-tools", false)
        check(host.state(of: "json-tools") == .disabled && ExtensionsMenu.menu?.item(withTitle: "JSON Tools") == nil, "switching an extension off removes its menu at once")
        host.setEnabled("json-tools", true)
        check(host.state(of: "json-tools") == .running && ExtensionsMenu.menu?.item(withTitle: "JSON Tools") != nil, "switching it on brings it back")

        // A hand-written single-file extension: selection, events, errors.
        let js = dir.appendingPathComponent("Shout.js")
        try? """
        app.addCommand('Shout', () => { app.editor.selectedText = app.editor.selectedText.toUpperCase(); });
        app.addCommand('Broken', () => { notDefinedAnywhere(); });
        app.on('open', (d) => app.storage.set('opened', d.name));
        app.on('message', (t) => app.storage.set('msg', t));
        app.on('beforeSave', () => { app.editor.text = app.editor.text + '!'; });
        """.write(to: js, atomically: true, encoding: .utf8)
        let shout = MainWindowController.installExtension(from: js)
        check(shout?.id == "Shout" && host.state(of: "Shout") == .running, "a single .js file installs as its own extension")
        let shoutMenu = ExtensionsMenu.menu?.item(withTitle: "Shout")?.submenu
        c.editor.send(SCI_SETTEXT, 0, string: "hello wörld")
        c.editor.send(SCI_SETSEL, 0, 5)
        if let item = shoutMenu?.item(withTitle: "Shout") { c.runExtensionCommand(item) }
        check(c.editor.text == "HELLO wörld" && c.editor.textRange(c.editor.selectionRange) == "HELLO", "a command replaces the selection and keeps it selected")
        MainWindowController.testAlerts = []
        if let item = shoutMenu?.item(withTitle: "Broken") { c.runExtensionCommand(item) }
        check(MainWindowController.testAlerts.last == "The extension “Shout” stopped with an error.", "a script error is named in a message")
        let file = dir.appendingPathComponent("ext-open.txt")
        try? "text".write(to: file, atomically: true, encoding: .utf8)
        if let doc = c.open(file) {
            check(s.extensionStorage["Shout"]?["opened"] == "\"ext-open.txt\"", "the open event")
            c.editor.send(SCI_SETTEXT, 0, string: "changed")
            _ = c.save(doc)
            check((try? String(contentsOf: file, encoding: .utf8)) == "changed!", "beforeSave changes are saved")
        } else { check(false, "the open event") }
        host.emit("message", text: "from the command line")
        check(s.extensionStorage["Shout"]?["msg"] == "\"from the command line\"", "-pluginMessage reaches the message event")

        // Load failures and extensions that need a newer app: one message, offering to switch off or remove.
        func make(_ name: String, manifest: String, script: String) {
            let f = host.store.folder.appendingPathComponent(name)
            try? fm.createDirectory(at: f, withIntermediateDirectories: true)
            try? manifest.write(to: f.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
            try? script.write(to: f.appendingPathComponent("main.js"), atomically: true, encoding: .utf8)
        }
        make("bad", manifest: "{\"name\": \"Bad\"}", script: "app.addCommand('x', () => {});\nfunction (")
        make("future", manifest: "{\"name\": \"Future\", \"minAppVersion\": \"999.0\"}", script: "")
        MainWindowController.testAlerts = []
        host.report(host.reload())
        if case let .failed(why) = host.state(of: "bad") { check(why.contains("line 2"), "a script that doesn't load names its line") } else { check(false, "a script that doesn't load names its line") }
        check(host.state(of: "future") == .incompatible("999.0") && ExtensionsMenu.menu?.item(withTitle: "Future") == nil, "an extension needing a newer \(AppFolders.appName) isn't loaded")
        check(MainWindowController.testAlerts.last == "The extension “Bad” couldn't be loaded.", "load problems are reported in one message")
        try? fm.removeItem(at: host.store.folder.appendingPathComponent("bad"))
        try? fm.removeItem(at: host.store.folder.appendingPathComponent("future"))

        // Editing an extension's files reloads it (the folder is watched).
        let watcher = ConfigWatcher.shared
        let oldDelay = ConfigWatcher.delay
        ConfigWatcher.delay = 0.1
        watcher.stop(); watcher.start()
        if let shout {
            let more = ((try? String(contentsOf: shout.script, encoding: .utf8)) ?? "") + "\napp.addCommand('Whisper', () => {});\n"
            try? more.write(to: shout.script, atomically: true, encoding: .utf8)
        }
        let deadline = Date().addingTimeInterval(6)
        while ExtensionsMenu.menu?.item(withTitle: "Shout")?.submenu?.item(withTitle: "Whisper") == nil && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        check(ExtensionsMenu.menu?.item(withTitle: "Shout")?.submenu?.item(withTitle: "Whisper") != nil, "saving an extension's script reloads it")
        watcher.stop(); ConfigWatcher.delay = oldDelay

        // -noPlugin.
        host.skipAll = true; host.reload()
        check(host.state(of: "json-tools") == .skipped && titles(ExtensionsMenu.menu) == ["Manage Extensions…", "Open Extensions Folder…"], "-noPlugin starts without extensions")
        host.skipAll = false; host.reload()

        // Updates: an older copy of a bundled extension.
        if let p = host.package("json-tools") {
            try? (try? String(contentsOf: p.folder.appendingPathComponent("manifest.json"), encoding: .utf8))?
                .replacingOccurrences(of: "\"version\": \"1.0\"", with: "\"version\": \"0.9\"").write(to: p.folder.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        }
        host.reload()
        w.select(tab: .updates)
        check(w.rows.map(\.package.id) == ["json-tools"] && w.tabs.label(forSegment: 1) == "Updates (1)", "Updates lists a newer bundled copy")
        w.select(id: "json-tools"); w.updateSelected()
        check(host.package("json-tools")?.manifest.version == "1.0" && host.state(of: "json-tools") == .running, "Update installs and loads the newer copy")

        // The other bundled extensions.
        w.select(tab: .available)
        for id in ["word-frequency", "markdown-tables", "trim-on-save"] { w.select(id: id); w.installSelected(); w.select(tab: .available) }
        c.newDocument()
        c.editor.send(SCI_SETTEXT, 0, string: "b a b")
        if let item = ExtensionsMenu.menu?.item(withTitle: "Word Frequency")?.submenu?.item(withTitle: "Count Words") { c.runExtensionCommand(item) }
        check(c.editor.text.contains("3 (2 different)") && c.editor.text.contains("2  b\n1  a"), "Word Frequency lists words in a new document")
        c.newDocument()
        c.editor.send(SCI_SETTEXT, 0, string: "| a | bb |\n|---|:-:|\n| ccc | d |\n")
        if let item = ExtensionsMenu.menu?.item(withTitle: "Markdown Table Formatter")?.submenu?.item(withTitle: "Format Table") { c.runExtensionCommand(item) }
        check(c.editor.text == "| a   | bb  |\n| --- | :-: |\n| ccc |  d  |\n", "Markdown Table Formatter lines up the columns")

        // Remove (asks; in the self-test the folder is deleted instead of trashed).
        w.select(tab: .installed); w.select(id: "Shout")
        MainWindowController.testAlerts = []
        w.removeSelected()
        check(MainWindowController.testAlerts.last == "Remove the extension “Shout”?" && host.package("Shout") == nil
              && ExtensionsMenu.menu?.item(withTitle: "Shout") == nil, "Remove asks, then unloads and deletes the extension")

        // Folder, guide.
        c.openExtensionsFolder(nil)
        check(SystemOpen.requests.last?.standardizedFileURL == host.store.folder.standardizedFileURL, "Open Extensions Folder reveals it (recorded)")
        c.showExtensionGuide(nil)
        check(c.editor.text.hasPrefix("# Writing extensions") && c.current?.isModified == false,
              "Help › Writing Extensions opens the guide with nothing to save")
    }
}
