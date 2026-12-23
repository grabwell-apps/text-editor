import AppKit
import ScintillaKit
import EditorCore

/// The user's shortcuts: menu commands (changed ones kept in keyBindings.json), editor commands (Scintilla's keys),
/// and the shortcuts saved with macros and Run commands.
enum Shortcuts {
    static var fileURL: URL { AppFolders.userData.appendingPathComponent("keyBindings.json") }
    static var file = KeyBindingFile.read(from: fileURL) ?? KeyBindingFile()

    struct MenuCommand {
        var id: String; var name: String; var category: String; var item: NSMenuItem
        /// The same path and top menu in English (for files written with Notepad++'s English names).
        var englishName: String = ""; var englishCategory: String = ""
    }

    /// Saved macros and Run commands have their own tabs; recent files and window lists change all the time.
    static let skipped: Set<String> = ["runSavedMacro:", "deleteSavedMacro:", "runSavedCommand:", "deleteSavedCommand:",
                                       "openRecent:", "selectDocumentFromMenu:"]
    /// Each command's shortcut before the user's changes.
    private(set) static var menuDefaults: [String: KeyBindingFile.OptionalBinding] = [:]

    // MARK: Menu commands

    static func binding(of item: NSMenuItem) -> KeyBinding? {
        let k = item.keyEquivalent
        guard !k.isEmpty else { return nil }
        var m = UInt(item.keyEquivalentModifierMask.intersection([.command, .option, .control, .shift]).rawValue)
        if k.count == 1, k != k.lowercased() { m |= KeyMods.shift; return KeyBinding(key: k.lowercased(), modifiers: m) }
        return KeyBinding(key: k, modifiers: m)
    }

    /// AppKit refuses a key equivalent another menu item already has, so the key is cleared before the modifiers
    /// change (two menu commands can't share a shortcut; the mapper moves it instead).
    static func set(_ item: NSMenuItem, _ k: KeyBinding?) {
        item.keyEquivalent = ""
        item.keyEquivalentModifierMask = NSEvent.ModifierFlags(rawValue: k?.modifiers ?? 0)
        item.keyEquivalent = k?.key ?? ""
    }

    static func objectName(_ o: Any?) -> String? {
        if let s = o as? String { return s }
        if let e = o as? TextEncoding { return e.displayName }
        return nil
    }

    /// Every command of `menu` (the menu bar by default), with ids that stay the same between launches.
    static func menuCommands(_ menu: NSMenu? = NSApp.mainMenu, fill: Bool = false) -> [MenuCommand] {
        guard let menu else { return [] }
        var out: [MenuCommand] = [], seen: [String: Int] = [:]
        func walk(_ m: NSMenu, category: String, path: [String], english: (String, [String])) {
            if fill, let d = m.delegate { d.menuNeedsUpdate?(m) }
            for it in m.items where !it.isSeparatorItem {
                if let sub = it.submenu { walk(sub, category: category, path: path + [it.title], english: (english.0, english.1 + [it.nameForMatching])); continue }
                guard let a = it.action, !skipped.contains(NSStringFromSelector(a)) else { continue }
                var id = MenuCommandID(selector: NSStringFromSelector(a), tag: it.tag, object: objectName(it.representedObject)).string
                seen[id, default: 0] += 1
                if seen[id]! > 1 { id += "~\(seen[id]!)" }
                out.append(MenuCommand(id: id, name: (path + [it.title]).joined(separator: " › "), category: category, item: it,
                                       englishName: (english.1 + [it.nameForMatching]).joined(separator: " › "), englishCategory: english.0))
            }
        }
        for top in menu.items { if let sub = top.submenu { walk(sub, category: top.title, path: [], english: (top.nameForMatching, [])) } }
        return out
    }

    static func menuDefault(_ id: String) -> KeyBinding? { menuDefaults[id]?.key }

    /// Notes the default shortcuts of new menu items and gives every item the user's shortcut. Run after the menu
    /// bar is built and whenever part of it is rebuilt.
    static func applyMenus(_ menu: NSMenu? = NSApp.mainMenu) {
        for c in menuCommands(menu) {
            if menuDefaults[c.id] == nil { menuDefaults[c.id] = .init(binding(of: c.item)) }
            if let o = file.menu[c.id] { set(c.item, o.key) } else if let d = menuDefaults[c.id], binding(of: c.item) != d.key { set(c.item, d.key) }
        }
    }

    /// Menus filled on demand (Window, Open Recent) take the user's shortcuts as they open.
    static func apply(toFilled menu: NSMenu) {
        for c in menuCommands(NSApp.mainMenu) where c.item.menu === menu {
            if menuDefaults[c.id] == nil { menuDefaults[c.id] = .init(binding(of: c.item)) }
            if let o = file.menu[c.id] { set(c.item, o.key) }
        }
    }

    static func setMenu(_ id: String, _ k: KeyBinding?) {
        if k == menuDefault(id) { file.menu[id] = nil } else { file.menu[id] = .init(k) }
        save(); applyMenus()
    }

    // MARK: Editor commands

    /// Scintilla's default keys for a command, less those a menu shortcut takes first.
    static func editorDefaults(_ c: EditorKeyCommand) -> [KeyBinding] {
        let taken = menuDefaults.values.compactMap(\.key)
        return c.defaults.filter { d in !taken.contains { $0.same(as: d) } }
    }

    static func editorKeys(_ c: EditorKeyCommand) -> [KeyBinding] { file.editor[c.name] ?? editorDefaults(c) }

    private static var everAssigned: Set<Int> = []

    /// Gives an editor view the user's editor-command keys (and removes the defaults menus take first).
    static func applyEditor(_ v: ScintillaView) {
        var clear = everAssigned
        for c in EditorKeyCommands.all { for k in c.defaults + (file.editor[c.name] ?? []) { if let d = k.scintillaDefinition { clear.insert(d) } } }
        for d in clear { v.send(SCI_CLEARCMDKEY, d) }
        for c in EditorKeyCommands.all {
            for k in editorKeys(c) {
                guard let d = k.scintillaDefinition else { continue }
                v.send(SCI_ASSIGNCMDKEY, d, c.message)
                everAssigned.insert(d)
            }
        }
    }

    static func applyEditors() {
        for w in MainWindowController.live.allObjects { for p in w.panes { applyEditor(p.editor) } }
    }

    static func setEditor(_ c: EditorKeyCommand, _ keys: [KeyBinding]?) {
        file.editor[c.name] = keys.flatMap { $0 == editorDefaults(c) ? nil : $0 }
        save(); applyEditors()
    }

    static func save() {
        if file == KeyBindingFile() { try? FileManager.default.removeItem(at: fileURL) }
        else { try? file.write(to: fileURL) }
    }

    /// Forgets every change (self-tests).
    static func resetAll() { file = KeyBindingFile(); save(); applyMenus(); applyEditors() }

    // MARK: Import (Notepad++ shortcuts.xml)

    struct ImportReport: Equatable { var menu = 0, macros = 0, commands = 0, editor = 0, skippedMenu = 0, skippedMacros: [String] = [], skippedKeys = 0 }

    /// Reads the user's shortcuts.xml: changed menu shortcuts, macros, Run commands and editor keys. Commands the app
    /// doesn't have are skipped and reported; macros and Run commands already present (same name) are kept as they are.
    static func importNpp(_ url: URL, users: UserCommands) -> ImportReport? {
        guard let d = try? Data(contentsOf: url), let x = NppShortcuts.parse(d) else { return nil }
        var r = ImportReport(skippedKeys: x.skippedKeys)
        let table = NppCommandTable.load()
        let known = Set(menuCommands(NSApp.mainMenu, fill: true).map(\.id))
        for (n, key) in x.internalCommands {
            guard let id = table[n]?.string, known.contains(id) else { r.skippedMenu += 1; continue }
            file.menu[id] = key == menuDefault(id) ? nil : .init(key); r.menu += 1
        }
        var macros = users.macros
        for m in x.macros where !macros.contains(where: { $0.name == m.name }) {
            guard let steps = NppShortcuts.steps(of: m, table: table) else { r.skippedMacros.append(m.name); continue }
            macros.append(Macro(name: m.name, key: m.key, steps: steps)); r.macros += 1
        }
        var commands = users.runCommands
        for c in x.runCommands where !commands.contains(where: { $0.name == c.name }) {
            commands.append(RunCommand(name: c.name, key: c.key, command: c.command)); r.commands += 1
        }
        for (message, keys) in x.editorKeys {
            guard let c = EditorKeyCommands.command(message: message) else { continue }
            file.editor[c.name] = keys; r.editor += 1
        }
        if r.macros > 0 { users.macros = macros }
        if r.commands > 0 { users.runCommands = commands }
        save()
        for w in MainWindowController.live.allObjects { w.macros.rebuildMenus(); break }
        applyMenus(); applyEditors()
        return r
    }
}

// MARK: - Shortcut Mapper window

final class ShortcutMapper: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSMenuDelegate {
    static let shared = ShortcutMapper()

    enum Tab: Int, CaseIterable {
        case menu, macros, run, plugins, editor
        var title: String { ["Main menu", "Macros", "Run commands", "Plugin commands", "Scintilla commands"][rawValue] } // l10n
    }
    enum Ref: Equatable { case menu(String), macro(Int), run(Int), editor(Int) }
    struct Row: Equatable { var name: String; var keys: [KeyBinding]; var category: String; var ref: Ref }

    private(set) var tab: Tab = .menu
    private(set) var rows: [Row] = []
    private(set) var shown: [Int] = []
    private var all: [Tab: [Row]] = [:]
    private var entries: [KeyConflicts.Entry] = []
    private var handlers: [UI.Handler] = []
    let tabs = NSSegmentedControl()
    let filter = NSSearchField()
    let table = NSTableView()
    let message = NSTextField(wrappingLabelWithString: "")
    private var modifyB = NSButton(), clearB = NSButton(), deleteB = NSButton()
    weak var main: MainWindowController?
    /// Snapshots keep a sheet alive while drawing it.
    static var keep: AnyObject?

    var users: UserCommands { UserCommands(defaults: AppState.shared.settings.defaults) }

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 520), styleMask: [.titled, .closable, .resizable],
                         backing: .buffered, defer: true)
        w.title = L("Shortcut mapper")
        w.contentMinSize = NSSize(width: 560, height: 380)
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        guard let content = window?.contentView else { return }
        tabs.segmentCount = Tab.allCases.count
        for t in Tab.allCases { tabs.setLabel(L(UIText(key: t.title)), forSegment: t.rawValue) }
        tabs.selectedSegment = 0
        tabs.target = self; tabs.action = #selector(tabChanged(_:))
        filter.placeholderString = L("Filter")
        filter.delegate = self
        filter.sendsSearchStringImmediately = true
        filter.target = self; filter.action = #selector(filterChanged(_:))

        for (id, title, width) in [("name", "Name", 330.0), ("key", "Shortcut", 150.0), ("cat", "Category", 160.0)] { // l10n
            let c = NSTableColumn(identifier: .init(id)); c.title = L(UIText(key: title)); c.width = width; c.minWidth = 80
            table.addTableColumn(c)
        }
        table.dataSource = self; table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.doubleAction = #selector(modify(_:)); table.target = self
        table.allowsEmptySelection = true
        let menu = NSMenu(); menu.delegate = self; table.menu = menu
        let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder

        message.textColor = .secondaryLabelColor
        message.font = .systemFont(ofSize: 12)
        message.isSelectable = true
        modifyB = UI.button(L("Modify"), &handlers) { [weak self] _ in self?.modify(nil) }
        clearB = UI.button(L("Clear"), &handlers) { [weak self] _ in self?.clearSelected() }
        deleteB = UI.button(L("Delete"), &handlers) { [weak self] _ in self?.deleteSelected() }
        let close = UI.button(L("Close"), &handlers) { [weak self] _ in self?.window?.performClose(nil) }
        close.keyEquivalent = "\u{1b}"
        let spacer = NSView(); spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = UI.row([modifyB, clearB, deleteB, spacer, close])

        for v in [tabs, filter, scroll, message, buttons] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v) }
        NSLayoutConstraint.activate([
            tabs.topAnchor.constraint(equalTo: content.topAnchor, constant: 12), tabs.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            tabs.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 12),
            filter.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 10),
            filter.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14), filter.widthAnchor.constraint(equalToConstant: 260),
            scroll.topAnchor.constraint(equalTo: filter.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            message.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 8),
            message.leadingAnchor.constraint(equalTo: scroll.leadingAnchor), message.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            message.heightAnchor.constraint(equalToConstant: 34),
            buttons.topAnchor.constraint(equalTo: message.bottomAnchor, constant: 8),
            buttons.leadingAnchor.constraint(equalTo: scroll.leadingAnchor), buttons.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])
    }

    // MARK: Showing

    func show(tab t: Tab = .menu, for main: MainWindowController?) {
        self.main = main
        reload()
        select(tab: t)
        if window?.isVisible != true { window?.center() }
        showWindow(nil)
    }

    func select(tab t: Tab) {
        tab = t
        tabs.selectedSegment = t.rawValue
        table.tableColumns.first { $0.identifier.rawValue == "cat" }?.isHidden = !(t == .menu || t == .plugins)
        table.tableColumns.first { $0.identifier.rawValue == "cat" }?.title = t == .plugins ? L("Plugin") : L("Category")
        rows = all[t] ?? []
        applyFilter()
    }

    /// Rebuilds every tab's rows and the conflict list.
    func reload() {
        if NSApp.mainMenu != nil { Shortcuts.applyMenus() }
        let commands = Shortcuts.menuCommands(NSApp.mainMenu, fill: true)
            .filter { !($0.englishCategory == AppFolders.appName && $0.englishName.hasPrefix("Services")) }
        // Extension commands have the Plugin commands tab (shortcuts stored like menu commands).
        let extensionActions: Set<String> = ["runExtensionCommand:", "aboutExtension:"]
        let isExtension = { (c: Shortcuts.MenuCommand) in c.item.action.map { extensionActions.contains(NSStringFromSelector($0)) } == true }
        func row(_ c: Shortcuts.MenuCommand) -> Row {
            Row(name: c.name, keys: Shortcuts.binding(of: c.item).map { [$0] } ?? [], category: c.category, ref: .menu(c.id))
        }
        let menuRows = commands.filter { !isExtension($0) }.map(row)
        all[.plugins] = commands.filter(isExtension).map { c in
            let parts = c.name.components(separatedBy: " › ")
            var r = row(c)
            r.name = parts.dropFirst().joined(separator: " › "); r.category = parts.first ?? ""
            return r
        }
        all[.menu] = menuRows
        all[.macros] = users.macros.enumerated().map { Row(name: $1.name, keys: $1.key.map { [$0] } ?? [], category: $1.folder ?? "", ref: .macro($0)) }
        all[.run] = users.runCommands.enumerated().map { Row(name: $1.name, keys: $1.key.map { [$0] } ?? [], category: $1.folder ?? "", ref: .run($0)) }
        all[.editor] = EditorKeyCommands.all.enumerated().map { Row(name: $1.name, keys: Shortcuts.editorKeys($1), category: "", ref: .editor($0)) }
        entries = []
        for t in Tab.allCases {
            for (i, r) in (all[t] ?? []).enumerated() { for k in r.keys { entries.append(.init(group: t.title, row: i, name: r.name, key: k)) } }
        }
        rows = all[tab] ?? []
        shown = shown.filter { rows.indices.contains($0) }
    }

    func applyFilter() {
        let f = filter.stringValue.lowercased()
        shown = rows.indices.filter { f.isEmpty || rows[$0].name.lowercased().contains(f) || rows[$0].keys.contains { $0.display.lowercased().contains(f) }
            || rows[$0].category.lowercased().contains(f) }
        table.reloadData()
        updateButtons()
    }

    @objc private func tabChanged(_ s: NSSegmentedControl) { select(tab: Tab(rawValue: s.selectedSegment) ?? .menu) }
    @objc private func filterChanged(_ s: Any?) { applyFilter() }
    func controlTextDidChange(_ obj: Notification) { applyFilter() }

    /// Other commands using one of a row's shortcuts.
    func conflicts(row i: Int, in t: Tab? = nil) -> [KeyConflicts.Entry] {
        let t = t ?? tab
        guard let list = all[t], list.indices.contains(i) else { return [] }
        let r = list[i]
        return r.keys.flatMap { KeyConflicts.clashes($0, among: entries, except: (t.title, i)) }
    }
    func conflicts(for key: KeyBinding, except: (Tab, Int)?) -> [KeyConflicts.Entry] {
        KeyConflicts.clashes(key, among: entries, except: except.map { ($0.0.title, $0.1) })
    }

    var selectedRow: Int? { table.selectedRow >= 0 && table.selectedRow < shown.count ? shown[table.selectedRow] : nil }

    func select(row i: Int) {
        if let at = shown.firstIndex(of: i) { table.selectRowIndexes([at], byExtendingSelection: false); table.scrollRowToVisible(at) }
    }

    private func updateButtons() {
        let r = selectedRow
        modifyB.isEnabled = r != nil
        clearB.isEnabled = r.map { !rows[$0].keys.isEmpty } ?? false
        deleteB.isEnabled = r != nil && (tab == .macros || tab == .run)
        if tab == .plugins && rows.isEmpty {
            message.textColor = .secondaryLabelColor
            message.stringValue = L("No extension commands. Extensions › Manage Extensions… installs extensions; the features that came as plugins in Notepad++ are on the Main menu tab.")
        } else if let r {
            let c = conflicts(row: r)
            message.textColor = c.isEmpty ? .secondaryLabelColor : .systemRed
            message.stringValue = c.isEmpty ? L("No shortcut conflicts for this item.")
                : "Conflicts with: " + c.map { "\($0.group) | \($0.name) (\($0.key.display))" }.joined(separator: "; ")
        } else {
            message.textColor = .secondaryLabelColor
            message.stringValue = L("Double-click an item to change its shortcut. Items in red share a shortcut with another item.")
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        guard let col else { return nil }
        let r = rows[shown[row]]
        let text: String
        switch col.identifier.rawValue {
        case "name": text = r.name
        case "key": text = r.keys.map(\.display).joined(separator: ", ")
        default: text = r.category
        }
        let cell = PanelBase.cell(tableView, col.identifier.rawValue, text: text)
        cell.textField?.textColor = conflicts(row: shown[row]).isEmpty ? .labelColor : .systemRed
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let clicked = table.clickedRow
        guard clicked >= 0 else { return }
        table.selectRowIndexes([clicked], byExtendingSelection: false)
        menu.addItem(withTitle: L("Modify"), action: #selector(modify(_:)), keyEquivalent: "").target = self
        if tab == .macros || tab == .run { menu.addItem(withTitle: L("Delete"), action: #selector(deleteAction(_:)), keyEquivalent: "").target = self }
        menu.addItem(withTitle: L("Clear"), action: #selector(clearAction(_:)), keyEquivalent: "").target = self
    }

    // MARK: Changes

    @objc func modify(_ s: Any?) {
        guard let i = selectedRow, let w = window else { return }
        let r = rows[i]
        let sheet = ShortcutSheet(name: r.name, keys: r.keys, nameEditable: tab == .macros || tab == .run, multiple: tab == .editor,
                                  defaults: defaults(of: r)) { [weak self] key in
            self.flatMap { me in me.conflicts(for: key, except: (me.tab, i)) } ?? []
        }
        sheet.begin(on: w) { [weak self] name, keys in self?.change(row: i, name: name, keys: keys) }
    }

    private func defaults(of r: Row) -> [KeyBinding]? {
        switch r.ref {
        case let .menu(id): return Shortcuts.menuDefault(id).map { [$0] } ?? []
        case let .editor(n): return Shortcuts.editorDefaults(EditorKeyCommands.all[n])
        default: return nil
        }
    }

    /// Gives row `i` of the current tab a new name (macros, Run commands) and shortcuts. A menu shortcut another menu
    /// item, macro or Run command has moves to this one: a Mac menu bar can't give one key to two items.
    func change(row i: Int, name: String? = nil, keys: [KeyBinding]) {
        // Editor keys move between editor commands too (the editor gives a key to one command).
        for k in keys {
            for e in conflicts(for: k, except: (tab, i)) {
                guard let t = Tab.allCases.first(where: { $0.title == e.group }), (t == .editor) == (tab == .editor), let r = all[t]?[e.row] else { continue }
                take(k, from: r)
            }
        }
        switch rows[i].ref {
        case let .menu(id): Shortcuts.setMenu(id, keys.first)
        case let .editor(n): Shortcuts.setEditor(EditorKeyCommands.all[n], keys)
        case let .macro(n):
            var list = users.macros
            guard list.indices.contains(n) else { return }
            list[n].key = keys.first
            if let name, !name.isEmpty { list[n].name = name }
            users.macros = list
            rebuildUserMenus()
        case let .run(n):
            var list = users.runCommands
            guard list.indices.contains(n) else { return }
            list[n].key = keys.first
            if let name, !name.isEmpty { list[n].name = name }
            users.runCommands = list
            rebuildUserMenus()
        }
        let keep = filter.stringValue
        reload(); filter.stringValue = keep; select(tab: tab); select(row: i)
    }

    private func take(_ k: KeyBinding, from r: Row) {
        switch r.ref {
        case let .menu(id): Shortcuts.setMenu(id, nil)
        case let .macro(n): var l = users.macros; if l.indices.contains(n), l[n].key?.same(as: k) == true { l[n].key = nil; users.macros = l }
        case let .run(n): var l = users.runCommands; if l.indices.contains(n), l[n].key?.same(as: k) == true { l[n].key = nil; users.runCommands = l }
        case let .editor(n):
            let c = EditorKeyCommands.all[n]
            Shortcuts.setEditor(c, Shortcuts.editorKeys(c).filter { !$0.same(as: k) })
        }
    }

    private func rebuildUserMenus() {
        (main ?? MainWindowController.live.allObjects.first)?.macros.rebuildMenus()
    }

    @objc private func clearAction(_ s: Any?) { clearSelected() }
    @objc private func deleteAction(_ s: Any?) { deleteSelected() }

    func clearSelected() { if let i = selectedRow { change(row: i, keys: []) } }

    func deleteSelected(confirm: Bool = true) {
        guard let i = selectedRow, tab == .macros || tab == .run else { return }
        if confirm {
            let a = NSAlert(); a.messageText = L("Are you sure you want to delete this shortcut?")
            a.addButton(withTitle: L("OK")); a.addButton(withTitle: L("Cancel"))
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        if tab == .macros { var l = users.macros; if l.indices.contains(i) { l.remove(at: i); users.macros = l } }
        else { var l = users.runCommands; if l.indices.contains(i) { l.remove(at: i); users.runCommands = l } }
        rebuildUserMenus()
        reload(); select(tab: tab)
    }
}

// MARK: - Shortcut sheet

/// Records a key combination by pressing it.
final class KeyRecorder: NSView {
    var key: KeyBinding? { didSet { needsDisplay = true; onChange?() } }
    var onChange: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 180, height: 26) }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self) }

    static func binding(from e: NSEvent) -> KeyBinding? {
        guard var k = e.charactersIgnoringModifiers, !k.isEmpty else { return nil }
        if let u = k.unicodeScalars.first {
            switch u.value { case 0x7F: k = SpecialKey.backspace; case 0x3: k = SpecialKey.returnKey; case 0x19: k = SpecialKey.tab; default: break }
        }
        let m = UInt(e.modifierFlags.intersection([.command, .option, .control, .shift]).rawValue)
        return KeyBinding(key: k.lowercased(), modifiers: m)
    }

    override func keyDown(with event: NSEvent) { if let b = Self.binding(from: event) { key = b } }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown else { return false }
        keyDown(with: event); return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
        NSColor.textBackgroundColor.setFill(); path.fill()
        (window?.firstResponder === self ? NSColor.keyboardFocusIndicatorColor : NSColor.separatorColor).setStroke()
        path.lineWidth = window?.firstResponder === self ? 2 : 1; path.stroke()
        let text = key?.display ?? (window?.firstResponder === self ? L("Type a shortcut") : L("None"))
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13),
                                                    .foregroundColor: key == nil ? NSColor.secondaryLabelColor : NSColor.labelColor]
        let s = NSAttributedString(string: text, attributes: attrs)
        s.draw(at: NSPoint(x: r.midX - s.size().width / 2, y: r.midY - s.size().height / 2))
    }
}

/// The sheet that changes one item: its name (macros and Run commands), and its shortcut, or for editor commands
/// a list of shortcuts.
final class ShortcutSheet: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let panel: NSPanel
    let nameField = NSTextField()
    let recorder = KeyRecorder()
    let status = NSTextField(wrappingLabelWithString: "")
    let list = NSTableView()
    private(set) var keys: [KeyBinding]
    private var handlers: [UI.Handler] = []
    private var okB = NSButton()
    private let multiple: Bool
    private let conflicts: (KeyBinding) -> [KeyConflicts.Entry]
    private var done: ((String, [KeyBinding]) -> Void)?

    init(name: String, keys: [KeyBinding], nameEditable: Bool, multiple: Bool, defaults: [KeyBinding]?,
         conflicts: @escaping (KeyBinding) -> [KeyConflicts.Entry]) {
        self.keys = keys; self.multiple = multiple; self.conflicts = conflicts
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: multiple ? 330 : 190), styleMask: [.titled], backing: .buffered, defer: true)
        super.init()
        nameField.stringValue = name
        nameField.isEditable = nameEditable
        nameField.isBordered = nameEditable
        nameField.drawsBackground = nameEditable
        status.font = .systemFont(ofSize: 12)
        if !multiple { recorder.key = keys.first }
        recorder.onChange = { [weak self] in self?.validate() }

        var rows: [NSView] = [UI.row([UI.label(L("Name:")), nameField])]
        nameField.widthAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        if multiple {
            let c = NSTableColumn(identifier: .init("k")); c.title = L("Shortcuts"); list.addTableColumn(c)
            list.headerView = nil; list.dataSource = self; list.delegate = self
            let scroll = NSScrollView(); scroll.documentView = list; scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder
            scroll.heightAnchor.constraint(equalToConstant: 110).isActive = true
            scroll.widthAnchor.constraint(equalToConstant: 380).isActive = true
            let add = UI.button(L("Add"), &handlers) { [weak self] _ in self?.addKey() }
            let remove = UI.button(L("Remove"), &handlers) { [weak self] _ in self?.removeKey() }
            rows += [scroll, UI.row([recorder, add, remove])]
        } else {
            let none = UI.button(L("None"), &handlers) { [weak self] _ in self?.recorder.key = nil }
            rows.append(UI.row([UI.label(L("Shortcut:")), recorder, none]))
        }
        rows.append(status)
        status.widthAnchor.constraint(equalToConstant: 380).isActive = true
        var bottom: [NSView] = []
        if let defaults {
            bottom.append(UI.button(L("Default"), &handlers) { [weak self] _ in
                guard let self else { return }
                if self.multiple { self.keys = defaults; self.list.reloadData() } else { self.recorder.key = defaults.first }
                self.validate()
            })
        }
        let spacer = NSView(); spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let cancel = UI.button(L("Cancel"), &handlers) { [weak self] _ in self?.end(ok: false) }
        cancel.keyEquivalent = "\u{1b}"
        okB = UI.button(L("OK"), &handlers) { [weak self] _ in self?.end(ok: true) }
        bottom += [spacer, cancel, okB]
        let bar = UI.row(bottom)
        rows.append(bar)
        let col = UI.column(rows, spacing: 10)
        col.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView!.addSubview(col)
        NSLayoutConstraint.activate([
            col.topAnchor.constraint(equalTo: panel.contentView!.topAnchor, constant: 16),
            col.leadingAnchor.constraint(equalTo: panel.contentView!.leadingAnchor, constant: 18),
            col.trailingAnchor.constraint(equalTo: panel.contentView!.trailingAnchor, constant: -18),
            col.bottomAnchor.constraint(equalTo: panel.contentView!.bottomAnchor, constant: -14),
            bar.widthAnchor.constraint(equalTo: col.widthAnchor),
        ])
        panel.initialFirstResponder = recorder
        validate()
    }

    func begin(on window: NSWindow, done: @escaping (String, [KeyBinding]) -> Void) {
        self.done = done
        ShortcutSheet.open = self
        window.beginSheet(panel) { _ in ShortcutSheet.open = nil }
        panel.makeFirstResponder(recorder)
    }
    /// Keeps the sheet alive while it is shown.
    private static var open: ShortcutSheet?

    /// The shortcuts the sheet would save.
    var result: [KeyBinding] { multiple ? keys : (recorder.key.map { [$0] } ?? []) }

    func addKey() {
        guard let k = recorder.key, k.problem == nil, !keys.contains(where: { $0.same(as: k) }) else { return }
        keys.append(k); list.reloadData(); recorder.key = nil; validate()
    }
    func removeKey() {
        guard list.selectedRow >= 0, list.selectedRow < keys.count else { return }
        keys.remove(at: list.selectedRow); list.reloadData(); validate()
    }

    /// Shows why the shortcut can't be used, or the items it clashes with.
    func validate() {
        let candidate = recorder.key
        var text = "", color = NSColor.secondaryLabelColor, ok = !nameField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty
        if let k = candidate, let p = k.problem { text = p; color = .systemRed; if !multiple { ok = false } }
        else {
            let clashes = (multiple ? keys + (candidate.map { [$0] } ?? []) : result).flatMap(conflicts)
            if !clashes.isEmpty {
                let editorGroup = ShortcutMapper.Tab.editor.title
                let moved = clashes.filter { ($0.group == editorGroup) == multiple }, other = clashes.filter { ($0.group == editorGroup) != multiple }
                func list(_ l: [KeyConflicts.Entry]) -> String { l.map { "\($0.group) | \($0.name) (\($0.key.display))" }.joined(separator: "; ") }
                text = L("CONFLICT FOUND!")
                if !moved.isEmpty { text += " OK moves the shortcut from: " + list(moved) + "." }
                if !other.isEmpty { text += (multiple ? " A menu shortcut comes first: " : " The editor command loses it while the menu has it: ") + list(other) + "." }
                color = .systemRed
            } else if candidate == nil && !multiple { text = L("No shortcut: the item can still be chosen from its menu.") }
        }
        status.stringValue = text; status.textColor = color
        okB.isEnabled = ok
    }

    private func end(ok: Bool) {
        if ok { done?(nameField.stringValue.trimmingCharacters(in: .whitespaces), result) }
        panel.sheetParent?.endSheet(panel)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { keys.count }
    func tableView(_ tableView: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        PanelBase.cell(tableView, "k", text: keys[row].display)
    }
}

// MARK: - Menu actions

extension MainWindowController {
    @objc func showShortcutMapper(_ s: Any?) { ShortcutMapper.shared.show(tab: .menu, for: self) }
    @objc func showShortcutMapperMacros(_ s: Any?) { ShortcutMapper.shared.show(tab: .macros, for: self) }
    @objc func showShortcutMapperRun(_ s: Any?) { ShortcutMapper.shared.show(tab: .run, for: self) }

    @objc func importShortcuts(_ s: Any?) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.xml]
        p.message = L("Choose a Notepad++ shortcuts.xml file")
        guard p.runModal() == .OK, let url = p.url else { return }
        guard let r = Shortcuts.importNpp(url, users: macros.users) else { alert(L("Failed to import the shortcuts."), info: L("The file isn't a shortcuts file.")); return }
        var lines = ["Menu shortcuts: \(r.menu)", "Macros: \(r.macros)", "Run commands: \(r.commands)", "Editor commands: \(r.editor)"]
        if r.skippedMenu > 0 { lines.append(L("Skipped \(r.skippedMenu) menu command(s) \(AppFolders.appName) doesn't have.")) }
        if !r.skippedMacros.isEmpty { lines.append("Skipped macros with steps \(AppFolders.appName) can't play: " + r.skippedMacros.joined(separator: ", ")) }
        if r.skippedKeys > 0 { lines.append(L("Skipped \(r.skippedKeys) key(s) a Mac keyboard doesn't have.")) }
        alert(L("The shortcuts were imported."), info: lines.joined(separator: "\n"))
        ShortcutMapper.shared.reload()
    }
}
