import Foundation

/// M6 settings: the rest of the Preferences pages, with Notepad++'s defaults (Mac-adjusted where noted).
extension EditorSettings {
    private func b(_ k: String, _ d: Bool) -> Bool { defaults.object(forKey: k) == nil ? d : defaults.bool(forKey: k) }
    private func i(_ k: String, _ d: Int, _ r: ClosedRange<Int>) -> Int { min(r.upperBound, max(r.lowerBound, defaults.object(forKey: k) == nil ? d : defaults.integer(forKey: k))) }
    private func s(_ k: String, _ d: String) -> String { defaults.string(forKey: k) ?? d }
    private func set(_ v: Any?, _ k: String) { defaults.set(v, forKey: k) }

    // General
    public var hideStatusBar: Bool { get { b("hideStatusBar", false) } nonmutating set { set(newValue, "hideStatusBar") } }

    // Toolbar: small or large icons; colouring 0 partial (default), 1 complete; colour 0 Default (none), 1–7 Red, Green,
    // Blue, Purple, Cyan, Olive, Yellow, 8 system accent, 9 custom.
    /// The toolbar in its own row under the title, icons from the left (as on Windows). Off: the Mac's unified title
    /// bar, where the icons sit to the right of the title. On by default (user's request, 20 Dec 2026).
    public var toolbarBelowTitle: Bool { get { b("toolbarBelowTitle", true) } nonmutating set { set(newValue, "toolbarBelowTitle") } }
    public var toolbarLargeIcons: Bool { get { b("toolbarLargeIcons", false) } nonmutating set { set(newValue, "toolbarLargeIcons") } }
    public var toolbarColoring: Int { get { i("toolbarColoring", 0, 0...1) } nonmutating set { set(newValue, "toolbarColoring") } }
    /// Icon colour: 0 Default (grey) … 9 Custom, 10 Colourful (each button its own colours; the default, user's request
    /// 20 Dec 2026).
    public var toolbarTint: Int { get { i("toolbarTint", 10, 0...10) } nonmutating set { set(newValue, "toolbarTint") } }
    public var toolbarCustomTint: Int { get { i("toolbarCustomTint", 0x3A7BD5, 0...0xFFFFFF) } nonmutating set { set(newValue, "toolbarCustomTint") } }

    // Tab Bar
    public var hideTabBar: Bool { get { b("hideTabBar", false) } nonmutating set { set(newValue, "hideTabBar") } }
    public var multiLineTabs: Bool { get { b("multiLineTabs", false) } nonmutating set { set(newValue, "multiLineTabs") } }
    /// Tabs in a column on the left of the editor (labels stay horizontal).
    public var verticalTabs: Bool { get { b("verticalTabs", false) } nonmutating set { set(newValue, "verticalTabs") } }
    public var lockTabs: Bool { get { b("lockTabs", false) } nonmutating set { set(newValue, "lockTabs") } }
    public var doubleClickClosesTab: Bool { get { b("doubleClickClosesTab", false) } nonmutating set { set(newValue, "doubleClickClosesTab") } }
    /// 0 = no limit.
    public var maxTabLabelLength: Int { get { i("maxTabLabelLength", 0, 0...257) } nonmutating set { set(newValue, "maxTabLabelLength") } }
    public var reduceTabBar: Bool { get { b("reduceTabBar", true) } nonmutating set { set(newValue, "reduceTabBar") } }
    /// Unsaved documents are marked (a dot on their tab, a dot in the window's close button, "* " in lists). Off by
    /// default (user's decision, 20 Dec 2026): unsaved work is kept by the session snapshot, and a red dot read as danger.
    public var showUnsavedMarks: Bool { get { b("showUnsavedMarks", false) } nonmutating set { set(newValue, "showUnsavedMarks") } }
    /// "* " before an unsaved document's name in lists, when Show unsaved changes is on.
    public func unsavedPrefix(_ modified: Bool) -> String { modified && showUnsavedMarks ? "* " : "" }
    public var alternateTabIcons: Bool { get { b("alternateTabIcons", false) } nonmutating set { set(newValue, "alternateTabIcons") } }
    public var inactiveTabColor: Bool { get { b("inactiveTabColor", true) } nonmutating set { set(newValue, "inactiveTabColor") } }
    public var activeTabBar: Bool { get { b("activeTabBar", true) } nonmutating set { set(newValue, "activeTabBar") } }
    public var tabCloseButton: Bool { get { b("tabCloseButton", true) } nonmutating set { set(newValue, "tabCloseButton") } }
    public var buttonsOnInactiveTabs: Bool { get { b("buttonsOnInactiveTabs", false) } nonmutating set { set(newValue, "buttonsOnInactiveTabs") } }
    public var showTabPin: Bool { get { b("showTabPin", true) } nonmutating set { set(newValue, "showTabPin") } }

    // Margins: Distraction Free text width 3–9 (default 4).
    public var distractionFreeLevel: Int { get { i("distractionFreeLevel", 4, 3...9) } nonmutating set { set(newValue, "distractionFreeLevel") } }

    // New Document
    public var newDocumentAtStartup: Bool { get { b("newDocumentAtStartup", false) } nonmutating set { set(newValue, "newDocumentAtStartup") } }
    public var firstLineAsTabName: Bool { get { b("firstLineAsTabName", false) } nonmutating set { set(newValue, "firstLineAsTabName") } }

    // Default Directory: 0 follow current document (default), 1 remember last used, 2 fixed folder.
    public var defaultDirectoryMode: Int { get { i("defaultDirectoryMode", 0, 0...2) } nonmutating set { set(newValue, "defaultDirectoryMode") } }
    public var defaultDirectory: String { get { s("defaultDirectory", "") } nonmutating set { set(newValue, "defaultDirectory") } }
    public var lastUsedDirectory: String { get { s("lastUsedDirectory", "") } nonmutating set { set(newValue, "lastUsedDirectory") } }

    // Recent Files History: submenu, display 0 file name, 1 full path (default), 2 custom maximum length.
    public var recentInSubmenu: Bool { get { b("recentInSubmenu", false) } nonmutating set { set(newValue, "recentInSubmenu") } }
    public var recentDisplay: Int { get { i("recentDisplay", 1, 0...2) } nonmutating set { set(newValue, "recentDisplay") } }
    public var recentMaxLength: Int { get { i("recentMaxLength", 100, 1...999) } nonmutating set { set(newValue, "recentMaxLength") } }

    /// How a recent file shows in the menu.
    public func recentTitle(_ path: String) -> String {
        switch recentDisplay {
        case 0: return (path as NSString).lastPathComponent
        case 2:
            guard path.count > recentMaxLength else { return path }
            return "…" + path.suffix(max(1, recentMaxLength - 1))
        default: return path
        }
    }

    // Language
    public var compactLanguageMenu: Bool { get { b("compactLanguageMenu", true) } nonmutating set { set(newValue, "compactLanguageMenu") } }
    public var hiddenLanguages: [String] { get { defaults.stringArray(forKey: "hiddenLanguages") ?? [] } nonmutating set { set(newValue, "hiddenLanguages") } }
    public var sqlBackslashEscape: Bool { get { b("sqlBackslashEscape", false) } nonmutating set { set(newValue, "sqlBackslashEscape") } }

    // Highlighting
    public var smartHighlightOtherView: Bool { get { b("smartHighlightOtherView", false) } nonmutating set { set(newValue, "smartHighlightOtherView") } }
    public var matchTags: Bool { get { b("matchTags", true) } nonmutating set { set(newValue, "matchTags") } }
    public var matchTagAttributes: Bool { get { b("matchTagAttributes", true) } nonmutating set { set(newValue, "matchTagAttributes") } }
    public var matchTagZones: Bool { get { b("matchTagZones", false) } nonmutating set { set(newValue, "matchTagZones") } }

    // Searching
    public var monospacedFindField: Bool { get { b("findMonospaced", false) } nonmutating set { set(newValue, "findMonospaced") } }   // key from M2
    /// Hidden settings shown in the app's MISC page: history size and filters following the document.
    public var findHistorySize: Int { get { i("findHistorySize", 10, 0...30) } nonmutating set { set(newValue, "findHistorySize") } }
    public var filterFollowsDocument: Bool { get { b("filterFollowsDocument", false) } nonmutating set { set(newValue, "filterFollowsDocument") } }

    // Backup: on save 0 none (default), 1 simple, 2 verbose; custom folder.
    public var backupOnSave: Int { get { i("backupOnSave", 0, 0...2) } nonmutating set { set(newValue, "backupOnSave") } }
    public var useCustomBackupDirectory: Bool { get { b("useCustomBackupDirectory", false) } nonmutating set { set(newValue, "useCustomBackupDirectory") } }
    public var customBackupDirectory: String { get { s("customBackupDirectory", "") } nonmutating set { set(newValue, "customBackupDirectory") } }

    /// Where the copy made before saving `file` goes, or nil when Backup on save is off.
    public func saveBackupURL(for file: URL, now: Date = Date()) -> URL? {
        guard backupOnSave != 0 else { return nil }
        let custom = useCustomBackupDirectory && !customBackupDirectory.isEmpty ? URL(fileURLWithPath: customBackupDirectory, isDirectory: true) : nil
        let name = file.lastPathComponent
        if backupOnSave == 1 { return (custom ?? file.deletingLastPathComponent()).appendingPathComponent(name + ".bak") }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmmss"
        let folder = custom ?? file.deletingLastPathComponent().appendingPathComponent("nppBackup", isDirectory: true)
        return folder.appendingPathComponent("\(name).\(f.string(from: now)).bak")
    }

    // Multi-Instance: 0 one window gets external opens (default), 1 each external open in a new window,
    // 2 sessions open in a new window. Panels remembered with -nosession.
    public var multiInstanceMode: Int { get { i("multiInstanceMode", 0, 0...2) } nonmutating set { set(newValue, "multiInstanceMode") } }
    public var panelsRememberedWithoutSession: [String] { get { defaults.stringArray(forKey: "panelsRememberedWithoutSession") ?? [] } nonmutating set { set(newValue, "panelsRememberedWithoutSession") } }

    // Performance
    public var largeFileNoWrap: Bool { get { b("largeFileNoWrap", true) } nonmutating set { set(newValue, "largeFileNoWrap") } }
    public var largeFileAllowBraceMatch: Bool { get { b("largeFileAllowBraceMatch", false) } nonmutating set { set(newValue, "largeFileAllowBraceMatch") } }
    public var largeFileAllowCompletion: Bool { get { b("largeFileAllowCompletion", false) } nonmutating set { set(newValue, "largeFileAllowCompletion") } }
    public var largeFileAllowSmartHighlight: Bool { get { b("largeFileAllowSmartHighlight", false) } nonmutating set { set(newValue, "largeFileAllowSmartHighlight") } }
    public var largeFileAllowLinks: Bool { get { b("largeFileAllowLinks", false) } nonmutating set { set(newValue, "largeFileAllowLinks") } }

    // Cloud & Link
    public var cloudFolder: String { get { s("cloudFolder", "") } nonmutating set { set(newValue, "cloudFolder") } }
    public var clickableLinks: Bool { get { b("clickableLinks", true) } nonmutating set { set(newValue, "clickableLinks") } }
    public var linkNoUnderline: Bool { get { b("linkNoUnderline", false) } nonmutating set { set(newValue, "linkNoUnderline") } }
    public var linkFullBox: Bool { get { b("linkFullBox", false) } nonmutating set { set(newValue, "linkFullBox") } }
    public static let defaultLinkSchemes = "svn:// cvs:// git:// imap:// irc:// irc6:// ircs:// ldap:// ldaps:// news: telnet:// gopher:// ssh:// sftp:// smb:// skype: snmp:// spotify: steam:// sms: slack:// chrome:// bitcoin:"
    public var linkSchemes: String { get { s("linkSchemes", Self.defaultLinkSchemes) } nonmutating set { set(newValue, "linkSchemes") } }

    // MISC
    public var scrollToEndAfterReload: Bool { get { b("scrollToEndAfterReload", false) } nonmutating set { set(newValue, "scrollToEndAfterReload") } }
    /// 0 no action (default), 1 minimize to, 2 close to, 3 both: the menu bar icon.
    public var menuBarIconMode: Int { get { i("menuBarIconMode", 0, 0...3) } nonmutating set { set(newValue, "menuBarIconMode") } }
    /// 0 disabled, 1 at launch (default), 2 at quit.
    public var autoUpdateMode: Int { get { i("autoUpdateMode", 1, 0...2) } nonmutating set { set(newValue, "autoUpdateMode") } }
    /// Days between automatic update checks (hidden in the original; default 15).
    public var updateCheckDays: Int { get { i("updateCheckDays", 15, 1...365) } nonmutating set { set(newValue, "updateCheckDays") } }
    public var lastUpdateCheck: Double { get { defaults.double(forKey: "lastUpdateCheck") } nonmutating set { set(newValue, "lastUpdateCheck") } }
    public var skippedVersion: String { get { s("skippedVersion", "") } nonmutating set { set(newValue, "skippedVersion") } }
    /// Hidden (Notepad++'s noEasterEggs.xml flag file): false stops About from typing quotes for a selected name.
    public var easterEggs: Bool { get { b("easterEggs", true) } nonmutating set { set(newValue, "easterEggs") } }
    public var muteSounds: Bool { get { b("muteSounds", false) } nonmutating set { set(newValue, "muteSounds") } }
    /// The original's "Show only filename in title bar" is the Mac default; this shows the full path instead.
    public var fullPathInTitle: Bool { get { b("fullPathInTitle", false) } nonmutating set { set(newValue, "fullPathInTitle") } }
    public var followSymlinksInWorkspace: Bool { get { b("followSymlinksInWorkspace", false) } nonmutating set { set(newValue, "followSymlinksInWorkspace") } }
    public var sessionExtension: String { get { s("sessionExtension", "") } nonmutating set { set(newValue, "sessionExtension") } }
    public var workspaceExtension: String { get { s("workspaceExtension", "") } nonmutating set { set(newValue, "workspaceExtension") } }

    // Tools › Converter (the original's converter.ini)
    public var converterHexOptions: TextCodecs.HexOptions {
        get { .init(space: b("converterSpace", false), uppercase: b("converterUppercase", true), perLine: i("converterPerLine", 16, 0...4096)) }
        nonmutating set { set(newValue.space, "converterSpace"); set(newValue.uppercase, "converterUppercase"); set(max(0, min(4096, newValue.perLine)), "converterPerLine") }
    }

    // Print
    public var printLineNumbers: Bool { get { b("printLineNumbers", true) } nonmutating set { set(newValue, "printLineNumbers") } }
    public var printFormFeedBreaks: Bool { get { b("printFormFeedBreaks", false) } nonmutating set { set(newValue, "printFormFeedBreaks") } }
    /// 0 WYSIWYG, 1 invert, 2 black on white, 3 no background colour (default).
    public var printColorMode: Int { get { i("printColorMode", 3, 0...3) } nonmutating set { set(newValue, "printColorMode") } }
    /// Left, top, right, bottom in millimetres.
    public var printMargins: [Int] {
        get { let a = (defaults.array(forKey: "printMargins") as? [Int]) ?? []; return a.count == 4 ? a : [0, 0, 0, 0] }
        nonmutating set { set(newValue.map { max(0, min(100, $0)) }, "printMargins") }
    }
    /// Header and footer: three parts each (left, middle, right), font, size, bold, italic.
    public var printHeader: [String] { get { parts("printHeader") } nonmutating set { set(newValue, "printHeader") } }
    public var printFooter: [String] { get { parts("printFooter") } nonmutating set { set(newValue, "printFooter") } }
    private func parts(_ k: String) -> [String] { let a = defaults.stringArray(forKey: k) ?? []; return a.count == 3 ? a : ["", "", ""] }
    public var printHeaderFont: String { get { s("printHeaderFont", "") } nonmutating set { set(newValue, "printHeaderFont") } }
    public var printFooterFont: String { get { s("printFooterFont", "") } nonmutating set { set(newValue, "printFooterFont") } }
    public var printHeaderSize: Int { get { i("printHeaderSize", 0, 0...72) } nonmutating set { set(newValue, "printHeaderSize") } }
    public var printFooterSize: Int { get { i("printFooterSize", 0, 0...72) } nonmutating set { set(newValue, "printFooterSize") } }
    public var printHeaderBold: Bool { get { b("printHeaderBold", false) } nonmutating set { set(newValue, "printHeaderBold") } }
    public var printHeaderItalic: Bool { get { b("printHeaderItalic", false) } nonmutating set { set(newValue, "printHeaderItalic") } }
    public var printFooterBold: Bool { get { b("printFooterBold", false) } nonmutating set { set(newValue, "printFooterBold") } }
    public var printFooterItalic: Bool { get { b("printFooterItalic", false) } nonmutating set { set(newValue, "printFooterItalic") } }

    /// General › Localization: the interface language ("" follows macOS); -L overrides it for one launch.
    public var interfaceLanguage: String { get { s("interfaceLanguage", "") } nonmutating set { set(newValue, "interfaceLanguage") } }

    /// Extensions switched off in Manage Extensions (row 143@5), by id.
    public var disabledExtensions: [String] { get { defaults.stringArray(forKey: "disabledExtensions") ?? [] } nonmutating set { set(newValue, "disabledExtensions") } }
    /// The version that ran last, to offer updates of bundled extensions after an app update (row 171@5).
    public var lastRunVersion: String { get { s("lastRunVersion", "") } nonmutating set { set(newValue, "lastRunVersion") } }
    /// Values extensions keep with app.storage: extension id → key → JSON text.
    public var extensionStorage: [String: [String: String]] {
        get { defaults.dictionary(forKey: "extensionStorage") as? [String: [String: String]] ?? [:] }
        nonmutating set { set(newValue, "extensionStorage") }
    }

    /// MISC. › Write a diagnostic log (row 127@5): details such as files changing on disk go to the log, not only errors.
    public var diagnosticLogging: Bool { get { b("diagnosticLogging", false) } nonmutating set { set(newValue, "diagnosticLogging"); DiagnosticLog.detailed = newValue } }

}

/// Header/footer variables (Print page › Variable + Add).
public enum PrintVariables {
    public static let list: [(label: String, token: String)] = [
        ("Full file name path", "$(FULL_CURRENT_PATH)"), ("File name", "$(FILE_NAME)"), ("File directory", "$(CURRENT_DIRECTORY)"),
        ("Page", "$(CURRENT_PRINTING_PAGE)"), ("Short date format", "$(SHORT_DATE)"), ("Long date format", "$(LONG_DATE)"), ("Time", "$(TIME)"),
    ]

    /// Replaces the tokens in one header or footer part.
    public static func expand(_ text: String, path: String?, name: String, page: Int, date: Date = Date()) -> String {
        guard text.contains("$(") else { return text }
        func fmt(_ d: DateFormatter.Style, _ t: DateFormatter.Style) -> String {
            let f = DateFormatter(); f.dateStyle = d; f.timeStyle = t; return f.string(from: date)
        }
        let values: [String: String] = [
            "$(FULL_CURRENT_PATH)": path ?? name, "$(FILE_NAME)": name,
            "$(CURRENT_DIRECTORY)": path.map { ($0 as NSString).deletingLastPathComponent } ?? "",
            "$(CURRENT_PRINTING_PAGE)": String(page), "$(SHORT_DATE)": fmt(.short, .none), "$(LONG_DATE)": fmt(.long, .none),
            "$(TIME)": fmt(.none, .short),
        ]
        var out = text
        for (k, v) in values { out = out.replacingOccurrences(of: k, with: v) }
        return out
    }
}
