import AppKit
import ScintillaKit
import EditorCore

extension SelfTest {
    /// M9: interface text through the String Catalog; a translation (made up here) reaches menus, messages,
    /// Preferences and the reading of contextMenu.xml (whose names stay English); -L picks the language.
    static func localizationTests(dir: URL) {
        // Keys as the catalog has them.
        let name = "x.xml"
        check(UIText(stringLiteral: "Save All").key == "Save All" && UIText("Load \(name) failed").key == "Load %@ failed"
              && UIText("100% sure").key == "100%% sure" && L("100% sure") == "100% sure", "interface text keys: %@ for values, %% for a percent sign")

        // A made-up French translation in its own .lproj.
        let folder = dir.appendingPathComponent("l10n")
        let lproj = folder.appendingPathComponent("fr.lproj")
        try? FileManager.default.createDirectory(at: lproj, withIntermediateDirectories: true)
        let fr = ["Search": "Recherche", "Edit": "Édition", "Language": "Langage", "Macro": "Macro (fr)", "Select All": "Tout sélectionner",
                  "Start Recording": "Démarrer l'enregistrement", "Load %@ failed": "Échec du chargement de %@", "Same as macOS": "Comme macOS",
                  "Preferences": "Réglages", "General": "Général", "Hide": "Masquer"]
        let strings = fr.map { "\"\($0.key.replacingOccurrences(of: "\"", with: "\\\""))\" = \"\($0.value.replacingOccurrences(of: "\"", with: "\\\""))\";" }.joined(separator: "\n")
        try? strings.write(to: lproj.appendingPathComponent("Localizable.strings"), atomically: true, encoding: .utf8)
        check(!Localization.select("de", in: [folder]) && Localization.select("fr", in: [folder]) && Localization.language == "fr",
              "-L picks a language \(AppFolders.appName) has text for (and only those)")
        check(Localization.available(in: [folder]) == ["en", "fr"], "the available languages are the compiled ones plus English")
        defer { Localization.select(nil); NSApp.mainMenu = nil }

        check(L("Load \(name) failed") == "Échec du chargement de x.xml", "a translated message with a value in it")
        let recent = RecentMenuDelegate(), windows = WindowMenuDelegate()
        NSApp.mainMenu = MenuBuilder.mainMenu(appName: AppFolders.appName, recentDelegate: recent, windowDelegate: windows)
        let menu = NSApp.mainMenu!
        check(menu.item(english: "Search")?.title == "Recherche" && menu.item(english: "Language")?.title == "Langage",
              "menus show the translation and are still found by their English names")
        let macro = menu.item(english: "Macro")?.submenu
        check(macro?.items.contains { $0.title == "Démarrer l'enregistrement" && $0.englishTitle == "Start Recording" } == true,
              "menu items keep their English title for code and files")
        let commands = Shortcuts.menuCommands(menu)
        check(commands.contains { $0.englishName == "Select All" && $0.englishCategory == "Edit" && $0.category == "Édition" },
              "Shortcut Mapper lists translated names; ids and English names stay the same")

        // contextMenu.xml uses Notepad++'s English names: still read correctly with a translated interface.
        let c = MainWindowController()
        MenuBuilder.controller = c
        defer { c.window?.orderOut(nil) }
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 1000, height: 640), display: false)
        c.newDocument()
        let url = ContextMenus.url(.editor)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? "<NotepadPlus><ScintillaContextMenu><Item MenuEntryName=\"Edit\" MenuItemName=\"Select all\" /></ScintillaContextMenu></NotepadPlus>"
            .write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        c.contextMenu.menuNeedsUpdate(c.contextMenu.menu)
        check(c.contextMenu.menu.items.map(\.title) == ["Tout sélectionner"], "contextMenu.xml's English names find the translated items")

        // Preferences › General.
        let prefs = PreferencesWindowController.shared
        prefs.forgetPages()
        defer { prefs.forgetPages() }
        if let general = prefs.page("General"), let pop = find(general, NSPopUpButton.self, { $0.accessibilityLabel() == "Interface language" }) {
            check(pop.itemTitles.first == "Comme macOS" && pop.itemTitles.count == 3, "Preferences › General › Localization lists the languages")
        } else { check(false, "Preferences › General › Localization lists the languages") }
        withExtendedLifetime((recent, windows)) {}
    }
}
