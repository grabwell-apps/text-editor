import Foundation

/// The editor's and the tab bar's right-click menus as the user lays them out: `contextMenu.xml` and
/// `tabContextMenu.xml` in the settings folder. The layout follows Notepad++'s files (documented in its user manual),
/// so a Notepad++ user's file reads as is: each `Item` names a command by its top-level menu and item name, by a
/// Notepad++ command number (0 = separator) or by a plugin submenu and item; `ItemNameAs` renames it and consecutive
/// items with the same `FolderName` form a submenu. The app adds `Command` (its own command id, "selector#tag").
public struct ContextMenuFile: Equatable, Sendable {
    public enum Kind: String, Sendable { case editor = "ScintillaContextMenu", tab = "TabContextMenu" }

    public struct Entry: Equatable, Sendable {
        public var command: String?
        public var id: Int?
        public var menu: String?
        public var item: String?
        public var plugin: String?
        public var pluginItem: String?
        public var nameAs: String?
        public var folder: String?
        public init(command: String? = nil, id: Int? = nil, menu: String? = nil, item: String? = nil, plugin: String? = nil,
                    pluginItem: String? = nil, nameAs: String? = nil, folder: String? = nil) {
            self.command = command; self.id = id; self.menu = menu; self.item = item; self.plugin = plugin
            self.pluginItem = pluginItem; self.nameAs = nameAs; self.folder = folder
        }
        public static let separator = Entry(id: 0)
        public var isSeparator: Bool { id == 0 && command == nil }
    }

    public var kind: Kind
    public var entries: [Entry]
    public init(kind: Kind, entries: [Entry]) { self.kind = kind; self.entries = entries }

    public static func fileName(_ k: Kind) -> String { k == .editor ? "contextMenu.xml" : "tabContextMenu.xml" }

    /// nil when the data isn't a context-menu file.
    public static func parse(_ data: Data) -> ContextMenuFile? {
        guard let doc = try? XMLDocument(data: data, options: []), let root = doc.rootElement() else { return nil }
        for k in [Kind.editor, .tab] {
            guard let node = root.name == k.rawValue ? root : root.elements(forName: k.rawValue).first else { continue }
            let entries = node.elements(forName: "Item").map { e -> Entry in
                func a(_ n: String) -> String? {
                    guard let v = e.attribute(forName: n)?.stringValue, !v.isEmpty else { return nil }
                    return v
                }
                return Entry(command: a("Command"), id: a("id").flatMap { Int($0) }, menu: a("MenuEntryName"), item: a("MenuItemName"),
                             plugin: a("PluginEntryName"), pluginItem: a("PluginCommandItemName"), nameAs: a("ItemNameAs"),
                             folder: a("FolderName"))
            }
            return ContextMenuFile(kind: k, entries: entries)
        }
        return nil
    }

    public func xml() -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        var lines = ["<?xml version=\"1.0\" encoding=\"UTF-8\" ?>", "<NotepadPlus>", "    <\(kind.rawValue)>"]
        for e in entries {
            var attrs: [(String, String)] = []
            if let v = e.folder { attrs.append(("FolderName", v)) }
            if let v = e.command { attrs.append(("Command", v)) }
            if let v = e.menu { attrs.append(("MenuEntryName", v)) }
            if let v = e.item { attrs.append(("MenuItemName", v)) }
            if let v = e.plugin { attrs.append(("PluginEntryName", v)) }
            if let v = e.pluginItem { attrs.append(("PluginCommandItemName", v)) }
            if let v = e.id { attrs.append(("id", String(v))) }
            if let v = e.nameAs { attrs.append(("ItemNameAs", v)) }
            lines.append("        <Item " + attrs.map { "\($0.0)=\"\(esc($0.1))\"" }.joined(separator: " ") + " />")
        }
        lines += ["    </\(kind.rawValue)>", "</NotepadPlus>", ""]
        return lines.joined(separator: "\n")
    }

    /// Menu names compare without case, ellipses or Windows accelerator marks ("Select all" = "Select All").
    public static func sameName(_ a: String, _ b: String) -> Bool { normal(a) == normal(b) }
    public static func normal(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "").replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "")
            .trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Consecutive entries with the same folder, in order: (folder or nil, entries). Separators stay at top level.
    public var groups: [(folder: String?, entries: [Entry])] {
        var out: [(folder: String?, entries: [Entry])] = []
        for e in entries {
            let f = e.isSeparator ? nil : e.folder
            if let f, let last = out.last, last.folder == f { out[out.count - 1].entries.append(e) }
            else { out.append((f, [e])) }
        }
        return out
    }
}
