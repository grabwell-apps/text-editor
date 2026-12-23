import AppKit
import EditorCore

/// Language › User Defined Language and Settings menu commands.
extension MainWindowController {
    @objc func toggleUDLWindow(_ s: Any?) {
        dock.toggle(PanelID.udl)
    }

    @objc func openUDLFolder(_ s: Any?) {
        let folder = Themes.shared.udls.separateFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        SystemOpen.open(folder)
    }

    @objc func openUDLCollection(_ s: Any?) {
        if let url = URL(string: "https://github.com/notepad-plus-plus/userDefinedLanguages") { SystemOpen.open(url) }
    }

    @objc func showStyleConfigurator(_ s: Any?) { StyleConfigurator.shared.show(from: self) }
    @objc func showPreferences(_ s: Any?) { PreferencesWindowController.shared.show(page: nil) }

    @objc func importStyleThemes(_ s: Any?) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [.xml, .json]
        p.message = L("Choose theme files (\(AppFolders.appName) .json or Notepad++ style theme .xml)")
        guard p.runModal() == .OK, !p.urls.isEmpty else { return }
        do {
            let added = try Themes.shared.store.importFiles(p.urls)
            Themes.shared.reloadThemes()
            StyleConfigurator.shared.themesChanged()
            alert(added.count == 1 ? L("The theme \"\(added[0])\" was added.") : "\(added.count) themes were added.",
                  info: L("Choose them in Settings › Style Configurator."))
        } catch {
            alert(L("Failed to import the theme."), info: error.localizedDescription)
        }
    }

    /// UDLs were created, renamed, removed or imported: documents follow (renamed ones keep their language; removed
    /// ones fall back to the unnamed User-Defined language).
    func userLanguagesChanged(renamed: (old: String, new: String)?, removed: String?) {
        let cat = AppState.shared.catalog
        for d in allDocuments where d.language.id.hasPrefix(UserLanguage.idPrefix) {
            let name = String(d.language.id.dropFirst(UserLanguage.idPrefix.count))
            if let r = renamed, r.old == name, let l = cat.language(id: UserLanguage.idPrefix + r.new) { setLanguage(l, for: d) }
            else if removed == name, let l = cat.language(id: Themes.templateID) { setLanguage(l, for: d) }
            else if let l = cat.language(id: d.language.id) { d.language = l }
        }
        refreshChrome()
    }

    /// A UDL's rules or styles changed: documents using it take the new entry and visible views restyle.
    func udlEdited(id: String) {
        guard let l = AppState.shared.catalog.language(id: id) else { return }
        for d in allDocuments where d.language.id == id { d.language = l }
        for p in panes where p.current?.language.id == id { EditorLook.apply(l, theme: theme, to: p.editor, attachLexer: false) }
    }

    /// Re-attaches the lexer of every document using `lang` (keywords or UDL rules changed).
    func relex(languageID id: String) {
        for d in allDocuments where d.language.id == id {
            if let l = AppState.shared.catalog.language(id: id) { setLanguage(l, for: d) }
        }
    }
}
