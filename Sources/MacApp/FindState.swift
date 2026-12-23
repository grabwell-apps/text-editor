import Foundation
import EditorCore

/// Everything the Find window remembers between sessions: options, boxes, histories, transparency, reduced mode,
/// plus the incremental search bar's and the results panel's own options.
struct FindState: Codable, Equatable {
    var options = SearchOptions()
    var wrap = true
    var backward = false
    var inSelection = false
    var liveHighlight = false
    var twoButtons = false
    var dontMoveAfterReplace = false
    var confirmReplaceAllDocs = true
    var subfolders = true
    var hiddenFolders = false
    var bookmarkLine = false
    var purgeMarks = false
    var transparency = true
    var transparencyAlways = false
    var alpha = 150.0
    var reduced = false
    enum SwapMode: String, Codable { case swap, findToReplace, replaceToFind }
    var swapMode = SwapMode.swap

    var findText = ""
    var replaceText = ""
    var filters = ""
    var directory = ""
    var findHistory = SearchHistory()
    var replaceHistory = SearchHistory()
    var filterHistory = SearchHistory()
    var directoryHistory = SearchHistory()

    // Incremental search bar
    var incMatchCase = false
    var incHighlightAll = false
    var incCount = true
    var incAtTop = false

    // Search results panel
    var resultsWrap = false
    var resultsPurge = false

    static func load(from d: UserDefaults) -> FindState {
        d.data(forKey: "findState").flatMap { try? JSONDecoder().decode(FindState.self, from: $0) } ?? FindState()
    }
    func save(to d: UserDefaults) { d.set(try? JSONEncoder().encode(forSaving), forKey: "findState") }

    /// What is kept for the next session: very long entries and boxes (over 2,046 characters) are dropped.
    var forSaving: FindState {
        var s = self
        for kp in [\FindState.findHistory, \.replaceHistory, \.filterHistory, \.directoryHistory] { s[keyPath: kp] = s[keyPath: kp].forSaving }
        if findText.count > SearchHistory.longestSaved { s.findText = "" }
        if replaceText.count > SearchHistory.longestSaved { s.replaceText = "" }
        return s
    }
}
