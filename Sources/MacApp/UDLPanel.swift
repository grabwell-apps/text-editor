import AppKit
import EditorCore

/// Language › User Defined Language › Define your language…: the User Defined Language window. It floats by default;
/// Dock puts it in the right-hand dock. Every change applies at once to documents using the language and is saved
/// automatically (named languages only; the unnamed "User Defined Language" template is never saved).
final class UDLPanel: NSObject, DockContent, NSTextFieldDelegate, NSTextViewDelegate {
    static let floatSize = NSSize(width: 700, height: 640)
    static let minWidth: CGFloat = 660
    static let edited = Notification.Name("TextEditorUDLEdited")
    static let templateTitle = L("User Defined Language")

    weak var main: MainWindowController?
    let view = NSView()
    private let scroll = NSScrollView()
    /// nil while the template is selected.
    private(set) var selectedName: String?
    private(set) var current: UserLanguage
    private var loaders: [(UserLanguage) -> Void] = []
    private var fieldSetters: [ObjectIdentifier: (inout UserLanguage, String) -> Void] = [:]
    private var handlers: [UI.Handler] = []
    private var loading = false

    let popup = NSPopUpButton()
    private var renameButton: NSButton!, removeButton: NSButton!, dockButton: NSButton!
    private var extField: NSTextField!, transparency: NSButton!, slider: NSSlider!
    let tabs = NSSegmentedControl(labels: ["Folder & Default", L("Keywords Lists"), "Comment & Number", "Operators & Delimiters"],
                                  trackingMode: .selectOne, target: nil, action: nil)
    private var pages: [NSView] = []
    private let pageHost = NSView()
    private var pageBottom: NSLayoutConstraint?

    init(main: MainWindowController) {
        self.main = main
        current = Themes.shared.template
        super.init()
        build()
        reloadPopup()
        load()
        NotificationCenter.default.addObserver(self, selector: #selector(otherEdited(_:)), name: Self.edited, object: nil)
    }

    // MARK: DockContent

    func shown() {
        reloadPopup()
        if let n = selectedName, Themes.shared.udls.language(named: n) == nil { select(nil) } else { load() }
        sideChanged()
    }

    /// Dock ↔ float: the button's title, the transparency controls (floating only), and the dock's width.
    func sideChanged() {
        guard let main, let p = main.dock.panel(PanelID.udl, create: false) else { return }
        let floating = p.side == .float
        dockButton.title = floating ? "Dock" : "Undock"
        transparency.isHidden = !floating
        slider.isHidden = !floating
        if !floating { main.dock.widen(p.side, to: Self.minWidth + 24) }
        if main.dock.persistent { AppState.shared.settings.udlDocked = !floating }
        applyTransparency()
    }

    // MARK: Building

    private func build() {
        let s = AppState.shared.settings
        let createB = UI.button(L("Create new…"), &handlers) { [weak self] _ in self?.createAction() }
        let saveAsB = UI.button(L("Save As…"), &handlers) { [weak self] _ in self?.saveAsAction() }
        renameButton = UI.button(L("Rename"), &handlers) { [weak self] _ in self?.renameAction() }
        removeButton = UI.button(L("Remove"), &handlers) { [weak self] _ in self?.removeAction() }
        let importB = UI.button(L("Import…"), &handlers) { [weak self] _ in self?.importAction() }
        let exportB = UI.button(L("Export…"), &handlers) { [weak self] _ in self?.exportAction() }
        dockButton = UI.button(L("Dock"), &handlers) { [weak self] _ in self?.main?.dock.toggleFloat(PanelID.udl) }
        let ph = UI.Handler { [weak self] _ in self?.popupChanged() }; handlers.append(ph)
        popup.target = ph; popup.action = #selector(UI.Handler.fire(_:))
        popup.setContentHuggingPriority(.defaultLow, for: .horizontal)
        popup.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        popup.setAccessibilityLabel(L("User language"))

        extField = NSTextField(string: "")
        extField.placeholderString = L("md mkdn")
        extField.delegate = self
        extField.widthAnchor.constraint(greaterThanOrEqualToConstant: 110).isActive = true
        fieldSetters[ObjectIdentifier(extField)] = { $0.extensions = $1 }
        loaders.append { [weak self] l in self?.extField.stringValue = l.extensions }
        let ignore = bindCheck(L("Ignore case"), \.ignoreCase)
        transparency = UI.check(L("Transparency"), &handlers) { [weak self] b in
            AppState.shared.settings.udlTransparent = b.state == .on; self?.applyTransparency()
        }
        transparency.state = s.udlTransparent ? .on : .off
        let sh = UI.Handler { [weak self] sender in
            AppState.shared.settings.udlAlpha = Int((sender as? NSSlider)?.doubleValue ?? 200); self?.applyTransparency()
        }
        handlers.append(sh)
        slider = NSSlider(value: Double(s.udlAlpha), minValue: 20, maxValue: 255, target: sh, action: #selector(UI.Handler.fire(_:)))
        slider.widthAnchor.constraint(equalToConstant: 90).isActive = true

        let top1 = UI.row([UI.label(L("User language:")), popup, createB, saveAsB, renameButton, removeButton])
        let top2 = UI.row([importB, exportB, dockButton, UI.label(L("Ext.:")), extField, ignore, transparency, slider])

        let th = UI.Handler { [weak self] _ in self?.showPage(self?.tabs.selectedSegment ?? 0) }; handlers.append(th)
        tabs.target = th; tabs.action = #selector(UI.Handler.fire(_:))
        tabs.selectedSegment = 0
        pages = [folderPage(), keywordsPage(), commentPage(), operatorsPage()]
        pageHost.translatesAutoresizingMaskIntoConstraints = false
        for p in pages {
            p.translatesAutoresizingMaskIntoConstraints = false
            pageHost.addSubview(p)
            NSLayoutConstraint.activate([p.topAnchor.constraint(equalTo: pageHost.topAnchor),
                                         p.leadingAnchor.constraint(equalTo: pageHost.leadingAnchor),
                                         p.trailingAnchor.constraint(equalTo: pageHost.trailingAnchor)])
        }
        let stack = UI.column([top1, top2, tabs, pageHost], spacing: 10)
        stack.setHuggingPriority(.defaultLow, for: .horizontal)
        for v in [top1, top2, pageHost] { v.trailingAnchor.constraint(lessThanOrEqualTo: stack.trailingAnchor).isActive = true }
        pageHost.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
        tabs.centerXAnchor.constraint(equalTo: stack.centerXAnchor).isActive = true

        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        NSLayoutConstraint.activate([scroll.topAnchor.constraint(equalTo: view.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                                     scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
        UI.scrolling(stack, in: scroll, minWidth: Self.minWidth)
        showPage(0)
    }

    func showPage(_ i: Int) {
        tabs.selectedSegment = i
        for (n, p) in pages.enumerated() { p.isHidden = n != i }
        pageBottom?.isActive = false
        pageBottom = pages[i].bottomAnchor.constraint(equalTo: pageHost.bottomAnchor)
        pageBottom?.isActive = true
    }

    /// ⌃Tab / ⌃⇧Tab move between the tabs.
    func nextPage(_ step: Int) { showPage((tabs.selectedSegment + step + pages.count) % pages.count) }

    private func styler(_ style: Int) -> NSButton {
        let b = UI.button(L("Styler"), &handlers) { [weak self] _ in self?.openStyler(style) }
        b.setAccessibilityLabel(L("Styler: \(UserLanguage.styleLabels[style])"))
        return b
    }

    private func field(_ kp: WritableKeyPath<UserLanguage, String>, width: CGFloat = 150) -> NSTextField {
        let f = NSTextField(string: "")
        f.delegate = self
        f.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        f.widthAnchor.constraint(greaterThanOrEqualToConstant: width).isActive = true
        fieldSetters[ObjectIdentifier(f)] = { $0[keyPath: kp] = $1 }
        loaders.append { l in f.stringValue = l[keyPath: kp] }
        return f
    }

    private func box(_ kp: WritableKeyPath<UserLanguage, String>, height: CGFloat) -> NSScrollView {
        let (sv, tv) = UI.textBox(height: height)
        tv.delegate = self
        fieldSetters[ObjectIdentifier(tv)] = { $0[keyPath: kp] = $1 }
        loaders.append { l in if tv.string != l[keyPath: kp] { tv.string = l[keyPath: kp] } }
        return sv
    }

    private func bindCheck(_ title: String, _ kp: WritableKeyPath<UserLanguage, Bool>) -> NSButton {
        let b = UI.check(title, &handlers) { [weak self] b in self?.edit { $0[keyPath: kp] = b.state == .on } }
        loaders.append { l in b.state = l[keyPath: kp] ? .on : .off }
        return b
    }

    private func radios(_ titles: [String], _ kp: WritableKeyPath<UserLanguage, Int>) -> NSStackView {
        var buttons: [NSButton] = []
        for (i, t) in titles.enumerated() {
            buttons.append(UI.radio(t, &handlers) { [weak self] in self?.edit { $0[keyPath: kp] = i } })
        }
        loaders.append { l in for (i, b) in buttons.enumerated() { b.state = l[keyPath: kp] == i ? .on : .off } }
        return UI.column(buttons, spacing: 4)
    }

    private func folderPage() -> NSView {
        let def = UI.box(L("Default style"), UI.row([styler(0)]))
        let help = UI.link(L("User Defined Languages online help"), &handlers) {
            if let u = URL(string: "https://npp-user-manual.org/docs/user-defined-language-system/") { SystemOpen.open(u) }
        }
        let doc = UI.box(L("Documentation"), UI.row([help]))
        let compact = bindCheck("Fold compact (fold empty lines too)", \.foldCompact)
        func folding(_ title: String, _ kp: WritableKeyPath<UserLanguage, [String]>, _ style: Int) -> GroupBox {
            let rows = ["Open:", "Middle:", "Close:"].enumerated().map { (i, t) -> NSView in
                UI.column([UI.label(t, small: true), box(kp.appending(path: \[String].[i]), height: 52)], spacing: 2)
            }
            let col = UI.column(rows + [styler(style)], spacing: 6)
            for r in rows { r.trailingAnchor.constraint(equalTo: col.trailingAnchor).isActive = true }
            let b = UI.box(title, col)
            b.stretchContent()
            return b
        }
        let f1 = folding("Folding in code 1 style", \.foldCode1, 13)
        let f2 = folding("Folding in code 2 style (separators needed)", \.foldCode2, 14)
        let f3 = folding(L("Folding in comment style"), \.foldComment, 15)
        let folds = UI.row([f1, f2, f3], spacing: 8)
        folds.alignment = .top
        folds.distribution = .fillEqually
        let topRow = UI.row([def, doc, compact], spacing: 12)
        let page = UI.column([topRow, folds], spacing: 10)
        folds.trailingAnchor.constraint(equalTo: page.trailingAnchor).isActive = true
        return page
    }

    private func keywordsPage() -> NSView {
        let names = ["1st Group", "2nd Group", "3rd Group", "4th Group", "5th Group", "6th Group", "7th Group", "8th Group"]
        var boxes: [GroupBox] = []
        for i in 0..<8 {
            let prefix = bindCheck(L("Prefix mode"), \UserLanguage.prefixMode[i])
            let text = box(\UserLanguage.keywords[i], height: 66)
            let col = UI.column([UI.row([styler(4 + i), prefix]), text], spacing: 4)
            text.trailingAnchor.constraint(equalTo: col.trailingAnchor).isActive = true
            let b = UI.box(names[i], col)
            b.stretchContent()
            boxes.append(b)
        }
        let grid = NSGridView(views: stride(from: 0, to: 8, by: 2).map { [boxes[$0], boxes[$0 + 1]] })
        grid.rowSpacing = 6; grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .fill; grid.column(at: 1).xPlacement = .fill
        let page = UI.column([grid])
        grid.trailingAnchor.constraint(equalTo: page.trailingAnchor).isActive = true
        boxes[0].widthAnchor.constraint(equalTo: boxes[1].widthAnchor).isActive = true
        return page
    }

    private func commentPage() -> NSView {
        let position = UI.box(L("Line comment position"), radios([L("Allow anywhere"), L("Force at beginning of line"), L("Allow preceding whitespace")], \.lineCommentPosition))
        let foldComments = bindCheck(L("Allow folding of comments"), \.allowFoldOfComments)
        let line = UI.box(L("Comment line style"), UI.column([UI.form([(L("Open"), field(\.lineCommentOpen)),
            (L("Continue character"), field(\.lineCommentContinue)), (L("Close"), field(\.lineCommentClose))]), styler(2)]))
        let block = UI.box(L("Comment style"), UI.column([UI.form([(L("Open"), field(\.commentOpen)), (L("Close"), field(\.commentClose))]), styler(1)]))
        let left = UI.column([position, foldComments, line, block], spacing: 10)
        for b in [position, line, block] { b.trailingAnchor.constraint(equalTo: left.trailingAnchor).isActive = true }
        let numbers = UI.box(L("Number style"), UI.column([styler(3), UI.form([
            (L("Prefix 1"), field(\.numberPrefix1)), (L("Prefix 2"), field(\.numberPrefix2)), (L("Extras 1"), field(\.numberExtras1)),
            (L("Extras 2"), field(\.numberExtras2)), (L("Suffix 1"), field(\.numberSuffix1)), (L("Suffix 2"), field(\.numberSuffix2)),
            (L("Range:"), field(\.numberRange))]),
            UI.box(L("Decimal separator"), radios([L("Dot"), L("Comma"), L("Both")], \.decimalSeparator))]))
        let page = UI.row([left, numbers], spacing: 12)
        page.alignment = .top
        return page
    }

    private func operatorsPage() -> NSView {
        let ops = UI.box(L("Operators style"), UI.row([styler(12), UI.form([(L("Operators 1"), field(\.operators1, width: 200)),
            (L("Operators 2 (separators required)"), field(\.operators2, width: 200))])], spacing: 16))
        var boxes: [GroupBox] = []
        for i in 0..<8 {
            let form = UI.form([(L("Open:"), field(\UserLanguage.delimiters[i].open, width: 110)),
                                (L("Escape:"), field(\UserLanguage.delimiters[i].escape, width: 110)),
                                (L("Close:"), field(\UserLanguage.delimiters[i].close, width: 110))])
            boxes.append(UI.box(L("Delimiter \(i + 1) style"), UI.row([form, styler(16 + i)], spacing: 8)))
        }
        let grid = NSGridView(views: stride(from: 0, to: 8, by: 2).map { [boxes[$0], boxes[$0 + 1]] })
        grid.rowSpacing = 6; grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .fill; grid.column(at: 1).xPlacement = .fill
        boxes[0].widthAnchor.constraint(equalTo: boxes[1].widthAnchor).isActive = true
        let page = UI.column([ops, grid], spacing: 10)
        grid.trailingAnchor.constraint(equalTo: page.trailingAnchor).isActive = true
        return page
    }

    // MARK: Loading and editing

    func reloadPopup() {
        popup.removeAllItems()
        popup.addItem(withTitle: Self.templateTitle)
        for l in Themes.shared.udls.languages { popup.addItem(withTitle: l.name) }
        if let n = selectedName, popup.item(withTitle: n) != nil { popup.selectItem(withTitle: n) } else { popup.selectItem(at: 0) }
    }

    private func popupChanged() {
        select(popup.indexOfSelectedItem == 0 ? nil : popup.titleOfSelectedItem)
    }

    /// Shows a language (nil: the template).
    func select(_ name: String?) {
        selectedName = name.flatMap { Themes.shared.udls.language(named: $0) != nil ? $0 : nil }
        reloadPopup()
        load()
    }

    func load() {
        current = selectedName.flatMap { Themes.shared.udls.language(named: $0) } ?? Themes.shared.template
        loading = true
        for f in loaders { f(current) }
        loading = false
        let named = selectedName != nil
        renameButton.isEnabled = named
        removeButton.isEnabled = named
        extField.isEnabled = named
    }

    /// Applies one change: documents follow at once; the file is written shortly after.
    func edit(_ change: (inout UserLanguage) -> Void) {
        guard !loading else { return }
        var l = current
        change(&l)
        guard l != current else { return }
        current = l
        Themes.shared.udlEdited(l, isTemplate: selectedName == nil)
        NotificationCenter.default.post(name: Self.edited, object: self)
    }

    @objc private func otherEdited(_ n: Notification) {
        guard (n.object as? UDLPanel) !== self else { return }
        reloadPopup()
        load()
    }

    func controlTextDidChange(_ n: Notification) {
        guard let f = n.object as? NSTextField, let set = fieldSetters[ObjectIdentifier(f)] else { return }
        let v = f.stringValue
        edit { set(&$0, v) }
    }

    func textDidChange(_ n: Notification) {
        guard let tv = n.object as? NSTextView, let set = fieldSetters[ObjectIdentifier(tv)] else { return }
        let v = tv.string
        edit { set(&$0, v) }
    }

    private func applyTransparency() {
        guard let w = main?.dock.floatingWindow(PanelID.udl) else { return }
        let s = AppState.shared.settings
        let floating = main?.dock.panel(PanelID.udl, create: false)?.side == .float
        w.alphaValue = floating && s.udlTransparent ? CGFloat(s.udlAlpha) / 255 : 1
    }

    // MARK: Styler

    private func openStyler(_ style: Int) {
        let sheet = UDLStylerSheet(style: style, value: current.styles[style], theme: main?.theme ?? Themes.shared.currentTheme,
                                   defaults: current.styles[0])
        sheet.onOK = { [weak self] v in self?.edit { $0.styles[style] = v } }
        sheet.present(over: view.window)
    }

    // MARK: Commands

    enum Outcome: Equatable { case ok, cancelled, error(String) }
    static let nameTaken = L("This name is used by another language, please give another one.")

    private func problemText(_ p: UserLanguageStore.NameProblem) -> String? {
        switch p {
        case .taken: return Self.nameTaken
        case .tooLong: return L("A language name has at most \(UserLanguage.maxNameLength) characters.")
        case .empty, .full: return nil
        }
    }

    /// Create new (from the template defaults) or Save As (a copy of what is shown) under `name`.
    @discardableResult
    func create(named name: String, copy: Bool) -> Outcome {
        let store = Themes.shared.udls
        if let p = store.check(name: name) { return problemText(p).map(Outcome.error) ?? .cancelled }
        var l = copy ? current : UserLanguage(name: name)
        l.name = name
        if !copy { l.extensions = "" }
        store.put(l)
        selectedName = name
        Themes.shared.udlsChanged()
        reloadPopup(); load()
        NotificationCenter.default.post(name: Self.edited, object: self)
        return .ok
    }

    @discardableResult
    func rename(to name: String) -> Outcome {
        guard let old = selectedName else { return .cancelled }
        if name == old { return .ok }
        let store = Themes.shared.udls
        if let p = store.check(name: name, except: old) { return problemText(p).map(Outcome.error) ?? .cancelled }
        var l = current
        l.name = name
        store.put(l, replacing: old)
        selectedName = name
        Themes.shared.udlsChanged(renamed: (old, name))
        reloadPopup(); load()
        NotificationCenter.default.post(name: Self.edited, object: self)
        return .ok
    }

    func removeCurrent() {
        guard let name = selectedName else { return }
        Themes.shared.udls.remove(named: name)
        selectedName = nil
        Themes.shared.udlsChanged(removed: name)
        reloadPopup(); load()
        NotificationCenter.default.post(name: Self.edited, object: self)
    }

    private func createAction() { askName(title: L("Create New Language..."), initial: "") { self.create(named: $0, copy: false) } }

    private func saveAsAction() {
        askName(title: selectedName == nil ? L("Create New Language...") : L("Save Current Language Name As..."), initial: "") {
            self.create(named: $0, copy: self.selectedName != nil)
        }
    }

    private func renameAction() {
        guard let n = selectedName else { return }
        askName(title: L("Rename Current Language Name"), initial: n) { self.rename(to: $0) }
    }

    /// Asks for a name until it is accepted or the user cancels (a taken name shows the UDL Error, then asks again).
    private func askName(title: String, initial: String, _ attempt: (String) -> Outcome) {
        var value = initial, title = title
        while let name = UI.askName(title: title, value: value, window: view.window) {
            switch attempt(name) {
            case .ok, .cancelled: return
            case .error(let text):
                UI.message(text, title: L("UDL Error"))
                value = name
                if text == Self.nameTaken { title = L("Rename Current Language Name") }
            }
        }
    }

    private func removeAction() {
        guard selectedName != nil else { return }
        let a = NSAlert()
        a.messageText = L("Remove the current language")
        a.informativeText = L("Are you sure?")
        a.addButton(withTitle: L("Yes"))
        a.addButton(withTitle: L("No"))
        if a.runModal() == .alertFirstButtonReturn { removeCurrent() }
    }

    private func importAction() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.xml]
        p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        UI.message(importFiles(p.urls) ? L("Import successful.") : L("Failed to import."))
    }

    /// Imports UDL files (Notepad++'s format). True when every file was read.
    @discardableResult
    func importFiles(_ urls: [URL]) -> Bool {
        var ok = !urls.isEmpty
        for u in urls { do { try Themes.shared.udls.importFile(u) } catch { ok = false } }
        Themes.shared.udlsChanged()
        reloadPopup()
        NotificationCenter.default.post(name: Self.edited, object: self)
        return ok
    }

    private func exportAction() {
        guard selectedName != nil else {
            UI.message(L("Before exporting, save your language definition by clicking \"Save As...\" button"))
            return
        }
        let p = NSSavePanel()
        p.allowedContentTypes = [.xml]
        p.nameFieldStringValue = current.name + ".xml"
        guard p.runModal() == .OK, let url = p.url else { return }
        UI.message(export(to: url) ? L("Export successful.") : L("Failed to export."))
    }

    @discardableResult
    func export(to url: URL) -> Bool {
        (try? UserLanguage.xml([current]).write(to: url, options: .atomic)) != nil
    }
}

/// The Styler dialog of the UDL window: font, colours (each can be inherited, shown as "Transparent") and nesting.
final class UDLStylerSheet: NSObject {
    var onOK: ((UserLanguage.Style) -> Void)?
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420), styleMask: [.titled], backing: .buffered, defer: true)
    private var value: UserLanguage.Style
    private let style: Int
    private var handlers: [UI.Handler] = []
    let fontPopup = UI.fontPopup()
    let sizeCombo = UI.sizeCombo()
    let bold = NSButton(checkboxWithTitle: L("Bold"), target: nil, action: nil)
    let italic = NSButton(checkboxWithTitle: L("Italic"), target: nil, action: nil)
    let underline = NSButton(checkboxWithTitle: L("Underline"), target: nil, action: nil)
    let fg = InheritableColor(inheritTitle: "Transparent")
    let bg = InheritableColor(inheritTitle: "Transparent")
    private(set) var nesting: [NSButton] = []
    private weak var parent: NSWindow?

    init(style: Int, value: UserLanguage.Style, theme: Theme, defaults: UserLanguage.Style) {
        self.style = style
        self.value = value
        super.init()
        panel.title = L("Styler Dialog")
        UI.selectFont(fontPopup, value.font)
        sizeCombo.stringValue = value.size > 0 ? String(value.size) : ""
        bold.state = value.bold ? .on : .off
        italic.state = value.italic ? .on : .off
        underline.state = value.underline ? .on : .off
        // An inherited colour shows what it resolves to.
        let base = theme.data.defaultStyle
        let inheritFG = style == 0 || defaults.fgInherit ? base.fg : defaults.fg
        let inheritBG = style == 0 || defaults.bgInherit ? base.bg : defaults.bg
        fg.rgb = value.fgInherit ? inheritFG : value.fg; fg.inherited = value.fgInherit
        bg.rgb = value.bgInherit ? inheritBG : value.bg; bg.inherited = value.bgInherit
        fg.well.setAccessibilityLabel(L("Foreground color")); bg.well.setAccessibilityLabel(L("Background color"))

        let font = UI.box(L("Font options"), UI.column([UI.form([(L("Name:"), fontPopup), (L("Size:"), sizeCombo)]), UI.row([bold, italic, underline])]))
        let colours = UI.row([UI.box(L("Foreground color"), fg), UI.box(L("Background color"), bg)], spacing: 8)
        let allows = UserLanguage.allowsNesting(style)
        for (i, t) in UserLanguage.nestingLabels.enumerated() {
            let b = NSButton(checkboxWithTitle: t, target: nil, action: nil)
            b.state = value.nesting & (1 << i) != 0 ? .on : .off
            b.isEnabled = allows
            nesting.append(b)
        }
        // Columns: delimiters 1–8 | comments, operators, numbers | keywords 1–8.
        let colA = UI.column(Array(nesting[0..<8]), spacing: 3)
        let colB = UI.column([nesting[8], nesting[9], nesting[18], nesting[19], nesting[20]], spacing: 3)
        let colC = UI.column(Array(nesting[10..<18]), spacing: 3)
        let nestRow = UI.row([colA, colB, colC], spacing: 18)
        nestRow.alignment = .top
        let nest = UI.box(L("Nesting"), nestRow)

        let ok = UI.button(L("OK"), &handlers) { [weak self] _ in self?.finish(true) }
        ok.keyEquivalent = "\r"
        let cancel = UI.button(L("Cancel"), &handlers) { [weak self] _ in self?.finish(false) }
        cancel.keyEquivalent = "\u{1b}"
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = UI.row([gap, cancel, ok])
        let stack = UI.column([UI.label(UserLanguage.styleLabels[style], bold: true), font, colours, nest, buttons], spacing: 10)
        buttons.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        let cv = NSView()
        cv.addSubview(stack)
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: cv.topAnchor, constant: 14),
                                     stack.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 16),
                                     stack.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -16),
                                     stack.bottomAnchor.constraint(equalTo: cv.bottomAnchor, constant: -14)])
        panel.contentView = cv
        panel.setContentSize(cv.fittingSize)
    }

    /// What the controls hold now.
    var result: UserLanguage.Style {
        var v = value
        v.font = fontPopup.indexOfSelectedItem <= 0 ? "" : (fontPopup.titleOfSelectedItem ?? "")
        v.size = Int(sizeCombo.stringValue.trimmingCharacters(in: .whitespaces)) ?? 0
        v.bold = bold.state == .on; v.italic = italic.state == .on; v.underline = underline.state == .on
        v.fgInherit = fg.inherited; v.bgInherit = bg.inherited
        if !fg.inherited { v.fg = fg.rgb }
        if !bg.inherited { v.bg = bg.rgb }
        if UserLanguage.allowsNesting(style) {
            v.nesting = nesting.enumerated().reduce(0) { $0 | ($1.element.state == .on ? 1 << $1.offset : 0) }
        }
        return v
    }

    private var keepAlive: UDLStylerSheet?
    func present(over window: NSWindow?) {
        keepAlive = self
        parent = window
        if let window { window.beginSheet(panel) } else { panel.center(); panel.makeKeyAndOrderFront(nil) }
    }

    func finish(_ ok: Bool) {
        if ok { onOK?(result) }
        NSColorPanel.shared.orderOut(nil)
        if let p = parent { p.endSheet(panel) } else { panel.orderOut(nil) }
        keepAlive = nil
    }
}
