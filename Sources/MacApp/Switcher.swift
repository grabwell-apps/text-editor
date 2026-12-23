import AppKit
import ScintillaKit
import EditorCore

// MARK: - Tab peek

/// Hovering over an inactive tab: a small preview of that document (setting "Peek on tab"), and/or that document
/// in the Document Map (setting "Peek on Document Map").
final class TabPeek {
    weak var main: MainWindowController?
    private var popover: NSPopover?
    private var pending: DispatchWorkItem?
    init(main: MainWindowController) { self.main = main }

    func hover(_ doc: EditorDocument?, in pane: EditorPane) {
        guard let main else { return }
        pending?.cancel()
        if main.settings.docMapPeek { main.panelContent(PanelID.documentMap, as: DocumentMapPanel.self)?.peek(doc) }
        guard main.settings.tabPeek, let doc, doc !== pane.current else { popover?.close(); popover = nil; return }
        // A short rest on the tab before the preview appears.
        let work = DispatchWorkItem { [weak self] in self?.show(doc, in: pane) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func show(_ doc: EditorDocument, in pane: EditorPane) {
        guard let main, let window = main.window else { return }
        let text = main.withView(doc) { v -> String in
            let end = v.send(SCI_POSITIONFROMLINE, min(v.lineCount, 30))
            return v.textRange(0..<(end > 0 ? end : v.send(SCI_GETLENGTH)))
        }
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 240))
        tv.isEditable = false
        tv.font = .monospacedSystemFont(ofSize: 9, weight: .regular)
        tv.string = text
        tv.textContainerInset = NSSize(width: 6, height: 6)
        let vc = NSViewController(); vc.view = tv
        let p = NSPopover()
        p.contentViewController = vc
        p.behavior = .transient
        p.animates = false
        let mouse = pane.tabBar.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        popover?.close()
        popover = p
        p.show(relativeTo: NSRect(x: mouse.x, y: 0, width: 1, height: pane.tabBar.bounds.height), of: pane.tabBar, preferredEdge: .minY)
    }
}

// MARK: - Document Switcher

/// ⌃Tab: while Control is held, a list of documents (most recently used first, or tab order); Tab and ⇧Tab move;
/// releasing Control opens the highlighted one; Esc cancels. A quick press-and-release just switches.
final class DocumentSwitcher: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    static var shared: DocumentSwitcher?
    weak var main: MainWindowController?
    private let panel: NSPanel
    private let table = NSTableView()
    private var docs: [EditorDocument] = []
    private var selected = 0
    private var monitor: Any?

    init(main: MainWindowController) {
        self.main = main
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 260), styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
                        backing: .buffered, defer: true)
        super.init()
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .modalPanel
        let col = NSTableColumn(identifier: .init("d")); col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 22
        table.setAccessibilityLabel(L("Document Switcher"))
        let scroll = NSScrollView(frame: panel.contentView!.bounds.insetBy(dx: 8, dy: 8))
        scroll.autoresizingMask = [.width, .height]
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        table.backgroundColor = .clear
        panel.contentView?.addSubview(scroll)
    }

    var isShown: Bool { panel.isVisible }

    func start(forward: Bool) {
        guard let main, let w = main.window else { return }
        let all = main.allDocuments
        if main.settings.documentSwitcherMRU {
            docs = main.mru.compactMap { id in all.first { ObjectIdentifier($0) == id } }
            docs += all.filter { d in !docs.contains { $0 === d } }
        } else {
            docs = all
        }
        guard docs.count > 1 else { return }
        let cur = docs.firstIndex { $0 === main.current } ?? 0
        selected = (cur + (forward ? 1 : docs.count - 1)) % docs.count
        table.reloadData()
        let h = min(CGFloat(docs.count) * 24 + 24, 420)
        panel.setContentSize(NSSize(width: 320, height: h))
        panel.setFrameOrigin(NSPoint(x: w.frame.midX - 160, y: w.frame.midY - h / 2))
        select()
        panel.orderFront(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] e in
            guard let self else { return e }
            if e.type == .flagsChanged && !e.modifierFlags.contains(.control) { self.finish(open: true); return nil }
            if e.type == .keyDown {
                if e.keyCode == 48 { self.step(e.modifierFlags.contains(.shift) ? -1 : 1); return nil }   // Tab
                if e.keyCode == 53 || (e.keyCode == 13 && e.modifierFlags.contains(.control)) { self.finish(open: false); return nil }   // Esc, ⌃W
                if e.keyCode == 125 { self.step(1); return nil }
                if e.keyCode == 126 { self.step(-1); return nil }
                if e.keyCode == 36 { self.finish(open: true); return nil }
            }
            return e
        }
        // Control may already be up (a quick tap).
        if !NSEvent.modifierFlags.contains(.control) { finish(open: true) }
    }

    func step(_ d: Int) { selected = (selected + d + docs.count) % docs.count; select() }
    private func select() { table.selectRowIndexes([selected], byExtendingSelection: false); table.scrollRowToVisible(selected); table.reloadData() }

    func finish(open: Bool) {
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        panel.orderOut(nil)
        if open, docs.indices.contains(selected) { main?.reveal(docs[selected]); main?.focusEditor() }
        DocumentSwitcher.shared = nil
    }

    func numberOfRows(in tableView: NSTableView) -> Int { docs.count }
    func tableView(_ tv: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        let c = PanelBase.cell(tv, "sw", text: AppState.shared.settings.unsavedPrefix(docs[row].isModified) + docs[row].displayName)
        c.textField?.font = row == selected ? .boldSystemFont(ofSize: 13) : .systemFont(ofSize: 13)
        return c
    }
}

extension MainWindowController {
    /// ⌃Tab / ⌃⇧Tab: the Document Switcher when it's on and Control is held, else plain next / previous tab.
    func switchDocument(forward: Bool) -> Bool {
        guard settings.documentSwitcher, NSApp.currentEvent?.modifierFlags.contains(.control) == true,
              NSApp.currentEvent?.type == .keyDown else { return false }
        if let s = DocumentSwitcher.shared, s.isShown { s.step(forward ? 1 : -1); return true }
        let s = DocumentSwitcher(main: self)
        DocumentSwitcher.shared = s
        s.start(forward: forward)
        return true
    }

    @objc func showWindowsDialog(_ s: Any?) { WindowsDialog(main: self).show() }
}

// MARK: - Windows… dialog

/// Window › Windows…: the active view's documents with Name, Path, Type, Size and Modified time; sort by header;
/// Activate, Save, Close, Sort Tabs (apply this order to the tab bar), OK.
final class WindowsDialog: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private static var open: WindowsDialog?
    weak var main: MainWindowController?
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 380), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
    let table = PanelTableView()
    private var docs: [EditorDocument] = []
    private let footer = NSTextField(labelWithString: "")
    static let columns = [("name", "Name", 150.0), ("path", "Path", 220.0), ("type", "Type", 70.0), ("size", "Size", 70.0), ("date", "Modified Time", 140.0)] // l10n

    init(main: MainWindowController) {
        self.main = main
        super.init()
        panel.title = L("Windows")
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.contentMinSize = NSSize(width: 480, height: 220)
        for (id, title, w) in Self.columns {
            let c = NSTableColumn(identifier: .init(id)); c.title = L(UIText(key: title)); c.width = w
            c.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
            table.addTableColumn(c)
        }
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(activate)
        table.onReturn = { [weak self] in self?.activate() }
        table.rowMenu = { [weak self] _ in self?.copyMenu() }
        table.setAccessibilityLabel(L("Open documents"))
        let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder
        let buttons = [("Activate", #selector(activate)), ("Save", #selector(saveSelected)), ("Close Window(s)", #selector(closeSelected)),
                       (L("Sort Tabs"), #selector(sortTabs)), ("OK", #selector(ok))].map { t, s -> NSButton in
            let b = NSButton(title: t, target: self, action: s); b.bezelStyle = .rounded; return b
        }
        buttons.last?.keyEquivalent = "\r"
        let col = NSStackView(views: buttons); col.orientation = .vertical; col.alignment = .leading; col.spacing = 8
        for b in buttons { b.widthAnchor.constraint(equalToConstant: 130).isActive = true }
        let content = panel.contentView!
        for v in [scroll, col, footer] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v) }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 12), scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: col.leadingAnchor, constant: -12), scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
            col.topAnchor.constraint(equalTo: content.topAnchor, constant: 12), col.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            footer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12), footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
        ])
        reload()
    }

    func show() {
        WindowsDialog.open?.panel.close()
        WindowsDialog.open = self
        if let w = main?.window { panel.setFrameOrigin(NSPoint(x: w.frame.midX - 320, y: w.frame.midY - 190)) }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(table)
    }
    func windowWillClose(_ n: Notification) { if WindowsDialog.open === self { WindowsDialog.open = nil } }

    private func reload() {
        guard let main else { return }
        docs = main.documents
        if let s = table.sortDescriptors.first, let key = s.key {
            docs.sort { a, b in
                let r = compare(a, b, key)
                return s.ascending ? r == .orderedAscending : r == .orderedDescending
            }
        }
        table.reloadData()
        footer.stringValue = L("total documents: \(docs.count)")
        if let c = main.current, let i = docs.firstIndex(where: { $0 === c }) { table.selectRowIndexes([i], byExtendingSelection: false) }
    }

    private func size(_ d: EditorDocument) -> Int { main?.withView(d) { $0.send(SCI_GETLENGTH) } ?? 0 }
    private func modified(_ d: EditorDocument) -> Date? { d.url.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date } }
    private func compare(_ a: EditorDocument, _ b: EditorDocument, _ key: String) -> ComparisonResult {
        switch key {
        case "size": return size(a) == size(b) ? .orderedSame : (size(a) < size(b) ? .orderedAscending : .orderedDescending)
        case "date": return (modified(a) ?? .distantPast).compare(modified(b) ?? .distantPast)
        default: return text(a, key).localizedStandardCompare(text(b, key))
        }
    }
    private func text(_ d: EditorDocument, _ key: String) -> String {
        switch key {
        case "name": return AppState.shared.settings.unsavedPrefix(d.isModified) + d.displayName
        case "path": return d.url?.deletingLastPathComponent().path ?? ""
        case "type": return d.language.id == "normal" ? L("Normal text") : d.language.name
        case "size": return ByteCountFormatter.string(fromByteCount: Int64(size(d)), countStyle: .file)
        default:
            let f = DateFormatter(); f.dateStyle = .short; f.timeStyle = .short
            return modified(d).map { f.string(from: $0) } ?? ""
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { docs.count }
    func tableView(_ tv: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        guard let id = col?.identifier.rawValue else { return nil }
        return PanelBase.cell(tv, "w." + id, text: text(docs[row], id))
    }
    func tableView(_ tv: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) { reload() }
    func tableView(_ tv: NSTableView, typeSelectStringFor col: NSTableColumn?, row: Int) -> String? { docs[row].displayName }

    private var selection: [EditorDocument] { table.selectedRowIndexes.map { docs[$0] } }

    @objc private func activate() {
        guard let main, let d = (table.clickedRow >= 0 ? docs[table.clickedRow] : selection.first) else { return }
        main.reveal(d)
        panel.close()
        main.window?.makeKeyAndOrderFront(nil)
    }
    @objc private func saveSelected() { for d in selection { main?.save(d) }; table.reloadData() }
    @objc private func closeSelected() { main?.closeDocuments(selection); reload() }
    /// Puts the tabs in this list's order.
    @objc private func sortTabs() {
        guard let main else { return }
        let activeDoc = main.current
        main.documents = docs.filter { d in main.documents.contains { $0 === d } }
        main.active = main.documents.firstIndex { $0 === activeDoc } ?? 0
        main.reloadTabs()
        main.sessionDirty = true
    }
    @objc private func ok() { panel.close() }

    private func copyMenu() -> NSMenu {
        let m = NSMenu()
        let a = m.addItem(withTitle: L("Copy Name(s)"), action: #selector(copyNames), keyEquivalent: ""); a.target = self
        let b = m.addItem(withTitle: L("Copy Pathname(s)"), action: #selector(copyPaths), keyEquivalent: ""); b.target = self
        return m
    }
    @objc func copyNames() { FinderActions.copy(selection.map(\.displayName).joined(separator: "\n")) }
    @objc func copyPaths() { FinderActions.copy(selection.map { $0.url?.path ?? $0.untitledName }.joined(separator: "\n")) }
    @objc func copy(_ s: Any?) { copyNames() }
}
