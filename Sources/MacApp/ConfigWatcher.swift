import AppKit
import CoreServices
import EditorCore

/// Watches the settings folder (row 95@5): when a theme, a user language or keyBindings.json is changed by hand,
/// The app picks it up half a second later instead of at the next launch, and overwrites nothing. Files that don't
/// read are named, with the line of the problem, in one message. contextMenu.xml and the macro and Run files are
/// read each time they're used, so they need no watching. The extensions folder is watched too.
final class ConfigWatcher {
    static let shared = ConfigWatcher()
    enum Group: String, CaseIterable { case themes, languages, keys, extensions }

    /// Wait after the last change before reloading (editors often write a file in several steps).
    static var delay: TimeInterval = 0.5
    private var stream: FSEventStreamRef?
    private var pending: DispatchWorkItem?
    private var signatures: [Group: String] = [:]
    private var reportedFailures: Set<URL> = []
    /// What the last check reloaded (tests).
    private(set) var lastReloaded: [Group] = []
    var isRunning: Bool { stream != nil }

    private var folder: URL { AppFolders.userData }

    func files(_ g: Group) -> [URL] {
        let fm = FileManager.default
        func list(_ dir: URL, _ exts: Set<String>) -> [URL] {
            ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { exts.contains($0.pathExtension.lowercased()) }
        }
        switch g {
        case .themes: return list(folder.appendingPathComponent("themes"), ["xml", "json"])
        case .languages: return [folder.appendingPathComponent("userDefineLang.xml")] + list(folder.appendingPathComponent("userDefineLangs"), ["xml"])
        case .keys: return [Shortcuts.fileURL]
        case .extensions: return []
        }
    }

    /// Names, sizes and dates of a group's files: a change in any of them means a reload.
    func signature(_ g: Group) -> String {
        if g == .extensions { return ExtensionHost.shared.store.signature() }
        return files(g).sorted { $0.path < $1.path }.map { u -> String in
            guard let a = try? FileManager.default.attributesOfItem(atPath: u.path) else { return "\(u.lastPathComponent):-" }
            let date = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(u.lastPathComponent):\((a[.size] as? NSNumber)?.intValue ?? 0):\(date)"
        }.joined(separator: "|")
    }

    /// Starts watching (persistent settings only); the current files count as already loaded.
    func start() {
        guard stream == nil else { return }
        for g in Group.allCases { signatures[g] = signature(g) }
        reportedFailures = Set(Themes.shared.store.failed + Themes.shared.udls.failed)
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<ConfigWatcher>.fromOpaque(info).takeUnretainedValue().changed()
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let s = FSEventStreamCreate(nil, callback, &ctx, [folder.path] as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2, flags) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        FSEventStreamStart(s)
        stream = s
    }

    func stop() {
        pending?.cancel(); pending = nil
        guard let s = stream else { return }
        FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s)
        stream = nil
    }

    private func changed() {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.check() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.delay, execute: w)
    }

    /// Reloads each group whose files changed since the last look. Returns the groups reloaded.
    @discardableResult
    func check() -> [Group] {
        var reloaded: [Group] = []
        for g in Group.allCases {
            let sig = signature(g)
            guard sig != signatures[g] else { continue }
            signatures[g] = sig
            if reload(g) { reloaded.append(g) }
        }
        lastReloaded = reloaded
        if !reloaded.isEmpty { DiagnosticLog.detail("config", "reloaded \(reloaded.map(\.rawValue).joined(separator: ", ")) after a change on disk") }
        reportNewFailures()
        return reloaded
    }

    /// Returns false when the files changed but say the same as what's loaded (such as our own save).
    private func reload(_ g: Group) -> Bool {
        let themes = Themes.shared
        switch g {
        case .themes:
            themes.reloadThemes()
            return true
        case .languages:
            let before = themes.udls.languages
            themes.udls.reload()
            guard themes.udls.languages != before else { return false }
            themes.udlsChanged(save: false)
            return true
        case .keys:
            let file = KeyBindingFile.read(from: Shortcuts.fileURL) ?? KeyBindingFile()
            guard file != Shortcuts.file else { return false }
            Shortcuts.file = file
            Shortcuts.applyMenus()
            Shortcuts.applyEditors()
            return true
        case .extensions:
            // An extension folder added, removed or edited by hand (row 146@5) loads, unloads or reloads.
            let host = ExtensionHost.shared
            host.report(host.reload())
            return true
        }
    }

    /// A hand edit that broke a file: named once, with the line of the problem.
    private func reportNewFailures() {
        let failed = Themes.shared.store.failed + Themes.shared.udls.failed
        let new = failed.filter { !reportedFailures.contains($0) }
        reportedFailures = Set(failed)
        guard !new.isEmpty else { return }
        AppDelegate.shared.reportLoadFailures(new)
    }
}
