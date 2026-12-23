import AppKit
import ScintillaKit
import EditorCore

/// The Search results panel below the editor. Each Find All adds a block at the top (older blocks fold away):
///
///     Search "text" (3 hits in 2 files of 5 searched) [Normal]
///       /path/to/file (2 hits)
///         Line 12: the line text
///
/// Double-click or Return opens a hit; Delete removes a line, file or search; Esc hides the panel.
/// "Find in these search results…" adds secondary tabs.
final class SearchResultsPanel: NSView, ScintillaNotificationProtocol {
    enum LineKind {
        case search
        case file(ResultSource, String)
        case hit(ResultSource, String, SearchHit, prefix: Int)
    }
    final class Tab {
        let doc: Int
        var lines: [LineKind] = []
        var lastHits = 0
        let title: String
        init(doc: Int, title: String) { self.doc = doc; self.title = title }
    }

    weak var main: MainWindowController?
    let view = ScintillaView(frame: NSRect(x: 0, y: 0, width: 400, height: 150))
    private let titleLabel = NSTextField(labelWithString: L("Search results"))
    private let tabControl = NSSegmentedControl()
    private let closeButton = NSButton()
    private var barHeight: NSLayoutConstraint!
    private(set) var tabs: [Tab] = []
    private(set) var activeTab = 0
    private var monitor: Any?
    var hasResults: Bool { tabs.first.map { !$0.lines.isEmpty } ?? false }
    var current: Tab { tabs[activeTab] }

    enum Style { static let text = 0, search = 1, file = 2, lineNo = 3, match = 4 }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let bar = NSView()
        bar.clipsToBounds = true
        barHeight = bar.heightAnchor.constraint(equalToConstant: 0)
        for v in [bar, view] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        for v in [titleLabel, tabControl, closeButton] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; bar.addSubview(v) }
        titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.textColor = .secondaryLabelColor
        tabControl.controlSize = .small
        tabControl.segmentStyle = .rounded
        tabControl.target = self
        tabControl.action = #selector(tabChanged)
        tabControl.isHidden = true
        // The dock header carries the title and close button; this bar only holds the per-search tabs.
        titleLabel.isHidden = true
        closeButton.isHidden = true
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("Hide search results"))
        closeButton.isBordered = false
        closeButton.toolTip = L("Hide search results (Esc)")
        closeButton.target = self
        closeButton.action = #selector(hidePanel)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: topAnchor), bar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor), barHeight,
            view.topAnchor.constraint(equalTo: bar.bottomAnchor), view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor), view.bottomAnchor.constraint(equalTo: bottomAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 8), titleLabel.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            tabControl.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 6), tabControl.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            tabControl.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -8),
            closeButton.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -6), closeButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
        ])
        tabControl.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L("Search results"))
        view.delegate = self
        view.send(SCI_SETILEXER, 0, 0)
        view.send(SCI_SETCODEPAGE, Int(SC_CP_UTF8))
        view.send(SCI_SETUNDOCOLLECTION, 0)
        view.send(SCI_USEPOPUP, Int(SC_POPUP_NEVER))
        view.send(SCI_SETMARGINWIDTHN, 0, 0)
        view.send(SCI_SETMARGINWIDTHN, 1, 0)
        view.send(SCI_SETMARGINTYPEN, 2, Int(SC_MARGIN_SYMBOL))
        view.send(SCI_SETMARGINMASKN, 2, Int(bitPattern: UInt(SC_MASK_FOLDERS)))
        view.send(SCI_SETMARGINWIDTHN, 2, 14)
        view.send(SCI_SETMARGINSENSITIVEN, 2, 1)
        for (marker, symbol) in [(SC_MARKNUM_FOLDEROPEN, SC_MARK_BOXMINUS), (SC_MARKNUM_FOLDER, SC_MARK_BOXPLUS),
                                 (SC_MARKNUM_FOLDERSUB, SC_MARK_VLINE), (SC_MARKNUM_FOLDERTAIL, SC_MARK_LCORNER),
                                 (SC_MARKNUM_FOLDEREND, SC_MARK_BOXPLUSCONNECTED), (SC_MARKNUM_FOLDEROPENMID, SC_MARK_BOXMINUSCONNECTED),
                                 (SC_MARKNUM_FOLDERMIDTAIL, SC_MARK_TCORNER)] {
            view.send(SCI_MARKERDEFINE, Int(marker), Int(symbol))
        }
        view.send(SCI_SETAUTOMATICFOLD, Int(SC_AUTOMATICFOLD_CLICK))
        view.send(SCI_SETCARETLINEVISIBLE, 1)
        view.send(SCI_SETCARETLINEVISIBLEALWAYS, 1)
        view.send(SCI_SETTABWIDTH, 4)
        view.send(SCI_SETWRAPINDENTMODE, Int(SC_WRAPINDENT_INDENT))
        addTab(title: L("Search results"))
        applyLook()
        applyWrap()
        NotificationCenter.default.addObserver(forName: Themes.changed, object: nil, queue: .main) { [weak self] _ in self?.applyLook() }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .rightMouseDown, .leftMouseDown]) { [weak self] e in
            self?.handle(e) ?? e
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let m = monitor { NSEvent.removeMonitor(m) } }

    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyLook() }

    /// Colours from the theme's Search result styles (Style Configurator › Search result), with fallbacks.
    func applyLook() {
        let theme = Theme.current(for: effectiveAppearance)
        let t = theme.data, dark = t.dark
        let v = view
        func spec(_ n: Int) -> StyleSpec { t.languages[SearchResultStyle.languageID]?[String(n)] ?? StyleSpec() }
        v.send(SCI_STYLERESETDEFAULT)
        v.send(SCI_STYLESETFONT, Int(STYLE_DEFAULT), string: EditorLook.fontName)
        v.send(SCI_STYLESETSIZE, Int(STYLE_DEFAULT), EditorLook.fontSize - 1)
        v.send(SCI_STYLESETFORE, Int(STYLE_DEFAULT), theme.foreground.sciBGR)
        v.send(SCI_STYLESETBACK, Int(STYLE_DEFAULT), theme.background.sciBGR)
        v.send(SCI_STYLECLEARALL)
        let fallbacks: [(Int, Int, Int?, Int?, Bool)] = [   // (style, searchResult id, fg, bg, bold)
            (Style.search, 1, nil, dark ? 0x2C3A52 : 0xDCE6F7, true),
            (Style.file, 2, t.palette["keyword"]?.fg, dark ? 0x26292F : 0xF1F3F6, false),
            (Style.lineNo, 3, t.globals["lineNumber"]?.fg ?? 0x8A8F98, nil, false),
            (Style.match, 4, dark ? 0xFFD479 : 0xB3261E, dark ? 0x4A4026 : 0xFFF2B3, true),
        ]
        for (style, id, fg, bg, bold) in fallbacks {
            let sp = spec(id)
            if let c = sp.fg ?? fg { v.send(SCI_STYLESETFORE, style, sciColor(c)) }
            if let c = sp.bg ?? bg { v.send(SCI_STYLESETBACK, style, sciColor(c)) }
            if let f = sp.font { v.send(SCI_STYLESETFONT, style, string: f) }
            if let n = sp.size { v.send(SCI_STYLESETSIZE, style, n) }
            let fs = sp.fontStyle ?? (bold ? 1 : 0)
            v.send(SCI_STYLESETBOLD, style, fs & 1)
            v.send(SCI_STYLESETITALIC, style, fs & 2 != 0 ? 1 : 0)
            v.send(SCI_STYLESETUNDERLINE, style, fs & 4 != 0 ? 1 : 0)
            if style == Style.search || style == Style.file { v.send(SCI_STYLESETEOLFILLED, style, 1) }
        }
        let caretLine = spec(5).bg.map(Theme.color) ?? theme.caretLine
        v.send(SCI_SETELEMENTCOLOUR, Int(SC_ELEMENT_CARET_LINE_BACK), caretLine.sciABGR)
        v.send(SCI_SETELEMENTCOLOUR, Int(SC_ELEMENT_SELECTION_BACK), theme.selection.sciABGR)
        let margin = theme.bg("foldMargin", dark ? 0x26272B : 0xF3F3F5)
        v.send(SCI_SETFOLDMARGINCOLOUR, 1, margin.sciBGR)
        v.send(SCI_SETFOLDMARGINHICOLOUR, 1, margin.sciBGR)
        for marker in Int(SC_MARKNUM_FOLDEREND)...Int(SC_MARKNUM_FOLDEROPEN) {
            v.send(SCI_MARKERSETFORE, marker, theme.fg("fold", dark ? 0x2B2D31 : 0xFFFFFF).sciBGR)
            v.send(SCI_MARKERSETBACK, marker, theme.bg("fold", dark ? 0x8A8F98 : 0x8A8F98).sciBGR)
        }
    }

    func applyWrap() { view.send(SCI_SETWRAPMODE, AppState.shared.find.resultsWrap ? Int(SC_WRAP_WORD) : Int(SC_WRAP_NONE)) }

    // MARK: Tabs

    @discardableResult
    private func addTab(title: String) -> Tab {
        let doc = view.send(SCI_CREATEDOCUMENT, 0, 0)
        let t = Tab(doc: doc, title: title)
        tabs.append(t)
        select(tabs.count - 1)
        view.send(SCI_SETCODEPAGE, Int(SC_CP_UTF8))
        view.send(SCI_SETUNDOCOLLECTION, 0)
        view.send(SCI_SETREADONLY, 1)
        return t
    }

    func select(_ i: Int) {
        guard tabs.indices.contains(i) else { return }
        activeTab = i
        view.send(SCI_SETDOCPOINTER, 0, tabs[i].doc)
        refreshBar()
    }

    private func refreshBar() {
        tabControl.segmentCount = tabs.count
        for (i, t) in tabs.enumerated() { tabControl.setLabel(t.title, forSegment: i); tabControl.setWidth(0, forSegment: i) }
        tabControl.selectedSegment = activeTab
        tabControl.isHidden = tabs.count < 2
        barHeight?.constant = tabs.count < 2 ? 0 : 26
        titleLabel.stringValue = headerTitle
        main?.dock?.refreshHeaders()
    }

    var headerTitle: String {
        current.lines.isEmpty ? L("Search results") : L("Search results (\(SearchController.plural(current.lastHits, "hit", "hits")))")
    }

    @objc private func tabChanged() { select(tabControl.selectedSegment) }

    @objc func hidePanel() { main?.setResultsVisible(false) }

    // MARK: Adding results

    /// Adds a search block at the top of the main tab (or of a new secondary tab).
    func add(_ block: ResultBlock, newTabTitle: String? = nil) {
        if let title = newTabTitle { addTab(title: title) } else { select(0) }
        let t = current
        if newTabTitle == nil && AppState.shared.find.resultsPurge { clear(t) }
        // Fold the earlier searches.
        for (i, k) in t.lines.enumerated() { if case .search = k { view.send(SCI_FOLDLINE, i, Int(SC_FOLDACTION_CONTRACT)) } }

        var text = Data()
        var runs: [(Int, Int, Int)] = []   // (start, length, style)
        var kinds: [LineKind] = []
        var levels: [Int] = []
        func line(_ s: String, style: Int, level: Int, kind: LineKind) {
            let start = text.count
            text.append(contentsOf: s.utf8)
            runs.append((start, s.utf8.count, style))
            text.append(0x0A)
            kinds.append(kind); levels.append(level)
        }
        let base = Int(SC_FOLDLEVELBASE), header = Int(SC_FOLDLEVELHEADERFLAG)
        line(block.header, style: Style.search, level: base | header, kind: .search)
        for f in block.files {
            let n = f.hits.reduce(0) { $0 + $1.matches.count }
            line("  \(f.label) (\(SearchController.plural(n, "hit", "hits")))", style: Style.file, level: (base + 1) | header,
                 kind: .file(f.source, f.label))
            for h in f.hits {
                let prefix = "    Line \(h.line + 1): "
                let start = text.count
                line(prefix + h.text, style: Style.text, level: base + 2, kind: .hit(f.source, f.label, h, prefix: prefix.utf8.count))
                runs.append((start, prefix.utf8.count, Style.lineNo))
                for r in h.highlights where !r.isEmpty {
                    runs.append((start + prefix.utf8.count + r.lowerBound, r.count, Style.match))
                }
            }
        }
        view.send(SCI_SETREADONLY, 0)
        text.withUnsafeBytes { raw in
            var bytes = [UInt8](raw); bytes.append(0)
            bytes.withUnsafeBufferPointer { _ = view.send(SCI_INSERTTEXT, 0, Int(bitPattern: $0.baseAddress)) }
        }
        for (s, l, st) in runs {
            view.send(SCI_STARTSTYLING, s)
            view.send(SCI_SETSTYLING, l, st)
        }
        for (i, lv) in levels.enumerated() { view.send(SCI_SETFOLDLEVEL, i, lv) }
        view.send(SCI_SETREADONLY, 1)
        t.lines.insert(contentsOf: kinds, at: 0)
        t.lastHits = block.hitCount
        view.send(SCI_GOTOPOS, 0)
        refreshBar()
    }

    private func clear(_ t: Tab) {
        view.send(SCI_SETREADONLY, 0)
        view.send(SCI_CLEARALL)
        view.send(SCI_SETREADONLY, 1)
        t.lines.removeAll()
        t.lastHits = 0
        refreshBar()
    }

    // MARK: Opening and navigation

    private var caretLine: Int { view.send(SCI_LINEFROMPOSITION, view.currentPos) }

    /// Opens the hit on `line`; the match under `column` (if any) is the one selected.
    func open(line: Int, column: Int? = nil) {
        guard current.lines.indices.contains(line), case let .hit(source, _, hit, prefix) = current.lines[line] else {
            if current.lines.indices.contains(line) { view.send(SCI_TOGGLEFOLD, line) }
            return
        }
        var index = 0
        if let c = column.map({ $0 - prefix }), let i = hit.highlights.firstIndex(where: { $0.contains(c) || $0.upperBound == c }) { index = i }
        main?.openResult(source, hit: hit, match: min(index, hit.matches.count - 1))
    }

    /// Next / Previous Search Result: moves within the search block the caret is in, wrapping, and opens the hit.
    func step(_ delta: Int) {
        let lines = current.lines
        guard !lines.isEmpty else { return }
        let here = min(caretLine, lines.count - 1)
        var start = here, end = here
        while start > 0, !isSearch(lines[start]) { start -= 1 }
        end = start + 1
        while end < lines.count, !isSearch(lines[end]) { end += 1 }
        let hitsInBlock = (start..<end).filter { if case .hit = lines[$0] { return true }; return false }
        guard !hitsInBlock.isEmpty else { return }
        let target: Int
        if delta > 0 { target = hitsInBlock.first { $0 > here } ?? hitsInBlock[0] }
        else { target = hitsInBlock.last { $0 < here } ?? hitsInBlock[hitsInBlock.count - 1] }
        view.send(SCI_ENSUREVISIBLE, target)
        view.send(SCI_GOTOLINE, target)
        open(line: target)
    }

    private func isSearch(_ k: LineKind) -> Bool { if case .search = k { return true }; return false }

    // MARK: Deleting

    /// Delete key: a hit line, a whole file block, or a whole search block.
    func deleteCurrent() {
        let t = current
        let l = caretLine
        guard t.lines.indices.contains(l) else { return }
        var end = l + 1
        switch t.lines[l] {
        case .hit: break
        case .file: while end < t.lines.count, case .hit = t.lines[end] { end += 1 }
        case .search: while end < t.lines.count, !isSearch(t.lines[end]) { end += 1 }
        }
        let a = view.send(SCI_POSITIONFROMLINE, l)
        let b = end < t.lines.count ? view.send(SCI_POSITIONFROMLINE, end) : view.send(SCI_GETLENGTH)
        view.send(SCI_SETREADONLY, 0)
        view.send(SCI_DELETERANGE, a, b - a)
        view.send(SCI_SETREADONLY, 1)
        t.lines.removeSubrange(l..<end)
        refreshBar()
    }

    // MARK: Keys, clicks, context menu

    private func isMine(_ e: NSEvent) -> Bool {
        guard e.window === window, !isHidden else { return false }
        if e.type == .keyDown {
            guard let fr = window?.firstResponder as? NSView else { return false }
            return fr.isDescendant(of: view)
        }
        let p = view.convert(e.locationInWindow, from: nil)
        return view.bounds.contains(p)
    }

    private func handle(_ e: NSEvent) -> NSEvent? {
        guard isMine(e) else { return e }
        switch e.type {
        case .keyDown:
            switch e.keyCode {
            case 36, 76: open(line: caretLine, column: view.currentPos - view.send(SCI_POSITIONFROMLINE, caretLine)); return nil
            case 51, 117: deleteCurrent(); return nil
            case 53: hidePanel(); return nil
            default: return e
            }
        case .rightMouseDown:
            contextMenu().popUp(positioning: nil, at: convert(e.locationInWindow, from: nil), in: self)
            return nil
        case .leftMouseDown where e.modifierFlags.contains(.control):
            contextMenu().popUp(positioning: nil, at: convert(e.locationInWindow, from: nil), in: self)
            return nil
        default:
            return e
        }
    }

    func notification(_ n: UnsafeMutablePointer<SCNotification>!) {
        guard let n = n?.pointee else { return }
        if Int32(n.nmhdr.code) == SCN_DOUBLECLICK {
            let line = Int(n.line)
            let col = Int(n.position) - view.send(SCI_POSITIONFROMLINE, line)
            DispatchQueue.main.async { self.open(line: line, column: col) }
        }
    }

    private func item(_ m: NSMenu, _ title: String, _ action: Selector, enabled: Bool = true, state: Bool? = nil) {
        let i = m.addItem(withTitle: L(UIText(key: title)), action: enabled ? action : nil, keyEquivalent: "")
        i.target = self
        if let s = state { i.state = s ? .on : .off }
    }

    func contextMenu() -> NSMenu {
        let m = NSMenu()
        let hasSel = view.send(SCI_GETSELECTIONEMPTY) == 0
        item(m, "Find in these search results…", #selector(findInResults), enabled: !current.lines.isEmpty)
        if activeTab > 0 { item(m, "Close these search results", #selector(closeTab)) }
        m.addItem(.separator())
        item(m, "Fold all", #selector(foldAll))
        item(m, "Unfold all", #selector(unfoldAll))
        m.addItem(.separator())
        item(m, "Copy", #selector(copySelection), enabled: hasSel)
        item(m, "Copy Selected Line(s)", #selector(copySelectedLines), enabled: !current.lines.isEmpty)
        item(m, "Copy Selected Pathname(s)", #selector(copyPathnames), enabled: !current.lines.isEmpty)
        item(m, "Open Selected Pathname(s)", #selector(openPathnames), enabled: !current.lines.isEmpty)
        m.addItem(.separator())
        item(m, "Select all", #selector(selectAllText))
        if activeTab == 0 { item(m, "Clear all", #selector(clearAll)) }
        m.addItem(.separator())
        item(m, "Word wrap long lines", #selector(toggleWrap), state: AppState.shared.find.resultsWrap)
        if activeTab == 0 { item(m, "Purge for every search", #selector(togglePurge), state: AppState.shared.find.resultsPurge) }
        return m
    }

    private var selectedLines: ClosedRange<Int> {
        let a = view.send(SCI_LINEFROMPOSITION, view.send(SCI_GETSELECTIONSTART))
        var b = view.send(SCI_LINEFROMPOSITION, view.send(SCI_GETSELECTIONEND))
        b = max(a, min(b, current.lines.count - 1))
        return min(a, b)...b
    }

    /// Hits covered by the selected lines (a file line covers its hits; a search line covers the whole search).
    private func coveredHits() -> [(ResultSource, String, SearchHit?)] {
        let lines = current.lines
        var out: [(ResultSource, String, SearchHit?)] = []
        var i = selectedLines.lowerBound
        let last = selectedLines.upperBound
        while i <= last && i < lines.count {
            switch lines[i] {
            case let .hit(s, label, h, _): out.append((s, label, h)); i += 1
            case let .file(s, label):
                out.append((s, label, nil)); i += 1
                while i < lines.count, case let .hit(s2, l2, h, _) = lines[i] { out.append((s2, l2, h)); i += 1 }
            case .search:
                i += 1
                while i < lines.count, !isSearch(lines[i]) {
                    switch lines[i] {
                    case let .hit(s, l, h, _): out.append((s, l, h))
                    case let .file(s, l): out.append((s, l, nil))
                    case .search: break
                    }
                    i += 1
                }
            }
        }
        return out
    }

    private func setPasteboard(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    @objc func copySelection() {
        let r = view.selectionRange
        if !r.isEmpty { setPasteboard(view.textRange(r)) }
    }
    @objc func copySelectedLines() { setPasteboard(coveredHits().compactMap { $0.2?.text }.joined(separator: "\n")) }
    private func pathnames() -> [(ResultSource, String)] {
        var seen: [String] = [], out: [(ResultSource, String)] = []
        for (s, l, _) in coveredHits() where !seen.contains(l) { seen.append(l); out.append((s, l)) }
        return out
    }
    @objc func copyPathnames() { setPasteboard(pathnames().map(\.1).joined(separator: "\n")) }
    @objc func openPathnames() { for (s, _) in pathnames() { main?.openSource(s) } }
    @objc func selectAllText() { view.send(SCI_SELECTALL) }
    @objc func clearAll() { clear(tabs[0]) }
    @objc func foldAll() { view.send(SCI_FOLDALL, Int(SC_FOLDACTION_CONTRACT)) }
    @objc func unfoldAll() { view.send(SCI_FOLDALL, Int(SC_FOLDACTION_EXPAND)) }
    @objc func toggleWrap() { AppState.shared.find.resultsWrap.toggle(); applyWrap() }
    @objc func togglePurge() { AppState.shared.find.resultsPurge.toggle() }
    @objc func closeTab() {
        guard activeTab > 0 else { return }
        let t = tabs.remove(at: activeTab)
        select(0)
        view.send(SCI_RELEASEDOCUMENT, 0, t.doc)
    }

    /// Files (and their found lines) listed in the current tab.
    func listedFiles() -> [(ResultSource, String, Set<Int>)] {
        var order: [String] = []
        var map: [String: (ResultSource, Set<Int>)] = [:]
        for k in current.lines {
            switch k {
            case let .file(s, l): if map[l] == nil { order.append(l); map[l] = (s, []) }
            case let .hit(s, l, h, _):
                if map[l] == nil { order.append(l); map[l] = (s, []) }
                map[l]!.1.insert(h.line)
            case .search: break
            }
        }
        return order.map { (map[$0]!.0, $0, map[$0]!.1) }
    }

    @objc func findInResults() { main?.search.showFindInResults(files: listedFiles()) }
}
