import Foundation

/// Settings used by M1, with Notepad++'s defaults (Mac-adjusted where noted). Stored in UserDefaults; the full
/// Preferences window comes in M6.
public struct EditorSettings: @unchecked Sendable {
    public var defaults: UserDefaults
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Preferences › Reset All Settings (row 93@5): every stored setting goes back to its default. Files in the
    /// settings folder (themes, languages, key bindings, macros, session) are left alone.
    public func resetAll() {
        for key in defaults.dictionaryRepresentation().keys where defaults.object(forKey: key) != nil {
            if Self.keptOnReset.contains(where: { key.hasPrefix($0) }) { continue }
            defaults.removeObject(forKey: key)
        }
    }
    /// Kept: window places, the recent-files list, saved macros and Run commands (they're the user's work).
    static let keptOnReset = ["NSWindow Frame", "NSSplitView", "NSTableView", "NSNavLastRootDirectory", "Apple", "NS", "AK", "com.apple",
                              "recentFiles", "macros", "runCommands", "commandsTrust", "findState",
                              "disabledExtensions", "extensionStorage", "lastRunVersion"]

    private func bool(_ k: String, _ d: Bool) -> Bool { defaults.object(forKey: k) == nil ? d : defaults.bool(forKey: k) }
    private func int(_ k: String, _ d: Int) -> Int { defaults.object(forKey: k) == nil ? d : defaults.integer(forKey: k) }

    /// New Document › Format. Notepad++ defaults to Windows CR LF; on a Mac, Unix LF is the natural default.
    public var newDocumentLineEnding: LineEnding {
        get { LineEnding(rawValue: defaults.string(forKey: "newDocumentLineEnding") ?? "") ?? .lf }
        nonmutating set { defaults.set(newValue.rawValue, forKey: "newDocumentLineEnding") }
    }
    /// New Document › Encoding: UTF-8 (default).
    public var newDocumentEncoding: TextEncoding {
        get { (defaults.data(forKey: "newDocumentEncoding")).flatMap { try? JSONDecoder().decode(TextEncoding.self, from: $0) } ?? .utf8 }
        nonmutating set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "newDocumentEncoding") }
    }
    /// New Document › Default language: Normal Text.
    public var newDocumentLanguageID: String {
        get { defaults.string(forKey: "newDocumentLanguageID") ?? "normal" }
        nonmutating set { defaults.set(newValue, forKey: "newDocumentLanguageID") }
    }
    /// "Apply to opened ANSI files": pure-ASCII files open as UTF-8 (default on).
    public var openASCIIAsUTF8: Bool { get { bool("openASCIIAsUTF8", true) } nonmutating set { defaults.set(newValue, forKey: "openASCIIAsUTF8") } }
    /// MISC › Autodetect character encoding (default on).
    public var autodetectEncoding: Bool { get { bool("autodetectEncoding", true) } nonmutating set { defaults.set(newValue, forKey: "autodetectEncoding") } }
    /// Backup › Remember current session for next launch (default on).
    /// Backup › Remember inaccessible files from past session (default off): missing files come back as placeholders.
    public var rememberInaccessibleFiles: Bool { get { bool("rememberInaccessibleFiles", false) } nonmutating set { defaults.set(newValue, forKey: "rememberInaccessibleFiles") } }
    /// Save As › Append extension and Save Session › Save Folder as Workspace, remembered like preferences.
    public var saveAppendExtension: Bool { get { bool("saveAppendExtension", false) } nonmutating set { defaults.set(newValue, forKey: "saveAppendExtension") } }
    public var saveSessionFolders: Bool { get { bool("saveSessionFolders", false) } nonmutating set { defaults.set(newValue, forKey: "saveSessionFolders") } }
    public var rememberSession: Bool { get { bool("rememberSession", true) } nonmutating set { defaults.set(newValue, forKey: "rememberSession") } }
    /// Backup › Enable session snapshot and periodic backup (default on).
    public var sessionSnapshot: Bool { get { bool("sessionSnapshot", true) } nonmutating set { defaults.set(newValue, forKey: "sessionSnapshot") } }
    /// Backup › every N seconds (default 7, minimum 1).
    public var snapshotInterval: Int { get { max(1, int("snapshotInterval", 7)) } nonmutating set { defaults.set(max(1, newValue), forKey: "snapshotInterval") } }
    /// Recent Files History › Max. number of entries (default 10, at most 30).
    public var recentFilesLimit: Int { get { min(30, max(0, int("recentFilesLimit", 10))) } nonmutating set { defaults.set(newValue, forKey: "recentFilesLimit") } }
    public var recentFiles: [String] { get { defaults.stringArray(forKey: "recentFiles") ?? [] } nonmutating set { defaults.set(newValue, forKey: "recentFiles") } }
    /// Recent Files History › Don't check at launch time (default off).
    public var keepMissingRecentFiles: Bool { get { bool("keepMissingRecentFiles", false) } nonmutating set { defaults.set(newValue, forKey: "keepMissingRecentFiles") } }
    /// MISC › File Status Auto-Detection: 0 disabled, 1 current file (default), 2 all open files.
    public var fileChangeDetection: Int { get { int("fileChangeDetection", 1) } nonmutating set { defaults.set(newValue, forKey: "fileChangeDetection") } }
    /// MISC › Update silently (default off).
    public var reloadSilently: Bool { get { bool("reloadSilently", false) } nonmutating set { defaults.set(newValue, forKey: "reloadSilently") } }
    /// Performance › Large file restriction (default on, 200 MB).
    public var largeFileRestriction: Bool { get { bool("largeFileRestriction", true) } nonmutating set { defaults.set(newValue, forKey: "largeFileRestriction") } }
    public var largeFileMB: Int { get { min(2046, max(1, int("largeFileMB", 200))) } nonmutating set { defaults.set(newValue, forKey: "largeFileMB") } }
    /// View › Word wrap (default off).
    public var wordWrap: Bool { get { bool("wordWrap", false) } nonmutating set { defaults.set(newValue, forKey: "wordWrap") } }
    /// Tab Bar › Exit on close the last tab (default off).
    public var quitOnLastTabClose: Bool { get { bool("quitOnLastTabClose", false) } nonmutating set { defaults.set(newValue, forKey: "quitOnLastTabClose") } }
    /// MISC › Enable Save All confirm dialog (default on).
    public var confirmSaveAll: Bool { get { bool("confirmSaveAll", true) } nonmutating set { defaults.set(newValue, forKey: "confirmSaveAll") } }

    // MARK: Searching (Preferences › Searching)

    /// Fill Find what with the selected text (default on), up to `maxAutoFill` characters (default 1024, 1–16383).
    public var fillFindFromSelection: Bool { get { bool("fillFindFromSelection", true) } nonmutating set { defaults.set(newValue, forKey: "fillFindFromSelection") } }
    public var maxAutoFill: Int { get { min(16383, max(1, int("maxAutoFill", 1024))) } nonmutating set { defaults.set(newValue, forKey: "maxAutoFill") } }
    /// Select the word under the caret when nothing is selected (default on).
    public var selectWordUnderCaret: Bool { get { bool("selectWordUnderCaret", true) } nonmutating set { defaults.set(newValue, forKey: "selectWordUnderCaret") } }
    /// Minimum selection size that ticks "In selection" when the Find window opens (default 1024, 0 = never).
    public var inSelectionThreshold: Int { get { min(1024, max(0, int("inSelectionThreshold", 1024))) } nonmutating set { defaults.set(newValue, forKey: "inSelectionThreshold") } }
    /// Fill the Find in Files directory from the active document (default off).
    public var fillDirectoryFromDocument: Bool { get { bool("fillDirectoryFromDocument", false) } nonmutating set { defaults.set(newValue, forKey: "fillDirectoryFromDocument") } }
    /// Keep the Find window open after a search that fills the results panel (default off).
    public var findRemainsOpen: Bool { get { bool("findRemainsOpen", false) } nonmutating set { defaults.set(newValue, forKey: "findRemainsOpen") } }
    /// Search results: one entry per found line (default on).
    public var oneEntryPerLine: Bool { get { bool("oneEntryPerLine", true) } nonmutating set { defaults.set(newValue, forKey: "oneEntryPerLine") } }
    /// Find in Files reads files from disk even when they're open with unsaved changes (default off).
    public var preferDiskContent: Bool { get { bool("preferDiskContent", false) } nonmutating set { defaults.set(newValue, forKey: "preferDiskContent") } }
    /// Hidden setting: allow backward search in regex mode (default off).
    public var allowRegexBackward: Bool { get { bool("allowRegexBackward", false) } nonmutating set { defaults.set(newValue, forKey: "allowRegexBackward") } }

    // MARK: Highlighting (Preferences › Highlighting)

    public var styleTokenMatchCase: Bool { get { bool("styleTokenMatchCase", false) } nonmutating set { defaults.set(newValue, forKey: "styleTokenMatchCase") } }
    public var styleTokenWholeWord: Bool { get { bool("styleTokenWholeWord", true) } nonmutating set { defaults.set(newValue, forKey: "styleTokenWholeWord") } }
    public var smartHighlight: Bool { get { bool("smartHighlight", true) } nonmutating set { defaults.set(newValue, forKey: "smartHighlight") } }
    public var smartMatchCase: Bool { get { bool("smartMatchCase", false) } nonmutating set { defaults.set(newValue, forKey: "smartMatchCase") } }
    public var smartWholeWord: Bool { get { bool("smartWholeWord", true) } nonmutating set { defaults.set(newValue, forKey: "smartWholeWord") } }
    public var smartUseFindSettings: Bool { get { bool("smartUseFindSettings", false) } nonmutating set { defaults.set(newValue, forKey: "smartUseFindSettings") } }
}
