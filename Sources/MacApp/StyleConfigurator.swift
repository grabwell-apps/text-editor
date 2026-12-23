import AppKit
import ScintillaKit
import Lexilla
import EditorCore

/// Settings › Style Configurator…: chooses the theme for the current appearance and edits its Global Styles, language
/// styles, Search result styles, user extensions and user keywords. Changes preview live in every window; Save & Close
/// writes them (to the user's copy of a bundled theme), Cancel puts everything back.
final class StyleConfigurator: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate,
                               NSTextFieldDelegate, NSTextViewDelegate, NSComboBoxDelegate {
    static let shared = StyleConfigurator()
    static let globalStylesRow = L("Global Styles"), searchResultRow = L("Search result"), embeddedJSRow = "JavaScript (embedded)"
    static let discardMessage = L("Unsaved changes are about to be discarded! Do you want to save your changes before switching themes?")

    /// The theme as it was when opened (or last saved) and the working copy shown everywhere.
    private(set) var original = ThemeData(name: "", dark: false)
    private(set) var work = ThemeData(name: "", dark: false)
    private(set) var originalOverride: OverrideFlags = []
    var isModified: Bool { work != original || AppState.shared.settings.globalOverride != originalOverride }

    private var handlers: [UI.Handler] = []
    let themePopup = NSPopUpButton()
    private var duplicateButton: NSButton!, resetButton: NSButton!
    let languageTable = NSTableView(), styleTable = NSTableView()
    private let heading = UI.label("", bold: true)
    let fg = InheritableColor(inheritTitle: "Inherit"), bg = InheritableColor(inheritTitle: "Inherit")
    let fontPopup = UI.fontPopup(), sizeCombo = UI.sizeCombo()
    let bold = NSButton(checkboxWithTitle: L("Bold"), target: nil, action: nil)
    let italic = NSButton(checkboxWithTitle: L("Italic"), target: nil, action: nil)
    let underline = NSButton(checkboxWithTitle: L("Underline"), target: nil, action: nil)
    private var colourBox: GroupBox!, fontBox: GroupBox!, extBox: GroupBox!, keywordBox: GroupBox!, overrideBox: GroupBox!
    private let defaultExt = NSTextField(labelWithString: "")
    let userExt = NSTextField(string: "")
    let keywordSet = NSPopUpButton()
    private var defaultKeywords: NSTextView!, userKeywords: NSTextView!
    private var overrideChecks: [(OverrideFlags, NSButton)] = []
    private var settingsLink: NSButton!
    private var saveButton: NSButton!, transparency: NSButton!, slider: NSSlider!
    private var loading = false

    /// Rows of the Language list: Global Styles, the languages, Search result.
    private(set) var languageRows: [String] = []
    private var languagesByRow: [String: Language] = [:]
    /// (style key, label) for the selected language.
    private(set) var styleRows: [(String, String)] = []

    private init() {
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 860, height: 560), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                        backing: .buffered, defer: true)
        w.title = L("Style Configurator")
        w.isFloatingPanel = false
        w.hidesOnDeactivate = false
        w.isReleasedWhenClosed = false
        super.init(window: w)
        w.delegate = self
        build()
        if AppState.shared.persistent { w.setFrameAutosaveName("StyleConfigurator") }
        NotificationCenter.default.addObserver(forName: Themes.changed, object: nil, queue: .main) { [weak self] _ in self?.appearanceMaybeChanged() }
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Showing

    func show(from main: MainWindowController?) {
        if window?.isVisible != true { beginEditing() }
        if window?.frameAutosaveName.isEmpty != false || window?.frame.origin == .zero { window?.center() }
        showWindow(nil)
    }

    /// Takes the current theme as the starting point.
    func beginEditing() {
        let t = Themes.shared
        Themes.shared.preview = nil
        original = t.currentTheme.data
        work = original
        originalOverride = AppState.shared.settings.globalOverride
        reloadThemes()
        reloadLanguages()
        refreshEditor()
        applyTransparency()
    }

    /// Theme files were imported.
    func themesChanged() { if window?.isVisible == true { reloadThemes() } }

    private var shownDark: Bool?
    private func appearanceMaybeChanged() {
        guard window?.isVisible == true else { return }
        let dark = Themes.shared.isDark(NSApp.effectiveAppearance)
        if let s = shownDark, s != dark, !isModified { beginEditing() }
        shownDark = dark
    }

    // MARK: Building

    private func build() {
        let s = AppState.shared.settings
        let th = UI.Handler { [weak self] _ in self?.themeChosen() }; handlers.append(th)
        themePopup.target = th; themePopup.action = #selector(UI.Handler.fire(_:))
        themePopup.setAccessibilityLabel(L("Select theme"))
        duplicateButton = UI.button(L("Duplicate…"), &handlers) { [weak self] _ in self?.duplicateAction() }
        resetButton = UI.button(L("Reset"), &handlers) { [weak self] _ in self?.resetAction() }
        resetButton.toolTip = L("Bring back this theme as \(AppFolders.appName) ships it")
        let top = UI.row([UI.label(L("Select theme:")), themePopup, duplicateButton, resetButton])

        func list(_ tv: NSTableView, _ title: String, width: CGFloat) -> NSView {
            let col = NSTableColumn(identifier: .init(title))
            col.title = L(UIText(key: title))
            tv.addTableColumn(col)
            tv.headerView = nil
            tv.dataSource = self
            tv.delegate = self
            tv.rowSizeStyle = .small
            tv.style = .plain
            tv.setAccessibilityLabel(title)
            let sv = NSScrollView()
            sv.documentView = tv
            sv.hasVerticalScroller = true
            sv.borderType = .bezelBorder
            sv.translatesAutoresizingMaskIntoConstraints = false
            sv.widthAnchor.constraint(equalToConstant: width).isActive = true
            sv.heightAnchor.constraint(greaterThanOrEqualToConstant: 240).isActive = true
            let c = UI.column([UI.label(title + ":"), sv], spacing: 4)
            sv.bottomAnchor.constraint(equalTo: c.bottomAnchor).isActive = true
            return c
        }
        let langList = list(languageTable, "Language", width: 170) // l10n
        let styleList = list(styleTable, "Style", width: 190) // l10n

        for c in [fg, bg] { c.onChange = { [weak self] in self?.controlsChanged() } }
        fg.well.setAccessibilityLabel(L("Foreground colour")); bg.well.setAccessibilityLabel(L("Background colour"))
        colourBox = UI.box(L("Colour Style"), UI.form([(L("Foreground colour"), fg), (L("Background colour"), bg)]))
        let ch = UI.Handler { [weak self] _ in self?.controlsChanged() }; handlers.append(ch)
        for b in [bold, italic, underline] { b.target = ch; b.action = #selector(UI.Handler.fire(_:)) }
        fontPopup.target = ch; fontPopup.action = #selector(UI.Handler.fire(_:))
        sizeCombo.target = ch; sizeCombo.action = #selector(UI.Handler.fire(_:))
        sizeCombo.delegate = self
        fontPopup.setAccessibilityLabel(L("Font name")); sizeCombo.setAccessibilityLabel(L("Font size"))
        fontBox = UI.box(L("Font Style"), UI.column([UI.form([(L("Font name:"), fontPopup), (L("Font size:"), sizeCombo)]), UI.row([bold, italic, underline])]))

        userExt.delegate = self
        userExt.placeholderString = L("space-separated, no dots")
        userExt.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        defaultExt.lineBreakMode = .byTruncatingTail
        defaultExt.textColor = .secondaryLabelColor
        defaultExt.widthAnchor.constraint(lessThanOrEqualToConstant: 300).isActive = true
        extBox = UI.box(L("Extensions"), UI.form([(L("Default ext.:"), defaultExt), (L("User ext.:"), userExt)]))

        let kh = UI.Handler { [weak self] _ in self?.loadKeywords() }; handlers.append(kh)
        keywordSet.target = kh; keywordSet.action = #selector(UI.Handler.fire(_:))
        keywordSet.setAccessibilityLabel(L("Keyword set"))
        let (dsv, dtv) = UI.textBox(height: 70)
        dtv.isEditable = false
        dtv.textColor = .secondaryLabelColor
        defaultKeywords = dtv
        let (usv, utv) = UI.textBox(height: 70)
        utv.delegate = self
        userKeywords = utv
        let kcol = UI.column([keywordSet, UI.label(L("Default keywords"), small: true), dsv, UI.label(L("User-defined keywords"), small: true), usv], spacing: 3)
        for v in [dsv, usv] { v.trailingAnchor.constraint(equalTo: kcol.trailingAnchor).isActive = true }
        keywordBox = UI.box(L("Keywords"), kcol)
        keywordBox.stretchContent()

        for (flag, title) in OverrideFlags.labels {
            let b = UI.check(title, &handlers) { [weak self] b in
                var f = AppState.shared.settings.globalOverride
                if b.state == .on { f.insert(flag) } else { f.remove(flag) }
                AppState.shared.settings.globalOverride = f
                self?.updatePreview()
            }
            overrideChecks.append((flag, b))
        }
        let what = UI.label(L("What is Global override? Each ticked attribute of this style replaces that attribute in every ")
                            + "language style, so syntax colours disappear for it.", small: true)
        what.textColor = .secondaryLabelColor
        what.lineBreakMode = .byWordWrapping
        what.preferredMaxLayoutWidth = 360
        what.setContentHuggingPriority(.defaultLow, for: .horizontal)
        overrideBox = UI.box(L("Global override"), UI.column(overrideChecks.map(\.1) + [what], spacing: 3))
        settingsLink = UI.link(L("Go to settings"), &handlers) { [weak self] in self?.goToSettings() }

        let editor = UI.column([heading, colourBox, fontBox, overrideBox, extBox, keywordBox, settingsLink], spacing: 8)
        for b in [colourBox!, fontBox!, extBox!, keywordBox!, overrideBox!] { b.trailingAnchor.constraint(equalTo: editor.trailingAnchor).isActive = true }
        let editorScroll = NSScrollView()
        editorScroll.translatesAutoresizingMaskIntoConstraints = false
        UI.scrolling(editor, in: editorScroll, minWidth: 380)
        editorScroll.hasHorizontalScroller = false
        editorScroll.widthAnchor.constraint(greaterThanOrEqualToConstant: 400).isActive = true

        let body = UI.row([langList, styleList, editorScroll], spacing: 10)
        body.alignment = .top
        for v in [langList, styleList, editorScroll] { v.bottomAnchor.constraint(equalTo: body.bottomAnchor).isActive = true }
        editorScroll.topAnchor.constraint(equalTo: body.topAnchor).isActive = true

        transparency = UI.check(L("Transparency"), &handlers) { [weak self] b in
            AppState.shared.settings.styleConfiguratorTransparent = b.state == .on; self?.applyTransparency()
        }
        transparency.state = s.styleConfiguratorTransparent ? .on : .off
        let sh = UI.Handler { [weak self] sender in
            AppState.shared.settings.styleConfiguratorAlpha = Int((sender as? NSSlider)?.doubleValue ?? 200); self?.applyTransparency()
        }
        handlers.append(sh)
        slider = NSSlider(value: Double(s.styleConfiguratorAlpha), minValue: 20, maxValue: 255, target: sh, action: #selector(UI.Handler.fire(_:)))
        slider.widthAnchor.constraint(equalToConstant: 110).isActive = true
        let cancel = UI.button(L("Cancel"), &handlers) { [weak self] _ in self?.cancel() }
        cancel.keyEquivalent = "\u{1b}"
        saveButton = UI.button(L("Save & Close"), &handlers) { [weak self] _ in self?.saveAndClose() }
        saveButton.keyEquivalent = "\r"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let bottom = UI.row([transparency, slider, spacer, cancel, saveButton])

        let stack = UI.column([top, body, bottom], spacing: 10)
        for v in [body, bottom] { v.trailingAnchor.constraint(equalTo: stack.trailingAnchor).isActive = true }
        stack.translatesAutoresizingMaskIntoConstraints = false
        let cv = NSView()
        cv.addSubview(stack)
        NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: cv.topAnchor, constant: 12),
                                     stack.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 14),
                                     stack.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -14),
                                     stack.bottomAnchor.constraint(equalTo: cv.bottomAnchor, constant: -12)])
        window?.contentView = cv
        // Everything fits at the minimum size; the style editor scrolls when the window is short.
        window?.contentMinSize = NSSize(width: 820, height: 420)
    }

    // MARK: Lists

    private func reloadThemes() {
        let store = Themes.shared.store
        themePopup.removeAllItems()
        for n in store.names { themePopup.addItem(withTitle: n) }
        if themePopup.item(withTitle: work.name) == nil { themePopup.addItem(withTitle: work.name) }
        themePopup.selectItem(withTitle: work.name)
        resetButton.isHidden = !store.isModifiedBundled(work.name)
        shownDark = Themes.shared.isDark(NSApp.effectiveAppearance)
        updateButtons()
    }

    private func reloadLanguages() {
        var langs = AppState.shared.catalog.languages.filter { !$0.hidden && $0.id != "normal" && !$0.styles.isEmpty }.map { ($0.name, $0) }
        // Script inside HTML has its own colours (row LM16).
        if let js = AppState.shared.catalog.language(id: Language.embeddedJS) { langs.append((Self.embeddedJSRow, js)) }
        langs.sort { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
        languagesByRow = Dictionary(uniqueKeysWithValues: langs)
        languageRows = [Self.globalStylesRow] + langs.map(\.0) + [Self.searchResultRow]
        let keep = languageTable.selectedRow
        languageTable.reloadData()
        languageTable.selectRowIndexes([max(0, min(keep, languageRows.count - 1))], byExtendingSelection: false)
        reloadStyles()
    }

    var selectedLanguageRow: String { languageRows.indices.contains(languageTable.selectedRow) ? languageRows[languageTable.selectedRow] : Self.globalStylesRow }
    var selectedLanguage: Language? { languagesByRow[selectedLanguageRow] }

    private func reloadStyles() {
        switch selectedLanguageRow {
        case Self.globalStylesRow: styleRows = GlobalStyle.all.map { ($0.id, $0.label) }
        case Self.searchResultRow: styleRows = SearchResultStyle.labels.map { (String($0.0), $0.1) }
        default:
            let l = selectedLanguage
            styleRows = (l?.styles ?? [:]).compactMap { k, v in Int(k).map { ($0, k, v.label ?? v.meaning) } }
                .sorted { $0.0 < $1.0 }.map { ($0.1, $0.2) }
        }
        styleTable.reloadData()
        styleTable.selectRowIndexes([0], byExtendingSelection: false)
        refreshEditor()
    }

    func numberOfRows(in tv: NSTableView) -> Int { tv === languageTable ? languageRows.count : styleRows.count }

    func tableView(_ tv: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        PanelBase.cell(tv, tv === languageTable ? "lang" : "style", text: tv === languageTable ? languageRows[row] : styleRows[row].1)
    }

    func tableViewSelectionDidChange(_ n: Notification) {
        if (n.object as? NSTableView) === languageTable { reloadStyles() } else { refreshEditor() }
    }

    /// Selects a language row and a style row by their titles (self-test and "Go to" links).
    func select(language: String, style: String? = nil) {
        if let i = languageRows.firstIndex(of: language) { languageTable.selectRowIndexes([i], byExtendingSelection: false) }
        reloadStyles()
        if let style, let j = styleRows.firstIndex(where: { $0.1 == style || $0.0 == style }) {
            styleTable.selectRowIndexes([j], byExtendingSelection: false)
            refreshEditor()
        }
    }

    // MARK: The style being edited

    private enum Target { case global(GlobalStyle), language(Language, String, Language.Style), searchResult(String) }
    private var target: Target? {
        let row = styleTable.selectedRow
        guard styleRows.indices.contains(row) else { return nil }
        let key = styleRows[row].0
        switch selectedLanguageRow {
        case Self.globalStylesRow: return GlobalStyle.named(key).map(Target.global)
        case Self.searchResultRow: return .searchResult(key)
        default:
            guard let l = selectedLanguage, let st = l.styles[key] else { return nil }
            return .language(l, key, st)
        }
    }

    /// The style's own settings (what Inherit leaves out) and what it looks like with inheritance applied.
    private func specs() -> (own: StyleSpec, shown: StyleSpec, uses: GlobalStyle.Uses) {
        let base = work.defaultStyle
        let baseSpec = StyleSpec(fg: base.fg, bg: base.bg, font: base.font, size: base.size,
                                 fontStyle: (base.bold ? 1 : 0) | (base.italic ? 2 : 0) | (base.underline ? 4 : 0))
        switch target {
        case .global(let g)?:
            let own = work.globals[g.id] ?? StyleSpec()
            return (own, g.id == "default" ? baseSpec : StyleSpec(fg: base.fg, bg: base.bg, fontStyle: 0).overlaid(by: own), g.uses)
        case .language(let l, let key, let st)?:
            let own = work.languages[l.id]?[key] ?? StyleSpec()
            let shown = baseSpec.overlaid(by: work.paletteSpec(meaning: st.meaning, bold: st.bold, italic: st.italic)).overlaid(by: own)
            return (own, shown, .all)
        case .searchResult(let key)?:
            let own = work.languages[SearchResultStyle.languageID]?[key] ?? StyleSpec()
            return (own, StyleSpec(fg: base.fg, bg: base.bg, fontStyle: 0).overlaid(by: own), key == "5" ? .bg : .all)
        case nil:
            return (StyleSpec(), baseSpec, [])
        }
    }

    private func refreshEditor() {
        loading = true
        defer { loading = false }
        let (own, shown, uses) = specs()
        var isDefault = false, isOverride = false, page: String?
        switch target {
        case .global(let g)?:
            heading.stringValue = L("Global Styles : \(g.label)")
            isDefault = g.id == "default"; isOverride = g.id == "globalOverride"; page = g.settingsPage
        case .language(let l, _, _)?: heading.stringValue = "\(l.name) : \(styleRows[styleTable.selectedRow].1)"
        case .searchResult?: heading.stringValue = L("Search result : \(styleRows[styleTable.selectedRow].1)")
        case nil: heading.stringValue = ""
        }
        fg.rgb = shown.fg ?? 0; fg.inherited = own.fg == nil && !isDefault
        bg.rgb = shown.bg ?? 0xFFFFFF; bg.inherited = own.bg == nil && !isDefault
        fg.enabled = uses.contains(.fg); bg.enabled = uses.contains(.bg)
        fg.inherit.isEnabled = uses.contains(.fg) && !isDefault
        bg.inherit.isEnabled = uses.contains(.bg) && !isDefault
        let fontUsed = uses.contains(.font)
        UI.selectFont(fontPopup, own.font ?? "")
        sizeCombo.stringValue = own.size.map(String.init) ?? ""
        let fs = shown.fontStyle ?? 0
        bold.state = fs & 1 != 0 ? .on : .off; italic.state = fs & 2 != 0 ? .on : .off; underline.state = fs & 4 != 0 ? .on : .off
        for c in [fontPopup, sizeCombo, bold, italic, underline] as [NSControl] { c.isEnabled = fontUsed }
        fontBox.isHidden = !fontUsed && !uses.isEmpty && !isOverride
        overrideBox.isHidden = !isOverride
        let flags = AppState.shared.settings.globalOverride
        for (f, b) in overrideChecks { b.state = flags.contains(f) ? .on : .off }
        settingsLink.isHidden = page == nil
        settingsLink.toolTip = page.map { "Preferences › \($0)" }
        if case .language(let l, _, _)? = target {
            extBox.isHidden = false
            defaultExt.stringValue = l.extensions.joined(separator: " ")
            userExt.stringValue = work.userExtensions[l.id] ?? ""
            loadKeywordSets(l)
        } else {
            extBox.isHidden = true
            keywordBox.isHidden = true
        }
        updateButtons()
    }

    // MARK: Keywords

    private lazy var probe = ScintillaView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
    private var keywordLanguage: String?

    /// The lexer's keyword sets ("Keyword set n: description") for the language.
    func keywordSetNames(_ l: Language) -> [String] {
        guard l.lexer != "null", let lexer = CreateLexer(l.lexer) else { return [] }
        probe.send(SCI_SETILEXER, 0, Int(bitPattern: lexer))
        let n = probe.send(SCI_DESCRIBEKEYWORDSETS)
        var buf = [UInt8](repeating: 0, count: n + 1)
        buf.withUnsafeMutableBytes { _ = probe.send(SCI_DESCRIBEKEYWORDSETS, 0, Int(bitPattern: $0.baseAddress)) }
        let text = String(decoding: buf.prefix(n), as: UTF8.self)
        let names = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        return names.enumerated().map { "Keyword set \($0.offset + 1): \($0.element.isEmpty ? "(no description)" : $0.element)" }
    }

    private func loadKeywordSets(_ l: Language) {
        if keywordLanguage != l.id {
            keywordLanguage = l.id
            keywordSet.removeAllItems()
            for n in keywordSetNames(l).prefix(9) { keywordSet.addItem(withTitle: n) }
            // A set that only the app's language table fills (no description from the lexer) still shows.
            if keywordSet.numberOfItems == 0 && !l.keywords.isEmpty {
                for i in l.keywords.indices { keywordSet.addItem(withTitle: L("Keyword set \(i + 1)")) }
            }
        }
        keywordBox.isHidden = keywordSet.numberOfItems == 0
        loadKeywords()
    }

    private func loadKeywords() {
        guard let l = selectedLanguage else { return }
        let i = max(0, keywordSet.indexOfSelectedItem)
        let wasLoading = loading
        loading = true
        defaultKeywords.string = i < l.keywords.count ? l.keywords[i] : ""
        userKeywords.string = work.userKeywords[l.id]?[String(i)] ?? ""
        loading = wasLoading
    }

    // MARK: Editing

    func controlTextDidChange(_ n: Notification) {
        if (n.object as? NSTextField) === userExt, let l = selectedLanguage {
            let v = userExt.stringValue.trimmingCharacters(in: .whitespaces)
            change { $0.userExtensions[l.id] = v.isEmpty ? nil : v }
        } else if (n.object as? NSComboBox) === sizeCombo { controlsChanged() }
    }
    func comboBoxSelectionDidChange(_ n: Notification) { DispatchQueue.main.async { self.controlsChanged() } }

    func textDidChange(_ n: Notification) {
        guard (n.object as? NSTextView) === userKeywords, let l = selectedLanguage, !loading else { return }
        let i = String(max(0, keywordSet.indexOfSelectedItem))
        let v = userKeywords.string
        change { t in
            var d = t.userKeywords[l.id] ?? [:]
            d[i] = v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : v
            t.userKeywords[l.id] = d.isEmpty ? nil : d
        }
    }

    /// The colour, font and decoration controls were changed: writes the style's own settings.
    func controlsChanged() {
        guard !loading else { return }
        let (own, shown, uses) = specs()
        var s = own
        if uses.contains(.fg) { s.fg = fg.inherited ? nil : fg.rgb }
        if uses.contains(.bg) { s.bg = bg.inherited ? nil : bg.rgb }
        let font = fontPopup.indexOfSelectedItem <= 0 ? nil : fontPopup.titleOfSelectedItem
        s.font = font
        let size = Int(sizeCombo.stringValue.trimmingCharacters(in: .whitespaces))
        s.size = size
        let fs = (bold.state == .on ? 1 : 0) | (italic.state == .on ? 2 : 0) | (underline.state == .on ? 4 : 0)
        s.fontStyle = fs == (shown.fontStyle ?? 0) ? own.fontStyle : fs
        if fg.inherited { fg.rgb = shown.fg ?? fg.rgb }
        switch target {
        case .global(let g)?: change { $0.globals[g.id] = s.isEmpty ? nil : s }
        case .language(let l, let key, _)?:
            change { t in
                var d = t.languages[l.id] ?? [:]
                d[key] = s.isEmpty ? nil : s
                t.languages[l.id] = d.isEmpty ? nil : d
            }
        case .searchResult(let key)?:
            change { t in
                var d = t.languages[SearchResultStyle.languageID] ?? [:]
                d[key] = s.isEmpty ? nil : s
                t.languages[SearchResultStyle.languageID] = d
            }
        case nil: break
        }
        // Inherited colours follow what they inherit from.
        loading = true
        let after = specs().shown
        if fg.inherited, let v = after.fg { fg.rgb = v }
        if bg.inherited, let v = after.bg { bg.rgb = v }
        loading = false
    }

    private func change(_ body: (inout ThemeData) -> Void) {
        guard !loading else { return }
        var t = work
        body(&t)
        guard t != work else { return }
        work = t
        updatePreview()
    }

    private func updatePreview() {
        Themes.shared.preview = isModified ? work : nil
        if !isModified { Themes.shared.applyEverywhere() }
        Themes.shared.refreshExtensions()
        updateButtons()
    }

    private func updateButtons() {
        saveButton?.isEnabled = isModified
    }

    // MARK: Commands

    private func themeChosen() {
        guard let name = themePopup.titleOfSelectedItem, name != work.name else { return }
        if work != original {
            let a = NSAlert()
            a.messageText = Self.discardMessage
            a.addButton(withTitle: L("Yes"))
            a.addButton(withTitle: L("No"))
            if a.runModal() == .alertFirstButtonReturn { save() }
        }
        switchTheme(to: name)
    }

    /// Makes `name` the theme of the current appearance and edits it.
    func switchTheme(to name: String) {
        Themes.shared.preview = nil
        Themes.shared.select(name)
        original = Themes.shared.currentTheme.data
        work = original
        reloadThemes()
        reloadLanguages()
    }

    /// Writes the working copy (to the user's themes folder) and makes it the saved state.
    @discardableResult
    func save() -> Bool {
        do {
            if work != original { try Themes.shared.store.save(work) }
            original = work
            originalOverride = AppState.shared.settings.globalOverride
            Themes.shared.preview = nil
            Themes.shared.reloadThemes()
            reloadThemes()
            return true
        } catch {
            UI.message(L("Cannot save the theme."), info: error.localizedDescription)
            return false
        }
    }

    func saveAndClose() {
        guard save() else { return }
        window?.orderOut(nil)
    }

    /// Puts every style back as it was when the window opened, and closes.
    func cancel() {
        revert()
        window?.orderOut(nil)
    }

    func revert() {
        work = original
        AppState.shared.settings.globalOverride = originalOverride
        Themes.shared.preview = nil
        Themes.shared.applyEverywhere()
        Themes.shared.refreshExtensions()
        refreshEditor()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { cancel(); return false }

    private func duplicateAction() {
        guard let name = UI.askName(title: L("Duplicate Theme"), value: work.name + " copy", window: window), !name.isEmpty else { return }
        if Themes.shared.store.theme(named: name) != nil { UI.message(L("A theme with this name already exists.")); return }
        duplicate(as: name)
    }

    /// Saves the working copy under a new name and switches to it.
    func duplicate(as name: String) {
        var t = work
        t.name = name
        do { try Themes.shared.store.save(t) } catch { UI.message(L("Cannot save the theme."), info: error.localizedDescription); return }
        work = original
        Themes.shared.preview = nil
        Themes.shared.reloadThemes()
        switchTheme(to: name)
    }

    private func resetAction() {
        let a = NSAlert()
        a.messageText = L("Reset the theme \"\(work.name)\"?")
        a.informativeText = L("Your changes to this theme are removed and it comes back as \(AppFolders.appName) ships it.")
        a.addButton(withTitle: L("Reset"))
        a.addButton(withTitle: L("Cancel"))
        if a.runModal() == .alertFirstButtonReturn { reset() }
    }

    func reset() {
        let name = work.name
        Themes.shared.store.reset(name)
        Themes.shared.preview = nil
        Themes.shared.reloadThemes()
        switchTheme(to: name)
    }

    private func goToSettings() {
        guard case .global(let g)? = target else { return }
        Self.openSettings(for: g)
    }

    /// Opens the Preferences page that owns a global style's setting and points at the control.
    static func openSettings(for g: GlobalStyle) {
        guard let page = g.settingsPage else { return }
        if let label = Self.settingLabels[g.id] {
            PreferencesWindowController.shared.show(page: page, pointingAt: label)
        } else {
            PreferencesWindowController.shared.show(page: page)
        }
    }

    /// The group or control on the Preferences page that each global style's setting lives in (English labels).
    static let settingLabels: [String: String] = [
        "currentLine": "Current Line Indicator", "caret": "Caret Settings",
        "multiSelection": "Multi-Editing", "multiCaret": "Multi-Editing",
        "edge": "Vertical Edge Settings", "lineNumber": "Line Number", "bookmarkMargin": "Display bookmark",
        "changeHistoryMargin": "Change History", "changeModified": "Change History",
        "changeRevertModified": "Change History", "changeRevertOrigin": "Change History", "changeSaved": "Change History",
        "fold": "Fold Margin Style", "foldActive": "Fold Margin Style", "foldMargin": "Fold Margin Style",
        "smartHighlight": "Smart Highlighting", "tagMatch": "Highlight Matching Tags",
        "tagAttribute": "Highlight tag attributes",
        "tabFocused": "Draw a coloured bar on active tab", "tabUnfocused": "Draw a coloured bar on active tab",
        "tabText": "Look & Feel", "inactiveTabs": "Change inactive tab color",
    ]


    private func applyTransparency() {
        let s = AppState.shared.settings
        window?.alphaValue = s.styleConfiguratorTransparent ? CGFloat(s.styleConfiguratorAlpha) / 255 : 1
    }
}
