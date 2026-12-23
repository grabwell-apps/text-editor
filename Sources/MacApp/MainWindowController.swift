import AppKit
import ScintillaKit
import EditorCore

/// An app window: two views (the second one shown on demand), dock areas for panels around them, the
/// incremental search bar and the status bar. The first window owns the session; windows opened with "Move/Open
/// in New Window" don't take part in it.
final class MainWindowController: NSWindowController, NSWindowDelegate, StatusBarDelegate, NSMenuItemValidation {

    private(set) var panes: [EditorPane] = []
    private(set) var activePaneIndex = 0
    var pane: EditorPane { panes[activePaneIndex] }
    var otherPane: EditorPane { panes[1 - activePaneIndex] }
    /// The active view's editor, tab bar and documents.
    var editor: ScintillaView { pane.editor }
    var tabBar: TabBarView { pane.tabBar }
    var documents: [EditorDocument] { get { pane.documents } set { pane.documents = newValue } }
    var active: Int { get { pane.active } set { pane.active = newValue } }
    var current: EditorDocument? { pane.current }
    /// Every open document once (a clone counts once), main view first.
    var allDocuments: [EditorDocument] {
        panes[0].documents + panes[1].documents.filter { d in !panes[0].contains(d) }
    }
    var bothViewsShown: Bool { !panes[0].documents.isEmpty && !panes[1].documents.isEmpty }

    /// Off-screen view used to read or save documents that no view shows.
    private let worker = ScintillaView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    let statusBar = StatusBarView()
    lazy var statusBarHeight = statusBar.heightAnchor.constraint(equalToConstant: StatusBarView.height)
    let editorSplit = EditorSplitView()
    private(set) var dock: DockManager!
    let resultsPanel = SearchResultsPanel(frame: NSRect(x: 0, y: 0, width: 960, height: 180))
    let incrementalBar = IncrementalSearchBar()
    var barConstraints: [NSLayoutConstraint] = []
    var smartTimer: Timer?
    let search = SearchController()
    var findPanel: FindPanel?
    var app: AppState { AppState.shared }
    var settings: EditorSettings { app.settings }
    private var checkingDisk = false
    var sessionDirty = false
    /// The last link opened by double-click (for the self-test).
    var lastOpenedLink: URL?
    let isSecondary: Bool
    // M3 editing state
    var beginSelectMark: (position: Int, column: Bool)?
    var lastMultiFlags = 0
    lazy var macros = MacroController(main: self)
    lazy var completion = CompletionController(main: self)
    lazy var contextMenu = EditorContextMenu(main: self)
    /// The last MIME Tools / Converter error (self-tests read it; the user sees an alert).
    var lastCodecFailure: TextCodecs.Failure?
    // M4 view state
    var syncVertical = false, syncHorizontal = false
    private var syncOffset = (line: 0, x: 0)
    /// Most recently used order, for the Document Switcher.
    var mru: [ObjectIdentifier] = []
    var windowMode = WindowMode.normal
    var savedToolbarVisible = true
    lazy var peek = TabPeek(main: self)
    /// Corner button that leaves Post-It / Distraction Free.
    lazy var exitModeButton: NSButton = {
        let b = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: L("Leave this mode"))!, target: self,
                         action: #selector(exitWindowMode(_:)))
        b.isBordered = false
        b.toolTip = L("Back to the normal window")
        return b
    }()

    /// Every window controller alive (theme and language changes reach them all, including off-screen test windows).
    static let live = NSHashTable<MainWindowController>.weakObjects()

    init(secondary: Bool = false) {
        isSecondary = secondary
        let window = MainWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
                                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isPrimary = !secondary
        if !secondary { window.setFrameAutosaveName("MainWindow") }
        super.init(window: window)
        Self.live.add(self)
        panes = [EditorPane(index: 0, main: self), EditorPane(index: 1, main: self)]
        window.delegate = self
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        let content = EditorContainerView()
        content.onAppearanceChange = { [weak self] in self?.applyLook() }
        window.contentView = content
        editorSplit.main = self
        editorSplit.dividerStyle = .thin
        applyPlacement()
        panes[1].container.isHidden = true
        dock = DockManager(main: self, editors: editorSplit, persistent: !secondary)
        dock.factory = { [weak self] id in self?.makePanel(id) }
        for v in [dock.root, incrementalBar, statusBar] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v) }
        incrementalBar.isHidden = true
        NSLayoutConstraint.activate([
            dock.root.leadingAnchor.constraint(equalTo: content.leadingAnchor), dock.root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            incrementalBar.leadingAnchor.constraint(equalTo: content.leadingAnchor), incrementalBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            statusBar.leadingAnchor.constraint(equalTo: content.leadingAnchor), statusBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: content.bottomAnchor), statusBarHeight,
        ])
        layoutIncrementalBar()
        statusBar.delegate = self
        search.main = self
        resultsPanel.main = self
        incrementalBar.main = self
        completion.setUp()
        for p in panes { p.editor.menu = contextMenu.menu }
        applyWrap()
        updatePaneVisibility()
        // Tab Bar › Hide, Vertical, Multi-line from the start.
        for p in panes { p.updateTabBar() }
        window.contentMinSize = NSSize(width: 560, height: 220)
        setUpToolbar()
        if secondary { window.center() } else if !window.setFrameUsingName("MainWindow") { window.center() }
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Views

    /// Makes `p` the active view (its tab bar, status and menus); `makeKey` also moves keyboard focus there.
    func focus(_ p: EditorPane, makeKey: Bool = true) {
        if p !== pane {
            pane.saveState()
            activePaneIndex = p.index
            updateFocusMarks()
            refreshChrome()
            if let d = current { noteMRU(d) }
            dock?.broadcast { $0.activeDocumentChanged() }
        }
        if makeKey, !p.editor.hasFocus { p.editor.takeFocus() }
    }

    func focusEditor() { editor.takeFocus() }

    /// A view is shown when it has documents (the main view also when both are empty).
    func updatePaneVisibility() {
        let show1 = !panes[1].documents.isEmpty
        let show0 = !panes[0].documents.isEmpty || !show1
        let was1 = !panes[1].container.isHidden, was0 = !panes[0].container.isHidden
        panes[0].container.isHidden = !show0
        panes[1].container.isHidden = !show1
        if show0 && show1 && (!was1 || !was0) {
            window?.contentView?.layoutSubtreeIfNeeded()
            editorSplit.adjustSubviews()
            centerSplit()
        }
        updateFocusMarks()
    }

    /// The focused view's active tab gets the accent colour when both views are shown.
    func updateFocusMarks() {
        for q in panes { q.tabBar.focused = q === pane || !bothViewsShown }
    }

    private func centerSplit() {
        let total = editorSplit.isVertical ? editorSplit.bounds.width : editorSplit.bounds.height
        if total > 0 { editorSplit.setPosition((total - editorSplit.dividerThickness) / 2, ofDividerAt: 0) }
    }

    /// The second view's place: 0 right, 1 bottom, 2 left, 3 top (rotated from the splitter's menu).
    func applyPlacement() {
        let place = settings.splitPlacement
        editorSplit.isVertical = place % 2 == 0
        for v in editorSplit.arrangedSubviews { editorSplit.removeArrangedSubview(v); v.removeFromSuperview() }
        let order = place >= 2 ? [panes[1], panes[0]] : [panes[0], panes[1]]
        for p in order { editorSplit.addArrangedSubview(p.container) }
        editorSplit.setHoldingPriority(.init(250), forSubviewAt: 0)
        editorSplit.setHoldingPriority(.init(250), forSubviewAt: 1)
        if bothViewsShown { window?.contentView?.layoutSubtreeIfNeeded(); editorSplit.adjustSubviews(); centerSplit() }
    }

    func rotateSplit(by step: Int) {
        settings.splitPlacement = (settings.splitPlacement + step + 4) % 4
        applyPlacement()
    }

    // MARK: Documents

    /// Creates a document in the active view and makes it active (Scintilla needs it attached to load text into it).
    @discardableResult
    private func addDocument(name: String? = nil, encoding: TextEncoding? = nil, lineEnding: LineEnding? = nil,
                             language: Language? = nil, large: Bool = false, at index: Int? = nil) -> EditorDocument {
        let options = large ? Int(SC_DOCUMENTOPTION_TEXT_LARGE) : Int(SC_DOCUMENTOPTION_DEFAULT)
        // Created through the off-screen view: Scintilla resets the creating view's folds.
        let ptr = worker.send(SCI_CREATEDOCUMENT, 0, options)
        let doc = EditorDocument(docPointer: ptr,
                                 untitledName: name ?? UntitledNames.next(existing: allDocuments.filter(\.isUntitled).map(\.untitledName)),
                                 encoding: encoding ?? settings.newDocumentEncoding,
                                 lineEnding: lineEnding ?? settings.newDocumentLineEnding,
                                 language: language ?? app.catalog.language(id: settings.newDocumentLanguageID) ?? app.catalog.normalText)
        let i = index ?? documents.count   // new and opened documents go to the end of the tab bar
        documents.insert(doc, at: min(i, documents.count))
        updatePaneVisibility()
        activate(min(i, documents.count - 1), checkDisk: false)
        editor.send(SCI_SETCODEPAGE, Int(SC_CP_UTF8))
        editor.send(SCI_SETEOLMODE, doc.lineEnding.scintillaMode)
        editor.enableChangeHistory()
        EditorLook.apply(doc.language, theme: theme, to: editor, attachLexer: true)
        sessionDirty = true
        dock?.broadcast { $0.documentsChanged() }
        return doc
    }

    var theme: Theme { Theme.current(for: window?.effectiveAppearance ?? NSApp.effectiveAppearance) }

    func activate(_ i: Int, checkDisk: Bool = true) {
        guard documents.indices.contains(i) else { return }
        if let old = current, old !== documents[i] {
            pane.saveState()
            if allDocuments.contains(where: { $0 === old }) { backUpIfNeeded(old) }
        }
        active = i
        let doc = documents[i]
        if editor.send(SCI_GETDOCPOINTER) != doc.docPointer { attach(doc, in: pane) }
        noteMRU(doc)
        refreshChrome()
        sessionDirty = true
        dock?.broadcast { $0.activeDocumentChanged() }
        ExtensionHost.shared.emit("activate", doc: doc, in: self)
        if checkDisk && settings.fileChangeDetection == 1 { DispatchQueue.main.async { self.checkDisk([doc]) } }
    }

    /// Shows `doc` wherever it is open in this window (switching views if needed).
    func reveal(_ doc: EditorDocument, checkDisk: Bool = true) {
        if let i = pane.index(of: doc) { activate(i, checkDisk: checkDisk); return }
        if let i = otherPane.index(of: doc) { focus(otherPane, makeKey: false); activate(i, checkDisk: checkDisk) }
    }

    func noteMRU(_ d: EditorDocument) {
        let id = ObjectIdentifier(d)
        mru.removeAll { $0 == id }
        mru.insert(id, at: 0)
    }

    func refreshChrome() {
        reloadTabs()
        updateStatus()
        guard let doc = current, let window else { return }
        window.title = (settings.fullPathInTitle ? (doc.url?.path ?? tabName(doc)) : tabName(doc)) + LaunchCommands.titleSuffix
        window.representedURL = doc.url
        updateEditedMark()
    }

    func reloadTabs() { for p in panes { p.tabBar.reload() } }

    /// The dot in the window's close button, only when Tab Bar › Show unsaved changes is on.
    func updateEditedMark() {
        window?.isDocumentEdited = settings.showUnsavedMarks && allDocuments.contains { $0.isModified }
    }

    func newDocument() { addDocument() }

    /// The only tab is an untouched empty "new N": opening a file replaces it.
    private var replaceableUntitled: EditorDocument? {
        guard documents.count == 1, otherPane.documents.isEmpty, let d = documents.first, d.isUntitled, !d.isModified,
              withView(d, { $0.send(SCI_GETLENGTH) }) == 0 else { return nil }
        return d
    }

    // MARK: Opening

    func open(_ urls: [URL]) {
        for url in urls { open(url) }
    }

    @discardableResult
    func open(_ url: URL, encoding forced: TextEncoding? = nil, quiet: Bool = false) -> EditorDocument? {
        let url = url.standardizedFileURL
        if let d = allDocuments.first(where: { $0.url?.standardizedFileURL == url }) { reveal(d); return d }
        if forced == nil && openAsSessionOrWorkspace(url) { return nil }
        var isDir: ObjCBool = false
        if !FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) {
            if quiet { return nil }
            let folder = url.deletingLastPathComponent()
            guard FileManager.default.fileExists(atPath: folder.path) else {
                alert(L("\"\(url.path)\" cannot be opened:\nFolder \"\(folder.path)\" doesn't exist.")); return nil
            }
            guard ask(L("\"\(url.path)\" doesn't exist. Create it?"), buttons: [L("Create"), L("Cancel")]) == 0 else { return nil }
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else { alert(L("Cannot create the file \"\(url.path)\".")); return nil }
        } else if isDir.boolValue {
            if settings.dropFolderAsWorkspace { addWorkspaceFolder(url); return nil }
            let files = ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                                                         options: [.skipsHiddenFiles])) ?? [])
                .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            if files.count > 200, ask(L("\(files.count) files are about to be opened.\nAre you sure?"), buttons: [L("Open"), L("Cancel")]) != 0 { return nil }
            files.forEach { open($0) }
            return nil
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
        if size >= 2_000_000_000 && !quiet,
           ask(L("Opening a huge file of 2GB+ could take several minutes.\nDo you want to open it?"), buttons: [L("Open"), L("Cancel")]) != 0 { return nil }
        let data: Data
        do { data = try Data(contentsOf: url, options: size > 64 << 20 ? .alwaysMapped : []) }
        catch { if !quiet { alert(L("Cannot open file \"\(url.path)\".")) }; return nil }

        var opts = TextEncoding.DetectOptions()
        opts.asciiAsUTF8 = settings.openASCIIAsUTF8
        opts.guessLegacy = settings.autodetectEncoding
        let enc = forced ?? TextEncoding.detect(data, options: opts)
        let text = enc.decode(data)
        let utf8 = Data(text.utf8)
        let large = settings.largeFileRestriction && size >= settings.largeFileMB << 20
        let replace = replaceableUntitled
        let doc = addDocument(encoding: enc, lineEnding: LineEnding.detect(text) ?? settings.newDocumentLineEnding,
                              language: app.catalog.normalText, large: utf8.count > 1_500_000_000)
        doc.url = url
        doc.isLarge = large
        editor.load(utf8: utf8)
        editor.send(SCI_SETSAVEPOINT)
        doc.differsFromSavePoint = false
        doc.recordDiskState()
        editor.send(SCI_SETREADONLY, doc.isReadOnly ? 1 : 0)
        if !large {
            doc.language = app.catalog.detect(fileName: url.lastPathComponent, firstLine: editor.firstLine(),
                                              fallback: app.catalog.language(id: settings.newDocumentLanguageID))
            // MS-DOS Style reads the file as OEM-US (unless an encoding was chosen or the file says it's Unicode).
            if doc.language.id == Language.msDOS, forced == nil, !Self.unicodeEncodings.contains(enc) {
                doc.encoding = .oemUS
                editor.load(utf8: Data(TextEncoding.oemUS.decode(data).utf8))
                editor.send(SCI_SETSAVEPOINT)
            }
            EditorLook.apply(doc.language, theme: theme, to: editor, attachLexer: true)
        } else if settings.wordWrap && settings.largeFileNoWrap {
            // Performance › Deactivate Word Wrap globally.
            settings.wordWrap = false; applyWrap()
        }
        if let r = replace, let i = documents.firstIndex(where: { $0 === r }) { removeDocument(at: i) }
        app.recent.remove(url.path)
        LaunchCommands.noteOpened(doc, in: self)
        refreshChrome()
        dock?.broadcast { $0.documentsChanged(); $0.activeDocumentChanged() }
        ExtensionHost.shared.emit("open", doc: doc, in: self)
        return doc
    }

    // MARK: Reading documents that aren't active

    /// Runs `body` with a view attached to the document: a view that shows it, else the off-screen worker.
    @discardableResult
    func withView<T>(_ doc: EditorDocument, _ body: (ScintillaView) throws -> T) rethrows -> T {
        if doc === current { return try body(editor) }
        if let p = panes.first(where: { $0.current === doc && $0.editor.send(SCI_GETDOCPOINTER) == doc.docPointer }) { return try body(p.editor) }
        worker.send(SCI_SETDOCPOINTER, 0, doc.docPointer)
        defer { worker.send(SCI_SETDOCPOINTER, 0, 0) }
        return try body(worker)
    }

    /// The views currently showing `doc`.
    func views(showing doc: EditorDocument) -> [ScintillaView] {
        panes.filter { $0.current === doc }.map(\.editor)
    }

    // MARK: Saving

    @discardableResult
    func save(_ doc: EditorDocument) -> Bool {
        guard let url = doc.url else { return saveAs(doc) }
        if doc.fileReadOnly && FileManager.default.fileExists(atPath: url.path) {
            alert(L("The file is read-only and cannot be saved.\nPlease remove read-only then save your file.")); return false
        }
        return write(doc, to: url, makeCurrent: true)
    }

    @discardableResult
    func saveAs(_ doc: EditorDocument, copy: Bool = false) -> Bool {
        let panel = NSSavePanel()
        panel.title = copy ? L("Save a Copy As") : L("Save As")
        panel.nameFieldStringValue = doc.url?.lastPathComponent ?? doc.untitledName
        panel.directoryURL = startDirectory(for: doc)
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.allowsOtherFileTypes = true
        let openCopy = NSButton(checkboxWithTitle: L("Open the copy in a new tab"), target: nil, action: nil)
        // "Save as type" (the document's language first chosen) and "Append extension" (remembered).
        let types = fileTypes()
        let (typeRow, typePopup) = Self.typePopup(types, label: L("Save as type:"), selected: max(0, types.firstIndex { $0.name == doc.language.name } ?? 0))
        let append = NSButton(checkboxWithTitle: L("Append extension"), target: nil, action: nil)
        append.state = settings.saveAppendExtension ? .on : .off
        let accessory = UI.column([typeRow, append] + (copy ? [openCopy] : []), spacing: 6)
        accessory.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        panel.accessoryView = accessory
        guard panel.runModal() == .OK, var url = panel.url?.standardizedFileURL else { return false }
        settings.saveAppendExtension = append.state == .on
        let appended = Self.appendingExtension(url, type: types[max(0, typePopup.indexOfSelectedItem)], append: append.state == .on)
        if appended != url {
            if FileManager.default.fileExists(atPath: appended.path),
               ask(L("\"\(appended.lastPathComponent)\" already exists. Do you want to replace it?"), buttons: [L("Replace"), L("Cancel")]) != 0 { return false }
            url = appended
        }
        noteUsedDirectory(url.deletingLastPathComponent())
        if let other = allDocuments.first(where: { $0 !== doc && $0.url?.standardizedFileURL == url }) {
            alert(L("The file is already opened in \(AppFolders.appName).")); reveal(other); return false
        }
        guard write(doc, to: url, makeCurrent: !copy) else { return false }
        if copy {
            if openCopy.state == .on { open(url) }
            return true
        }
        let wasUntitled = doc.isUntitled
        doc.url = url
        doc.recordDiskState()
        if wasUntitled || doc.language.id == "normal" {
            let lang = app.catalog.detect(fileName: url.lastPathComponent, firstLine: withView(doc) { $0.firstLine() }, fallback: doc.language)
            setLanguage(lang, for: doc)
        }
        refreshChrome()
        dock?.broadcast { $0.documentsChanged() }
        return true
    }

    static func isPermissionError(_ e: NSError) -> Bool {
        let posix = (e.userInfo[NSUnderlyingErrorKey] as? NSError)?.code
        return e.code == NSFileWriteNoPermissionError || posix == Int(EACCES) || posix == Int(EPERM)
    }

    /// Encodes and writes; on success (and `makeCurrent`) marks the document saved.
    private func write(_ doc: EditorDocument, to url: URL, makeCurrent: Bool) -> Bool {
        if LaunchCommands.savingForbidden {
            alert(L("Cannot save file."), info: L("\(AppFolders.appName)'s full read-only saving forbidden mode (-fullReadOnlySavingForbidden) prevented saving \"\(doc.displayName)\"."))
            return false
        }
        ExtensionHost.shared.emit("beforeSave", doc: doc, in: self)
        let text = withView(doc) { $0.text }
        var enc = doc.encoding
        var data = enc.encode(text)
        if data == nil {
            guard ask(L("Some characters in \"\(doc.displayName)\" can't be stored in \(enc.displayName).\nSave as UTF-8 instead?"),
                      buttons: [L("Save as UTF-8"), L("Cancel")]) == 0 else { return false }
            enc = .utf8; data = enc.encode(text)
        }
        if makeCurrent, let failed = makeSaveBackup(of: url) {
            guard ask(L("The previous version of the file could not be saved into the backup folder at \"\(failed.deletingLastPathComponent().path)\"."),
                      info: L("Do you want to save the current file anyway?"), buttons: [L("Save Anyway"), L("Cancel")]) == 0 else { return false }
        }
        do {
            // Written in place (not via a temporary file) so permissions, links and Finder info stay as they were.
            try data!.write(to: url)
        } catch let e as NSError where Self.isPermissionError(e) {
            // The Mac counterpart of "launch Notepad++ in Administrator mode": write this file with an administrator's password.
            guard ask(L("The file cannot be saved and it may be protected."),
                      info: L("You don't have permission to write \"\(url.path)\". Do you want to save it with administrator rights? macOS asks for an administrator's password."),
                      buttons: [L("Save as Administrator…"), L("Cancel")]) == 0 else { return false }
            if let why = PrivilegedWrite.write(data!, to: url) {
                if !why.lowercased().contains("cancel") { alert(L("\(AppFolders.appName) couldn't save \"\(url.path)\" with administrator rights."), info: why) }
                return false
            }
        } catch let e as NSError {
            let posix = (e.userInfo[NSUnderlyingErrorKey] as? NSError)?.code
            DiagnosticLog.error("save", "\(url.path): \(e.localizedDescription) (\(e.domain) \(e.code), POSIX \(posix.map(String.init) ?? "-"))")
            if posix == Int(ENOSPC) || e.code == NSFileWriteOutOfSpaceError {
                alert(L("Failed to save file.\nIt seems there's not enough space on disk to save file.\nYour file is not saved."))
            } else if e.code == NSFileWriteNoPermissionError || posix == Int(EACCES) || posix == Int(EPERM) {
                alert(L("The file cannot be saved and it may be protected.\nYou don't have permission to write \"\(url.path)\"."))
            } else if e.code == NSFileWriteVolumeReadOnlyError {
                alert(L("The file cannot be saved: the disk is read-only."))
            } else {
                alert(L("Save failed: please check whether this file is opened in another program.\n\(e.localizedDescription)"))
            }
            return false
        }
        guard makeCurrent else { return true }
        doc.encoding = enc
        withView(doc) { $0.send(SCI_SETSAVEPOINT) }
        doc.differsFromSavePoint = false
        doc.forcedDirty = false
        doc.keptAfterDelete = false
        SnapshotBackup.remove(doc.backupURL?.path); doc.backupURL = nil
        doc.backedUpRevision = doc.editRevision
        if doc.url == url { doc.recordDiskState() }
        refreshChrome()
        sessionDirty = true
        dock?.broadcast { $0.documentSaved(); $0.documentsChanged() }
        ExtensionHost.shared.emit("save", doc: doc, in: self)
        return true
    }

    func saveAll() {
        let dirty = allDocuments.filter(\.isModified)
        guard !dirty.isEmpty else { return }
        if settings.confirmSaveAll {
            switch ask(L("Are you sure you want to save all modified documents?"), buttons: [L("Yes"), L("No"), L("Always Yes")]) {
            case 1: return
            case 2: settings.confirmSaveAll = false
            default: break
            }
        }
        for d in dirty {
            if d.isUntitled { reveal(d) }
            if !save(d) { break }
        }
    }

    // MARK: Closing

    enum PromptAnswer { case save, discard, saveAll, discardAll, cancel }

    func promptSave(_ doc: EditorDocument, batch: Bool) -> PromptAnswer {
        reveal(doc, checkDisk: false)
        let a = NSAlert()
        a.messageText = L("Save changes to \"\(doc.displayName)\"?")
        a.informativeText = L("Your changes will be lost if you don't save them.")
        a.addButton(withTitle: L("Save"))
        a.addButton(withTitle: L("Don't Save"))
        a.addButton(withTitle: L("Cancel"))
        if batch { a.addButton(withTitle: L("Save All")); a.addButton(withTitle: L("Don't Save Any")) }
        a.buttons[1].keyEquivalent = "d"; a.buttons[1].keyEquivalentModifierMask = .command
        switch a.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertSecondButtonReturn: return .discard
        case .alertThirdButtonReturn: return .cancel
        case NSApplication.ModalResponse(rawValue: 1003): return .saveAll
        case NSApplication.ModalResponse(rawValue: 1004): return .discardAll
        default: return .cancel
        }
    }

    /// Asks about each modified document among `docs`. Returns false when the user cancelled or a save failed.
    func confirmClose(_ docs: [EditorDocument]) -> Bool {
        let dirty = docs.filter(\.isModified)
        var mode: PromptAnswer?
        for d in dirty {
            if d.keptAfterDelete == false, let b = d.backupURL, settings.sessionSnapshot, !FileManager.default.fileExists(atPath: b.path) {
                if ask(L("Your backup file cannot be found (deleted from outside).\nSave it otherwise your data will be lost.\nDo you want to save file \"\(d.displayName)\"?"),
                       buttons: [L("Save"), L("Don't Save")]) == 0, !save(d) { return false }
                continue
            }
            let answer = mode ?? promptSave(d, batch: dirty.count > 1)
            switch answer {
            case .save: if !save(d) { return false }
            case .discard: break
            case .saveAll: mode = .saveAll; if !save(d) { return false }
            case .discardAll: mode = .discardAll
            case .cancel: return false
            }
        }
        return true
    }

    /// Closes documents in the active view. A document still open in the other view (a clone) closes without asking.
    func closeDocuments(_ docs: [EditorDocument]) {
        let p = pane
        guard confirmClose(docs.filter { d in !panes[1 - p.index].contains(d) }) else { return }
        for d in docs {
            if pane !== p { focus(p, makeKey: false) }
            if let i = documents.firstIndex(where: { $0 === d }) { removeDocument(at: i, toRecent: true) }
        }
    }

    /// File › Close All: every document in both views.
    func closeEverywhere() {
        guard confirmClose(allDocuments) else { return }
        if !panes[1].documents.isEmpty {
            focus(panes[1], makeKey: false)
            while pane === panes[1], !documents.isEmpty { removeDocument(at: documents.count - 1, toRecent: true) }
        }
        let p0 = panes[0]
        for d in p0.documents {
            if pane !== p0 { focus(p0, makeKey: false) }
            if let i = documents.firstIndex(where: { $0 === d }) { removeDocument(at: i, toRecent: true) }
        }
    }

    func closeTab(_ i: Int) { if documents.indices.contains(i) { closeDocuments([documents[i]]) } }

    /// Removes from the active view without asking. The file goes to the top of Recent Files once no view holds it.
    /// `release: false` keeps the document alive (it is moving to another window).
    func removeDocument(at i: Int, toRecent: Bool = false, release: Bool = true) {
        let p = pane
        let doc = documents[i]
        let elsewhere = panes[1 - p.index].contains(doc)
        let gone = !elsewhere && release
        if gone {
            if toRecent, let path = doc.url?.path { app.recent.add(path) }
            SnapshotBackup.remove(doc.backupURL?.path); doc.backupURL = nil
            stopMonitoring(doc)
        }
        if documents.count == 1 && panes[1 - p.index].documents.isEmpty {
            if toRecent && settings.quitOnLastTabClose && !isSecondary {
                quittingAfterLastClose = true
                doc.forcedDirty = false; doc.differsFromSavePoint = false
                NSApp.terminate(nil); return
            }
            if isSecondary && (!release || toRecent) {
                // The last document of an extra window left it: the window closes.
                documents.removeAll(); p.forget(doc)
                p.editor.send(SCI_SETDOCPOINTER, 0, 0)
                if gone { p.editor.send(SCI_RELEASEDOCUMENT, 0, doc.docPointer) }
                DispatchQueue.main.async { self.window?.close() }
                return
            }
            // Closing the last tab leaves one empty "new 1"; closing that one does nothing.
            if toRecent && doc.isUntitled && !doc.isModified && editor.send(SCI_GETLENGTH) == 0 { return }
            addDocument(name: "new 1", at: 1)
        }
        let idx = documents.firstIndex { $0 === doc }!
        let wasActive = current === doc
        documents.remove(at: idx)
        p.forget(doc)
        mru.removeAll { $0 == ObjectIdentifier(doc) && gone }
        if documents.isEmpty {
            // This view is now empty: it hides and the other view takes over.
            p.editor.send(SCI_SETDOCPOINTER, 0, 0)
            p.active = 0
            updatePaneVisibility()
            focus(panes[1 - p.index], makeKey: window?.firstResponder === p.editor || (window?.firstResponder as? NSView)?.isDescendant(of: p.editor) == true)
        } else if wasActive {
            active = min(idx, documents.count - 1)
            attach(documents[active], in: p)
        } else if idx < active {
            active -= 1
        }
        if gone { p.editor.send(SCI_RELEASEDOCUMENT, 0, doc.docPointer) }
        refreshChrome()
        sessionDirty = true
        dock?.broadcast { $0.documentsChanged(); $0.activeDocumentChanged() }
    }

    var quittingAfterLastClose = false
    /// Files dropped in one drag arrive one at a time; they're opened together once the drag is over.
    private static var pendingDrops: [URL] = []

    func dropped(_ url: URL) {
        Self.pendingDrops.append(url)
        guard Self.pendingDrops.count == 1 else { return }
        DispatchQueue.main.async { [weak self] in
            let urls = Self.pendingDrops
            Self.pendingDrops = []
            self?.openDropped(urls)
        }
    }

    /// Folder as Workspace mode takes folders or files, not both at once (as in Notepad++).
    func openDropped(_ urls: [URL]) {
        let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        if settings.dropFolderAsWorkspace && !folders.isEmpty && folders.count < urls.count {
            alert(L("Invalid action"), info: L("You can only drop files or folders but not both, because you're in dropping Folder as Workspace mode.\nYou have to enable \"Open all files of folder instead of Folder as Workspace on folder drop\" in Settings › Default Directory to make it work."))
            return
        }
        open(urls)
    }
    /// Files the last loaded session named but that weren't found (tests read it).
    var lastMissingFromSession: [String] = []
    /// The session file this window was opened for (Multi-Instance › session files in a new window). Our own session
    /// files are saved back to it when the window closes or the app quits; Notepad++'s are left as they are.
    var sessionFile: URL?

    /// Shows the document in a view and restores that view's caret and scroll position for it.
    private func attach(_ doc: EditorDocument, in p: EditorPane) {
        let v = p.editor
        v.send(SCI_SETDOCPOINTER, 0, doc.docPointer)
        EditorLook.apply(doc.language, theme: theme, to: v, attachLexer: false)
        let s = p.state(of: doc)
        v.send(SCI_SETSEL, s.anchor, s.caret)
        v.contract(s.folds)
        v.send(SCI_SETFIRSTVISIBLELINE, s.firstLine)
        v.send(SCI_SETBIDIRECTIONAL, doc.rightToLeft ? Int(SC_BIDIRECTIONAL_R2L) : Int(SC_BIDIRECTIONAL_DISABLED))
    }

    // MARK: Moving documents between views and windows

    /// View › Move/Clone Current Document › Move to Other View / Clone to Other View.
    func moveToOtherView(clone: Bool) {
        guard let doc = current else { return }
        let p = pane, o = otherPane
        p.saveState()
        if o.index(of: doc) == nil {
            o.setState(p.state(of: doc), for: doc)
            o.documents.append(doc)
        }
        if !clone, let i = p.index(of: doc) { removeDocument(at: i) }
        updatePaneVisibility()
        focus(o)
        if let j = o.index(of: doc) { activate(j) }
        sessionDirty = true
        dock?.broadcast { $0.documentsChanged() }
    }

    /// Hands the active document to another window (it keeps its unsaved changes and undo history).
    func transfer(_ doc: EditorDocument, to target: MainWindowController) {
        guard target !== self else { return }
        if let p = panes.first(where: { $0.contains(doc) }) { focus(p, makeKey: false) }
        pane.saveState()
        let state = pane.state(of: doc)
        for p in panes where p.contains(doc) {
            focus(p, makeKey: false)
            if let i = documents.firstIndex(where: { $0 === doc }) { removeDocument(at: i, release: false) }
        }
        target.adopt(doc, state: state)
    }

    func adopt(_ doc: EditorDocument, state: EditorPane.ViewState) {
        let replace = replaceableUntitled
        pane.setState(state, for: doc)
        documents.append(doc)
        updatePaneVisibility()
        activate(documents.count - 1, checkDisk: false)
        if let r = replace, let i = documents.firstIndex(where: { $0 === r }) { removeDocument(at: i) }
        window?.makeKeyAndOrderFront(nil)
        dock?.broadcast { $0.documentsChanged() }
    }

    /// A tab dropped outside its bar: on the other view (or this view's text when alone) moves or clones it there;
    /// on another app window moves it there; anywhere else opens it in a new window.
    func tabDraggedOut(from p: EditorPane, index i: Int, at pt: NSPoint, clone: Bool) {
        focus(p, makeKey: false)
        if i != active { activate(i) }
        guard let doc = current else { return }
        func screenRect(_ v: NSView) -> NSRect { v.window?.convertToScreen(v.convert(v.bounds, to: nil)) ?? .zero }
        for c in AppDelegate.shared.controllers {
            guard let w = c.window, w.isVisible, w.frame.contains(pt) else { continue }
            if c === self {
                let o = panes[1 - p.index]
                if (!o.container.isHidden && screenRect(o.container).contains(pt)) || (o.container.isHidden && screenRect(p.editor).contains(pt)) {
                    moveToOtherView(clone: clone)
                }
                return
            }
            transfer(doc, to: c)
            return
        }
        let target = AppDelegate.shared.newWindow()
        if let w = target.window { w.setFrameTopLeftPoint(NSPoint(x: pt.x - 40, y: pt.y + 10)) }
        transfer(doc, to: target)
    }

    func tabHovered(_ doc: EditorDocument?, in p: EditorPane) {
        peek.hover(doc, in: p)
    }

    func togglePin(at i: Int) {
        guard documents.indices.contains(i) else { return }
        let doc = documents[i]
        doc.pinned.toggle()
        let activeDoc = current
        documents.remove(at: i)
        let pinnedCount = documents.filter(\.pinned).count
        documents.insert(doc, at: pinnedCount)   // pinned: after the pinned ones; unpinned: first after them
        active = documents.firstIndex { $0 === activeDoc } ?? active
        reloadTabs()
        sessionDirty = true
        dock?.broadcast { $0.documentsChanged() }
    }

    // MARK: Reload and disk changes

    func reload(_ doc: EditorDocument, encoding: TextEncoding? = nil, toEnd: Bool = false) {
        guard let url = doc.url, let data = try? Data(contentsOf: url) else { alert(L("Cannot open file \"\(doc.displayName)\".")); return }
        var enc = encoding ?? doc.encoding
        if encoding == nil, [TextEncoding.utf8BOM, .utf16BE, .utf16LE].contains(TextEncoding.detect(data)) { enc = TextEncoding.detect(data) }
        let text = enc.decode(data)
        withView(doc) { v in
            let caret = v.currentPos, first = v.send(SCI_GETFIRSTVISIBLELINE)
            let ro = v.send(SCI_GETREADONLY); v.send(SCI_SETREADONLY, 0)
            v.load(utf8: Data(text.utf8))
            v.send(SCI_SETREADONLY, ro)
            v.send(SCI_SETSAVEPOINT)
            if toEnd { v.send(SCI_DOCUMENTEND) } else {
                v.send(SCI_GOTOPOS, min(caret, v.send(SCI_GETLENGTH)))
                v.send(SCI_SETFIRSTVISIBLELINE, first)
            }
        }
        doc.encoding = enc
        doc.lineEnding = LineEnding.detect(text) ?? doc.lineEnding
        withView(doc) { $0.send(SCI_SETEOLMODE, doc.lineEnding.scintillaMode) }
        doc.differsFromSavePoint = false; doc.forcedDirty = false; doc.keptAfterDelete = false
        if doc.placeholder { doc.placeholder = false; doc.lockedInApp = false; withView(doc) { $0.send(SCI_SETREADONLY, doc.isReadOnly ? 1 : 0) } }
        SnapshotBackup.remove(doc.backupURL?.path); doc.backupURL = nil
        doc.recordDiskState()
        refreshChrome()
    }

    /// Checks documents against their files and asks about changes (File Status Auto-Detection).
    func checkDisk(_ docs: [EditorDocument]? = nil) {
        guard settings.fileChangeDetection != 0, !checkingDisk else { return }
        checkingDisk = true
        defer { checkingDisk = false }
        let targets = docs ?? (settings.fileChangeDetection == 2 ? allDocuments : current.map { [$0] } ?? [])
        for doc in targets where allDocuments.contains(where: { $0 === doc }) && !doc.monitoring {
            let change = doc.diskChange()
            if change != .none { DiagnosticLog.detail("disk", "\(doc.url?.path ?? doc.displayName) \(change == .deleted ? "was deleted" : "changed on disk")\(doc.isModified ? " (unsaved edits in \(AppFolders.appName))" : "")") }
            switch change {
            case .none: break
            case .modified:
                if !doc.isModified && settings.reloadSilently { reload(doc, toEnd: settings.scrollToEndAfterReload); continue }
                reveal(doc, checkDisk: false)
                let msg = doc.isModified
                    ? "\(doc.url!.path)\n\nThis file has been modified by another program.\nDo you want to reload it and lose the changes made in \(AppFolders.appName)?"
                    : "\(doc.url!.path)\n\nThis file has been modified by another program.\nDo you want to reload it?"
                if ask(msg, buttons: [L("Reload"), L("Keep \(AppFolders.appName)'s Version")]) == 0 { reload(doc, toEnd: settings.scrollToEndAfterReload) }
                else { doc.recordDiskState(); doc.forcedDirty = true; refreshChrome() }
            case .deleted:
                reveal(doc, checkDisk: false)
                if ask(L("The file \"\(doc.url!.path)\" doesn't exist anymore.\nKeep this file in editor?"), buttons: [L("Keep"), L("Close")]) == 0 {
                    doc.keptAfterDelete = true; doc.forcedDirty = true; refreshChrome()
                } else {
                    for p in panes where p.contains(doc) {
                        focus(p, makeKey: false)
                        if let i = documents.firstIndex(where: { $0 === doc }) { removeDocument(at: i) }
                    }
                }
            }
        }
    }

    // MARK: Snapshot backups and session

    func backUpIfNeeded(_ doc: EditorDocument) {
        guard settings.sessionSnapshot, settings.rememberSession, app.persistent, !isSecondary else { return }
        if !doc.isModified {
            if doc.backupURL != nil { SnapshotBackup.remove(doc.backupURL?.path); doc.backupURL = nil; sessionDirty = true }
            return
        }
        guard doc.editRevision != doc.backedUpRevision || doc.backupURL == nil
                || !FileManager.default.fileExists(atPath: doc.backupURL!.path) else { return }
        let url = doc.backupURL ?? SnapshotBackup.newURL(for: doc.displayName)
        let text = withView(doc) { $0.text }
        if (try? SnapshotBackup.write(text, to: url)) != nil {
            if doc.backupURL != url { sessionDirty = true }
            doc.backupURL = url
            doc.backedUpRevision = doc.editRevision
        }
    }

    /// Periodic backup tick: back up changed documents, then save the session so a crash loses nothing.
    func snapshotTick() {
        guard !isSecondary else { return }
        for p in panes { p.saveState() }
        for d in allDocuments { backUpIfNeeded(d) }
        if sessionDirty { writeSession(); sessionDirty = false }
    }

    func makeSession(includeUntitled: Bool, includeBackups: Bool) -> Session {
        for p in panes { p.saveState() }
        if quittingAfterLastClose { return Session() }
        func entries(_ p: EditorPane) -> ([Session.Entry], Int) {
            var out: [Session.Entry] = [], activeIndex = 0
            for (i, d) in p.documents.enumerated() {
                let backup = includeBackups && d.isModified ? d.backupURL?.path : nil
                if d.isUntitled && (!includeUntitled || backup == nil) { continue }
                if i == p.active { activeIndex = out.count }
                let s = p.state(of: d)
                var e = Session.Entry(path: d.url?.path, untitledName: d.isUntitled ? d.untitledName : nil, backupPath: backup,
                                      encoding: d.encoding, lineEnding: d.lineEnding, languageID: d.language.id,
                                      caret: s.caret, anchor: s.anchor, firstVisibleLine: s.firstLine, readOnly: d.lockedInApp)
                if d.pinned { e.pinned = true }
                e.tabColor = d.tabColor
                if d.rightToLeft { e.rightToLeft = true }
                if d.monitoring { e.monitoring = true }
                let marks = withView(d) { $0.bookmarkedLines }
                if !marks.isEmpty { e.bookmarks = marks }
                if !s.folds.isEmpty { e.folds = s.folds }
                out.append(e)
            }
            return (out, activeIndex)
        }
        let (main, mainActive) = entries(panes[0])
        let (sub, subActive) = entries(panes[1])
        return Session(entries: main, activeIndex: mainActive, subEntries: sub.isEmpty ? nil : sub, subActiveIndex: sub.isEmpty ? nil : subActive,
                       activeView: sub.isEmpty ? nil : activePaneIndex)
    }

    func writeSession() {
        guard settings.rememberSession, app.persistent, !isSecondary else { return }
        let snapshot = settings.sessionSnapshot
        let s = makeSession(includeUntitled: snapshot, includeBackups: snapshot)
        try? s.write(to: AppFolders.session)
        if snapshot { SnapshotBackup.prune(keeping: Set(s.entries.compactMap(\.backupPath) + (s.subEntries ?? []).compactMap(\.backupPath))) }
    }

    /// Opens a session's documents (both views). Unsaved text comes back from snapshot backups.
    func restore(_ session: Session, placeholders: Bool = false) {
        focus(panes[0], makeKey: false)
        let main = restoreEntries(session.entries, into: panes[0], activeIndex: session.activeIndex, placeholders: placeholders)
        if let subs = session.subEntries, !subs.isEmpty {
            focus(panes[1], makeKey: false)
            var opened: [EditorDocument] = []
            for e in subs {
                // The same file (or backup) in both views is a clone.
                if let d = main.first(where: { d in
                    (e.backupPath != nil && d.backupURL?.path == e.backupPath) || (e.backupPath == nil && e.path != nil && d.url?.path == e.path)
                }) {
                    panes[1].setState(EditorPane.ViewState(caret: e.caret, anchor: e.anchor, firstLine: e.firstVisibleLine, folds: e.folds ?? []), for: d)
                    panes[1].documents.append(d)
                    opened.append(d)
                } else {
                    opened += restoreEntries([e], into: panes[1], activeIndex: 0, placeholders: placeholders)
                }
            }
            updatePaneVisibility()
            if let i = session.subActiveIndex, opened.indices.contains(i), let j = panes[1].index(of: opened[i]) { activate(j, checkDisk: false) }
            else if !panes[1].documents.isEmpty { activate(0, checkDisk: false) }
        }
        let view = session.activeView == 1 && !panes[1].documents.isEmpty ? 1 : 0
        focus(panes[view], makeKey: false)
        updatePaneVisibility()
        refreshChrome()
    }

    @discardableResult
    private func restoreEntries(_ entries: [Session.Entry], into p: EditorPane, activeIndex: Int, placeholders: Bool = false) -> [EditorDocument] {
        var opened: [EditorDocument] = []
        for e in entries {
            var doc: EditorDocument?
            if let b = e.backupPath, let text = SnapshotBackup.read(URL(fileURLWithPath: b)) {
                let replace = replaceableUntitled
                let d = addDocument(name: e.untitledName, encoding: e.encoding, lineEnding: e.lineEnding,
                                    language: app.catalog.language(id: e.languageID))
                d.url = e.path.map { URL(fileURLWithPath: $0) }
                editor.load(utf8: Data(text.utf8))
                editor.send(SCI_SETSAVEPOINT)
                d.forcedDirty = true
                d.backupURL = URL(fileURLWithPath: b)
                d.recordDiskState()
                if d.url != nil && !FileManager.default.fileExists(atPath: d.url!.path) { d.keptAfterDelete = true }
                if let r = replace, let i = documents.firstIndex(where: { $0 === r }) { removeDocument(at: i) }
                doc = d
            } else if let path = e.path, placeholders, !FileManager.default.fileExists(atPath: path) {
                // Backup › Remember inaccessible files: an empty read-only placeholder; when the file comes back, the
                // usual "modified by another program" question offers to load it.
                let d = addDocument(encoding: e.encoding, lineEnding: e.lineEnding, language: app.catalog.language(id: e.languageID))
                d.url = URL(fileURLWithPath: path)
                d.keptAfterDelete = true
                d.placeholder = true
                doc = d
            } else if let path = e.path {
                doc = open(URL(fileURLWithPath: path), encoding: e.detectEncoding == true ? nil : e.encoding, quiet: true)
                if let d = doc, let l = app.catalog.language(id: e.languageID), l.id != d.language.id, !d.isLarge {
                    d.language = l; EditorLook.apply(l, theme: theme, to: editor, attachLexer: true)
                }
            }
            guard let d = doc, pane === p else { continue }
            d.lockedInApp = e.readOnly || d.placeholder
            d.pinned = e.pinned ?? false
            d.tabColor = e.tabColor
            d.rightToLeft = e.rightToLeft ?? false
            editor.send(SCI_SETREADONLY, d.isReadOnly ? 1 : 0)
            editor.send(SCI_SETBIDIRECTIONAL, d.rightToLeft ? Int(SC_BIDIRECTIONAL_R2L) : Int(SC_BIDIRECTIONAL_DISABLED))
            for line in e.bookmarks ?? [] where line < editor.send(SCI_GETLINECOUNT) { editor.send(SCI_MARKERADD, line, Marker.bookmark) }
            editor.send(SCI_SETSEL, e.anchor, e.caret)
            editor.contract(e.folds ?? [])
            editor.send(SCI_SETFIRSTVISIBLELINE, e.firstVisibleLine)
            p.setState(EditorPane.ViewState(caret: e.caret, anchor: e.anchor, firstLine: e.firstVisibleLine, folds: e.folds ?? []), for: d)
            d.caret = e.caret; d.anchorPos = e.anchor; d.firstVisibleLine = e.firstVisibleLine
            if e.monitoring == true { startMonitoring(d, quiet: true) }
            opened.append(d)
        }
        if opened.indices.contains(activeIndex), let i = documents.firstIndex(where: { $0 === opened[activeIndex] }) {
            activate(i, checkDisk: false)
        }
        return opened
    }

    /// Before quitting: with snapshots on, keep everything without asking; otherwise ask about unsaved documents.
    func prepareToQuit() -> Bool {
        if isSecondary {
            guard confirmClose(allDocuments) else { return false }
            saveBackSessionFile()
            return true
        }
        // -nosession: the session is neither restored nor saved, so unsaved documents are asked about.
        let keepSession = settings.rememberSession && app.persistent && !LaunchCommands.noSession
        if settings.sessionSnapshot && keepSession {
            for d in allDocuments { backUpIfNeeded(d) }
            writeSession()
            return true
        }
        guard confirmClose(allDocuments) else { return false }
        if keepSession {
            try? makeSession(includeUntitled: false, includeBackups: false).write(to: AppFolders.session)
            SnapshotBackup.prune(keeping: [])
        }
        return true
    }

    // MARK: Look

    func applyLook() {
        for p in panes { if let doc = p.current { EditorLook.apply(doc.language, theme: theme, to: p.editor, attachLexer: false) } }
        // Our own drawn surfaces (tab bar, status bar, dock headers) take the new theme and tone.
        func redraw(_ v: NSView) { if !(v is ScintillaView) { v.needsDisplay = true; v.subviews.forEach(redraw) } }
        if let cv = window?.contentView { redraw(cv) }
        dock?.broadcast { $0.activeDocumentChanged() }
    }

    func applyWrap() {
        for p in panes { p.editor.send(SCI_SETWRAPMODE, settings.wordWrap ? Int(SC_WRAP_WORD) : Int(SC_WRAP_NONE)) }
    }

    /// View-level preferences (symbols, margins) on every view.
    func applyViewPreferences() {
        for p in panes { EditorLook.applyPreferences(settings, to: p.editor) }
    }

    static let unicodeEncodings: [TextEncoding] = [.utf8BOM, .utf16BE, .utf16LE]

    func setLanguage(_ lang: Language, for doc: EditorDocument) {
        // Choosing MS-DOS Style re-reads an unchanged file as OEM-US, as Notepad++ forces that code page.
        if lang.id == Language.msDOS, doc.url != nil, !doc.isModified, doc.encoding != .oemUS, !Self.unicodeEncodings.contains(doc.encoding) {
            reload(doc, encoding: .oemUS)
        }
        doc.language = lang
        withView(doc) { EditorLook.apply(lang, theme: theme, to: $0, attachLexer: true) }
        for p in panes where p.current === doc { EditorLook.apply(lang, theme: theme, to: p.editor, attachLexer: false) }
        refreshChrome()
        sessionDirty = true
        dock?.broadcast { $0.activeDocumentChanged() }
        ExtensionHost.shared.emit("language", doc: doc, in: self)
    }

    // MARK: Status bar

    func updateStatus() {
        guard let doc = current else { return }
        statusBar.language.stringValue = doc.language.id == "normal" ? L("Normal text file")
            : doc.language.id.hasPrefix(UserLanguage.idPrefix) ? "User Defined language file - \(doc.language.name)" : doc.language.name
        let nf = NumberFormatter(); nf.numberStyle = .decimal
        let len = editor.send(SCI_GETLENGTH)
        statusBar.counts.stringValue = L("length : \(nf.string(from: len as NSNumber)!)    lines : \(nf.string(from: editor.lineCount as NSNumber)!)")
        let sels = editor.send(SCI_GETSELECTIONS)
        if editor.send(SCI_GETSELECTIONEMPTY) != 0 {
            let pos = editor.currentPos
            let line = editor.send(SCI_LINEFROMPOSITION, pos)
            let col = editor.send(SCI_GETCOLUMN, pos)
            statusBar.caret.stringValue = L("Ln : \(line + 1)    Col : \(col + 1)    Pos : \(pos + 1)")
        } else if editor.send(SCI_GETSELECTIONMODE) == Int(SC_SEL_RECTANGLE) || editor.send(SCI_GETSELECTIONMODE) == Int(SC_SEL_THIN) {
            let rows = sels
            var chars = 0
            for i in 0..<sels { chars += editor.send(SCI_COUNTCHARACTERS, editor.send(SCI_GETSELECTIONNSTART, i), editor.send(SCI_GETSELECTIONNEND, i)) }
            let cols = rows > 0 ? chars / rows : 0
            statusBar.caret.stringValue = L("Sel : \(rows) x \(cols) -> \(chars)")
        } else {
            var chars = 0, lines = 0
            for i in 0..<sels {
                let s = editor.send(SCI_GETSELECTIONNSTART, i), e = editor.send(SCI_GETSELECTIONNEND, i)
                chars += editor.send(SCI_COUNTCHARACTERS, s, e)
                lines += editor.send(SCI_LINEFROMPOSITION, e) - editor.send(SCI_LINEFROMPOSITION, s) + 1
            }
            statusBar.caret.stringValue = sels > 1 ? L("Sel \(sels) : \(nf.string(from: chars as NSNumber)!) | \(lines)")
                : L("Sel : \(nf.string(from: chars as NSNumber)!) | \(lines)")
        }
        statusBar.lineEnding.stringValue = doc.lineEnding.displayName
        statusBar.encoding.stringValue = doc.encoding.displayName
        statusBar.overtype.stringValue = editor.isOvertype ? L("OVR") : L("INS")
        let minWidth = statusBar.minimumWidth
        if let w = window, w.contentMinSize.width < minWidth { w.contentMinSize.width = minWidth }
    }

    func statusLanguageMenu() -> NSMenu { MenuBuilder.languageMenu(catalog: app.catalog) }
    func statusLineEndingMenu() -> NSMenu { MenuBuilder.lineEndingMenu() }
    func statusEncodingMenu() -> NSMenu { MenuBuilder.encodingMenu() }
    func statusToggleOvertype() { editor.send(SCI_EDITTOGGLEOVERTYPE); updateStatus() }
    func statusShowSummary() { showSummary(nil) }
    func statusShowGoTo() { goToAction(nil) }

    // MARK: Scintilla notifications

    func notification(_ np: UnsafeMutablePointer<SCNotification>!, from p: EditorPane) {
        guard let n = np?.pointee, let doc = p.current else { return }
        let code = Int32(n.nmhdr.code)
        if code == SCN_FOCUSIN { if p !== pane { focus(p, makeKey: false) }; return }
        switch code {
        case SCN_SAVEPOINTLEFT, SCN_SAVEPOINTREACHED:
            doc.differsFromSavePoint = code == SCN_SAVEPOINTLEFT
            reloadTabs()
            updateEditedMark()
            dock?.broadcast { $0.documentsChanged() }
            return
        case SCN_ZOOM:
            EditorLook.updateLineNumberWidth(p.editor)
            if settings.syncZoom {
                let o = panes[1 - p.index], z = p.editor.send(SCI_GETZOOM)
                if o.editor.send(SCI_GETZOOM) != z { o.editor.send(SCI_SETZOOM, z) }
            }
            dock?.broadcast { $0.editorScrolled() }
            return
        case SCN_URIDROPPED:
            if let t = n.text { dropped(URL(fileURLWithPath: String(cString: t))) }
            return
        default: break
        }
        guard p === pane else {
            // The view without focus: keep its margin right and follow synchronized scrolling.
            if code == SCN_MODIFIED, n.linesAdded != 0 { EditorLook.updateLineNumberWidth(p.editor) }
            if code == SCN_UPDATEUI, Int32(n.updated) & (SC_UPDATE_V_SCROLL | SC_UPDATE_CONTENT) != 0 { updateLinks(p) }
            if code == SCN_UPDATEUI, Int32(n.updated) & (SC_UPDATE_V_SCROLL | SC_UPDATE_H_SCROLL) != 0 {
                if settings.lineNumberDynamicWidth { EditorLook.updateLineNumberWidth(p.editor) }
                syncScroll(from: p)
            }
            if code == SCN_MARGINCLICK, n.margin == 1 { focus(p); toggleBookmark(line: editor.send(SCI_LINEFROMPOSITION, Int(n.position))) }
            return
        }
        switch code {
        case SCN_MODIFIED:
            doc.editRevision &+= 1
            if n.linesAdded != 0 { EditorLook.updateLineNumberWidth(editor) }
            if settings.firstLineAsTabName, doc.isUntitled, Int(n.position) <= editor.send(SCI_GETLINEENDPOSITION, 0) + 1 { noteFirstLine(doc) }
            if Int32(n.modificationType) & (SC_MOD_INSERTTEXT | SC_MOD_DELETETEXT) != 0, findPanel?.isVisible == true { findPanel?.scheduleLiveHighlight() }
        case SCN_CHARADDED:
            if settings.preventControlCharTyping, n.ch > 0, n.ch < 0x20, ![9, 10, 13].contains(n.ch) {
                editor.send(SCI_DELETERANGE, editor.currentPos - 1, 1)   // control characters can't be typed in
            } else {
                macros.paused { completion.charAdded(Int(n.ch)) }
            }
        case SCN_MACRORECORD:
            macros.noteEditorMessage(n)
        case SCN_CALLTIPCLICK:
            completion.tipClicked(Int(n.position))
        case SCN_DOUBLECLICK:
            if Int32(n.modifiers) & SCMOD_CTRL != 0 { selectBetweenDelimiters(at: Int(n.position)) } else { _ = openLink(at: Int(n.position)) }
        case SCN_UPDATEUI:
            updateStatus()
            if Int32(n.updated) & (SC_UPDATE_SELECTION | SC_UPDATE_CONTENT) != 0 { updateMatching() }
            if Int32(n.updated) & (SC_UPDATE_V_SCROLL | SC_UPDATE_CONTENT) != 0 { updateLinks(p) }
            if Int32(n.updated) & SC_UPDATE_SELECTION != 0 { scheduleSmartHighlight(); dock?.broadcast { $0.caretMoved() } }
            if Int32(n.updated) & (SC_UPDATE_V_SCROLL | SC_UPDATE_H_SCROLL) != 0 {
                syncScroll(from: p)
                dock?.broadcast { $0.editorScrolled() }
            }
            if Int32(n.updated) & SC_UPDATE_V_SCROLL != 0 {
                if settings.lineNumberDynamicWidth { EditorLook.updateLineNumberWidth(editor) }
                if findPanel?.isVisible == true { findPanel?.liveHighlightNow() }
                if !incrementalBar.isHidden { incrementalBar.highlightVisible() }
                scheduleSmartHighlight()
            }
        case SCN_MARGINCLICK:
            if n.margin == 1 {
                let line = editor.send(SCI_LINEFROMPOSITION, Int(n.position))
                // A hidden-lines marker shows its lines again; elsewhere the click toggles a bookmark.
                if !unhideLines(at: line) { toggleBookmark(line: line) }
            }
        default: break
        }
    }

    // MARK: Synchronized scrolling

    func setSync(vertical: Bool? = nil, horizontal: Bool? = nil) {
        if let v = vertical { syncVertical = v }
        if let h = horizontal { syncHorizontal = h }
        // The distance between the views when syncing starts is kept (two-column reading of a clone).
        syncOffset = (panes[1].editor.send(SCI_GETFIRSTVISIBLELINE) - panes[0].editor.send(SCI_GETFIRSTVISIBLELINE),
                      panes[1].editor.send(SCI_GETXOFFSET) - panes[0].editor.send(SCI_GETXOFFSET))
    }

    private func syncScroll(from p: EditorPane) {
        guard (syncVertical || syncHorizontal), bothViewsShown else { return }
        let o = panes[1 - p.index]
        let sign = p.index == 0 ? 1 : -1
        if syncVertical {
            let target = max(0, p.editor.send(SCI_GETFIRSTVISIBLELINE) + sign * syncOffset.line)
            if o.editor.send(SCI_GETFIRSTVISIBLELINE) != target { o.editor.send(SCI_SETFIRSTVISIBLELINE, target) }
        }
        if syncHorizontal {
            let target = max(0, p.editor.send(SCI_GETXOFFSET) + sign * syncOffset.x)
            if o.editor.send(SCI_GETXOFFSET) != target { o.editor.send(SCI_SETXOFFSET, target) }
        }
    }

    // MARK: Tabs

    func selectTab(_ i: Int) { if i != active { activate(i) } }
    func moveTab(from: Int, to: Int) {
        guard from != to, documents.indices.contains(from), documents.indices.contains(to) else { return }
        let activeDoc = current
        let d = documents.remove(at: from)
        documents.insert(d, at: to)
        active = documents.firstIndex(where: { $0 === activeDoc }) ?? active
        tabBar.reload()
        sessionDirty = true
        dock?.broadcast { $0.documentsChanged() }
    }
    var activeTab: Int { active }
    func documentListMenu() -> NSMenu {
        let m = NSMenu()
        for (i, d) in documents.enumerated() {
            let item = m.addItem(withTitle: settings.unsavedPrefix(d.isModified) + d.displayName, action: #selector(selectDocumentFromMenu(_:)), keyEquivalent: "")
            item.tag = i
            item.target = self
            item.state = i == active ? .on : .off
            item.toolTip = d.toolTip
        }
        return m
    }

    // MARK: NSWindowDelegate

    /// The first window's close button quits, like closing Notepad++'s main window; an extra window just closes
    /// (after asking about its unsaved documents).
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard isSecondary else {
            // Settings › MISC. › Menu bar icon "Close to": the window goes to the menu bar and the app keeps running.
            if !MenuBarExtra.shared.interceptClose() { NSApp.terminate(nil) }
            return false
        }
        guard confirmClose(allDocuments) else { return false }
        saveBackSessionFile()
        return true
    }

    /// Writes this window's documents back to the session file it was opened for, if that file is ours (JSON).
    func saveBackSessionFile() {
        guard let url = sessionFile, !LaunchCommands.savingForbidden,
              let data = try? Data(contentsOf: url), !NppSession.looks(like: data) else { return }
        do { try makeSession(includeUntitled: false, includeBackups: false).write(to: url) }
        catch { DiagnosticLog.error("session", "saving \(url.path) back failed: \(error.localizedDescription)") }
    }

    func windowWillClose(_ notification: Notification) {
        guard isSecondary else { return }
        for d in allDocuments { stopMonitoring(d); worker.send(SCI_RELEASEDOCUMENT, 0, d.docPointer) }
        for p in panes { p.documents.removeAll() }
        AppDelegate.shared.windowClosed(self)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if settings.fileChangeDetection != 0 { checkDisk() }
    }

    // MARK: Helpers

    /// Messages shown during the self-test (never on screen there; tests read them).
    static var testAlerts: [String] = []

    func alert(_ text: String, info: String? = nil) {
        if SelfTest.running { Self.testAlerts.append(text); return }
        let a = NSAlert(); a.messageText = text; a.alertStyle = .warning
        if let info { a.informativeText = info }
        a.runModal()
    }

    /// Returns the index of the button pressed.
    func ask(_ text: String, info: String? = nil, buttons: [String]) -> Int {
        // Self-test: recorded, answered with the first button.
        if SelfTest.running { Self.testAlerts.append(text); return 0 }
        let a = NSAlert(); a.messageText = text
        if let info { a.informativeText = info }
        for b in buttons { a.addButton(withTitle: b) }
        return a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }
}

/// Window content view that reports light/dark appearance changes.
final class EditorContainerView: NSView {
    var onAppearanceChange: (() -> Void)?
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); onAppearanceChange?() }
}

/// The bar between the two views; right-click it to rotate the second view around the first.
final class EditorSplitView: NSSplitView {
    weak var main: MainWindowController?
    override var dividerThickness: CGFloat { 5 }
    override func drawDivider(in rect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); rect.fill()
        NSColor.separatorColor.setFill()
        (isVertical ? NSRect(x: rect.midX - 0.5, y: rect.minY, width: 1, height: rect.height)
                    : NSRect(x: rect.minX, y: rect.midY - 0.5, width: rect.width, height: 1)).fill()
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        guard !arrangedSubviews.contains(where: { !$0.isHidden && $0.frame.contains(p) }) else { return nil }
        let m = NSMenu()
        let l = m.addItem(withTitle: L("Rotate to Left"), action: #selector(rotateLeft(_:)), keyEquivalent: ""); l.target = self
        let r = m.addItem(withTitle: L("Rotate to Right"), action: #selector(rotateRight(_:)), keyEquivalent: ""); r.target = self
        return m
    }
    @objc private func rotateLeft(_ s: Any?) { main?.rotateSplit(by: -1) }
    @objc private func rotateRight(_ s: Any?) { main?.rotateSplit(by: 1) }
}
