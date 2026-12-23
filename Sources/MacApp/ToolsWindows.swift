import AppKit
import ScintillaKit
import EditorCore

/// A scrolling, editable or read-only plain text box.
private func textBox(editable: Bool, mono: Bool) -> (NSScrollView, NSTextView) {
    let scroll = NSTextView.scrollableTextView()
    let tv = scroll.documentView as! NSTextView
    tv.isEditable = editable
    tv.isRichText = false
    tv.allowsUndo = editable
    tv.isAutomaticQuoteSubstitutionEnabled = false
    tv.isAutomaticDashSubstitutionEnabled = false
    tv.isAutomaticTextReplacementEnabled = false
    tv.isAutomaticSpellingCorrectionEnabled = false
    tv.font = mono ? .monospacedSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 12)
    scroll.borderType = .bezelBorder
    scroll.hasVerticalScroller = true
    return (scroll, tv)
}

// MARK: - Generate digest from text

final class HashTextWindow: NSWindowController, NSTextViewDelegate {
    private static var windows: [HashKind: HashTextWindow] = [:]
    static func show(_ kind: HashKind) {
        let w = windows[kind] ?? HashTextWindow(kind)
        windows[kind] = w
        w.showWindow(nil)
        w.window?.makeFirstResponder(w.input)
    }

    let kind: HashKind
    let input: NSTextView
    let output: NSTextView
    let perLine = NSButton(checkboxWithTitle: L("Treat each line as a separate string"), target: nil, action: nil)

    init(_ kind: HashKind) {
        self.kind = kind
        let (inScroll, inView) = textBox(editable: true, mono: false)
        let (outScroll, outView) = textBox(editable: false, mono: true)
        input = inView; output = outView
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 530, height: 318), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        w.title = L("Generate \(kind.name) digest")
        super.init(window: w)
        let v = w.contentView!
        inScroll.frame = NSRect(x: 16, y: 178, width: 498, height: 124)
        perLine.frame = NSRect(x: 16, y: 150, width: 400, height: 20)
        outScroll.frame = NSRect(x: 16, y: 56, width: 498, height: 88)
        let copy = NSButton(title: L("Copy to Clipboard"), target: self, action: #selector(copyResult(_:)))
        copy.frame = NSRect(x: 260, y: 12, width: 150, height: 32)
        let close = NSButton(title: L("Close"), target: self, action: #selector(closeWindow(_:)))
        close.keyEquivalent = "\u{1b}"
        close.frame = NSRect(x: 414, y: 12, width: 100, height: 32)
        perLine.target = self; perLine.action = #selector(update)
        input.delegate = self
        for x in [inScroll, perLine, outScroll, copy, close] as [NSView] { v.addSubview(x) }
        w.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    func textDidChange(_ notification: Notification) { update() }

    @objc func update() {
        output.string = input.string.isEmpty ? "" : kind.digest(text: input.string, perLine: perLine.state == .on)
    }
    @objc private func copyResult(_ s: Any?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(output.string, forType: .string)
    }
    @objc private func closeWindow(_ s: Any?) { window?.orderOut(nil) }
}

// MARK: - Generate digest from files

final class HashFilesWindow: NSWindowController {
    private static var windows: [HashKind: HashFilesWindow] = [:]
    static func show(_ kind: HashKind) {
        let w = windows[kind] ?? HashFilesWindow(kind)
        windows[kind] = w
        w.showWindow(nil)
    }

    let kind: HashKind
    let files: NSTextView
    let output: NSTextView

    init(_ kind: HashKind) {
        self.kind = kind
        let (fScroll, fView) = textBox(editable: false, mono: false)
        let (outScroll, outView) = textBox(editable: false, mono: true)
        files = fView; output = outView
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 530, height: 318), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        w.title = L("Generate \(kind.name) digest from files")
        super.init(window: w)
        let v = w.contentView!
        let choose = NSButton(title: L("Choose files to generate \(kind.name)…"), target: self, action: #selector(choose(_:)))
        choose.frame = NSRect(x: 12, y: 272, width: 300, height: 32)
        fScroll.frame = NSRect(x: 16, y: 170, width: 498, height: 96)
        outScroll.frame = NSRect(x: 16, y: 56, width: 498, height: 106)
        let copy = NSButton(title: L("Copy to Clipboard"), target: self, action: #selector(copyResult(_:)))
        copy.frame = NSRect(x: 260, y: 12, width: 150, height: 32)
        let close = NSButton(title: L("Close"), target: self, action: #selector(closeWindow(_:)))
        close.keyEquivalent = "\u{1b}"
        close.frame = NSRect(x: 414, y: 12, width: 100, height: 32)
        for x in [choose, fScroll, outScroll, copy, close] as [NSView] { v.addSubview(x) }
        w.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func choose(_ s: Any?) {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        guard p.runModal() == .OK else { return }
        hash(p.urls)
    }

    /// One "digest  name" line per file, as the command-line sum tools print.
    func hash(_ urls: [URL]) {
        files.string = urls.map(\.path).joined(separator: "\n")
        output.string = urls.map { u in
            guard let d = try? Data(contentsOf: u, options: .mappedIfSafe) else { return "(cannot read)  \(u.lastPathComponent)" }
            return "\(kind.hex(d))  \(u.lastPathComponent)"
        }.joined(separator: "\n")
    }
    @objc private func copyResult(_ s: Any?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(output.string, forType: .string)
    }
    @objc private func closeWindow(_ s: Any?) { window?.orderOut(nil) }
}

extension MainWindowController {
    /// Tag = HashKind raw value.
    @objc func hashFromText(_ s: NSMenuItem) { if let k = HashKind(rawValue: s.tag) { HashTextWindow.show(k) } }
    @objc func hashFromFiles(_ s: NSMenuItem) { if let k = HashKind(rawValue: s.tag) { HashFilesWindow.show(k) } }
    /// With one non-empty selection, its digest goes to the clipboard; nothing happens otherwise.
    @objc func hashSelectionToClipboard(_ s: NSMenuItem) {
        guard let k = HashKind(rawValue: s.tag), editor.send(SCI_GETSELECTIONS) == 1, !editor.selectionRange.isEmpty else { return }
        copyString(k.hex(Data(editor.textRange(editor.selectionRange).utf8)))
    }
}

// MARK: - Column / Multi-Selection Editor

final class ColumnEditorWindow: NSWindowController {
    static let shared = ColumnEditorWindow()
    private weak var main: MainWindowController?

    let textRadio = NSButton(radioButtonWithTitle: L("Text to Insert"), target: nil, action: nil)
    let numberRadio = NSButton(radioButtonWithTitle: L("Number to Insert"), target: nil, action: nil)
    let textField = NSTextField()
    let initialField = NSTextField(), stepField = NSTextField(), repeatField = NSTextField()
    let leadingPop = NSPopUpButton()
    let baseRadios = ["Dec", "Hex", "Oct", "Bin"].map { NSButton(radioButtonWithTitle: $0, target: nil, action: nil) }
    let casePop = NSPopUpButton()
    let errorLabel = NSTextField(labelWithString: "")
    private var defaults: UserDefaults { AppState.shared.settings.defaults }

    init() {
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 360), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        w.title = L("Column / Multi-Selection Editor")
        super.init(window: w)
        let v = w.contentView!
        textRadio.frame = NSRect(x: 16, y: 324, width: 200, height: 20)
        textField.frame = NSRect(x: 36, y: 294, width: 288, height: 24)
        numberRadio.frame = NSRect(x: 16, y: 262, width: 200, height: 20)
        var y: CGFloat = 230
        for (title, field) in [(L("Initial number:"), initialField), (L("Increase by:"), stepField), ("Repeat:", repeatField)] {
            let l = NSTextField(labelWithString: title); l.frame = NSRect(x: 36, y: y + 2, width: 110, height: 20)
            field.frame = NSRect(x: 150, y: y, width: 174, height: 24)
            v.addSubview(l); v.addSubview(field)
            y -= 32
        }
        let leadLabel = NSTextField(labelWithString: L("Leading:")); leadLabel.frame = NSRect(x: 36, y: y + 2, width: 110, height: 20)
        leadingPop.frame = NSRect(x: 146, y: y - 2, width: 182, height: 26)
        leadingPop.addItems(withTitles: ["None", "Zeros", "Spaces"])
        y -= 36
        let fmtLabel = NSTextField(labelWithString: L("Format:")); fmtLabel.frame = NSRect(x: 36, y: y + 2, width: 60, height: 20)
        for (i, r) in baseRadios.enumerated() {
            r.frame = NSRect(x: 100 + CGFloat(i % 2) * 70, y: y - CGFloat(i / 2) * 24, width: 66, height: 20)
            r.target = self; r.action = #selector(baseChanged(_:))
            v.addSubview(r)
        }
        casePop.frame = NSRect(x: 246, y: y - 4, width: 82, height: 26)
        casePop.addItems(withTitles: ["a-f", "A-F"])
        errorLabel.frame = NSRect(x: 16, y: 56, width: 308, height: 18)
        errorLabel.textColor = .systemRed
        let ok = NSButton(title: L("OK"), target: self, action: #selector(ok(_:)))
        ok.keyEquivalent = "\r"
        ok.frame = NSRect(x: 230, y: 12, width: 96, height: 32)
        let cancel = NSButton(title: L("Cancel"), target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = NSRect(x: 130, y: 12, width: 96, height: 32)
        textRadio.target = self; textRadio.action = #selector(modeChanged(_:))
        numberRadio.target = self; numberRadio.action = #selector(modeChanged(_:))
        for x in [textRadio, textField, numberRadio, leadLabel, leadingPop, fmtLabel, casePop, errorLabel, ok, cancel] as [NSView] { v.addSubview(x) }
        restore()
    }
    required init?(coder: NSCoder) { fatalError() }

    private var base: Int { [10, 16, 8, 2][baseRadios.firstIndex { $0.state == .on } ?? 0] }

    private func restore() {
        let d = defaults
        let textMode = d.bool(forKey: "colEditTextMode")
        textRadio.state = textMode ? .on : .off
        numberRadio.state = textMode ? .off : .on
        textField.stringValue = d.string(forKey: "colEditText") ?? ""
        initialField.stringValue = d.string(forKey: "colEditInitial") ?? ""
        stepField.stringValue = d.string(forKey: "colEditStep") ?? ""
        repeatField.stringValue = d.string(forKey: "colEditRepeat") ?? ""
        leadingPop.selectItem(at: d.integer(forKey: "colEditLeading"))
        let b = d.integer(forKey: "colEditBase")
        for (i, r) in baseRadios.enumerated() { r.state = i == b ? .on : .off }
        casePop.selectItem(at: d.integer(forKey: "colEditUpper"))
        syncEnabled()
    }

    private func store() {
        let d = defaults
        d.set(textRadio.state == .on, forKey: "colEditTextMode")
        d.set(textField.stringValue, forKey: "colEditText")
        d.set(initialField.stringValue, forKey: "colEditInitial")
        d.set(stepField.stringValue, forKey: "colEditStep")
        d.set(repeatField.stringValue, forKey: "colEditRepeat")
        d.set(leadingPop.indexOfSelectedItem, forKey: "colEditLeading")
        d.set(baseRadios.firstIndex { $0.state == .on } ?? 0, forKey: "colEditBase")
        d.set(casePop.indexOfSelectedItem, forKey: "colEditUpper")
    }

    private func syncEnabled() {
        let numbers = numberRadio.state == .on
        textField.isEnabled = !numbers
        for c in [initialField, stepField, repeatField] as [NSControl] + [leadingPop] + baseRadios { c.isEnabled = numbers }
        casePop.isEnabled = numbers && base == 16
        errorLabel.stringValue = ""
    }

    @objc private func modeChanged(_ s: NSButton) {
        textRadio.state = s === textRadio ? .on : .off
        numberRadio.state = s === numberRadio ? .on : .off
        syncEnabled()
    }
    @objc private func baseChanged(_ s: NSButton) {
        for r in baseRadios { r.state = r === s ? .on : .off }
        syncEnabled()
    }

    func show(for main: MainWindowController) {
        self.main = main
        if let w = window, let mw = main.window, !w.isVisible {
            w.setFrameOrigin(NSPoint(x: mw.frame.midX - w.frame.width / 2, y: mw.frame.midY - w.frame.height / 2))
        }
        showWindow(nil)
    }

    private func flash(_ field: NSTextField) {
        let digits = ["Dec": "0-9", "Hex": "0-9, A-F", "Oct": "0-7", "Bin": "0 and 1"][baseRadios.first { $0.state == .on }?.title ?? "Dec"]!
        let name = ["Dec": "Decimal", "Hex": "Hex", "Oct": "Octal", "Bin": "Binary"][baseRadios.first { $0.state == .on }?.title ?? "Dec"]!
        errorLabel.stringValue = L("\(name) numbers use \(digits)!")
        field.backgroundColor = NSColor.systemRed.withAlphaComponent(0.3)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { field.backgroundColor = .textBackgroundColor }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in self?.errorLabel.stringValue = "" }
        window?.makeFirstResponder(field)
    }

    @objc func ok(_ s: Any?) {
        guard let main, main.canEdit else { return }
        let numbers = numberRadio.state == .on
        if numbers {
            for f in [initialField, stepField, repeatField] where !ColumnNumbers.digitsValid(f.stringValue, base: base) { flash(f); return }
        }
        store()
        let start = Int(initialField.stringValue, radix: base) ?? 0
        let step = Int(stepField.stringValue, radix: base) ?? 0
        let rep = max(1, Int(repeatField.stringValue, radix: base) ?? 1)
        let leading = ColumnNumbers.Leading(rawValue: leadingPop.indexOfSelectedItem) ?? .none
        main.insertColumn { rows in
            numbers ? ColumnNumbers.make(rows: rows, start: start, step: step, repeat: rep, base: base,
                                         uppercase: casePop.indexOfSelectedItem == 1, leading: leading)
                    : Array(repeating: textField.stringValue, count: rows)
        }
        window?.orderOut(nil)
    }
    @objc private func cancel(_ s: Any?) { window?.orderOut(nil) }
}

extension MainWindowController {
    /// Inserts one string per row: at each caret of a column or multi-selection (top to bottom), or at the caret's
    /// column on every line from the caret line to the end, padding short lines with spaces. One undo step; the
    /// rows stay multi-selected afterwards.
    func insertColumn(_ make: (Int) -> [String]) {
        let e = editor
        struct Row { var line: Int; var pos: Int; var virtual: Int }
        var rows: [Row] = []
        let n = e.send(SCI_GETSELECTIONS)
        if n > 1 {
            for i in 0..<n {
                let a = e.send(SCI_GETSELECTIONNSTART, i)
                let va = min(e.send(SCI_GETSELECTIONNANCHORVIRTUALSPACE, i), e.send(SCI_GETSELECTIONNCARETVIRTUALSPACE, i))
                rows.append(Row(line: e.send(SCI_LINEFROMPOSITION, a), pos: a, virtual: va))
            }
            rows.sort { $0.line < $1.line }
        } else {
            let caret = e.currentPos
            let col = e.send(SCI_GETCOLUMN, caret) + e.send(SCI_GETSELECTIONNCARETVIRTUALSPACE, 0)
            for l in e.send(SCI_LINEFROMPOSITION, caret)..<e.lineCount {
                let p = e.send(SCI_FINDCOLUMN, l, col)
                rows.append(Row(line: l, pos: p, virtual: col - e.send(SCI_GETCOLUMN, p)))
            }
        }
        let texts = make(rows.count)
        e.send(SCI_BEGINUNDOACTION)
        for (r, t) in zip(rows, texts).reversed() {
            e.send(SCI_INSERTTEXT, r.pos, string: String(repeating: " ", count: max(0, r.virtual)) + t)
        }
        e.send(SCI_ENDUNDOACTION)
        // Insertions shift later rows down the document; place a caret after each inserted text, top to bottom.
        var delta = 0
        e.send(SCI_CLEARSELECTIONS)
        for (i, (r, t)) in zip(rows, texts).enumerated() {
            delta += max(0, r.virtual) + t.utf8.count
            let end = r.pos + delta
            if i == 0 { e.send(SCI_SETSELECTION, end, end) } else { e.send(SCI_ADDSELECTION, end, end) }
        }
    }
}
