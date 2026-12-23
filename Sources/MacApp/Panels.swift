import AppKit
import ScintillaKit
import EditorCore

enum PanelID {
    static let results = "results", functionList = "functionList", documentMap = "documentMap", documentList = "documentList"
    static let folderWorkspace = "folderWorkspace", clipboard = "clipboard", characters = "characters", udl = "udl"
    static func project(_ n: Int) -> String { "project\(n)" }
}

extension MainWindowController {
    /// Builds a panel the first time it's shown. Default edges: left for Document List, Folder as Workspace and the
    /// Project panels; right for Function List, Document Map, Character Panel and Clipboard History; bottom for
    /// Search results.
    func makePanel(_ id: String) -> DockPanel? {
        switch id {
        case PanelID.results:
            return DockPanel(id: id, title: L("Search results"), symbol: "magnifyingglass", content: ResultsDockContent(panel: resultsPanel), side: .bottom)
        case PanelID.functionList:
            return DockPanel(id: id, title: L("Function List"), symbol: "list.bullet.indent", content: FunctionListPanel(main: self), side: .right)
        case PanelID.documentMap:
            return DockPanel(id: id, title: L("Document Map"), symbol: "map", content: DocumentMapPanel(main: self), side: .right)
        case PanelID.documentList:
            return DockPanel(id: id, title: L("Document List"), symbol: "doc.on.doc", content: DocumentListPanel(main: self), side: .left)
        case PanelID.folderWorkspace:
            return DockPanel(id: id, title: L("Folder as Workspace"), symbol: "folder", content: FolderWorkspacePanel(main: self), side: .left)
        case PanelID.clipboard:
            return DockPanel(id: id, title: L("Clipboard History"), symbol: "doc.on.clipboard", content: ClipboardHistoryPanel(main: self), side: .right)
        case PanelID.characters:
            return DockPanel(id: id, title: L("Character Panel"), symbol: "character.textbox", content: CharacterPanel(main: self), side: .right)
        case PanelID.udl:
            let content = UDLPanel(main: self)
            let p = DockPanel(id: id, title: L("User Defined Language v2.1"), symbol: "textformat.abc", content: content, side: .float)
            p.floatSize = UDLPanel.floatSize
            p.onSideChange = { [weak content] in content?.sideChanged() }
            return p
        default:
            if id.hasPrefix("project"), let n = Int(id.dropFirst(7)), (1...3).contains(n) {
                return DockPanel(id: id, title: L("Project \(n)"), symbol: "folder.badge.gearshape", content: ProjectPanel(main: self, number: n), side: .left)
            }
            return nil
        }
    }

    func panelContent<T>(_ id: String, as: T.Type) -> T? { dock.panel(id, create: false)?.content as? T }

    func validatePanelItem(_ item: NSMenuItem) -> Bool? {
        if item.action == #selector(toggleUDLWindow(_:)) { item.state = dock.isVisible(PanelID.udl) ? .on : .off; return true }
        return nil
    }

    /// Project workspaces with unsaved changes ask before quitting.
    func confirmProjectsSaved() -> Bool {
        for n in 1...3 {
            guard let p = panelContent(PanelID.project(n), as: ProjectPanel.self), p.modified else { continue }
            if !p.askToSave() { return false }
        }
        return true
    }
}

/// Shared layout: an optional row of controls over a scrolling list.
class PanelBase: NSObject {
    weak var main: MainWindowController?
    let view = NSView()
    let scroll = NSScrollView()

    init(main: MainWindowController) {
        self.main = main
        super.init()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
    }

    func layout(toolbar: [NSView]) {
        let bar = NSStackView(views: toolbar)
        bar.orientation = .horizontal
        bar.spacing = 4
        bar.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.topAnchor), bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: toolbar.isEmpty ? view.topAnchor : bar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        if toolbar.isEmpty { bar.isHidden = true }
    }

    static func iconButton(_ symbol: String, _ tip: String, _ target: AnyObject, _ action: Selector) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: target, action: action)
        b.isBordered = false
        b.bezelStyle = .regularSquare
        b.toolTip = tip
        b.setAccessibilityLabel(tip)
        b.setContentHuggingPriority(.required, for: .horizontal)
        b.widthAnchor.constraint(equalToConstant: 22).isActive = true
        return b
    }

    static func cell(_ tv: NSTableView, _ id: String, text: String, image: NSImage? = nil) -> NSTableCellView {
        let ident = NSUserInterfaceItemIdentifier(id + (image == nil ? "" : ".img"))
        let c = tv.makeView(withIdentifier: ident, owner: nil) as? NSTableCellView ?? {
            let c = NSTableCellView()
            c.identifier = ident
            let t = NSTextField(labelWithString: "")
            t.lineBreakMode = .byTruncatingTail
            t.translatesAutoresizingMaskIntoConstraints = false
            c.addSubview(t); c.textField = t
            if image != nil {
                let iv = NSImageView(); iv.translatesAutoresizingMaskIntoConstraints = false
                c.addSubview(iv); c.imageView = iv
                NSLayoutConstraint.activate([iv.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 2), iv.widthAnchor.constraint(equalToConstant: 16),
                                             iv.centerYAnchor.constraint(equalTo: c.centerYAnchor),
                                             t.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 4)])
            } else {
                t.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 2).isActive = true
            }
            NSLayoutConstraint.activate([t.trailingAnchor.constraint(lessThanOrEqualTo: c.trailingAnchor, constant: -2),
                                         t.centerYAnchor.constraint(equalTo: c.centerYAnchor)])
            return c
        }()
        c.textField?.stringValue = text
        c.imageView?.image = image
        return c
    }
}

// MARK: - Search results

final class ResultsDockContent: DockContent {
    let panel: SearchResultsPanel
    var view: NSView { panel }
    init(panel: SearchResultsPanel) { self.panel = panel }
    var headerTitle: String? { panel.headerTitle }
}

// MARK: - Function List

final class FunctionListPanel: PanelBase, DockContent, NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate {
    final class Node: NSObject {
        let name: String, kind: OutlineItem.Kind?, position: Int
        var children: [Node]
        init(_ name: String, _ kind: OutlineItem.Kind?, _ position: Int, _ children: [Node] = []) {
            self.name = name; self.kind = kind; self.position = position; self.children = children
        }
    }
    let search = NSSearchField()
    let outline = PanelOutlineView()
    private var items: [OutlineItem] = []
    private var root: Node?
    private var flat: [Node] = []
    private var sorted: Bool
    private var token = 0
    private lazy var sortButton = PanelBase.iconButton("arrow.up.arrow.down", "Sort", self, #selector(toggleSort))

    override init(main: MainWindowController) {
        sorted = AppState.shared.settings.functionListSorted
        super.init(main: main)
        search.placeholderString = L("Search")
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.target = self
        search.action = #selector(filterChanged)
        search.setAccessibilityLabel(L("Search functions"))
        let reload = PanelBase.iconButton("arrow.clockwise", "Reload", self, #selector(reloadClicked))
        let prefs = PanelBase.iconButton("gearshape", "Preferences", self, #selector(prefsClicked(_:)))
        layout(toolbar: [search, sortButton, reload, prefs])
        let col = NSTableColumn(identifier: .init("name")); col.resizingMask = .autoresizingMask
        outline.addTableColumn(col)
        outline.outlineTableColumn = col
        outline.headerView = nil
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.doubleAction = #selector(open)
        outline.onReturn = { [weak self] in self?.returnPressed() }
        outline.setAccessibilityLabel(L("Function List"))
        outline.style = .sourceList
        scroll.documentView = outline
        updateSortButton()
    }

    func shown() { parse() }
    func activeDocumentChanged() { if view.window != nil && !view.isHidden { parse() } }
    func documentSaved() { if !view.isHidden { parse() } }
    func caretMoved() { selectCaretItem() }

    /// Parses the active document in the background; the newest request wins.
    func parse() {
        guard let main, let doc = main.current else { return }
        token += 1
        let t = token
        let data = main.editor.utf8Data
        let parser = FunctionParsers.shared.parser(for: doc.language.id)
        let name = doc.displayName
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = parser.map { FunctionList.parse(data, with: $0) } ?? []
            DispatchQueue.main.async {
                guard let self, self.token == t else { return }
                self.items = result
                self.rebuild(fileName: name)
            }
        }
    }

    private func nodes(_ list: [OutlineItem]) -> [Node] { list.map { Node($0.name, $0.kind, $0.position, nodes($0.children)) } }

    private func rebuild(fileName: String) {
        let list = sorted ? FunctionList.sorted(items) : items
        root = Node(fileName, nil, 0, nodes(list))
        flat = search.stringValue.isEmpty ? [] : nodes(FunctionList.filtered(list, search.stringValue))
        outline.reloadData()
        if search.stringValue.isEmpty, let r = root { outline.expandItem(r, expandChildren: true) }
        selectCaretItem()
    }

    private func selectCaretItem() {
        guard search.stringValue.isEmpty, let main, let r = root, view.window != nil else { return }
        guard let hit = FunctionList.item(containing: main.editor.currentPos, in: items) else { outline.deselectAll(nil); return }
        func find(_ n: Node) -> Node? {
            if n.kind != nil && n.position == hit.position && n.name == hit.name { return n }
            for c in n.children { if let f = find(c) { return f } }
            return nil
        }
        guard let n = find(r) else { return }
        let row = outline.row(forItem: n)
        if row >= 0, outline.selectedRow != row { outline.selectRowIndexes([row], byExtendingSelection: false); outline.scrollRowToVisible(row) }
    }

    @objc private func filterChanged() { rebuild(fileName: root?.name ?? "") }
    @objc private func toggleSort() { sorted.toggle(); updateSortButton(); rebuild(fileName: root?.name ?? "") }
    private func updateSortButton() {
        sortButton.contentTintColor = sorted ? .controlAccentColor : nil
        sortButton.toolTip = sorted ? "Sort: A to Z (click for file order)" : "Sort: file order (click for A to Z)"
    }
    @objc private func reloadClicked() { FunctionParsers.shared.reload(); parse() }
    @objc private func prefsClicked(_ b: NSButton) {
        let m = NSMenu()
        let it = m.addItem(withTitle: L("Sort functions (A to Z) by default"), action: #selector(toggleDefaultSort), keyEquivalent: "")
        it.target = self
        it.state = AppState.shared.settings.functionListSorted ? .on : .off
        m.addItem(.separator())
        let f = m.addItem(withTitle: L("Open Parser Folder"), action: #selector(openParserFolder), keyEquivalent: "")
        f.target = self
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 2), in: b)
    }
    @objc private func toggleDefaultSort() { AppState.shared.settings.functionListSorted.toggle() }
    @objc private func openParserFolder() {
        let u = FunctionParsers.shared.userFolder
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        SystemOpen.open(u)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.cancelOperation(_:)) { search.stringValue = ""; filterChanged(); main?.focusEditor(); return true }
        if sel == #selector(NSResponder.insertNewline(_:)) || sel == #selector(NSResponder.moveDown(_:)) {
            view.window?.makeFirstResponder(outline)
            if outline.selectedRow < 0 && outline.numberOfRows > 0 { outline.selectRowIndexes([0], byExtendingSelection: false) }
            return true
        }
        return false
    }

    private func returnPressed() {
        guard let n = outline.item(atRow: outline.selectedRow) as? Node else { return }
        if n.kind == .function || (n.kind == .class && n.children.isEmpty) { go(n) }
        else if outline.isItemExpanded(n) { outline.collapseItem(n) } else { outline.expandItem(n) }
    }
    @objc private func open() {
        guard let n = outline.item(atRow: outline.clickedRow) as? Node, n.kind != nil else { return }
        go(n)
    }
    private func go(_ n: Node) {
        guard let main else { return }
        let v = main.editor
        v.send(SCI_ENSUREVISIBLE, v.send(SCI_LINEFROMPOSITION, n.position))
        v.send(SCI_GOTOPOS, n.position)
        v.send(SCI_VERTICALCENTRECARET)
        main.focusEditor()
    }

    func outlineView(_ ov: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil { return search.stringValue.isEmpty ? (root == nil ? 0 : 1) : flat.count }
        return (item as? Node)?.children.count ?? 0
    }
    func outlineView(_ ov: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil { return search.stringValue.isEmpty ? root! : flat[index] }
        return (item as! Node).children[index]
    }
    func outlineView(_ ov: NSOutlineView, isItemExpandable item: Any) -> Bool { !((item as? Node)?.children.isEmpty ?? true) }
    func outlineView(_ ov: NSOutlineView, viewFor col: NSTableColumn?, item: Any) -> NSView? {
        guard let n = item as? Node else { return nil }
        let symbol = n.kind == nil ? "doc.text" : (n.kind == .class ? "cube" : "function")
        return PanelBase.cell(ov, "fn", text: n.name, image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil))
    }
}

/// Outline/table that reports Return and middle clicks, and can show a menu per row.
final class PanelOutlineView: NSOutlineView {
    var onReturn: (() -> Void)?
    var onDelete: (() -> Void)?
    var onKey: ((NSEvent) -> Bool)?
    var rowMenu: ((Int) -> NSMenu?)?
    override func keyDown(with e: NSEvent) {
        if let k = onKey, k(e) { return }
        if e.keyCode == 36 || e.keyCode == 76, let r = onReturn { r(); return }
        if e.keyCode == 51 || e.keyCode == 117, let d = onDelete { d(); return }
        super.keyDown(with: e)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        if row >= 0 && !selectedRowIndexes.contains(row) { selectRowIndexes([row], byExtendingSelection: false) }
        return rowMenu?(row) ?? super.menu(for: event)
    }
}

final class PanelTableView: NSTableView {
    var onReturn: (() -> Void)?
    var onMiddleClick: ((Int) -> Void)?
    var rowMenu: ((Int) -> NSMenu?)?
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 36 || e.keyCode == 76, let r = onReturn { r(); return }
        super.keyDown(with: e)
    }
    override func otherMouseUp(with e: NSEvent) {
        if e.buttonNumber == 2 { let r = row(at: convert(e.locationInWindow, from: nil)); if r >= 0 { onMiddleClick?(r) } }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        return rowMenu?(row) ?? super.menu(for: event)
    }
}

// MARK: - Document Map

/// A miniature of the active document (the same text, shown very small) with the part visible in the editor
/// shaded. Click or drag to scroll the editor there; the wheel scrolls the editor.
final class DocumentMapPanel: PanelBase, DockContent {
    let map = ScintillaView(frame: NSRect(x: 0, y: 0, width: 200, height: 400))
    let overlay = MapOverlayView()
    private var shownDoc: EditorDocument?
    private var peeking = false

    override init(main: MainWindowController) {
        super.init(main: main)
        scroll.removeFromSuperview()
        for v in [map, overlay] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
            NSLayoutConstraint.activate([v.topAnchor.constraint(equalTo: view.topAnchor), v.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                                         v.leadingAnchor.constraint(equalTo: view.leadingAnchor), v.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
        }
        overlay.panel = self
        overlay.setAccessibilityLabel(L("Document Map"))
        overlay.setAccessibilityRole(.group)
        EditorLook.setUpView(map)
        map.send(SCI_SETVSCROLLBAR, 0)
        map.send(SCI_SETHSCROLLBAR, 0)
        map.send(SCI_SETCARETSTYLE, Int(CARETSTYLE_INVISIBLE))
        map.send(SCI_SETCARETLINEVISIBLE, 0)
        map.send(SCI_SETCARETLINEFRAME, 0)
        map.send(SCI_SETINDENTATIONGUIDES, Int(SC_IV_NONE))
    }

    func shown() { attach(main?.current) }
    func activeDocumentChanged() { if !peeking { attach(main?.current) } }
    func documentsChanged() { if !peeking && shownDoc !== main?.current { attach(main?.current) } }
    func editorScrolled() { follow() }
    func caretMoved() { follow() }

    private func attach(_ doc: EditorDocument?) {
        guard let main, let doc else { return }
        shownDoc = doc
        map.send(SCI_SETDOCPOINTER, 0, doc.docPointer)
        EditorLook.apply(doc.language, theme: main.theme, to: map, attachLexer: false)
        for m in 0..<5 { map.send(SCI_SETMARGINWIDTHN, m, 0) }
        map.send(SCI_SETMARGINLEFT, 0, 2); map.send(SCI_SETMARGINRIGHT, 0, 2)
        map.send(SCI_SETWRAPMODE, main.settings.wordWrap ? Int(SC_WRAP_WORD) : Int(SC_WRAP_NONE))
        map.send(SCI_SETZOOM, -10)
        map.send(SCI_SETCARETLINEVISIBLE, 0)
        follow()
    }

    /// Shows another document while the mouse rests on its tab (Document Map peek).
    func peek(_ doc: EditorDocument?) {
        if let doc, doc !== main?.current { peeking = true; attach(doc) }
        else if peeking { peeking = false; attach(main?.current) }
    }

    // Geometry: display lines in the editor and the map.
    var lineHeight: CGFloat { CGFloat(max(1, map.send(SCI_TEXTHEIGHT, 0))) }

    /// Keeps the shaded zone in view: the map scrolls in proportion to the editor.
    func follow() {
        guard let e = main?.editor, !peeking else { overlay.needsDisplay = true; return }
        let eTotal = e.send(SCI_VISIBLEFROMDOCLINE, e.lineCount), eOn = e.send(SCI_LINESONSCREEN)
        let mTotal = map.send(SCI_VISIBLEFROMDOCLINE, map.lineCount), mOn = Int(view.bounds.height / lineHeight)
        var first = 0
        if mTotal > mOn && eTotal > eOn {
            first = Int(Double(e.send(SCI_GETFIRSTVISIBLELINE)) / Double(eTotal - eOn) * Double(mTotal - mOn))
        }
        if map.send(SCI_GETFIRSTVISIBLELINE) != first { map.send(SCI_SETFIRSTVISIBLELINE, max(0, first)) }
        overlay.needsDisplay = true
    }

    /// The zone (in overlay coordinates, flipped) covering the editor's visible lines.
    var zone: NSRect? {
        guard let e = main?.editor, !peeking else { return nil }
        let first = e.send(SCI_GETFIRSTVISIBLELINE)
        let firstDoc = e.send(SCI_DOCLINEFROMVISIBLE, first)
        let lastDoc = e.send(SCI_DOCLINEFROMVISIBLE, first + e.send(SCI_LINESONSCREEN) - 1)
        let mFirst = map.send(SCI_GETFIRSTVISIBLELINE)
        let top = CGFloat(map.send(SCI_VISIBLEFROMDOCLINE, firstDoc) - mFirst) * lineHeight
        let bottom = CGFloat(map.send(SCI_VISIBLEFROMDOCLINE, lastDoc) + 1 - mFirst) * lineHeight
        return NSRect(x: 0, y: top, width: overlay.bounds.width, height: max(lineHeight, bottom - top))
    }

    /// Centres the editor on the line shown at `y`.
    func scrollEditor(toMapY y: CGFloat) {
        guard let e = main?.editor, !peeking else { return }
        let display = map.send(SCI_GETFIRSTVISIBLELINE) + Int(max(0, y) / lineHeight)
        let doc = map.send(SCI_DOCLINEFROMVISIBLE, display)
        e.send(SCI_SETFIRSTVISIBLELINE, max(0, e.send(SCI_VISIBLEFROMDOCLINE, doc) - e.send(SCI_LINESONSCREEN) / 2))
        follow()
    }
}

final class MapOverlayView: NSView {
    weak var panel: DocumentMapPanel?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { frame.contains(p) ? self : nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let z = panel?.zone else { return }
        // Global Styles › Document map: background = the visible zone, foreground = its border.
        let spec = Themes.shared.theme(for: effectiveAppearance).data.globals["documentMap"]
        (spec?.bg.map { Theme.color($0).withAlphaComponent(0.35) } ?? NSColor.labelColor.withAlphaComponent(0.10)).setFill()
        z.fill()
        (spec?.fg.map { Theme.color($0).withAlphaComponent(0.6) } ?? NSColor.labelColor.withAlphaComponent(0.25)).setStroke()
        NSBezierPath(rect: z.insetBy(dx: 0.5, dy: 0.5)).stroke()
    }
    override func mouseDown(with e: NSEvent) { panel?.scrollEditor(toMapY: convert(e.locationInWindow, from: nil).y) }
    override func mouseDragged(with e: NSEvent) { panel?.scrollEditor(toMapY: convert(e.locationInWindow, from: nil).y) }
    override func scrollWheel(with e: NSEvent) { panel?.main?.editor.scrollWheel(with: e) }
    override func keyDown(with e: NSEvent) {
        guard let v = panel?.main?.editor else { return super.keyDown(with: e) }
        switch e.keyCode {
        case 125: v.send(SCI_LINESCROLL, 0, 1)
        case 126: v.send(SCI_LINESCROLL, 0, -1)
        case 121: v.send(SCI_LINESCROLL, 0, v.send(SCI_LINESONSCREEN))
        case 116: v.send(SCI_LINESCROLL, 0, -v.send(SCI_LINESONSCREEN))
        default: super.keyDown(with: e)
        }
    }
}

// MARK: - Document List

final class DocumentListPanel: PanelBase, DockContent, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    enum Row { case group(Int), doc(EditorDocument, view: Int) }
    let table = PanelTableView()
    private var rows: [Row] = []
    private var settings: EditorSettings { AppState.shared.settings }

    override init(main: MainWindowController) {
        super.init(main: main)
        layout(toolbar: [])
        for (id, title, w) in [("name", "Name", 160.0), ("ext", "Ext.", 50.0), ("path", "Path", 220.0)] { // l10n
            let c = NSTableColumn(identifier: .init(id)); c.title = L(UIText(key: title)); c.width = w
            c.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
            table.addTableColumn(c)
        }
        table.usesAlternatingRowBackgroundColors = false
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.onReturn = { [weak self] in self?.activateSelected() }
        table.onMiddleClick = { [weak self] r in self?.close(row: r) }
        table.rowMenu = { [weak self] r in self?.menu(forRow: r) }
        table.setAccessibilityLabel(L("Document List"))
        let header = NSMenu(); header.delegate = self
        table.headerView?.menu = header
        scroll.documentView = table
        updateColumns()
    }

    func shown() { reload() }
    func documentsChanged() { reload() }
    func activeDocumentChanged() { reload() }

    private func updateColumns() {
        table.tableColumns.first { $0.identifier.rawValue == "ext" }?.isHidden = !settings.docListShowExtension
        table.tableColumns.first { $0.identifier.rawValue == "path" }?.isHidden = !settings.docListShowPath
    }

    func reload() {
        guard let main else { return }
        rows = []
        let both = main.bothViewsShown
        for p in main.panes where !p.documents.isEmpty {
            if settings.docListGroupByView && both { rows.append(.group(p.index)) }
            var docs = p.documents
            if let s = table.sortDescriptors.first, let key = s.key {
                docs.sort { a, b in
                    let x = value(a, key), y = value(b, key)
                    let r = x.localizedStandardCompare(y) == .orderedAscending
                    return s.ascending ? r : !r && x != y
                }
            }
            rows += docs.map { .doc($0, view: p.index) }
        }
        table.reloadData()
        if let cur = main.current, let i = rows.firstIndex(where: { if case .doc(let d, let v) = $0 { return d === cur && v == main.pane.index }; return false }) {
            table.selectRowIndexes([i], byExtendingSelection: false)
            table.scrollRowToVisible(i)
        }
    }

    private func value(_ d: EditorDocument, _ key: String) -> String {
        switch key {
        case "ext": return d.url?.pathExtension ?? ""
        case "path": return d.url?.path ?? d.untitledName
        default: return d.displayName
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tv: NSTableView, isGroupRow row: Int) -> Bool { if case .group = rows[row] { return true }; return false }
    func tableView(_ tv: NSTableView, shouldSelectRow row: Int) -> Bool { if case .group = rows[row] { return false }; return true }
    func tableView(_ tv: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .group(let v):
            return col == nil || col?.identifier.rawValue == "name" ? PanelBase.cell(tv, "group", text: v == 0 ? L("Main View") : L("Second View")) : nil
        case .doc(let d, _):
            let id = col?.identifier.rawValue ?? "name"
            if id == "name" {
                let c = PanelBase.cell(tv, "name", text: AppState.shared.settings.unsavedPrefix(d.isModified) + d.displayName, image: swatch(d))
                c.toolTip = d.toolTip
                return c
            }
            return PanelBase.cell(tv, id, text: value(d, id))
        }
    }
    func tableView(_ tv: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) { reload() }
    func tableView(_ tv: NSTableView, typeSelectStringFor col: NSTableColumn?, row: Int) -> String? {
        if case .doc(let d, _) = rows[row] { return d.displayName }
        return nil
    }

    private func swatch(_ d: EditorDocument) -> NSImage? {
        let symbol = d.monitoring ? "eye" : (d.isReadOnly ? "lock.fill" : "doc")
        let base = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        guard let n = d.tabColor else { return base }
        return NSImage(size: NSSize(width: 14, height: 14), flipped: false) { r in
            TabColors.color(n).setFill(); NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3).fill(); return true
        }
    }

    private func doc(at row: Int) -> (EditorDocument, Int)? {
        guard rows.indices.contains(row), case .doc(let d, let v) = rows[row] else { return nil }
        return (d, v)
    }
    private func activate(row: Int) {
        guard let main, let (d, v) = doc(at: row) else { return }
        main.focus(main.panes[v], makeKey: false)
        if let i = main.pane.index(of: d) { main.activate(i) }
    }
    /// A plain click opens the document; ⌘- and ⇧-clicks only build a selection.
    @objc private func clicked() {
        guard table.clickedRow >= 0, table.selectedRowIndexes.count <= 1 else { return }
        activate(row: table.clickedRow)
    }
    private func activateSelected() { activate(row: table.selectedRow); main?.focusEditor() }
    private func close(row: Int) {
        guard let main, let (d, _) = doc(at: row) else { return }
        activate(row: row)
        if let i = main.pane.index(of: d) { main.closeTab(i) }
    }
    private func menu(forRow row: Int) -> NSMenu? {
        guard let main, let (d, _) = doc(at: row) else { return nil }
        if table.selectedRowIndexes.contains(row), table.selectedRowIndexes.count > 1 { return selectionMenu() }
        activate(row: row)
        guard let i = main.pane.index(of: d) else { return nil }
        return MenuBuilder.tabMenu(for: i, document: d)
    }

    // MARK: Several selected documents (row 162@3)

    /// Selected documents with their view, in list order.
    var selectedDocuments: [(EditorDocument, Int)] { table.selectedRowIndexes.compactMap { doc(at: $0) } }

    private func selectionMenu() -> NSMenu {
        let m = NSMenu()
        for (t, a) in [(L("Close Selected"), #selector(closeSelectedAction)), (L("Close Others"), #selector(closeOthersAction)),
                       (L("Copy Selected Names"), #selector(copyNamesAction)), (L("Copy Selected Pathnames"), #selector(copyPathsAction))] {
            m.addItem(withTitle: t, action: a, keyEquivalent: "").target = self
        }
        return m
    }
    @objc private func closeSelectedAction() { close(selectedDocuments) }
    @objc private func closeOthersAction() {
        let keep = selectedDocuments
        close(rows.indices.compactMap { doc(at: $0) }.filter { d in !keep.contains { $0.0 === d.0 && $0.1 == d.1 } })
    }
    @objc private func copyNamesAction() { copySelected(paths: false) }
    @objc private func copyPathsAction() { copySelected(paths: true) }

    /// Closes documents view by view (each view asks about its own unsaved documents).
    func close(_ docs: [(EditorDocument, Int)]) {
        guard let main else { return }
        for v in [1, 0] {
            let these = docs.filter { $0.1 == v }.map(\.0)
            guard !these.isEmpty, main.panes.indices.contains(v) else { continue }
            main.focus(main.panes[v], makeKey: false)
            main.closeDocuments(these)
        }
        reload()
    }

    /// One name (or full path; untitled documents give their name) per line.
    func copySelected(paths: Bool, to pb: NSPasteboard = .general) {
        let lines = selectedDocuments.map { paths ? ($0.0.url?.path ?? $0.0.displayName) : $0.0.displayName }
        guard !lines.isEmpty else { return }
        pb.clearContents()
        pb.setString(lines.joined(separator: "\n"), forType: .string)
    }

    // Header menu: extra columns and grouping.
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        for (title, sel, on) in [("Ext.", #selector(toggleExt), settings.docListShowExtension), ("Path", #selector(togglePath), settings.docListShowPath), // l10n
                                 ("Group by View", #selector(toggleGroup), settings.docListGroupByView)] { // l10n
            let it = m.addItem(withTitle: L(UIText(key: title)), action: sel, keyEquivalent: "")
            it.target = self; it.state = on ? .on : .off
        }
    }
    @objc private func toggleExt() { settings.docListShowExtension.toggle(); updateColumns() }
    @objc private func togglePath() { settings.docListShowPath.toggle(); updateColumns() }
    @objc private func toggleGroup() { settings.docListGroupByView.toggle(); reload() }
}

// MARK: - Clipboard History

/// Records text copied in any application while the panel exists (newest first). macOS sends no notification
/// for clipboard changes, so the pasteboard's change count is checked twice a second.
final class ClipboardHistoryPanel: PanelBase, DockContent, NSTableViewDataSource, NSTableViewDelegate {
    let table = PanelTableView()
    private(set) var entries: [String] = []
    private var lastCount = NSPasteboard.general.changeCount
    private var timer: Timer?
    static let pollInterval = 0.5, maxEntries = 500, shownLength = 257

    override init(main: MainWindowController) {
        super.init(main: main)
        layout(toolbar: [])
        let c = NSTableColumn(identifier: .init("text")); c.resizingMask = .autoresizingMask
        table.addTableColumn(c)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(paste)
        table.onReturn = { [weak self] in self?.paste() }
        table.setAccessibilityLabel(L("Clipboard History"))
        scroll.documentView = table
        if let s = NSPasteboard.general.string(forType: .string), !s.isEmpty { entries = [s] }
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in self?.poll() }
    }
    deinit { timer?.invalidate() }

    func poll() {
        let pb = NSPasteboard.general
        guard pb.changeCount != lastCount else { return }
        lastCount = pb.changeCount
        guard let s = pb.string(forType: .string), !s.isEmpty else { return }
        record(s)
    }

    func record(_ s: String) {
        entries.removeAll { $0 == s }
        entries.insert(s, at: 0)
        if entries.count > Self.maxEntries { entries.removeLast(entries.count - Self.maxEntries) }
        table.reloadData()
    }

    static func display(_ s: String) -> String {
        let one = s.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        return one.count > shownLength ? String(one.prefix(shownLength)) + "..." : one
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }
    func tableView(_ tv: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        let c = PanelBase.cell(tv, "clip", text: Self.display(entries[row]))
        c.toolTip = String(entries[row].prefix(2000))
        return c
    }

    @objc private func paste() {
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard let main, entries.indices.contains(row), main.current?.isReadOnly == false else { Feedback.beep(); return }
        main.editor.send(SCI_REPLACESEL, 0, string: entries[row])
        main.focusEditor()
    }
}

// MARK: - Character panel

/// The 256 code values of an 8-bit encoding: the document's own, or (for Unicode documents) the Mac's default 8-bit
/// encoding. Double-click a cell to insert its text; Return inserts the character.
final class CharacterPanel: PanelBase, DockContent, NSTableViewDataSource, NSTableViewDelegate {
    let table = PanelTableView()
    private var rows: [CharacterTable.Row] = []
    private var encoding: String.Encoding = .macOSRoman
    static let columns = [("value", "Value", 44.0), ("hex", "Hex", 36.0), ("char", "Character", 66.0), ("name", "HTML Name", 74.0), // l10n
                          ("dec", "HTML Decimal", 86.0), ("hexent", "HTML Hexadecimal", 104.0)] // l10n

    override init(main: MainWindowController) {
        super.init(main: main)
        layout(toolbar: [])
        for (id, title, w) in Self.columns {
            let c = NSTableColumn(identifier: .init(id)); c.title = L(UIText(key: title)); c.width = w
            table.addTableColumn(c)
        }
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(insertCell)
        table.onReturn = { [weak self] in self?.insert(column: "char", row: self?.table.selectedRow ?? -1) }
        table.setAccessibilityLabel(L("Character Panel"))
        table.usesAlternatingRowBackgroundColors = true
        scroll.documentView = table
        scroll.hasHorizontalScroller = true
        reloadRows()
    }

    func shown() { reloadRows() }
    func activeDocumentChanged() { reloadRows() }

    private func reloadRows() {
        let enc = main?.current?.encoding
        let target: String.Encoding
        switch enc?.kind {
        case .ansi?, .charset?: target = enc!.stringEncoding
        default: target = .macOSRoman
        }
        guard target != encoding || rows.isEmpty else { return }
        encoding = target
        rows = CharacterTable.rows(encoding: target)
        table.reloadData()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tv: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        guard let id = col?.identifier.rawValue else { return nil }
        return PanelBase.cell(tv, id, text: text(id, rows[row]))
    }
    private func text(_ id: String, _ r: CharacterTable.Row) -> String {
        switch id {
        case "value": return "\(r.value)"
        case "hex": return r.hex
        case "char": return r.character
        case "name": return r.htmlName
        case "dec": return r.htmlDecimal
        default: return r.htmlHex
        }
    }

    @objc private func insertCell() {
        let c = table.clickedColumn
        guard c >= 0 else { return }
        insert(column: table.tableColumns[c].identifier.rawValue, row: table.clickedRow)
    }

    func insert(column: String, row: Int) {
        guard let main, rows.indices.contains(row), main.current?.isReadOnly == false else { return }
        let r = rows[row]
        let s = column == "char" ? (r.scalar.map { String(Character($0)) } ?? "") : text(column, r)
        guard !s.isEmpty else { return }
        main.editor.send(SCI_REPLACESEL, 0, string: s)
        main.focusEditor()
    }
}
