import Foundation

/// Indent settings of one language (Preferences › Indentation).
public struct IndentSettings: Codable, Equatable, Sendable {
    public var useDefault: Bool
    public var size: Int
    public var useTabs: Bool
    public init(useDefault: Bool = true, size: Int = 4, useTabs: Bool = true) { self.useDefault = useDefault; self.size = size; self.useTabs = useTabs }
}

/// M3 settings (Editing 1 and 2, Margins/Border/Edge, Indentation, Auto-Completion, Delimiter, date and search engine),
/// with Notepad++'s built-in defaults. The Preferences pages that edit them come in M6.
extension EditorSettings {
    private func b(_ k: String, _ d: Bool) -> Bool { defaults.object(forKey: k) == nil ? d : defaults.bool(forKey: k) }
    private func i(_ k: String, _ d: Int, _ r: ClosedRange<Int>) -> Int { min(r.upperBound, max(r.lowerBound, defaults.object(forKey: k) == nil ? d : defaults.integer(forKey: k))) }
    private func s(_ k: String, _ d: String) -> String { defaults.string(forKey: k) ?? d }

    // Editing 1
    /// 0 none, 1 highlight background (default), 2 frame.
    public var currentLineIndicator: Int { get { i("currentLineIndicator", 1, 0...2) } nonmutating set { defaults.set(newValue, forKey: "currentLineIndicator") } }
    public var currentLineFrameWidth: Int { get { i("currentLineFrameWidth", 1, 1...6) } nonmutating set { defaults.set(newValue, forKey: "currentLineFrameWidth") } }
    /// 0, 1 (default), 2, 3, 4 = block, 5 = block after.
    public var caretWidth: Int { get { i("caretWidth", 1, 0...5) } nonmutating set { defaults.set(newValue, forKey: "caretWidth") } }
    /// Milliseconds; 2500 (the slow end) means no blinking.
    public var caretBlinkRate: Int { get { i("caretBlinkRate", 600, 50...2500) } nonmutating set { defaults.set(newValue, forKey: "caretBlinkRate") } }
    /// 0 default (column 1), 1 aligned (default), 2 indent.
    public var wrapIndentMode: Int { get { i("wrapIndentMode", 1, 0...2) } nonmutating set { defaults.set(newValue, forKey: "wrapIndentMode") } }
    public var virtualSpace: Bool { get { b("virtualSpace", false) } nonmutating set { defaults.set(newValue, forKey: "virtualSpace") } }
    public var foldToggleable: Bool { get { b("foldToggleable", false) } nonmutating set { defaults.set(newValue, forKey: "foldToggleable") } }
    public var scrollBeyondLastLine: Bool { get { b("scrollBeyondLastLine", true) } nonmutating set { defaults.set(newValue, forKey: "scrollBeyondLastLine") } }
    public var keepSelectionOnRightClick: Bool { get { b("keepSelectionOnRightClick", false) } nonmutating set { defaults.set(newValue, forKey: "keepSelectionOnRightClick") } }
    public var copyCutLineWithoutSelection: Bool { get { b("copyCutLineWithoutSelection", true) } nonmutating set { defaults.set(newValue, forKey: "copyCutLineWithoutSelection") } }
    public var selectedTextForeground: Bool { get { b("selectedTextForeground", false) } nonmutating set { defaults.set(newValue, forKey: "selectedTextForeground") } }
    public var disableDragDrop: Bool { get { b("disableDragDrop", false) } nonmutating set { defaults.set(newValue, forKey: "disableDragDrop") } }

    // Editing 2
    public var multiEditing: Bool { get { b("multiEditing", true) } nonmutating set { defaults.set(newValue, forKey: "multiEditing") } }
    public var columnToMultiEditing: Bool { get { b("columnToMultiEditing", true) } nonmutating set { defaults.set(newValue, forKey: "columnToMultiEditing") } }
    /// 0 default (boxed), 1 plain text, 2 custom colour.
    public var eolAppearance: Int { get { i("eolAppearance", 0, 0...2) } nonmutating set { defaults.set(newValue, forKey: "eolAppearance") } }
    /// 0 abbreviation (default), 1 code point.
    public var nonPrintingAppearance: Int { get { i("nonPrintingAppearance", 0, 0...1) } nonmutating set { defaults.set(newValue, forKey: "nonPrintingAppearance") } }
    public var appearanceForControlCodes: Bool { get { b("appearanceForControlCodes", false) } nonmutating set { defaults.set(newValue, forKey: "appearanceForControlCodes") } }
    public var preventControlCharTyping: Bool { get { b("preventControlCharTyping", true) } nonmutating set { defaults.set(newValue, forKey: "preventControlCharTyping") } }

    // Margins/Border/Edge
    /// 0 simple, 1 arrow, 2 circle tree, 3 box tree (default), 4 none.
    public var foldMarginStyle: Int { get { i("foldMarginStyle", 3, 0...4) } nonmutating set { defaults.set(newValue, forKey: "foldMarginStyle") } }
    public var showLineNumbers: Bool { get { b("showLineNumbers", true) } nonmutating set { defaults.set(newValue, forKey: "showLineNumbers") } }
    public var lineNumberDynamicWidth: Bool { get { b("lineNumberDynamicWidth", true) } nonmutating set { defaults.set(newValue, forKey: "lineNumberDynamicWidth") } }
    public var showBookmarkMargin: Bool { get { b("showBookmarkMargin", true) } nonmutating set { defaults.set(newValue, forKey: "showBookmarkMargin") } }
    public var changeHistoryInMargin: Bool { get { b("changeHistoryInMargin", true) } nonmutating set { defaults.set(newValue, forKey: "changeHistoryInMargin") } }
    /// Width in points of the Change History bar (its own column next to the text). Thin by default (user's request,
    /// 20 Dec 2026).
    public var changeHistoryWidth: Int {
        get { min(12, max(1, defaults.object(forKey: "changeHistoryWidth") == nil ? 3 : defaults.integer(forKey: "changeHistoryWidth"))) }
        nonmutating set { defaults.set(newValue, forKey: "changeHistoryWidth") }
    }
    public var changeHistoryInText: Bool { get { b("changeHistoryInText", false) } nonmutating set { defaults.set(newValue, forKey: "changeHistoryInText") } }
    /// Column numbers separated by spaces; empty = no edge. Split Lines uses the last one.
    public var verticalEdges: String { get { s("verticalEdges", "") } nonmutating set { defaults.set(newValue, forKey: "verticalEdges") } }
    public var edgeBackgroundMode: Bool { get { b("edgeBackgroundMode", false) } nonmutating set { defaults.set(newValue, forKey: "edgeBackgroundMode") } }
    public var paddingLeft: Int { get { i("paddingLeft", 0, 0...30) } nonmutating set { defaults.set(newValue, forKey: "paddingLeft") } }
    public var paddingRight: Int { get { i("paddingRight", 0, 0...30) } nonmutating set { defaults.set(newValue, forKey: "paddingRight") } }
    public var edgeColumns: [Int] { verticalEdges.split(separator: " ").compactMap { Int($0) }.filter { $0 > 0 } }

    // Indentation
    public var indentDefault: IndentSettings {
        get { indentTable["[Default]"] ?? IndentSettings(useDefault: false) }
        nonmutating set { var t = indentTable; t["[Default]"] = newValue; indentTable = t }
    }
    public var indentTable: [String: IndentSettings] {
        get { defaults.data(forKey: "indentTable").flatMap { try? JSONDecoder().decode([String: IndentSettings].self, from: $0) } ?? [:] }
        nonmutating set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "indentTable") }
    }
    /// The settings in force for a language (its own, unless it follows [Default]).
    public func indent(for languageID: String) -> IndentSettings {
        if let own = indentTable[languageID], !own.useDefault { return own }
        return indentDefault
    }
    public var backspaceUnindents: Bool { get { b("backspaceUnindents", false) } nonmutating set { defaults.set(newValue, forKey: "backspaceUnindents") } }
    public var autoIndent: AutoIndent {
        get { AutoIndent(rawValue: i("autoIndent", 2, 0...2)) ?? .advanced } nonmutating set { defaults.set(newValue.rawValue, forKey: "autoIndent") }
    }

    // Auto-Completion
    public var autoCompletion: Bool { get { b("autoCompletion", true) } nonmutating set { defaults.set(newValue, forKey: "autoCompletion") } }
    /// 0 function, 1 word, 2 function and word (default).
    public var autoCompletionSource: Int { get { i("autoCompletionSource", 2, 0...2) } nonmutating set { defaults.set(newValue, forKey: "autoCompletionSource") } }
    public var autoCompletionFrom: Int { get { i("autoCompletionFrom", 1, 1...9) } nonmutating set { defaults.set(newValue, forKey: "autoCompletionFrom") } }
    public var autoCompletionIgnoreNumbers: Bool { get { b("autoCompletionIgnoreNumbers", true) } nonmutating set { defaults.set(newValue, forKey: "autoCompletionIgnoreNumbers") } }
    public var insertWithTab: Bool { get { b("insertWithTab", true) } nonmutating set { defaults.set(newValue, forKey: "insertWithTab") } }
    public var insertWithEnter: Bool { get { b("insertWithEnter", true) } nonmutating set { defaults.set(newValue, forKey: "insertWithEnter") } }
    public var briefCompletionList: Bool { get { b("briefCompletionList", false) } nonmutating set { defaults.set(newValue, forKey: "briefCompletionList") } }
    public var paramHintOnInput: Bool { get { b("paramHintOnInput", true) } nonmutating set { defaults.set(newValue, forKey: "paramHintOnInput") } }
    /// Auto-insert ( [ { " ' (all off by default) and html/xml close tag.
    public var autoPairs: [String: Bool] {
        get { (defaults.dictionary(forKey: "autoPairs") as? [String: Bool]) ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: "autoPairs") }
    }
    public func autoPair(_ open: String) -> Bool { autoPairs[open] ?? false }
    /// Up to three custom matched pairs, each two characters "<>".
    public var customPairs: [String] { get { defaults.stringArray(forKey: "customPairs") ?? [] } nonmutating set { defaults.set(newValue, forKey: "customPairs") } }

    // Delimiter
    public var extraWordChars: String { get { s("extraWordChars", "") } nonmutating set { defaults.set(newValue, forKey: "extraWordChars") } }
    public var useDefaultWordChars: Bool { get { b("useDefaultWordChars", true) } nonmutating set { defaults.set(newValue, forKey: "useDefaultWordChars") } }
    public var delimiterOpen: String { get { s("delimiterOpen", "(") } nonmutating set { defaults.set(newValue, forKey: "delimiterOpen") } }
    public var delimiterClose: String { get { s("delimiterClose", ")") } nonmutating set { defaults.set(newValue, forKey: "delimiterClose") } }
    public var delimiterMultiLine: Bool { get { b("delimiterMultiLine", false) } nonmutating set { defaults.set(newValue, forKey: "delimiterMultiLine") } }

    // Multi-Instance & Date (date part)
    public var dateReverseOrder: Bool { get { b("dateReverseOrder", false) } nonmutating set { defaults.set(newValue, forKey: "dateReverseOrder") } }
    public var dateCustomFormat: String { get { s("dateCustomFormat", "yyyy-MM-dd HH:mm:ss") } nonmutating set { defaults.set(newValue, forKey: "dateCustomFormat") } }

    // Search Engine: 0 DuckDuckGo, 1 Google (default), 2 Yahoo!, 3 Stack Overflow, 4 custom.
    public var searchEngine: Int { get { i("searchEngine", 1, 0...4) } nonmutating set { defaults.set(newValue, forKey: "searchEngine") } }
    public var searchEngineURL: String { get { s("searchEngineURL", "") } nonmutating set { defaults.set(newValue, forKey: "searchEngineURL") } }

    /// The URL for Search on Internet; a custom URL that is empty or not http(s) falls back to Google.
    public func searchURL(for text: String) -> URL? {
        let q = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?#"))) ?? text
        let google = "https://www.google.com/search?q=$(CURRENT_WORD)"
        let template: String
        switch searchEngine {
        case 0: template = "https://duckduckgo.com/?q=$(CURRENT_WORD)"
        case 2: template = "https://search.yahoo.com/search?q=$(CURRENT_WORD)"
        case 3: template = "https://stackoverflow.com/search?q=$(CURRENT_WORD)"
        case 4:
            let u = searchEngineURL.replacingOccurrences(of: " ", with: "")
            template = (u.hasPrefix("http://") || u.hasPrefix("https://")) ? u : google
        default: template = google
        }
        return URL(string: template.replacingOccurrences(of: "$(CURRENT_WORD)", with: q))
    }
}
