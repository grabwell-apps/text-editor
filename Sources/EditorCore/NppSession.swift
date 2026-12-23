import CoreFoundation
import Foundation

/// Reads a Notepad++ session file (File › Save Session… or its automatic session.xml) so users moving to the Mac
/// can open theirs: the open files of both views, the active tab and view, caret and selection, scroll position,
/// language, character set, read-only, pinned, tab colour, right-to-left, bookmarks, folds and the Folder as
/// Workspace folders. The format is the user's own file; nothing of Notepad++ is copied.
public enum NppSession {
    public struct Result: Equatable {
        public var session: Session
        /// Folder as Workspace roots stored with the session.
        public var folders: [String]
        /// Files named in the session that aren't on this Mac (Windows paths, moved files, unsaved tabs whose backup
        /// is missing), in session order. Missing files are still in `session` (as with our own sessions).
        public var missing: [String]
        public init(session: Session, folders: [String] = [], missing: [String] = []) {
            self.session = session; self.folders = folders; self.missing = missing
        }
    }

    public enum Failure: Error, Equatable { case notASession }

    /// Whether the data looks like a Notepad++ session (an XML file with NotepadPlus › Session).
    public static func looks(like data: Data) -> Bool {
        let head = String(decoding: data.prefix(4096), as: UTF8.self)
        return head.contains("<NotepadPlus") && head.contains("<Session")
    }

    /// A Windows path as the Mac sees it: Wine's Z: drive is the Mac's root ("Z:\Users\me\a.txt" → "/Users/me/a.txt");
    /// the long-path prefix "\\?\" is dropped. Other drives stay as written (they don't exist here).
    public static func macPath(_ path: String) -> String {
        var p = path
        if p.hasPrefix("\\\\?\\") { p.removeFirst(4) }
        if p.count >= 3, p.prefix(1).uppercased() == "Z", p.dropFirst().hasPrefix(":\\") || p.dropFirst().hasPrefix(":/") {
            return "/" + p.dropFirst(3).replacingOccurrences(of: "\\", with: "/")
        }
        return p
    }

    /// The character set of a Windows code page ("encoding" attribute; -1 means Unicode, detected when opening).
    public static func encoding(codePage: Int) -> TextEncoding? {
        guard codePage > 0 else { return nil }
        let cf = CFStringConvertWindowsCodepageToEncoding(UInt32(codePage))
        guard cf != kCFStringEncodingInvalidId else { return nil }
        // The Encoding menu's own name for it when it has one ("shift_jis" rather than "cp932").
        if let known = CharacterSets.all.first(where: { ([$0.iana] + $0.aliases).contains { CFStringConvertIANACharSetNameToEncoding($0 as CFString) == cf } }) { return .charset(known.iana) }
        guard let iana = CFStringConvertEncodingToIANACharSetName(cf) as String? else { return nil }
        return .charset(iana.lowercased())
    }

    /// `languageID` turns Notepad++'s language name ("C++", "Python", "Normal Text", a UDL's name) into ours, or nil
    /// to let the file's extension decide. `exists` checks a file (tests replace it).
    public static func parse(_ data: Data, languageID: (String) -> String?,
                             exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) throws -> Result {
        guard let doc = try? XMLDocument(data: data, options: []), let root = doc.rootElement(), root.name == "NotepadPlus",
              let s = root.elements(forName: "Session").first else { throw Failure.notASession }
        func attr(_ e: XMLElement, _ n: String) -> String? { e.attribute(forName: n)?.stringValue }
        func int(_ e: XMLElement, _ n: String, _ d: Int = 0) -> Int { attr(e, n).flatMap { Int($0) } ?? d }
        func yes(_ e: XMLElement, _ n: String) -> Bool { attr(e, n)?.lowercased() == "yes" }

        var missing: [String] = []
        func entries(_ view: XMLElement?) -> ([Session.Entry], Int) {
            guard let view else { return ([], 0) }
            let active = int(view, "activeIndex", 0)
            var out: [Session.Entry] = [], activeOut = 0
            for (i, f) in view.elements(forName: "File").enumerated() {
                guard let name = attr(f, "filename"), !name.isEmpty else { continue }
                let path = macPath(name)
                let backup = attr(f, "backupFilePath").map(macPath).flatMap { $0.isEmpty ? nil : $0 }
                let hasBackup = backup.map(exists) ?? false
                let untitled = !path.contains("/") && !path.contains("\\")
                // Missing files stay in the session (the app may open placeholders for them); unsaved tabs need their backup.
                if untitled && !hasBackup { missing.append(name); continue }
                if !untitled && !exists(path) && !hasBackup { missing.append(name) }
                if i == active { activeOut = out.count }
                let enc = encoding(codePage: int(f, "encoding", -1))
                let start = max(0, int(f, "startPos")), end = max(0, int(f, "endPos"))
                var e = Session.Entry(path: untitled ? nil : path, untitledName: untitled ? name : nil, backupPath: hasBackup ? backup : nil,
                                      encoding: enc ?? .utf8, lineEnding: .lf,
                                      languageID: attr(f, "lang").flatMap(languageID) ?? "",
                                      caret: end, anchor: start, firstVisibleLine: max(0, int(f, "firstVisibleLine")), readOnly: yes(f, "userReadOnly"))
                if enc == nil { e.detectEncoding = true }
                if yes(f, "tabPinned") { e.pinned = true }
                let colour = int(f, "tabColourId", -1)
                if (0...4).contains(colour) { e.tabColor = colour + 1 }
                if yes(f, "RTL") { e.rightToLeft = true }
                let marks = f.elements(forName: "Mark").compactMap { attr($0, "line").flatMap { Int($0) } }.filter { $0 >= 0 }
                if !marks.isEmpty { e.bookmarks = marks }
                let folds = f.elements(forName: "Fold").compactMap { attr($0, "line").flatMap { Int($0) } }.filter { $0 >= 0 }
                if !folds.isEmpty { e.folds = folds }
                out.append(e)
            }
            return (out, activeOut)
        }
        let (main, mainActive) = entries(s.elements(forName: "mainView").first)
        let (sub, subActive) = entries(s.elements(forName: "subView").first)
        let view = int(s, "activeView", 0)
        let folders = (s.elements(forName: "FileBrowser").first?.elements(forName: "root") ?? [])
            .compactMap { attr($0, "foldername").map(macPath) }.filter { !$0.isEmpty }
        let session = Session(entries: main, activeIndex: mainActive, subEntries: sub.isEmpty ? nil : sub,
                              subActiveIndex: sub.isEmpty ? nil : subActive, activeView: sub.isEmpty ? nil : (view == 1 ? 1 : 0))
        return Result(session: session, folders: folders.filter(exists), missing: missing + folders.filter { !exists($0) })
    }
}
