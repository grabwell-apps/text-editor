import AppKit
import ScintillaKit
import EditorCore

extension SelfTest {
    /// M5: Settings menu, the UDL window and our UDL lexer, the Style Configurator, Dark Mode.
    static func styleTests(dir: URL) {
        let app = AppState.shared
        let c = MainWindowController()
        MenuBuilder.controller = c
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 1200, height: 760), display: false)
        c.newDocument()

        // "Go to settings" points at the setting's control on its Preferences page.
        let prefsWindow = PreferencesWindowController.shared
        var unpointed: [String] = []
        for (id, label) in StyleConfigurator.settingLabels {
            guard let g = GlobalStyle.named(id) else { unpointed.append(id); continue }
            StyleConfigurator.openSettings(for: g)
            let ok = prefsWindow.currentPage == g.settingsPage && prefsWindow.pointedAt.map { v in
                (v as? GroupBox)?.titleLabel.stringValue == label || (v as? NSButton)?.title == label
                    || (v as? NSTextField)?.stringValue == label } == true
            if !ok { unpointed.append(id) }
        }
        prefsWindow.window?.orderOut(nil)
        check(unpointed.isEmpty, "Go to settings finds the control for every mapped global style (missing: \(unpointed.sorted()))")

        // Menus.
        let menu = MenuBuilder.mainMenu(appName: AppFolders.appName, recentDelegate: RecentMenuDelegate(), windowDelegate: WindowMenuDelegate())
        let titles = menu.items.map(\.title)
        check(titles.firstIndex(of: "Settings") == titles.firstIndex(of: "Language").map { $0 + 1 }, "Settings menu comes after Language")
        let settingsTitles = menu.items.first { $0.title == "Settings" }?.submenu?.items.map(\.title) ?? []
        check(settingsTitles.starts(with: ["Preferences…", "Style Configurator…", "Shortcut Mapper…", "Import"]), "Settings menu: Preferences, Style Configurator, Shortcut Mapper, Import")
        check(menu.items[0].submenu?.items.contains { $0.title == "Settings…" && $0.keyEquivalent == "," } == true, "⌘, opens Preferences")
        let udlMenu = menu.items.first { $0.title == "Language" }?.submenu?.items.first { $0.title == "User Defined Language" }?.submenu
        check(udlMenu?.items.map(\.title).first == "Define your language…", "Language › User Defined Language submenu")

        // UDL window, docked so nothing appears on screen.
        let dp = c.dock.panel(PanelID.udl)!
        check(dp.side == .float, "the UDL window floats by default")
        dp.side = .right
        c.dock.show(PanelID.udl)
        let u = dp.content as! UDLPanel
        u.sideChanged()
        check(c.dock.isVisible(PanelID.udl), "Define your language… shows the UDL window")
        let probe = NSMenuItem(title: "", action: #selector(MainWindowController.toggleUDLWindow(_:)), keyEquivalent: "")
        _ = c.validateMenuItem(probe)
        check(probe.state == .on, "Define your language… is ticked while the window is shown")
        check(u.popup.itemTitles.first == UDLPanel.templateTitle && u.selectedName == nil, "the pulldown starts on the unnamed User Defined Language")
        check(u.create(named: "Toy", copy: false) == .ok && u.selectedName == "Toy", "Create new… makes and selects a language")
        check(u.create(named: "Toy", copy: false) == .error(UDLPanel.nameTaken), "a taken name gives the UDL Error")
        check(app.catalog.language(id: "udl:Toy") != nil, "the new language is in the Language list")
        u.edit { l in
            l.extensions = "toy"
            l.keywords[0] = "begin end"
            l.lineCommentOpen = "//"
            l.operators1 = "+ -"
            l.delimiters[0] = .init(open: "\"", escape: "\\", close: "\"")
            l.foldCode1 = ["{", "", "}"]
            l.commentOpen = "/*"; l.commentClose = "*/"
        }
        let toy = dir.appendingPathComponent("sample.toy")
        try! Data("begin x = 12 + 3 // note\n\"s\\\"q\" end\n{\n  a /* c */\n}\n".utf8).write(to: toy)
        c.open(toy)
        check(c.current?.language.id == "udl:Toy", "a file with the UDL's extension opens in it")
        let v = c.editor
        func style(at needle: String, _ extra: Int = 0) -> Int {
            v.send(SCI_COLOURISE, 0, -1)
            guard let r = v.text.range(of: needle) else { return -1 }
            return v.send(SCI_GETSTYLEAT, v.text.utf8.distance(from: v.text.startIndex, to: r.lowerBound) + extra)
        }
        check(style(at: "begin") == 4 && style(at: "end") == 4, "keywords take the Keywords 1 style")
        check(style(at: "12") == 3, "numbers take the Numbers style")
        check(style(at: "+") == 12, "Operators 1 take the Operators style")
        check(style(at: "// note") == 2 && style(at: "note") == 2, "a line comment runs to the end of the line")
        check(style(at: "\"s") == 16 && style(at: "q\"") == 16, "a delimiter with an escaped close stays one string")
        check(style(at: "/* c") == 1 && style(at: "c */", 3) == 1, "block comments")
        check(style(at: "x =") == 0, "other words keep the default style")
        let braceLine = v.send(SCI_LINEFROMPOSITION, v.text.utf8.distance(from: v.text.startIndex, to: v.text.range(of: "{")!.lowerBound))
        check(v.send(SCI_GETFOLDLEVEL, braceLine) & Int(SC_FOLDLEVELHEADERFLAG) != 0, "Folding in code 1 makes a fold point")
        u.edit { $0.keywords[1] = "x" }
        check(style(at: "x =") == 5, "a change in the UDL window restyles open documents at once")
        u.edit { $0.styles[4].fg = 0xC03030; $0.styles[4].fgInherit = false; $0.styles[4].bold = true }
        check(v.send(SCI_STYLEGETFORE, 4) == sciColor(0xC03030) && v.send(SCI_STYLEGETBOLD, 4) == 1, "Styler colours and bold apply")
        check(v.send(SCI_STYLEGETBACK, 4) == v.send(SCI_STYLEGETBACK, Int(STYLE_DEFAULT)), "a transparent background comes from the default style")
        let sheet = UDLStylerSheet(style: 1, value: u.current.styles[1], theme: c.theme, defaults: u.current.styles[0])
        check(sheet.nesting.allSatisfy(\.isEnabled), "the Styler offers nesting for comments")
        let kwSheet = UDLStylerSheet(style: 4, value: u.current.styles[4], theme: c.theme, defaults: u.current.styles[0])
        check(kwSheet.nesting.allSatisfy { !$0.isEnabled } && kwSheet.result == u.current.styles[4], "nesting is greyed for keywords; OK keeps values")
        func saved() -> String { (try? String(contentsOf: Themes.shared.udls.mainFile, encoding: .utf8)) ?? "" }
        wait(3) { saved().contains("ext=\"toy\"") }
        check(saved().contains("name=\"Toy\"") && saved().contains("ext=\"toy\""), "named languages are saved automatically")
        check(u.rename(to: "Toy Two") == .ok && c.current?.language.id == "udl:Toy Two", "Rename carries open documents along")
        let exported = dir.appendingPathComponent("toy-export.xml")
        check(u.export(to: exported) && ((try? UserLanguage.read(xml: Data(contentsOf: exported)))?.first?.name == "Toy Two"), "Export writes the language")
        u.removeCurrent()
        check(app.catalog.language(id: "udl:Toy Two") == nil && c.current?.language.id == Themes.templateID,
              "Remove falls back to the unnamed User-Defined language")
        check(u.importFiles([exported]) && Themes.shared.udls.language(named: "Toy Two") != nil, "Import brings it back")
        u.select("Toy Two")
        check(u.popup.titleOfSelectedItem == "Toy Two", "the pulldown chooses a language")
        c.dock.toggleFloat(PanelID.udl)
        c.dock.hide(PanelID.udl)
        dp.side = .right; dp.lastDocked = .right
        check(!c.dock.isVisible(PanelID.udl), "the UDL window closes")

        // Style Configurator (not shown on screen).
        let sc = StyleConfigurator.shared
        let py = dir.appendingPathComponent("theme.py")
        try! Data("# comment\nimport os\n".utf8).write(to: py)
        c.open(py)
        sc.beginEditing()
        check(sc.languageRows.first == StyleConfigurator.globalStylesRow && sc.languageRows.last == StyleConfigurator.searchResultRow
              && sc.languageRows.contains("Python"), "Language list: Global Styles, the languages, Search result")
        check(sc.themePopup.itemTitles.first == "Default" && sc.themePopup.itemTitles.count >= 8, "the theme chooser lists our themes")
        sc.select(language: StyleConfigurator.globalStylesRow, style: "default")
        sc.fg.inherited = false; sc.fg.rgb = 0x123456
        sc.controlsChanged()
        check(sc.isModified && Themes.shared.preview != nil, "a change marks the theme modified")
        check(c.editor.send(SCI_STYLEGETFORE, Int(STYLE_DEFAULT)) == sciColor(0x123456), "changes preview live in the editor")
        sc.revert()
        check(!sc.isModified && Themes.shared.preview == nil && c.editor.send(SCI_STYLEGETFORE, Int(STYLE_DEFAULT)) != sciColor(0x123456),
              "Cancel puts the styles back")
        let pyLang = app.catalog.language(id: "python")!
        check(sc.keywordSetNames(pyLang).count >= 2, "keyword sets come from the lexer's descriptions")
        sc.select(language: "Python")
        sc.userExt.stringValue = "pyx2"
        sc.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: sc.userExt))
        check(app.catalog.detect(fileName: "a.pyx2", firstLine: "").id == "python", "User ext. opens files with that extension")
        sc.bold.state = sc.bold.state == .on ? .off : .on
        sc.controlsChanged()
        check(sc.work.languages["python"]?.isEmpty == false, "a language style can be changed")
        check(sc.save() && Themes.shared.store.isModifiedBundled(sc.work.name), "Save writes the user's copy of the theme")
        check(FileManager.default.fileExists(atPath: Themes.shared.store.userFolder.appendingPathComponent(sc.work.name + ".json").path),
              "the copy is in the themes folder")
        sc.reset()
        check(!Themes.shared.store.isModifiedBundled(sc.work.name) && app.catalog.detect(fileName: "a.pyx2", firstLine: "").id != "python",
              "Reset brings back the shipped theme")
        let light = Themes.shared.themeName(dark: false)
        sc.switchTheme(to: "Solarized Light")
        let solar = Themes.shared.store.theme(named: "Solarized Light")!
        check(Themes.shared.themeName(dark: false) == "Solarized Light" || Themes.shared.themeName(dark: true) == "Solarized Light",
              "choosing a theme makes it the theme for this appearance")
        check(c.editor.send(SCI_STYLEGETBACK, Int(STYLE_DEFAULT)) == sciColor(solar.defaultStyle.bg), "the editor takes the new theme at once")
        sc.select(language: StyleConfigurator.searchResultRow, style: "4")
        sc.fg.inherited = false; sc.fg.rgb = 0x00AA00
        sc.controlsChanged()
        check(c.resultsPanel.view.send(SCI_STYLEGETFORE, SearchResultsPanel.Style.match) == sciColor(0x00AA00), "Search result styles reach the results panel")
        sc.revert()
        sc.switchTheme(to: light)

        // Dark Mode.
        let prefs = PreferencesWindowController.shared
        prefs.select("Dark Mode")
        prefs.load()
        prefs.modeRadios[1].performClick(nil)
        check(app.settings.appearanceMode == 1 && NSApp.appearance?.name == .darkAqua, "Dark mode switches the app to dark")
        c.applyLook()
        let dark = Themes.shared.store.theme(named: Themes.shared.themeName(dark: true))!
        check(c.editor.send(SCI_STYLEGETBACK, Int(STYLE_DEFAULT)) == sciColor(dark.defaultStyle.bg), "dark mode uses the dark theme")
        prefs.setTone(3)
        let tone = Themes.shared.tone(for: NSAppearance(named: .darkAqua)!)
        check(tone?.colors == ToneColors.preset(3), "a tone colours our own surfaces")
        check(TabLook(NSAppearance(named: .darkAqua)!).bar == tone?.control, "the tab bar takes the tone")
        check(prefs.toneRadios.allSatisfy(\.isEnabled), "tones are enabled in dark mode")
        prefs.setTone(7)
        prefs.resetCustom(to: 5)
        check(Themes.shared.customToneColors == ToneColors.preset(5) && prefs.toneWells.allSatisfy(\.isEnabled), "Reset copies a tone into Customized")
        prefs.modeRadios[0].performClick(nil)
        check(NSApp.appearance?.name == .aqua && Themes.shared.tone(for: NSApp.effectiveAppearance) == nil, "Light mode has no tone")
        prefs.modeRadios[2].performClick(nil)
        check(NSApp.appearance == nil, "Follow macOS")
    }
}
