import AppKit
import EditorCore

/// The user's context-menu files (rows 83–87@5): read when a menu opens, so a saved change applies at once.
enum ContextMenus {
    static func url(_ k: ContextMenuFile.Kind) -> URL { AppFolders.userData.appendingPathComponent(ContextMenuFile.fileName(k)) }

    static let nppTable = NppCommandTable.load()

    private static var cache: [ContextMenuFile.Kind: (date: Date, file: ContextMenuFile?)] = [:]

    /// The user's file, or nil when there is none (or it can't be read): the built-in menu is used then.
    static func load(_ k: ContextMenuFile.Kind) -> ContextMenuFile? {
        let u = url(k)
        guard let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
            cache[k] = nil; return nil
        }
        if let c = cache[k], c.date == date { return c.file }
        let f = (try? Data(contentsOf: u)).flatMap(ContextMenuFile.parse).flatMap { $0.kind == k ? $0 : nil }
        cache[k] = (date, f)
        return f
    }

    // MARK: Defaults

    /// The editor menu out of the box (row 86): Notepad++'s default layout with our own commands.
    static var defaultEditor: ContextMenuFile {
        typealias E = ContextMenuFile.Entry
        func c(_ sel: String, _ tag: Int = 0, as name: String? = nil, folder: String? = nil) -> E {
            E(command: MenuCommandID(selector: sel, tag: tag).string, nameAs: name, folder: folder)
        }
        var e: [E] = [c("cutAction:"), c("copyAction:"), c("copyStyled:", 2), c("pasteAction:"), c("deleteAction:"),
                      c("selectAllAction:"), c("beginEndSelect:"), c("beginEndSelectColumn:"), .separator]
        e += (1...5).map { c("styleAllOccurrences:", $0, folder: "Style All Occurrences of Token") } // l10n
        e += (1...5).map { c("styleOneToken:", $0, folder: "Style One Token") } // l10n
        e += (1...6).map { c("clearStyle:", $0, folder: "Clear Style") } // l10n
        e += [c("mimeTool:", 0, folder: "MIME Tools"), c("mimeTool:", 4, folder: "MIME Tools"), .separator,
              c("convertCase:", CaseConversion.upper.rawValue), c("convertCase:", CaseConversion.lower.rawValue), .separator,
              c("openSelectedFile:"), c("searchOnInternet:"), .separator,
              c("toggleLineComment:"), c("blockComment:"), c("blockUncomment:"), .separator, c("hideLinesAction:")]
        return ContextMenuFile(kind: .editor, entries: e)
    }

    /// A file that reproduces a built menu (the tab menu: there is no tab file until the user makes one).
    static func file(from menu: NSMenu, kind: ContextMenuFile.Kind) -> ContextMenuFile {
        var out: [ContextMenuFile.Entry] = []
        func add(_ it: NSMenuItem, folder: String?) {
            if it.isSeparatorItem { if folder == nil { out.append(.separator) }; return }
            guard let a = it.action else { return }
            out.append(.init(command: MenuCommandID(selector: NSStringFromSelector(a), tag: it.tag).string, nameAs: it.title, folder: folder))
        }
        for it in menu.items {
            if let sub = it.submenu { sub.items.forEach { add($0, folder: it.title) } } else { add(it, folder: nil) }
        }
        return ContextMenuFile(kind: kind, entries: out)
    }

    // MARK: Building

    /// Notepad++ plugins whose commands are built into the app.
    static let pluginAliases: [String: String] = ["nppexport/copy all formats to clipboard": "copyStyled:#2",
                                                  "nppexport/copy rtf to clipboard": "copyStyled:#0",
                                                  "nppexport/copy html to clipboard": "copyStyled:#1"]
    /// Notepad++'s top-level menu names that differ from the app's.
    static let menuAliases = ["?": "Help", "plugins": "Tools"]

    /// The menu item an entry stands for: a template to copy, or nil when nothing matches (left out silently).
    /// `local` is the built-in version of the same menu (the tab menu for the clicked tab): a command it holds is
    /// taken from it, so it acts on that tab.
    static func resolve(_ e: ContextMenuFile.Entry, commands: [Shortcuts.MenuCommand], table: [Int: MenuCommandID],
                        local: NSMenu? = nil) -> NSMenuItem? {
        var found: NSMenuItem?
        var id = e.command ?? e.id.flatMap { table[$0]?.string }
        if id == nil, let p = e.plugin, let pi = e.pluginItem { id = pluginAliases[ContextMenuFile.normalKey(p, pi)] }
        if let id, let mid = MenuCommandID(id) {
            found = localItems(local).first { matches($0, mid) } ?? commands.first { $0.id == id }?.item
                ?? commands.first { MenuCommandID($0.id).map { matches(mid, $0) } == true }?.item
            if found == nil, e.command != nil {
                // An app command not on the menu bar (or a menu not built yet): call it by name.
                let it = NSMenuItem(title: e.nameAs ?? mid.selector, action: Selector(mid.selector), keyEquivalent: "")
                it.tag = mid.tag
                found = it
            }
        }
        if found == nil, let m = e.menu, let name = e.item {
            let top = menuAliases[m.lowercased()] ?? m
            found = commands.first { ContextMenuFile.sameName($0.englishCategory, top) && ContextMenuFile.sameName($0.item.nameForMatching, name) }?.item
        }
        if found == nil, let p = e.plugin, let name = e.pluginItem {
            found = commands.first { c in
                c.englishName.components(separatedBy: " › ").dropLast().contains { ContextMenuFile.sameName($0, p) } && ContextMenuFile.sameName(c.item.nameForMatching, name)
            }?.item
        }
        guard let t = found, t.submenu == nil else { return nil }
        if let local, !localItems(local).contains(where: { $0 === t }),
           let same = localItems(local).first(where: { $0.action == t.action && $0.tag == t.tag } ) ?? localItems(local).first(where: { $0.title == t.title }) {
            return same
        }
        return t
    }

    private static func localItems(_ m: NSMenu?) -> [NSMenuItem] {
        guard let m else { return [] }
        return m.items.flatMap { $0.submenu?.items ?? [$0] }.filter { !$0.isSeparatorItem && $0.action != nil }
    }
    private static func matches(_ it: NSMenuItem, _ id: MenuCommandID) -> Bool {
        it.action.map(NSStringFromSelector) == id.selector && it.tag == id.tag
    }
    private static func matches(_ a: MenuCommandID, _ b: MenuCommandID) -> Bool { a.selector == b.selector && a.tag == b.tag }

    /// Fills `menu` from the file. Returns how many entries were left out.
    @discardableResult
    static func build(_ f: ContextMenuFile, into menu: NSMenu, commands: [Shortcuts.MenuCommand], table: [Int: MenuCommandID],
                      local: NSMenu? = nil, target: AnyObject? = nil) -> Int {
        var skipped = 0
        func copy(_ e: ContextMenuFile.Entry) -> NSMenuItem? {
            guard let t = resolve(e, commands: commands, table: table, local: local) else { skipped += 1; return nil }
            let it = NSMenuItem(title: e.nameAs ?? t.title, action: t.action, keyEquivalent: t.keyEquivalent)
            it.keyEquivalentModifierMask = t.keyEquivalentModifierMask
            it.tag = t.tag
            it.representedObject = t.representedObject
            it.target = t.target ?? (t.action.map { target?.responds(to: $0) == true } == true ? target : nil)
            return it
        }
        func addSeparator(_ m: NSMenu) {
            if let last = m.items.last, !last.isSeparatorItem { m.addItem(.separator()) }
        }
        for g in f.groups {
            if let folder = g.folder {
                let sub = NSMenu(title: L(UIText(key: folder)))
                g.entries.compactMap(copy).forEach(sub.addItem)
                if !sub.items.isEmpty { menu.addItem(withTitle: L(UIText(key: folder)), action: nil, keyEquivalent: "").submenu = sub }
            } else {
                for e in g.entries {
                    if e.isSeparator { addSeparator(menu) } else if let it = copy(e) { menu.addItem(it) }
                }
            }
        }
        while menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
        return skipped
    }

    /// A Notepad++ file in the app's terms: every entry that resolves becomes a `Command` entry (keeping its name and
    /// folder); the rest are listed. `local` resolves tab-only commands.
    static func convert(_ f: ContextMenuFile, commands: [Shortcuts.MenuCommand], table: [Int: MenuCommandID],
                        local: NSMenu? = nil) -> (file: ContextMenuFile, skipped: [String]) {
        var out: [ContextMenuFile.Entry] = [], skipped: [String] = []
        for e in f.entries {
            if e.isSeparator { out.append(.separator); continue }
            guard let t = resolve(e, commands: commands, table: table, local: local), let a = t.action else {
                skipped.append(e.nameAs ?? e.item ?? e.pluginItem ?? e.id.map { "#\($0)" } ?? "?"); continue
            }
            out.append(.init(command: MenuCommandID(selector: NSStringFromSelector(a), tag: t.tag).string, nameAs: e.nameAs, folder: e.folder))
        }
        return (ContextMenuFile(kind: f.kind, entries: out), skipped)
    }
}

extension ContextMenuFile {
    static func normalKey(_ a: String, _ b: String) -> String { normal(a) + "/" + normal(b) }
}

// MARK: - Settings menu

extension MainWindowController {
    /// Settings › Edit Popup ContextMenu: opens the user's file (made from the built-in menu the first time).
    /// Unlike Notepad++, a saved change applies the next time the menu opens; no restart.
    @objc func editContextMenu(_ s: Any?) { openContextMenuFile(.editor) }
    @objc func editTabContextMenu(_ s: Any?) { openContextMenuFile(.tab) }

    func openContextMenuFile(_ k: ContextMenuFile.Kind) {
        let u = ContextMenus.url(k)
        if !FileManager.default.fileExists(atPath: u.path) {
            let f: ContextMenuFile
            if k == .editor { f = ContextMenus.defaultEditor }
            else if let d = current, let i = pane.index(of: d) { f = ContextMenus.file(from: MenuBuilder.tabMenu(for: i, document: d), kind: .tab) }
            else { return }
            try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? f.xml().write(to: u, atomically: true, encoding: .utf8)
        }
        open([u])
    }

    /// Settings › Import › Import Context Menu: a Notepad++ contextMenu.xml or tabContextMenu.xml.
    @objc func importContextMenu(_ s: Any?) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.xml]
        p.message = L("Choose a Notepad++ contextMenu.xml or tabContextMenu.xml file")
        guard p.runModal() == .OK, let url = p.url else { return }
        importContextMenu(from: url)
    }

    /// Returns the report shown (also used by the self-test).
    @discardableResult
    func importContextMenu(from url: URL) -> String? {
        guard let f = (try? Data(contentsOf: url)).flatMap(ContextMenuFile.parse) else {
            alert(L("Failed to import the context menu."), info: L("The file isn't a contextMenu.xml or tabContextMenu.xml file.")); return nil
        }
        let local = f.kind == .tab ? current.flatMap { d in pane.index(of: d).map { MenuBuilder.tabMenu(for: $0, document: d) } } : nil
        let (out, skipped) = ContextMenus.convert(f, commands: Shortcuts.menuCommands(NSApp.mainMenu), table: NppCommandTable.load(), local: local)
        let target = ContextMenus.url(f.kind)
        if FileManager.default.fileExists(atPath: target.path),
           ask(L("Replace your \(f.kind == .editor ? "editor" : "tab") context menu?"), info: target.path, buttons: [L("Replace"), L("Cancel")]) != 0 { return nil }
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? out.xml().write(to: target, atomically: true, encoding: .utf8)
        var info = "\(out.entries.filter { !$0.isSeparator }.count) command(s) imported."
        if !skipped.isEmpty { info += "\nSkipped what \(AppFolders.appName) doesn't have: " + skipped.joined(separator: ", ") }
        alert(L("The context menu was imported."), info: info)
        return info
    }
}
