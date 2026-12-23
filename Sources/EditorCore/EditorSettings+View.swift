import Foundation

/// View menu settings (remembered): Show Symbol toggles, zoom sync, panels' options, toolbar.
extension EditorSettings {
    private func flag(_ k: String, _ d: Bool) -> Bool { defaults.object(forKey: k) == nil ? d : defaults.bool(forKey: k) }

    /// Show Space and Tab (default off).
    public var showWhitespace: Bool { get { flag("showWhitespace", false) } nonmutating set { defaults.set(newValue, forKey: "showWhitespace") } }
    /// Show End of Line (default off).
    public var showEOL: Bool { get { flag("showEOL", false) } nonmutating set { defaults.set(newValue, forKey: "showEOL") } }
    /// Show Non-Printing Characters: invisible Unicode characters drawn as labelled boxes (default off).
    public var showNonPrinting: Bool { get { flag("showNonPrinting", false) } nonmutating set { defaults.set(newValue, forKey: "showNonPrinting") } }
    /// Show Control Characters & Unicode EOL (default on).
    public var showControlChars: Bool { get { flag("showControlChars", true) } nonmutating set { defaults.set(newValue, forKey: "showControlChars") } }
    /// Show Indent Guide (default on).
    public var showIndentGuide: Bool { get { flag("showIndentGuide", true) } nonmutating set { defaults.set(newValue, forKey: "showIndentGuide") } }
    /// Show Wrap Symbol (default off).
    public var showWrapSymbol: Bool { get { flag("showWrapSymbol", false) } nonmutating set { defaults.set(newValue, forKey: "showWrapSymbol") } }
    /// Show All Characters is on when the four symbol options are all on.
    public var showAllCharacters: Bool {
        get { showWhitespace && showEOL && showNonPrinting && showControlChars }
        nonmutating set { showWhitespace = newValue; showEOL = newValue; showNonPrinting = newValue; showControlChars = newValue }
    }
    /// Zoom › Synchronize Across Views (default off).
    public var syncZoom: Bool { get { flag("syncZoom", false) } nonmutating set { defaults.set(newValue, forKey: "syncZoom") } }
    /// Function List › Sort functions (A to Z) by default (default off).
    public var functionListSorted: Bool { get { flag("functionListSorted", false) } nonmutating set { defaults.set(newValue, forKey: "functionListSorted") } }
    /// Document Map peek when hovering over a tab (default off).
    public var docMapPeek: Bool { get { flag("docMapPeek", false) } nonmutating set { defaults.set(newValue, forKey: "docMapPeek") } }
    /// Peek on tab: a small preview popover when hovering over an inactive tab (default off).
    public var tabPeek: Bool { get { flag("tabPeek", false) } nonmutating set { defaults.set(newValue, forKey: "tabPeek") } }
    /// Document List › Group by View (default on); extra columns.
    public var docListGroupByView: Bool { get { flag("docListGroupByView", true) } nonmutating set { defaults.set(newValue, forKey: "docListGroupByView") } }
    public var docListShowExtension: Bool { get { flag("docListShowExtension", false) } nonmutating set { defaults.set(newValue, forKey: "docListShowExtension") } }
    public var docListShowPath: Bool { get { flag("docListShowPath", false) } nonmutating set { defaults.set(newValue, forKey: "docListShowPath") } }
    /// MISC › Document Switcher (Ctrl+Tab popup) (default on); most-recently-used order (default on).
    public var documentSwitcher: Bool { get { flag("documentSwitcher", true) } nonmutating set { defaults.set(newValue, forKey: "documentSwitcher") } }
    public var documentSwitcherMRU: Bool { get { flag("documentSwitcherMRU", true) } nonmutating set { defaults.set(newValue, forKey: "documentSwitcherMRU") } }
    /// Folder as Workspace roots, and whether dropping a folder opens it there (default on).
    public var workspaceFolders: [String] { get { defaults.stringArray(forKey: "workspaceFolders") ?? [] } nonmutating set { defaults.set(newValue, forKey: "workspaceFolders") } }
    public var dropFolderAsWorkspace: Bool { get { flag("dropFolderAsWorkspace", true) } nonmutating set { defaults.set(newValue, forKey: "dropFolderAsWorkspace") } }
    /// Project panels 1–3: the workspace file each one holds.
    public func projectWorkspace(_ n: Int) -> String? { defaults.string(forKey: "projectWorkspace\(n)") }
    public func setProjectWorkspace(_ n: Int, _ path: String?) { defaults.set(path, forKey: "projectWorkspace\(n)") }
    /// Toolbar shown (default on).
    public var showToolbar: Bool { get { flag("showToolbar", true) } nonmutating set { defaults.set(newValue, forKey: "showToolbar") } }
    /// The second view's place: 0 right, 1 bottom, 2 left, 3 top.
    public var splitPlacement: Int { get { (defaults.object(forKey: "splitPlacement") as? Int ?? 0) & 3 } nonmutating set { defaults.set(newValue & 3, forKey: "splitPlacement") } }
}
