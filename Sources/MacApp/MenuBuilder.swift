import AppKit
import EditorCore

/// Builds the menu bar and the menus shared with the tab bar and status bar.
enum MenuBuilder {
    /// Commands travel the responder chain (target nil), so they reach whichever app window is in front.
    /// `controller` is that window's controller, for menus filled on demand.
    static weak var fallback: MainWindowController?
    static var controller: MainWindowController? {
        get {
            for w in [NSApp.keyWindow, NSApp.mainWindow] { if let c = w?.windowController as? MainWindowController { return c } }
            return fallback
        }
        set { fallback = newValue }
    }

    @discardableResult
    static func item(_ menu: NSMenu, _ title: String, _ action: Selector?, _ key: String = "",
                     _ mods: NSEvent.ModifierFlags = .command, tag: Int = 0, object: Any? = nil, firstResponder: Bool = false) -> NSMenuItem {
        let i = menu.addItem(withTitle: L(UIText(key: title)), action: action, keyEquivalent: key)
        i.englishTitle = title
        i.keyEquivalentModifierMask = key.isEmpty ? [] : mods
        i.tag = tag
        i.representedObject = object
        _ = firstResponder
        return i
    }

    static func submenu(_ menu: NSMenu, _ title: String) -> NSMenu {
        let shown = L(UIText(key: title))
        let sub = NSMenu(title: shown)
        let item = menu.addItem(withTitle: shown, action: nil, keyEquivalent: "")
        item.englishTitle = title
        item.submenu = sub
        return sub
    }

    static func mainMenu(appName: String, recentDelegate: NSMenuDelegate, windowDelegate: NSMenuDelegate) -> NSMenu {
        let main = NSMenu()
        typealias C = MainWindowController

        // App menu
        let appMenu = submenu(main, appName)
        let about = appMenu.addItem(withTitle: L("About \(appName)"), action: #selector(AppDelegate.showAbout(_:)), keyEquivalent: "")
        about.target = NSApp.delegate
        let updates = appMenu.addItem(withTitle: L("Check for Updates…"), action: #selector(AppDelegate.checkForUpdates(_:)), keyEquivalent: "")
        updates.target = NSApp.delegate
        appMenu.addItem(.separator())
        item(appMenu, "Settings…", #selector(C.showPreferences(_:)), ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Hide \(appName)"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = appMenu.addItem(withTitle: L("Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: L("Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Quit \(appName)"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // File
        let file = submenu(main, "File")
        item(file, "New", #selector(C.newDocumentAction(_:)), "n")
        item(file, "Open…", #selector(C.openDocumentAction(_:)), "o")
        let recent = submenu(file, "Open Recent")
        recent.delegate = recentDelegate
        item(file, "Restore Recent Closed File", #selector(C.restoreRecentClosed(_:)), "t", [.command, .shift])
        let folder = submenu(file, "Open Containing Folder")
        item(folder, "Reveal in Finder", #selector(C.revealInFinder(_:)))
        item(folder, "Open in Terminal", #selector(C.openInTerminal(_:)))
        item(folder, "Folder as Workspace", #selector(C.containingFolderAsWorkspace(_:)))
        item(file, "Open in Default Viewer", #selector(C.openInDefaultViewer(_:)))
        item(file, "Open Folder as Workspace…", #selector(C.openFolderAsWorkspace(_:)))
        item(file, "Reload from Disk", #selector(C.reloadFromDisk(_:)), "r", [.command, .option])
        file.addItem(.separator())
        item(file, "Save", #selector(C.saveDocumentAction(_:)), "s")
        item(file, "Save As…", #selector(C.saveDocumentAsAction(_:)), "s", [.command, .shift])
        item(file, "Save a Copy As…", #selector(C.saveCopyAs(_:)))
        item(file, "Save All", #selector(C.saveAllAction(_:)), "s", [.command, .option])
        item(file, "Rename…", #selector(C.renameDocument(_:)))
        file.addItem(.separator())
        item(file, "Close", #selector(C.closeTabAction(_:)), "w")
        item(file, "Close All", #selector(C.closeAll(_:)), "w", [.command, .option])
        let multi = submenu(file, "Close Multiple Documents")
        item(multi, "Close All but Current Document", #selector(C.closeOthers(_:)))
        item(multi, "Close All but Pinned Documents", #selector(C.closeAllButPinned(_:)))
        item(multi, "Close All to the Left", #selector(C.closeLeft(_:)))
        item(multi, "Close All to the Right", #selector(C.closeRight(_:)))
        item(multi, "Close All Unchanged", #selector(C.closeUnchanged(_:)))
        item(file, "Move to Trash", #selector(C.moveToTrash(_:)))
        file.addItem(.separator())
        item(file, "Load Session…", #selector(C.loadSessionAction(_:)))
        item(file, "Save Session…", #selector(C.saveSessionAction(_:)))
        file.addItem(.separator())
        let export = submenu(file, "Export")
        item(export, "Export to HTML…", #selector(C.exportHTML(_:)))
        item(export, "Export to RTF…", #selector(C.exportRTF(_:)))
        file.addItem(.separator())
        item(file, "Page Setup…", #selector(C.pageSetupAction(_:)), "p", [.command, .shift])
        item(file, "Print…", #selector(C.printAction(_:)), "p")
        item(file, "Print Now", #selector(C.printNowAction(_:)))

        // Edit
        editMenu(main)

        searchMenu(main)

        viewMenu(main)

        // Encoding
        let enc = encodingMenu(); enc.title = L("Encoding")
        let encItem = main.addItem(withTitle: L("Encoding"), action: nil, keyEquivalent: "")
        encItem.englishTitle = "Encoding"
        encItem.submenu = enc

        // Language
        let lang = languageMenu(catalog: AppState.shared.catalog); lang.title = L("Language")
        let langItem = main.addItem(withTitle: L("Language"), action: nil, keyEquivalent: "")
        langItem.englishTitle = "Language"
        langItem.submenu = lang

        // Settings
        let settingsMenu = submenu(main, "Settings")
        item(settingsMenu, "Preferences…", #selector(C.showPreferences(_:)))
        item(settingsMenu, "Style Configurator…", #selector(C.showStyleConfigurator(_:)))
        item(settingsMenu, "Shortcut Mapper…", #selector(C.showShortcutMapper(_:)))
        let importMenu = submenu(settingsMenu, "Import")
        item(importMenu, "Import Style Themes…", #selector(C.importStyleThemes(_:)))
        item(importMenu, "Import Shortcuts (shortcuts.xml)…", #selector(C.importShortcuts(_:)))
        item(importMenu, "Import Context Menu (contextMenu.xml)…", #selector(C.importContextMenu(_:)))
        item(importMenu, "Install Extension…", #selector(C.installExtensionFromFile(_:)))
        settingsMenu.addItem(.separator())
        item(settingsMenu, "Edit Popup ContextMenu", #selector(C.editContextMenu(_:)))
        item(settingsMenu, "Edit Tab ContextMenu", #selector(C.editTabContextMenu(_:)))

        // Macro, Run, Tools
        fillMacroMenu(submenu(main, "Macro"), macros: UserCommands(defaults: AppState.shared.settings.defaults).macros)
        fillRunMenu(submenu(main, "Run"), commands: UserCommands(defaults: AppState.shared.settings.defaults).runCommands)
        toolsMenu(main)
        // Extensions (Notepad++'s Plugins menu)
        ExtensionsMenu.fill(submenu(main, ExtensionsMenu.title))

        // Window
        let window = submenu(main, "Window")
        window.delegate = windowDelegate
        NSApp.windowsMenu = window
        // Help
        let help = submenu(main, "Help")
        item(help, "Command Line Arguments…", #selector(C.showCommandLineHelp(_:)))
        item(help, "Writing Extensions", #selector(C.showExtensionGuide(_:)))
        // Web links from branding.env; an empty address leaves its item out.
        let links = AppLinks.configured
        if !links.isEmpty { help.addItem(.separator()) }
        for l in links { item(help, l.title, #selector(C.openHelpLink(_:))).representedObject = l.key }
        help.addItem(.separator())
        item(help, "Debug Info…", #selector(C.showDebugInfo(_:)))
        NSApp.helpMenu = help
        return main
    }

    /// Edit menu, in the original's order, with Mac shortcuts.
    static func editMenu(_ main: NSMenu) {
        typealias C = MainWindowController
        let edit = submenu(main, "Edit")
        item(edit, "Undo", #selector(C.undoAction(_:)), "z")
        item(edit, "Redo", #selector(C.redoAction(_:)), "z", [.command, .shift])
        edit.addItem(.separator())
        item(edit, "Cut", #selector(C.cutAction(_:)), "x")
        item(edit, "Copy", #selector(C.copyAction(_:)), "c")
        item(edit, "Paste", #selector(C.pasteAction(_:)), "v")
        item(edit, "Delete", #selector(C.deleteAction(_:)))
        item(edit, "Select All", #selector(C.selectAllAction(_:)), "a")
        item(edit, "Begin/End Select", #selector(C.beginEndSelect(_:)), "b", [.command, .shift])
        item(edit, "Begin/End Select in Column Mode", #selector(C.beginEndSelectColumn(_:)), "b", [.command, .shift, .option])
        edit.addItem(.separator())

        let insert = submenu(edit, "Insert")
        item(insert, "Date Time (short)", #selector(C.insertDateTime(_:)), tag: 0)
        item(insert, "Date Time (long)", #selector(C.insertDateTime(_:)), tag: 1)
        item(insert, "Date Time (customized)", #selector(C.insertDateTime(_:)), tag: 2)

        let clip = submenu(edit, "Copy to Clipboard")
        item(clip, "Copy Current Full File Path", #selector(C.copyFullPath(_:)))
        item(clip, "Copy Current Filename", #selector(C.copyFileName(_:)))
        item(clip, "Copy Current Dir. Path", #selector(C.copyFolderPath(_:)))
        clip.addItem(.separator())
        item(clip, "Copy All Filenames", #selector(C.copyAllFileNames(_:)))
        item(clip, "Copy All File Paths", #selector(C.copyAllFilePaths(_:)))
        clip.addItem(.separator())
        item(clip, "Copy Text with Syntax Highlighting", #selector(C.copyStyled(_:)), tag: 2)
        item(clip, "Copy as RTF", #selector(C.copyStyled(_:)), tag: 0)
        item(clip, "Copy as HTML", #selector(C.copyStyled(_:)), tag: 1)

        let indent = submenu(edit, "Indent")
        item(indent, "Increase Line Indent", #selector(C.increaseIndent(_:)), "]")
        item(indent, "Decrease Line Indent", #selector(C.decreaseIndent(_:)), "[")

        let caseMenu = submenu(edit, "Convert Case to")
        let cases: [(String, CaseConversion, String, NSEvent.ModifierFlags)] = [
            ("UPPERCASE", .upper, "u", [.command, .shift]), ("lowercase", .lower, "u", [.command, .control]),
            ("Proper Case", .proper, "u", [.command, .option]), ("Proper Case (blend)", .properBlend, "u", [.command, .option, .shift]), // l10n
            ("Sentence case", .sentence, "u", [.command, .option, .control]), ("Sentence case (blend)", .sentenceBlend, "u", [.command, .option, .control, .shift]), // l10n
            ("iNVERT cASE", .invert, "", []), ("ranDOm CasE", .random, "", []),
        ]
        for (t, c, k, m) in cases { item(caseMenu, t, #selector(C.convertCase(_:)), k, m, tag: c.rawValue) }

        let lines = submenu(edit, "Line Operations")
        item(lines, "Duplicate Current Line", #selector(C.duplicateLine(_:)))
        item(lines, "Remove Duplicate Lines", #selector(C.removeDuplicateLines(_:)))
        item(lines, "Remove Consecutive Duplicate Lines", #selector(C.removeConsecutiveDuplicateLines(_:)))
        item(lines, "Split Lines", #selector(C.splitLines(_:)), "i", [.command, .control])
        item(lines, "Join Lines", #selector(C.joinLines(_:)), "j", [.command, .control])
        item(lines, "Move Up Current Line", #selector(C.moveLineUp(_:)), String(UnicodeScalar(NSUpArrowFunctionKey)!), [.command, .option])
        item(lines, "Move Down Current Line", #selector(C.moveLineDown(_:)), String(UnicodeScalar(NSDownArrowFunctionKey)!), [.command, .option])
        item(lines, "Remove Empty Lines", #selector(C.removeEmptyLines(_:)))
        item(lines, "Remove Empty Lines (Containing Blank characters)", #selector(C.removeBlankLines(_:)))
        item(lines, "Insert Blank Line Above Current", #selector(C.insertLineAbove(_:)), "\r", [.command, .shift])
        item(lines, "Insert Blank Line Below Current", #selector(C.insertLineBelow(_:)), "\r", [.command])
        item(lines, "Reverse Line Order", #selector(C.reverseLines(_:)))
        item(lines, "Randomize Line Order", #selector(C.randomizeLines(_:)))
        lines.addItem(.separator())
        let sorts: [(String, LineSort)] = [("Lexicographically", .lexicographic), ("Lex. Ignoring Case", .lexicographicIgnoreCase),
                                           ("In Locale Order", .locale), ("By Length", .length), ("As Integers", .integer), // l10n
                                           ("As Decimals (Comma)", .decimalComma), ("As Decimals (Dot)", .decimalDot)]
        for (t, k) in sorts {
            item(lines, L("Sort Lines \(t) Ascending"), #selector(C.sortLines(_:)), tag: k.rawValue * 2)
            item(lines, L("Sort Lines \(t) Descending"), #selector(C.sortLines(_:)), tag: k.rawValue * 2 + 1)
        }

        let comment = submenu(edit, "Comment/Uncomment")
        item(comment, "Toggle Single Line Comment", #selector(C.toggleLineComment(_:)), "/")
        item(comment, "Single Line Comment", #selector(C.lineComment(_:)))
        item(comment, "Single Line Uncomment", #selector(C.lineUncomment(_:)))
        item(comment, "Block Comment", #selector(C.blockComment(_:)), "/", [.command, .option])
        item(comment, "Block Uncomment", #selector(C.blockUncomment(_:)))

        let auto = submenu(edit, "Auto-Completion")
        item(auto, "Function Completion", #selector(C.functionCompletion(_:)), "\u{1b}", [.option])
        item(auto, "Word Completion", #selector(C.wordCompletion(_:)), "\r", [.control])
        item(auto, "Function Parameters Hint", #selector(C.parameterHint(_:)), " ", [.control, .shift])
        item(auto, "Function Parameters Previous Hint", #selector(C.previousParameterHint(_:)))
        item(auto, "Function Parameters Next Hint", #selector(C.nextParameterHint(_:)))
        item(auto, "Path Completion", #selector(C.pathCompletion(_:)))

        let eolItem = edit.addItem(withTitle: L("EOL Conversion"), action: nil, keyEquivalent: "")

        eolItem.englishTitle = "EOL Conversion"

        eolItem.submenu = lineEndingMenu()

        let blank = submenu(edit, "Blank Operations")
        item(blank, "Trim Trailing Space", #selector(C.trimTrailingSpace(_:)))
        item(blank, "Trim Leading Space", #selector(C.trimLeadingSpace(_:)))
        item(blank, "Trim Leading and Trailing Space", #selector(C.trimBothSpace(_:)))
        item(blank, "EOL to Space", #selector(C.eolToSpace(_:)))
        item(blank, "Trim both and EOL to Space", #selector(C.trimBothAndEOLToSpace(_:)))
        blank.addItem(.separator())
        item(blank, "TAB to Space", #selector(C.tabToSpace(_:)))
        item(blank, "Space to TAB (All)", #selector(C.spaceToTabAll(_:)))
        item(blank, "Space to TAB (Leading)", #selector(C.spaceToTabLeading(_:)))

        let paste = submenu(edit, "Paste Special")
        item(paste, "Paste HTML Content", #selector(C.pasteHTML(_:)))
        item(paste, "Paste RTF Content", #selector(C.pasteRTF(_:)))
        paste.addItem(.separator())
        item(paste, "Copy Binary Content", #selector(C.copyBinary(_:)))
        item(paste, "Cut Binary Content", #selector(C.cutBinary(_:)))
        item(paste, "Paste Binary Content", #selector(C.pasteBinary(_:)))

        let onSel = submenu(edit, "On Selection")
        item(onSel, "Open File", #selector(C.openSelectedFile(_:)))
        item(onSel, "Reveal in Finder", #selector(C.revealSelectedPath(_:)))
        item(onSel, "Redact Selection █ (Shift: ●)", #selector(C.redactSelection(_:)))
        item(onSel, "Search on Internet", #selector(C.searchOnInternet(_:)))
        item(onSel, "Change Search Engine…", #selector(C.changeSearchEngine(_:)))
        edit.addItem(.separator())

        let modes = ["Ignore Case & Whole Word", "Match Case Only", "Match Whole Word Only", "Match Case & Whole Word"] // l10n
        let msAll = submenu(edit, "Multi-select All")
        let msNext = submenu(edit, "Multi-select Next")
        for (i, t) in modes.enumerated() {
            item(msAll, t, #selector(C.multiSelectAll(_:)), tag: i)
            item(msNext, t, #selector(C.multiSelectNext(_:)), tag: i)
        }
        item(edit, "Undo the Latest Added Multi-Select", #selector(C.undoLatestMultiSelect(_:)))
        item(edit, "Skip Current & Go to Next Multi-select", #selector(C.skipMultiSelect(_:)))
        edit.addItem(.separator())
        item(edit, "Column Mode…", #selector(C.columnModeTip(_:)))
        item(edit, "Column Editor…", #selector(C.columnEditor(_:)), "c", [.command, .option])
        edit.addItem(.separator())
        let ro = submenu(edit, "Read-Only in \(AppFolders.appName)")
        item(ro, "Read-Only on Current Document", #selector(C.toggleReadOnly(_:)))
        item(ro, "Read-Only for All Documents", #selector(C.readOnlyAll(_:)))
        item(ro, "Clear Read-Only for All Documents", #selector(C.clearReadOnlyAll(_:)))
        item(edit, "Locked in Finder", #selector(C.toggleFileLocked(_:)))
        edit.addItem(.separator())
        item(edit, "Text Direction RTL", #selector(C.textRTL(_:)), "r", [.command, .option, .control])
        item(edit, "Text Direction LTR", #selector(C.textLTR(_:)), "l", [.command, .option, .control])
        item(edit, "Overtype Mode", #selector(C.toggleOvertype(_:)))
        edit.addItem(.separator())
        item(edit, "Character Panel", #selector(C.toggleCharacterPanel(_:)))
        item(edit, "Clipboard History", #selector(C.toggleClipboardHistory(_:)))
    }

    /// View menu, in the original's order.
    static func viewMenu(_ main: NSMenu) {
        typealias C = MainWindowController
        let view = submenu(main, "View")
        item(view, "Always on Top", #selector(C.toggleAlwaysOnTop(_:)))
        let full = view.addItem(withTitle: L("Toggle Full Screen Mode"), action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        full.keyEquivalentModifierMask = [.command, .control]
        item(view, "Post-It", #selector(C.togglePostIt(_:)), "\u{F70F}", [])   // F12
        item(view, "Distraction Free Mode", #selector(C.toggleDistractionFree(_:)))
        view.addItem(.separator())
        let browsers = submenu(view, "View Current File in")
        for (i, b) in ViewCommands.browsers.enumerated() { item(browsers, b.name, #selector(C.viewInBrowser(_:)), tag: i) }
        view.addItem(.separator())
        let sym = submenu(view, "Show Symbol")
        item(sym, "Show Space and Tab", #selector(C.toggleSymbol(_:)), tag: 0)
        item(sym, "Show End of Line", #selector(C.toggleSymbol(_:)), tag: 1)
        item(sym, "Show Non-Printing Characters", #selector(C.toggleSymbol(_:)), tag: 2)
        item(sym, "Show Control Characters & Unicode EOL", #selector(C.toggleSymbol(_:)), tag: 3)
        item(sym, "Show All Characters", #selector(C.toggleSymbol(_:)), tag: 4)
        sym.addItem(.separator())
        item(sym, "Show Indent Guide", #selector(C.toggleSymbol(_:)), tag: 5)
        item(sym, "Show Wrap Symbol", #selector(C.toggleSymbol(_:)), tag: 6)
        let zoom = submenu(view, "Zoom")
        item(zoom, "Zoom In", #selector(C.zoomInAction(_:)), "+")
        item(zoom, "Zoom Out", #selector(C.zoomOutAction(_:)), "-")
        item(zoom, "Restore Default Zoom", #selector(C.zoomResetAction(_:)), "0")
        zoom.addItem(.separator())
        item(zoom, "Synchronize Across Views", #selector(C.toggleSyncZoom(_:)))
        let move = submenu(view, "Move/Clone Current Document")
        item(move, "Move to Other View", #selector(C.moveToOtherViewAction(_:)))
        item(move, "Clone to Other View", #selector(C.cloneToOtherViewAction(_:)))
        item(move, "Move to New Window", #selector(C.moveToNewWindow(_:)))
        item(move, "Open in New Window", #selector(C.openInNewWindow(_:)))
        let tab = submenu(view, "Tab")
        let ordinals = ["1st", "2nd", "3rd", "4th", "5th", "6th", "7th", "8th", "9th"]
        for (i, o) in ordinals.enumerated() { item(tab, L("\(o) Tab"), #selector(C.goToTab(_:)), "\(i + 1)", .command, tag: i) }
        item(tab, "First Tab", #selector(C.goToTab(_:)), tag: 100)
        item(tab, "Last Tab", #selector(C.goToTab(_:)), tag: 101)
        item(tab, "Next Tab", #selector(C.nextTab(_:)))
        item(tab, "Previous Tab", #selector(C.previousTab(_:)))
        tab.addItem(.separator())
        item(tab, "Move to Start", #selector(C.moveTabToStart(_:)))
        item(tab, "Move to End", #selector(C.moveTabToEnd(_:)))
        item(tab, "Move Tab Forward", #selector(C.moveTabForward(_:)))
        item(tab, "Move Tab Backward", #selector(C.moveTabBackward(_:)))
        tab.addItem(.separator())
        for i in 1...5 { colorItem(tab, i) }
        item(tab, "Remove Color", #selector(C.applyTabColor(_:)), tag: 0)
        tab.addItem(.separator())
        item(tab, "Pin Tab", #selector(C.togglePinAction(_:)))
        item(view, "Word Wrap", #selector(C.toggleWordWrap(_:)))
        item(view, "Focus on Another View", #selector(C.focusOtherView(_:)), "\u{F70B}", [])   // F8
        item(view, "Hide Lines", #selector(C.hideLinesAction(_:)), "h", [.command, .control])
        view.addItem(.separator())
        item(view, "Fold All", #selector(C.foldAll(_:)), "\u{F702}", [.command, .option, .shift])
        item(view, "Unfold All", #selector(C.unfoldAll(_:)), "\u{F703}", [.command, .option, .shift])
        item(view, "Fold Current Level", #selector(C.foldCurrent(_:)), "\u{F702}", [.command, .option])
        item(view, "Unfold Current Level", #selector(C.unfoldCurrent(_:)), "\u{F703}", [.command, .option])
        let fold = submenu(view, "Fold Level"), unfold = submenu(view, "Unfold Level")
        for n in 1...8 {
            item(fold, "\(n)", #selector(C.foldLevel(_:)), tag: n)
            item(unfold, "\(n)", #selector(C.unfoldLevel(_:)), tag: n)
        }
        view.addItem(.separator())
        item(view, "Summary…", #selector(C.showSummary(_:)))
        view.addItem(.separator())
        let project = submenu(view, "Project")
        for n in 1...3 { item(project, L("Project Panel \(n)"), #selector(C.toggleProjectPanel(_:)), tag: n) }
        item(view, "Folder as Workspace", #selector(C.toggleFolderWorkspace(_:)))
        item(view, "Document Map", #selector(C.toggleDocumentMap(_:)))
        item(view, "Document List", #selector(C.toggleDocumentList(_:)))
        item(view, "Function List", #selector(C.toggleFunctionList(_:)))
        view.addItem(.separator())
        item(view, "Synchronize Vertical Scrolling", #selector(C.toggleSyncVertical(_:)))
        item(view, "Synchronize Horizontal Scrolling", #selector(C.toggleSyncHorizontal(_:)))
        view.addItem(.separator())
        item(view, "Monitoring (tail -f)", #selector(C.toggleMonitoring(_:)))
        view.addItem(.separator())
        let tb = view.addItem(withTitle: L("Show Toolbar"), action: #selector(NSWindow.toggleToolbarShown(_:)), keyEquivalent: "t")
        tb.keyEquivalentModifierMask = [.command, .option]
        view.addItem(withTitle: L("Customize Toolbar…"), action: #selector(NSWindow.runToolbarCustomizationPalette(_:)), keyEquivalent: "")
    }

    /// "Apply Color N" with a swatch of the colour.
    @discardableResult
    static func colorItem(_ menu: NSMenu, _ n: Int, object: Any? = nil) -> NSMenuItem {
        let it = item(menu, L("Apply Color \(n)"), #selector(MainWindowController.applyTabColor(_:)), tag: n, object: object)
        let img = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
            TabColors.color(n).setFill(); NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3).fill(); return true
        }
        it.image = img
        return it
    }

    /// Macro menu: recording, playback, the Shortcut Mapper, saved macros (grouped by folder), and a Delete submenu.
    static func fillMacroMenu(_ m: NSMenu, macros: [Macro]) {
        typealias C = MainWindowController
        m.removeAllItems()
        item(m, "Start Recording", #selector(C.startRecordingMacro(_:)), "r", [.command, .shift])
        item(m, "Stop Recording", #selector(C.stopRecordingMacro(_:)), "r", [.command, .shift, .option])
        // Shortcut only (row 2.140): hidden, no default key; a key given in the Shortcut Mapper works while hidden.
        let toggle = item(m, "Toggle Macro Recording", #selector(C.toggleRecordingMacro(_:)))
        toggle.isHidden = true; toggle.allowsKeyEquivalentWhenHidden = true
        item(m, "Playback", #selector(C.playbackMacro(_:)), "p", [.command, .shift, .option])
        item(m, "Save Current Recorded Macro…", #selector(C.saveRecordedMacro(_:)))
        item(m, "Run a Macro Multiple Times…", #selector(C.runMacroMultipleTimes(_:)))
        item(m, "Modify Shortcut/Delete Macro…", #selector(C.showShortcutMapperMacros(_:)))
        guard !macros.isEmpty else { return }
        m.addItem(.separator())
        addSaved(m, macros.map { ($0.name, $0.folder, $0.key) }, #selector(C.runSavedMacro(_:)))
        m.addItem(.separator())
        let del = submenu(m, "Delete Macro")
        for (i, x) in macros.enumerated() { item(del, x.name, #selector(C.deleteSavedMacro(_:)), tag: i) }
    }

    /// Run menu: Run…, saved commands (grouped by folder), Delete submenu, and the validation item.
    static func fillRunMenu(_ m: NSMenu, commands: [RunCommand]) {
        typealias C = MainWindowController
        m.removeAllItems()
        item(m, "Run…", #selector(C.runDialog(_:)), "r")
        item(m, "Validate Saved Commands and Macros", #selector(C.validateSavedCommands(_:)))
        item(m, "Modify Shortcut/Delete Command…", #selector(C.showShortcutMapperRun(_:)))
        guard !commands.isEmpty else { return }
        m.addItem(.separator())
        addSaved(m, commands.map { ($0.name, $0.folder, $0.key) }, #selector(C.runSavedCommand(_:)))
        m.addItem(.separator())
        let del = submenu(m, "Delete Command")
        for (i, x) in commands.enumerated() { item(del, x.name, #selector(C.deleteSavedCommand(_:)), tag: i) }
    }

    private static func addSaved(_ m: NSMenu, _ list: [(String, String?, KeyBinding?)], _ action: Selector) {
        var folders: [String: NSMenu] = [:]
        for (i, (name, folder, key)) in list.enumerated() {
            var target = m
            if let f = folder, !f.isEmpty {
                if folders[f] == nil { folders[f] = submenu(m, f) }
                target = folders[f]!
            }
            let it = item(target, name, action, key?.key ?? "", NSEvent.ModifierFlags(rawValue: key?.modifiers ?? 0), tag: i)
            it.toolTip = name
        }
    }

    /// Tools menu: MD5 / SHA-1 / SHA-256 / SHA-512.
    static func toolsMenu(_ main: NSMenu) {
        typealias C = MainWindowController
        let tools = submenu(main, "Tools")
        for k in HashKind.allCases {
            let m = submenu(tools, k.name)
            item(m, "Generate…", #selector(C.hashFromText(_:)), tag: k.rawValue)
            item(m, "Generate from Files…", #selector(C.hashFromFiles(_:)), tag: k.rawValue)
            item(m, "Generate from Selection into Clipboard", #selector(C.hashSelectionToClipboard(_:)), tag: k.rawValue)
        }
        tools.addItem(.separator())
        // The original's MIME Tools and Converter plugins, built in.
        let mime = submenu(tools, "MIME Tools")
        let mimeItems = ["Base64 Encode", "Base64 Encode with Padding", "Base64 Encode with Unix EOL", "Base64 Encode by Line",
                         "Base64 Decode", "Base64 Decode Strict", "Base64 Decode by Line", "-",
                         "Quoted-printable Encode", "Quoted-printable Decode", "-",
                         "URL Encode (RFC1738)", "URL Encode (RFC1738) by Line", "URL Encode (Extended)", "URL Encode (Extended) by Line",
                         "URL Encode (Full)", "URL Encode (Full) by Line", "URL Decode", "-", "SAML Decode"]
        var tag = 0
        for t in mimeItems {
            if t == "-" { mime.addItem(.separator()); continue }
            item(mime, t, #selector(C.mimeTool(_:)), tag: tag); tag += 1
        }
        let conv = submenu(tools, "Converter")
        item(conv, "ASCII -> HEX", #selector(C.asciiToHex(_:)))
        item(conv, "HEX -> ASCII", #selector(C.hexToAscii(_:)))
        conv.addItem(.separator())
        item(conv, "Conversion Panel", #selector(C.showConversionPanel(_:)))
        item(conv, "Options…", #selector(C.showConverterOptions(_:)))
    }

    static func fkey(_ n: Int) -> String { String(UnicodeScalar(NSF1FunctionKey + n - 1)!) }

    /// Search menu, in the original's order, with Mac shortcuts (⌘F family, ⌘G for Find Next).
    static func searchMenu(_ main: NSMenu) {
        typealias C = MainWindowController
        let m = submenu(main, "Search")
        item(m, "Find…", #selector(C.findAction(_:)), "f")
        item(m, "Find in Files…", #selector(C.findInFilesAction(_:)), "f", [.command, .shift])
        item(m, "Find Next", #selector(C.findNextAction(_:)), "g")
        item(m, "Find Previous", #selector(C.findPreviousAction(_:)), "g", [.command, .shift])
        item(m, "Select and Find Next", #selector(C.selectAndFindNext(_:)), "g", [.command, .option])
        item(m, "Select and Find Previous", #selector(C.selectAndFindPrevious(_:)), "g", [.command, .option, .shift])
        item(m, "Find (Volatile) Next", #selector(C.volatileFindNext(_:)), "g", [.command, .option, .control])
        item(m, "Find (Volatile) Previous", #selector(C.volatileFindPrevious(_:)), "g", [.command, .option, .control, .shift])
        item(m, "Use Selection for Find", #selector(C.useSelectionForFind(_:)), "e")
        item(m, "Replace…", #selector(C.replaceAction(_:)), "f", [.command, .option])
        item(m, "Incremental Search", #selector(C.incrementalSearchAction(_:)), "i", [.command, .option])
        item(m, "Search Results Window", #selector(C.searchResultsWindow(_:)), "r", [.command, .control])
        item(m, "Next Search Result", #selector(C.nextSearchResult(_:)), fkey(4), [])
        item(m, "Previous Search Result", #selector(C.previousSearchResult(_:)), fkey(4), [.shift])
        item(m, "Go to…", #selector(C.goToAction(_:)), "l")
        item(m, "Go to Matching Brace", #selector(C.goToMatchingBrace(_:)), "b")
        item(m, "Select All In-between {} [] or ()", #selector(C.selectInBetween(_:)), "b", [.command, .option])
        item(m, "Mark…", #selector(C.markAction(_:)), "m", [.command, .control])
        m.addItem(.separator())
        let history = submenu(m, "Change History")
        item(history, "Go to Next Change", #selector(C.nextChange(_:)))
        item(history, "Go to Previous Change", #selector(C.previousChange(_:)))
        item(history, "Clear Change History", #selector(C.clearChangeHistory(_:)))
        m.addItem(.separator())
        let ordinals = ["1st", "2nd", "3rd", "4th", "5th"]
        let all = submenu(m, "Style All Occurrences of Token")
        let one = submenu(m, "Style One Token")
        let clear = submenu(m, "Clear Style")
        let up = submenu(m, "Jump Up")
        let down = submenu(m, "Jump Down")
        let copy = submenu(m, "Copy Styled Text")
        for (i, o) in ordinals.enumerated() {
            item(all, L("Using \(o) Style"), #selector(C.styleAllOccurrences(_:)), tag: i + 1)
            item(one, L("Using \(o) Style"), #selector(C.styleOneToken(_:)), tag: i + 1)
            item(clear, L("Clear \(o) Style"), #selector(C.clearStyle(_:)), tag: i + 1)
            item(up, L("\(o) Style"), #selector(C.jumpUp(_:)), "\(i + 1)", [.control, .option, .command], tag: i + 1)
            item(down, L("\(o) Style"), #selector(C.jumpDown(_:)), "\(i + 1)", [.control, .option], tag: i + 1)
            item(copy, L("\(o) Style"), #selector(C.copyStyledText(_:)), tag: i + 1)
        }
        item(clear, "Clear all Styles", #selector(C.clearStyle(_:)), tag: 6)
        item(up, "Find Mark Style", #selector(C.jumpUp(_:)), "0", [.control, .option, .command], tag: 0)
        item(down, "Find Mark Style", #selector(C.jumpDown(_:)), "0", [.control, .option], tag: 0)
        item(copy, "All Styles", #selector(C.copyStyledText(_:)), tag: 6)
        item(copy, "Find Mark Style", #selector(C.copyStyledText(_:)), tag: 0)
        m.addItem(.separator())
        let bm = submenu(m, "Bookmark")
        fillBookmarkMenu(bm)
        m.addItem(.separator())
        item(m, "Find Characters in Range…", #selector(C.findCharactersInRange(_:)))
    }

    static func fillBookmarkMenu(_ bm: NSMenu) {
        typealias C = MainWindowController
        item(bm, "Toggle Bookmark", #selector(C.toggleBookmarkAction(_:)), fkey(2), [.command])
        item(bm, "Next Bookmark", #selector(C.nextBookmark(_:)), fkey(2), [])
        item(bm, "Previous Bookmark", #selector(C.previousBookmark(_:)), fkey(2), [.shift])
        item(bm, "Clear All Bookmarks", #selector(C.clearBookmarks(_:)))
        item(bm, "Cut Bookmarked Lines", #selector(C.cutBookmarkedLines(_:)))
        item(bm, "Copy Bookmarked Lines", #selector(C.copyBookmarkedLines(_:)))
        item(bm, "Paste to (Replace) Bookmarked Lines", #selector(C.pasteToBookmarkedLines(_:)))
        item(bm, "Remove Bookmarked Lines", #selector(C.removeBookmarkedLines(_:)))
        item(bm, "Remove Non-Bookmarked Lines", #selector(C.removeNonBookmarkedLines(_:)))
        item(bm, "Inverse Bookmark", #selector(C.inverseBookmarks(_:)))
    }

    /// Items rebuilt each time the Window menu opens: tab navigation, sorting, then the open documents (up to 40).
    static func fillWindowMenu(_ menu: NSMenu) {
        typealias C = MainWindowController
        menu.removeAllItems()
        let mini = menu.addItem(withTitle: L("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        mini.keyEquivalentModifierMask = .command
        menu.addItem(withTitle: L("Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        item(menu, "Show Next Tab", #selector(C.nextTab(_:)), "]", [.command, .shift])
        item(menu, "Show Previous Tab", #selector(C.previousTab(_:)), "[", [.command, .shift])
        item(menu, "Next Tab", #selector(C.nextTab(_:)), "\t", [.control]).isAlternate = false
        item(menu, "Previous Tab", #selector(C.previousTab(_:)), "\t", [.control, .shift])
        item(menu, "Move Tab Forward", #selector(C.moveTabForward(_:)), "]", [.command, .option, .shift])
        item(menu, "Move Tab Backward", #selector(C.moveTabBackward(_:)), "[", [.command, .option, .shift])
        item(menu, "Windows…", #selector(C.showWindowsDialog(_:)))
        let sort = submenu(menu, "Sort By")
        for (i, t) in ["Name A to Z", "Name Z to A", "Path A to Z", "Path Z to A", "Type A to Z", "Type Z to A", // l10n
                       "Content Length Ascending", "Content Length Descending", "Modified Time Ascending", // l10n
                       "Modified Time Descending"].enumerated() { // l10n
            item(sort, t, #selector(C.sortTabs(_:)), tag: i)
        }
        guard let c = controller else { return }
        menu.addItem(.separator())
        for (i, d) in c.documents.prefix(40).enumerated() {
            let it = item(menu, AppState.shared.settings.unsavedPrefix(d.isModified) + d.displayName, #selector(C.selectDocumentFromMenu(_:)), tag: i)
            it.state = i == c.activeTab ? .on : .off
            it.toolTip = d.toolTip
        }
    }

    static func fillRecentMenu(_ menu: NSMenu) {
        typealias C = MainWindowController
        menu.removeAllItems()
        let paths = AppState.shared.recent.paths
        let settings = AppState.shared.settings
        for p in paths {
            // Preferences › Recent Files History › Display: file name, full path, or the path cut to N characters.
            let it = item(menu, settings.recentTitle(p), #selector(C.openRecent(_:)), object: p)
            it.toolTip = p
        }
        if !paths.isEmpty { menu.addItem(.separator()) }
        item(menu, "Open All Recent Files", #selector(C.openAllRecent(_:)))
        item(menu, "Empty Recent Files List", #selector(C.clearRecent(_:)))
    }

    static func lineEndingMenu() -> NSMenu {
        let m = NSMenu(title: L("EOL Conversion"))
        for (i, le) in LineEnding.allCases.enumerated() {
            item(m, le.displayName, #selector(MainWindowController.setLineEnding(_:)), tag: i)
        }
        return m
    }

    static func encodingMenu() -> NSMenu {
        typealias C = MainWindowController
        let m = NSMenu(title: L("Encoding"))
        for e in [TextEncoding.ansi, .utf8, .utf8BOM, .utf16BE, .utf16LE] {
            item(m, e.displayName, #selector(C.setEncoding(_:)), object: e)
        }
        let sets = submenu(m, "Character Sets")
        for region in CharacterSets.regions {
            let r = submenu(sets, region)
            for cs in CharacterSets.all where cs.region == region {
                item(r, cs.name, #selector(C.setEncoding(_:)), object: TextEncoding.charset(cs.iana))
            }
        }
        m.addItem(.separator())
        for e in [TextEncoding.ansi, .utf8, .utf8BOM, .utf16BE, .utf16LE] {
            item(m, L("Convert to \(e.displayName)"), #selector(C.convertEncoding(_:)), object: e)
        }
        return m
    }

    /// Normal Text, then the languages: one submenu per first letter when the menu is compact (Preferences ›
    /// Language, default), otherwise one flat list. Languages moved to "Disabled items" are left out.
    static func languageMenu(catalog: LanguageCatalog) -> NSMenu {
        let m = NSMenu(title: L("Language"))
        let settings = AppState.shared.settings
        let hidden = Set(settings.hiddenLanguages)
        let langs = catalog.menuLanguages
        guard let first = langs.first else { return m }
        item(m, first.name, #selector(MainWindowController.setLanguageAction(_:)), object: first.id)
        m.addItem(.separator())
        var letters: [String: NSMenu] = [:]
        for l in langs.dropFirst() where !hidden.contains(l.id) {
            guard settings.compactLanguageMenu else {
                item(m, l.name, #selector(MainWindowController.setLanguageAction(_:)), object: l.id); continue
            }
            let letter = String(l.name.prefix(1)).uppercased()
            let sub = letters[letter] ?? { let s = submenu(m, letter); letters[letter] = s; return s }()
            item(sub, l.name, #selector(MainWindowController.setLanguageAction(_:)), object: l.id)
        }
        m.addItem(.separator())
        let udl = submenu(m, "User Defined Language")
        item(udl, "Define your language…", #selector(MainWindowController.toggleUDLWindow(_:)))
        item(udl, "Open User Defined Language folder…", #selector(MainWindowController.openUDLFolder(_:)))
        item(udl, "User Defined Languages Collection (online)", #selector(MainWindowController.openUDLCollection(_:)))
        for l in catalog.userLanguages where l.id != Themes.templateID {
            item(m, l.name, #selector(MainWindowController.setLanguageAction(_:)), object: l.id)
        }
        item(m, "User-Defined", #selector(MainWindowController.setLanguageAction(_:)), object: Themes.templateID)
        return m
    }

    /// Rebuilds the menu bar's Language menu (UDLs added, renamed or removed).
    static func rebuildLanguageMenu() {
        guard let item = NSApp.mainMenu?.item(english: "Language") else { return }
        let m = languageMenu(catalog: AppState.shared.catalog); m.title = L("Language")
        item.submenu = m
        Shortcuts.applyMenus()
    }

    /// Right-click menu of a tab. Items carry the tab's index in `tag` and act on that tab.
    static func tabMenu(for i: Int, document d: EditorDocument) -> NSMenu {
        typealias C = MainWindowController
        let m = NSMenu()
        item(m, "Close", #selector(C.closeTabAction(_:)), object: i)
        let multi = submenu(m, "Close Multiple Tabs")
        item(multi, "Close All but This", #selector(C.closeOthers(_:)), object: i)
        item(multi, "Close All but Pinned Documents", #selector(C.closeAllButPinned(_:)), object: i)
        item(multi, "Close All to the Left", #selector(C.closeLeft(_:)), object: i)
        item(multi, "Close All to the Right", #selector(C.closeRight(_:)), object: i)
        item(multi, "Close All Unchanged", #selector(C.closeUnchanged(_:)), object: i)
        m.addItem(.separator())
        item(m, "Save", #selector(C.saveDocumentAction(_:)), object: i)
        item(m, "Save As…", #selector(C.saveDocumentAsAction(_:)), object: i)
        let into = submenu(m, "Open Into")
        item(into, "Reveal in Finder", #selector(C.revealInFinder(_:)), object: i)
        item(into, "Open in Terminal", #selector(C.openInTerminal(_:)), object: i)
        item(into, "Open in Default Viewer", #selector(C.openInDefaultViewer(_:)), object: i)
        item(into, "Folder as Workspace", #selector(C.containingFolderAsWorkspace(_:)), object: i)
        item(m, "Rename…", #selector(C.renameDocument(_:)), object: i)
        item(m, "Move to Trash", #selector(C.moveToTrash(_:)), object: i)
        item(m, "Reload", #selector(C.reloadFromDisk(_:)), object: i)
        m.addItem(.separator())
        item(m, "Print…", #selector(C.printAction(_:)), object: i)
        item(m, "Read-Only in \(AppFolders.appName)", #selector(C.toggleReadOnly(_:)), object: i)
        item(m, "Locked in Finder", #selector(C.toggleFileLocked(_:)), object: i)
        let copy = submenu(m, "Copy to Clipboard")
        item(copy, "Copy Full File Path", #selector(C.copyFullPath(_:)), object: i)
        item(copy, "Copy File Name", #selector(C.copyFileName(_:)), object: i)
        item(copy, "Copy Folder Path", #selector(C.copyFolderPath(_:)), object: i)
        let move = submenu(m, "Move Document")
        item(move, "Move to Start", #selector(C.moveTabToStart(_:)), object: i)
        item(move, "Move to End", #selector(C.moveTabToEnd(_:)), object: i)
        move.addItem(.separator())
        item(move, "Move to Other View", #selector(C.moveToOtherViewAction(_:)))
        item(move, "Clone to Other View", #selector(C.cloneToOtherViewAction(_:)))
        item(move, "Move to New Window", #selector(C.moveToNewWindow(_:)))
        item(move, "Open in New Window", #selector(C.openInNewWindow(_:)))
        m.addItem(.separator())
        item(m, d.pinned ? "Unpin Tab" : "Pin Tab", #selector(C.togglePinAction(_:)), object: i) // l10n
        let color = submenu(m, "Apply Color to Tab")
        for n in 1...5 { colorItem(color, n, object: i) }
        item(color, "Remove Color", #selector(C.applyTabColor(_:)), tag: 0, object: i)
        return m
    }
}
