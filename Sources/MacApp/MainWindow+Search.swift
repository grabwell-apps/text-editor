import AppKit
import ScintillaKit
import EditorCore

/// Search menu commands, the Find window and results panel hooks, bookmarks, style tokens, smart highlighting.
extension MainWindowController {

    // MARK: Find window and results panel

    func showFindPanel(tab: FindPanel.Tab, focusRegex: Bool = false) {
        if findPanel == nil { findPanel = FindPanel(main: self) }
        search.hasSearched = true
        findPanel!.invoke(tab)
        if focusRegex, let p = findPanel, let w = window {
            p.setFrameOrigin(NSPoint(x: w.frame.midX - p.frame.width / 2, y: w.frame.midY - p.frame.height / 2))
            p.makeFirstResponder(p.modeRegex)
        }
    }

    func showResults(_ block: ResultBlock) {
        resultsPanel.add(block)
        setResultsVisible(true)
    }

    /// The Search results panel lives in the dock system (bottom edge by default).
    func setResultsVisible(_ on: Bool) {
        if on { dock.show(PanelID.results) } else { dock.hide(PanelID.results) }
    }

    var resultsHaveFocus: Bool {
        (window?.firstResponder as? NSView)?.isDescendant(of: resultsPanel) == true
    }

    func document(for source: ResultSource) -> EditorDocument? {
        switch source {
        case .path(let p): return allDocuments.first { $0.url?.standardizedFileURL.path == URL(fileURLWithPath: p).standardizedFileURL.path }
        case .document(let id): return allDocuments.first { ObjectIdentifier($0) == id }
        }
    }

    @discardableResult
    func openSource(_ s: ResultSource) -> EditorDocument? {
        if let d = document(for: s) { reveal(d); return d }
        if case .path(let p) = s { return open(URL(fileURLWithPath: p)) }
        return nil
    }

    /// Opens a results line in the editor and selects the match (located by line and column, so earlier edits on
    /// other lines don't shift it).
    func openResult(_ source: ResultSource, hit: SearchHit, match: Int) {
        guard openSource(source) != nil, hit.matches.indices.contains(match) else { Feedback.beep(); return }
        let m = hit.matches[match]
        let len = editor.send(SCI_GETLENGTH)
        let start = min(editor.send(SCI_POSITIONFROMLINE, hit.line) + (m.lowerBound - hit.lineStart), len)
        editor.reveal(start..<min(start + m.count, len))
        editor.takeFocus()
    }

    // MARK: Search menu actions

    @objc func findAction(_ s: Any?) { showFindPanel(tab: .find) }
    @objc func replaceAction(_ s: Any?) { showFindPanel(tab: .replace) }
    @objc func findInFilesAction(_ s: Any?) { showFindPanel(tab: .findInFiles) }
    @objc func markAction(_ s: Any?) { showFindPanel(tab: .mark) }
    @objc func findNextAction(_ s: Any?) { recorded(s) { search.findNext(backward: false); findPanel?.reloadFromState() } }
    @objc func findPreviousAction(_ s: Any?) { recorded(s) { search.findNext(backward: true); findPanel?.reloadFromState() } }
    @objc func selectAndFindNext(_ s: Any?) { recorded(s) { search.selectAndFind(backward: false); findPanel?.reloadFromState() } }
    @objc func selectAndFindPrevious(_ s: Any?) { recorded(s) { search.selectAndFind(backward: true); findPanel?.reloadFromState() } }
    @objc func volatileFindNext(_ s: Any?) { recorded(s) { search.volatileFind(backward: false) } }
    @objc func volatileFindPrevious(_ s: Any?) { recorded(s) { search.volatileFind(backward: true) } }
    @objc func useSelectionForFind(_ s: Any?) { search.useSelectionForFind() }
    @objc func incrementalSearchAction(_ s: Any?) { incrementalBar.invoke() }

    @objc func searchResultsWindow(_ s: Any?) {
        if resultsHaveFocus { editor.takeFocus(); return }
        setResultsVisible(true)
        resultsPanel.select(0)
        resultsPanel.view.takeFocus()
    }
    @objc func nextSearchResult(_ s: Any?) { setResultsVisible(true); resultsPanel.select(0); resultsPanel.step(1) }
    @objc func previousSearchResult(_ s: Any?) { setResultsVisible(true); resultsPanel.select(0); resultsPanel.step(-1) }

    @objc func goToAction(_ s: Any?) { GoToWindow.shared.show(for: self) }
    @objc func findCharactersInRange(_ s: Any?) { CharRangeWindow.shared.show(for: self) }

    @objc func goToMatchingBrace(_ s: Any?) {
        guard let (a, b) = braceAtCaret() else { return }
        _ = a
        editor.send(SCI_GOTOPOS, b)
        editor.send(SCI_ENSUREVISIBLE, editor.send(SCI_LINEFROMPOSITION, b))
    }

    @objc func selectInBetween(_ s: Any?) {
        guard let (a, b) = braceAtCaret() else { return }
        let lo = min(a, b), hi = max(a, b) + 1
        editor.send(SCI_SETSEL, lo, hi)
    }

    /// The brace next to the caret (after it first, then before it) and its match.
    private func braceAtCaret() -> (Int, Int)? {
        let pos = editor.currentPos
        for p in [pos, pos - 1] where p >= 0 && p < editor.send(SCI_GETLENGTH) {
            let c = editor.send(SCI_GETCHARAT, p)
            guard "()[]{}".utf8.contains(UInt8(truncatingIfNeeded: c)) else { continue }
            let m = editor.send(SCI_BRACEMATCH, p, 0)
            if m >= 0 { return (p, m) }
        }
        return nil
    }

    // MARK: Change History

    @objc func nextChange(_ s: Any?) { jumpChange(down: true) }
    @objc func previousChange(_ s: Any?) { jumpChange(down: false) }

    private func hasChange(_ line: Int) -> Bool { editor.send(SCI_MARKERGET, line) & Marker.historyMask != 0 }

    /// Next/previous block of lines with Change History marks, wrapping. (Scintilla's MARKERNEXT doesn't see these
    /// marks, so lines are scanned.)
    private func jumpChange(down: Bool) {
        let count = editor.lineCount
        guard count > 0 else { return }
        var line = editor.send(SCI_LINEFROMPOSITION, editor.currentPos)
        while line >= 0 && line < count && hasChange(line) { line += down ? 1 : -1 }   // skip the current block
        var target: Int?
        for step in 0..<count {
            let l = ((down ? line + step : line - step) % count + count) % count
            if hasChange(l) { target = l; break }
        }
        guard var t = target else { return }
        if !down { while t > 0 && hasChange(t - 1) { t -= 1 } }
        editor.send(SCI_ENSUREVISIBLE, t)
        editor.send(SCI_GOTOLINE, t)
    }

    /// Clears the change marks as if the file were just opened; this also empties the undo history (as the original).
    @objc func clearChangeHistory(_ s: Any?) {
        let caret = editor.currentPos, anchor = editor.anchor
        editor.send(SCI_SETCHANGEHISTORY, 0)
        editor.send(SCI_EMPTYUNDOBUFFER)
        editor.enableChangeHistory()
        editor.send(SCI_SETSEL, anchor, caret)
    }

    // MARK: Bookmarks

    func toggleBookmark(line: Int) {
        if editor.send(SCI_MARKERGET, line) & (1 << Marker.bookmark) != 0 { editor.send(SCI_MARKERDELETE, line, Marker.bookmark) }
        else { editor.send(SCI_MARKERADD, line, Marker.bookmark) }
    }

    private var caretLine: Int { editor.send(SCI_LINEFROMPOSITION, editor.currentPos) }
    private func isBookmarked(_ line: Int) -> Bool { editor.send(SCI_MARKERGET, line) & (1 << Marker.bookmark) != 0 }
    private var bookmarkedLines: [Int] {
        var out: [Int] = [], l = editor.send(SCI_MARKERNEXT, 0, 1 << Marker.bookmark)
        while l >= 0 { out.append(l); l = editor.send(SCI_MARKERNEXT, l + 1, 1 << Marker.bookmark) }
        return out
    }

    @objc func toggleBookmarkAction(_ s: Any?) { toggleBookmark(line: caretLine) }

    @objc func nextBookmark(_ s: Any?) {
        var l = editor.send(SCI_MARKERNEXT, caretLine + 1, 1 << Marker.bookmark)
        if l < 0 { l = editor.send(SCI_MARKERNEXT, 0, 1 << Marker.bookmark) }
        if l >= 0 { editor.send(SCI_ENSUREVISIBLE, l); editor.send(SCI_GOTOLINE, l) }
    }

    @objc func previousBookmark(_ s: Any?) {
        var l = editor.send(SCI_MARKERPREVIOUS, caretLine - 1, 1 << Marker.bookmark)
        if l < 0 { l = editor.send(SCI_MARKERPREVIOUS, editor.lineCount - 1, 1 << Marker.bookmark) }
        if l >= 0 { editor.send(SCI_ENSUREVISIBLE, l); editor.send(SCI_GOTOLINE, l) }
    }

    @objc func clearBookmarks(_ s: Any?) { editor.send(SCI_MARKERDELETEALL, Marker.bookmark) }

    private func lineRange(_ l: Int) -> Range<Int> { editor.send(SCI_POSITIONFROMLINE, l)..<editor.send(SCI_POSITIONFROMLINE, l + 1) }

    private func copyLines(_ lines: [Int]) {
        let text = lines.map { editor.textRange(lineRange($0)) }.joined()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func removeLines(_ lines: [Int]) {
        guard current?.isReadOnly == false, !lines.isEmpty else { return }
        editor.send(SCI_BEGINUNDOACTION)
        for l in lines.reversed() {
            var r = lineRange(l)
            // The last line has no line ending: take the one before it instead.
            if l == editor.lineCount - 1 && l > 0 && r.isEmpty == false { r = editor.send(SCI_GETLINEENDPOSITION, l - 1)..<r.upperBound }
            editor.send(SCI_DELETERANGE, r.lowerBound, r.count)
        }
        editor.send(SCI_ENDUNDOACTION)
    }

    @objc func cutBookmarkedLines(_ s: Any?) { let b = bookmarkedLines; copyLines(b); removeLines(b) }
    @objc func copyBookmarkedLines(_ s: Any?) { copyLines(bookmarkedLines) }
    @objc func removeBookmarkedLines(_ s: Any?) { removeLines(bookmarkedLines) }
    @objc func removeNonBookmarkedLines(_ s: Any?) {
        let marked = Set(bookmarkedLines)
        removeLines((0..<editor.lineCount).filter { !marked.contains($0) })
    }
    @objc func pasteToBookmarkedLines(_ s: Any?) {
        guard current?.isReadOnly == false, let text = NSPasteboard.general.string(forType: .string) else { return }
        let bytes = Array(text.utf8)
        editor.send(SCI_BEGINUNDOACTION)
        for l in bookmarkedLines.reversed() {
            editor.replaceRange(editor.send(SCI_POSITIONFROMLINE, l)..<editor.send(SCI_GETLINEENDPOSITION, l), with: bytes)
        }
        editor.send(SCI_ENDUNDOACTION)
    }
    @objc func inverseBookmarks(_ s: Any?) { for l in 0..<editor.lineCount { toggleBookmark(line: l) } }

    // MARK: Style tokens

    private func tokenIndicator(_ tag: Int) -> Int { tag == 0 ? Indic.findMark : Indic.token[tag - 1] }

    private func tokenRange() -> Range<Int>? {
        let sel = editor.selectionRange
        return sel.isEmpty ? editor.wordAtCaret() : sel
    }

    /// Tag 1–5: style every occurrence of the selection (or caret word) with that style.
    @objc func styleAllOccurrences(_ s: NSMenuItem) {
        guard let r = tokenRange() else { return }
        let text = editor.textRange(r)
        let opts = SearchOptions(mode: .normal, matchCase: settings.styleTokenMatchCase, wholeWord: settings.styleTokenWholeWord)
        guard let p = try? SearchPattern(text, options: opts) else { return }
        var found: [Range<Int>] = []
        _ = try? editor.withBytes { try p.each(in: $0) { r, _ in found.append(r); return true } }
        editor.send(SCI_SETINDICATORCURRENT, tokenIndicator(s.tag))
        for f in found where !f.isEmpty { editor.send(SCI_INDICATORFILLRANGE, f.lowerBound, f.count) }
    }

    @objc func styleOneToken(_ s: NSMenuItem) {
        guard let r = tokenRange(), !r.isEmpty else { return }
        editor.send(SCI_SETINDICATORCURRENT, tokenIndicator(s.tag))
        editor.send(SCI_INDICATORFILLRANGE, r.lowerBound, r.count)
    }

    /// Tag 1–5 clears one style; tag 6 clears styles 1–5.
    @objc func clearStyle(_ s: NSMenuItem) {
        let len = editor.send(SCI_GETLENGTH)
        for i in s.tag == 6 ? Array(1...5) : [s.tag] {
            editor.send(SCI_SETINDICATORCURRENT, tokenIndicator(i))
            editor.send(SCI_INDICATORCLEARRANGE, 0, len)
        }
    }

    @objc func jumpDown(_ s: NSMenuItem) { jumpStyle(tokenIndicator(s.tag), down: true) }
    @objc func jumpUp(_ s: NSMenuItem) { jumpStyle(tokenIndicator(s.tag), down: false) }

    private func jumpStyle(_ indicator: Int, down: Bool) {
        let runs = SearchController.runs(of: indicator, in: editor)
        guard !runs.isEmpty else { return }
        let sel = editor.selectionRange
        let target = down ? (runs.first { $0.lowerBound >= sel.upperBound && $0 != sel } ?? runs[0])
                          : (runs.last { $0.upperBound <= sel.lowerBound && $0 != sel } ?? runs[runs.count - 1])
        editor.reveal(target)
    }

    /// Tag 1–5 one style, 6 all styles (merged in document order), 0 Find Mark Style.
    @objc func copyStyledText(_ s: NSMenuItem) {
        let indicators = s.tag == 6 ? Indic.token : [tokenIndicator(s.tag)]
        let runs = indicators.flatMap { SearchController.runs(of: $0, in: editor) }.sorted { $0.lowerBound < $1.lowerBound }
        SearchController.copyRuns(runs, in: editor)
    }

    // MARK: Smart highlighting

    func scheduleSmartHighlight() {
        smartTimer?.invalidate()
        smartTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: false) { [weak self] _ in self?.smartHighlight() }
    }

    func smartHighlight() {
        // Highlight another view (Preferences › Highlighting): the other view, when shown, marks the same word.
        let other = panes[1 - pane.index]
        let views = [editor] + (settings.smartHighlightOtherView && !other.container.isHidden ? [other.editor] : [])
        for v in [editor, other.editor] {
            v.send(SCI_SETINDICATORCURRENT, Indic.smart)
            v.send(SCI_INDICATORCLEARRANGE, 0, v.send(SCI_GETLENGTH))
        }
        guard settings.smartHighlight, let doc = current, !doc.isLarge || settings.largeFileAllowSmartHighlight,
              editor.send(SCI_GETSELECTIONS) == 1 else { return }
        let sel = editor.selectionRange
        guard !sel.isEmpty, editor.send(SCI_LINEFROMPOSITION, sel.lowerBound) == editor.send(SCI_LINEFROMPOSITION, sel.upperBound) else { return }
        let useFind = settings.smartUseFindSettings
        let matchCase = useFind ? app.find.options.matchCase : settings.smartMatchCase
        let whole = useFind ? app.find.options.wholeWord : settings.smartWholeWord
        if whole {
            let ws = editor.send(SCI_WORDSTARTPOSITION, sel.lowerBound, 1), we = editor.send(SCI_WORDENDPOSITION, sel.lowerBound, 1)
            guard ws == sel.lowerBound && we == sel.upperBound else { return }
        }
        let text = editor.textRange(sel)
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty,
              let p = try? SearchPattern(text, options: SearchOptions(mode: .normal, matchCase: matchCase, wholeWord: whole)) else { return }
        for v in views {
            let firstDisplay = v.send(SCI_GETFIRSTVISIBLELINE)
            let first = v.send(SCI_DOCLINEFROMVISIBLE, firstDisplay)
            let last = v.send(SCI_DOCLINEFROMVISIBLE, firstDisplay + v.send(SCI_LINESONSCREEN) + 1)
            let range = v.send(SCI_POSITIONFROMLINE, first)..<v.send(SCI_GETLINEENDPOSITION, min(last, v.lineCount - 1))
            var found: [Range<Int>] = []
            _ = try? v.withBytes { try p.each(in: $0, range: range) { r, _ in found.append(r); return found.count < 2000 } }
            v.send(SCI_SETINDICATORCURRENT, Indic.smart)
            for f in found where !f.isEmpty { v.send(SCI_INDICATORFILLRANGE, f.lowerBound, f.count) }
        }
    }

    // MARK: Incremental bar placement

    func layoutIncrementalBar() {
        guard let content = window?.contentView else { return }
        NSLayoutConstraint.deactivate(barConstraints)
        let top = app.find.incAtTop
        if incrementalBar.isHidden {
            barConstraints = [dock.root.topAnchor.constraint(equalTo: content.topAnchor), dock.root.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
                              incrementalBar.topAnchor.constraint(equalTo: content.bottomAnchor)]
        } else if top {
            barConstraints = [incrementalBar.topAnchor.constraint(equalTo: content.topAnchor), dock.root.topAnchor.constraint(equalTo: incrementalBar.bottomAnchor),
                              dock.root.bottomAnchor.constraint(equalTo: statusBar.topAnchor)]
        } else {
            barConstraints = [dock.root.topAnchor.constraint(equalTo: content.topAnchor), dock.root.bottomAnchor.constraint(equalTo: incrementalBar.topAnchor),
                              incrementalBar.bottomAnchor.constraint(equalTo: statusBar.topAnchor)]
        }
        NSLayoutConstraint.activate(barConstraints)
    }

    // MARK: Validation

    func validateSearchItem(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(findNextAction(_:)), #selector(findPreviousAction(_:)):
            return search.hasSearched && !app.find.findText.isEmpty
        case #selector(searchResultsWindow(_:)), #selector(nextSearchResult(_:)), #selector(previousSearchResult(_:)):
            return resultsPanel.hasResults || resultsPanel.tabs.count > 1
        case #selector(cutBookmarkedLines(_:)), #selector(removeBookmarkedLines(_:)), #selector(removeNonBookmarkedLines(_:)),
             #selector(pasteToBookmarkedLines(_:)):
            return current?.isReadOnly == false
        default:
            return nil
        }
    }
}
