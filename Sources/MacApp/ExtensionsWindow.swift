import AppKit
import UniformTypeIdentifiers
import ScintillaKit
import EditorCore

/// The Extensions menu (row 135@5): one submenu per running extension with its commands and an About item, then
/// Manage Extensions… and Open Extensions Folder….
enum ExtensionsMenu {
    static let title = "Extensions"
    static var menu: NSMenu? { NSApp?.mainMenu?.item(english: title)?.submenu }

    static func fill(_ m: NSMenu) {
        typealias C = MainWindowController
        m.removeAllItems()
        let host = ExtensionHost.shared
        let running = host.packages.filter { host.loaded[$0.id] != nil }
        for p in running {
            let sub = MenuBuilder.submenu(m, p.manifest.name)
            let cmds = host.loaded[p.id]?.commands ?? []
            for c in cmds {
                let item = MenuBuilder.item(sub, c.title, #selector(C.runExtensionCommand(_:)), object: ExtensionHost.commandKey(p.id, c.title))
                if let k = c.key { Shortcuts.set(item, k) }
            }
            if !cmds.isEmpty { sub.addItem(.separator()) }
            MenuBuilder.item(sub, L("About \(p.manifest.name)…"), #selector(C.aboutExtension(_:)), object: p.id)
        }
        if !running.isEmpty { m.addItem(.separator()) }
        MenuBuilder.item(m, "Manage Extensions…", #selector(C.showExtensions(_:)))
        MenuBuilder.item(m, "Open Extensions Folder…", #selector(C.openExtensionsFolder(_:)))
    }

    static func rebuild() {
        guard let m = menu else { return }
        fill(m)
        Shortcuts.applyMenus()
    }

    private static var pending = false
    /// Commands added one by one while a script loads become one rebuild.
    static func rebuildSoon() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { pending = false; rebuild() }
    }
}

/// Extensions › Manage Extensions… (rows 137–144@5): Available (the extensions that come with the app), Updates and
/// Installed, a search field, details, and Install / Update / Remove / on-off switches, all without relaunching.
final class ExtensionsWindow: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private(set) static var shared: ExtensionsWindow?
    static func show() {
        if shared == nil { shared = ExtensionsWindow() }
        shared?.refresh()
        if shared?.window?.isVisible != true { shared?.window?.center() }
        shared?.showWindow(nil)
    }
    /// Self-tests build the window without showing it.
    static func make() -> ExtensionsWindow { if shared == nil { shared = ExtensionsWindow() }; shared!.refresh(); return shared! }

    enum Tab: Int, CaseIterable {
        case available, updates, installed
        var title: String { ["Available", "Updates", "Installed"][rawValue] }
    }
    struct Row { var package: ExtensionPackage; var installed: ExtensionPackage?; var bundled: ExtensionPackage? }

    private(set) var tab: Tab = .installed
    private(set) var rows: [Row] = []
    private(set) var shown: [Int] = []
    private var handlers: [UI.Handler] = []
    let tabs = NSSegmentedControl()
    let filter = NSSearchField()
    let table = NSTableView()
    let details = NSTextView()
    let footer = NSTextField(labelWithString: "")
    private(set) var installB = NSButton(), updateB = NSButton(), removeB = NSButton()
    private var host: ExtensionHost { .shared }

    /// The extensions that come with the app (Resources/Extensions): the catalogue (row 152@5).
    static var catalogue: [ExtensionPackage] {
        guard let dir = Resources.url("Extensions") else { return [] }
        return ExtensionStore(folder: dir).packages().filter { $0.problem == nil }
    }

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: true)
        w.title = L("Manage Extensions")
        w.contentMinSize = NSSize(width: 600, height: 400)
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        guard let content = window?.contentView else { return }
        tabs.segmentCount = Tab.allCases.count
        for t in Tab.allCases { tabs.setLabel(t.title, forSegment: t.rawValue) }
        tabs.target = self; tabs.action = #selector(tabChanged(_:))
        filter.placeholderString = L("Search")
        filter.setAccessibilityLabel(L("Search extensions"))
        filter.delegate = self
        filter.sendsSearchStringImmediately = true
        filter.target = self; filter.action = #selector(filterChanged(_:))

        for (id, title, width) in [("on", "On", 34.0), ("name", "Name", 220.0), ("version", "Version", 80.0), ("status", "Status", 300.0)] { // l10n
            let c = NSTableColumn(identifier: .init(id)); c.title = L(UIText(key: title)); c.width = width; c.minWidth = id == "on" ? 34 : 60
            table.addTableColumn(c)
        }
        table.dataSource = self; table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.allowsEmptySelection = true
        let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder

        details.isEditable = false
        details.isSelectable = true
        details.font = .systemFont(ofSize: 12)
        details.textContainerInset = NSSize(width: 6, height: 6)
        details.isVerticallyResizable = true
        details.autoresizingMask = [.width]
        details.textContainer?.widthTracksTextView = true
        let detailScroll = NSScrollView(); detailScroll.documentView = details; detailScroll.hasVerticalScroller = true; detailScroll.borderType = .bezelBorder

        footer.textColor = .secondaryLabelColor
        footer.font = .systemFont(ofSize: 11)
        footer.lineBreakMode = .byTruncatingTail
        footer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        installB = UI.button(L("Install"), &handlers) { [weak self] _ in self?.installSelected() }
        updateB = UI.button(L("Update"), &handlers) { [weak self] _ in self?.updateSelected() }
        removeB = UI.button(L("Remove"), &handlers) { [weak self] _ in self?.removeSelected() }
        let fromFile = UI.button(L("Install from File…"), &handlers) { [weak self] _ in self?.chooseFile() }
        let folder = UI.button(L("Open Folder"), &handlers) { _ in MainWindowController.revealExtensionsFolder() }
        let close = UI.button(L("Close"), &handlers) { [weak self] _ in self?.window?.performClose(nil) }
        close.keyEquivalent = "\u{1b}"
        let spacer = NSView(); spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = UI.row([installB, updateB, removeB, fromFile, folder, spacer, close])

        for v in [tabs, filter, scroll, detailScroll, footer, buttons] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v) }
        NSLayoutConstraint.activate([
            tabs.topAnchor.constraint(equalTo: content.topAnchor, constant: 12), tabs.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            filter.centerYAnchor.constraint(equalTo: tabs.centerYAnchor),
            filter.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14), filter.widthAnchor.constraint(equalToConstant: 220),
            filter.leadingAnchor.constraint(greaterThanOrEqualTo: tabs.trailingAnchor, constant: 12),
            scroll.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
            detailScroll.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 8),
            detailScroll.leadingAnchor.constraint(equalTo: scroll.leadingAnchor), detailScroll.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            detailScroll.heightAnchor.constraint(equalToConstant: 120),
            footer.topAnchor.constraint(equalTo: detailScroll.bottomAnchor, constant: 6),
            footer.leadingAnchor.constraint(equalTo: scroll.leadingAnchor), footer.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            buttons.topAnchor.constraint(equalTo: footer.bottomAnchor, constant: 8),
            buttons.leadingAnchor.constraint(equalTo: scroll.leadingAnchor), buttons.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])
        select(tab: .installed)
    }

    // MARK: Rows

    func refresh() {
        let installed = host.store.packages()
        let bundled = Self.catalogue
        func newer(_ i: ExtensionPackage) -> ExtensionPackage? {
            bundled.first { $0.id == i.id && UpdateCheck.isNewer($0.manifest.version, than: i.manifest.version) }
        }
        switch tab {
        case .available: rows = bundled.filter { b in !installed.contains { $0.id == b.id } }.map { Row(package: $0, installed: nil, bundled: $0) }
        case .updates: rows = installed.compactMap { i in newer(i).map { Row(package: $0, installed: i, bundled: $0) } }
        case .installed: rows = installed.map { Row(package: $0, installed: $0, bundled: newer($0)) }
        }
        let updates = installed.filter { newer($0) != nil }.count
        tabs.setLabel(updates > 0 ? "Updates (\(updates))" : "Updates", forSegment: Tab.updates.rawValue)
        footer.stringValue = L("Catalogue: \(bundled.count) extension\(bundled.count == 1 ? "" : "s") that come with \(AppFolders.appName) \(AppLinks.version) · ")
            + "extensions folder: \(host.store.folder.path)"
        applyFilter()
    }

    func select(tab t: Tab) {
        tab = t
        tabs.selectedSegment = t.rawValue
        table.tableColumns.first { $0.identifier.rawValue == "on" }?.isHidden = t != .installed
        table.tableColumns.first { $0.identifier.rawValue == "status" }?.title = t == .available ? L("Description") : L("Status")
        refresh()
    }

    func applyFilter() {
        let f = filter.stringValue.lowercased()
        let previous = selectedRow.map { rows.indices.contains($0) ? rows[$0].package.id : "" }
        shown = rows.indices.filter { i in
            let m = rows[i].package.manifest
            return f.isEmpty || m.name.lowercased().contains(f) || m.description.lowercased().contains(f) || m.author.lowercased().contains(f)
        }
        table.reloadData()
        if let previous, let at = shown.firstIndex(where: { rows[$0].package.id == previous }) { table.selectRowIndexes([at], byExtendingSelection: false) }
        else if !shown.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
        updateDetails()
    }

    var selectedRow: Int? { table.selectedRow >= 0 && table.selectedRow < shown.count ? shown[table.selectedRow] : nil }
    var selected: Row? { selectedRow.map { rows[$0] } }

    func select(id: String) {
        if let at = shown.firstIndex(where: { rows[$0].package.id == id }) { table.selectRowIndexes([at], byExtendingSelection: false); updateDetails() }
    }

    @objc private func tabChanged(_ s: NSSegmentedControl) { select(tab: Tab(rawValue: s.selectedSegment) ?? .installed) }
    @objc private func filterChanged(_ s: Any?) { applyFilter() }
    func controlTextDidChange(_ obj: Notification) { applyFilter() }

    private func updateDetails() {
        let r = selected
        installB.isHidden = tab != .available
        updateB.isHidden = tab == .available
        removeB.isHidden = tab != .installed
        installB.isEnabled = r != nil
        updateB.isEnabled = r?.bundled != nil && r?.installed != nil
        removeB.isEnabled = r?.installed != nil
        guard let r else { details.string = rows.isEmpty ? emptyText : ""; return }
        let m = r.package.manifest
        var lines = ["\(m.name) \(m.version)" + (m.author.isEmpty ? "" : " — \(m.author)")]
        if !m.description.isEmpty { lines.append(m.description) }
        if let i = r.installed {
            lines.append("Status: \(host.state(of: i.id).label)")
            if let cmds = host.loaded[i.id]?.commands, !cmds.isEmpty {
                lines.append("Commands: " + cmds.map { $0.title + ($0.key.map { " (\($0.display))" } ?? "") }.joined(separator: ", "))
            }
            if let b = r.bundled, b.manifest.version != i.manifest.version { lines.append(L("Version \(b.manifest.version) comes with this \(AppFolders.appName).")) }
            lines.append("Folder: \(i.folder.path)")
        }
        if let min = m.minAppVersion, !min.isEmpty { lines.append(L("Needs \(AppFolders.appName) \(min) or later.")) }
        if let h = m.homepage, !h.isEmpty { lines.append("Home page: \(h)") }
        details.string = lines.joined(separator: "\n")
    }

    private var emptyText: String {
        switch tab {
        case .available: return L("Every extension that comes with \(AppFolders.appName) is installed.")
        case .updates: return L("Your extensions are up to date.")
        case .installed: return L("No extensions installed. Pick one on the Available tab, use Install from File…, or put an extension folder in the extensions folder.")
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tv: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        guard let col, row < shown.count else { return nil }
        let r = rows[shown[row]]
        let id = r.package.id
        switch col.identifier.rawValue {
        case "on":
            let state = host.state(of: id)
            let b = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggle(_:)))
            b.state = (state == .running) ? .on : .off
            b.isEnabled = r.installed?.problem == nil && !r.package.needsNewerApp(than: AppLinks.version) && !host.skipAll
            b.identifier = .init(id)
            b.setAccessibilityLabel(L("Switch \(r.package.manifest.name) on or off"))
            return b
        case "name": return PanelBase.cell(tv, "name", text: r.package.manifest.name)
        case "version":
            let v = r.installed.map { i in r.bundled.map { "\(i.manifest.version) → \($0.manifest.version)" } ?? i.manifest.version } ?? r.package.manifest.version
            return PanelBase.cell(tv, "version", text: tab == .installed && r.bundled == nil ? r.package.manifest.version : v)
        default:
            let text = r.installed.map { host.state(of: $0.id).label } ?? (r.package.manifest.description)
            return PanelBase.cell(tv, "status", text: text)
        }
    }

    func tableViewSelectionDidChange(_ n: Notification) { updateDetails() }

    @objc func toggle(_ b: NSButton) {
        guard let id = b.identifier?.rawValue else { return }
        host.setEnabled(id, b.state == .on)
        refresh()
        select(id: id)
    }

    // MARK: Actions

    func installSelected() {
        guard let r = selected else { return }
        install(from: r.package.folder)
    }

    func updateSelected() {
        guard let r = selected, let b = r.bundled else { return }
        install(from: b.folder)
    }

    func removeSelected() {
        guard let r = selected, let i = r.installed else { return }
        let c = MenuBuilder.controller
        guard c?.ask(L("Remove the extension “\(i.manifest.name)”?"), info: L("Its folder is moved to the Trash."), buttons: [L("Remove"), L("Cancel")]) == 0 else { return }
        do {
            if SelfTest.running { try host.store.remove(i) } else { try FileManager.default.trashItem(at: i.folder, resultingItemURL: nil) }
        } catch { c?.alert(L("The extension couldn't be removed."), info: error.localizedDescription); return }
        host.report(host.reload())
        refresh()
    }

    func chooseFile() {
        let p = NSOpenPanel()
        p.message = L("Choose an extension folder, a .js file or a .zip archive")
        p.canChooseDirectories = true
        p.canChooseFiles = true
        p.allowedContentTypes = [.folder, .javaScript, .zip]
        guard let w = window else { return }
        p.beginSheetModal(for: w) { [weak self] r in if r == .OK, let u = p.url { self?.install(from: u) } }
    }

    /// Installs and loads at once (row 140@5): nothing to relaunch.
    @discardableResult
    func install(from url: URL) -> ExtensionPackage? {
        MainWindowController.installExtension(from: url) { [weak self] p in
            self?.select(tab: .installed)
            self?.select(id: p.id)
        }
    }
}

extension MainWindowController {
    /// Installs and loads an extension, naming any problem; `then` gets the installed package.
    @discardableResult
    static func installExtension(from url: URL, then: ((ExtensionPackage) -> Void)? = nil) -> ExtensionPackage? {
        let host = ExtensionHost.shared
        do {
            let p = try host.store.install(from: url)
            // A fresh install starts on, even if an older copy had been switched off.
            host.settings.disabledExtensions = host.settings.disabledExtensions.filter { $0 != p.id }
            host.report(host.reload())
            DiagnosticLog.detail("extension", "installed \(p.manifest.name) \(p.manifest.version) from \(url.path)")
            then?(p)
            return p
        } catch {
            MenuBuilder.controller?.alert(L("“\(url.lastPathComponent)” couldn't be installed."), info: error.localizedDescription)
            return nil
        }
    }

    static func revealExtensionsFolder() {
        let dir = ExtensionHost.shared.store.folder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        SystemOpen.reveal([dir])
    }

    @objc func runExtensionCommand(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        ExtensionHost.shared.run(commandKey: key)
    }

    @objc func aboutExtension(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let p = ExtensionHost.shared.package(id) else { return }
        let m = p.manifest
        let info = [m.description, m.author.isEmpty ? nil : "By \(m.author)", m.homepage].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        alert("\(m.name) \(m.version)", info: info.isEmpty ? nil : info)
    }

    @objc func showExtensions(_ sender: Any?) { ExtensionsWindow.show() }
    @objc func openExtensionsFolder(_ sender: Any?) { Self.revealExtensionsFolder() }

    /// Settings › Import › Install Extension… (row 7@5).
    @objc func installExtensionFromFile(_ sender: Any?) {
        let p = NSOpenPanel()
        p.message = L("Choose an extension folder, a .js file or a .zip archive")
        p.canChooseDirectories = true
        p.canChooseFiles = true
        p.allowedContentTypes = [.folder, .javaScript, .zip]
        guard let w = window else { return }
        p.beginSheetModal(for: w) { r in if r == .OK, let u = p.url { Self.installExtension(from: u) } }
    }

    /// Help › Writing Extensions: the guide (Markdown text), opened as an untitled document with nothing to save.
    @objc func showExtensionGuide(_ sender: Any?) {
        guard let url = Resources.url("ExtensionsGuide.md"), let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        newDocument()
        editor.send(SCI_SETTEXT, 0, string: text)
        editor.send(SCI_EMPTYUNDOBUFFER)
        editor.send(SCI_SETSAVEPOINT)
        if let doc = current {
            let lang = app.catalog.detect(fileName: url.lastPathComponent, firstLine: "", fallback: nil)
            if lang.id != doc.language.id { setLanguage(lang, for: doc) }
            doc.differsFromSavePoint = false
            refreshChrome()
        }
        editor.send(SCI_GOTOPOS, 0)
    }
}
