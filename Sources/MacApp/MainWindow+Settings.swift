import AppKit
import ScintillaKit
import EditorCore

/// Applying Preferences to a window. Every change in the Preferences window ends in `Preferences.applyAll()`, which
/// calls `settingsChanged()` on each window so the change shows at once.
extension MainWindowController {
    func settingsChanged() {
        applyViewPreferences()
        applyWrap()
        applyLook()
        applyDistractionFreePadding()
        // General › Status Bar › Hide.
        statusBar.isHidden = settings.hideStatusBar
        statusBarHeight.constant = settings.hideStatusBar ? 0 : StatusBarView.height
        // Tab Bar › Hide and Reduce.
        for p in panes { p.updateTabBar() }
        applyToolbarLook()
        refreshChrome()
        scheduleSmartHighlight()
        updateMatching()
        for p in panes { updateLinks(p) }
    }

    /// A tab's title: the file name, or for an untitled document its first line when New Document › Use the first line
    /// of document as untitled tab name is on and no other tab already has that name.
    func tabName(_ d: EditorDocument) -> String {
        guard d.isUntitled, settings.firstLineAsTabName, !d.firstLineTitle.isEmpty else { return d.displayName }
        let all = allDocuments
        let mine = all.firstIndex { $0 === d } ?? all.count
        let taken = all.enumerated().contains { i, o in
            o !== d && (o.displayName == d.firstLineTitle || (i < mine && o.isUntitled && o.firstLineTitle == d.firstLineTitle))
        }
        return taken ? d.displayName : d.firstLineTitle
    }

    func noteFirstLine(_ d: EditorDocument) {
        let line = withView(d) { v -> String in
            let end = min(v.send(SCI_GETLINEENDPOSITION, 0), 200)
            return v.textRange(0..<end)
        }.trimmingCharacters(in: .whitespaces)
        guard line != d.firstLineTitle else { return }
        d.firstLineTitle = line
        refreshChrome()
    }

    // MARK: Default Directory

    /// Where Open and Save As start: the current document's folder (default), the last folder used, or a fixed folder.
    func startDirectory(for doc: EditorDocument?) -> URL? {
        let docFolder = doc?.url?.deletingLastPathComponent()
        switch settings.defaultDirectoryMode {
        case 1:
            let last = settings.lastUsedDirectory
            return last.isEmpty ? (docFolder ?? app.lastDirectory) : URL(fileURLWithPath: last, isDirectory: true)
        case 2:
            let fixed = settings.defaultDirectory
            return fixed.isEmpty ? (docFolder ?? app.lastDirectory) : URL(fileURLWithPath: (fixed as NSString).expandingTildeInPath, isDirectory: true)
        default:
            return docFolder ?? app.lastDirectory
        }
    }

    /// Remembered only when a dialog ends with OK.
    func noteUsedDirectory(_ url: URL?) {
        app.lastDirectory = url
        if let url, app.persistent { settings.lastUsedDirectory = url.path }
    }

    // MARK: Session and workspace file extensions

    /// MISC › Session file ext. / Workspace file ext.: such files load as a session or a Project Panel workspace.
    func openAsSessionOrWorkspace(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return false }
        func norm(_ s: String) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased() }
        if !settings.sessionExtension.isEmpty && ext == norm(settings.sessionExtension) {
            // Multi-Instance › Open session in a new window.
            loadSessionFile(url)
            return true
        }
        if !settings.workspaceExtension.isEmpty && ext == norm(settings.workspaceExtension) {
            dock.show(PanelID.project(1))
            panelContent(PanelID.project(1), as: ProjectPanel.self)?.open(url)
            return true
        }
        return false
    }

    // MARK: Backup on save

    /// Backup › Backup on save: before a save replaces the file, its previous version is copied (Simple: `name.bak`
    /// beside it; Verbose: dated copy in `nppBackup`; or both in the custom folder).
    /// Returns the backup's address when the copy failed.
    func makeSaveBackup(of url: URL) -> URL? {
        guard let dest = settings.saveBackupURL(for: url), FileManager.default.fileExists(atPath: url.path) else { return nil }
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.copyItem(at: url, to: dest)
            return nil
        } catch {
            return dest
        }
    }

    // MARK: Toolbar

    static let toolbarTints: [(name: String, color: NSColor?)] = [
        ("Default", nil), ("Red", .systemRed), ("Green", .systemGreen), ("Blue", .systemBlue), ("Purple", .systemPurple),
        ("Cyan", .systemTeal), ("Olive", NSColor(srgbRed: 0.5, green: 0.5, blue: 0.0, alpha: 1)), ("Yellow", .systemYellow),
        (L("System Accent"), .controlAccentColor), ("Custom", nil), (L("Colourful"), nil),
    ]
    static let colourfulTint = 10

    /// Colourful: each button's symbol (a filled one where it reads better) and its palette colours in the symbol's
    /// layer order (for filled shapes: the mark inside first, white, then the shape). Our own scheme in system colours,
    /// so it follows light and dark mode.
    static let colourfulIcons: [String: (symbol: String?, colors: [NSColor])] = [
        "new": ("doc.fill.badge.plus", [.systemGreen, .systemBlue]),
        "open": ("folder.fill", [.systemYellow]),
        "save": (nil, [.systemBlue]),
        "saveAll": (nil, [.systemBlue, .systemIndigo]),
        "close": (nil, [.systemRed]),
        "closeAll": (nil, [.white, .systemRed]),
        "cut": (nil, [.systemOrange]),
        "copy": ("doc.on.doc.fill", [.systemBlue, .systemTeal]),
        "paste": ("doc.on.clipboard.fill", [.systemBrown, .systemBlue]),
        "undo": (nil, [.systemBlue]),
        "redo": (nil, [.systemBlue]),
        "find": (nil, [.systemIndigo]),
        "replace": (nil, [.systemTeal]),
        "zoomIn": (nil, [.systemGreen]),
        "zoomOut": (nil, [.systemOrange]),
        "syncV": ("arrow.up.and.down.square.fill", [.white, .systemPurple]),
        "syncH": ("arrow.left.and.right.square.fill", [.white, .systemPurple]),
        "wrap": (nil, [.systemTeal]),
        "allChars": (nil, [.systemPurple]),
        "indentGuide": (nil, [.systemIndigo]),
        "docMap": ("map.fill", [.systemGreen]),
        "docList": ("list.bullet.rectangle.fill", [.white, .systemBlue]),
        "functionList": (nil, [.systemOrange]),
        "workspace": ("folder.fill.badge.gearshape", [.systemGray, .systemYellow]),
        "udl": (nil, [.systemPurple]),
        "monitor": ("eye.fill", [.systemTeal]),
        "record": ("record.circle.fill", [.white, .systemRed]),
        "stop": ("stop.circle.fill", [.white, .systemGray]),
        "play": ("play.circle.fill", [.white, .systemGreen]),
        "playMulti": ("forward.circle.fill", [.white, .systemGreen]),
        "saveMacro": (nil, [.systemBlue]),
    ]

    /// Toolbar page: icon size and colour (Partial tints the symbol's accents, Complete the whole symbol).
    func toolbarImage(id: String, symbol: String, label: String) -> NSImage? {
        let i = settings.toolbarTint
        let colourful = i == Self.colourfulTint ? Self.colourfulIcons[id] : nil
        guard var img = colourful?.symbol.flatMap({ NSImage(systemSymbolName: $0, accessibilityDescription: label) })
                ?? NSImage(systemSymbolName: symbol, accessibilityDescription: label) else { return nil }
        if settings.toolbarLargeIcons, let big = img.withSymbolConfiguration(.init(scale: .large)) { img = big }
        // Coloured symbols must not be templates, or the toolbar draws them in its own grey.
        if let colourful {
            let coloured = img.withSymbolConfiguration(.init(paletteColors: colourful.colors)) ?? img
            coloured.isTemplate = false
            return coloured
        }
        let tint = i == 9 ? Theme.color(settings.toolbarCustomTint) : Self.toolbarTints[i].color
        if let tint {
            let config: NSImage.SymbolConfiguration = settings.toolbarColoring == 1 ? .init(paletteColors: [tint]) : .init(hierarchicalColor: tint)
            img = img.withSymbolConfiguration(config) ?? img
            img.isTemplate = false
        }
        return img
    }

    func applyToolbarLook() {
        guard let tb = window?.toolbar else { return }
        for item in tb.items {
            guard let spec = Self.toolbarItems.first(where: { $0.id == item.itemIdentifier.rawValue }) else { continue }
            item.image = toolbarImage(id: spec.id, symbol: spec.symbol, label: spec.label)
        }
        window?.toolbarStyle = toolbarStyle
    }

    /// Toolbar › Position: below the title (icons from the left), or in the title bar (Mac style, small or large).
    var toolbarStyle: NSWindow.ToolbarStyle {
        settings.toolbarBelowTitle ? .expanded : settings.toolbarLargeIcons ? .unified : .unifiedCompact
    }
}

/// Feedback sounds, silenced by MISC › Mute all sounds.
enum Feedback {
    static func beep() { if !AppState.shared.settings.muteSounds { NSSound.beep() } }
}
