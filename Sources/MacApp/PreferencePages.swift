import AppKit
import UniformTypeIdentifiers
import EditorCore

/// A simple one-column list for the Preferences pages (Language, Indentation, File Association).
final class PrefList: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let table = NSTableView()
    let scroll = NSScrollView()
    var items: [(id: String, name: String)] = [] { didSet { table.reloadData() } }
    var onSelect: (() -> Void)?

    init(label: String, width: CGFloat = 170, height: CGFloat = 220, multiple: Bool = false) {
        super.init()
        table.addTableColumn(NSTableColumn(identifier: .init("name")))
        table.headerView = nil
        table.allowsMultipleSelection = multiple
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(label)
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.widthAnchor.constraint(equalToConstant: width).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
    }
    var selected: [String] { table.selectedRowIndexes.compactMap { items.indices.contains($0) ? items[$0].id : nil } }
    func numberOfRows(in tableView: NSTableView) -> Int { items.count }
    func tableView(_ tv: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? { PanelBase.cell(tv, "name", text: items[row].name) }
    func tableViewSelectionDidChange(_ n: Notification) { onSelect?() }
}

extension PreferencesWindowController {
    private var s: EditorSettings { AppState.shared.settings }
    private var f: PrefForm { form }

    func makePage(_ name: String) -> NSView {
        switch name {
        case "General": return generalPage()
        case "Toolbar": return toolbarPage()
        case "Tab Bar": return tabBarPage()
        case "Editing 1": return editing1Page()
        case "Editing 2": return editing2Page()
        case "Dark Mode": return darkModePage()
        case "Margins/Border/Edge": return marginsPage()
        case "New Document": return newDocumentPage()
        case "Default Directory": return defaultDirectoryPage()
        case "Recent Files History": return recentPage()
        case "File Association": return fileAssociationPage()
        case "Language": return languagePage()
        case "Indentation": return indentationPage()
        case "Highlighting": return highlightingPage()
        case "Print": return printPage()
        case "Searching": return searchingPage()
        case "Backup": return backupPage()
        case "Auto-Completion": return autoCompletionPage()
        case "Multi-Instance & Date": return multiInstancePage()
        case "Delimiter": return delimiterPage()
        case "Performance": return performancePage()
        case "Cloud & Link": return cloudPage()
        case "Search Engine": return searchEnginePage()
        default: return miscPage()
        }
    }

    // MARK: General

    private func generalPage() -> NSView {
        // Localization (M9): the languages the app has text for; the change applies at the next launch.
        let codes = [""] + Localization.available()
        let english = Locale(identifier: "en")
        func name(_ c: String) -> String {
            guard !c.isEmpty else { return L("Same as macOS") }
            let own = Locale(identifier: c).localizedString(forIdentifier: c) ?? c
            let en = english.localizedString(forIdentifier: c) ?? c
            return own == en ? own : "\(own) — \(en)"
        }
        let lang = f.popup(codes.map(name), get: { codes.firstIndex(of: AppState.shared.settings.interfaceLanguage) ?? 0 },
                           set: { AppState.shared.settings.interfaceLanguage = codes[$0] })
        lang.setAccessibilityLabel(L("Interface language"))
        let note = codes.count > 2 ? L("The new language is used the next time \(AppFolders.appName) starts. -L on the command line picks one for a single launch.")
            : L("\(AppFolders.appName) is in English for now; translations are added to its String Catalog. The choice applies the next time it starts.")
        return PrefForm.page("General", [
            UI.box(L("Localization"), UI.column([lang, PrefForm.note(note)], spacing: 6)),
            UI.box(L("Status Bar"), f.check(L("Hide"), \.hideStatusBar)),
        ])
    }

    // MARK: Toolbar

    private func toolbarPage() -> NSView {
        let hide = f.check(L("Hide"), get: {
            MainWindowController.live.allObjects.first?.window?.toolbar?.isVisible == false
        }, set: { hidden in
            for c in MainWindowController.live.allObjects { c.window?.toolbar?.isVisible = !hidden }
        })
        let size = f.radios([L("Small icons"), L("Large icons")], get: { AppState.shared.settings.toolbarLargeIcons ? 1 : 0 },
                            set: { AppState.shared.settings.toolbarLargeIcons = $0 == 1 })
        let position = f.radios([L("Below the title, icons from the left (as on Windows)"), L("In the title bar (Mac style)")],
                                get: { AppState.shared.settings.toolbarBelowTitle ? 0 : 1 },
                                set: { AppState.shared.settings.toolbarBelowTitle = $0 == 0 })
        let coloring = f.radios([L("Partial"), L("Complete")], \.toolbarColoring, enabled: { ![0, MainWindowController.colourfulTint].contains(AppState.shared.settings.toolbarTint) }, horizontal: true)
        let tint = f.popup(MainWindowController.toolbarTints.map(\.name), \.toolbarTint)
        tint.setAccessibilityLabel(L("Icon colour"))
        tint.toolTip = L("Colourful gives each button its own colours. System Accent follows the accent colour chosen in System Settings › Appearance.")
        let well = NSColorWell(style: .minimal)
        well.widthAnchor.constraint(equalToConstant: 38).isActive = true
        well.heightAnchor.constraint(equalToConstant: 20).isActive = true
        well.setAccessibilityLabel(L("Custom icon colour"))
        let h = UI.Handler { [weak self, weak well] _ in
            guard let well else { return }
            AppState.shared.settings.toolbarCustomTint = Preferences.rgb(well.color); self?.form.changed()
        }
        handlers.append(h)
        well.target = h; well.action = #selector(UI.Handler.fire(_:))
        f.follow { [weak well] in
            well?.color = Theme.color(AppState.shared.settings.toolbarCustomTint)
            well?.isEnabled = AppState.shared.settings.toolbarTint == 9
        }
        return PrefForm.page("Toolbar", [
            hide,
            UI.box(L("Position"), position),
            UI.box(L("Icons"), size),
            UI.box(L("Icon colour"), UI.column([UI.row([tint, well], spacing: 8), coloring,
                                             PrefForm.note(L("Partial colours the accents of each symbol; Complete colours the whole symbol."))], spacing: 8)),
            PrefForm.note(L("View › Customize Toolbar… chooses which buttons are shown.")),
        ])
    }

    // MARK: Tab Bar

    private func tabBarPage() -> NSView {
        let tabsOn = { !AppState.shared.settings.hideTabBar }
        let length = f.number(0...257, \.maxTabLabelLength, enabled: tabsOn, label: L("Max. tab label length"))
        length.toolTip = L("1–257 characters; 0 = no limit")
        let behaviour = UI.column([
            f.check(L("Hide"), \.hideTabBar),
            f.check(L("Lock (no drag and drop)"), \.lockTabs, enabled: tabsOn),
            f.check(L("Double click to close document"), \.doubleClickClosesTab, enabled: tabsOn),
            f.check(L("Exit on close the last tab"), \.quitOnLastTabClose),
            UI.row([UI.label(L("Max. tab label length:")), length, UI.label(L("(0 = no limit)"), small: true)], spacing: 6),
        ], spacing: 6)
        let look = UI.column([
            f.check(L("Reduce"), \.reduceTabBar, enabled: tabsOn),
            f.check(L("Vertical"), \.verticalTabs, enabled: tabsOn),
            f.check(L("Multi-line"), \.multiLineTabs, enabled: { tabsOn() && !AppState.shared.settings.verticalTabs }),
            f.check(L("Show unsaved changes"), \.showUnsavedMarks),
            f.check(L("Alternate icons"), \.alternateTabIcons, enabled: { tabsOn() && AppState.shared.settings.showUnsavedMarks }),
            f.check(L("Change inactive tab color"), \.inactiveTabColor, enabled: tabsOn),
            f.check(L("Draw a coloured bar on active tab"), \.activeTabBar, enabled: tabsOn),
            f.check(L("Show close button"), \.tabCloseButton, enabled: tabsOn),
            f.check(L("Show pin button"), \.showTabPin, enabled: tabsOn),
            f.check(L("Show buttons on inactive tabs"), \.buttonsOnInactiveTabs,
                    enabled: { tabsOn() && (AppState.shared.settings.tabCloseButton || AppState.shared.settings.showTabPin) }),
        ], spacing: 6)
        return PrefForm.page(L("Tab Bar"), [UI.box(L("Behaviour"), behaviour), UI.box(L("Look & Feel"), look),
                                         PrefForm.note(L("Show unsaved changes marks unsaved documents with a dot on their tab and in the window's close button, and \"* \" in document lists; unsaved work is kept either way when session snapshots are on. Alternate icons show a pencil for modified and a check mark for saved documents instead of the dot. Vertical puts the tabs in a column on the left of the editor; Multi-line wraps them onto more rows."))])
    }

    // MARK: Editing 1

    private func editing1Page() -> NSView {
        let frame = { AppState.shared.settings.currentLineIndicator == 2 }
        let indicator = UI.column([
            f.radios([L("None"), L("Highlight background"), L("Frame")], \.currentLineIndicator),
            UI.row([UI.label(L("Width:")), f.slider(1...6, get: { AppState.shared.settings.currentLineFrameWidth },
                                                 set: { AppState.shared.settings.currentLineFrameWidth = $0 }, enabled: frame, width: 120,
                                                 label: L("Frame width"))], spacing: 6),
        ], spacing: 6)
        let caret = UI.form([
            (L("Width:"), f.popup(["0", "1", "2", "3", L("Block"), L("Block after")], \.caretWidth)),
            (L("Blink rate:"), UI.row([UI.label(L("Fast"), small: true),
                                    f.slider(50...2500, get: { AppState.shared.settings.caretBlinkRate }, set: { AppState.shared.settings.caretBlinkRate = $0 },
                                             step: 50, width: 180, label: L("Caret blink period in milliseconds")),
                                    UI.label(L("Slow (2500 = no blinking)"), small: true)], spacing: 6)),
        ])
        let wrap = f.radios([L("Default"), L("Aligned"), L("Indent")], \.wrapIndentMode, horizontal: true)
        let checks = UI.column([
            f.check(L("Enable virtual space"), \.virtualSpace),
            f.check(L("Make fold commands toggleable"), \.foldToggleable),
            f.check(L("Enable scrolling beyond last line"), \.scrollBeyondLastLine),
            f.check(L("Keep selection when right-click outside of selection"), \.keepSelectionOnRightClick),
            f.check(L("Enable Copy/Cut Line without selection"), \.copyCutLineWithoutSelection),
            f.check(L("Apply custom colour to selected text foreground"), \.selectedTextForeground),
            f.check(L("Disable selected text drag-and-drop"), \.disableDragDrop),
        ], spacing: 6)
        return PrefForm.page("Editing 1", [UI.box(L("Current Line Indicator"), indicator), UI.box(L("Caret Settings"), caret),
                                           UI.box(L("Line Wrap"), wrap), checks])
    }

    // MARK: Editing 2

    private func editing2Page() -> NSView {
        let styles = UI.link(L("Change the custom colours in the Style Configurator…"), &handlers) {
            StyleConfigurator.shared.show(from: MainWindowController.live.allObjects.first)
            StyleConfigurator.shared.select(language: L("Global Styles"), style: "EOL custom color")
        }
        return PrefForm.page("Editing 2", [
            UI.box(L("Multi-Editing"), UI.column([
                f.check(L("Enable Multi-Editing (⌘-click / ⌘-select)"), \.multiEditing),
                f.check(L("Enable Column Selection to Multi-Editing"), \.columnToMultiEditing),
            ], spacing: 6)),
            UI.box(L("EOL (CRLF)"), f.radios([L("Default"), L("Plain Text"), L("Custom colour")], \.eolAppearance, horizontal: true)),
            UI.box(L("Non-Printing Characters"), UI.column([
                f.radios([L("Abbreviation"), L("Codepoint")], \.nonPrintingAppearance, horizontal: true),
                f.check(L("Apply appearance settings to C0, C1 & Unicode EOL"), \.appearanceForControlCodes),
            ], spacing: 6)),
            f.check(L("Prevent control character (C0 code) typing into document"), \.preventControlCharTyping),
            styles,
        ])
    }

    // MARK: Margins/Border/Edge

    private func marginsPage() -> NSView {
        let lines = { AppState.shared.settings.showLineNumbers }
        let history = f.radios([L("Disable"), L("Show in margin"), L("Show in text"), L("Show in margin and text")], get: {
            let st = AppState.shared.settings
            return (st.changeHistoryInMargin ? 1 : 0) + (st.changeHistoryInText ? 2 : 0)
        }, set: { v in
            let st = AppState.shared.settings
            let wasOff = !st.changeHistoryInMargin && !st.changeHistoryInText
            st.changeHistoryInMargin = v & 1 != 0; st.changeHistoryInText = v & 2 != 0
            // Scintilla records changes only from a document's start, so documents already open need reopening.
            if wasOff && v != 0 && !SelfTest.running {
                UI.message(L("Change History is shown for documents opened from now on."),
                           info: L("Reopen the documents that are open now (or relaunch \(AppFolders.appName)) to see their changes marked."))
            }
        })
        let inMargin = { AppState.shared.settings.changeHistoryInMargin }
        let historyWidth = f.slider(1...12, get: { AppState.shared.settings.changeHistoryWidth },
                                    set: { AppState.shared.settings.changeHistoryWidth = $0 }, enabled: inMargin, width: 140,
                                    label: L("Change History bar width"))
        let unsavedWell = themeColourWell("changeModified", label: L("Unsaved changes colour"))
        let savedWell = themeColourWell("changeSaved", label: L("Saved changes colour"))
        let edges = f.text(\.verticalEdges, width: 200, placeholder: "e.g. 80 120", label: L("Vertical edge columns"))
        let padL = f.slider(0...30, get: { AppState.shared.settings.paddingLeft }, set: { AppState.shared.settings.paddingLeft = $0 }, width: 140, label: L("Left padding"))
        let padR = f.slider(0...30, get: { AppState.shared.settings.paddingRight }, set: { AppState.shared.settings.paddingRight = $0 }, width: 140, label: L("Right padding"))
        let free = f.slider(3...9, get: { AppState.shared.settings.distractionFreeLevel }, set: { AppState.shared.settings.distractionFreeLevel = $0 },
                            width: 140, label: L("Distraction Free text width"))
        return PrefForm.page("Margins/Border/Edge", [
            UI.box(L("Fold Margin Style"), f.radios([L("Simple"), L("Arrow"), L("Circle tree"), L("Box tree"), L("None")], \.foldMarginStyle, horizontal: true)),
            UI.box(L("Line Number"), UI.column([
                f.check(L("Display"), \.showLineNumbers),
                f.radios([L("Dynamic width"), L("Constant width")], get: { AppState.shared.settings.lineNumberDynamicWidth ? 0 : 1 },
                         set: { AppState.shared.settings.lineNumberDynamicWidth = $0 == 0 }, enabled: lines, horizontal: true),
            ], spacing: 6)),
            f.check(L("Display bookmark"), \.showBookmarkMargin),
            UI.box(L("Change History"), UI.column([
                history,
                UI.form([(L("Bar width:"), historyWidth), (L("Unsaved:"), unsavedWell), (L("Saved:"), savedWell)]),
                PrefForm.note(L("The colours belong to the theme in use (also in Style Configurator › Global Styles), so light and dark themes keep their own.")),
            ], spacing: 8)),
            UI.box(L("Vertical Edge Settings"), UI.column([
                edges, f.check(L("Background mode"), \.edgeBackgroundMode),
                PrefForm.note(L("Add one or more column numbers separated by spaces; each draws a vertical line. Background mode colours the text beyond a single edge instead.")),
            ], spacing: 6)),
            UI.box(L("Padding"), UI.form([(L("Left:"), padL), (L("Right:"), padR), (L("Distraction Free:"), free)])),
        ])
    }

    /// A colour well for one of the current theme's global colours (fg and bg together); a change saves the theme.
    private func themeColourWell(_ id: String, label: String) -> NSColorWell {
        let well = NSColorWell(style: .minimal)
        well.widthAnchor.constraint(equalToConstant: 38).isActive = true
        well.heightAnchor.constraint(equalToConstant: 20).isActive = true
        well.setAccessibilityLabel(label)
        let h = UI.Handler { [weak self, weak well] _ in
            guard let well else { return }
            Preferences.setThemeColour(id, Preferences.rgb(well.color))
            self?.form.changed()
        }
        handlers.append(h)
        well.target = h; well.action = #selector(UI.Handler.fire(_:))
        f.follow { [weak well] in
            let t = Theme.current(for: NSApp.effectiveAppearance)
            well?.color = Theme.color(t.data.globals[id]?.fg ?? t.data.globals[id]?.bg ?? 0x3FA34D)
        }
        return well
    }

    // MARK: New Document

    private func newDocumentPage() -> NSView {
        let encodings: [TextEncoding] = [.ansi, .utf8, .utf8BOM, .utf16BE, .utf16LE] + CharacterSets.all.map { .charset($0.iana) }
        let encPopup = f.popup(encodings.map { $0.kind == .charset ? "Character set: \($0.displayName)" : $0.displayName }, get: {
            encodings.firstIndex(of: AppState.shared.settings.newDocumentEncoding) ?? 1
        }, set: { AppState.shared.settings.newDocumentEncoding = encodings[$0] })
        encPopup.setAccessibilityLabel(L("Encoding"))
        let langs = AppState.shared.catalog.menuLanguages + AppState.shared.catalog.userLanguages.filter { $0.id != Themes.templateID }
        let langPopup = f.popup(langs.map(\.name), get: {
            langs.firstIndex { $0.id == AppState.shared.settings.newDocumentLanguageID } ?? 0
        }, set: { AppState.shared.settings.newDocumentLanguageID = langs[$0].id })
        langPopup.setAccessibilityLabel(L("Default language"))
        return PrefForm.page(L("New Document"), [
            UI.box(L("Format (Line ending)"), f.radios(LineEnding.allCases.map(\.displayName), get: {
                LineEnding.allCases.firstIndex(of: AppState.shared.settings.newDocumentLineEnding) ?? 1
            }, set: { AppState.shared.settings.newDocumentLineEnding = LineEnding.allCases[$0] }, horizontal: true)),
            UI.box(L("Encoding"), UI.column([
                encPopup,
                f.check(L("Apply to opened ANSI files"), \.openASCIIAsUTF8, enabled: { AppState.shared.settings.newDocumentEncoding.kind == .utf8 }),
            ], spacing: 6)),
            UI.box(L("Default language"), langPopup),
            f.check(L("Always open a new document in addition at startup"), \.newDocumentAtStartup),
            f.check(L("Use the first line of document as untitled tab name"), \.firstLineAsTabName),
        ])
    }

    // MARK: Default Directory

    private func defaultDirectoryPage() -> NSView {
        let fixed = { AppState.shared.settings.defaultDirectoryMode == 2 }
        return PrefForm.page(L("Default Directory"), [
            UI.box(L("Default Directory (Open/Save)"), UI.column([
                f.radios([L("Follow current document"), L("Remember last used directory"), L("Always use this folder:")], \.defaultDirectoryMode),
                PrefForm.indent(f.folder(get: { AppState.shared.settings.defaultDirectory }, set: { AppState.shared.settings.defaultDirectory = $0 },
                                         enabled: fixed, title: L("Select a folder as default directory"))),
            ], spacing: 6)),
            f.check(L("Open all files of folder instead of Folder as Workspace on folder drop"), get: { !AppState.shared.settings.dropFolderAsWorkspace },
                    set: { AppState.shared.settings.dropFolderAsWorkspace = !$0 }),
        ])
    }

    // MARK: Recent Files History

    private func recentPage() -> NSView {
        let custom = { AppState.shared.settings.recentDisplay == 2 }
        return PrefForm.page(L("Recent Files History"), [
            f.check(L("Don't check at launch time"), \.keepMissingRecentFiles),
            UI.row([UI.label(L("Max. number of entries:")), f.number(0...30, \.recentFilesLimit, label: L("Max. number of entries"))], spacing: 6),
            UI.box(L("Display"), UI.column([
                f.radios([L("Only file name"), L("Full file name path"), L("Customize maximum length:")], \.recentDisplay),
                PrefForm.indent(f.number(1...999, \.recentMaxLength, enabled: custom, label: L("Maximum length"))),
            ], spacing: 6)),
            PrefForm.note(L("Recent files are listed in File › Open Recent.")),
        ])
    }

    // MARK: File Association

    private func fileAssociationPage() -> NSView {
        let langs = AppState.shared.catalog.languages.filter { !$0.hidden && !$0.extensions.isEmpty }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let list = PrefList(label: L("Supported file types"), width: 190, height: 240)
        list.items = langs.map { ($0.id, $0.name) }
        let exts = NSTextField(wrappingLabelWithString: "")
        exts.preferredMaxLayoutWidth = 260
        let status = PrefForm.note("")
        let custom = NSTextField(string: "")
        custom.placeholderString = L("ext")
        custom.widthAnchor.constraint(equalToConstant: 80).isActive = true
        custom.setAccessibilityLabel(L("Custom extension"))
        func current() -> [String] { list.selected.compactMap { id in langs.first { $0.id == id } }.flatMap(\.extensions) }
        func describe() {
            let e = current()
            exts.stringValue = e.isEmpty ? L("Choose a file type.") : e.map { "." + $0 }.joined(separator: "  ")
        }
        list.onSelect = describe
        let make = UI.button(L("Open with \(AppFolders.appName) by default"), &handlers) { _ in
            Self.makeDefault(current(), status: status)
        }
        let makeCustom = UI.button(L("Open with \(AppFolders.appName) by default"), &handlers) { _ in
            let e = custom.stringValue.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            if !e.isEmpty { Self.makeDefault([e], status: status) }
        }
        describe()
        let right = UI.column([UI.label(L("Extensions:"), bold: true, small: true), exts, make,
                               UI.box(L("Custom extension"), UI.row([custom, makeCustom], spacing: 6)), status], spacing: 8)
        return PrefForm.page(L("File Association"), [
            UI.row([list.scroll, right], spacing: 14),
            PrefForm.note(L("macOS asks \(AppFolders.appName) to open these files when you double-click them in Finder. You can also choose an app for a file type in Finder: Get Info › Open with › Change All.")),
        ])
    }

    static func makeDefault(_ exts: [String], status: NSTextField) {
        guard !exts.isEmpty else { return }
        guard AppState.shared.persistent else { status.stringValue = L("Test run: file associations were not changed."); return }
        var done = 0, failed: [String] = []
        let group = DispatchGroup()
        for e in exts {
            guard let t = UTType(filenameExtension: e) else { failed.append(e); continue }
            group.enter()
            NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: t) { err in
                DispatchQueue.main.async { if err == nil { done += 1 } else { failed.append(e) }; group.leave() }
            }
        }
        group.notify(queue: .main) {
            status.stringValue = failed.isEmpty ? L("\(AppFolders.appName) now opens \(done) file type\(done == 1 ? "" : "s").")
                : "Could not change: " + failed.map { "." + $0 }.joined(separator: " ")
        }
    }

    // MARK: Language

    private func languagePage() -> NSView {
        let all = AppState.shared.catalog.menuLanguages.dropFirst()
        let available = PrefList(label: L("Available items"), width: 170, height: 230, multiple: true)
        let disabled = PrefList(label: L("Disabled items"), width: 170, height: 230, multiple: true)
        func fill() {
            let hidden = Set(AppState.shared.settings.hiddenLanguages)
            available.items = all.filter { !hidden.contains($0.id) }.map { ($0.id, $0.name) }
            disabled.items = all.filter { hidden.contains($0.id) }.map { ($0.id, $0.name) }
        }
        fill()
        let toDisabled = UI.button("→", &handlers) { [weak self] _ in
            AppState.shared.settings.hiddenLanguages = Array(Set(AppState.shared.settings.hiddenLanguages + available.selected)).sorted()
            fill(); self?.form.changed()
        }
        toDisabled.setAccessibilityLabel(L("Disable selected languages"))
        let toAvailable = UI.button("←", &handlers) { [weak self] _ in
            let back = Set(disabled.selected)
            AppState.shared.settings.hiddenLanguages = AppState.shared.settings.hiddenLanguages.filter { !back.contains($0) }
            fill(); self?.form.changed()
        }
        toAvailable.setAccessibilityLabel(L("Make selected languages available"))
        let lists = UI.row([UI.column([UI.label(L("Available items"), small: true), available.scroll], spacing: 4),
                            UI.column([toDisabled, toAvailable], spacing: 6),
                            UI.column([UI.label(L("Disabled items"), small: true), disabled.scroll], spacing: 4)], spacing: 10)
        return PrefForm.page("Language", [
            UI.box(L("Language Menu"), UI.column([lists, f.check(L("Make language menu compact"), \.compactLanguageMenu)], spacing: 8)),
            f.check(L("Treat backslash as escape character for SQL"), \.sqlBackslashEscape),
            PrefForm.note(L("Indent settings per language are on the Indentation page.")),
        ])
    }

    // MARK: Indentation

    private func indentationPage() -> NSView {
        let list = PrefList(label: L("Languages"), width: 180, height: 250)
        let langs = AppState.shared.catalog.menuLanguages.dropFirst()
        list.items = [("[Default]", "[Default]")] + langs.map { ($0.id, $0.name) }
        list.table.selectRowIndexes([0], byExtendingSelection: false)
        var lang: String { list.selected.first ?? "[Default]" }
        func settings(_ id: String) -> IndentSettings {
            id == "[Default]" ? AppState.shared.settings.indentDefault : (AppState.shared.settings.indentTable[id] ?? IndentSettings())
        }
        func update(_ change: (inout IndentSettings) -> Void) {
            let id = lang
            var v = settings(id); change(&v)
            if id == "[Default]" { v.useDefault = false; AppState.shared.settings.indentDefault = v }
            else { var t = AppState.shared.settings.indentTable; t[id] = v; AppState.shared.settings.indentTable = t }
        }
        let own = { lang == "[Default]" || !settings(lang).useDefault }
        let useDefault = f.check(L("Use default value"), get: { lang != "[Default]" && settings(lang).useDefault }, set: { on in update { $0.useDefault = on } },
                                 enabled: { lang != "[Default]" })
        let size = f.number(1...16, get: { (own() ? settings(lang) : AppState.shared.settings.indentDefault).size }, set: { n in update { $0.size = n } },
                            enabled: own, label: L("Indent size"))
        let using = f.radios([L("Tab character"), L("Space character(s)")], get: { (own() ? settings(lang) : AppState.shared.settings.indentDefault).useTabs ? 0 : 1 },
                             set: { v in update { $0.useTabs = v == 0 } }, enabled: own)
        list.onSelect = { [weak self] in self?.form.refresh() }
        let right = UI.column([useDefault, UI.row([UI.label(L("Indent size:")), size], spacing: 6), UI.label(L("Indent using:")), PrefForm.indent(using)], spacing: 8)
        return PrefForm.page("Indentation", [
            UI.box(L("Indent Settings"), UI.row([list.scroll, right], spacing: 14)),
            f.check(L("Backspace key unindents instead of removing single space"), \.backspaceUnindents),
            UI.box(L("Auto-indent"), f.radios([L("None"), L("Basic"), L("Advanced")], get: { AppState.shared.settings.autoIndent.rawValue },
                                           set: { AppState.shared.settings.autoIndent = AutoIndent(rawValue: $0) ?? .advanced }, horizontal: true)),
            PrefForm.note(L("Advanced adds a level after an opening brace (and after \":\" in Python) and lines up a closing brace with its opener.")),
        ])
    }

    // MARK: Highlighting

    private func highlightingPage() -> NSView {
        let smart = { AppState.shared.settings.smartHighlight }
        let ownMatch = { smart() && !AppState.shared.settings.smartUseFindSettings }
        let tags = { AppState.shared.settings.matchTags }
        return PrefForm.page("Highlighting", [
            UI.box(L("Style All Occurrences of Token"), UI.row([f.check(L("Match case"), \.styleTokenMatchCase), f.check(L("Match whole word only"), \.styleTokenWholeWord)], spacing: 14)),
            UI.box(L("Smart Highlighting"), UI.column([
                f.check(L("Enable"), \.smartHighlight),
                UI.label(L("Matching:"), small: true),
                PrefForm.indent(UI.column([
                    f.check(L("Match case"), \.smartMatchCase, enabled: ownMatch),
                    f.check(L("Match whole word only"), \.smartWholeWord, enabled: ownMatch),
                    f.check(L("Use Find dialog settings"), \.smartUseFindSettings, enabled: smart),
                ], spacing: 4)),
                f.check(L("Highlight another view"), \.smartHighlightOtherView, enabled: smart),
            ], spacing: 6)),
            UI.box(L("Highlight Matching Tags"), UI.column([
                f.check(L("Enable"), \.matchTags),
                f.check(L("Highlight tag attributes"), \.matchTagAttributes, enabled: tags),
                f.check(L("Highlight comment/php/asp zone"), \.matchTagZones, enabled: tags),
            ], spacing: 6)),
        ])
    }

    // MARK: Print

    private func printPage() -> NSView {
        let margins = ["Left", "Top", "Right", "Bottom"].enumerated().map { i, n in
            (n + ":", f.number(0...100, get: { AppState.shared.settings.printMargins[i] }, set: { v in
                var m = AppState.shared.settings.printMargins; m[i] = v; AppState.shared.settings.printMargins = m
            }, width: 50, label: L("\(n) margin in millimetres")) as NSView)
        }
        func part(_ header: Bool, _ i: Int, _ name: String) -> NSView {
            let kp: WritableKeyPath<EditorSettings, [String]> = header ? \.printHeader : \.printFooter
            let field = f.text(get: { AppState.shared.settings[keyPath: kp][i] }, set: { v in
                var st = AppState.shared.settings; var a = st[keyPath: kp]; a[i] = v; st[keyPath: kp] = a
            }, width: 150, label: L("\(header ? "Header" : "Footer") \(name.lowercased()) part"))
            return UI.column([UI.label(name, small: true), field], spacing: 2)
        }
        func fontRow(_ header: Bool) -> NSView {
            let fontKP: WritableKeyPath<EditorSettings, String> = header ? \.printHeaderFont : \.printFooterFont
            let sizeKP: WritableKeyPath<EditorSettings, Int> = header ? \.printHeaderSize : \.printFooterSize
            let font = UI.fontPopup()
            font.setAccessibilityLabel(L("\(header ? "Header" : "Footer") font"))
            let hf = UI.Handler { [weak self, weak font] _ in
                guard let font else { return }
                var st = AppState.shared.settings; st[keyPath: fontKP] = font.indexOfSelectedItem == 0 ? "" : (font.titleOfSelectedItem ?? "")
                self?.form.changed()
            }
            handlers.append(hf)
            font.target = hf; font.action = #selector(UI.Handler.fire(_:))
            f.follow { [weak font] in if let font { UI.selectFont(font, AppState.shared.settings[keyPath: fontKP]) } }
            let size = f.number(0...72, sizeKP, width: 44, label: L("\(header ? "Header" : "Footer") font size"))
            size.toolTip = L("0 = the editor's size")
            return UI.row([font, size,
                           f.check(L("Bold"), header ? \.printHeaderBold : \.printFooterBold),
                           f.check(L("Italic"), header ? \.printHeaderItalic : \.printFooterItalic)], spacing: 8)
        }
        let variable = NSPopUpButton()
        variable.addItems(withTitles: PrintVariables.list.map(\.label))
        variable.setAccessibilityLabel(L("Variable"))
        let add = UI.button(L("Add"), &handlers) { [weak self] _ in
            self?.form.insertIntoLastField(PrintVariables.list[variable.indexOfSelectedItem].token)
        }
        return PrefForm.page("Print", [
            f.check(L("Print line number"), \.printLineNumbers),
            f.check(L("Print formfeed as page break"), \.printFormFeedBreaks),
            UI.box(L("Colour Options"), f.radios([L("WYSIWYG"), L("Invert"), L("Black on white"), L("No background colour")], \.printColorMode)),
            UI.box(L("Margin Settings (Unit: mm)"), UI.form(margins)),
            UI.box(L("Header and Footer"), UI.column([
                UI.label(L("Header"), bold: true, small: true),
                UI.row([part(true, 0, L("Left part")), part(true, 1, L("Middle part")), part(true, 2, L("Right part"))], spacing: 8), fontRow(true),
                UI.label(L("Footer"), bold: true, small: true),
                UI.row([part(false, 0, L("Left part")), part(false, 1, L("Middle part")), part(false, 2, L("Right part"))], spacing: 8), fontRow(false),
                UI.row([UI.label(L("Variable:")), variable, add], spacing: 6),
                PrefForm.note(L("Add puts the variable into the header or footer part you last typed in.")),
            ], spacing: 6)),
        ])
    }

    // MARK: Searching

    private func searchingPage() -> NSView {
        let fill = { AppState.shared.settings.fillFindFromSelection }
        return PrefForm.page("Searching", [
            UI.box(L("When Find Dialog is Invoked"), UI.column([
                f.check(L("Fill Find Field with Selected Text"), \.fillFindFromSelection),
                PrefForm.indent(UI.row([UI.label(L("Max characters to auto-fill Find field from selection:")),
                                        f.number(1...16383, \.maxAutoFill, enabled: fill, label: L("Max characters to auto-fill"))], spacing: 6)),
                f.check(L("Select Word Under Caret when Nothing Selected"), \.selectWordUnderCaret, enabled: fill),
                UI.row([UI.label(L("Minimum size for auto-checking \"In selection\":")),
                        f.number(0...1024, \.inSelectionThreshold, label: L("Minimum size for auto-checking In selection")),
                        UI.label(L("(0 = never)"), small: true)], spacing: 6),
                f.check(L("Fill Find in Files Directory Field Based On Active Document"), \.fillDirectoryFromDocument),
            ], spacing: 6)),
            f.check(L("Use monospaced font in Find dialog"), \.monospacedFindField),
            f.check(L("Find dialog remains open after search that outputs to results window"), \.findRemainsOpen),
            f.check(L("Search Result window: show only one entry per found line if possible"), \.oneEntryPerLine),
            f.check(L("Find in Files: prefer on-disk file content over open buffers"), \.preferDiskContent),
            UI.box(L("Advanced"), UI.column([
                f.check(L("Allow backward search in regular expression mode"), \.allowRegexBackward),
                UI.row([UI.label(L("Find history size:")), f.number(0...30, \.findHistorySize, label: L("Find history size"))], spacing: 6),
                f.check(L("Find in Files filters follow the active document's extension"), \.filterFollowsDocument),
            ], spacing: 6)),
        ])
    }

    // MARK: Backup

    private func backupPage() -> NSView {
        let session = { AppState.shared.settings.rememberSession }
        let snapshot = { session() && AppState.shared.settings.sessionSnapshot }
        let onSave = { AppState.shared.settings.backupOnSave != 0 }
        let path = PrefForm.note(AppFolders.backups.path)
        path.isSelectable = true
        let open = UI.button(L("Show in Finder"), &handlers) { _ in
            try? FileManager.default.createDirectory(at: AppFolders.backups, withIntermediateDirectories: true)
            SystemOpen.reveal([AppFolders.backups])
        }
        return PrefForm.page("Backup", [
            UI.box(L("Session snapshot and periodic backup"), UI.column([
                f.check(L("Remember current session for next launch"), \.rememberSession),
                f.check(L("Remember inaccessible files from past session"), \.rememberInaccessibleFiles, enabled: session),
                f.check(L("Enable session snapshot and periodic backup"), \.sessionSnapshot, enabled: session),
                PrefForm.indent(UI.row([UI.label(L("Trigger backup on modification every")),
                                        f.number(1...3600, get: { AppState.shared.settings.snapshotInterval }, set: { AppState.shared.settings.snapshotInterval = $0 },
                                                 enabled: snapshot, width: 50, label: L("Backup interval in seconds")),
                                        UI.label(L("seconds"))], spacing: 6)),
                PrefForm.indent(UI.row([UI.label(L("Backup path:"), small: true), path, open], spacing: 6)),
                PrefForm.note(L("With snapshots on, unsaved changes and untitled documents come back at the next launch, and quitting never asks to save.")),
            ], spacing: 6)),
            UI.box(L("Backup on save"), UI.column([
                f.radios([L("None"), L("Simple backup"), L("Verbose backup")], \.backupOnSave, horizontal: true),
                f.check(L("Custom Backup Directory"), \.useCustomBackupDirectory, enabled: onSave),
                PrefForm.indent(f.folder(get: { AppState.shared.settings.customBackupDirectory }, set: { AppState.shared.settings.customBackupDirectory = $0 },
                                         enabled: { onSave() && AppState.shared.settings.useCustomBackupDirectory }, title: L("Select a folder as backup directory"))),
                PrefForm.note(L("Simple keeps the previous version as name.bak beside the file; Verbose keeps dated copies in an nppBackup folder. Same-named files from different folders share one simple backup in a custom folder.")),
            ], spacing: 6)),
        ])
    }

    // MARK: Auto-Completion

    private func autoCompletionPage() -> NSView {
        let on = { AppState.shared.settings.autoCompletion }
        func pair(_ key: String, _ title: String) -> NSButton {
            f.check(title, get: { AppState.shared.settings.autoPair(key) }, set: { v in
                var p = AppState.shared.settings.autoPairs; p[key] = v; AppState.shared.settings.autoPairs = p
            })
        }
        func pairChar(_ n: Int, _ side: Int) -> NSTextField {
            let t = f.text(get: {
                let a = AppState.shared.settings.customPairs
                guard n < a.count, a[n].count == 2 else { return "" }
                let c = Array(a[n])[side]
                return c == " " ? "" : String(c)
            }, set: { v in
                var a = AppState.shared.settings.customPairs
                while a.count <= n { a.append("  ") }
                var chars = Array(a[n].count == 2 ? a[n] : "  ")
                chars[side] = v.last ?? " "
                a[n] = String(chars)
                AppState.shared.settings.customPairs = a   // a space stands for a character not entered yet
            }, width: 30, label: L("Matched pair \(n + 1) \(side == 0 ? "opening" : "closing") character"))
            t.alignment = .center
            return t
        }
        let pairsGrid = NSGridView(views: (0..<3).map { n in [UI.label(L("Matched pair \(n + 1):")), pairChar(n, 0), pairChar(n, 1)] as [NSView] })
        pairsGrid.rowSpacing = 4; pairsGrid.columnSpacing = 6
        return PrefForm.page("Auto-Completion", [
            UI.box(L("Auto-Completion"), UI.column([
                f.check(L("Enable auto-completion on each input"), \.autoCompletion),
                PrefForm.indent(UI.column([
                    f.radios([L("Function completion"), L("Word completion"), L("Function and word completion")], \.autoCompletionSource, enabled: on),
                    UI.row([UI.label(L("From")), f.number(1...9, \.autoCompletionFrom, enabled: on, width: 40, label: L("From character")), UI.label(L("th character"))], spacing: 6),
                    f.check(L("Ignore numbers"), \.autoCompletionIgnoreNumbers, enabled: on),
                    UI.row([UI.label(L("Insert selection:")), f.check(L("Tab"), \.insertWithTab, enabled: on), f.check(L("Return"), \.insertWithEnter, enabled: on)], spacing: 10),
                    f.check(L("Make auto-completion list brief"), \.briefCompletionList, enabled: on),
                ], spacing: 6)),
                f.check(L("Function parameters hint on input"), \.paramHintOnInput),
            ], spacing: 6)),
            UI.box(L("Auto-Insert"), UI.column([
                UI.row([pair("(", "( )"), pair("[", "[ ]"), pair("{", "{ }"), pair("\"", "\" \""), pair("'", "' '")], spacing: 12),
                pair("html", "html/xml close tag"),
                pairsGrid,
            ], spacing: 8)),
        ])
    }

    // MARK: Multi-Instance & Date

    private func multiInstancePage() -> NSView {
        let panels: [(String, String)] = [(L("Clipboard History"), PanelID.clipboard), (L("Document List"), PanelID.documentList),
                                          (L("Character Panel"), PanelID.characters), (L("Folder as Workspace"), PanelID.folderWorkspace),
                                          (L("Project Panels"), "project"), (L("Document Map"), PanelID.documentMap), (L("Function List"), PanelID.functionList)]
        let checks = panels.map { title, id in
            f.check(title, get: { AppState.shared.settings.panelsRememberedWithoutSession.contains(id) }, set: { on in
                var a = AppState.shared.settings.panelsRememberedWithoutSession.filter { $0 != id }
                if on { a.append(id) }
                AppState.shared.settings.panelsRememberedWithoutSession = a
            })
        }
        let grid = NSGridView(views: stride(from: 0, to: checks.count, by: 2).map { i in [checks[i], i + 1 < checks.count ? checks[i + 1] : NSView()] })
        grid.rowSpacing = 4; grid.columnSpacing = 16
        let preview = UI.label("", small: true)
        preview.textColor = .secondaryLabelColor
        f.follow { [weak preview] in
            let fmt = DateFormatter(); fmt.dateFormat = AppState.shared.settings.dateCustomFormat
            preview?.stringValue = fmt.string(from: Date())
        }
        return PrefForm.page("Multi-Instance & Date", [
            UI.box(L("Multi-instance settings"), UI.column([
                f.radios([L("Default (one window gets files opened from outside)"), L("Always open files from outside in a new window"),
                          L("Open session files in a new window")], \.multiInstanceMode),
            ], spacing: 6)),
            UI.box(L("Remember panel state with -nosession or extra windows"), grid),
            UI.box(L("Customize insert Date Time"), UI.column([
                f.check(L("Reverse default date time order"), \.dateReverseOrder),
                UI.row([UI.label(L("Custom format:")), f.text(\.dateCustomFormat, width: 200, label: L("Custom date time format")), preview], spacing: 6),
                PrefForm.note(L("Letters: d day, M month, y year, G era, H hour (0–23), h hour (1–12), m minutes, s seconds, a AM/PM. Used by Edit › Insert › Date Time (customized).")),
            ], spacing: 6)),
        ])
    }

    // MARK: Delimiter

    private func delimiterPage() -> NSView {
        let extra = { !AppState.shared.settings.useDefaultWordChars }
        let warning = UI.label("", small: true)
        warning.textColor = .systemOrange
        f.follow { [weak warning] in
            let st = AppState.shared.settings
            warning?.stringValue = !st.useDefaultWordChars && st.extraWordChars.contains(" ") ? "⚠ A space is in your character list." : ""
        }
        return PrefForm.page("Delimiter", [
            UI.box(L("Word character list"), UI.column([
                f.radios([L("Use default word character list"), L("Add your character as part of word")], get: { AppState.shared.settings.useDefaultWordChars ? 0 : 1 },
                         set: { AppState.shared.settings.useDefaultWordChars = $0 == 0 }),
                PrefForm.indent(f.text(\.extraWordChars, enabled: extra, width: 200, label: L("Extra word characters"))),
                PrefForm.indent(warning),
                PrefForm.note(L("Letters, digits and _ are always word characters. Adding characters changes double-click selection, whole-word search and smart highlighting.")),
            ], spacing: 6)),
            UI.box(L("Delimiter selection settings (⌘ + double-click)"), UI.column([
                UI.row([UI.label(L("Open:")), f.text(\.delimiterOpen, width: 40, label: L("Opening delimiter")),
                        UI.label(L("Close:")), f.text(\.delimiterClose, width: 40, label: L("Closing delimiter"))], spacing: 6),
                f.check(L("Allow on several lines"), \.delimiterMultiLine),
                PrefForm.note(L("⌘-double-clicking between the delimiters selects everything between them.")),
            ], spacing: 6)),
        ])
    }

    // MARK: Performance

    private func performancePage() -> NSView {
        let on = { AppState.shared.settings.largeFileRestriction }
        return PrefForm.page("Performance", [
            UI.box(L("Large File Restriction"), UI.column([
                f.check(L("Enable Large File Restriction (no syntax highlighting)"), \.largeFileRestriction),
                PrefForm.indent(UI.column([
                    UI.row([UI.label(L("Define Large File Size:")), f.number(1...2046, \.largeFileMB, enabled: on, label: L("Large file size in MB")), UI.label(L("MB (1 – 2046)"))], spacing: 6),
                    f.check(L("Deactivate Word Wrap globally"), \.largeFileNoWrap, enabled: on),
                    f.check(L("Allow Auto-Completion"), \.largeFileAllowCompletion, enabled: on),
                    f.check(L("Allow Smart Highlighting"), \.largeFileAllowSmartHighlight, enabled: on),
                    f.check(L("Allow Brace Match"), \.largeFileAllowBraceMatch, enabled: on),
                    f.check(L("Allow URL Clickable Link"), \.largeFileAllowLinks, enabled: on),
                ], spacing: 6)),
                PrefForm.note(L("Features that slow down on very large files can be left off for them. Changes apply to large files opened afterwards.")),
            ], spacing: 6)),
        ])
    }

    // MARK: Cloud & Link

    private func cloudPage() -> NSView {
        let status = UI.label("", small: true)
        status.textColor = .systemOrange
        let startCloud = AppFolders.cloud
        f.follow { [weak status] in
            let p = AppState.shared.settings.cloudFolder
            var isDir: ObjCBool = false
            if !p.isEmpty && !(FileManager.default.fileExists(atPath: p, isDirectory: &isDir) && isDir.boolValue) { status?.stringValue = L("Invalid path.") }
            // The settings files must be writable there (Notepad++ checks this at exit and drops the setting).
            else if !p.isEmpty && !FileManager.default.isWritableFile(atPath: p) { status?.stringValue = L("This folder can't be written to; choose another one.") }
            else if p != startCloud { status?.stringValue = L("Please restart \(AppFolders.appName) to take effect.") }
            else { status?.stringValue = "" }
        }
        let cloudOn = { !AppState.shared.settings.cloudFolder.isEmpty }
        let links = { AppState.shared.settings.clickableLinks }
        var lastCloud = AppState.shared.settings.cloudFolder
        return PrefForm.page("Cloud & Link", [
            UI.box(L("Settings on cloud"), UI.column([
                f.radios([L("No Cloud"), L("Set your cloud location path here:")], get: { cloudOn() ? 1 : 0 }, set: { v in
                    let st = AppState.shared.settings
                    if v == 0 { if !st.cloudFolder.isEmpty { lastCloud = st.cloudFolder }; st.cloudFolder = "" }
                    else if st.cloudFolder.isEmpty {
                        if !lastCloud.isEmpty { st.cloudFolder = lastCloud; return }
                        let p = NSOpenPanel()
                        p.canChooseFiles = false; p.canChooseDirectories = true; p.canCreateDirectories = true
                        p.message = L("Select a folder from/to where \(AppFolders.appName) reads/writes its settings")
                        if p.runModal() == .OK, let u = p.url { st.cloudFolder = u.path }
                    }
                }),
                PrefForm.indent(f.folder(get: { AppState.shared.settings.cloudFolder }, set: { AppState.shared.settings.cloudFolder = $0 },
                                         enabled: cloudOn, title: L("Select a folder from/to where \(AppFolders.appName) reads/writes its settings"))),
                PrefForm.indent(status),
                PrefForm.note(L("The folder (for example in iCloud Drive) holds your themes, user-defined languages, function-list and auto-completion files, and key bindings.")),
            ], spacing: 6)),
            UI.box(L("Clickable Link Settings"), UI.column([
                f.check(L("Enable"), \.clickableLinks),
                PrefForm.indent(UI.column([
                    f.check(L("No underline"), \.linkNoUnderline, enabled: links),
                    f.check(L("Enable fullbox mode"), \.linkFullBox, enabled: links),
                    UI.label(L("URI customized schemes:"), small: true),
                    f.text(\.linkSchemes, enabled: links, width: 380, label: L("URI customized schemes")),
                ], spacing: 6)),
                PrefForm.note(L("http, https, ftp, mailto and file links are always recognised. Double-click a link to open it.")),
            ], spacing: 6)),
        ])
    }

    // MARK: Search Engine

    private func searchEnginePage() -> NSView {
        let custom = { AppState.shared.settings.searchEngine == 4 }
        return PrefForm.page(L("Search Engine"), [
            UI.box(L("Search Engine (for command \"Search on Internet\")"), UI.column([
                f.radios([L("DuckDuckGo"), L("Google"), L("Yahoo!"), L("Stack Overflow"), L("Set your search engine here:")], \.searchEngine),
                PrefForm.indent(f.text(\.searchEngineURL, enabled: custom, width: 360, placeholder: "https://www.example.com/search?q=$(CURRENT_WORD)",
                                       label: L("Custom search engine URL"))),
                PrefForm.note(L("Example: https://www.google.com/search?q=$(CURRENT_WORD) — $(CURRENT_WORD) is replaced by the selected text.")),
            ], spacing: 6)),
        ])
    }

    // MARK: MISC.

    private func miscPage() -> NSView {
        let detection = f.popup([L("Enable for current file"), L("Enable for all opened files"), L("Disable")], get: {
            [1: 0, 2: 1, 0: 2][AppState.shared.settings.fileChangeDetection] ?? 0
        }, set: { AppState.shared.settings.fileChangeDetection = [1, 2, 0][$0] })
        detection.setAccessibilityLabel(L("File Status Auto-Detection"))
        let detecting = { AppState.shared.settings.fileChangeDetection != 0 }
        let switcher = { AppState.shared.settings.documentSwitcher }
        let menuBar = f.popup([L("No action"), L("Minimize to the menu bar"), L("Close to the menu bar"), L("Minimize / Close to the menu bar")], \.menuBarIconMode)
        menuBar.setAccessibilityLabel(L("Menu bar icon"))
        let updater = f.popup([L("Disable"), L("Enable at launch"), L("Enable at quit")], \.autoUpdateMode)
        updater.setAccessibilityLabel(L("Auto-updater"))
        var warned = false
        let symlinks = f.check(L("Allow loading symlinks in Folder as Workspace panel"), get: { AppState.shared.settings.followSymlinksInWorkspace }, set: { on in
            AppState.shared.settings.followSymlinksInWorkspace = on
            if on && !warned {
                warned = true
                UI.message(L("Following symbolic links can make the Folder as Workspace panel slow or freeze when a link points back to one of its parent folders."),
                           title: L("Symbolic links"))
            }
        })
        return PrefForm.page("MISC.", [
            UI.box(L("File Status Auto-Detection"), UI.column([
                detection,
                f.check(L("Update silently"), \.reloadSilently, enabled: detecting),
                f.check(L("Scroll to the last line after update"), \.scrollToEndAfterReload, enabled: detecting),
            ], spacing: 6)),
            UI.box(L("Document Switcher (⌃Tab)"), UI.row([
                f.check(L("Enable"), get: { AppState.shared.settings.documentSwitcher }, set: { on in
                    AppState.shared.settings.documentSwitcher = on
                    if !on { AppState.shared.settings.documentSwitcherMRU = false }
                }),
                f.check(L("Enable MRU behaviour"), \.documentSwitcherMRU, enabled: switcher),
            ], spacing: 14)),
            UI.box(L("Document Peeker"), UI.row([f.check(L("Peek on tab"), \.tabPeek), f.check(L("Peek on document map"), \.docMapPeek)], spacing: 14)),
            UI.form([(L("Menu bar icon:"), menuBar), (L("Auto-updater:"), updater)]),
            UI.column([
                f.check(L("Mute all sounds"), \.muteSounds),
                f.check(L("Autodetect character encoding"), \.autodetectEncoding),
                f.check(L("Show the full path in the title bar"), \.fullPathInTitle),
                f.check(L("Enable Save All confirm dialog"), \.confirmSaveAll),
                symlinks,
            ], spacing: 6),
            UI.form([
                (L("Session file ext.:"), f.text(\.sessionExtension, width: 80, label: L("Session file extension"))),
                (L("Workspace file ext.:"), f.text(\.workspaceExtension, width: 80, label: L("Workspace file extension"))),
            ]),
            PrefForm.note(L("Opening a file with the session or workspace extension (without the dot) loads it as a session or a Project Panel workspace instead of showing its text.")),
            UI.row([f.check(L("Write a diagnostic log"), \.diagnosticLogging),
                    UI.button(L("Show Log Folder"), &handlers) { _ in
                        try? FileManager.default.createDirectory(at: DiagnosticLog.folder, withIntermediateDirectories: true)
                        SystemOpen.reveal([DiagnosticLog.folder])
                    }], spacing: 14),
            PrefForm.note(L("Errors are always logged; with this on, details such as files changing on disk are logged too.")),
            UI.button(L("Reset All Settings…"), &handlers) { [weak self] _ in self?.confirmResetAll() },
        ])
    }

    /// MISC. › Reset All Settings… (row 93@5): every preference back to its default after a confirmation. Themes,
    /// languages, key bindings, macros, Run commands, the recent-files list and window places stay.
    static let resetQuestion = L("Reset all settings to their defaults?")

    func confirmResetAll() {
        if SelfTest.running { MainWindowController.testAlerts.append(Self.resetQuestion); resetAllNow(); return }
        let a = NSAlert()
        a.messageText = Self.resetQuestion
        a.informativeText = L("Preferences go back to how they were when \(AppFolders.appName) was first installed. Themes, languages, key bindings, macros, Run commands and the recent-files list are kept.")
        a.addButton(withTitle: L("Reset"))
        a.addButton(withTitle: L("Cancel"))
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] r in if r == .alertFirstButtonReturn { self?.resetAllNow() } }
        if let w = window { a.beginSheetModal(for: w, completionHandler: done) } else { done(a.runModal()) }
    }

    func resetAllNow() {
        AppState.shared.settings.resetAll()
        DiagnosticLog.detailed = false
        for c in AppDelegate.shared.controllers { c.settingsChanged() }
        form.refresh()
        if currentPage == "Dark Mode" { load() }
        DiagnosticLog.detail("settings", "all settings reset")
    }
}
