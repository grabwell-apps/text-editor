import AppKit
import ScintillaKit
import EditorCore

/// Edit menu commands (M3). Commands that a macro can record go through `recorded`, which notes the command while
/// recording and keeps Scintilla from also recording the low-level edits the command makes.
extension MainWindowController {

    // MARK: Helpers

    var canEdit: Bool { current?.isReadOnly == false }
    var eol: String { [Int(SC_EOL_CRLF): "\r\n", Int(SC_EOL_CR): "\r"][editor.send(SCI_GETEOLMODE)] ?? "\n" }
    var editorHasFocus: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: editor) == true && NSApp.keyWindow === window }

    func lineText(_ l: Int) -> String { editor.textRange(editor.send(SCI_POSITIONFROMLINE, l)..<editor.send(SCI_GETLINEENDPOSITION, l)) }

    /// Lines touched by the main selection (a selection ending at a line start doesn't take that line); with no
    /// selection, the whole document or just the caret line.
    func lineSpan(wholeDocumentIfEmpty: Bool) -> ClosedRange<Int> {
        if editor.send(SCI_GETSELECTIONEMPTY) != 0 {
            if wholeDocumentIfEmpty { return 0...max(0, editor.lineCount - 1) }
            let l = editor.send(SCI_LINEFROMPOSITION, editor.currentPos); return l...l
        }
        let s = editor.send(SCI_GETSELECTIONSTART), e = editor.send(SCI_GETSELECTIONEND)
        let a = editor.send(SCI_LINEFROMPOSITION, s)
        var b = editor.send(SCI_LINEFROMPOSITION, e)
        if b > a && e == editor.send(SCI_POSITIONFROMLINE, b) { b -= 1 }
        return a...b
    }

    /// Replaces the lines in `span` with `transform(lines)` as one undo step; the result stays selected when there
    /// was a selection.
    func replaceLines(_ span: ClosedRange<Int>, _ transform: ([String]) -> [String]) {
        guard canEdit else { return }
        let lines = span.map(lineText)
        let new = transform(lines)
        guard new != lines else { return }
        var start = editor.send(SCI_POSITIONFROMLINE, span.lowerBound)
        var end = editor.send(SCI_GETLINEENDPOSITION, span.upperBound)
        let wholeDoc = span.lowerBound == 0 && span.upperBound >= editor.lineCount - 1
        if new.isEmpty && !wholeDoc {
            // Remove the lines completely, with one line ending.
            if span.upperBound < editor.lineCount - 1 { end = editor.send(SCI_POSITIONFROMLINE, span.upperBound + 1) }
            else { start = editor.send(SCI_GETLINEENDPOSITION, span.lowerBound - 1) }
        }
        let hadSelection = editor.send(SCI_GETSELECTIONEMPTY) == 0
        let caretLine = editor.send(SCI_LINEFROMPOSITION, editor.currentPos)
        let caretColumn = editor.currentPos - editor.send(SCI_POSITIONFROMLINE, caretLine)
        let bytes = Array(new.joined(separator: eol).utf8)
        editor.send(SCI_BEGINUNDOACTION)
        editor.replaceRange(start..<end, with: bytes)
        editor.send(SCI_ENDUNDOACTION)
        if hadSelection && !new.isEmpty { editor.send(SCI_SETSEL, start, start + bytes.count) }
        else if !hadSelection {
            // The caret stays on its line (as far along as the line now allows).
            let line = min(caretLine, editor.lineCount - 1)
            editor.send(SCI_GOTOPOS, min(editor.send(SCI_POSITIONFROMLINE, line) + caretColumn, editor.send(SCI_GETLINEENDPOSITION, line)))
        }
    }

    /// Applies `f` to the text of every selection (one undo step) and keeps the selections on the results.
    func transformSelections(_ f: (String) -> String) {
        guard canEdit else { return }
        let n = editor.send(SCI_GETSELECTIONS)
        var ranges = (0..<n).map { editor.send(SCI_GETSELECTIONNSTART, $0)..<editor.send(SCI_GETSELECTIONNEND, $0) }.filter { !$0.isEmpty }
        guard !ranges.isEmpty else { return }
        ranges.sort { $0.lowerBound < $1.lowerBound }
        let texts = ranges.map { Array(f(editor.textRange($0)).utf8) }
        editor.send(SCI_BEGINUNDOACTION)
        for (r, t) in zip(ranges, texts).reversed() { editor.replaceRange(r, with: t) }
        editor.send(SCI_ENDUNDOACTION)
        var delta = 0
        for (i, (r, t)) in zip(ranges, texts).enumerated() {
            let s = r.lowerBound + delta, e = s + t.count
            if i == 0 { editor.send(SCI_SETSELECTION, e, s) } else { editor.send(SCI_ADDSELECTION, e, s) }
            delta += t.count - r.count
        }
    }

    /// Runs a menu command; while a macro is being recorded, records it (and pauses Scintilla's own recording).
    func recorded(_ sender: Any?, function: String = #function, _ body: () -> Void) {
        macros.run(command: function, tag: (sender as? NSMenuItem)?.tag ?? 0, body)
    }

    /// Edit commands that belong to the editor when it has focus, and to whatever control has focus otherwise.
    private func editorOrForward(_ fallback: Selector, _ sender: Any?, _ body: () -> Void) {
        if editorHasFocus { body() } else { NSApp.sendAction(fallback, to: nil, from: sender) }
    }

    // MARK: Basic commands

    @objc func undoAction(_ s: Any?) { editorOrForward(Selector(("undo:")), s) { recorded(s) { editor.send(SCI_UNDO) } } }
    @objc func redoAction(_ s: Any?) { editorOrForward(Selector(("redo:")), s) { recorded(s) { editor.send(SCI_REDO) } } }
    @objc func cutAction(_ s: Any?) {
        editorOrForward(#selector(NSText.cut(_:)), s) { recorded(s) {
            guard canEdit else { return }
            editor.send(settings.copyCutLineWithoutSelection ? SCI_CUTALLOWLINE : SCI_CUT)
        } }
    }
    @objc func copyAction(_ s: Any?) {
        editorOrForward(#selector(NSText.copy(_:)), s) { recorded(s) { editor.send(settings.copyCutLineWithoutSelection ? SCI_COPYALLOWLINE : SCI_COPY) } }
    }
    @objc func pasteAction(_ s: Any?) { editorOrForward(#selector(NSText.paste(_:)), s) { recorded(s) { if canEdit { editor.send(SCI_PASTE) } } } }
    @objc func deleteAction(_ s: Any?) { editorOrForward(#selector(NSText.delete(_:)), s) { recorded(s) { if canEdit { editor.send(SCI_CLEAR) } } } }
    @objc func selectAllAction(_ s: Any?) { editorOrForward(#selector(NSText.selectAll(_:)), s) { recorded(s) { editor.send(SCI_SELECTALL) } } }

    /// Begin/End Select: the first use marks a point, the second selects from it to the caret (stream or column).
    @objc func beginEndSelect(_ s: Any?) { beginEnd(column: false) }
    @objc func beginEndSelectColumn(_ s: Any?) { beginEnd(column: true) }
    private func beginEnd(column: Bool) {
        let pos = editor.currentPos
        guard let mark = beginSelectMark else { beginSelectMark = (pos, column); return }
        guard mark.column == column else { return }
        beginSelectMark = nil
        if column {
            editor.send(SCI_SETSELECTIONMODE, Int(SC_SEL_RECTANGLE))
            editor.send(SCI_SETRECTANGULARSELECTIONANCHOR, mark.position)
            editor.send(SCI_SETRECTANGULARSELECTIONCARET, pos)
        } else {
            editor.send(SCI_SETSEL, mark.position, pos)
        }
    }

    // MARK: Insert, copy paths

    /// Date and time in the Mac's short / long formats (time first unless the order is reversed), or the custom format.
    @objc func insertDateTime(_ s: NSMenuItem) {
        let tag = s.tag
        recorded(s) {
            guard canEdit else { return }
            let now = Date()
            let text: String
            if tag == 2 {
                let f = DateFormatter(); f.dateFormat = Self.macDateFormat(settings.dateCustomFormat); text = f.string(from: now)
            } else {
                let d = DateFormatter(); d.dateStyle = tag == 0 ? .short : .full; d.timeStyle = .none
                let t = DateFormatter(); t.dateStyle = .none; t.timeStyle = .short
                text = settings.dateReverseOrder ? d.string(from: now) + " " + t.string(from: now) : t.string(from: now) + " " + d.string(from: now)
            }
            editor.send(SCI_REPLACESEL, 0, string: text)
        }
    }

    /// The original's custom-format letters (Windows style) as a Unicode date pattern.
    static func macDateFormat(_ f: String) -> String {
        var out = "", i = f.startIndex
        while i < f.endIndex {
            let c = f[i]
            var run = 1
            var j = f.index(after: i)
            while j < f.endIndex && f[j] == c { run += 1; j = f.index(after: j) }
            switch c {
            case "d" where run >= 3: out += run == 3 ? "EEE" : "EEEE"
            case "t": out += "a"
            case "g": out += "G"
            case "'": out += String(repeating: "'", count: run)
            default: out += String(repeating: c, count: run)
            }
            i = j
        }
        return out
    }

    @objc func copyAllFileNames(_ s: Any?) { copyString(allDocuments.map(\.displayName).joined(separator: "\n")) }
    @objc func copyAllFilePaths(_ s: Any?) { copyString(allDocuments.map { $0.url?.path ?? $0.untitledName }.joined(separator: "\n")) }

    // MARK: Indent and case

    @objc func increaseIndent(_ s: Any?) { recorded(s) { indentLines(by: 1) } }
    @objc func decreaseIndent(_ s: Any?) { recorded(s) { indentLines(by: -1) } }
    private func indentLines(by levels: Int) {
        guard canEdit else { return }
        let size = editor.send(SCI_GETINDENT) > 0 ? editor.send(SCI_GETINDENT) : editor.send(SCI_GETTABWIDTH)
        editor.send(SCI_BEGINUNDOACTION)
        for l in lineSpan(wholeDocumentIfEmpty: false) {
            let cur = editor.send(SCI_GETLINEINDENTATION, l)
            let target = levels > 0 ? cur + size : max(0, ((cur - 1) / size) * size)
            editor.send(SCI_SETLINEINDENTATION, l, cur == 0 && levels < 0 ? 0 : target)
        }
        editor.send(SCI_ENDUNDOACTION)
    }

    /// Tag = CaseConversion raw value.
    @objc func convertCase(_ s: NSMenuItem) {
        guard let c = CaseConversion(rawValue: s.tag) else { return }
        recorded(s) { transformSelections { c.apply($0) } }
    }

    // MARK: Line operations

    @objc func duplicateLine(_ s: Any?) { recorded(s) { if canEdit { editor.send(SCI_LINEDUPLICATE) } } }
    @objc func removeDuplicateLines(_ s: Any?) {
        recorded(s) {
            replaceLines(lineSpan(wholeDocumentIfEmpty: true)) { LineOps.removeDuplicates($0) }
            editor.send(SCI_MARKERDELETEALL, Marker.bookmark)   // as the original: bookmarks are cleared
        }
    }
    @objc func removeConsecutiveDuplicateLines(_ s: Any?) { recorded(s) { replaceLines(lineSpan(wholeDocumentIfEmpty: true)) { LineOps.removeConsecutiveDuplicates($0) } } }
    @objc func removeEmptyLines(_ s: Any?) { recorded(s) { replaceLines(lineSpan(wholeDocumentIfEmpty: true)) { LineOps.removeEmpty($0, blankToo: false) } } }
    @objc func removeBlankLines(_ s: Any?) { recorded(s) { replaceLines(lineSpan(wholeDocumentIfEmpty: true)) { LineOps.removeEmpty($0, blankToo: true) } } }
    @objc func reverseLines(_ s: Any?) { recorded(s) { replaceLines(lineSpan(wholeDocumentIfEmpty: true)) { $0.reversed() } } }
    @objc func randomizeLines(_ s: Any?) { recorded(s) { replaceLines(lineSpan(wholeDocumentIfEmpty: true)) { $0.shuffled() } } }
    @objc func moveLineUp(_ s: Any?) { recorded(s) { if canEdit { editor.send(SCI_MOVESELECTEDLINESUP) } } }
    @objc func moveLineDown(_ s: Any?) { recorded(s) { if canEdit { editor.send(SCI_MOVESELECTEDLINESDOWN) } } }

    /// Split Lines: at the last vertical edge column, or at the window width when no edge is set.
    @objc func splitLines(_ s: Any?) {
        recorded(s) {
            guard canEdit, editor.send(SCI_GETSELECTIONS) == 1 else { return }
            let span = lineSpan(wholeDocumentIfEmpty: false)
            editor.send(SCI_SETTARGETRANGE, editor.send(SCI_POSITIONFROMLINE, span.lowerBound), editor.send(SCI_GETLINEENDPOSITION, span.upperBound))
            let width = settings.edgeColumns.last.map { $0 * editor.send(SCI_TEXTWIDTH, Int(STYLE_DEFAULT), string: " ") } ?? 0
            editor.send(SCI_BEGINUNDOACTION)
            editor.send(SCI_LINESSPLIT, width)
            editor.send(SCI_ENDUNDOACTION)
        }
    }

    /// Join Lines: needs a selection over two or more lines.
    @objc func joinLines(_ s: Any?) {
        recorded(s) {
            let span = lineSpan(wholeDocumentIfEmpty: false)
            guard canEdit, span.count > 1, editor.send(SCI_GETSELECTIONEMPTY) == 0 else { return }
            editor.send(SCI_SETTARGETRANGE, editor.send(SCI_POSITIONFROMLINE, span.lowerBound), editor.send(SCI_GETLINEENDPOSITION, span.upperBound))
            editor.send(SCI_BEGINUNDOACTION)
            editor.send(SCI_LINESJOIN)
            editor.send(SCI_ENDUNDOACTION)
        }
    }

    @objc func insertLineAbove(_ s: Any?) {
        recorded(s) {
            guard canEdit else { return }
            let pos = editor.send(SCI_POSITIONFROMLINE, editor.send(SCI_LINEFROMPOSITION, editor.currentPos))
            editor.send(SCI_INSERTTEXT, pos, string: eol)
            editor.send(SCI_GOTOPOS, pos)
        }
    }
    @objc func insertLineBelow(_ s: Any?) {
        recorded(s) {
            guard canEdit else { return }
            let pos = editor.send(SCI_GETLINEENDPOSITION, editor.send(SCI_LINEFROMPOSITION, editor.currentPos))
            editor.send(SCI_INSERTTEXT, pos, string: eol)
            editor.send(SCI_GOTOPOS, pos + eol.utf8.count)
        }
    }

    /// Tag = sort kind × 2 + 1 for descending. A column selection sorts whole lines by the text inside the column.
    @objc func sortLines(_ s: NSMenuItem) {
        guard let kind = LineSort(rawValue: s.tag / 2) else { return }
        let ascending = s.tag % 2 == 0
        recorded(s) {
            let mode = editor.send(SCI_GETSELECTIONMODE)
            if (mode == Int(SC_SEL_RECTANGLE) || mode == Int(SC_SEL_THIN)) && editor.send(SCI_GETSELECTIONS) > 1 {
                var keys: [Int: String] = [:]
                for i in 0..<editor.send(SCI_GETSELECTIONS) {
                    let a = editor.send(SCI_GETSELECTIONNSTART, i), b = editor.send(SCI_GETSELECTIONNEND, i)
                    let line = editor.send(SCI_LINEFROMPOSITION, a)
                    keys[line] = a == b ? editor.textRange(a..<editor.send(SCI_GETLINEENDPOSITION, line)) : editor.textRange(a..<b)
                }
                let first = keys.keys.min()!, last = keys.keys.max()!
                editor.send(SCI_SETSEL, editor.send(SCI_POSITIONFROMLINE, first), editor.send(SCI_GETLINEENDPOSITION, last))
                replaceLines(first...last) { lines in kind.sort(lines, keys: (first...last).map { keys[$0] ?? "" }, ascending: ascending) }
            } else {
                replaceLines(lineSpan(wholeDocumentIfEmpty: true)) { kind.sort($0, ascending: ascending) }
            }
        }
    }

    // MARK: Comment / Uncomment

    private var comments: Language.Comments? {
        guard let c = current?.language.comments, !(c.line.isEmpty && (c.start.isEmpty || c.end.isEmpty)) else { return nil }
        return c
    }

    private func commentLines(_ mode: Comments.Mode) {
        guard canEdit, let c = comments else { Feedback.beep(); return }
        let span = lineSpan(wholeDocumentIfEmpty: false)
        let hadSel = editor.send(SCI_GETSELECTIONEMPTY) == 0
        let caretLine = editor.send(SCI_LINEFROMPOSITION, editor.currentPos), caretCol = editor.currentPos - editor.send(SCI_POSITIONFROMLINE, caretLine)
        let before = editor.send(SCI_LINELENGTH, caretLine)
        replaceLines(span) { Comments.apply(mode, lines: $0, line: c.line, blockStart: c.start, blockEnd: c.end) }
        if !hadSel {   // keep the caret on the same text
            let delta = editor.send(SCI_LINELENGTH, caretLine) - before
            editor.send(SCI_GOTOPOS, max(editor.send(SCI_POSITIONFROMLINE, caretLine), editor.send(SCI_POSITIONFROMLINE, caretLine) + caretCol + delta))
        }
    }

    @objc func toggleLineComment(_ s: Any?) { recorded(s) { commentLines(.toggle) } }
    @objc func lineComment(_ s: Any?) { recorded(s) { commentLines(.comment) } }
    @objc func lineUncomment(_ s: Any?) { recorded(s) { commentLines(.uncomment) } }

    /// Block Comment: wraps the selection (or the caret line's text) in the block markers; languages without block
    /// markers get line comments instead.
    @objc func blockComment(_ s: Any?) {
        recorded(s) {
            guard canEdit, let c = comments else { Feedback.beep(); return }
            if c.start.isEmpty || c.end.isEmpty { commentLines(.comment); return }
            var r = editor.selectionRange
            if r.isEmpty {
                let l = editor.send(SCI_LINEFROMPOSITION, editor.currentPos)
                r = editor.send(SCI_GETLINEINDENTPOSITION, l)..<editor.send(SCI_GETLINEENDPOSITION, l)
            }
            let text = c.start + " " + editor.textRange(r) + " " + c.end
            editor.send(SCI_BEGINUNDOACTION)
            editor.replaceRange(r, with: Array(text.utf8))
            editor.send(SCI_ENDUNDOACTION)
            editor.send(SCI_SETSEL, r.lowerBound, r.lowerBound + text.utf8.count)
        }
    }

    /// Block Uncomment: removes the markers around the selection, or the nearest pair around the caret.
    @objc func blockUncomment(_ s: Any?) {
        guard canEdit, let c = comments, !c.start.isEmpty, !c.end.isEmpty else { Feedback.beep(); return }
        var r = editor.selectionRange
        if r.isEmpty {
            let text = editor.text, pos = editor.currentPos
            let utf8 = Array(text.utf8), st = Array(c.start.utf8), en = Array(c.end.utf8)
            func find(_ needle: [UInt8], from: Int, backward: Bool) -> Int? {
                var i = backward ? min(from, utf8.count - needle.count) : from
                while i >= 0 && i + needle.count <= utf8.count {
                    if Array(utf8[i..<i + needle.count]) == needle { return i }
                    i += backward ? -1 : 1
                }
                return nil
            }
            guard let a = find(st, from: pos, backward: true), let b = find(en, from: max(pos - en.count + 1, a + st.count), backward: false) else { return }
            r = a..<(b + en.count)
        }
        guard let out = Comments.removeBlock(editor.textRange(r), start: c.start, end: c.end) else { return }
        editor.send(SCI_BEGINUNDOACTION)
        editor.replaceRange(r, with: Array(out.utf8))
        editor.send(SCI_ENDUNDOACTION)
        editor.send(SCI_SETSEL, r.lowerBound, r.lowerBound + out.utf8.count)
    }

    // MARK: Blank operations

    /// Whole document by default; the selected lines with one stream selection; the main selection's lines with
    /// several; nothing with a column selection.
    private var blankScope: ClosedRange<Int>? {
        let mode = editor.send(SCI_GETSELECTIONMODE)
        if mode == Int(SC_SEL_RECTANGLE) || mode == Int(SC_SEL_THIN) { return nil }
        return lineSpan(wholeDocumentIfEmpty: true)
    }

    private func blank(_ f: @escaping ([String]) -> [String]) { if let s = blankScope { replaceLines(s, f) } }
    private var tabWidth: Int { max(1, editor.send(SCI_GETTABWIDTH)) }

    @objc func trimTrailingSpace(_ s: Any?) { recorded(s) { blank { $0.map(LineOps.trimTrailing) } } }
    @objc func trimLeadingSpace(_ s: Any?) { recorded(s) { blank { $0.map(LineOps.trimLeading) } } }
    @objc func trimBothSpace(_ s: Any?) { recorded(s) { blank { $0.map { LineOps.trimLeading(LineOps.trimTrailing($0)) } } } }
    @objc func eolToSpace(_ s: Any?) { recorded(s) { blank { [$0.joined(separator: " ")] } } }
    @objc func trimBothAndEOLToSpace(_ s: Any?) { recorded(s) { blank { [$0.map { LineOps.trimLeading(LineOps.trimTrailing($0)) }.joined(separator: " ")] } } }
    @objc func tabToSpace(_ s: Any?) { let w = tabWidth; recorded(s) { blank { $0.map { LineOps.tabsToSpaces($0, tabWidth: w) } } } }
    @objc func spaceToTabAll(_ s: Any?) { let w = tabWidth; recorded(s) { blank { $0.map { LineOps.spacesToTabs($0, tabWidth: w, leadingOnly: false) } } } }
    @objc func spaceToTabLeading(_ s: Any?) { let w = tabWidth; recorded(s) { blank { $0.map { LineOps.spacesToTabs($0, tabWidth: w, leadingOnly: true) } } } }

    // MARK: Paste Special

    static let binaryType = NSPasteboard.PasteboardType("app.grabwell.text-editor.binary")

    private func insertRaw(_ s: String?) {
        guard canEdit, let s else { return }
        editor.send(SCI_REPLACESEL, 0, string: s)
    }
    @objc func pasteHTML(_ s: Any?) {
        let pb = NSPasteboard.general
        insertRaw(pb.string(forType: .html) ?? pb.data(forType: .html).map { String(decoding: $0, as: UTF8.self) })
    }
    @objc func pasteRTF(_ s: Any?) { insertRaw(NSPasteboard.general.data(forType: .rtf).map { String(decoding: $0, as: UTF8.self) }) }

    /// Binary copy keeps NUL and other control bytes.
    @objc func copyBinary(_ s: Any?) {
        let r = editor.selectionRange
        guard !r.isEmpty else { return }
        let data = editor.withBytes { Data(UnsafeRawBufferPointer(rebasing: $0[r])) }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(data, forType: Self.binaryType)
        pb.setString(String(decoding: data, as: UTF8.self), forType: .string)
    }
    @objc func cutBinary(_ s: Any?) {
        guard canEdit, !editor.selectionRange.isEmpty else { return }
        copyBinary(s)
        editor.send(SCI_REPLACESEL, 0, string: "")
    }
    @objc func pasteBinary(_ s: Any?) {
        guard canEdit, let data = NSPasteboard.general.data(forType: Self.binaryType) ?? NSPasteboard.general.string(forType: .string).map({ Data($0.utf8) }) else { return }
        editor.send(SCI_BEGINUNDOACTION)
        editor.send(SCI_REPLACESEL, 0, string: "")
        data.withUnsafeBytes { if let b = $0.baseAddress { _ = editor.send(SCI_ADDTEXT, $0.count, Int(bitPattern: b)) } }
        editor.send(SCI_ENDUNDOACTION)
    }

    // MARK: On Selection

    private var selectionOrWordText: String? {
        guard editor.send(SCI_GETSELECTIONS) == 1 else { return nil }
        let r = editor.selectionRange
        if !r.isEmpty { return editor.textRange(r) }
        return editor.wordAtCaret().map { editor.textRange($0) }
    }

    /// The selected text as a path: absolute, ~, or relative to the document's folder.
    private var selectedPath: URL? {
        guard let t = selectionOrWordText?.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'"))), !t.isEmpty else { return nil }
        let expanded = (t as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded) }
        let base = current?.url?.deletingLastPathComponent() ?? FileManager.default.homeDirectoryForCurrentUser
        return base.appendingPathComponent(expanded).standardizedFileURL
    }

    @objc func openSelectedFile(_ s: Any?) {
        guard let u = selectedPath else { Feedback.beep(); return }
        guard FileManager.default.fileExists(atPath: u.path) else { alert(L("The path you're trying to open doesn't exist."), info: u.path); return }
        open(u)
    }
    @objc func revealSelectedPath(_ s: Any?) {
        guard let u = selectedPath else { Feedback.beep(); return }
        guard FileManager.default.fileExists(atPath: u.path) else { alert(L("The path you're trying to open doesn't exist."), info: u.path); return }
        SystemOpen.reveal([u])
    }

    /// Redact: █ for each character (● when Shift is held while choosing); "#" / "." in non-Unicode documents.
    @objc func redactSelection(_ s: Any?) {
        let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
        let unicode: Bool = { switch current?.encoding.kind { case .ansi?, .charset?: return false; default: return true } }()
        let mask: Character = unicode ? (shift ? "●" : "█") : (shift ? "." : "#")
        recorded(s) { transformSelections { LineOps.redact($0, mask: mask) } }
    }

    @objc func searchOnInternet(_ s: Any?) {
        guard let t = selectionOrWordText, !t.isEmpty, let url = settings.searchURL(for: t) else { return }
        SystemOpen.open(url)
    }

    /// Until the Settings window (M6), a small sheet chooses the engine.
    @objc func changeSearchEngine(_ s: Any?) {
        guard let w = window else { return }
        let a = NSAlert()
        a.messageText = L("Search Engine")
        a.informativeText = L("Used by Search on Internet. A custom URL uses $(CURRENT_WORD) where the search text goes.")
        let pop = NSPopUpButton(frame: NSRect(x: 0, y: 30, width: 320, height: 26), pullsDown: false)
        pop.addItems(withTitles: ["DuckDuckGo", "Google", "Yahoo!", L("Stack Overflow"), L("Custom URL")])
        pop.selectItem(at: settings.searchEngine)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = L("https://www.google.com/search?q=$(CURRENT_WORD)")
        field.stringValue = settings.searchEngineURL
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 58)); box.addSubview(pop); box.addSubview(field)
        a.accessoryView = box
        a.addButton(withTitle: L("OK")); a.addButton(withTitle: L("Cancel"))
        a.beginSheetModal(for: w) { [weak self] r in
            guard r == .alertFirstButtonReturn, let self else { return }
            self.settings.searchEngine = pop.indexOfSelectedItem
            self.settings.searchEngineURL = field.stringValue
        }
    }

    // MARK: Multi-select

    /// Tag: 0 ignore case & whole word (neither), 1 match case only, 2 whole word only, 3 match case & whole word.
    private func multiFlags(_ tag: Int) -> Int { (tag == 1 || tag == 3 ? Int(SCFIND_MATCHCASE) : 0) | (tag >= 2 ? Int(SCFIND_WHOLEWORD) : 0) }

    /// The ignore-case and match-case-only variants aren't recordable in the original; the whole-word ones are.
    @objc func multiSelectAll(_ s: NSMenuItem) {
        let f = multiFlags(s.tag)
        let body = { [self] in
            lastMultiFlags = f
            editor.send(SCI_SETSEARCHFLAGS, f)
            editor.send(SCI_TARGETWHOLEDOCUMENT)
            editor.send(SCI_MULTIPLESELECTADDEACH)
        }
        if s.tag < 2 { body() } else { recorded(s, body) }
    }
    @objc func multiSelectNext(_ s: NSMenuItem) {
        let f = multiFlags(s.tag)
        recorded(s) {
            lastMultiFlags = f
            editor.send(SCI_SETSEARCHFLAGS, f)
            editor.send(SCI_TARGETWHOLEDOCUMENT)
            editor.send(SCI_MULTIPLESELECTADDNEXT)
            editor.send(SCI_SCROLLRANGE, editor.send(SCI_GETSELECTIONNANCHOR, editor.send(SCI_GETMAINSELECTION)), editor.currentPos)
        }
    }
    @objc func undoLatestMultiSelect(_ s: Any?) {
        recorded(s) { if editor.send(SCI_GETSELECTIONS) > 1 { editor.send(SCI_DROPSELECTIONN, editor.send(SCI_GETMAINSELECTION)) } }
    }
    /// Drops the latest sub-selection and selects the next match after it instead.
    @objc func skipMultiSelect(_ s: Any?) {
        recorded(s) {
            let main = editor.send(SCI_GETMAINSELECTION)
            let a = editor.send(SCI_GETSELECTIONNSTART, main), b = editor.send(SCI_GETSELECTIONNEND, main)
            guard a < b else { return }
            let needle = editor.textRange(a..<b)
            editor.send(SCI_SETSEARCHFLAGS, lastMultiFlags)
            func search(_ from: Int, _ to: Int) -> Int {
                editor.send(SCI_SETTARGETRANGE, from, to)
                return editor.send(SCI_SEARCHINTARGET, needle.utf8.count, string: needle)
            }
            var found = search(b, editor.send(SCI_GETLENGTH))
            if found < 0 { found = search(0, a) }
            guard found >= 0 else { return }
            let end = editor.send(SCI_GETTARGETEND)
            if editor.send(SCI_GETSELECTIONS) > 1 {
                editor.send(SCI_DROPSELECTIONN, main)
                editor.send(SCI_ADDSELECTION, end, found)
            } else {
                editor.send(SCI_SETSEL, found, end)
            }
            editor.send(SCI_SCROLLRANGE, found, end)
        }
    }

    // MARK: Column mode, read-only, text direction

    @objc func columnModeTip(_ s: Any?) {
        let a = NSAlert()
        a.messageText = L("Column Mode Tip")
        a.informativeText = """
            There are 3 ways to switch to column-select mode:

            1. (Keyboard and Mouse) Hold Option while left-click dragging.
            2. (Keyboard only) Hold Option+Shift while using the arrow keys.
            3. (Keyboard or Mouse) Put the caret at the desired start of column-select position, then choose \
            Edit › Begin/End Select in Column Mode; move the caret to the desired end position and choose it again.
            """
        a.runModal()
    }

    @objc func columnEditor(_ s: Any?) { ColumnEditorWindow.shared.show(for: self) }

    @objc func readOnlyAll(_ s: Any?) { setLock(true) }
    @objc func clearReadOnlyAll(_ s: Any?) { setLock(false) }
    private func setLock(_ on: Bool) {
        for d in allDocuments {
            d.lockedInApp = on
            withView(d) { $0.send(SCI_SETREADONLY, d.isReadOnly ? 1 : 0) }
        }
        refreshChrome(); sessionDirty = true
    }

    /// The file's Finder "Locked" flag (the Mac counterpart of the Windows read-only attribute).
    @objc func toggleFileLocked(_ s: Any?) {
        guard let doc = target(s)?.doc ?? current, var url = doc.url else { return }
        url.removeAllCachedResourceValues()   // URL keeps values it has read; the flag may have changed since
        let locked = (try? url.resourceValues(forKeys: [.isUserImmutableKey]))?.isUserImmutable == true
        var rv = URLResourceValues(); rv.isUserImmutable = !locked
        do { try url.setResourceValues(rv) } catch { alert(L("Cannot change the Locked flag of \"\(url.path)\".\n\(error.localizedDescription)")); return }
        doc.fileReadOnly = !locked || !FileManager.default.isWritableFile(atPath: url.path)
        withView(doc) { $0.send(SCI_SETREADONLY, doc.isReadOnly ? 1 : 0) }
        refreshChrome()
    }

    /// Per document (remembered in the session); every view showing it follows.
    @objc func textRTL(_ s: Any?) { recorded(s) { setDirection(rtl: true) } }
    @objc func textLTR(_ s: Any?) { recorded(s) { setDirection(rtl: false) } }
    private func setDirection(rtl: Bool) {
        guard let d = current else { return }
        d.rightToLeft = rtl
        for v in views(showing: d) { v.send(SCI_SETBIDIRECTIONAL, rtl ? Int(SC_BIDIRECTIONAL_R2L) : Int(SC_BIDIRECTIONAL_DISABLED)); v.needsDisplay = true }
        sessionDirty = true
    }
    @objc func toggleOvertype(_ s: Any?) { statusToggleOvertype() }

    // MARK: Validation

    func validateEditItem(_ item: NSMenuItem) -> Bool? {
        let hasSel = editor.send(SCI_GETSELECTIONEMPTY) == 0
        switch item.action {
        case #selector(undoAction(_:)): return editorHasFocus ? editor.send(SCI_CANUNDO) != 0 && canEdit : true
        case #selector(redoAction(_:)): return editorHasFocus ? editor.send(SCI_CANREDO) != 0 && canEdit : true
        case #selector(cutAction(_:)), #selector(deleteAction(_:)): return editorHasFocus ? canEdit && (hasSel || settings.copyCutLineWithoutSelection) : true
        case #selector(pasteAction(_:)): return editorHasFocus ? canEdit && editor.send(SCI_CANPASTE) != 0 : true
        case #selector(copyAction(_:)), #selector(selectAllAction(_:)): return true
        case #selector(beginEndSelect(_:)):
            item.state = beginSelectMark?.column == false ? .on : .off
            return beginSelectMark == nil || beginSelectMark?.column == false
        case #selector(beginEndSelectColumn(_:)):
            item.state = beginSelectMark?.column == true ? .on : .off
            return beginSelectMark == nil || beginSelectMark?.column == true
        case #selector(convertCase(_:)), #selector(redactSelection(_:)), #selector(cutBinary(_:)):
            return canEdit && hasSel
        case #selector(copyBinary(_:)): return hasSel
        case #selector(joinLines(_:)): return canEdit && hasSel && lineSpan(wholeDocumentIfEmpty: false).count > 1
        case #selector(insertDateTime(_:)), #selector(increaseIndent(_:)), #selector(decreaseIndent(_:)), #selector(duplicateLine(_:)),
             #selector(removeDuplicateLines(_:)), #selector(removeConsecutiveDuplicateLines(_:)), #selector(splitLines(_:)),
             #selector(moveLineUp(_:)), #selector(moveLineDown(_:)), #selector(removeEmptyLines(_:)), #selector(removeBlankLines(_:)),
             #selector(insertLineAbove(_:)), #selector(insertLineBelow(_:)), #selector(reverseLines(_:)), #selector(randomizeLines(_:)),
             #selector(sortLines(_:)), #selector(trimTrailingSpace(_:)), #selector(trimLeadingSpace(_:)), #selector(trimBothSpace(_:)),
             #selector(eolToSpace(_:)), #selector(trimBothAndEOLToSpace(_:)), #selector(tabToSpace(_:)), #selector(spaceToTabAll(_:)),
             #selector(spaceToTabLeading(_:)), #selector(pasteHTML(_:)), #selector(pasteRTF(_:)), #selector(pasteBinary(_:)),
             #selector(columnEditor(_:)):
            return canEdit
        case #selector(toggleLineComment(_:)), #selector(lineComment(_:)), #selector(lineUncomment(_:)), #selector(blockComment(_:)):
            return canEdit && comments != nil
        case #selector(blockUncomment(_:)):
            return canEdit && comments.map { !$0.start.isEmpty && !$0.end.isEmpty } == true
        case #selector(toggleFileLocked(_:)):
            guard let url = current?.url else { item.state = .off; return false }
            item.state = (try? url.resourceValues(forKeys: [.isUserImmutableKey]))?.isUserImmutable == true ? .on : .off
            return true
        case #selector(textRTL(_:)): item.state = editor.send(SCI_GETBIDIRECTIONAL) == Int(SC_BIDIRECTIONAL_R2L) ? .on : .off; return true
        case #selector(textLTR(_:)): item.state = editor.send(SCI_GETBIDIRECTIONAL) != Int(SC_BIDIRECTIONAL_R2L) ? .on : .off; return true
        case #selector(toggleOvertype(_:)): item.state = editor.isOvertype ? .on : .off; return true
        case #selector(undoLatestMultiSelect(_:)): return editor.send(SCI_GETSELECTIONS) > 1
        default: return nil
        }
    }
}
