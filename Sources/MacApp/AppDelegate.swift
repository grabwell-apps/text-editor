import AppKit
import EditorCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static var shared: AppDelegate { NSApp.delegate as? AppDelegate ?? fallback }
    private static let fallback = AppDelegate()
    /// The first window, which owns the session.
    var controller: MainWindowController!
    /// Windows opened by Move/Open in New Window.
    private(set) var extraControllers: [MainWindowController] = []
    var controllers: [MainWindowController] { [controller].compactMap { $0 } + extraControllers }
    private var pendingOpens: [URL] = []
    private var ready = false
    private var snapshotTimer: Timer?
    private var recentMenuDelegate = RecentMenuDelegate()
    private var windowMenuDelegate = WindowMenuDelegate()
    private var quitChecked = false

    var appName: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Grabwell Text Editor" }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let state = AppState.shared
        DiagnosticLog.detailed = state.settings.diagnosticLogging
        Themes.shared.applyAppearance()
        controller = MainWindowController()
        MenuBuilder.controller = controller
        NSApp.mainMenu = MenuBuilder.mainMenu(appName: appName, recentDelegate: recentMenuDelegate, windowDelegate: windowMenuDelegate)
        Shortcuts.applyMenus()
        if state.persistent && !state.settings.keepMissingRecentFiles { state.recent.dropMissing() }
        // The folders users put their own files in, ready to find in Finder.
        if state.persistent {
            for name in ["themes", "userDefineLangs", "functionList", "autoCompletion"] {
                try? FileManager.default.createDirectory(at: AppFolders.userData.appendingPathComponent(name), withIntermediateDirectories: true)
            }
        }
        LaunchClock.mark("init")
        // Extensions (-noPlugin starts without them).
        ExtensionHost.shared.skipAll = LaunchCommands.startup.noPlugin
        let extensionProblems = ExtensionHost.shared.reload()
        LaunchClock.mark("extensions")
        let options = LaunchCommands.startup
        if state.persistent && state.settings.rememberSession && !LaunchCommands.noSession, let session = Session.read(from: AppFolders.session) {
            controller.restoreLoaded(NppSession.Result(session: session, folders: [], missing: []), manual: false)
        }
        LaunchClock.mark("session")
        // Command-line files and options, then files the system asked to open.
        LaunchCommands.apply(options, launching: true)
        controller.open(pendingOpens)
        pendingOpens = []
        LaunchCommands.listen()
        NSApp.servicesProvider = ServiceProvider.shared
        LaunchClock.mark("arguments")
        if controller.documents.isEmpty { controller.newDocument() }
        // New Document › Always open a new document in addition at startup.
        else if state.settings.newDocumentAtStartup && !controller.documents.allSatisfy({ $0.isUntitled && !$0.isModified }) { controller.newDocument() }
        ready = true
        // -systemtray: start in the menu bar; the window waits there.
        if options.systemTray { MenuBarExtra.shared.startHidden() } else { controller.showWindow(nil) }
        controller.editor.takeFocus()
        // -nosession: only the panels chosen in Preferences › Multi-Instance & Date are remembered.
        if options.noSession { controller.dock.remembered = AppState.shared.settings.panelsRememberedWithoutSession }
        controller.dock.restore()
        reportLoadFailures()
        ExtensionHost.shared.report(extensionProblems)
        offerExtensionUpdates()
        if let m = options.pluginMessage { ExtensionHost.shared.emit("message", text: m) }
        if state.persistent { ConfigWatcher.shared.start() }
        if options.loadingTime { LaunchCommands.showLoadingTime(on: controller.window) }
        if !LaunchCommands.pendingQuickPrint.isEmpty { DispatchQueue.main.async { [weak self] in if let c = self?.controller { LaunchCommands.runQuickPrint(in: c) } } }
        restartSnapshotTimer()
        Updater.checkAtLaunch()
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            (MenuBuilder.controller ?? self?.controller)?.checkDisk()
        }
    }

    /// Periodic backup every N seconds (Backup › session snapshot).
    func restartSnapshotTimer() {
        snapshotTimer?.invalidate()
        let s = AppState.shared.settings
        guard s.sessionSnapshot && s.rememberSession && AppState.shared.persistent && !LaunchCommands.noSession else { return }
        snapshotTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(s.snapshotInterval), repeats: true) { [weak self] _ in
            self?.controller.snapshotTick()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let target = MenuBuilder.controller ?? controller
        MenuBarExtra.shared.restoreForOpen()
        // Multi-Instance › Always multi-instance: files opened from outside go to a new window.
        if ready, AppState.shared.settings.multiInstanceMode == 1 {
            let opened = urls.filter { u in !controllers.contains { c in c.allDocuments.contains { $0.url?.standardizedFileURL == u.standardizedFileURL } } }
            if opened.isEmpty { target?.open(urls); return }
            let w = newWindow()
            w.open(opened)
            w.window?.makeKeyAndOrderFront(nil)
            return
        }
        if ready, let target { target.open(urls); target.window?.makeKeyAndOrderFront(nil) } else { pendingOpens += urls }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if MenuBarExtra.shared.interceptQuit() { return .terminateCancel }
        for c in extraControllers where !c.prepareToQuit() { return .terminateCancel }
        guard controller.confirmProjectsSaved() else { return .terminateCancel }
        guard controller.prepareToQuit() else { return .terminateCancel }
        // Auto-updater "Enable at quit": a short check (and an offer) before quitting.
        if !quitChecked, Updater.checkAtQuit(then: { [weak self] in self?.quitChecked = true; NSApp.reply(toApplicationShouldTerminate: true) }) { return .terminateLater }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) { Themes.shared.saveUDLsNow() }

    /// Theme and UDL files that could not be read: one message (as a sheet, so starting in the background stays there),
    /// naming the line of the problem (row 133@5). Also used when a hand edit breaks a file while the app runs.
    func reportLoadFailures(_ list: [URL]? = nil) {
        let t = Themes.shared
        let files = list ?? (t.store.failed + t.udls.failed)
        guard !files.isEmpty else { return }
        for f in files { DiagnosticLog.error("config", "load \(f.path) failed: \(ConfigCheck.explain(f, kind: Self.kind(of: f)))") }
        if SelfTest.running {
            MainWindowController.testAlerts += files.map { "Load \"\($0.path)\" failed: \(ConfigCheck.explain($0, kind: Self.kind(of: $0)))" }
            return
        }
        guard let w = (MenuBuilder.controller ?? controller)?.window else { return }
        let a = NSAlert()
        a.messageText = files.count == 1 ? "Load \(files[0].lastPathComponent) failed" : L("Some theme or language files failed to load")
        a.informativeText = files.map { "Load \"\($0.path)\" failed: \(ConfigCheck.explain($0, kind: Self.kind(of: $0)))" }.joined(separator: "\n")
        a.beginSheetModal(for: w)
    }

    /// After an app update, extensions that came with the app and have a newer copy in it (rows 171@5, 1.183@1).
    func offerExtensionUpdates() {
        let s = AppState.shared.settings
        guard AppState.shared.persistent else { return }
        let last = s.lastRunVersion
        s.lastRunVersion = AppLinks.version
        guard !last.isEmpty, last != AppLinks.version else { return }
        let bundled = ExtensionsWindow.catalogue
        let updates = ExtensionHost.shared.store.packages().compactMap { i in
            bundled.first { $0.id == i.id && UpdateCheck.isNewer($0.manifest.version, than: i.manifest.version) }.map { (i, $0) }
        }
        guard !updates.isEmpty else { return }
        let list = updates.map { "\($0.0.manifest.name) \($0.0.manifest.version) → \($0.1.manifest.version)" }.joined(separator: "\n")
        guard controller.ask(L("Updates are available for extensions that come with \(appName)."), info: list, buttons: [L("Update"), L("Later")]) == 0 else { return }
        for (_, b) in updates { MainWindowController.installExtension(from: b.folder) }
    }

    static func kind(of url: URL) -> String { url.path.contains("userDefineLang") ? "user language" : "theme" }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if MenuBarExtra.shared.hidden { MenuBarExtra.shared.restore() } else { controller.window?.makeKeyAndOrderFront(nil) }
        return true
    }

    /// A new, empty window (not part of the session).
    func newWindow() -> MainWindowController {
        let c = MainWindowController(secondary: true)
        extraControllers.append(c)
        c.newDocument()
        if let last = (NSApp.keyWindow ?? controller?.window) { c.window?.setFrameTopLeftPoint(NSPoint(x: last.frame.minX + 30, y: last.frame.maxY - 30)) }
        c.showWindow(nil)
        return c
    }

    func windowClosed(_ c: MainWindowController) {
        extraControllers.removeAll { $0 === c }
    }

    @objc func showAbout(_ sender: Any?) {
        // An easter-egg name selected in the editor is typed out instead (our own quotes).
        if AppState.shared.settings.easterEggs, let c = MenuBuilder.controller ?? controller, case let r = c.editor.selectionRange, r.count > 0, r.count < 100, case let sel = c.editor.textRange(r), let quote = EasterEggs.quote(sel.trimmingCharacters(in: .whitespaces)) {
            GhostTyper.start(quote, in: c, delay: LaunchOptions.ghostDelay(speed: 2), language: nil)
            return
        }
        var options: [NSApplication.AboutPanelOptionKey: Any] = [:]
        if let notice = Self.thirdPartyNotices() {
            options[.credits] = NSAttributedString(string: notice, attributes: [.font: NSFont.systemFont(ofSize: 10),
                                                                                .foregroundColor: NSColor.labelColor])
        }
        NSApp.orderFrontStandardAboutPanel(options: options)
    }

    /// Licence notices for the third-party code (Scintilla, Lexilla, SciTE property data).
    static func thirdPartyNotices() -> String? {
        var candidates: [URL] = []
        if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent("ThirdPartyNotices.txt")) }
        // Source tree (tests, `swift run`): debug builds only, so a release app carries no build-machine paths.
        #if DEBUG
        candidates.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/ThirdPartyNotices.txt").standardizedFileURL)
        #endif
        return candidates.lazy.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.first
    }
}

final class RecentMenuDelegate: NSObject, NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) { MenuBuilder.fillRecentMenu(menu); Shortcuts.apply(toFilled: menu) }
}
final class WindowMenuDelegate: NSObject, NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) { MenuBuilder.fillWindowMenu(menu); Shortcuts.apply(toFilled: menu) }
}
