import Foundation

/// A Find-window action recorded in a macro, with a snapshot of every setting it used (Notepad++ records the same:
/// only an actual action is recorded, never option changes, and the texts are fixed in the macro).
public struct SearchStep: Codable, Equatable, Sendable {
    public enum Action: String, Codable, Sendable, CaseIterable {
        case findNext, findPrevious, replace, replaceAll, count, markAll, clearMarks,
             replaceAllOpen, findAllOpen, findAllCurrent, findInFiles, replaceInFiles, findInProjects, replaceInProjects
    }
    public var action: Action
    public var find = ""
    public var replace = ""
    public var options = SearchOptions()
    public var directory = ""
    public var filters = ""
    public var wrap = true
    public var backward = false
    public var inSelection = false
    public var purge = false
    public var bookmarkLine = false
    public var subfolders = true
    public var hiddenFolders = false
    /// Find All / Replace in Projects: which Project Panels (1–3).
    public var projects = [false, false, false]

    public init(action: Action) { self.action = action }

    /// Notepad++'s action numbers (the "1701" message in its macro files, as its manual documents them).
    static let nppActions: [Int: Action] = [1: .findNext, 1608: .replace, 1609: .replaceAll, 1614: .count, 1615: .markAll,
                                            1633: .clearMarks, 1635: .replaceAllOpen, 1636: .findAllOpen, 1641: .findAllCurrent,
                                            1656: .findInFiles, 1660: .replaceInFiles, 1665: .replaceInProjects, 1666: .findInProjects]

    /// One Notepad++ search sequence (1700 start, 1601 find text, 1625 mode, 1602 replace text, 1653 directory,
    /// 1652 filters, 1702 option bits, 1701 action). nil when the action isn't one we know.
    public static func fromNpp(_ messages: [(message: Int, lParam: Int, text: String)]) -> SearchStep? {
        guard let act = messages.last(where: { $0.message == 1701 }), let action = nppActions[act.lParam] else { return nil }
        var s = SearchStep(action: action)
        var backwardUnset = true
        for m in messages {
            switch m.message {
            case 1601: s.find = m.text
            case 1602: s.replace = m.text
            case 1625: s.options.mode = [0: .normal, 1: .extended, 2: .regex][m.lParam] ?? .normal
            case 1653: s.directory = m.text
            case 1652: s.filters = m.text
            case 1702:
                let b = m.lParam
                s.options.wholeWord = b & 1 != 0; s.options.matchCase = b & 2 != 0; s.purge = b & 4 != 0
                s.bookmarkLine = b & 16 != 0; s.subfolders = b & 32 != 0; s.hiddenFolders = b & 64 != 0
                s.options.dotMatchesNewline = b & 1024 != 0
                if action == .findInProjects || action == .replaceInProjects {
                    s.projects = [b & 128 != 0, b & 256 != 0, b & 512 != 0]
                } else {
                    // Bit 512 set means the search goes forward.
                    s.inSelection = b & 128 != 0; s.wrap = b & 256 != 0; s.backward = b & 512 == 0
                    backwardUnset = false
                }
            default: break
            }
        }
        if backwardUnset { s.backward = false }
        if s.backward && action == .findNext { s.action = .findPrevious; s.backward = false }
        return s
    }
}
