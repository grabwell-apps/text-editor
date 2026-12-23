import AppKit
import EditorCore

/// Loading session files: our own (JSON) and Notepad++'s (XML), from File › Load Session…, a file with the session
/// extension, -openSession, or the automatic session at launch.
extension MainWindowController {
    /// Notepad++'s language name ("C++", "Normal Text", a user-defined language's name) as our language id.
    func languageID(nppName name: String) -> String? {
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        if n.isEmpty || n == "normal text" { return n.isEmpty ? nil : "normal" }
        let all = app.catalog.userLanguages + app.catalog.languages
        return all.first { $0.name.lowercased() == n || $0.id.lowercased() == n }?.id
    }

    /// Loads a session file into this window (or a new one under Multi-Instance › one window per session).
    @discardableResult
    func loadSessionFile(_ url: URL, allowNewWindow: Bool = true) -> Bool {
        guard let result = Session.load(from: url, languageID: { self.languageID(nppName: $0) }) else {
            alert(L("Could not Load Session\n\nSession file is either corrupted or not valid.")); return false
        }
        let target = allowNewWindow && settings.multiInstanceMode == 2 ? AppDelegate.shared.newWindow() : self
        if target !== self { target.sessionFile = url }
        target.restoreLoaded(result, manual: true)
        return true
    }

    /// Files in the session that aren't on disk (and have no unsaved-text backup).
    static func missingFiles(in s: Session) -> [String] {
        (s.entries + (s.subEntries ?? [])).filter { e in
            e.backupPath == nil && e.path.map { !FileManager.default.fileExists(atPath: $0) } == true
        }.compactMap(\.path)
    }

    /// Restores a loaded session. Missing files: placeholders when Backup › Remember inaccessible files is on (after
    /// asking), otherwise they're left out, and a session loaded by hand says which.
    func restoreLoaded(_ r: NppSession.Result, manual: Bool) {
        let files = Self.missingFiles(in: r.session)
        var placeholders = false
        if settings.rememberInaccessibleFiles && !files.isEmpty && !SelfTest.running {
            let note = manual ? L("If you don't create them, or close them later, those files are left out of this session when it is saved again.")
                : L("If you don't create them, or close them later, those files are left out of the session when \(AppFolders.appName) quits. Make a copy of the session file first if you want to keep it as it is.")
            placeholders = ask(L("Some files from your \(manual ? "manually saved " : "")session are inaccessible. They can be opened as empty, read-only documents (placeholders)."),
                               info: L("Would you like to create those placeholders?\n\n") + note, buttons: [L("Create Placeholders"), L("Leave Them Out")]) == 0
        } else if SelfTest.running {
            placeholders = settings.rememberInaccessibleFiles
        }
        restore(r.session, placeholders: placeholders)
        for f in r.folders { addWorkspaceFolder(URL(fileURLWithPath: f)) }
        lastMissingFromSession = placeholders ? r.missing.filter { !files.contains(NppSession.macPath($0)) } : r.missing
        let report = lastMissingFromSession
        guard manual, !report.isEmpty, !SelfTest.running else { return }
        let shown = report.prefix(12).joined(separator: "\n") + (report.count > 12 ? "\n… and \(report.count - 12) more" : "")
        alert(report.count == 1 ? "1 file from the session wasn't found and was left out." : "\(report.count) files from the session weren't found and were left out.",
              info: shown)
    }
}
