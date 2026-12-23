import AppKit
import CoreServices
import EditorCore

/// Shared Finder/Terminal helpers for panel menus.
enum FinderActions {
    static func reveal(_ url: URL) { SystemOpen.reveal([url]) }
    static func terminal(at folder: URL) {
        let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
            ?? URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        SystemOpen.open([folder], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
    static func copy(_ s: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }
    static func openWithDefault(_ url: URL) { SystemOpen.open(url) }
}

// MARK: - Folder as Workspace

/// A tree of one or more real folders. Roots and expanded folders are remembered; changes on disk show up on
/// their own (FSEvents, about 0.3 s after they happen). Symbolic links to folders aren't followed.
final class FolderWorkspacePanel: PanelBase, DockContent, NSOutlineViewDataSource, NSOutlineViewDelegate {
    final class Item: NSObject {
        let url: URL
        let isDir: Bool
        weak var parent: Item?
        var children: [Item]?
        init(_ url: URL, isDir: Bool, parent: Item?) { self.url = url; self.isDir = isDir; self.parent = parent }
        var isRoot: Bool { parent == nil }
    }
    let outline = PanelOutlineView()
    private(set) var roots: [Item] = []
    private var stream: FSEventStreamRef?
    private var settings: EditorSettings { AppState.shared.settings }
    private static let expandedKey = "workspaceExpanded"
    private var restoringExpansion = false

    override init(main: MainWindowController) {
        super.init(main: main)
        let unfold = PanelBase.iconButton("plus.square.on.square", L("Unfold All"), self, #selector(unfoldAll))
        let fold = PanelBase.iconButton("minus.square", L("Fold All"), self, #selector(foldAll))
        let locate = PanelBase.iconButton("scope", L("Locate Current File"), self, #selector(locateCurrent))
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        layout(toolbar: [spacer, unfold, fold, locate])
        let col = NSTableColumn(identifier: .init("name")); col.resizingMask = .autoresizingMask
        outline.addTableColumn(col)
        outline.outlineTableColumn = col
        outline.headerView = nil
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.doubleAction = #selector(doubleClicked)
        outline.onReturn = { [weak self] in self?.openSelected() }
        outline.rowMenu = { [weak self] r in self?.menu(forRow: r) }
        outline.setAccessibilityLabel(L("Folder as Workspace"))
        outline.registerForDraggedTypes([.fileURL])
        scroll.documentView = outline
        roots = settings.workspaceFolders.map { Item(URL(fileURLWithPath: $0), isDir: true, parent: nil) }
        outline.reloadData()
        restoreExpansion()
        restartStream()
    }
    deinit { stopStream() }

    func shown() {}

    // MARK: Roots

    /// Add a folder: an existing root does nothing; a folder inside a root is selected there; a parent of a root
    /// is refused.
    func add(_ url: URL) {
        let path = url.standardizedFileURL.path
        if roots.contains(where: { $0.url.standardizedFileURL.path == path }) { return }
        if let root = roots.first(where: { path.hasPrefix($0.url.standardizedFileURL.path + "/") }) { reveal(path, under: root); return }
        if roots.contains(where: { $0.url.standardizedFileURL.path.hasPrefix(path + "/") }) {
            main?.alert(L("A sub-folder of the folder you want to add exists.\nPlease remove its root from the panel before you add folder \"\(path)\"."))
            return
        }
        roots.append(Item(URL(fileURLWithPath: path), isDir: true, parent: nil))
        saveRoots()
        outline.reloadData()
        if let r = roots.last { outline.expandItem(r) }
        restartStream()
    }

    func remove(_ item: Item) {
        roots.removeAll { $0 === item }
        saveRoots(); outline.reloadData(); restartStream()
    }

    private func saveRoots() { settings.workspaceFolders = roots.map(\.url.path) }

    // MARK: Children

    private func load(_ item: Item) -> [Item] {
        if let c = item.children { return c }
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(at: item.url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                options: [.skipsHiddenFiles])) ?? []
        let kids: [Item] = urls.map { u in
            let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            var isDir = v?.isDirectory == true && v?.isSymbolicLink != true
            // MISC › Allow loading symlinks: a link to a folder opens like a folder, unless it points back up the tree.
            if v?.isSymbolicLink == true && AppState.shared.settings.followSymlinksInWorkspace {
                let target = u.resolvingSymlinksInPath().standardizedFileURL.path
                let here = item.url.resolvingSymlinksInPath().standardizedFileURL.path
                var d: ObjCBool = false
                isDir = FileManager.default.fileExists(atPath: target, isDirectory: &d) && d.boolValue
                    && !(here == target || here.hasPrefix(target + "/"))
            }
            return Item(u, isDir: isDir, parent: item)
        }.sorted { a, b in
            if a.isDir != b.isDir { return a.isDir }
            return a.url.lastPathComponent.localizedStandardCompare(b.url.lastPathComponent) == .orderedAscending
        }
        item.children = kids
        return kids
    }

    /// Rescans a loaded folder, keeping what's expanded.
    private func refresh(_ item: Item) {
        guard let old = item.children else { return }
        let expanded = Set(old.filter { outline.isItemExpanded($0) }.map(\.url.path))
        let byPath = Dictionary(old.map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a })
        item.children = nil
        let fresh = load(item).map { byPath[$0.url.path].map { o -> Item in o } ?? $0 }
        item.children = fresh
        outline.reloadItem(item, reloadChildren: true)
        for c in fresh where expanded.contains(c.url.path) { outline.expandItem(c) }
    }

    private func loadedItem(for path: String) -> Item? {
        func walk(_ items: [Item]) -> Item? {
            for i in items {
                if i.url.standardizedFileURL.path == path { return i }
                if path.hasPrefix(i.url.standardizedFileURL.path + "/"), let c = i.children, let f = walk(c) { return f }
            }
            return nil
        }
        return walk(roots)
    }

    // MARK: Live updates (FSEvents)

    private func restartStream() {
        stopStream()
        guard !roots.isEmpty else { return }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            let me = Unmanaged<FolderWorkspacePanel>.fromOpaque(info).takeUnretainedValue()
            let list = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
            me.changed(list)
        }
        guard let s = FSEventStreamCreate(nil, cb, &ctx, roots.map(\.url.path) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
                                          FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes)) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        stream = s
    }
    private func stopStream() {
        guard let s = stream else { return }
        FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s); stream = nil
    }
    private func changed(_ paths: [String]) {
        for p in Set(paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path }) {
            if let item = loadedItem(for: p), item.isDir { refresh(item) }
        }
    }

    // MARK: Expansion memory

    private func restoreExpansion() {
        let saved = Set(AppState.shared.settings.defaults.stringArray(forKey: Self.expandedKey) ?? [])
        restoringExpansion = true
        func walk(_ items: [Item]) {
            for i in items where i.isDir && (saved.contains(i.url.path) || (i.isRoot && saved.isEmpty)) {
                outline.expandItem(i)
                walk(i.children ?? [])
            }
        }
        walk(roots)
        restoringExpansion = false
    }
    private func saveExpansion() {
        guard !restoringExpansion else { return }
        var out: [String] = []
        func walk(_ items: [Item]) { for i in items where outline.isItemExpanded(i) { out.append(i.url.path); walk(i.children ?? []) } }
        walk(roots)
        AppState.shared.settings.defaults.set(out, forKey: Self.expandedKey)
    }
    func outlineViewItemDidExpand(_ n: Notification) { saveExpansion() }
    func outlineViewItemDidCollapse(_ n: Notification) { saveExpansion() }

    // MARK: Buttons

    @objc private func unfoldAll() { for r in roots { outline.expandItem(r, expandChildren: true) } }
    @objc private func foldAll() { for r in roots { outline.collapseItem(r, collapseChildren: true) } }
    @objc private func locateCurrent() {
        guard let path = main?.current?.url?.standardizedFileURL.path,
              let root = roots.first(where: { path.hasPrefix($0.url.standardizedFileURL.path + "/") }) else { Feedback.beep(); return }
        reveal(path, under: root)
    }

    /// Expands down to `path` and selects it.
    private func reveal(_ path: String, under root: Item) {
        var item = root
        outline.expandItem(root)
        while item.url.standardizedFileURL.path != path {
            guard let next = load(item).first(where: { path == $0.url.standardizedFileURL.path || path.hasPrefix($0.url.standardizedFileURL.path + "/") }) else { break }
            item = next
            if item.isDir && item.url.standardizedFileURL.path != path { outline.expandItem(item) }
        }
        let row = outline.row(forItem: item)
        if row >= 0 { outline.selectRowIndexes([row], byExtendingSelection: false); outline.scrollRowToVisible(row) }
    }

    // MARK: Opening

    @objc private func doubleClicked() {
        guard let item = outline.item(atRow: outline.clickedRow) as? Item, !item.isDir else { return }
        main?.open(item.url)
    }
    private func openSelected() {
        guard let item = outline.item(atRow: outline.selectedRow) as? Item else { return }
        if item.isDir { outline.isItemExpanded(item) ? outline.collapseItem(item) : outline.expandItem(item) } else { main?.open(item.url); main?.focusEditor() }
    }

    // MARK: Menus

    private func menu(forRow row: Int) -> NSMenu {
        let m = NSMenu()
        func add(_ title: String, _ action: Selector, _ obj: Any? = nil) {
            let it = m.addItem(withTitle: L(UIText(key: title)), action: action, keyEquivalent: ""); it.target = self; it.representedObject = obj
        }
        guard let item = outline.item(atRow: row) as? Item else {
            add("Add…", #selector(addFolder)); add(L("Remove All"), #selector(removeAll))
            return m
        }
        if item.isDir {
            if item.isRoot { add("Remove", #selector(removeRoot(_:)), item) }
            add(L("Copy Path"), #selector(copyPath(_:)), item)
            add(L("Find in Files…"), #selector(findInFiles(_:)), item)
            m.addItem(.separator())
            add(L("Reveal in Finder"), #selector(revealItem(_:)), item)
            add(L("Open in Terminal"), #selector(terminal(_:)), item)
        } else {
            add("Open", #selector(openItem(_:)), item)
            add(L("Copy Path"), #selector(copyPath(_:)), item)
            add(L("Copy File Name"), #selector(copyName(_:)), item)
            add(L("Open with Default App"), #selector(runBySystem(_:)), item)
            m.addItem(.separator())
            add(L("Reveal in Finder"), #selector(revealItem(_:)), item)
            add(L("Open in Terminal"), #selector(terminal(_:)), item)
        }
        m.addItem(.separator())
        add("Add…", #selector(addFolder)); add(L("Remove All"), #selector(removeAll))
        return m
    }

    @objc func addFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.message = L("Select a folder to add in Folder as Workspace panel")
        guard p.runModal() == .OK, let u = p.url else { return }
        add(u)
    }
    @objc private func removeAll() { removeAllRoots() }
    func removeAllRoots() { roots = []; saveRoots(); outline.reloadData(); restartStream() }
    @objc private func removeRoot(_ s: NSMenuItem) { if let i = s.representedObject as? Item { remove(i) } }
    @objc private func copyPath(_ s: NSMenuItem) { if let i = s.representedObject as? Item { FinderActions.copy(i.url.path) } }
    @objc private func copyName(_ s: NSMenuItem) { if let i = s.representedObject as? Item { FinderActions.copy(i.url.lastPathComponent) } }
    @objc private func revealItem(_ s: NSMenuItem) { if let i = s.representedObject as? Item { FinderActions.reveal(i.url) } }
    @objc private func terminal(_ s: NSMenuItem) {
        if let i = s.representedObject as? Item { FinderActions.terminal(at: i.isDir ? i.url : i.url.deletingLastPathComponent()) }
    }
    @objc private func openItem(_ s: NSMenuItem) { if let i = s.representedObject as? Item { main?.open(i.url) } }
    @objc private func runBySystem(_ s: NSMenuItem) { if let i = s.representedObject as? Item { FinderActions.openWithDefault(i.url) } }
    @objc private func findInFiles(_ s: NSMenuItem) {
        guard let i = s.representedObject as? Item, let main else { return }
        main.findInFiles(directory: i.url.path)
    }

    // MARK: Data source

    func outlineView(_ ov: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let i = item as? Item else { return roots.count }
        return i.isDir ? load(i).count : 0
    }
    func outlineView(_ ov: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let i = item as? Item else { return roots[index] }
        return load(i)[index]
    }
    func outlineView(_ ov: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? Item)?.isDir == true }
    func outlineView(_ ov: NSOutlineView, viewFor col: NSTableColumn?, item: Any) -> NSView? {
        guard let i = item as? Item else { return nil }
        let img = NSWorkspace.shared.icon(forFile: i.url.path)
        img.size = NSSize(width: 16, height: 16)
        let c = PanelBase.cell(ov, "faw", text: i.isRoot ? i.url.lastPathComponent : i.url.lastPathComponent, image: img)
        c.toolTip = i.url.path
        return c
    }

    // Dropping folders from Finder adds them.
    func outlineView(_ ov: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        ov.setDropItem(nil, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return .link
    }
    func outlineView(_ ov: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        var any = false
        for u in urls {
            var dir: ObjCBool = false
            if FileManager.default.fileExists(atPath: u.path, isDirectory: &dir), dir.boolValue { add(u); any = true } else { main?.open(u); any = true }
        }
        return any
    }
}

extension MainWindowController {
    /// Dropping or opening a folder adds it to Folder as Workspace (and shows the panel).
    func addWorkspaceFolder(_ url: URL) {
        dock.show(PanelID.folderWorkspace)
        panelContent(PanelID.folderWorkspace, as: FolderWorkspacePanel.self)?.add(url)
    }

    /// Find in Files with the Directory field set (Folder as Workspace menu).
    func findInFiles(directory: String) {
        app.find.directory = directory
        showFindPanel(tab: .findInFiles)
        findPanel?.dirField.stringValue = directory
    }
}

// MARK: - Project panels

/// One of three Project panels: a workspace file holding projects of virtual folders and files (not tied to the
/// disk layout), in Notepad++'s workspace layout so existing files open. Paths are stored relative to the file.
final class ProjectPanel: PanelBase, DockContent, NSOutlineViewDataSource, NSOutlineViewDelegate, NSTextFieldDelegate {
    let number: Int
    let outline = PanelOutlineView()
    private(set) var root = WorkspaceNode(.workspace, name: "Workspace")
    private(set) var fileURL: URL?
    private(set) var modified = false { didSet { outline.reloadItem(root) } }
    private var settings: EditorSettings { AppState.shared.settings }

    init(main: MainWindowController, number: Int) {
        self.number = number
        super.init(main: main)
        let ws = NSButton(title: L("Workspace"), target: self, action: #selector(workspaceButton(_:)))
        let edit = NSButton(title: L("Edit"), target: self, action: #selector(editButton(_:)))
        for b in [ws, edit] { b.bezelStyle = .rounded; b.controlSize = .small; b.font = .systemFont(ofSize: 11) }
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        layout(toolbar: [ws, edit, spacer])
        let col = NSTableColumn(identifier: .init("name")); col.resizingMask = .autoresizingMask
        outline.addTableColumn(col)
        outline.outlineTableColumn = col
        outline.headerView = nil
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.doubleAction = #selector(doubleClicked)
        outline.onReturn = { [weak self] in self?.renameSelected() }
        outline.onDelete = { [weak self] in self?.removeSelected() }
        outline.onKey = { [weak self] e in self?.key(e) ?? false }
        outline.rowMenu = { [weak self] r in self?.menu(forRow: r) }
        outline.setAccessibilityLabel(L("Project \(number)"))
        outline.registerForDraggedTypes([.init("app.grabwell.text-editor.project-node")])
        scroll.documentView = outline
        if let p = settings.projectWorkspace(number), let r = WorkspaceNode.read(URL(fileURLWithPath: p)) {
            root = r; fileURL = URL(fileURLWithPath: p)
        }
        reload()
    }

    func shown() {}

    private func reload() {
        outline.reloadData()
        outline.expandItem(root)
        for p in root.children { outline.expandItem(p) }
    }

    private var selected: WorkspaceNode? { outline.item(atRow: outline.selectedRow) as? WorkspaceNode }
    private func touch() { modified = true; outline.reloadData() }

    // MARK: Workspace menu

    func workspaceMenu() -> NSMenu {
        let m = NSMenu()
        for (t, s) in [(L("New Workspace"), #selector(newWorkspace)), (L("Open Workspace…"), #selector(openWorkspace)), (L("Reload Workspace"), #selector(reloadWorkspace)),
                       ("-", nil), ("Save", #selector(save)), (L("Save As…"), #selector(saveAs)), (L("Save a Copy As…"), #selector(saveCopyAs)),
                       ("-", nil), (L("Add New Project"), #selector(addProject)),
                       ("-", nil), (L("Find in Projects…"), #selector(findInProjects))] as [(String, Selector?)] {
            if t == "-" { m.addItem(.separator()); continue }
            let it = m.addItem(withTitle: t, action: s, keyEquivalent: ""); it.target = self
            if s == #selector(reloadWorkspace) { it.isEnabled = fileURL != nil }
        }
        m.autoenablesItems = false
        return m
    }

    @objc private func findInProjects() {
        guard let main else { return }
        if main.findPanel == nil { main.findPanel = FindPanel(main: main) }
        main.search.hasSearched = true
        main.findPanel?.invokeFindInProjects(ticking: number)
    }

    func editMenu(for n: WorkspaceNode?) -> NSMenu {
        let m = NSMenu()
        m.autoenablesItems = false
        func add(_ t: String, _ s: Selector, enabled: Bool = true) { let it = m.addItem(withTitle: t, action: s, keyEquivalent: ""); it.target = self; it.isEnabled = enabled }
        guard let n, n.kind != .workspace else { return workspaceMenu() }
        let i = n.parent?.children.firstIndex { $0 === n } ?? 0, count = n.parent?.children.count ?? 1
        if n.kind == .file {
            add("Rename", #selector(renameSelected)); add("Remove", #selector(removeSelected)); add(L("Modify File Path…"), #selector(modifyPath))
        } else {
            add("Rename", #selector(renameSelected)); add(L("Add Folder"), #selector(addFolder)); add(L("Add Files…"), #selector(addFiles))
            add(L("Add Files from Directory…"), #selector(addFilesFromDirectory)); add("Remove", #selector(removeSelected))
        }
        m.addItem(.separator())
        add(L("Move Up"), #selector(moveUp), enabled: i > 0); add(L("Move Down"), #selector(moveDown), enabled: i < count - 1)
        return m
    }

    private func menu(forRow row: Int) -> NSMenu? { editMenu(for: outline.item(atRow: row) as? WorkspaceNode) }
    @objc private func workspaceButton(_ b: NSButton) { workspaceMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 2), in: b) }
    @objc private func editButton(_ b: NSButton) { editMenu(for: selected ?? root).popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 2), in: b) }

    /// Asks to save a modified workspace. Returns false when cancelled.
    func askToSave() -> Bool {
        guard modified, let main else { return true }
        switch main.ask(L("The current workspace was modified. Do you want to save the current project?"), buttons: [L("Save"), L("Don't Save"), L("Cancel")]) {
        case 0: return save()
        case 1: return true
        default: return false
        }
    }

    @objc private func newWorkspace() {
        guard askToSave() else { return }
        root = WorkspaceNode(.workspace, name: "Workspace"); fileURL = nil; modified = false
        settings.setProjectWorkspace(number, nil)
        reload()
    }
    @objc private func openWorkspace() {
        guard askToSave() else { return }
        let p = NSOpenPanel(); p.allowsMultipleSelection = false
        guard p.runModal() == .OK, let u = p.url else { return }
        open(u)
    }
    func open(_ u: URL) {
        guard let r = WorkspaceNode.read(u) else {
            main?.alert(L("The workspace could not be opened.\nIt seems the file to open is not a valid project file.")); return
        }
        root = r; fileURL = u; modified = false
        settings.setProjectWorkspace(number, u.path)
        reload()
    }
    @objc private func reloadWorkspace() {
        guard let u = fileURL, let main else { return }
        guard FileManager.default.fileExists(atPath: u.path) else { main.alert(L("Cannot find the file to reload.")); return }
        if modified, main.ask(L("Reloading will discard all modifications. Do you want to continue?"), buttons: [L("Continue"), L("Cancel")]) != 0 { return }
        open(u)
    }
    @discardableResult @objc private func save() -> Bool {
        guard let u = fileURL else { return saveAs() }
        do { try root.write(to: u); modified = false; return true } catch { main?.alert(L("The workspace could not be saved.\n\(error.localizedDescription)")); return false }
    }
    @discardableResult @objc private func saveAs() -> Bool { saveTo(copy: false) }
    @objc private func saveCopyAs() { saveTo(copy: true) }
    @discardableResult private func saveTo(copy: Bool) -> Bool {
        let p = NSSavePanel()
        p.nameFieldStringValue = fileURL?.lastPathComponent ?? "Workspace.xml"
        guard p.runModal() == .OK, let u = p.url else { return false }
        do { try root.write(to: u) } catch { main?.alert(L("The workspace could not be saved.\n\(error.localizedDescription)")); return false }
        if !copy { fileURL = u; root.name = u.deletingPathExtension().lastPathComponent; modified = false; settings.setProjectWorkspace(number, u.path) }
        outline.reloadData()
        return true
    }
    @objc private func addProject() {
        let n = WorkspaceNode(.project, name: L("Project Name"))
        root.add(n); touch(); outline.expandItem(root); select(n); renameSelected()
    }

    // MARK: Edit

    private var container: WorkspaceNode? {
        guard let s = selected else { return nil }
        return s.kind == .file ? s.parent : (s.kind == .workspace ? nil : s)
    }
    @objc private func addFolder() {
        guard let c = container else { return }
        let n = WorkspaceNode(.folder, name: L("Folder Name"))
        c.add(n); touch(); outline.expandItem(c); select(n); renameSelected()
    }
    @objc private func addFiles() {
        guard let c = container else { return }
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.canChooseFiles = true; p.canChooseDirectories = false
        guard p.runModal() == .OK else { return }
        for u in p.urls { c.add(WorkspaceNode(.file, name: u.lastPathComponent, path: u.path)) }
        touch(); outline.expandItem(c)
    }
    @objc private func addFilesFromDirectory() {
        guard let c = container else { return }
        let p = NSOpenPanel(); p.canChooseFiles = false; p.canChooseDirectories = true
        guard p.runModal() == .OK, let dir = p.url else { return }
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        for u in files { c.add(WorkspaceNode(.file, name: u.lastPathComponent, path: u.path)) }
        touch(); outline.expandItem(c)
    }
    @objc private func removeSelected() {
        guard let n = selected, n.kind != .workspace, let main else { return }
        let msg = n.kind == .file ? L("Are you sure you want to remove this file from the project?")
            : "All the sub-items will be removed.\nAre you sure you want to remove this \(n.kind == .project ? "project" : "folder") from the workspace?"
        guard main.ask(msg, buttons: [L("Remove"), L("Cancel")]) == 0 else { return }
        n.remove(); touch()
    }
    @objc private func modifyPath() {
        guard let n = selected, n.kind == .file else { return }
        let p = NSOpenPanel(); p.title = L("Change file full path name")
        if let path = n.path { p.directoryURL = URL(fileURLWithPath: path).deletingLastPathComponent() }
        guard p.runModal() == .OK, let u = p.url else { return }
        n.path = u.path; n.name = u.lastPathComponent; touch()
    }
    @objc private func moveUp() { if let n = selected, n.move(by: -1) { touch(); select(n) } }
    @objc private func moveDown() { if let n = selected, n.move(by: 1) { touch(); select(n) } }

    @objc func renameSelected() {
        let row = outline.selectedRow
        guard row >= 0, let n = outline.item(atRow: row) as? WorkspaceNode, n.kind != .workspace else { return }
        outline.editColumn(0, row: row, with: nil, select: true)
    }
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let f = obj.object as? NSTextField else { return }
        let row = outline.row(for: f)
        guard row >= 0, let n = outline.item(atRow: row) as? WorkspaceNode else { return }
        let name = f.stringValue.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name != n.name else { f.stringValue = n.name; return }
        if n.kind == .file, let p = n.path {
            // Renames the entry only: it points at that name in the same folder (a badge shows if it doesn't exist).
            n.path = URL(fileURLWithPath: p).deletingLastPathComponent().appendingPathComponent(name).path
        }
        n.name = name
        touch()
    }

    private func select(_ n: WorkspaceNode) {
        let r = outline.row(forItem: n)
        if r >= 0 { outline.selectRowIndexes([r], byExtendingSelection: false); outline.scrollRowToVisible(r) }
    }

    private func key(_ e: NSEvent) -> Bool {
        if e.modifierFlags.contains(.command) && e.keyCode == 126 { moveUp(); return true }
        if e.modifierFlags.contains(.command) && e.keyCode == 125 { moveDown(); return true }
        if e.keyCode == 120 { renameSelected(); return true }   // F2
        return false
    }

    @objc private func doubleClicked() {
        guard let n = outline.item(atRow: outline.clickedRow) as? WorkspaceNode, n.kind == .file, let p = n.path else { return }
        main?.open(URL(fileURLWithPath: p))
    }

    /// Every file in the projects (Find in Projects).
    var allFiles: [String] { root.allFiles }

    // MARK: Data source

    func outlineView(_ ov: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let n = item as? WorkspaceNode else { return 1 }
        return n.children.count
    }
    func outlineView(_ ov: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let n = item as? WorkspaceNode else { return root }
        return n.children[index]
    }
    func outlineView(_ ov: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? WorkspaceNode)?.kind != .file }
    func outlineView(_ ov: NSOutlineView, viewFor col: NSTableColumn?, item: Any) -> NSView? {
        guard let n = item as? WorkspaceNode else { return nil }
        let symbol: String
        var text = n.name
        switch n.kind {
        case .workspace: symbol = modified ? "square.stack.3d.up.badge.automatic" : "square.stack.3d.up"; if modified { text = "* " + text }
        case .project: symbol = "shippingbox"
        case .folder: symbol = "folder"
        case .file: symbol = FileManager.default.fileExists(atPath: n.path ?? "") ? "doc" : "exclamationmark.triangle"
        }
        let c = PanelBase.cell(ov, "proj", text: text, image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil))
        c.textField?.isEditable = n.kind != .workspace
        c.textField?.delegate = self
        c.toolTip = n.path
        return c
    }

    // Drag a file onto a project or folder to move it there.
    func outlineView(_ ov: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let n = item as? WorkspaceNode, n.kind == .file else { return nil }
        let pb = NSPasteboardItem()
        pb.setString("\(ov.row(forItem: n))", forType: .init("app.grabwell.text-editor.project-node"))
        return pb
    }
    func outlineView(_ ov: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard let t = item as? WorkspaceNode, t.kind == .project || t.kind == .folder else { return [] }
        ov.setDropItem(t, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return .move
    }
    func outlineView(_ ov: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard let t = item as? WorkspaceNode, let s = info.draggingPasteboard.string(forType: .init("app.grabwell.text-editor.project-node")), let row = Int(s),
              let n = ov.item(atRow: row) as? WorkspaceNode, n.kind == .file, n.parent !== t else { return false }
        n.remove(); t.add(n); touch(); ov.expandItem(t)
        return true
    }
}
