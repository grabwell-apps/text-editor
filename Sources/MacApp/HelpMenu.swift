import AppKit
import EditorCore

/// Web addresses from branding.env (written into Info.plist by scripts/build-app.sh). Empty: the item is left out.
enum AppLinks {
    static func info(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
    static var version: String { info("CFBundleShortVersionString") ?? "0.0.0" }

    /// (Help menu title, Info.plist key), in Notepad++'s order: home, project page, manual, forum.
    static var items: [(title: String, key: String)] {
        let app = AppFolders.appName
        return [("\(app) Home", "AppHomePage"), ("\(app) Source Code", "AppSourcePage"),
                ("\(app) Online Manual", "AppManualPage"), ("\(app) Community (Forum)", "AppForumPage")]
    }
    static func url(_ key: String) -> URL? { UpdateCheck.webURL(info(key)) }
    static var configured: [(title: String, key: String)] { items.filter { url($0.key) != nil } }
}

/// Check for Updates…: the feed in branding.env (UPDATE_FEED_URL), the automatic check at launch or at quit
/// (Settings › MISC. › Auto-updater) at most every `updateCheckDays` days (15, as in Notepad++).
enum Updater {
    enum Outcome: Equatable {
        case notConfigured
        case upToDate(current: String, page: URL?)
        case available(AppUpdate, current: String)
        case skipped(AppUpdate)
        case failed(String)
    }

    static var feed: URL? { UpdateCheck.webURL(AppLinks.info("AppUpdateFeed")) }
    private(set) static var checking = false

    /// What the check found, as the user should hear it. Automatic checks stay quiet about everything but a new
    /// version the user hasn't skipped.
    static func outcome(of update: AppUpdate, current: String, userInitiated: Bool, skipped: String) -> Outcome {
        guard UpdateCheck.isNewer(update.version, than: current) else { return .upToDate(current: current, page: update.page) }
        if !userInitiated && skipped == update.version { return .skipped(update) }
        return .available(update, current: current)
    }

    /// Asks the feed for the newest version; `present` gets the outcome (the real app shows it, tests record it).
    static func check(userInitiated: Bool, feed: URL? = Updater.feed, current: String = AppLinks.version, timeout: TimeInterval = 20,
                      present: @escaping (Outcome, Bool) -> Void = { show($0, userInitiated: $1) }, done: (() -> Void)? = nil) {
        guard let feed else { present(.notConfigured, userInitiated); done?(); return }
        guard !checking else { done?(); return }
        checking = true
        Task { @MainActor in
            defer { checking = false; done?() }
            do {
                let update = try await UpdateCheck.fetch(feed, timeout: timeout)
                AppState.shared.settings.lastUpdateCheck = Date().timeIntervalSince1970
                present(outcome(of: update, current: current, userInitiated: userInitiated, skipped: AppState.shared.settings.skippedVersion), userInitiated)
            } catch {
                DiagnosticLog.error("update", "check of \(feed.absoluteString) failed: \(error.localizedDescription)")
                present(.failed(error.localizedDescription), userInitiated)
            }
        }
    }

    /// Whether the automatic check for this moment (1 launch, 2 quit) should run now.
    static func automaticCheckDue(mode: Int) -> Bool {
        let s = AppState.shared.settings
        guard AppState.shared.persistent, feed != nil, s.autoUpdateMode == mode else { return false }
        return UpdateCheck.isDue(last: s.lastUpdateCheck > 0 ? Date(timeIntervalSince1970: s.lastUpdateCheck) : nil, days: s.updateCheckDays)
    }

    static func checkAtLaunch() {
        guard automaticCheckDue(mode: 1) else { return }
        // A little after launch, so opening files comes first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { check(userInitiated: false) }
    }

    /// At quit (Auto-updater: Enable at quit): a short check, an offer if there's something new, then quit.
    /// Returns false when no check is due (quit straight away).
    static func checkAtQuit(then finish: @escaping () -> Void) -> Bool {
        guard automaticCheckDue(mode: 2) else { return false }
        check(userInitiated: false, timeout: 8, present: { outcome, _ in
            if case .available = outcome { show(outcome, userInitiated: false, modal: true) }
        }, done: finish)
        return true
    }

    // MARK: Messages

    static func show(_ outcome: Outcome, userInitiated: Bool, modal: Bool = false) {
        guard let alert = alert(for: outcome, userInitiated: userInitiated) else { return }
        let settings = AppState.shared.settings
        let handle: (NSApplication.ModalResponse) -> Void = { r in
            switch outcome {
            case .available(let update, _):
                // The suppression box is "Check for updates automatically" (Notepad++'s Never turns the auto-updater off).
                if alert.suppressionButton?.state == .off { settings.autoUpdateMode = 0 }
                else if settings.autoUpdateMode == 0 { settings.autoUpdateMode = 1 }
                switch r {
                case .alertFirstButtonReturn: if let u = update.download ?? update.page { SystemOpen.open(u) }
                case .alertThirdButtonReturn: settings.skippedVersion = update.version
                default: break
                }
            case .upToDate(_, let page):
                if r == .alertSecondButtonReturn, let page { SystemOpen.open(page) }
            default: break
            }
        }
        // An automatic check shows its offer on the window, so it never pulls the app forward.
        if !modal, !userInitiated, let w = MenuBuilder.controller?.window ?? AppDelegate.shared.controller?.window, w.isVisible {
            alert.beginSheetModal(for: w, completionHandler: handle)
        } else {
            handle(alert.runModal())
        }
    }

    static func alert(for outcome: Outcome, userInitiated: Bool) -> NSAlert? {
        let app = AppFolders.appName
        let a = NSAlert()
        switch outcome {
        case .notConfigured:
            guard userInitiated else { return nil }
            a.messageText = L("Updates aren't set up for this copy")
            a.informativeText = L("Its build has no update address. Set UPDATE_FEED_URL in branding.env (a small JSON file or a GitHub release) and build again.")
        case .upToDate(let current, let page):
            guard userInitiated else { return nil }
            a.messageText = L("You're up to date")
            a.informativeText = L("\(app) \(current) is the newest version available.")
            a.addButton(withTitle: L("OK"))
            if page != nil { a.addButton(withTitle: L("Release Notes")) }
        case .available(let update, let current):
            a.messageText = L("\(app) \(update.plainVersion) is available")
            let notes = update.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            a.informativeText = L("You have \(current). Download the new version now?")
                + (notes.isEmpty ? "" : "\n\n" + (notes.count > 700 ? notes.prefix(700) + "…" : notes))
                + (update.download != nil ? "\n\nIt downloads in your browser; open it and replace \(app) in Applications. Your settings stay as they are." : "")
            a.addButton(withTitle: update.download != nil ? "Download" : L("Open Release Page"))
            a.addButton(withTitle: L("Later"))
            a.addButton(withTitle: L("Skip This Version"))
            a.showsSuppressionButton = true
            a.suppressionButton?.title = L("Check for updates automatically")
            a.suppressionButton?.state = AppState.shared.settings.autoUpdateMode == 0 ? .off : .on
        case .skipped:
            return nil
        case .failed(let why):
            guard userInitiated else { return nil }
            a.messageText = L("Couldn't check for updates")
            a.informativeText = why
        }
        return a
    }
}

/// Help › Debug Info…: facts about this copy and this Mac for bug reports.
enum DebugInfo {
    static var libraries: String {
        if let s = AppLinks.info("AppLibraries"), !s.isEmpty { return s }
        // Run from the build folder (tests): read the vendored versions. Debug builds only, so a release app carries
        // no build-machine paths (build-app.sh records the versions in Info.plist instead).
        #if DEBUG
        let vendor = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Vendor").standardizedFileURL
        #else
        let vendor = Bundle.main.bundleURL
        #endif
        func v(_ dir: String) -> String {
            let raw = (try? String(contentsOf: vendor.appendingPathComponent("\(dir)/version.txt"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return raw.count == 3 && raw.allSatisfy(\.isNumber) ? raw.map(String.init).joined(separator: ".") : "?"
        }
        let boost = (try? String(contentsOf: vendor.appendingPathComponent("boost-regex/version.txt"), encoding: .utf8))?
            .split(separator: " ").first.map { $0.replacingOccurrences(of: "boost-", with: "") } ?? "?"
        return "Scintilla \(v("scintilla")), Lexilla \(v("lexilla")), Boost.Regex \(boost)"
    }

    static func text() -> String {
        let s = AppState.shared.settings
        let p = ProcessInfo.processInfo
        var lines: [String] = []
        func add(_ k: String, _ v: String) { lines.append("\(k) : \(v)") }
        #if arch(arm64)
        let arch = "Apple silicon (arm64)"
        #else
        let arch = "Intel (x86_64)" + (translated() ? ", under Rosetta" : "")
        #endif
        #if DEBUG
        let build = "debug"
        #else
        let build = "release"
        #endif
        lines.append("\(AppFolders.appName) \(AppLinks.version) (\(arch), \(build) build)")
        add(L("Built with"), "Swift, \(libraries)")
        add("Path", Bundle.main.bundlePath)
        add(L("Command line"), p.arguments.dropFirst().joined(separator: " ").ifEmpty("(none)"))
        add(L("Settings folder"), AppFolders.root.path + (p.environment["TEXT_EDITOR_SUPPORT_DIR"] != nil ? " (chosen with -settingsDir or the environment)" : ""))
        add(L("Log folder"), DiagnosticLog.folder.path + (AppState.shared.settings.diagnosticLogging ? " (diagnostic log on)" : ""))
        add(L("Settings on cloud"), AppFolders.cloud.ifEmpty("OFF"))
        add("Session", !s.rememberSession ? "not remembered" : LaunchCommands.noSession ? "not used (-nosession)" : "remembered")
        add(L("Periodic backup"), s.sessionSnapshot && s.rememberSession ? "ON, every \(s.snapshotInterval) s" : "OFF")
        add("Multi-instance", ["one window", "new window for files from outside", "one window per session"][min(2, max(0, s.multiInstanceMode))])
        add("File status auto-detection", [0: "disabled", 1: "current file", 2: "all opened files"][s.fileChangeDetection] ?? "\(s.fileChangeDetection)")
        add("Appearance", "\(Themes.shared.currentTheme.isDark ? "dark" : "light") (themes: \(s.lightTheme) / \(s.darkTheme))")
        add("Updates", (Updater.feed == nil ? "no update address in this build" : "feed set") + ", automatic check " + ["off", "at launch", "at quit"][s.autoUpdateMode])
        add("Extensions", "none (Notepad++'s plugin features are built in)")
        lines.append("")
        add("macOS", p.operatingSystemVersionString)
        add(L("Mac model"), sysctl("hw.model"))
        add("Memory", ByteCountFormatter.string(fromByteCount: Int64(p.physicalMemory), countStyle: .memory))
        for (n, screen) in NSScreen.screens.enumerated() {
            let size = screen.frame.size, scale = screen.backingScaleFactor
            add("Display \(n + 1)", "\(screen.localizedName): \(Int(size.width))×\(Int(size.height)) points, scale \(scale.formatted())×")
        }
        add("Language", (Locale.preferredLanguages.first ?? Locale.current.identifier) + ", region \(Locale.current.region?.identifier ?? "?")")
        return lines.joined(separator: "\n")
    }

    private static func sysctl(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "?" }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return "?" }
        return String(cString: buf)
    }

    private static func translated() -> Bool {
        var v: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname("sysctl.proc_translated", &v, &size, nil, 0) == 0 && v == 1
    }
}

private extension String {
    func ifEmpty(_ other: String) -> String { isEmpty ? other : self }
}

final class DebugInfoWindow: NSWindowController {
    static let shared = DebugInfoWindow()
    private var handlers: [UI.Handler] = []
    private(set) var textView: NSTextView!
    /// Tests use a private pasteboard.
    static var pasteboard = NSPasteboard.general

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 440), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        w.title = L("Debug Info")
        w.contentMinSize = NSSize(width: 420, height: 260)
        w.isReleasedWhenClosed = false
        super.init(window: w)
        let (scroll, text) = UI.textBox(height: 300)
        scroll.constraints.filter { $0.firstAttribute == .height && $0.secondItem == nil }.forEach { $0.isActive = false }
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
        text.isEditable = false
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        textView = text
        let copy = UI.button(L("Copy debug info to clipboard"), &handlers) { [weak self] _ in
            let pb = DebugInfoWindow.pasteboard
            pb.clearContents(); pb.setString(self?.textView.string ?? "", forType: .string)
        }
        let ok = UI.button(L("OK"), &handlers) { [weak self] _ in self?.window?.performClose(nil) }
        ok.keyEquivalent = "\r"
        let spacer = NSView(); spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let bar = UI.row([copy, spacer, ok])
        let content = w.contentView!
        for v in [scroll, bar] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v) }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            bar.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 10),
            bar.leadingAnchor.constraint(equalTo: scroll.leadingAnchor), bar.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Refreshed each time it opens (displays and settings change).
    func show() {
        textView.string = DebugInfo.text()
        if window?.isVisible != true { window?.center() }
        showWindow(nil)
    }
}

extension MainWindowController {
    @objc func showDebugInfo(_ sender: Any?) { DebugInfoWindow.shared.show() }
    @objc func openHelpLink(_ sender: NSMenuItem) {
        if let key = sender.representedObject as? String, let u = AppLinks.url(key) { SystemOpen.open(u) }
    }
}

extension AppDelegate {
    @objc func checkForUpdates(_ sender: Any?) { Updater.check(userInitiated: true) }
}
