import AppKit
import ScintillaKit
import EditorCore

/// The Find window: one floating panel with the Find, Replace, Find in Files and Mark tabs. Every control reads and
/// writes `AppState.find`, so options and histories persist. Resizable horizontally only; the height follows the tab.
final class FindPanel: NSPanel, NSWindowDelegate, NSComboBoxDelegate {
    enum Tab: Int, CaseIterable {
        case find, replace, findInFiles, findInProjects, mark
        var title: String { ["Find", "Replace", "Find in Files", "Find in Projects", "Mark"][rawValue] } // l10n
        var searchesFiles: Bool { self == .findInFiles || self == .findInProjects }
    }

    weak var main: MainWindowController?
    private var search: SearchController { main!.search }
    private var state: FindState { get { AppState.shared.find } set { AppState.shared.find = newValue } }
    private var settings: EditorSettings { AppState.shared.settings }
    private(set) var currentTab = Tab.find

    // Fields
    private let tabControl = NSSegmentedControl(labels: Tab.allCases.map { L(UIText(key: $0.title)) }, trackingMode: .selectOne, target: nil, action: nil)
    let findField = NSComboBox()
    let replaceField = NSComboBox()
    let filtersField = NSComboBox()
    let dirField = NSComboBox()
    private let liveBox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let swapButton = NSButton(title: "⇅", target: nil, action: nil)
    private let swapMenuButton = NSButton(title: "▾", target: nil, action: nil)
    private let filtersHelp = NSButton()
    private let browseButton = NSButton(title: "…", target: nil, action: nil)
    private let fillDirButton = NSButton(title: "<<", target: nil, action: nil)
    private let grid = NSGridView()

    // Options
    let inSelection = NSButton(checkboxWithTitle: L("In selection"), target: nil, action: nil)
    private let bookmarkLine = NSButton(checkboxWithTitle: L("Bookmark line"), target: nil, action: nil)
    private let purge = NSButton(checkboxWithTitle: L("Purge for each search"), target: nil, action: nil)
    private let subfolders = NSButton(checkboxWithTitle: L("In all sub-folders"), target: nil, action: nil)
    private let hiddenFolders = NSButton(checkboxWithTitle: L("In hidden folders"), target: nil, action: nil)
    let backward = NSButton(checkboxWithTitle: L("Backward direction"), target: nil, action: nil)
    let wholeWord = NSButton(checkboxWithTitle: L("Match whole word only"), target: nil, action: nil)
    let matchCase = NSButton(checkboxWithTitle: L("Match case"), target: nil, action: nil)
    let wrap = NSButton(checkboxWithTitle: L("Wrap around"), target: nil, action: nil)
    let modeNormal = NSButton(radioButtonWithTitle: L("Normal"), target: nil, action: nil)
    let modeExtended = NSButton(radioButtonWithTitle: L("Extended (\\n, \\r, \\t, \\0, \\x…)"), target: nil, action: nil)
    let modeRegex = NSButton(radioButtonWithTitle: L("Regular expression"), target: nil, action: nil)
    let dotNewline = NSButton(checkboxWithTitle: L(". matches newline"), target: nil, action: nil)
    private let transparency = NSButton(checkboxWithTitle: L("Transparency"), target: nil, action: nil)
    private let onLosingFocus = NSButton(radioButtonWithTitle: L("On losing focus"), target: nil, action: nil)
    private let always = NSButton(radioButtonWithTitle: L("Always"), target: nil, action: nil)
    private let alphaSlider = NSSlider(value: 150, minValue: 20, maxValue: 200, target: nil, action: nil)
    private var optionStack = NSStackView()
    private var groupsStack = NSStackView()

    // Buttons
    private let twoButtons = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let findNextButton = NSButton(title: L("Find Next"), target: nil, action: nil)
    private let findUpButton = NSButton(title: "▲", target: nil, action: nil)
    private let findDownButton = NSButton(title: L("▼ Find Next"), target: nil, action: nil)
    private let countButton = NSButton(title: L("Count"), target: nil, action: nil)
    private let findAllCurrent = NSButton(title: L("Find All in Current Document"), target: nil, action: nil)
    private let findAllOpen = NSButton(title: L("Find All in All Opened Documents"), target: nil, action: nil)
    private let dontMove = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let replaceButton = NSButton(title: L("Replace"), target: nil, action: nil)
    private let replaceAllButton = NSButton(title: L("Replace All"), target: nil, action: nil)
    private let confirmAllDocs = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let replaceAllOpen = NSButton(title: L("Replace All in All Opened Documents"), target: nil, action: nil)
    private let findInFilesButton = NSButton(title: L("Find All"), target: nil, action: nil)
    private let replaceInFilesButton = NSButton(title: L("Replace in Files"), target: nil, action: nil)
    private let findInProjectsButton = NSButton(title: L("Find All"), target: nil, action: nil)
    private let replaceInProjectsButton = NSButton(title: L("Replace in Projects"), target: nil, action: nil)
    /// Project Panel 1–3 (Find in Projects). Not remembered between launches; opening the tab from a Project
    /// panel ticks that panel.
    private let projectBoxes = (1...3).map { NSButton(checkboxWithTitle: L("Project Panel \($0)"), target: nil, action: nil) }
    private let markAllButton = NSButton(title: L("Mark All"), target: nil, action: nil)
    private let clearMarksButton = NSButton(title: L("Clear all marks"), target: nil, action: nil)
    private let copyMarkedButton = NSButton(title: L("Copy Marked Text"), target: nil, action: nil)
    private let closeButton = NSButton(title: L("Close"), target: nil, action: nil)
    private var buttonRows: [Tab: [NSView]] = [:]
    private var reducedHidden: [NSView] = []
    private let buttonStack = NSStackView()

    // Status
    private let statusLabel = NSTextField(labelWithString: "")
    var statusText: String { statusLabel.stringValue }
    private let hintButton = NSButton()
    private let reduceButton = NSButton(title: "˄", target: nil, action: nil)

    private var liveTimer: Timer?
    /// Mouse-down that activated the window while auto-checking changed In selection (row 31 "Search warning").
    private var autoChangedOnClick: Int?

    init(main: MainWindowController) {
        self.main = main
        super.init(contentRect: NSRect(x: 0, y: 0, width: 640, height: 400),
                   styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: true)
        isFloatingPanel = true
        hidesOnDeactivate = true
        becomesKeyOnlyIfNeeded = false
        isReleasedWhenClosed = false
        delegate = self
        title = "Find"
        build()
        reloadFromState()
        show(.find)
        setFrameAutosaveName("FindWindow")
        if !setFrameUsingName("FindWindow") { center() }
    }

    // MARK: Building

    private func label(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s); l.alignment = .right; return l
    }

    private func hook(_ c: NSControl, _ a: Selector) { c.target = self; c.action = a }

    private func row(_ views: NSView...) -> NSStackView {
        let s = NSStackView(views: views); s.orientation = .horizontal; s.spacing = 4; return s
    }

    private func build() {
        let content = NSView()
        contentView = content
        tabControl.target = self; tabControl.action = #selector(tabClicked)
        tabControl.setAccessibilityLabel(L("Find window tabs"))

        for f in [findField, replaceField, filtersField, dirField] {
            f.completes = false
            f.usesDataSource = false
            f.numberOfVisibleItems = 10
            f.delegate = self
            f.setContentHuggingPriority(.defaultLow, for: .horizontal)
            f.widthAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true
        }
        findField.setAccessibilityLabel(L("Find what"))
        replaceField.setAccessibilityLabel(L("Replace with"))
        filtersField.setAccessibilityLabel(L("Filters"))
        dirField.setAccessibilityLabel(L("Directory"))
        applyFieldFont()
        NotificationCenter.default.addObserver(forName: Preferences.changed, object: nil, queue: .main) { [weak self] _ in self?.applyFieldFont() }

        liveBox.toolTip = L("Highlight all matches of the current search in the active document while typing")
        liveBox.setAccessibilityLabel(L("Live highlight"))
        hook(liveBox, #selector(optionChanged))
        swapButton.bezelStyle = .smallSquare; swapMenuButton.bezelStyle = .smallSquare
        hook(swapButton, #selector(swapClicked)); hook(swapMenuButton, #selector(swapMenu))
        swapButton.setAccessibilityLabel(L("Swap Find with Replace"))
        swapMenuButton.setAccessibilityLabel(L("Swap mode"))
        filtersHelp.image = NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: L("Filters help"))
        filtersHelp.isBordered = false
        filtersHelp.toolTip = """
            Find in cpp, cxx, h, hxx && hpp:
            *.cpp *.cxx *.h *.hxx *.hpp

            Find in all files except exe, obj && log:
            *.* !*.exe !*.obj !*.log

            Find in all files but exclude folders tests, bin && bin64:
            *.* !/tests !/bin*

            Find in all files but exclude all folders log or logs recursively:
            *.* !+/log*
            """
        browseButton.bezelStyle = .smallSquare; fillDirButton.bezelStyle = .smallSquare
        browseButton.toolTip = L("Select a folder to search from")
        fillDirButton.toolTip = L("Fill Directory field based on active document")
        hook(browseButton, #selector(browse)); hook(fillDirButton, #selector(fillDirectory))

        let swapPair = row(swapButton, swapMenuButton); swapPair.spacing = 0
        let filtersLabel = row(label("Filters:"), filtersHelp)
        grid.addRow(with: [label(L("Find what:")), findField, liveBox])
        grid.addRow(with: [label(L("Replace with:")), replaceField, swapPair])
        grid.addRow(with: [filtersLabel, filtersField, NSGridCell.emptyContentView])
        grid.addRow(with: [label("Directory:"), dirField, row(browseButton, fillDirButton)])
        let projectsRow = row(projectBoxes[0], projectBoxes[1], projectBoxes[2]); projectsRow.spacing = 14
        grid.addRow(with: [label("Projects:"), projectsRow, NSGridCell.emptyContentView])
        for b in projectBoxes { hook(b, #selector(projectBoxChanged)) }
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.columnSpacing = 6; grid.rowSpacing = 8
        grid.column(at: 1).xPlacement = .fill

        for b in [inSelection, bookmarkLine, purge, subfolders, hiddenFolders, backward, wholeWord, matchCase, wrap,
                  modeNormal, modeExtended, modeRegex, dotNewline, transparency, onLosingFocus, always] {
            hook(b, #selector(optionChanged))
        }
        hook(alphaSlider, #selector(optionChanged))
        alphaSlider.controlSize = .small
        alphaSlider.widthAnchor.constraint(equalToConstant: 120).isActive = true
        alphaSlider.setAccessibilityLabel(L("Transparency level"))

        let marks = row(bookmarkLine, purge); marks.spacing = 12
        let folders = row(subfolders, hiddenFolders); folders.spacing = 12
        optionStack = NSStackView(views: [inSelection, marks, folders, backward, wholeWord, matchCase, wrap])
        optionStack.orientation = .vertical; optionStack.alignment = .leading; optionStack.spacing = 5

        let regexRow = row(modeRegex, dotNewline); regexRow.spacing = 10
        let modes = NSStackView(views: [modeNormal, modeExtended, regexRow])
        modes.orientation = .vertical; modes.alignment = .leading; modes.spacing = 4
        let modeBox = group(L("Search Mode"), modes)
        transparency.title = L("Enable")
        let trans = NSStackView(views: [transparency, onLosingFocus, always, alphaSlider])
        trans.orientation = .vertical; trans.alignment = .leading; trans.spacing = 4
        let transBox = group(L("Transparency"), trans)
        groupsStack = row(modeBox, transBox); groupsStack.spacing = 10; groupsStack.alignment = .top

        // Buttons
        twoButtons.toolTip = L("2 find buttons mode")
        twoButtons.setAccessibilityLabel(L("2 find buttons mode"))
        dontMove.toolTip = L("After replacing, don't move to the following occurrence")
        dontMove.setAccessibilityLabel(L("Don't move to the following occurrence"))
        confirmAllDocs.toolTip = L("Confirm \"Replace All in All Opened Documents\" action")
        confirmAllDocs.setAccessibilityLabel(L("Confirm Replace All in All Opened Documents"))
        findNextButton.toolTip = L("Use Shift+Return to search in the opposite direction")
        findUpButton.setAccessibilityLabel(L("Find Previous"))
        for (b, a) in [(twoButtons, #selector(optionChanged)), (dontMove, #selector(optionChanged)), (confirmAllDocs, #selector(optionChanged)),
                       (findNextButton, #selector(findNextClicked)), (findUpButton, #selector(findUpClicked)),
                       (findDownButton, #selector(findDownClicked)), (countButton, #selector(countClicked)),
                       (findAllCurrent, #selector(findAllCurrentClicked)), (findAllOpen, #selector(findAllOpenClicked)),
                       (replaceButton, #selector(replaceClicked)), (replaceAllButton, #selector(replaceAllClicked)),
                       (replaceAllOpen, #selector(replaceAllOpenClicked)), (findInFilesButton, #selector(findInFilesClicked)),
                       (replaceInFilesButton, #selector(replaceInFilesClicked)),
                       (findInProjectsButton, #selector(findInProjectsClicked)), (replaceInProjectsButton, #selector(replaceInProjectsClicked)), (markAllButton, #selector(markAllClicked)),
                       (clearMarksButton, #selector(clearMarksClicked)), (copyMarkedButton, #selector(copyMarkedClicked)),
                       (closeButton, #selector(closeClicked)), (reduceButton, #selector(toggleReduced))] as [(NSButton, Selector)] {
            hook(b, a)
        }
        let wide: [NSButton] = [findNextButton, findDownButton, countButton, findAllCurrent, findAllOpen, replaceButton, replaceAllButton,
                                replaceAllOpen, findInFilesButton, replaceInFilesButton, findInProjectsButton, replaceInProjectsButton, markAllButton, clearMarksButton, copyMarkedButton, closeButton]
        for b in wide { b.setContentHuggingPriority(.defaultLow, for: .horizontal) }
        findUpButton.widthAnchor.constraint(equalToConstant: 34).isActive = true
        let nextRow = row(twoButtons, findNextButton, findUpButton, findDownButton)
        let countRow = row(slot(), countButton)
        let curRow = row(slot(), findAllCurrent)
        let openRow = row(slot(), findAllOpen)
        let replRow = row(dontMove, replaceButton)
        let replAllRow = row(slot(), replaceAllButton)
        let replOpenRow = row(confirmAllDocs, replaceAllOpen)
        let fifRow = row(slot(), findInFilesButton)
        let rifRow = row(slot(), replaceInFilesButton)
        let fipRow = row(slot(), findInProjectsButton)
        let ripRow = row(slot(), replaceInProjectsButton)
        let markRow = row(slot(), markAllButton)
        let clearRow = row(slot(), clearMarksButton)
        let copyRow = row(slot(), copyMarkedButton)
        let closeRow = row(slot(), closeButton)
        let all = [nextRow, countRow, curRow, openRow, replRow, replAllRow, replOpenRow, fifRow, rifRow, fipRow, ripRow, markRow, clearRow, copyRow, closeRow]
        for b in [twoButtons, dontMove, confirmAllDocs] { b.widthAnchor.constraint(equalToConstant: 20).isActive = true }
        buttonStack.orientation = .vertical; buttonStack.spacing = 6; buttonStack.alignment = .leading
        for r in all {
            r.distribution = .fill
            buttonStack.addView(r, in: r === closeRow ? .bottom : .top)
            r.widthAnchor.constraint(equalTo: buttonStack.widthAnchor).isActive = true
        }
        buttonStack.widthAnchor.constraint(equalToConstant: 280).isActive = true
        buttonRows = [.find: [nextRow, countRow, curRow, openRow, closeRow],
                      .replace: [nextRow, replRow, replAllRow, replOpenRow, closeRow],
                      .findInFiles: [fifRow, rifRow, closeRow],
                      .findInProjects: [fipRow, ripRow, closeRow],
                      .mark: [markRow, clearRow, copyRow, closeRow]]

        // Status line
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.init(100), for: .horizontal)
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.setAccessibilityLabel(L("Find status"))
        hintButton.image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: L("More information"))
        hintButton.isBordered = false
        hintButton.isHidden = true
        hintButton.target = self; hintButton.action = #selector(showHint)
        reduceButton.bezelStyle = .smallSquare
        reduceButton.toolTip = L("Reduce or expand the window")
        reduceButton.setAccessibilityLabel(L("Reduce"))
        let statusRow = row(hintButton, statusLabel, spacer(), reduceButton)

        let left = NSStackView(views: [grid, optionStack, groupsStack])
        left.orientation = .vertical; left.alignment = .leading; left.spacing = 12
        grid.widthAnchor.constraint(equalTo: left.widthAnchor).isActive = true
        let body = row(left, buttonStack); body.alignment = .top; body.spacing = 16
        let outer = NSStackView(views: [tabControl, body, statusRow])
        outer.orientation = .vertical; outer.spacing = 12; outer.alignment = .centerX
        outer.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 10, right: 14)
        outer.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(outer)
        NSLayoutConstraint.activate([
            outer.topAnchor.constraint(equalTo: content.topAnchor), outer.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            outer.leadingAnchor.constraint(equalTo: content.leadingAnchor), outer.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            body.widthAnchor.constraint(equalTo: outer.widthAnchor, constant: -28),
            statusRow.widthAnchor.constraint(equalTo: outer.widthAnchor, constant: -28),
        ])
        reducedHidden = [optionStack, groupsStack, curRow, openRow, replOpenRow, copyRow]
        search.onStatus = { [weak self] s in self?.setStatus(s) }
    }

    /// A titled, framed group (built from plain views so Auto Layout sizes it from its content).
    private func group(_ title: String, _ content: NSView) -> NSView {
        let frame = GroupFrameView()
        content.translatesAutoresizingMaskIntoConstraints = false
        frame.addSubview(content)
        NSLayoutConstraint.activate([content.topAnchor.constraint(equalTo: frame.topAnchor, constant: 8),
                                     content.bottomAnchor.constraint(equalTo: frame.bottomAnchor, constant: -8),
                                     content.leadingAnchor.constraint(equalTo: frame.leadingAnchor, constant: 10),
                                     content.trailingAnchor.constraint(equalTo: frame.trailingAnchor, constant: -10)])
        let t = NSTextField(labelWithString: title)
        t.font = .systemFont(ofSize: 11); t.textColor = .secondaryLabelColor
        let s = NSStackView(views: [t, frame]); s.orientation = .vertical; s.alignment = .leading; s.spacing = 3
        s.setAccessibilityElement(true); s.setAccessibilityRole(.group); s.setAccessibilityLabel(title)
        return s
    }

    /// Fixed-width slot so every button in the column lines up whether or not it has a check box beside it.
    private func slot() -> NSView {
        let v = NSView(); v.widthAnchor.constraint(equalToConstant: 20).isActive = true; return v
    }

    private func spacer() -> NSView {
        let v = NSView(); v.setContentHuggingPriority(.init(1), for: .horizontal)
        v.widthAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
        return v
    }

    // MARK: State ↔ controls

    func reloadFromState() {
        let s = state
        findField.stringValue = s.findText
        replaceField.stringValue = s.replaceText
        filtersField.stringValue = s.filters
        dirField.stringValue = s.directory
        historyCursors = [:]
        reloadHistories()
        func on(_ b: Bool) -> NSControl.StateValue { b ? .on : .off }
        liveBox.state = on(s.liveHighlight)
        inSelection.state = on(s.inSelection)
        bookmarkLine.state = on(s.bookmarkLine); purge.state = on(s.purgeMarks)
        subfolders.state = on(s.subfolders); hiddenFolders.state = on(s.hiddenFolders)
        backward.state = on(s.backward); wholeWord.state = on(s.options.wholeWord)
        matchCase.state = on(s.options.matchCase); wrap.state = on(s.wrap)
        modeNormal.state = on(s.options.mode == .normal); modeExtended.state = on(s.options.mode == .extended)
        modeRegex.state = on(s.options.mode == .regex); dotNewline.state = on(s.options.dotMatchesNewline)
        transparency.state = on(s.transparency); onLosingFocus.state = on(!s.transparencyAlways); always.state = on(s.transparencyAlways)
        alphaSlider.doubleValue = s.alpha
        twoButtons.state = on(s.twoButtons); dontMove.state = on(s.dontMoveAfterReplace); confirmAllDocs.state = on(s.confirmReplaceAllDocs)
        swapButton.title = ["⇅", "⤵", "⤴"][[FindState.SwapMode.swap, .findToReplace, .replaceToFind].firstIndex(of: s.swapMode)!]
        refreshEnabling()
    }

    // MARK: History keys (rows 17, 21)

    private var historyCursors: [ObjectIdentifier: HistoryCursor] = [:]

    private func historyPath(_ box: NSComboBox) -> WritableKeyPath<FindState, SearchHistory>? {
        switch box {
        case findField: return \.findHistory
        case replaceField: return \.replaceHistory
        case filtersField: return \.filterHistory
        case dirField: return \.directoryHistory
        default: return nil
        }
    }

    /// Up/Down walk the box's history without opening the list; Up past the newest entry restores the typed text.
    func cycleHistory(_ box: NSComboBox, older: Bool) {
        guard let kp = historyPath(box) else { return }
        var cur = historyCursors[ObjectIdentifier(box)] ?? HistoryCursor()
        guard let text = cur.step(older: older, items: state[keyPath: kp].items, current: box.stringValue) else { NSSound.beep(); return }
        historyCursors[ObjectIdentifier(box)] = cur
        showHistoryText(text, in: box)
    }

    /// Shift+Forward Delete: removes the entry shown in the box (reached with Up/Down or picked from the list).
    func removeHistoryEntry(_ box: NSComboBox) -> Bool {
        guard let kp = historyPath(box), state[keyPath: kp].items.contains(box.stringValue) else { return false }
        var s = state
        s[keyPath: kp].remove(box.stringValue)
        state = s
        reloadHistories()
        var cur = historyCursors[ObjectIdentifier(box)] ?? HistoryCursor()
        showHistoryText(cur.removedCurrent(items: s[keyPath: kp].items), in: box)
        historyCursors[ObjectIdentifier(box)] = cur
        return true
    }

    private func showHistoryText(_ text: String, in box: NSComboBox) {
        box.stringValue = text
        (box.currentEditor() as? NSTextView)?.selectAll(nil)
        captureFields(); setStatus(.clear); scheduleLiveHighlight()
    }

    private func reloadHistories() {
        let s = state
        for (f, h) in [(findField, s.findHistory), (replaceField, s.replaceHistory), (filtersField, s.filterHistory), (dirField, s.directoryHistory)] {
            f.removeAllItems(); f.addItems(withObjectValues: h.items)
        }
    }

    /// Copies the text fields into the state (the Find window's actions read the state).
    private func captureFields() {
        var s = state
        s.findText = findField.stringValue
        s.replaceText = replaceField.stringValue
        s.filters = filtersField.stringValue
        s.directory = dirField.stringValue
        state = s
    }

    @objc private func optionChanged(_ sender: NSButton?) {
        var s = state
        if sender === modeNormal { s.options.mode = .normal }
        if sender === modeExtended { s.options.mode = .extended }
        if sender === modeRegex { s.options.mode = .regex }
        if sender === onLosingFocus { s.transparencyAlways = false }
        if sender === always { s.transparencyAlways = true }
        if sender === transparency && transparency.state == .on { s.transparencyAlways = false }
        s.liveHighlight = liveBox.state == .on
        s.inSelection = inSelection.state == .on
        s.bookmarkLine = bookmarkLine.state == .on; s.purgeMarks = purge.state == .on
        s.subfolders = subfolders.state == .on; s.hiddenFolders = hiddenFolders.state == .on
        s.backward = backward.state == .on; s.options.wholeWord = wholeWord.state == .on
        s.options.matchCase = matchCase.state == .on; s.wrap = wrap.state == .on
        s.options.dotMatchesNewline = dotNewline.state == .on
        s.transparency = transparency.state == .on
        s.alpha = alphaSlider.doubleValue.rounded()
        s.twoButtons = twoButtons.state == .on; s.dontMoveAfterReplace = dontMove.state == .on
        s.confirmReplaceAllDocs = confirmAllDocs.state == .on
        // Regex mode: whole word off; backward off unless allowed.
        if s.options.mode == .regex {
            s.options.wholeWord = false
            if !settings.allowRegexBackward { s.backward = false }
        }
        state = s
        reloadFromState()
        applyTransparency()
        scheduleLiveHighlight()
    }

    private func refreshEnabling() {
        let s = state, regex = s.options.mode == .regex
        wholeWord.isEnabled = !regex
        backward.isEnabled = !regex || settings.allowRegexBackward
        findUpButton.isEnabled = !regex || settings.allowRegexBackward
        dotNewline.isEnabled = regex
        onLosingFocus.isEnabled = s.transparency; always.isEnabled = s.transparency; alphaSlider.isEnabled = s.transparency
        if let v = main?.editor {
            let multi = v.send(SCI_GETSELECTIONS) > 1 || v.send(SCI_GETSELECTIONMODE) != Int(SC_SEL_STREAM)
            inSelection.isEnabled = v.send(SCI_GETSELECTIONEMPTY) == 0 && !multi
            if !inSelection.isEnabled && s.inSelection { var t = s; t.inSelection = false; state = t; inSelection.state = .off }
        }
        findNextButton.isHidden = s.twoButtons
        findUpButton.isHidden = !s.twoButtons
        findDownButton.isHidden = !s.twoButtons
        replaceInFilesButton.isEnabled = true
        // Boxes of Project panels that aren't open are greyed; the buttons need at least one usable tick.
        for (i, b) in projectBoxes.enumerated() { b.isEnabled = main?.dock.isVisible(PanelID.project(i + 1)) == true }
        let anyProject = projectBoxes.contains { $0.isEnabled && $0.state == .on }
        findInProjectsButton.isEnabled = anyProject
        replaceInProjectsButton.isEnabled = anyProject
    }

    /// Opens the Find in Projects tab with Project panel `n` ticked (Project panel workspace menu).
    func invokeFindInProjects(ticking n: Int) {
        if (1...3).contains(n) { projectBoxes[n - 1].state = .on }
        invoke(.findInProjects)
    }

    @objc private func projectBoxChanged() { refreshEnabling() }

    /// Files of the ticked, open Project panels.
    private var selectedProjectFiles: [String] {
        guard let m = main else { return [] }
        return projectBoxes.indices.filter { projectBoxes[$0].isEnabled && projectBoxes[$0].state == .on }
            .flatMap { m.panelContent(PanelID.project($0 + 1), as: ProjectPanel.self)?.allFiles ?? [] }
    }

    // MARK: Tabs and layout

    /// Shows the panel on `tab`. A second invocation on the same tab re-centres it over the main window.
    func invoke(_ tab: Tab) {
        let again = isVisible && self.currentTab == tab && isKeyWindow
        prefill()
        show(tab)
        if again, let w = main?.window {
            setFrameOrigin(NSPoint(x: w.frame.midX - frame.width / 2, y: w.frame.midY - frame.height / 2))
        }
        makeKeyAndOrderFront(nil)
        makeFirstResponder(findField)
        findField.currentEditor()?.selectAll(nil)
    }

    /// Fills Find what from the selection (or the caret word), and Directory from the document (Preferences › Searching).
    private func prefill() {
        guard let m = main else { return }
        let v = m.editor
        if settings.fillFindFromSelection {
            if v.send(SCI_GETSELECTIONEMPTY) == 0 {
                let sel = v.selectionRange
                let text = v.textRange(sel)
                if text.count <= settings.maxAutoFill { state.findText = text }
            } else if settings.selectWordUnderCaret, let w = v.wordAtCaret() {
                v.send(SCI_SETSEL, w.lowerBound, w.upperBound)
                state.findText = v.textRange(w)
            }
        }
        if settings.fillDirectoryFromDocument, let dir = m.current?.url?.deletingLastPathComponent().path { state.directory = dir }
        // Hidden setting in the original (Searching › Advanced here): filters follow the document's language.
        if settings.filterFollowsDocument, let exts = m.current?.language.extensions, !exts.isEmpty {
            state.filters = exts.map { "*." + $0 }.joined(separator: " ")
        }
        reloadFromState()
    }

    /// Searching › Use monospaced font in Find dialog (applies at once).
    func applyFieldFont() {
        findField.font = settings.monospacedFindField ? .monospacedSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: NSFont.systemFontSize)
    }

    func show(_ t: Tab) {
        currentTab = t
        tabControl.selectedSegment = t.rawValue
        title = L(UIText(key: t.title))
        let rows = grid.numberOfRows
        let visible: [Tab: Set<Int>] = [.find: [0], .replace: [0, 1], .findInFiles: [0, 1, 2, 3], .findInProjects: [0, 1, 2, 4], .mark: [0]]
        for r in 0..<rows { grid.row(at: r).isHidden = !(visible[t]!.contains(r)) || (state.reduced && r >= 2) }
        liveBox.isHidden = !(t == .find || t == .replace)
        swapButton.superview?.isHidden = t != .replace
        inSelection.isHidden = t.searchesFiles
        bookmarkLine.superview?.isHidden = t != .mark
        subfolders.superview?.isHidden = t != .findInFiles
        backward.isHidden = t.searchesFiles || t == .mark
        wrap.isHidden = t.searchesFiles
        groupsStack.isHidden = false
        for v in buttonStack.arrangedSubviews { v.isHidden = !(buttonRows[t]!.contains(v)) }
        for v in reducedHidden where state.reduced { v.isHidden = true }
        reduceButton.title = state.reduced ? "˅" : "˄"
        defaultButtonCell = (t == .findInFiles ? findInFilesButton : t == .findInProjects ? findInProjectsButton : t == .mark ? markAllButton
                             : (state.twoButtons ? findDownButton : findNextButton)).cell as? NSButtonCell
        refreshEnabling()
        fitHeight()
        scheduleLiveHighlight()
    }

    /// Height follows the content; width is free down to what the content needs.
    private func fitHeight() {
        guard let c = contentView else { return }
        c.layoutSubtreeIfNeeded()
        let fit = c.fittingSize
        let top = frame.maxY
        contentMinSize = NSSize(width: fit.width, height: fit.height)
        contentMaxSize = NSSize(width: 4000, height: fit.height)
        var r = frameRect(forContentRect: NSRect(origin: .zero, size: NSSize(width: max(fit.width, contentRect(forFrameRect: frame).width), height: fit.height)))
        r.origin = NSPoint(x: frame.minX, y: top - r.height)
        setFrame(r, display: true)
    }

    @objc private func tabClicked() { show(Tab(rawValue: tabControl.selectedSegment) ?? .find) }

    @objc private func toggleReduced() {
        state.reduced.toggle()
        show(currentTab)
    }

    // MARK: Keys

    override func sendEvent(_ e: NSEvent) {
        if e.type == .keyDown, e.keyCode == 48, e.modifierFlags.contains(.control) {
            let n = Tab.allCases.count
            show(Tab(rawValue: (currentTab.rawValue + (e.modifierFlags.contains(.shift) ? n - 1 : 1)) % n)!)
            return
        }
        if e.type == .leftMouseDown && !isKeyWindow { pendingActivationClick = e.eventNumber }
        super.sendEvent(e)
    }
    private var pendingActivationClick: Int?

    override func cancelOperation(_ sender: Any?) { closeClicked() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.insertNewline(_:)):
            captureFields()
            let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
            switch currentTab {
            case .find, .replace: runFindNext(backward: shift ? !state.backward : state.backward)
            case .findInFiles: findInFilesClicked()
            case .findInProjects: findInProjectsClicked()
            case .mark: markAllClicked()
            }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            closeClicked(); return true
        case #selector(NSResponder.deleteBackward(_:)) where NSApp.currentEvent?.modifierFlags.contains(.control) == true:
            textView.deleteWordBackward(nil); return true
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            guard let box = control as? NSComboBox, historyPath(box) != nil else { return false }
            cycleHistory(box, older: sel == #selector(NSResponder.moveDown(_:)))
            return true
        case #selector(NSResponder.deleteForward(_:)) where NSApp.currentEvent?.modifierFlags.contains(.shift) == true:
            guard let box = control as? NSComboBox else { return false }
            return removeHistoryEntry(box)
        default:
            return false
        }
    }

    func controlTextDidChange(_ n: Notification) {
        if let box = n.object as? NSComboBox { historyCursors[ObjectIdentifier(box)] = nil }
        captureFields()
        if n.object as AnyObject === findField || n.object as AnyObject === replaceField { checkPasted(); checkLength(n.object as? NSComboBox) }
        scheduleLiveHighlight()
    }

    func comboBoxSelectionDidChange(_ n: Notification) {
        DispatchQueue.main.async { self.captureFields(); self.setStatus(.clear); self.scheduleLiveHighlight() }
    }

    /// Row 1.196: a note when the text is too long to be kept for the next session (it still works now).
    static let longInputTip = L("The length of your input is very long and won't be saved for your next session.")
    private func checkLength(_ box: NSComboBox?) {
        guard let box else { return }
        if box.stringValue.count > SearchHistory.longestSaved {
            if statusLabel.stringValue != Self.longInputTip { setStatus(FindStatus(kind: .message, text: Self.longInputTip)) }
        } else if statusLabel.stringValue == Self.longInputTip {
            setStatus(.clear)
        }
    }

    /// Row 23: invisible characters pasted into Find what / Replace with.
    private func checkPasted() {
        guard NSApp.currentEvent?.type == .keyDown,
              NSApp.currentEvent?.charactersIgnoringModifiers == "v", NSApp.currentEvent?.modifierFlags.contains(.command) == true else { return }
        let text = findField.stringValue + replaceField.stringValue
        let invisible = text.unicodeScalars.contains { s in
            (s.properties.generalCategory == .control && s != "\t") || [0x200B, 0x200C, 0x200D, 0x200E, 0x200F, 0x2028, 0x2029, 0xFEFF, 0x00A0].contains(s.value)
        }
        if invisible {
            setStatus(FindStatus(kind: .warning, text: "Invisible characters in pasted \"Find what\" or \"Replace with\" content",
                                 hint: L("The pasted text contains invisible characters (such as line breaks or control characters). They will be part of the search.")))
        }
    }

    // MARK: Window events

    func windowDidBecomeKey(_ notification: Notification) {
        applyTransparency()
        guard let v = main?.editor else { return }
        refreshEnabling()
        let threshold = settings.inSelectionThreshold
        guard threshold > 0, inSelection.isEnabled || state.inSelection else { return }
        let chars = v.send(SCI_COUNTCHARACTERS, v.send(SCI_GETSELECTIONSTART), v.send(SCI_GETSELECTIONEND))
        let want = chars >= threshold && inSelection.isEnabled
        if want != state.inSelection {
            state.inSelection = want
            inSelection.state = want ? .on : .off
            autoChangedOnClick = pendingActivationClick
        }
        pendingActivationClick = nil
    }

    func windowDidResignKey(_ notification: Notification) { applyTransparency() }

    func windowWillClose(_ notification: Notification) { hidden() }

    private func applyTransparency() {
        let s = state
        alphaValue = s.transparency && (s.transparencyAlways || !isKeyWindow) ? CGFloat(s.alpha / 255) : 1
    }

    private func hidden() {
        setStatus(.clear)
        main?.editor.send(SCI_CALLTIPCANCEL)
        liveTimer?.invalidate()
        main?.search.clearLiveHighlight()
    }

    @objc func closeClicked() {
        orderOut(nil)
        hidden()
    }

    // MARK: Status line

    func setStatus(_ s: FindStatus) {
        statusLabel.stringValue = s.text
        // Find status colours come from the theme (Global Styles › Find status).
        let theme = Themes.shared.theme(for: statusLabel.effectiveAppearance)
        func c(_ id: String, _ fallback: NSColor) -> NSColor { theme.data.globals[id]?.fg.map(Theme.color) ?? fallback }
        switch s.kind {
        case .notFound: statusLabel.textColor = c("findNotFound", .systemRed)
        case .endReached: statusLabel.textColor = c("findEndReached", .systemGreen)
        case .warning: statusLabel.textColor = .systemOrange
        default: statusLabel.textColor = c("findMessage", .systemBlue)
        }
        statusLabel.toolTip = s.text
        hintButton.isHidden = s.hint == nil
        hintButton.toolTip = s.hint
        if s.kind == .notFound && isVisible { flash() }
    }

    @objc private func showHint() {
        guard let h = hintButton.toolTip else { return }
        let pop = NSPopover()
        let vc = NSViewController()
        let l = NSTextField(wrappingLabelWithString: h)
        l.preferredMaxLayoutWidth = 320
        let box = NSView(); l.translatesAutoresizingMaskIntoConstraints = false; box.addSubview(l)
        NSLayoutConstraint.activate([l.topAnchor.constraint(equalTo: box.topAnchor, constant: 10), l.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -10),
                                     l.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10), l.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10),
                                     l.widthAnchor.constraint(equalToConstant: 320)])
        vc.view = box
        pop.contentViewController = vc
        pop.behavior = .transient
        pop.show(relativeTo: hintButton.bounds, of: hintButton, preferredEdge: .maxY)
    }

    /// Not-found indication: the window blinks three times (Mac decision: no blink when "reduce motion" is on).
    private func flash() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let base = alphaValue
        for i in 0..<6 {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100 * i)) { [weak self] in
                self?.alphaValue = i % 2 == 0 ? base * 0.4 : base
            }
        }
    }

    // MARK: Actions

    /// Row 31: an action clicked while activating the window, which auto-changed In selection, isn't run.
    private func blockedBySearchWarning() -> Bool {
        defer { autoChangedOnClick = nil }
        guard let n = autoChangedOnClick, NSApp.currentEvent?.eventNumber == n else { return false }
        let a = NSAlert()
        a.messageText = L("Search warning")
        a.informativeText = L("The \"In selection\" checkbox state has been automatically modified.\nPlease verify the search condition before performing the action.")
        a.beginSheetModal(for: self)
        return true
    }

    private func afterAction() { historyCursors = [:]; reloadHistories(); scheduleLiveHighlight() }

    private func runFindNext(backward: Bool) {
        captureFields()
        guard !state.findText.isEmpty else { return }
        rec(backward ? .findPrevious : .findNext) { search.findNext(backward: backward) }
        afterAction()
    }

    @objc private func findNextClicked() { runFindNext(backward: state.backward) }
    @objc private func findUpClicked() { runFindNext(backward: true) }
    @objc private func findDownClicked() { runFindNext(backward: false) }
    /// Macro recording: a Find-window action is one step with all its settings.
    private func rec(_ a: SearchStep.Action, projects: [Bool] = [false, false, false], _ body: () -> Void) {
        if let m = main?.macros { m.record(search: a, projects: projects, body) } else { body() }
    }
    @objc private func countClicked() { captureFields(); if blockedBySearchWarning() { return }; rec(.count) { search.count() }; afterAction() }
    @objc private func findAllCurrentClicked() { captureFields(); if blockedBySearchWarning() { return }; rec(.findAllCurrent) { search.findAll(allDocuments: false) }; afterAction(); reloadFromState() }
    @objc private func findAllOpenClicked() { captureFields(); rec(.findAllOpen) { search.findAll(allDocuments: true) }; afterAction(); reloadFromState() }
    @objc private func replaceClicked() { captureFields(); rec(.replace) { search.replace() }; afterAction() }
    @objc private func replaceAllClicked() { captureFields(); if blockedBySearchWarning() { return }; rec(.replaceAll) { search.replaceAll() }; afterAction() }
    @objc private func replaceAllOpenClicked() { captureFields(); rec(.replaceAllOpen) { search.replaceAllInAllDocuments() }; afterAction() }
    @objc private func markAllClicked() { captureFields(); if blockedBySearchWarning() { return }; rec(.markAll) { search.markAll() }; afterAction() }
    @objc private func clearMarksClicked() { if blockedBySearchWarning() { return }; rec(.clearMarks) { search.clearAllMarks() } }
    @objc private func copyMarkedClicked() { search.copyMarkedText() }

    @objc private func findInFilesClicked() {
        captureFields()
        guard validDirectory() else { return }
        rec(.findInFiles) { search.findInFiles(replace: false) }
        afterAction()
    }

    @objc private func replaceInFilesClicked() {
        captureFields()
        guard validDirectory() else { return }
        rec(.replaceInFiles) { search.findInFiles(replace: true) }
        afterAction()
    }

    @objc private func findInProjectsClicked() { runInProjects(replace: false) }
    @objc private func replaceInProjectsClicked() { runInProjects(replace: true) }

    private func runInProjects(replace: Bool) {
        captureFields()
        guard !state.findText.isEmpty, projectBoxes.contains(where: { $0.isEnabled && $0.state == .on }) else { return }
        let chosen = projectBoxes.map { $0.isEnabled && $0.state == .on }
        rec(replace ? .replaceInProjects : .findInProjects, projects: chosen) { search.findInFiles(replace: replace, projectFiles: selectedProjectFiles) }
        afterAction()
    }

    private func validDirectory() -> Bool {
        var isDir: ObjCBool = false
        let path = (state.directory as NSString).expandingTildeInPath
        if state.directory.isEmpty || !FileManager.default.fileExists(atPath: path, isDirectory: &isDir) || !isDir.boolValue {
            makeFirstResponder(dirField); return false
        }
        return !state.findText.isEmpty
    }

    @objc private func browse() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false
        p.message = L("Select a folder to search from")
        let dir = (state.directory as NSString).expandingTildeInPath
        if !dir.isEmpty { p.directoryURL = URL(fileURLWithPath: dir) }
        p.beginSheetModal(for: self) { [weak self] r in
            guard r == .OK, let url = p.url, let self else { return }
            self.dirField.stringValue = url.path
            self.captureFields()
        }
    }

    @objc private func fillDirectory() {
        guard let url = main?.current?.url, FileManager.default.fileExists(atPath: url.path) else { return }
        dirField.stringValue = url.deletingLastPathComponent().path
        captureFields()
    }

    @objc private func swapClicked() { performSwap(state.swapMode) }

    @objc private func swapMenu() {
        let m = NSMenu()
        for (t, mode) in [("⇅ Swap Find with Replace", FindState.SwapMode.swap), ("⤵ Copy from Find to Replace", .findToReplace),
                          ("⤴ Copy from Replace to Find", .replaceToFind)] {
            let i = m.addItem(withTitle: t, action: #selector(swapMenuItem(_:)), keyEquivalent: "")
            i.target = self; i.representedObject = mode.rawValue
            i.state = mode == state.swapMode ? .on : .off
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: swapMenuButton.bounds.height + 2), in: swapMenuButton)
    }

    @objc private func swapMenuItem(_ i: NSMenuItem) {
        guard let raw = i.representedObject as? String, let mode = FindState.SwapMode(rawValue: raw) else { return }
        state.swapMode = mode
        performSwap(mode)
        reloadFromState()
    }

    private func performSwap(_ mode: FindState.SwapMode) {
        captureFields()
        let f = state.findText, r = state.replaceText
        guard f != r else { return }
        switch mode {
        case .swap: if f.isEmpty && r.isEmpty { return }; state.findText = r; state.replaceText = f
        case .findToReplace: if f.isEmpty { return }; state.replaceText = f
        case .replaceToFind: if r.isEmpty { return }; state.findText = r
        }
        reloadFromState()
        scheduleLiveHighlight()
    }

    // MARK: Live highlight

    func scheduleLiveHighlight() {
        liveTimer?.invalidate()
        liveTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in self?.liveHighlightNow() }
    }

    func liveHighlightNow() {
        guard let s = main?.search else { return }
        if isVisible && state.liveHighlight && (currentTab == .find || currentTab == .replace) { s.updateLiveHighlight() } else { s.clearLiveHighlight() }
    }

    override func makeFirstResponder(_ r: NSResponder?) -> Bool { super.makeFirstResponder(r) }
}

/// Rounded frame drawn behind a group of options.
final class GroupFrameView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        NSColor.quaternaryLabelColor.withAlphaComponent(0.06).setFill(); p.fill()
        NSColor.separatorColor.setStroke(); p.stroke()
    }
}
