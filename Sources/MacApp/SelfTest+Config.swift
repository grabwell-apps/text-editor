import AppKit
import EditorCore

extension SelfTest {
    /// M7 part 7: diagnostic log, Reset All Settings, hand-edited settings files picked up while running, load
    /// failures naming the line, model files for new users.
    static func configTests(dir: URL) {
        let app = AppState.shared, s = app.settings
        let saved = s.defaults.dictionaryRepresentation()
        defer {
            for (k, v) in saved { s.defaults.set(v, forKey: k) }
            DiagnosticLog.detailed = false
        }
        let prefs = PreferencesWindowController.shared
        guard let misc = prefs.page("MISC.") else { check(false, "MISC. page"); return }

        // Diagnostic log: errors always, details only with the setting on.
        try? FileManager.default.removeItem(at: DiagnosticLog.folder)
        DiagnosticLog.error("selftest", "an error line")
        DiagnosticLog.detail("selftest", "a hidden detail")
        s.diagnosticLogging = true
        DiagnosticLog.detail("selftest", "a shown detail")
        DiagnosticLog.flush()
        let log = (try? String(contentsOf: DiagnosticLog.file, encoding: .utf8)) ?? ""
        check(log.contains("ERROR [selftest] an error line") && !log.contains("hidden detail") && log.contains("INFO [selftest] a shown detail"),
              "diagnostic log: errors always, details with the setting on")
        check(button(misc, "Write a diagnostic log")?.state == .on || { prefs.form.refresh(); return button(misc, "Write a diagnostic log")?.state == .on }(),
              "MISC.: Write a diagnostic log check")
        button(misc, "Show Log Folder")?.performClick(nil)
        check(SystemOpen.requests.last?.standardizedFileURL == DiagnosticLog.folder.standardizedFileURL, "MISC.: Show Log Folder reveals the log folder (recorded)")
        check(DebugInfo.text().contains("Log folder"), "Debug Info lists the log folder")

        // Reset All Settings…: preferences back to defaults, the user's work kept.
        s.muteSounds = true
        s.recentFiles = ["/tmp/kept.txt"]
        MainWindowController.testAlerts = []
        button(misc, "Reset All Settings…")?.performClick(nil)
        check(MainWindowController.testAlerts.last == PreferencesWindowController.resetQuestion, "Reset All Settings asks first")
        check(!s.muteSounds && !s.diagnosticLogging && !DiagnosticLog.detailed, "Reset All Settings: preferences back to defaults")
        check(s.recentFiles == ["/tmp/kept.txt"], "Reset All Settings keeps the recent-files list")

        // Hand edits picked up while running (FSEvents, then a short wait).
        let w = ConfigWatcher.shared
        let oldDelay = ConfigWatcher.delay
        ConfigWatcher.delay = 0.1
        w.stop(); w.start()
        defer { w.stop(); ConfigWatcher.delay = oldDelay }
        let themesDir = AppFolders.userData.appendingPathComponent("themes")
        try? FileManager.default.createDirectory(at: themesDir, withIntermediateDirectories: true)
        var t = Themes.shared.data(named: ThemeStore.defaultLight, dark: false)
        t.name = "Hand Made"
        let handTheme = themesDir.appendingPathComponent("Hand Made.json")
        try? JSONEncoder().encode(t).write(to: handTheme)
        let broken = themesDir.appendingPathComponent("broken.xml")
        try? "<NotepadPlus>\n<LexerStyles>\n</Lexer>\n</NotepadPlus>\n".write(to: broken, atomically: true, encoding: .utf8)
        MainWindowController.testAlerts = []
        let deadline = Date().addingTimeInterval(6)
        while !w.lastReloaded.contains(.themes) && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        check(Themes.shared.store.names.contains("Hand Made"), "a theme file added by hand appears without relaunching")
        check(MainWindowController.testAlerts.contains { $0.contains("broken.xml") && $0.contains("line 3") },
              "a broken theme file is named with the line of the problem")
        DiagnosticLog.flush()
        check(((try? String(contentsOf: DiagnosticLog.file, encoding: .utf8)) ?? "").contains("ERROR [config] load"), "load failures go to the log")
        try? FileManager.default.removeItem(at: broken)
        try? FileManager.default.removeItem(at: handTheme)
        w.check()
        check(!Themes.shared.store.names.contains("Hand Made"), "a theme file removed by hand disappears")

        // Key bindings edited by hand.
        var keys = Shortcuts.file
        keys.editor["SCI_PARAUP"] = []
        try? keys.write(to: Shortcuts.fileURL)
        check(w.check().contains(.keys) && Shortcuts.file.editor["SCI_PARAUP"] == [], "keyBindings.json edited by hand is applied")
        Shortcuts.resetAll()
        w.check()

        // A user language added by hand; our own save doesn't count as a change.
        let udlDir = AppFolders.userData.appendingPathComponent("userDefineLangs")
        try? FileManager.default.createDirectory(at: udlDir, withIntermediateDirectories: true)
        let handUDL = udlDir.appendingPathComponent("HandLang.xml")
        try? UserLanguage.xml([UserLanguage(name: "HandLang")]).write(to: handUDL)
        let reloadedUDL = w.check().contains(.languages)
        check(reloadedUDL && Themes.shared.udls.language(named: "HandLang") != nil
              && app.catalog.userLanguages.contains { $0.name == "HandLang" }, "a user language added by hand is in the Language menu")
        Themes.shared.saveUDLsNow()
        check(!w.check().contains(.languages), "its own save isn't reloaded")
        try? FileManager.default.removeItem(at: handUDL)
        w.check()
        check(Themes.shared.udls.language(named: "HandLang") == nil, "a user language removed by hand goes away")

        // Model files for new users.
        let model = dir.appendingPathComponent("model"), user = dir.appendingPathComponent("model-user")
        try? FileManager.default.createDirectory(at: model.appendingPathComponent("themes"), withIntermediateDirectories: true)
        try? "{}".write(to: model.appendingPathComponent("themes/Office.json"), atomically: true, encoding: .utf8)
        try? "x".write(to: model.appendingPathComponent("contextMenu.xml"), atomically: true, encoding: .utf8)
        (["muteSounds": true] as NSDictionary).write(to: model.appendingPathComponent(ModelSettings.plistName), atomically: true)
        let copied = ModelSettings.copyMissingFiles(into: user, from: [model])
        check(Set(copied) == ["themes/Office.json", "contextMenu.xml"] && ModelSettings.copyMissingFiles(into: user, from: [model]).isEmpty,
              "model files are copied once, never over the user's own")
        let suite = UserDefaults(suiteName: "nw.selftest.model")!
        ModelSettings.registerDefaults(in: suite, from: [model])
        check(EditorSettings(defaults: suite).muteSounds, "DefaultSettings.plist values are the defaults")
        suite.removePersistentDomain(forName: "nw.selftest.model")
    }
}
