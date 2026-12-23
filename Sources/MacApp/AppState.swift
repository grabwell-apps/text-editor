import AppKit
import EditorCore

/// App-wide state: settings, the language table, recent files.
final class AppState {
    static let shared = AppState()
    /// TEXT_EDITOR_DEFAULTS_SUITE keeps test runs out of the user's settings.
    let settings = EditorSettings(defaults: ProcessInfo.processInfo.environment["TEXT_EDITOR_DEFAULTS_SUITE"]
        .flatMap { UserDefaults(suiteName: $0) } ?? .standard)
    let catalog = LanguageCatalog.load()
    /// False in test/snapshot runs: nothing is read from or written to the user's session and backups.
    var persistent = true
    var lastDirectory: URL?

    var recent: RecentFiles {
        didSet { if persistent { settings.recentFiles = recent.paths } }
    }

    /// Find window state; saved whenever it changes (only Find-window histories are kept under 2,047 characters).
    var find: FindState {
        didSet { if persistent && find != oldValue { find.save(to: settings.defaults) } }
    }

    private init() {
        ModelSettings.registerDefaults(in: settings.defaults)
        AppFolders.cloud = settings.cloudFolder
        let copied = ModelSettings.copyMissingFiles(into: AppFolders.userData)
        if !copied.isEmpty { DiagnosticLog.detail("config", "copied model files: \(copied.joined(separator: ", "))") }
        recent = RecentFiles(paths: settings.recentFiles, limit: settings.recentFilesLimit)
        find = FindState()
        find = FindState.load(from: settings.defaults)
        applyHistorySize()
    }

    /// Searching › Find history size (hidden in the original): how many entries each Find window history keeps.
    func applyHistorySize() {
        let n = settings.findHistorySize
        guard find.findHistory.limit != n || find.replaceHistory.limit != n else { return }
        var f = find
        for kp in [\FindState.findHistory, \.replaceHistory, \.filterHistory, \.directoryHistory] {
            var h = f[keyPath: kp]; h.limit = n
            h = SearchHistory(items: Array(h.items.prefix(n)), limit: n)
            f[keyPath: kp] = h
        }
        find = f
    }
}
