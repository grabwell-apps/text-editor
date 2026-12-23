import AppKit
import ScintillaKit
import EditorCore

private func stack(_ views: [NSView], vertical: Bool, spacing: CGFloat = 8) -> NSStackView {
    let s = NSStackView(views: views)
    s.orientation = vertical ? .vertical : .horizontal
    s.alignment = vertical ? .leading : .firstBaseline
    s.spacing = spacing
    return s
}

private func install(_ s: NSStackView, in panel: NSPanel, insets: NSEdgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)) {
    s.edgeInsets = insets
    s.translatesAutoresizingMaskIntoConstraints = false
    let c = NSView(); panel.contentView = c; c.addSubview(s)
    NSLayoutConstraint.activate([s.topAnchor.constraint(equalTo: c.topAnchor), s.bottomAnchor.constraint(equalTo: c.bottomAnchor),
                                 s.leadingAnchor.constraint(equalTo: c.leadingAnchor), s.trailingAnchor.constraint(equalTo: c.trailingAnchor)])
}

private func centre(_ p: NSWindow, over w: NSWindow?) {
    guard let w else { p.center(); return }
    p.setFrameOrigin(NSPoint(x: w.frame.midX - p.frame.width / 2, y: w.frame.midY - p.frame.height / 2))
}

// MARK: - Go To

/// Modeless Go To window: line or byte offset.
final class GoToWindow: NSPanel, NSTextFieldDelegate {
    static let shared = GoToWindow()
    private weak var main: MainWindowController?
    private let lineRadio = NSButton(radioButtonWithTitle: L("Line"), target: nil, action: nil)
    private let offsetRadio = NSButton(radioButtonWithTitle: L("Offset"), target: nil, action: nil)
    private let here = NSTextField(labelWithString: "")
    private let field = NSTextField()
    private let limit = NSTextField(labelWithString: "")

    private init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 387, height: 150), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: true)
        title = "Go To..."
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = true
        for b in [lineRadio, offsetRadio] { b.target = self; b.action = #selector(modeChanged) }
        lineRadio.state = .on
        field.placeholderString = L("Number")
        field.setAccessibilityLabel(L("You want to go to"))
        field.delegate = self
        field.widthAnchor.constraint(equalToConstant: 140).isActive = true
        let go = NSButton(title: L("Go"), target: self, action: #selector(goClicked)); go.keyEquivalent = "\r"
        let cancel = NSButton(title: L("I'm going nowhere"), target: self, action: #selector(cancelClicked)); cancel.keyEquivalent = "\u{1b}"
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: L("You are here:")), here],
            [NSTextField(labelWithString: L("You want to go to:")), field],
            [NSTextField(labelWithString: L("You can't go further than:")), limit],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        let s = stack([stack([lineRadio, offsetRadio], vertical: false, spacing: 16), grid, stack([NSView(), cancel, go], vertical: false)], vertical: true, spacing: 12)
        install(s, in: self)
    }

    func show(for m: MainWindowController) {
        main = m
        refresh()
        centre(self, over: m.window)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(field)
    }

    private var lineMode: Bool { lineRadio.state == .on }

    private func refresh() {
        guard let v = main?.editor else { return }
        if lineMode {
            here.stringValue = "\(v.send(SCI_LINEFROMPOSITION, v.currentPos) + 1)"
            limit.stringValue = "\(v.lineCount)"
        } else {
            here.stringValue = "\(v.currentPos)"
            limit.stringValue = "\(max(0, v.send(SCI_GETLENGTH) - 1))"
        }
    }

    @objc private func modeChanged() { refresh() }

    @objc private func goClicked() {
        guard let m = main, let n = Int(field.stringValue.trimmingCharacters(in: .whitespaces)), n >= 0 else { return }
        let v = m.editor
        orderOut(nil)
        if lineMode {
            let line = max(0, min(n - 1, v.lineCount - 1))
            v.send(SCI_ENSUREVISIBLE, line)
            v.send(SCI_GOTOLINE, line)
        } else {
            let pos = min(n, v.send(SCI_GETLENGTH))
            v.send(SCI_ENSUREVISIBLE, v.send(SCI_LINEFROMPOSITION, pos))
            v.send(SCI_GOTOPOS, pos)
        }
        m.window?.makeKeyAndOrderFront(nil)
        v.takeFocus()
    }

    @objc private func cancelClicked() { orderOut(nil) }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

// MARK: - Find Characters in Range

/// Modeless "Find Characters in Range..." window. Byte values are tested one by one (UTF-8 multi-byte characters too).
final class CharRangeWindow: NSPanel {
    static let shared = CharRangeWindow()
    private weak var main: MainWindowController?
    private let nonASCII = NSButton(radioButtonWithTitle: L("Non-ASCII characters (128-255)"), target: nil, action: nil)
    private let ascii = NSButton(radioButtonWithTitle: L("ASCII characters (0-127)"), target: nil, action: nil)
    private let custom = NSButton(radioButtonWithTitle: L("My range:"), target: nil, action: nil)
    private let from = NSTextField(string: "0")
    private let to = NSTextField(string: "255")
    private let up = NSButton(radioButtonWithTitle: L("Up"), target: nil, action: nil)
    private let down = NSButton(radioButtonWithTitle: L("Down"), target: nil, action: nil)
    private let wrap = NSButton(checkboxWithTitle: L("Wrap around"), target: nil, action: nil)

    private init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 400, height: 161), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: true)
        title = L("Find Characters in Range...")
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = true
        nonASCII.state = .on; down.state = .on
        for b in [nonASCII, ascii, custom] { b.target = self; b.action = #selector(rangeChanged) }
        for b in [up, down] { b.target = self; b.action = #selector(directionChanged(_:)) }
        for f in [from, to] { f.widthAnchor.constraint(equalToConstant: 48).isActive = true }
        from.setAccessibilityLabel(L("Range start")); to.setAccessibilityLabel(L("Range end"))
        let find = NSButton(title: L("Find"), target: self, action: #selector(findClicked)); find.keyEquivalent = "\r"
        let close = NSButton(title: L("Close"), target: self, action: #selector(closeClicked)); close.keyEquivalent = "\u{1b}"
        let left = stack([nonASCII, ascii, stack([custom, from, NSTextField(labelWithString: "-"), to], vertical: false, spacing: 4)], vertical: true, spacing: 6)
        let dir = stack([NSTextField(labelWithString: L("Direction")), up, down, wrap], vertical: true, spacing: 4)
        let buttons = stack([find, close], vertical: true, spacing: 8)
        let s = stack([left, dir, buttons], vertical: false, spacing: 18)
        s.alignment = .top
        install(s, in: self)
        rangeChanged()
    }

    func show(for m: MainWindowController) {
        main = m
        if !isVisible { centre(self, over: m.window) }
        makeKeyAndOrderFront(nil)
    }

    @objc private func rangeChanged() { from.isEnabled = custom.state == .on; to.isEnabled = custom.state == .on }
    @objc private func directionChanged(_ b: NSButton) { up.state = b === up ? .on : .off; down.state = b === down ? .on : .off }

    private func range() -> ClosedRange<UInt8>? {
        if nonASCII.state == .on { return 128...255 }
        if ascii.state == .on { return 0...127 }
        guard let a = Int(from.stringValue), let b = Int(to.stringValue), (0...255).contains(a), (0...255).contains(b), a <= b else { return nil }
        return UInt8(a)...UInt8(b)
    }

    @objc private func findClicked() {
        guard let v = main?.editor else { return }
        guard let r = range() else {
            let a = NSAlert(); a.messageText = L("Range Value problem"); a.informativeText = L("You should type between 0 and 255.")
            a.beginSheetModal(for: self); return
        }
        let backward = up.state == .on
        let sel = v.selectionRange
        let found: Int? = v.withBytes { buf in
            let b = buf.bindMemory(to: UInt8.self)
            func scan(_ positions: StrideTo<Int>) -> Int? { for i in positions where r.contains(b[i]) { return i }; return nil }
            if backward {
                return scan(stride(from: sel.lowerBound - 1, to: -1, by: -1)) ?? (wrap.state == .on ? scan(stride(from: b.count - 1, to: sel.lowerBound - 1, by: -1)) : nil)
            }
            return scan(stride(from: sel.upperBound, to: b.count, by: 1)) ?? (wrap.state == .on ? scan(stride(from: 0, to: sel.upperBound, by: 1)) : nil)
        }
        guard let pos = found else { return }
        v.reveal(pos..<(pos + 1))
    }

    @objc private func closeClicked() { orderOut(nil) }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
}

// MARK: - Incremental search bar

/// Bar at the bottom (or top) of the main window: literal search as you type, always wrapping.
final class IncrementalSearchBar: NSView, NSSearchFieldDelegate {
    weak var main: MainWindowController?
    let field = NSSearchField()
    private let prev = NSButton(title: "<", target: nil, action: nil)
    private let next = NSButton(title: ">", target: nil, action: nil)
    private let matchCase = NSButton(checkboxWithTitle: L("Match case"), target: nil, action: nil)
    private let highlightAll = NSButton(checkboxWithTitle: L("Highlight all"), target: nil, action: nil)
    private let countBox = NSButton(checkboxWithTitle: L("Count"), target: nil, action: nil)
    private let message = NSTextField(labelWithString: "")
    private let positionButton = NSButton(title: "˄", target: nil, action: nil)
    private let close = NSButton()
    /// Where typing searches from: the start of the current match.
    private var origin = 0
    private var app: AppState { AppState.shared }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 30))
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel(L("Incremental search"))
        close.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("Close incremental search"))
        close.isBordered = false
        field.placeholderString = L("Find")
        field.setAccessibilityLabel(L("Find"))
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
        field.widthAnchor.constraint(lessThanOrEqualToConstant: 320).isActive = true
        let w = field.widthAnchor.constraint(equalToConstant: 260); w.priority = .init(200); w.isActive = true
        prev.bezelStyle = .smallSquare; next.bezelStyle = .smallSquare; positionButton.bezelStyle = .smallSquare
        prev.toolTip = L("Find previous (Shift+Return)"); next.toolTip = L("Find next (Return)")
        prev.setAccessibilityLabel(L("Find previous")); next.setAccessibilityLabel(L("Find next"))
        positionButton.toolTip = L("Move the bar to the top or bottom of the window")
        positionButton.setAccessibilityLabel(L("Move bar"))
        message.lineBreakMode = .byTruncatingTail
        message.setContentCompressionResistancePriority(.init(100), for: .horizontal)
        message.font = .systemFont(ofSize: 11)
        message.setAccessibilityLabel(L("Incremental search status"))
        for (c, a) in [(prev, #selector(prevClicked)), (next, #selector(nextClicked)), (matchCase, #selector(optionChanged)),
                       (highlightAll, #selector(optionChanged)), (countBox, #selector(optionChanged)),
                       (positionButton, #selector(togglePosition)), (close, #selector(closeClicked))] as [(NSButton, Selector)] {
            c.target = self; c.action = a
        }
        for c in [matchCase, highlightAll, countBox, prev, next] { c.controlSize = .small }
        let s = NSStackView(views: [close, NSTextField(labelWithString: L("Find:")), field, prev, next, matchCase, highlightAll, countBox, message, positionButton])
        s.orientation = .horizontal; s.spacing = 6
        s.setHuggingPriority(.init(1), for: .horizontal)
        s.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
        // Controls that don't fit drop out from the right-hand side except the position toggle (layout rule).
        s.setVisibilityPriority(.init(300), for: countBox)
        s.setVisibilityPriority(.init(400), for: highlightAll)
        s.setVisibilityPriority(.init(500), for: matchCase)
        s.setVisibilityPriority(.init(200), for: message)
        s.translatesAutoresizingMaskIntoConstraints = false
        addSubview(s)
        NSLayoutConstraint.activate([s.topAnchor.constraint(equalTo: topAnchor), s.bottomAnchor.constraint(equalTo: bottomAnchor),
                                     s.leadingAnchor.constraint(equalTo: leadingAnchor), s.trailingAnchor.constraint(equalTo: trailingAnchor),
                                     heightAnchor.constraint(equalToConstant: 30)])
        reloadOptions()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: app.find.incAtTop ? 0 : bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    private func reloadOptions() {
        let f = app.find
        matchCase.state = f.incMatchCase ? .on : .off
        highlightAll.state = f.incHighlightAll ? .on : .off
        countBox.state = f.incCount ? .on : .off
        positionButton.title = f.incAtTop ? "˅" : "˄"
    }

    /// Shows the bar (or repeats the search forward when it already has focus).
    func invoke() {
        guard let m = main, let w = m.window else { return }
        if !isHidden, let fr = w.firstResponder as? NSView, fr.isDescendant(of: field) || fr === field.currentEditor() { search(forward: true, step: true); return }
        let sel = m.editor.selectionRange
        if !sel.isEmpty { field.stringValue = m.editor.textRange(sel) }
        origin = sel.lowerBound
        if isHidden { isHidden = false; m.layoutIncrementalBar() }
        w.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        if !field.stringValue.isEmpty { search(forward: true, step: false) }
    }

    @objc func closeClicked() {
        guard let m = main else { return }
        clearHighlights()
        isHidden = true
        m.layoutIncrementalBar()
        m.editor.takeFocus()
    }

    @objc private func optionChanged() {
        app.find.incMatchCase = matchCase.state == .on
        app.find.incHighlightAll = highlightAll.state == .on
        app.find.incCount = countBox.state == .on
        search(forward: true, step: false)
    }

    @objc private func togglePosition() {
        app.find.incAtTop.toggle()
        reloadOptions()
        needsDisplay = true
        main?.layoutIncrementalBar()
    }

    @objc private func prevClicked() { search(forward: false, step: true) }
    @objc private func nextClicked() { search(forward: true, step: true) }

    func controlTextDidChange(_ obj: Notification) { search(forward: true, step: false) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.insertNewline(_:)):
            search(forward: NSApp.currentEvent?.modifierFlags.contains(.shift) != true, step: true); return true
        case #selector(NSResponder.cancelOperation(_:)):
            closeClicked(); return true
        default: return false
        }
    }

    private var pattern: SearchPattern? {
        guard !field.stringValue.isEmpty else { return nil }
        return try? SearchPattern(field.stringValue, options: SearchOptions(mode: .normal, matchCase: app.find.incMatchCase))
    }

    /// `step`: move to the next/previous match; otherwise (re)search from the current match's start while typing.
    func search(forward: Bool, step: Bool) {
        guard let v = main?.editor else { return }
        guard let p = pattern else { setNotFound(false); message.stringValue = ""; clearHighlights(); return }
        let sel = v.selectionRange
        var found: Range<Int>?
        var wrapped = false
        try? v.withBytes { buf in
            if forward {
                let from = step ? sel.upperBound : origin
                found = try p.find(in: buf, from: from)
                if found == nil, let r = try p.find(in: buf, from: 0, limit: from) { found = r; wrapped = true }
            } else {
                found = try p.findLast(in: buf, lo: 0, before: sel.lowerBound)
                if found == nil, let r = try p.findLast(in: buf, lo: sel.lowerBound, before: buf.count) { found = r; wrapped = true }
            }
        }
        guard let r = found else {
            setNotFound(true)
            message.stringValue = L("Phrase not found")
            highlightVisible()
            return
        }
        setNotFound(false)
        v.reveal(r)
        origin = r.lowerBound
        var parts: [String] = []
        if app.find.incCount {
            var index = 0, total = 0
            _ = try? v.withBytes { try p.each(in: $0) { m, _ in total += 1; if m.lowerBound <= r.lowerBound { index = total }; return true } }
            parts.append("\(index)/\(total)")
        }
        if wrapped { parts.append(forward ? "Reached end of page, continued from top" : "Reached top of page, continued from bottom") }
        message.stringValue = parts.joined(separator: "  ")
        let g = Themes.shared.theme(for: effectiveAppearance).data.globals
        message.textColor = wrapped ? (g["findEndReached"]?.fg.map(Theme.color) ?? .systemGreen) : .secondaryLabelColor
        highlightVisible()
    }

    /// Not found: the field turns the error colour (the Dark Mode tone's Error in dark appearance).
    private func setNotFound(_ on: Bool) {
        let error = Themes.shared.tone(for: effectiveAppearance)?.error ?? .systemRed
        field.textColor = on ? .white : .textColor
        field.backgroundColor = on ? error : .textBackgroundColor
        field.drawsBackground = on
        (field.cell as? NSSearchFieldCell)?.drawsBackground = on
        message.textColor = on ? (Themes.shared.theme(for: effectiveAppearance).data.globals["findNotFound"]?.fg.map(Theme.color) ?? .systemRed)
            : .secondaryLabelColor
    }

    func clearHighlights() {
        guard let v = main?.editor else { return }
        v.send(SCI_SETINDICATORCURRENT, Indic.incremental)
        v.send(SCI_INDICATORCLEARRANGE, 0, v.send(SCI_GETLENGTH))
    }

    /// "Highlight all": the visible lines plus one screen below.
    func highlightVisible() {
        clearHighlights()
        guard app.find.incHighlightAll, !isHidden, let v = main?.editor, let p = pattern else { return }
        let firstDisplay = v.send(SCI_GETFIRSTVISIBLELINE)
        let first = v.send(SCI_DOCLINEFROMVISIBLE, firstDisplay)
        let last = v.send(SCI_DOCLINEFROMVISIBLE, firstDisplay + v.send(SCI_LINESONSCREEN) * 2)
        let range = v.send(SCI_POSITIONFROMLINE, first)..<v.send(SCI_GETLINEENDPOSITION, min(last, v.lineCount - 1))
        var found: [Range<Int>] = []
        _ = try? v.withBytes { try p.each(in: $0, range: range) { r, _ in found.append(r); return found.count < 5000 } }
        v.send(SCI_SETINDICATORCURRENT, Indic.incremental)
        for r in found where !r.isEmpty { v.send(SCI_INDICATORFILLRANGE, r.lowerBound, r.count) }
    }
}
