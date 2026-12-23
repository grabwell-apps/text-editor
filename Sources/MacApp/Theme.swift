import AppKit
import ScintillaKit
import Lexilla
import UDLLexer
import EditorCore

/// The theme in effect for a window: the app's theme data with colour accessors. Light and dark appearance each
/// have their own chosen theme (Settings › Style Configurator, Preferences › Dark Mode).
struct Theme {
    let data: ThemeData

    static func current(for appearance: NSAppearance) -> Theme { Themes.shared.theme(for: appearance) }

    static func color(_ rgb: Int) -> NSColor { NSColor(hex: UInt32(rgb & 0xFFFFFF)) }
    func fg(_ id: String, _ fallback: Int) -> NSColor { Self.color(data.globalFG(id, fallback)) }
    func bg(_ id: String, _ fallback: Int) -> NSColor { Self.color(data.globalBG(id, fallback)) }
    var isDark: Bool { data.dark }
    var background: NSColor { Self.color(data.defaultStyle.bg) }
    var foreground: NSColor { Self.color(data.defaultStyle.fg) }
    var marginBackground: NSColor { bg("lineNumber", isDark ? 0x26272B : 0xF3F3F5) }
    var marginForeground: NSColor { fg("lineNumber", 0x8A8F98) }
    var caretLine: NSColor { bg("currentLine", isDark ? 0x2A2C31 : 0xEEF2FB) }
    var selection: NSColor { bg("selection", isDark ? 0x2F4A73 : 0xB4CCF2) }
    /// A language meaning's colour (for panels that borrow the editor's colours).
    func meaning(_ m: String) -> NSColor { data.palette[m]?.fg.map(Self.color) ?? foreground }
    /// Tab colour 1–5 (the dark-mode set in dark appearance).
    func tabColor(_ n: Int, dark: Bool) -> NSColor {
        let i = max(1, min(5, n))
        let fallback = [0xF4D35E, 0x7BC67B, 0x7FB2F0, 0xF4A259, 0xF28AB2][i - 1]
        return dark ? bg("tabColorDark\(i)", fallback) : bg("tabColor\(i)", fallback)
    }
}

/// Dark Mode tone colours, in the order of `ToneColors.labels`.
struct Tone {
    let colors: [Int]
    private func c(_ i: Int) -> NSColor { Theme.color(colors[i]) }
    var content: NSColor { c(0) }
    var hot: NSColor { c(1) }
    var control: NSColor { c(2) }
    var dialog: NSColor { c(3) }
    var error: NSColor { c(4) }
    var text: NSColor { c(5) }
    var darkerText: NSColor { c(6) }
    var disabledText: NSColor { c(7) }
    var edge: NSColor { c(8) }
    var link: NSColor { c(9) }
    var edgeHighlight: NSColor { c(10) }
    var edgeDisabled: NSColor { c(11) }
}

/// Scintilla's colour order from 0xRRGGBB.
@inline(__always) func sciColor(_ rgb: Int) -> Int { ((rgb & 0xFF) << 16) | (rgb & 0xFF00) | ((rgb >> 16) & 0xFF) }

/// Themes and user-defined languages for the whole app.
final class Themes {
    static let shared = Themes()
    let store: ThemeStore
    let udls: UserLanguageStore
    private var cache: [String: ThemeData] = [:]
    /// The Style Configurator's working copy: shown everywhere while the window is open, saved or dropped on close.
    var preview: ThemeData? { didSet { applyEverywhere() } }
    /// The unnamed default UDL ("User-Defined"): editable, never saved.
    var template = UserLanguage(name: "")
    static let templateID = UserLanguage.idPrefix
    static let templateName = "User-Defined"

    private init() {
        let app = AppState.shared
        store = ThemeStore(knownLanguages: Set(app.catalog.languages.map(\.id) + [SearchResultStyle.languageID]))
        udls = UserLanguageStore()
        app.catalog.setUserLanguages(udls.languages + [templateEntry])
        refreshExtensions()
    }

    /// The template as a catalogue entry (no extensions, shown as "User-Defined").
    private var templateEntry: UserLanguage { var t = template; t.extensions = ""; return t }

    var settings: EditorSettings { AppState.shared.settings }
    func isDark(_ appearance: NSAppearance) -> Bool { appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    func themeName(dark: Bool) -> String { dark ? settings.darkTheme : settings.lightTheme }

    func data(named name: String, dark: Bool) -> ThemeData {
        if let p = preview, p.name == name { return p }
        if let t = cache[name] { return t }
        let t = store.theme(named: name) ?? store.theme(named: dark ? ThemeStore.defaultDark : ThemeStore.defaultLight)
            ?? ThemeData(name: name, dark: dark)
        cache[name] = t
        return t
    }
    func theme(for appearance: NSAppearance) -> Theme {
        let dark = isDark(appearance)
        return Theme(data: data(named: themeName(dark: dark), dark: dark))
    }
    var currentTheme: Theme { theme(for: NSApp.effectiveAppearance) }

    /// Chooses the theme for the current appearance.
    func select(_ name: String) {
        if isDark(NSApp.effectiveAppearance) { settings.darkTheme = name } else { settings.lightTheme = name }
        refreshExtensions()
        applyEverywhere()
    }

    /// After theme files change on disk (save, reset, import).
    func reloadThemes() { store.reload(); cache = [:]; refreshExtensions(); applyEverywhere() }

    func refreshExtensions() {
        let cat = AppState.shared.catalog
        cat.preferDarkVariants = NSApp.map { isDark($0.effectiveAppearance) } ?? false
        cat.setExtraExtensions(theme(for: NSApp?.effectiveAppearance ?? NSAppearance(named: .aqua)!).data.userExtensions)
    }

    /// Light, Dark or follow macOS (Preferences › Dark Mode).
    func applyAppearance() {
        switch settings.appearanceMode {
        case 0: NSApp.appearance = NSAppearance(named: .aqua)
        case 1: NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
        refreshExtensions()
        applyEverywhere()
    }

    // MARK: Dark Mode tones

    /// Customized tone colours (Black until the user changes them).
    var customToneColors: [Int] {
        let c = settings.customTone
        return c.count == ToneColors.labels.count ? c : ToneColors.preset(0)
    }
    /// The tone colours for our own surfaces in dark appearance (nil in light appearance).
    func tone(for appearance: NSAppearance) -> Tone? {
        guard isDark(appearance) else { return nil }
        let t = settings.darkTone
        return Tone(colors: t == 7 ? customToneColors : ToneColors.preset(t))
    }
    func tonesChanged() { applyEverywhere() }

    static let changed = Notification.Name("TextEditorLookChanged")

    /// Re-applies colours in every window and tells custom-drawn views to redraw.
    func applyEverywhere() {
        for c in MainWindowController.live.allObjects { c.applyLook() }
        // Floating panels draw their own headers too.
        func redraw(_ v: NSView) { if !(v is ScintillaView) { v.needsDisplay = true; v.subviews.forEach(redraw) } }
        for w in NSApp?.windows ?? [] where w is FloatingDockWindow { w.contentView.map(redraw) }
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    // MARK: User-defined languages

    func udl(for lang: Language) -> UserLanguage? {
        guard lang.id.hasPrefix(UserLanguage.idPrefix) else { return nil }
        let name = String(lang.id.dropFirst(UserLanguage.idPrefix.count))
        if name.isEmpty { return template }
        return udls.language(named: name)
    }

    /// One change from the UDL window: documents using the language follow at once; the file is written shortly after.
    func udlEdited(_ l: UserLanguage, isTemplate: Bool) {
        if isTemplate { template = l } else { udls.put(l, replacing: l.name) }
        AppState.shared.catalog.setUserLanguages(udls.languages + [templateEntry])
        refreshExtensions()
        let id = isTemplate ? Self.templateID : UserLanguage.idPrefix + l.name
        for c in MainWindowController.live.allObjects { c.udlEdited(id: id) }
        if !isTemplate { scheduleUDLSave() }
    }

    private var pendingSave: DispatchWorkItem?
    private func scheduleUDLSave() {
        pendingSave?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveUDLsNow() }
        pendingSave = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
    }
    /// Writes pending UDL changes (also at quit).
    func saveUDLsNow() {
        pendingSave?.cancel(); pendingSave = nil
        if AppState.shared.persistent { try? udls.save() }
    }

    /// After a UDL is created, renamed, removed or imported: menus, detection and open documents follow.
    func udlsChanged(renamed: (old: String, new: String)? = nil, removed: String? = nil, save: Bool = true) {
        let cat = AppState.shared.catalog
        cat.setUserLanguages(udls.languages + [templateEntry])
        refreshExtensions()
        if save { saveUDLsNow() }
        MenuBuilder.rebuildLanguageMenu()
        for c in MainWindowController.live.allObjects { c.userLanguagesChanged(renamed: renamed, removed: removed) }
    }
}

/// Indicator and marker numbers the app uses in the editor.
enum Indic {
    static let findMark = 8
    static let token = [9, 10, 11, 12, 13]   // Mark Style 1–5
    static let smart = 14
    static let incremental = 15
    static let live = 16                     // Find window live highlight
}
enum Marker {
    static let bookmark = 20
    /// View › Hide Lines: marks on the lines just above and below a hidden block.
    static let hiddenAbove = 18, hiddenBelow = 19
    static let hiddenMask = (1 << 18) | (1 << 19)
    static let historyMask = (1 << 21) | (1 << 22) | (1 << 23) | (1 << 24)
    /// Change History has its own margin, next to the text, so its bar can be thin.
    static let historyMargin = 3
}

enum EditorLook {
    static var fontName = "Menlo"
    static var fontSize = 13

    /// One-time view setup: margins, folding markers, behaviour shared by every document.
    static func setUpView(_ v: ScintillaView) {
        v.send(SCI_SETMODEVENTMASK, Int(SC_MOD_INSERTTEXT | SC_MOD_DELETETEXT))
        v.send(SCI_SETMARGINTYPEN, 0, Int(SC_MARGIN_NUMBER))
        v.send(SCI_SETMARGINTYPEN, 1, Int(SC_MARGIN_SYMBOL))
        v.send(SCI_SETMARGINWIDTHN, 1, 16)
        v.send(SCI_SETMARGINMASKN, 1, (1 << Marker.bookmark) | Marker.hiddenMask)
        v.send(SCI_SETMARGINTYPEN, Marker.historyMargin, Int(SC_MARGIN_COLOUR))
        v.send(SCI_SETMARGINMASKN, Marker.historyMargin, Marker.historyMask)
        for m in 21...24 { v.send(SCI_MARKERDEFINE, m, Int(SC_MARK_FULLRECT)) }
        v.send(SCI_MARKERDEFINE, Marker.hiddenAbove, Int(SC_MARK_ARROWDOWN))
        v.send(SCI_MARKERDEFINE, Marker.hiddenBelow, Int(SC_MARK_ARROW))
        v.send(SCI_SETMARGINSENSITIVEN, 1, 1)
        v.send(SCI_MARKERDEFINE, Marker.bookmark, Int(SC_MARK_BOOKMARK))
        for i in [Indic.findMark, Indic.smart, Indic.incremental, Indic.live] + Indic.token {
            v.send(SCI_INDICSETSTYLE, i, Int(INDIC_ROUNDBOX))
            v.send(SCI_INDICSETALPHA, i, 90)
            v.send(SCI_INDICSETOUTLINEALPHA, i, 160)
            v.send(SCI_INDICSETUNDER, i, 1)
        }
        for i in [Indic.tagMatch, Indic.tagAttribute] {
            v.send(SCI_INDICSETSTYLE, i, Int(INDIC_ROUNDBOX))
            v.send(SCI_INDICSETALPHA, i, 100)
            v.send(SCI_INDICSETOUTLINEALPHA, i, 150)
            v.send(SCI_INDICSETUNDER, i, 1)
        }
        v.send(SCI_SETMARGINMASKN, 2, Int(bitPattern: UInt(SC_MASK_FOLDERS)))
        v.send(SCI_SETMARGINWIDTHN, 2, 14)
        v.send(SCI_SETMARGINSENSITIVEN, 2, 1)
        for (marker, symbol) in [(SC_MARKNUM_FOLDEROPEN, SC_MARK_BOXMINUS), (SC_MARKNUM_FOLDER, SC_MARK_BOXPLUS),
                                 (SC_MARKNUM_FOLDERSUB, SC_MARK_VLINE), (SC_MARKNUM_FOLDERTAIL, SC_MARK_LCORNER),
                                 (SC_MARKNUM_FOLDEREND, SC_MARK_BOXPLUSCONNECTED), (SC_MARKNUM_FOLDEROPENMID, SC_MARK_BOXMINUSCONNECTED),
                                 (SC_MARKNUM_FOLDERMIDTAIL, SC_MARK_TCORNER)] {
            v.send(SCI_MARKERDEFINE, Int(marker), Int(symbol))
        }
        v.send(SCI_SETAUTOMATICFOLD, Int(SC_AUTOMATICFOLD_SHOW | SC_AUTOMATICFOLD_CLICK | SC_AUTOMATICFOLD_CHANGE))
        v.send(SCI_SETCARETLINEVISIBLE, 1)
        v.send(SCI_SETCARETLINEVISIBLEALWAYS, 1)
        // The current line is part of the background, so a selection on it is drawn over it (under the text, the
        // current line was painted after the selection and hid it).
        v.send(SCI_SETCARETLINELAYER, Int(SC_LAYER_BASE))
        v.send(SCI_SETSCROLLWIDTHTRACKING, 1)
        v.send(SCI_SETSCROLLWIDTH, 1)
        v.keepFullWidth()
        v.send(SCI_SETMULTIPLESELECTION, 1)
        v.send(SCI_SETADDITIONALSELECTIONTYPING, 1)
        v.send(SCI_SETMARGINLEFT, 0, 4)
        v.send(SCI_SETTABWIDTH, 4)
        v.send(SCI_USEPOPUP, Int(SC_POPUP_NEVER))
        v.send(SCI_SETMULTIPASTE, Int(SC_MULTIPASTE_EACH))
        v.send(SCI_SETMOUSESELECTIONRECTANGULARSWITCH, 1)
        applyPreferences(AppState.shared.settings, to: v)
    }

    /// Editing 1/2 and Margins/Border/Edge settings that live in the view.
    static func applyPreferences(_ s: EditorSettings, to v: ScintillaView) {
        // Current line: none, background, or frame.
        v.send(SCI_SETCARETLINEVISIBLE, s.currentLineIndicator == 0 ? 0 : 1)
        v.send(SCI_SETCARETLINEFRAME, s.currentLineIndicator == 2 ? s.currentLineFrameWidth : 0)
        // Caret: width 0-3 (0 hides it), block, or block after the character.
        switch s.caretWidth {
        case 4: v.send(SCI_SETCARETSTYLE, Int(CARETSTYLE_BLOCK))
        case 5: v.send(SCI_SETCARETSTYLE, Int(CARETSTYLE_BLOCK | CARETSTYLE_BLOCK_AFTER))
        default: v.send(SCI_SETCARETSTYLE, Int(CARETSTYLE_LINE)); v.send(SCI_SETCARETWIDTH, s.caretWidth)
        }
        v.send(SCI_SETCARETPERIOD, s.caretBlinkRate >= 2500 ? 0 : s.caretBlinkRate)
        v.send(SCI_SETWRAPINDENTMODE, [Int(SC_WRAPINDENT_FIXED), Int(SC_WRAPINDENT_SAME), Int(SC_WRAPINDENT_INDENT)][s.wrapIndentMode])
        v.send(SCI_SETVIRTUALSPACEOPTIONS, Int(SCVS_RECTANGULARSELECTION) | (s.virtualSpace ? Int(SCVS_USERACCESSIBLE) : 0))
        v.send(SCI_SETENDATLASTLINE, s.scrollBeyondLastLine ? 0 : 1)
        v.send(SCI_SETDRAGDROPENABLED, s.disableDragDrop ? 0 : 1)
        v.send(SCI_SETMULTIPLESELECTION, s.multiEditing ? 1 : 0)
        v.send(SCI_SETADDITIONALSELECTIONTYPING, 1)
        if s.selectedTextForeground { v.send(SCI_SETELEMENTCOLOUR, Int(SC_ELEMENT_SELECTION_TEXT), NSColor.selectedTextColor.sciABGR) }
        else { v.send(SCI_RESETELEMENTCOLOUR, Int(SC_ELEMENT_SELECTION_TEXT)) }
        // Margins.
        applyFoldStyle(s.foldMarginStyle, to: v)
        v.send(SCI_SETMARGINWIDTHN, 1, s.showBookmarkMargin ? 16 : 0)
        v.send(SCI_SETMARGINMASKN, 1, (s.showBookmarkMargin ? 1 << Marker.bookmark : 0) | Marker.hiddenMask)
        v.send(SCI_SETMARGINWIDTHN, Marker.historyMargin, s.changeHistoryInMargin ? s.changeHistoryWidth : 0)
        updateLineNumberWidth(v)
        applyEdges(s, to: v, colour: sciColor(Themes.shared.theme(for: v.effectiveAppearance).data.globalFG("edge", 0xC8C8C8)))
        v.send(SCI_SETMARGINLEFT, 0, 4 + s.paddingLeft)
        v.send(SCI_SETMARGINRIGHT, 0, s.paddingRight)
        // Word characters (Delimiter page).
        if s.useDefaultWordChars && s.extraWordChars.isEmpty { v.send(SCI_SETCHARSDEFAULT) }
        else {
            let base = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"
            v.send(SCI_SETWORDCHARS, 0, string: base + s.extraWordChars.filter { $0.isASCII && !$0.isWhitespace })
        }
        applySymbols(s, to: v)
    }

    /// Invisible Unicode characters shown as labelled boxes by Show Non-Printing Characters.
    static let nonPrinting: [(UInt32, String)] = [(0xA0, "NBSP"), (0xAD, "SHY"), (0x180E, "MVS"), (0x200B, "ZWSP"), (0x200C, "ZWNJ"),
        (0x200D, "ZWJ"), (0x200E, "LRM"), (0x200F, "RLM"), (0x202A, "LRE"), (0x202B, "RLE"), (0x202C, "PDF"), (0x202D, "LRO"),
        (0x202E, "RLO"), (0x2060, "WJ"), (0x2061, "FA"), (0x2062, "IT"), (0x2063, "IS"), (0x2064, "IP"), (0x2066, "LRI"),
        (0x2067, "RLI"), (0x2068, "FSI"), (0x2069, "PDI"), (0xFEFF, "BOM")]
    /// Control characters (C0 except tab and line breaks, DEL, C1) and the Unicode line ends.
    static let controlNames: [(UInt32, String)] = {
        let c0 = ["NUL", "SOH", "STX", "ETX", "EOT", "ENQ", "ACK", "BEL", "BS", "", "", "VT", "FF", "", "SO", "SI", "DLE", "DC1", "DC2",
                  "DC3", "DC4", "NAK", "SYN", "ETB", "CAN", "EM", "SUB", "ESC", "FS", "GS", "RS", "US"]
        var out = c0.enumerated().filter { !$0.element.isEmpty }.map { (UInt32($0.offset), $0.element) }
        out.append((0x7F, "DEL"))
        let c1 = ["PAD", "HOP", "BPH", "NBH", "IND", "NEL", "SSA", "ESA", "HTS", "HTJ", "VTS", "PLD", "PLU", "RI", "SS2", "SS3", "DCS",
                  "PU1", "PU2", "STS", "CCH", "MW", "SPA", "EPA", "SOS", "SGCI", "SCI", "CSI", "ST", "OSC", "PM", "APC"]
        out += c1.enumerated().map { (UInt32(0x80 + $0.offset), $0.element) }
        out += [(0x2028, "LS"), (0x2029, "PS")]
        return out
    }()

    /// View › Show Symbol settings.
    static func applySymbols(_ s: EditorSettings, to v: ScintillaView) {
        v.send(SCI_SETVIEWWS, s.showWhitespace ? Int(SCWS_VISIBLEALWAYS) : Int(SCWS_INVISIBLE))
        v.send(SCI_SETVIEWEOL, s.showEOL ? 1 : 0)
        v.send(SCI_SETINDENTATIONGUIDES, s.showIndentGuide ? Int(SC_IV_LOOKBOTH) : Int(SC_IV_NONE))
        v.send(SCI_SETWRAPVISUALFLAGS, s.showWrapSymbol ? Int(SC_WRAPVISUALFLAG_END) : Int(SC_WRAPVISUALFLAG_NONE))
        func represent(_ code: UInt32, _ text: String?) {
            guard let scalar = Unicode.Scalar(code) else { return }
            let key = String(Character(scalar))
            if let text {
                v.send(SCI_SETREPRESENTATION, key: key, string: text)
                v.send(SCI_SETREPRESENTATIONAPPEARANCE, key: key, Int(SC_REPRESENTATION_BLOB))
            } else {
                v.send(SCI_CLEARREPRESENTATION, key: key)
            }
        }
        // Editing 2 › Non-Printing Characters: abbreviation (NBSP) or code point (U+00A0).
        for (c, n) in nonPrinting { represent(c, s.showNonPrinting ? (s.nonPrintingAppearance == 1 ? String(format: "U+%04X", c) : n) : nil) }
        // Off: control characters take no room ("\u{200B}" draws nothing).
        for (c, n) in controlNames { represent(c, s.showControlChars ? n : "\u{200B}") }
        if !s.showControlChars {
            for (c, _) in controlNames { if let sc = Unicode.Scalar(c) { v.send(SCI_SETREPRESENTATIONAPPEARANCE, key: String(Character(sc)), Int(SC_REPRESENTATION_PLAIN)) } }
        }
        if v.send(SCI_GETLEXER) == 10 /* SCLEX_ERRORLIST */ { showErrorListEscapes(s.showControlChars, in: v) }
    }

    /// Menlo's box-drawing and block characters fill the whole line height, so lines of ASCII art touch.
    static let msDOSFont = "Menlo"

    /// The 16 ANSI colours, standard then bright (black, red, green, brown, blue, magenta, cyan, grey).
    static let ansiColors = [0x000000, 0xAA0000, 0x00AA00, 0xAA5500, 0x0000AA, 0xAA00AA, 0x00AAAA, 0xAAAAAA,
                             0x555555, 0xFF5555, 0x55FF55, 0xFFFF55, 0x5555FF, 0xFF55FF, 0x55FFFF, 0xFFFFFF]

    /// Row LM17: ErrorList reads ANSI colour codes: text after a code takes that foreground colour (never a
    /// background); black on a dark theme and white on a light one become grey so the text stays readable.
    static func applyErrorList(to v: ScintillaView, dark: Bool) {
        v.setLexerProperty("lexer.errorlist.escape.sequences", "1")
        for (i, c) in ansiColors.enumerated() {
            let readable = dark && c == 0x000000 ? 0x9A9A9A : !dark && c == 0xFFFFFF ? 0x707070 : c
            v.send(SCI_STYLESETFORE, 40 + i, sciColor(readable))   // SCE_ERR_ES_BLACK + i
        }
        showErrorListEscapes(AppState.shared.settings.showControlChars, in: v)
    }

    /// With control characters hidden, whole escape sequences take no room; shown, they read as ESC plus the code.
    static func showErrorListEscapes(_ show: Bool, in v: ScintillaView) {
        for n in [23, 24] { v.send(SCI_STYLESETVISIBLE, n, show ? 1 : 0) }   // SCE_ERR_ESCSEQ, SCE_ERR_ESCSEQ_UNKNOWN
    }

    /// Fold margin: simple (+/-), arrows, circle tree, box tree, or none.
    static func applyFoldStyle(_ style: Int, to v: ScintillaView) {
        v.send(SCI_SETMARGINWIDTHN, 2, style == 4 ? 0 : 14)
        let sets: [[Int32]] = [
            [SC_MARK_MINUS, SC_MARK_PLUS, SC_MARK_EMPTY, SC_MARK_EMPTY, SC_MARK_PLUS, SC_MARK_MINUS, SC_MARK_EMPTY],
            [SC_MARK_ARROWDOWN, SC_MARK_ARROW, SC_MARK_EMPTY, SC_MARK_EMPTY, SC_MARK_ARROW, SC_MARK_ARROWDOWN, SC_MARK_EMPTY],
            [SC_MARK_CIRCLEMINUS, SC_MARK_CIRCLEPLUS, SC_MARK_VLINE, SC_MARK_LCORNERCURVE, SC_MARK_CIRCLEPLUSCONNECTED, SC_MARK_CIRCLEMINUSCONNECTED, SC_MARK_TCORNERCURVE],
            [SC_MARK_BOXMINUS, SC_MARK_BOXPLUS, SC_MARK_VLINE, SC_MARK_LCORNER, SC_MARK_BOXPLUSCONNECTED, SC_MARK_BOXMINUSCONNECTED, SC_MARK_TCORNER],
        ]
        guard style < 4 else { return }
        let markers = [SC_MARKNUM_FOLDEROPEN, SC_MARKNUM_FOLDER, SC_MARKNUM_FOLDERSUB, SC_MARKNUM_FOLDERTAIL,
                       SC_MARKNUM_FOLDEREND, SC_MARKNUM_FOLDEROPENMID, SC_MARKNUM_FOLDERMIDTAIL]
        for (m, sym) in zip(markers, sets[style]) { v.send(SCI_MARKERDEFINE, Int(m), Int(sym)) }
    }

    /// Indentation settings of the document's language (tab width, indent size, tabs or spaces live in the document).
    static func applyIndent(_ lang: Language, to v: ScintillaView) {
        let s = AppState.shared.settings
        let ind = s.indent(for: lang.id)
        v.send(SCI_SETTABWIDTH, max(1, ind.size))
        v.send(SCI_SETINDENT, max(1, ind.size))
        v.send(SCI_SETUSETABS, ind.useTabs ? 1 : 0)
        v.send(SCI_SETTABINDENTS, 1)
        v.send(SCI_SETBACKSPACEUNINDENTS, s.backspaceUnindents ? 1 : 0)
    }

    /// Applies a language and the theme to whatever document the view currently shows.
    /// The lexer lives in the document; colours live in the view, so this runs on every tab switch.
    static func apply(_ lang: Language, theme: Theme, to v: ScintillaView, attachLexer: Bool) {
        let t = theme.data
        let udl = Themes.shared.udl(for: lang)
        if attachLexer {
            if let udl {
                v.send(SCI_SETILEXER, 0, Int(bitPattern: NWCreateUDLLexer()))
                for (k, val) in udl.lexerProperties { v.setLexerProperty(k, val) }
            } else {
                let lexer = lang.lexer == "null" ? nil : CreateLexer(lang.lexer)
                v.send(SCI_SETILEXER, 0, Int(bitPattern: lexer))
                let extra = t.userKeywords[lang.id] ?? [:]
                for i in 0..<max(lang.keywords.count, (extra.keys.compactMap { Int($0) }.max() ?? -1) + 1) where i < 9 {
                    let words = [i < lang.keywords.count ? lang.keywords[i] : "", extra[String(i)] ?? ""].filter { !$0.isEmpty }
                    v.send(SCI_SETKEYWORDS, i, string: words.joined(separator: " "))
                }
                for (k, val) in [("fold", "1"), ("fold.compact", "0"), ("fold.comment", "1"), ("fold.preprocessor", "1"), ("fold.html", "1")] {
                    v.setLexerProperty(k, val)
                }
                // Preferences › Language › Treat backslash as escape character for SQL.
                if lang.lexer == "sql" { v.setLexerProperty("sql.backslash.escapes", AppState.shared.settings.sqlBackslashEscape ? "1" : "0") }
            }
        } else if let udl {
            // Live edits from the UDL window reach documents already using the language.
            for (k, val) in udl.lexerProperties { v.setLexerProperty(k, val) }
        }
        let flags = AppState.shared.settings.globalOverride
        func set(_ n: Int, _ r: ResolvedStyle) {
            v.send(SCI_STYLESETFORE, n, sciColor(r.fg))
            v.send(SCI_STYLESETBACK, n, sciColor(r.bg))
            v.send(SCI_STYLESETFONT, n, string: r.font)
            v.send(SCI_STYLESETSIZE, n, r.size)
            v.send(SCI_STYLESETBOLD, n, r.bold ? 1 : 0)
            v.send(SCI_STYLESETITALIC, n, r.italic ? 1 : 0)
            v.send(SCI_STYLESETUNDERLINE, n, r.underline ? 1 : 0)
        }
        var base = t.resolve(language: lang.id, style: Int(STYLE_DEFAULT), meaning: "default", bold: false, italic: false, override: flags)
        // Row LM18: MS-DOS Style draws with a font whose box-drawing characters join up, unless the theme names one.
        if lang.id == Language.msDOS, t.languages[lang.id]?[String(STYLE_DEFAULT)]?.font == nil, !flags.contains(.font) { base.font = msDOSFont }
        fontName = base.font; fontSize = base.size
        v.send(SCI_STYLERESETDEFAULT)
        set(Int(STYLE_DEFAULT), base)
        v.send(SCI_STYLECLEARALL)
        if let udl {
            // A UDL keeps its own colours whatever the theme. An inherited (transparent) colour, an empty font or a
            // zero size comes from the UDL's own default style; the default style's come from Default Style.
            let d = udl.styles[0]
            let dfg = d.fgInherit ? base.fg : d.fg, dbg = d.bgInherit ? base.bg : d.bg
            let dfont = d.font.isEmpty ? base.font : d.font, dsize = d.size > 0 ? d.size : base.size
            for (i, st) in udl.styles.enumerated() {
                set(i, ResolvedStyle(fg: st.fgInherit ? dfg : st.fg, bg: st.bgInherit ? dbg : st.bg,
                                     font: st.font.isEmpty ? dfont : st.font, size: st.size > 0 ? st.size : dsize,
                                     bold: st.bold, italic: st.italic, underline: st.underline))
            }
        } else {
            for (key, style) in lang.styles {
                guard let n = Int(key) else { continue }
                set(n, t.resolve(language: lang.id, style: n, meaning: style.meaning, bold: style.bold, italic: style.italic, override: flags))
            }
            if lang.lexer == "errorlist" { applyErrorList(to: v, dark: t.dark) }
            // Row LM16: script inside HTML (and PHP, ASP…) takes the "JavaScript (embedded)" colours.
            if lang.lexer == "hypertext" || lang.lexer == "phpscript", let js = AppState.shared.catalog.language(id: Language.embeddedJS) {
                for (key, style) in js.styles {
                    guard let n = Int(key) else { continue }
                    set(n, t.resolve(language: js.id, style: n, meaning: style.meaning, bold: style.bold, italic: style.italic, override: flags))
                }
            }
        }
        applyGlobals(theme, to: v)
        applyIndent(lang, to: v)
        updateLineNumberWidth(v)
        v.send(SCI_COLOURISE, 0, -1)
    }

    /// Global Styles that live in the view: margins, caret, selection, brace and indent styles, markers, indicators.
    static func applyGlobals(_ theme: Theme, to v: ScintillaView) {
        let t = theme.data, dark = t.dark
        func g(_ id: String) -> StyleSpec { t.globals[id] ?? StyleSpec() }
        let base = t.defaultStyle
        v.send(SCI_STYLESETFORE, Int(STYLE_LINENUMBER), sciColor(g("lineNumber").fg ?? 0x8A8F98))
        v.send(SCI_STYLESETBACK, Int(STYLE_LINENUMBER), sciColor(g("lineNumber").bg ?? (dark ? 0x26272B : 0xF3F3F5)))
        for (style, id, bold) in [(STYLE_BRACELIGHT, "braceHighlight", true), (STYLE_BRACEBAD, "badBrace", true), (STYLE_INDENTGUIDE, "indentGuide", false)] {
            let s = g(id)
            v.send(SCI_STYLESETFORE, Int(style), sciColor(s.fg ?? base.fg))
            v.send(SCI_STYLESETBACK, Int(style), sciColor(s.bg ?? base.bg))
            if bold { v.send(SCI_STYLESETBOLD, Int(style), (s.fontStyle ?? 1) & 1) }
        }
        let caret = g("caret").fg ?? base.fg
        v.send(SCI_SETELEMENTCOLOUR, Int(SC_ELEMENT_CARET), sciColor(caret) | (0xFF << 24))
        v.send(SCI_SETELEMENTCOLOUR, Int(SC_ELEMENT_CARET_ADDITIONAL), sciColor(g("multiCaret").fg ?? caret) | (0xFF << 24))
        v.send(SCI_SETELEMENTCOLOUR, Int(SC_ELEMENT_CARET_LINE_BACK), theme.caretLine.sciABGR)
        let sel = theme.selection
        v.send(SCI_SETELEMENTCOLOUR, Int(SC_ELEMENT_SELECTION_BACK), sel.sciABGR)
        v.send(SCI_SETELEMENTCOLOUR, Int(SC_ELEMENT_SELECTION_ADDITIONAL_BACK), theme.bg("multiSelection", t.globalBG("selection", 0xB4CCF2)).sciABGR)
        v.send(SCI_SETELEMENTCOLOUR, Int(SC_ELEMENT_SELECTION_INACTIVE_BACK), (sel.blended(withFraction: 0.45, of: theme.background) ?? sel).sciABGR)
        if AppState.shared.settings.selectedTextForeground, let f = g("selection").fg {
            v.send(SCI_SETELEMENTCOLOUR, Int(SC_ELEMENT_SELECTION_TEXT), sciColor(f) | (0xFF << 24))
        }
        v.send(SCI_SETSELECTIONLAYER, Int(SC_LAYER_UNDER_TEXT))
        let fm = g("foldMargin")
        v.send(SCI_SETFOLDMARGINCOLOUR, 1, sciColor(fm.fg ?? (dark ? 0x222327 : 0xF8F8FA)))
        v.send(SCI_SETFOLDMARGINHICOLOUR, 1, sciColor(fm.bg ?? (dark ? 0x222327 : 0xF8F8FA)))
        v.send(SCI_SETMARGINBACKN, 1, sciColor(g("bookmarkMargin").bg ?? g("lineNumber").bg ?? 0xF3F3F5))
        let fold = g("fold")
        for marker in Int(SC_MARKNUM_FOLDEREND)...Int(SC_MARKNUM_FOLDEROPEN) {
            v.send(SCI_MARKERSETFORE, marker, sciColor(fold.fg ?? base.bg))
            v.send(SCI_MARKERSETBACK, marker, sciColor(fold.bg ?? 0x8A8F98))
            v.send(SCI_MARKERSETBACKSELECTED, marker, sciColor(g("foldActive").fg ?? 0x3D7BD9))
        }
        v.send(SCI_MARKERENABLEHIGHLIGHT, 1)
        v.send(SCI_MARKERSETFORE, Marker.bookmark, sciColor(base.bg))
        v.send(SCI_MARKERSETBACK, Marker.bookmark, NSColor(hex: 0x3D7BD9).sciBGR)
        // Change History markers: reverted to origin, saved, modified, reverted to modified; their column takes the
        // editor's background so only the bar shows.
        v.send(SCI_SETMARGINBACKN, Marker.historyMargin, sciColor(base.bg ?? 0xFFFFFF))
        for (m, id, fallback) in [(21, "changeRevertOrigin", 0x8A8F98), (22, "changeSaved", 0xA9D8B0),
                                  (23, "changeModified", 0x3FA34D), (24, "changeRevertModified", 0x5AA0E0)] {
            v.send(SCI_MARKERSETFORE, m, sciColor(g(id).fg ?? fallback))
            v.send(SCI_MARKERSETBACK, m, sciColor(g(id).bg ?? fallback))
        }
        v.send(SCI_SETWHITESPACEFORE, 1, sciColor(g("whitespace").fg ?? 0xB0B0B0))
        let marks: [(Int, String, Int)] = [(Indic.findMark, "findMark", 0xE0402A), (Indic.token[0], "mark1", 0x22B8C8),
            (Indic.token[1], "mark2", 0xF08C28), (Indic.token[2], "mark3", 0xF2D22E), (Indic.token[3], "mark4", 0x9B59D0),
            (Indic.token[4], "mark5", 0x3CB44B), (Indic.smart, "smartHighlight", 0x3CB44B),
            (Indic.incremental, "incrementalAll", 0x2F7FE0), (Indic.live, "incrementalAll", 0x2F7FE0)]
        for (i, id, c) in marks { v.send(SCI_INDICSETFORE, i, sciColor(g(id).bg ?? c)) }
        v.send(SCI_INDICSETFORE, Indic.tagMatch, sciColor(g("tagMatch").bg ?? 0x9B6BDF))
        v.send(SCI_INDICSETFORE, Indic.tagAttribute, sciColor(g("tagAttribute").bg ?? 0xF2D22E))
        // Links: underlined (or not), and in the URL hovered colour (or a full box) under the mouse.
        let prefs = AppState.shared.settings
        let hover = sciColor(g("urlHovered").fg ?? 0x2F6FDF)
        v.send(SCI_INDICSETSTYLE, Indic.link, Int(prefs.linkNoUnderline ? INDIC_HIDDEN : INDIC_PLAIN))
        v.send(SCI_INDICSETFORE, Indic.link, sciColor(base.fg))
        v.send(SCI_INDICSETHOVERSTYLE, Indic.link, Int(prefs.linkFullBox ? INDIC_FULLBOX : INDIC_TEXTFORE))
        v.send(SCI_INDICSETHOVERFORE, Indic.link, hover)
        // Editing 2 › EOL: boxed (default), plain text, or boxed in the custom colour; non-printing characters (and, with
        // "Apply appearance settings to C0, C1 & Unicode EOL", control characters) look the same way.
        let prefs2 = AppState.shared.settings
        let eol = sciColor(g("eolColor").fg ?? 0x9A9A9A) | (0xFF << 24), np = sciColor(g("nonPrinting").fg ?? 0x9A9A9A) | (0xFF << 24)
        let look: Int32 = prefs2.eolAppearance == 1 ? SC_REPRESENTATION_PLAIN | SC_REPRESENTATION_COLOUR
            : prefs2.eolAppearance == 2 ? SC_REPRESENTATION_BLOB | SC_REPRESENTATION_COLOUR : SC_REPRESENTATION_BLOB
        for (key, label) in [("\r\n", "CRLF"), ("\n", "LF"), ("\r", "CR")] {
            v.send(SCI_SETREPRESENTATION, key: key, string: label)
            v.send(SCI_SETREPRESENTATIONAPPEARANCE, key: key, Int(look))
            if look & SC_REPRESENTATION_COLOUR != 0 { v.send(SCI_SETREPRESENTATIONCOLOUR, key: key, eol) }
        }
        func restyle(_ codes: [UInt32], colour: Int) {
            for c in codes {
                guard let sc = Unicode.Scalar(c) else { continue }
                let key = String(Character(sc))
                v.send(SCI_SETREPRESENTATIONAPPEARANCE, key: key, Int(look | SC_REPRESENTATION_COLOUR))
                v.send(SCI_SETREPRESENTATIONCOLOUR, key: key, colour)
            }
        }
        if prefs2.showNonPrinting { restyle(nonPrinting.map(\.0), colour: np) }
        if prefs2.showControlChars && prefs2.appearanceForControlCodes { restyle(controlNames.map(\.0), colour: eol) }
        applyEdges(AppState.shared.settings, to: v, colour: sciColor(g("edge").fg ?? 0xC8C8C8))
    }

    /// Vertical edges: one column = line (or background mode), several = lines.
    static func applyEdges(_ s: EditorSettings, to v: ScintillaView, colour: Int) {
        let cols = s.edgeColumns
        v.send(SCI_MULTIEDGECLEARALL)
        if cols.isEmpty { v.send(SCI_SETEDGEMODE, Int(EDGE_NONE)) }
        else if cols.count == 1 {
            v.send(SCI_SETEDGECOLUMN, cols[0])
            v.send(SCI_SETEDGECOLOUR, colour)
            v.send(SCI_SETEDGEMODE, s.edgeBackgroundMode ? Int(EDGE_BACKGROUND) : Int(EDGE_LINE))
        } else {
            v.send(SCI_SETEDGEMODE, Int(EDGE_MULTILINE))
            for c in cols { v.send(SCI_MULTIEDGEADDLINE, c, colour) }
        }
    }

    /// The line-number margin grows with the number of digits needed.
    /// Dynamic width fits the largest line number on screen; constant width fits the document's line count.
    static func updateLineNumberWidth(_ v: ScintillaView) {
        let s = AppState.shared.settings
        guard s.showLineNumbers else { if v.send(SCI_GETMARGINWIDTHN, 0) != 0 { v.send(SCI_SETMARGINWIDTHN, 0, 0) }; return }
        let lastShown = s.lineNumberDynamicWidth
            ? min(v.lineCount, v.send(SCI_DOCLINEFROMVISIBLE, v.send(SCI_GETFIRSTVISIBLELINE) + v.send(SCI_LINESONSCREEN)) + 1)
            : v.lineCount
        let digits = max(3, String(lastShown).count)
        let width = v.send(SCI_TEXTWIDTH, Int(STYLE_LINENUMBER), string: "_" + String(repeating: "9", count: digits))
        if v.send(SCI_GETMARGINWIDTHN, 0) != width + 4 { v.send(SCI_SETMARGINWIDTHN, 0, width + 4) }
    }
}
