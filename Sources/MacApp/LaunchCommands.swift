import AppKit
import ScintillaKit
import EditorCore

/// Start-up timings for -loadingTime.
enum LaunchClock {
    static let start = Date()
    static var marks: [(String, Date)] = []
    static func mark(_ name: String) { marks.append((name, Date())) }
    static func format(_ t: TimeInterval) -> String {
        let ms = Int((t * 1000).rounded())
        return String(format: "%02d:%02d:%02d.%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    }
}

/// Command-line options: the tool's side (`--cli`) and the app's side (at launch, or sent to the running app).
enum LaunchCommands {
    /// The options the app started with.
    static var startup = LaunchOptions()
    /// -nosession, and -quickPrint (which prints and quits without touching the session).
    static var noSession: Bool { startup.noSession || startup.quickPrint }
    static var monitorAll = false
    static var fullReadOnly = false
    static var savingForbidden = false
    static var titleSuffix = ""
    /// Files named with -quickPrint, printed once the window is ready.
    static var pendingQuickPrint: [String] = []

    static var commandName: String { Bundle.main.object(forInfoDictionaryKey: "AppCommandName") as? String ?? "gtext" }
    static var usage: String { LaunchOptions.usage(command: commandName) }
    static var notification: Notification.Name { .init((Bundle.main.bundleIdentifier ?? "app.grabwell.text-editor") + ".commandLine") }
    static var toolPath: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/bin/\(commandName)").path }

    // MARK: The tool

    /// `--cli args…`: hands the arguments to the running app, or starts it with them.
    static func runClient(_ args: [String]) -> Int32 {
        let o = LaunchOptions.parse(args)
        if o.help { print(usage); return 0 }
        guard let bid = Bundle.main.bundleIdentifier, Bundle.main.bundleURL.pathExtension == "app" else {
            FileHandle.standardError.write(L("The command-line tool works from inside the app bundle.\n").data(using: .utf8)!); return 1
        }
        let abs = LaunchOptions.absolutized(args, cwd: FileManager.default.currentDirectoryPath)
        let activate = ProcessInfo.processInfo.environment["TEXT_EDITOR_NO_ACTIVATE"] == nil
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bid).first(where: { $0.processIdentifier != getpid() }) {
            DistributedNotificationCenter.default().postNotificationName(notification, object: nil, userInfo: ["args": abs], deliverImmediately: true)
            if activate { running.activate() }
            return 0
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.arguments = abs
        cfg.activates = activate
        cfg.createsNewApplicationInstance = true  // this tool process counts as a running copy of the app
        var failure: Error?, done = false
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: cfg) { _, e in failure = e; done = true }
        let limit = Date().addingTimeInterval(30)
        while !done && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        if let failure { FileHandle.standardError.write("Cannot start \(AppFolders.appName): \(failure.localizedDescription)\n".data(using: .utf8)!); return 1 }
        return 0
    }

    /// Before anything reads the settings: -settingsDir points the support folder and the settings file elsewhere.
    static func prepare(_ args: [String]) {
        startup = LaunchOptions.parse(args)
        if let d = startup.settingsDir {
            let dir = startup.absolute(d)
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            setenv("TEXT_EDITOR_SUPPORT_DIR", dir, 1)
            setenv("TEXT_EDITOR_DEFAULTS_SUITE", (dir as NSString).appendingPathComponent("settings"), 1)
        }
        fullReadOnly = startup.fullReadOnly
        savingForbidden = startup.savingForbidden
        monitorAll = startup.monitorAll
        titleSuffix = startup.titleAdd.map { " - " + $0 } ?? ""
    }

    /// The running app listens for the tool.
    static func listen() {
        DistributedNotificationCenter.default().addObserver(forName: notification, object: nil, queue: .main) { n in
            guard let args = n.userInfo?["args"] as? [String] else { return }
            apply(LaunchOptions.parse(args), launching: false)
        }
    }

    // MARK: Applying

    /// Opens what the options name and applies the rest. At launch the session is already restored; for a running
    /// app the options act on the front window (-multiInst: a new window). Start-up-only options (-nosession,
    /// -settingsDir, -openFoldersAsWorkspace, -systemtray, -loadingTime) do nothing in a running app.
    @discardableResult
    static func apply(_ o: LaunchOptions, launching: Bool) -> [EditorDocument] {
        let delegate = AppDelegate.shared
        guard var target = (launching ? delegate.controller : nil) ?? MenuBuilder.controller ?? delegate.controller else { return [] }
        if !launching {
            if o.multiInstance { target = delegate.newWindow() }
            if o.monitorAll { monitorAll = true }
            if let t = o.titleAdd { titleSuffix = " - " + t }
        }
        let files = o.expandedFiles()
        var opened: [EditorDocument] = []
        if o.foldersAsWorkspace {
            if launching {
                for f in files where isFolder(f) { target.addWorkspaceFolder(URL(fileURLWithPath: f)) }
            }
        } else if o.openSession, let first = files.first {
            target.loadSessionFile(URL(fileURLWithPath: first), allowNewWindow: false)
        } else if o.quickPrint {
            pendingQuickPrint = files
        } else {
            for f in files {
                guard let d = target.open(URL(fileURLWithPath: f)) else { continue }
                opened.append(d)
            }
        }
        let lang = o.udl.flatMap { name in AppState.shared.catalog.language(id: UserLanguage.idPrefix + name) }
            ?? o.language.flatMap(language(named:))
        for d in opened {
            if let lang { target.setLanguage(lang, for: d) }
            if o.readOnly { setLocked(d, in: target) }
            if o.monitor && d.url != nil && !d.monitoring { target.startMonitoring(d, quiet: true) }
        }
        if let d = opened.last, o.line != nil || o.column != nil || o.position != nil {
            target.reveal(d)
            go(target.editor, line: o.line, column: o.column, position: o.position)
        }
        if o.noTabBar { for p in target.panes { p.setTabBarHidden(true) } }
        if o.alwaysOnTop { target.window?.level = .floating }
        if o.x != nil || o.y != nil, let w = target.window, let screen = NSScreen.screens.first {
            let x = o.x.map { screen.frame.minX + CGFloat($0) } ?? w.frame.minX
            let y = o.y.map { screen.frame.maxY - CGFloat($0) } ?? w.frame.maxY
            w.setFrameTopLeftPoint(NSPoint(x: x, y: y))
        }
        if let g = o.ghost { ghost(g, options: o, in: target) }
        target.refreshChrome()
        if !launching { MenuBarExtra.shared.restoreForOpen(); target.window?.makeKeyAndOrderFront(nil) }
        return opened
    }

    static func isFolder(_ p: String) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: p, isDirectory: &d) && d.boolValue
    }

    /// -l takes a language id (python, cpp) or its menu name, in any case.
    static func language(named n: String) -> Language? {
        let c = AppState.shared.catalog, key = n.lowercased()
        return c.language(id: key) ?? c.languages.first { $0.name.lowercased() == key }
    }

    static func setLocked(_ d: EditorDocument, in c: MainWindowController) {
        d.lockedInApp = true
        _ = c.withView(d) { $0.send(SCI_SETREADONLY, 1) }
    }

    /// -n line, -c column (both 1-based), -p position (0-based bytes).
    static func go(_ v: ScintillaView, line: Int?, column: Int?, position: Int?) {
        let len = v.send(SCI_GETLENGTH)
        var pos: Int
        if let p = position { pos = max(0, min(p, len)) }
        else {
            let l = max(0, min((line ?? 1) - 1, v.lineCount - 1))
            pos = v.send(SCI_POSITIONFROMLINE, l)
            if let c = column, c > 1 { pos = v.send(SCI_FINDCOLUMN, l, c - 1) }
        }
        v.send(SCI_GOTOPOS, pos)
        v.send(SCI_VERTICALCENTRECARET)
    }

    /// Called for every file the app opens: -fullReadOnly and -monitoringMode apply to all of them.
    static func noteOpened(_ d: EditorDocument, in c: MainWindowController) {
        if fullReadOnly { setLocked(d, in: c) }
        if monitorAll && d.url != nil && !d.monitoring { c.startMonitoring(d, quiet: true) }
    }

    /// -quickPrint: prints each file with the default settings, then quits.
    static func runQuickPrint(in c: MainWindowController, info: NSPrintInfo? = nil, quit: Bool = true) {
        let files = pendingQuickPrint
        pendingQuickPrint = []
        for f in files {
            guard let d = c.open(URL(fileURLWithPath: f), quiet: true) else { continue }
            if let info { c.printDocument(d, panel: false, info: info.copy() as! NSPrintInfo) } else { c.printDocument(d, panel: false) }
        }
        if quit { NSApp.terminate(nil) }
    }

    // MARK: Ghost typing

    static func ghost(_ g: LaunchOptions.Ghost, options o: LaunchOptions, in c: MainWindowController) {
        var text: String?, speed = o.ghostSpeed, lang = o.language.flatMap(language(named:))
        switch g {
        case let .egg(name): text = EasterEggs.quote(name); speed = 2; lang = nil
        case let .text(t): text = t.replacingOccurrences(of: "\\n", with: "\n")
        case let .file(p):
            let url = URL(fileURLWithPath: o.absolute(p))
            if let data = try? Data(contentsOf: url) { text = TextEncoding.detect(data, options: .init()).decode(data) }
        }
        guard let text, !text.isEmpty else { return }
        GhostTyper.start(text, in: c, delay: LaunchOptions.ghostDelay(speed: speed), language: lang)
    }

    // MARK: -loadingTime

    static func showLoadingTime(on w: NSWindow?) {
        let end = Date()
        func at(_ n: String) -> Date { LaunchClock.marks.first { $0.0 == n }?.1 ?? end }
        let lines = [("\(AppFolders.appName) initialisation", LaunchClock.start, at("init")), (L("Extensions loading"), at("init"), at("extensions")),
                     (L("Session loading"), at("extensions"), at("session")), ("Command-line parameters", at("session"), at("arguments")),
                     ("Total", LaunchClock.start, at("arguments"))]
        let a = NSAlert()
        a.messageText = L("\(AppFolders.appName) loading time")
        a.informativeText = lines.map { "\($0.0): \(LaunchClock.format($0.2.timeIntervalSince($0.1)))" }.joined(separator: "\n")
        if let w { a.beginSheetModal(for: w) } else { a.runModal() }
    }
}

/// Types a text into a new document, one character at a time.
final class GhostTyper {
    private(set) static var current: GhostTyper?
    private let main: MainWindowController
    private let doc: EditorDocument
    private var chars: [Character]
    private var timer: Timer?
    private let delay: TimeInterval
    var isRunning: Bool { timer != nil }

    private init(main: MainWindowController, doc: EditorDocument, text: String, delay: TimeInterval) {
        self.main = main; self.doc = doc; self.chars = Array(text); self.delay = delay
    }

    @discardableResult
    static func start(_ text: String, in c: MainWindowController, delay: TimeInterval, language: Language?) -> GhostTyper {
        current?.stop()
        c.newDocument()
        let d = c.current!
        if let language { c.setLanguage(language, for: d) }
        let g = GhostTyper(main: c, doc: d, text: text, delay: delay)
        current = g
        g.timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: true) { [weak g] _ in g?.step() }
        return g
    }

    /// Types the next character; stops when done or when the user moves to another document.
    func step() {
        guard !chars.isEmpty, main.current === doc else { stop(); return }
        let v = main.editor
        v.send(SCI_GOTOPOS, v.send(SCI_GETLENGTH))
        v.send(SCI_REPLACESEL, 0, string: String(chars.removeFirst()))
        v.send(SCI_SCROLLCARET)
        if chars.isEmpty { stop() }
    }

    /// Types everything left at once (self-tests).
    func finish() { while !chars.isEmpty && main.current === doc { step() } }

    func stop() { timer?.invalidate(); timer = nil; if GhostTyper.current === self { GhostTyper.current = nil } }
}

// MARK: - Help › Command Line Arguments…

final class CommandLineHelpWindow: NSWindowController {
    static let shared = CommandLineHelpWindow()
    private var handlers: [UI.Handler] = []

    init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        w.title = L("Command Line Arguments")
        w.contentMinSize = NSSize(width: 480, height: 300)
        w.isReleasedWhenClosed = false
        super.init(window: w)
        let (scroll, text) = UI.textBox(height: 300)
        // The text fills the window and scrolls inside it.
        scroll.constraints.filter { $0.firstAttribute == .height && $0.secondItem == nil }.forEach { $0.isActive = false }
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        text.isEditable = false
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        text.string = LaunchCommands.usage + """


        Terminal:
          The tool is inside the app. To call it by name, link it into a folder on your PATH, e.g.
            ln -s "\(LaunchCommands.toolPath)" /usr/local/bin/\(LaunchCommands.commandName)
          Without the tool:  open -a "\(AppFolders.appName)" --args [options] [files]
          (open passes options only when \(AppFolders.appName) isn't running yet; the tool also reaches a running app.)
        """
        let copy = UI.button(L("Copy Link Command"), &handlers) { _ in
            FinderActions.copy("ln -s \"\(LaunchCommands.toolPath)\" /usr/local/bin/\(LaunchCommands.commandName)")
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

    func show() { if window?.isVisible != true { window?.center() }; showWindow(nil) }
}

extension MainWindowController {
    @objc func showCommandLineHelp(_ s: Any?) { CommandLineHelpWindow.shared.show() }
}
