import AppKit
import EditorCore

/// The toolbar: the original's buttons in its order, drawn with SF Symbols; customizable (View › Customize Toolbar).
extension MainWindowController: NSToolbarDelegate, NSToolbarItemValidation {
    typealias C = MainWindowController
    static let toolbarItems: [(id: String, label: String, symbol: String, action: Selector)] = [
        ("new", "New", "doc.badge.plus", #selector(C.newDocumentAction(_:))),
        ("open", "Open", "folder", #selector(C.openDocumentAction(_:))),
        ("save", "Save", "square.and.arrow.down", #selector(C.saveDocumentAction(_:))),
        ("saveAll", L("Save All"), "square.and.arrow.down.on.square", #selector(C.saveAllAction(_:))),
        ("close", "Close", "xmark.square", #selector(C.closeTabAction(_:))),
        ("closeAll", L("Close All"), "xmark.square.fill", #selector(C.closeAll(_:))),
        ("cut", "Cut", "scissors", #selector(C.cutAction(_:))),
        ("copy", "Copy", "doc.on.doc", #selector(C.copyAction(_:))),
        ("paste", "Paste", "doc.on.clipboard", #selector(C.pasteAction(_:))),
        ("undo", "Undo", "arrow.uturn.backward", #selector(C.undoAction(_:))),
        ("redo", "Redo", "arrow.uturn.forward", #selector(C.redoAction(_:))),
        ("find", "Find", "magnifyingglass", #selector(C.findAction(_:))),
        ("replace", "Replace", "arrow.left.arrow.right", #selector(C.replaceAction(_:))),
        ("zoomIn", L("Zoom In"), "plus.magnifyingglass", #selector(C.zoomInAction(_:))),
        ("zoomOut", L("Zoom Out"), "minus.magnifyingglass", #selector(C.zoomOutAction(_:))),
        ("syncV", L("Sync Vertical"), "arrow.up.and.down.square", #selector(C.toggleSyncVertical(_:))),
        ("syncH", L("Sync Horizontal"), "arrow.left.and.right.square", #selector(C.toggleSyncHorizontal(_:))),
        ("wrap", L("Word Wrap"), "text.word.spacing", #selector(C.toggleWordWrap(_:))),
        ("allChars", L("Show All Characters"), "paragraphsign", #selector(C.toggleShowAllCharacters(_:))),
        ("indentGuide", L("Indent Guide"), "text.alignleft", #selector(C.toggleIndentGuide(_:))),
        ("docMap", L("Document Map"), "map", #selector(C.toggleDocumentMap(_:))),
        ("docList", L("Document List"), "list.bullet.rectangle", #selector(C.toggleDocumentList(_:))),
        ("functionList", L("Function List"), "list.bullet.indent", #selector(C.toggleFunctionList(_:))),
        ("workspace", L("Folder as Workspace"), "folder.badge.gearshape", #selector(C.toggleFolderWorkspace(_:))),
        ("udl", L("User Defined Language"), "textformat.abc", #selector(C.toggleUDLWindow(_:))),
        ("monitor", "Monitoring", "eye", #selector(C.toggleMonitoring(_:))),
        ("record", L("Start Recording"), "record.circle", #selector(C.startRecordingMacro(_:))),
        ("stop", L("Stop Recording"), "stop.circle", #selector(C.stopRecordingMacro(_:))),
        ("play", "Playback", "play.circle", #selector(C.playbackMacro(_:))),
        ("playMulti", L("Run Macro Multiple Times"), "forward.circle", #selector(C.runMacroMultipleTimes(_:))),
        ("saveMacro", L("Save Macro"), "tray.and.arrow.down", #selector(C.saveRecordedMacro(_:))),
    ]
    static let defaultToolbar = ["new", "open", "save", "saveAll", "close", NSToolbarItem.Identifier.space.rawValue, "cut", "copy", "paste",
                                 "undo", "redo", NSToolbarItem.Identifier.space.rawValue, "find", "replace", "zoomIn", "zoomOut",
                                 NSToolbarItem.Identifier.space.rawValue, "wrap", "allChars", "docMap", "functionList", "record", "stop", "play"]

    func setUpToolbar() {
        guard let w = window else { return }
        let tb = NSToolbar(identifier: isSecondary ? "MainToolbar2" : "MainToolbar")
        tb.delegate = self
        tb.displayMode = .iconOnly
        tb.allowsUserCustomization = true
        tb.autosavesConfiguration = true
        w.toolbar = tb
        w.toolbarStyle = toolbarStyle   // visibility is remembered with the toolbar's own configuration
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Self.toolbarItems.map { .init($0.id) } + [.space, .flexibleSpace]
    }
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.defaultToolbar.map { .init($0) } }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let spec = Self.toolbarItems.first(where: { $0.id == id.rawValue }) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = spec.label
        item.paletteLabel = spec.label
        item.toolTip = spec.label
        item.image = toolbarImage(id: spec.id, symbol: spec.symbol, label: spec.label)
        item.action = spec.action
        item.target = nil
        item.isBordered = true
        return item
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        guard let action = item.action else { return true }
        let probe = NSMenuItem(title: "", action: action, keyEquivalent: "")
        return validateMenuItem(probe)
    }
}

