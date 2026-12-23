import AppKit
import EditorCore

/// Settings › Preferences… (⌘,): the original's pages in its order, in a sidebar. Every change applies at once to all
/// windows (there is no OK button); the window closes with its close button or Esc.
final class PreferencesWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = PreferencesWindowController()
    static let pages = ["General", "Toolbar", "Tab Bar", "Editing 1", "Editing 2", "Dark Mode", "Margins/Border/Edge", "New Document", // l10n
                        "Default Directory", "Recent Files History", "File Association", "Language", "Indentation", "Highlighting", // l10n
                        "Print", "Searching", "Backup", "Auto-Completion", "Multi-Instance & Date", "Delimiter", "Performance", // l10n
                        "Cloud & Link", "Search Engine", "MISC."] // l10n
    /// Names the Style Configurator and older links use for a page.
    static let aliases = ["MISC": "MISC.", "Misc": "MISC.", "Margins": "Margins/Border/Edge", "Tab Settings": "Indentation"]

    let form = PrefForm()
    var handlers: [UI.Handler] { get { form.handlers } set { form.handlers = newValue } }
    private let sidebar = NSTableView()
    private let pageScroll = NSScrollView()
    private var built: [String: NSView] = [:]
    private(set) var currentPage = "General"

    // Dark Mode page (kept as properties for the self-test).
    private(set) var modeRadios: [NSButton] = []
    private(set) var toneRadios: [NSButton] = []
    private(set) var toneWells: [NSColorWell] = []
    var tonesBox: GroupBox!, customBox: GroupBox!
    let resetMenu = NSPopUpButton(frame: .zero, pullsDown: true)

    private init() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 560), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                         backing: .buffered, defer: true)
        w.title = L("Preferences")
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self
        form.onChange = { Preferences.applyAll() }
        build()
        if AppState.shared.persistent { w.setFrameAutosaveName("Preferences") }
        NotificationCenter.default.addObserver(forName: Themes.changed, object: nil, queue: .main) { [weak self] _ in self?.load() }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Opens on a page (by its name in the sidebar), or on the page shown last.
    func show(page: String?) {
        if let page { select(Self.aliases[page] ?? page) } else { select(currentPage) }
        load()
        if window?.isVisible != true && window?.frameAutosaveName.isEmpty != false { window?.center() }
        showWindow(nil)
    }

    /// The control "Go to settings" last pointed at (for tests).
    private(set) var pointedAt: NSView?

    /// Opens a page and points at the control or group whose English label is given ("Find your setting here").
    func show(page: String, pointingAt label: String) {
        show(page: page)
        guard let root = built[currentPage], let target = Self.view(titled: L(UIText(key: label)), in: root) else { return }
        pointedAt = target
        target.scrollToVisible(target.bounds)
        if SelfTest.running { return }
        let text = NSTextField(labelWithString: L("Find your setting here"))
        text.translatesAutoresizingMaskIntoConstraints = false
        let vc = NSViewController()
        vc.view = NSView()
        vc.view.addSubview(text)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: vc.view.leadingAnchor, constant: 12),
            text.trailingAnchor.constraint(equalTo: vc.view.trailingAnchor, constant: -12),
            text.topAnchor.constraint(equalTo: vc.view.topAnchor, constant: 8),
            text.bottomAnchor.constraint(equalTo: vc.view.bottomAnchor, constant: -8),
        ])
        let pop = NSPopover()
        pop.behavior = .transient
        pop.contentViewController = vc
        DispatchQueue.main.async { pop.show(relativeTo: target.bounds, of: target, preferredEdge: .maxY) }
    }

    /// The first button, label or group box in `root` showing `title`; a group box rather than its title label.
    static func view(titled title: String, in root: NSView) -> NSView? {
        for sub in root.subviews {
            if let g = sub as? GroupBox, g.titleLabel.stringValue == title { return g }
            if let b = sub as? NSButton, b.title == title { return b }
            if let f = sub as? NSTextField, !f.isEditable, f.stringValue == title { return f }
            if let found = view(titled: title, in: sub) { return found }
        }
        return nil
    }

    private func build() {
        let col = NSTableColumn(identifier: .init("page"))
        sidebar.addTableColumn(col)
        sidebar.headerView = nil
        sidebar.dataSource = self
        sidebar.delegate = self
        sidebar.style = .sourceList
        sidebar.setAccessibilityLabel(L("Preferences pages"))
        let side = NSScrollView()
        side.documentView = sidebar
        side.hasVerticalScroller = true
        side.translatesAutoresizingMaskIntoConstraints = false
        side.widthAnchor.constraint(equalToConstant: 190).isActive = true

        pageScroll.translatesAutoresizingMaskIntoConstraints = false
        let cv = NSView()
        cv.addSubview(side); cv.addSubview(pageScroll)
        NSLayoutConstraint.activate([
            side.topAnchor.constraint(equalTo: cv.topAnchor), side.bottomAnchor.constraint(equalTo: cv.bottomAnchor),
            side.leadingAnchor.constraint(equalTo: cv.leadingAnchor),
            pageScroll.topAnchor.constraint(equalTo: cv.topAnchor), pageScroll.bottomAnchor.constraint(equalTo: cv.bottomAnchor),
            pageScroll.leadingAnchor.constraint(equalTo: side.trailingAnchor), pageScroll.trailingAnchor.constraint(equalTo: cv.trailingAnchor),
        ])
        window?.contentView = cv
        // Pages scroll when the window is smaller than them, so nothing is out of reach.
        window?.contentMinSize = NSSize(width: 640, height: 320)
        sidebar.reloadData()
        select(currentPage)
    }

    /// Shows a page, building it the first time.
    func select(_ name: String) {
        guard let row = Self.pages.firstIndex(of: name) else { return }
        currentPage = name
        let page = built[name] ?? makePage(name)
        built[name] = page
        UI.scrolling(page, in: pageScroll, minWidth: 520)
        pageScroll.hasHorizontalScroller = true
        pageScroll.contentView.scroll(to: .zero)
        if sidebar.selectedRow != row { sidebar.selectRowIndexes([row], byExtendingSelection: false) }
        sidebar.scrollRowToVisible(row)
        form.refresh()
        if name == "Dark Mode" { load() }
    }

    /// Pages are built again the next time they're shown (tests switching the interface language).
    func forgetPages() { built = [:] }

    /// The page view, for snapshots and tests.
    func page(_ name: String) -> NSView? { select(name); return built[name] }

    func numberOfRows(in tableView: NSTableView) -> Int { Self.pages.count }
    func tableView(_ tv: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? { PanelBase.cell(tv, "page", text: L(UIText(key: Self.pages[row]))) }
    func tableViewSelectionDidChange(_ n: Notification) {
        let r = sidebar.selectedRow
        if r >= 0, Self.pages[r] != currentPage { select(Self.pages[r]) }
    }

    func windowWillClose(_ notification: Notification) { window?.makeFirstResponder(nil) }

    // MARK: Dark Mode page

    func darkModePage() -> NSView {
        modeRadios = []; toneRadios = []; toneWells = []
        for (i, t) in [L("Light mode"), L("Dark mode"), L("Follow macOS")].enumerated() {
            modeRadios.append(UI.radio(t, &handlers) { [weak self] in
                AppState.shared.settings.appearanceMode = i
                Themes.shared.applyAppearance()
                self?.load()
            })
        }
        let modes = UI.column(modeRadios, spacing: 4)
        for (i, t) in ToneColors.names.enumerated() {
            toneRadios.append(UI.radio(t, &handlers) { [weak self] in self?.setTone(i) })
        }
        let toneGrid = NSGridView(views: [Array(toneRadios[0..<4]), Array(toneRadios[4..<8])])
        toneGrid.columnSpacing = 14; toneGrid.rowSpacing = 4
        tonesBox = UI.box(L("Tones"), toneGrid)

        var rows: [[NSView]] = []
        for (i, label) in ToneColors.labels.enumerated() {
            let h = UI.Handler { [weak self] _ in self?.wellChanged(i) }
            handlers.append(h)
            let w = NSColorWell(style: .minimal)
            w.target = h; w.action = #selector(UI.Handler.fire(_:))
            w.setAccessibilityLabel(label)
            w.widthAnchor.constraint(equalToConstant: 38).isActive = true
            w.heightAnchor.constraint(equalToConstant: 20).isActive = true
            toneWells.append(w)
            if i % 2 == 0 { rows.append([]) }
            rows[rows.count - 1] += [UI.label(label, small: true), w]
        }
        let wellGrid = NSGridView(views: rows)
        wellGrid.column(at: 0).xPlacement = .trailing
        wellGrid.column(at: 2).xPlacement = .trailing
        wellGrid.rowSpacing = 6; wellGrid.columnSpacing = 8
        let reset = UI.button(L("Reset"), &handlers) { [weak self] _ in self?.resetCustom(to: 0) }
        reset.toolTip = L("Customized colours back to the Black tone")
        resetMenu.removeAllItems()
        resetMenu.addItem(withTitle: "")
        resetMenu.item(at: 0)?.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: L("Copy a tone"))
        for (i, n) in ToneColors.names.dropLast().enumerated() {
            let h = UI.Handler { [weak self] _ in self?.resetCustom(to: i) }
            handlers.append(h)
            let item = NSMenuItem(title: L("Copy \(n)"), action: #selector(UI.Handler.fire(_:)), keyEquivalent: "")
            item.target = h
            resetMenu.menu?.addItem(item)
        }
        (resetMenu.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        resetMenu.setAccessibilityLabel(L("Copy a tone into Customized"))
        resetMenu.widthAnchor.constraint(equalToConstant: 32).isActive = true
        customBox = UI.box(L("Customized tone colours"), UI.column([wellGrid, UI.row([reset, resetMenu], spacing: 2)], spacing: 8))
        let note = PrefForm.note(L("Tones colour the parts \(AppFolders.appName) draws itself: tab bar, status bar, panel headers and panels. ")
                                 + L("Menus and system dialogs keep the macOS look."))
        return PrefForm.page(L("Dark Mode"), [modes, tonesBox, customBox, note])
    }

    /// Puts the Dark Mode settings into its controls.
    func load() {
        let s = AppState.shared.settings
        for (i, b) in modeRadios.enumerated() { b.state = s.appearanceMode == i ? .on : .off }
        let dark = Themes.shared.isDark(NSApp.effectiveAppearance)
        for (i, b) in toneRadios.enumerated() { b.state = s.darkTone == i ? .on : .off; b.isEnabled = dark }
        let custom = Themes.shared.customToneColors
        for (i, w) in toneWells.enumerated() { w.color = Theme.color(custom[i]); w.isEnabled = dark && s.darkTone == 7 }
        resetMenu.isEnabled = dark && s.darkTone == 7
    }

    func setTone(_ i: Int) {
        AppState.shared.settings.darkTone = i
        Themes.shared.tonesChanged()
        load()
    }

    private func wellChanged(_ i: Int) {
        var c = Themes.shared.customToneColors
        c[i] = Preferences.rgb(toneWells[i].color)
        AppState.shared.settings.customTone = c
        Themes.shared.tonesChanged()
    }

    /// Reset: the Customized colours become a copy of a built-in tone (Black by default).
    func resetCustom(to tone: Int) {
        AppState.shared.settings.customTone = ToneColors.preset(tone)
        Themes.shared.tonesChanged()
        load()
    }
}

/// Applying settings everywhere after a change in Preferences.
enum Preferences {
    private static var pending = false

    /// Coalesces the changes of one event (typing in a field changes a setting per keystroke).
    static func applyAll() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.async { applyNow() }
    }

    static func applyNow() {
        pending = false
        let app = AppState.shared
        if app.recent.limit != app.settings.recentFilesLimit { app.recent.limit = app.settings.recentFilesLimit }
        app.applyHistorySize()
        for c in MainWindowController.live.allObjects { c.settingsChanged() }
        MenuBuilder.rebuildLanguageMenu()
        (NSApp.delegate as? AppDelegate)?.restartSnapshotTimer()
        NotificationCenter.default.post(name: changed, object: nil)
    }
    static let changed = Notification.Name("TextEditorPreferencesChanged")

    /// Sets one global colour (fg and bg) in the theme in use for the current appearance and saves that theme.
    static func setThemeColour(_ id: String, _ rgb: Int) {
        let themes = Themes.shared
        let dark = themes.isDark(NSApp.effectiveAppearance)
        var data = themes.data(named: themes.themeName(dark: dark), dark: dark)
        var spec = data.globals[id] ?? StyleSpec()
        guard spec.fg != rgb || spec.bg != rgb else { return }
        spec.fg = rgb; spec.bg = rgb
        data.globals[id] = spec
        do { try themes.store.save(data) } catch { DiagnosticLog.error("theme", "saving \(data.name) failed: \(error.localizedDescription)") }
        themes.reloadThemes()
    }

    static func rgb(_ c: NSColor) -> Int {
        let col = c.usingColorSpace(.sRGB) ?? .black
        return (Int((col.redComponent * 255).rounded()) << 16) | (Int((col.greenComponent * 255).rounded()) << 8) | Int((col.blueComponent * 255).rounded())
    }
}
