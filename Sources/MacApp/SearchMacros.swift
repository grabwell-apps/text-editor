import AppKit
import EditorCore

/// Find-window actions in macros: recorded as a snapshot of the settings, replayed with that snapshot.
extension SearchStep {
    init(_ action: Action, state s: FindState, projects: [Bool] = [false, false, false]) {
        self.init(action: action)
        find = s.findText; replace = s.replaceText; options = s.options; directory = s.directory; filters = s.filters
        wrap = s.wrap; backward = s.backward; inSelection = s.inSelection; purge = s.purgeMarks; bookmarkLine = s.bookmarkLine
        subfolders = s.subfolders; hiddenFolders = s.hiddenFolders; self.projects = projects
    }

    /// The Find state with this step's settings (histories and window preferences kept).
    func applied(to base: FindState) -> FindState {
        var s = base
        s.findText = find; s.replaceText = replace; s.options = options; s.directory = directory; s.filters = filters
        s.wrap = wrap; s.backward = backward; s.inSelection = inSelection; s.purgeMarks = purge; s.bookmarkLine = bookmarkLine
        s.subfolders = subfolders; s.hiddenFolders = hiddenFolders
        return s
    }
}

extension SearchController {
    /// Runs a recorded Find-window action with its own settings; the Find window's fields are left as they were.
    func perform(_ step: SearchStep) {
        let app = AppState.shared
        let saved = app.find
        app.find = step.applied(to: saved)
        defer { var back = saved; back.findHistory = app.find.findHistory; back.replaceHistory = app.find.replaceHistory
                back.filterHistory = app.find.filterHistory; back.directoryHistory = app.find.directoryHistory; app.find = back }
        guard step.action == .clearMarks || !step.find.isEmpty else { return }
        switch step.action {
        case .findNext: _ = findNext(backward: step.backward)
        case .findPrevious: _ = findNext(backward: true)
        case .replace: replace()
        case .replaceAll: replaceAll()
        case .count: count()
        case .markAll: markAll()
        case .clearMarks: clearAllMarks()
        case .replaceAllOpen: replaceAllInAllDocuments()
        case .findAllOpen: findAll(allDocuments: true)
        case .findAllCurrent: findAll(allDocuments: false)
        case .findInFiles, .replaceInFiles:
            var isDir: ObjCBool = false
            let path = (step.directory as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return }
            findInFiles(replace: step.action == .replaceInFiles)
        case .findInProjects, .replaceInProjects:
            let files = step.projects.indices.filter { step.projects[$0] }
                .flatMap { main?.panelContent(PanelID.project($0 + 1), as: ProjectPanel.self)?.allFiles ?? [] }
            guard !files.isEmpty else { return }
            findInFiles(replace: step.action == .replaceInProjects, projectFiles: files)
        }
    }
}

extension MacroController {
    /// A Find-window action while recording: one step with its settings; the edits it makes aren't recorded again.
    func record(search action: SearchStep.Action, projects: [Bool] = [false, false, false], _ body: () -> Void) {
        guard isRecording, !isPlaying else { body(); return }
        appendStep(.search(SearchStep(action, state: AppState.shared.find, projects: projects)))
        pauseEditorRecording(body)
    }
}
