import AppKit
import ScintillaKit
import EditorCore

/// Message shown in the Find window's status line.
struct FindStatus: Equatable {
    enum Kind { case none, notFound, message, endReached, warning }
    var kind: Kind
    var text: String
    /// Text behind the info icon ("may have forgotten…", engine error, empty-match note).
    var hint: String?
    static let clear = FindStatus(kind: .none, text: "")
}

/// Where a results line points.
enum ResultSource: Equatable {
    case path(String)
    case document(ObjectIdentifier)
}

struct ResultFile {
    var label: String
    var source: ResultSource
    var hits: [SearchHit]
}

/// One search in the results panel.
struct ResultBlock {
    var header: String
    var files: [ResultFile]
    var hitCount: Int { files.reduce(0) { $0 + $1.hits.reduce(0) { $0 + $1.matches.count } } }
}

/// Runs the Find window's commands (and the menu's dialog-free searches) against the editor.
final class SearchController {
    weak var main: MainWindowController?
    var app: AppState { AppState.shared }
    var settings: EditorSettings { app.settings }
    var state: FindState { get { app.find } set { app.find = newValue } }

    /// Find Next / Previous stay greyed until the Find window (or Select and Find) has supplied a search text.
    var hasSearched = false
    /// Last status, shown by the Find window.
    var status = FindStatus.clear { didSet { onStatus?(status) } }
    var onStatus: ((FindStatus) -> Void)?
    private var lastEmptyMatchAt: Int?

    static let forgottenHint = L("The given occurrence cannot be found. You may have forgotten to check \"Wrap around\" (to ON), \"Match case\" (to OFF), or \"Match whole word only\" (to OFF).")
    static let emptyMatchHint = L("The given regular expression matches empty strings.")

    private var editor: ScintillaView? { main?.editor }

    // MARK: Patterns and scope

    func pattern(_ text: String, _ options: SearchOptions) -> SearchPattern? {
        do { return try SearchPattern(text, options: options) }
        catch SearchError.invalidRegex(let m) { status = FindStatus(kind: .notFound, text: "Find: Invalid regular expression", hint: m) }
        catch {}
        return nil
    }

    private var lenient: Bool { state.wrap && state.options.isMostLenient }
    private var scope: SearchScope { SearchScope(inSelection: state.inSelection, wrap: state.wrap, backward: state.backward) }

    func scopeRange(_ v: ScintillaView) -> Range<Int> {
        let len = v.send(SCI_GETLENGTH)
        if state.inSelection { return v.selectionRange }
        if state.wrap { return 0..<len }
        return state.backward ? 0..<v.send(SCI_GETSELECTIONSTART) : v.send(SCI_GETSELECTIONEND)..<len
    }

    static func short(_ s: String) -> String { s.count > 32 ? String(s.prefix(28)) + "..." : s }
    static func plural(_ n: Int, _ one: String, _ many: String) -> String {
        "\(NumberFormatter.localizedString(from: n as NSNumber, number: .decimal)) \(n == 1 ? one : many)"
    }

    func remember() {
        state.findHistory.add(state.findText)
        if !state.replaceText.isEmpty { state.replaceHistory.add(state.replaceText) }
        hasSearched = true
    }

    // MARK: Find Next / Previous

    enum Located { case found(Range<Int>, wrapped: Bool), notFound, failed }

    /// Searches from the selection; selects and reveals the match.
    func locate(_ text: String, options: SearchOptions, backward: Bool, wrap: Bool) -> Located {
        guard let v = editor, let p = pattern(text, options) else { return .failed }
        v.send(SCI_CALLTIPCANCEL)
        let sel = v.selectionRange
        var found: Range<Int>?
        var wrapped = false
        do {
            try v.withBytes { buf in
                if !backward {
                    let notEmpty = sel.isEmpty && lastEmptyMatchAt == sel.upperBound
                    found = try p.find(in: buf, from: sel.upperBound, notEmptyAtFrom: notEmpty)
                    if found == nil && wrap, let r = try p.find(in: buf, from: 0, limit: sel.upperBound) { found = r; wrapped = true }
                } else {
                    found = try p.findLast(in: buf, lo: 0, before: sel.lowerBound)
                    if found == nil && wrap, let r = try p.findLast(in: buf, lo: sel.lowerBound, before: buf.count) { found = r; wrapped = true }
                }
            }
        } catch SearchError.searchFailed(let m) {
            status = FindStatus(kind: .notFound, text: "Find: Invalid regular expression", hint: m); return .failed
        } catch { return .failed }
        guard let r = found else { return .notFound }
        v.reveal(r)
        lastEmptyMatchAt = r.isEmpty ? r.lowerBound : nil
        if r.isEmpty { v.send(SCI_CALLTIPSHOW, r.lowerBound, string: "^ zero length match") }
        return .found(r, wrapped: wrapped)
    }

    /// Find Next / Previous with the Find window's text and options. Returns whether something was found.
    @discardableResult
    func findNext(backward: Bool? = nil) -> Bool {
        let back = backward ?? state.backward
        guard !state.findText.isEmpty else { return false }
        if back && state.options.mode == .regex && !settings.allowRegexBackward { regexBackwardDisabled(); return false }
        remember()
        return report(locate(state.findText, options: state.options, backward: back, wrap: state.wrap), text: state.findText, backward: back)
    }

    @discardableResult
    private func report(_ result: Located, text: String, backward: Bool, lenientOverride: Bool? = nil) -> Bool {
        switch result {
        case .found(_, let wrapped):
            status = wrapped ? FindStatus(kind: .endReached, text: backward ? L("Find: Reached document beginning, first occurrence from the bottom found.")
                                                                  : L("Find: Reached document end, first occurrence from the top found."))
                             : .clear
            return true
        case .notFound:
            let sc = SearchScope(inSelection: false, wrap: state.wrap, backward: backward)
            status = FindStatus(kind: .notFound, text: "Find: Can't find the text \"\(Self.short(text))\" \(sc.text)",
                                hint: (lenientOverride ?? lenient) ? nil : Self.forgottenHint)
            Feedback.beep()
            return false
        case .failed:
            return false
        }
    }

    func regexBackwardDisabled() {
        let a = NSAlert()
        a.messageText = L("Regex backward search disabled")
        a.informativeText = L("Backward search is turned off for regular expressions because it can give unexpected results.\n\nUse Normal or Extended mode to search backward, or search forward. Press OK to open the Find window on the Regular expression option.")
        a.addButton(withTitle: L("OK")); a.addButton(withTitle: L("Cancel"))
        if a.runModal() == .alertFirstButtonReturn { main?.showFindPanel(tab: .find, focusRegex: true) }
    }

    /// Select and Find Next/Previous: the selection (or caret word) becomes the search text; Normal mode.
    func selectAndFind(backward: Bool) {
        guard let v = editor, let text = selectionOrWord(v, limit: settings.maxAutoFill), !text.isEmpty else { return }
        state.findText = text
        remember()
        var o = state.options
        o.mode = .normal
        report(locate(text, options: o, backward: backward, wrap: state.wrap), text: text, backward: backward)
    }

    /// Find (Volatile) Next/Previous: the selection or caret word with the most lenient options, not stored.
    func volatileFind(backward: Bool) {
        guard let v = editor, let text = selectionOrWord(v, limit: settings.maxAutoFill), !text.isEmpty else { return }
        report(locate(text, options: SearchOptions(), backward: backward, wrap: true), text: text, backward: backward, lenientOverride: true)
    }

    /// Use Selection for Find (⌘E): puts the selection or caret word into Find what.
    func useSelectionForFind() {
        guard let v = editor, let text = selectionOrWord(v, limit: settings.maxAutoFill) else { return }
        state.findText = text
        hasSearched = true
        main?.findPanel?.reloadFromState()
    }

    func selectionOrWord(_ v: ScintillaView, limit: Int) -> String? {
        let sel = v.selectionRange
        if !sel.isEmpty {
            let s = v.textRange(sel)
            return s.count <= limit ? s : nil
        }
        return v.wordAtCaret().map { v.textRange($0) }
    }

    // MARK: Count, Replace, Replace All

    func count() {
        guard let v = editor, let p = pattern(state.findText, state.options) else { return }
        remember()
        let range = scopeRange(v)
        do {
            let n = try v.withBytes { try p.each(in: $0, range: range) { _, _ in true } }
            let msg = "Count: \(Self.plural(n, "match", "matches")) \(scope.text)"
            if n == 0 { status = FindStatus(kind: .notFound, text: msg, hint: lenient ? nil : Self.forgottenHint) }
            else { status = FindStatus(kind: .message, text: msg, hint: p.matchedEmpty ? Self.emptyMatchHint : nil) }
        } catch { searchFailed(error) }
    }

    private func searchFailed(_ e: Error) {
        if case SearchError.searchFailed(let m) = e { status = FindStatus(kind: .notFound, text: "Find: Invalid regular expression", hint: m) }
    }

    private func canStore(_ text: String, in doc: EditorDocument) -> Bool {
        switch doc.encoding.kind {
        case .ansi, .charset: return doc.encoding.encode(state.options.mode == .extended ? ExtendedEscapes.decode(text) : text) != nil
        default: return true
        }
    }

    func replace() {
        guard let main, let doc = main.current, let v = editor else { return }
        if doc.isReadOnly { status = FindStatus(kind: .notFound, text: "Replace: Cannot replace text. The current document is read only"); return }
        if !canStore(state.replaceText, in: doc) {
            status = FindStatus(kind: .notFound, text: "Replace: can't replace with non-ANSI text in ANSI document"); return
        }
        guard let p = pattern(state.findText, state.options) else { return }
        remember()
        let sel = v.selectionRange
        var replaced = false
        do {
            if let m = try v.withBytes({ try p.match(at: sel.lowerBound, in: $0, replacement: state.replaceText) }), m.0 == sel {
                let bytes = m.1 ?? []
                v.replaceRange(sel, with: bytes)
                v.send(SCI_SETSEL, sel.lowerBound + bytes.count, sel.lowerBound + bytes.count)
                lastEmptyMatchAt = sel.isEmpty ? sel.lowerBound + bytes.count : nil
                replaced = true
            }
        } catch { searchFailed(error); return }
        if replaced && state.dontMoveAfterReplace {
            status = FindStatus(kind: .message, text: L("Replace: 1 occurrence was replaced.")); return
        }
        switch locate(state.findText, options: state.options, backward: state.backward, wrap: state.wrap) {
        case .found(_, let wrapped):
            if wrapped {
                status = FindStatus(kind: .endReached, text: state.backward ? L("Replace: Reached document beginning, started from bottom.")
                                                                         : L("Replace: Reached document end, started from top."))
            } else {
                status = FindStatus(kind: .message, text: replaced ? L("Replace: 1 occurrence was replaced. The next occurrence found.") : "")
            }
        case .notFound:
            status = replaced ? FindStatus(kind: .message, text: L("Replace: 1 occurrence was replaced. No more occurrences were found."))
                              : FindStatus(kind: .notFound, text: "Replace: no occurrence was found \(scope.text)", hint: lenient ? nil : Self.forgottenHint)
        case .failed: break
        }
    }

    /// Replaces every match in `range` as one undo step; returns how many.
    func replaceAll(in v: ScintillaView, pattern p: SearchPattern, range: Range<Int>) throws -> Int {
        var edits: [(Range<Int>, [UInt8])] = []
        try v.withBytes { buf in
            try p.each(in: buf, range: range, replacement: state.replaceText) { r, b in edits.append((r, b ?? [])); return true }
        }
        guard !edits.isEmpty else { return 0 }
        v.send(SCI_BEGINUNDOACTION)
        for (r, b) in edits.reversed() { v.replaceRange(r, with: b) }
        v.send(SCI_ENDUNDOACTION)
        return edits.count
    }

    func replaceAll() {
        guard let main, let doc = main.current, let v = editor else { return }
        if doc.isReadOnly { status = FindStatus(kind: .notFound, text: "Replace All: Cannot replace text. The current document is read only"); return }
        if !canStore(state.replaceText, in: doc) {
            status = FindStatus(kind: .notFound, text: "Replace: can't replace with non-ANSI text in ANSI document"); return
        }
        guard let p = pattern(state.findText, state.options) else { return }
        remember()
        let range = scopeRange(v)
        let before = v.send(SCI_GETLENGTH)
        do {
            let n = try replaceAll(in: v, pattern: p, range: range)
            if state.inSelection { v.send(SCI_SETSEL, range.lowerBound, range.upperBound + v.send(SCI_GETLENGTH) - before) }
            let msg = "Replace All: \(Self.plural(n, "occurrence was", "occurrences were")) replaced \(scope.text)"
            status = n == 0 ? FindStatus(kind: .notFound, text: msg, hint: lenient ? nil : Self.forgottenHint) : FindStatus(kind: .message, text: msg)
        } catch { searchFailed(error) }
    }

    func replaceAllInAllDocuments() {
        guard let main, let p = pattern(state.findText, state.options) else { return }
        if state.confirmReplaceAllDocs, main.ask(L("Are you sure you want to replace all occurrences in all open documents?"),
                                                 buttons: [L("Replace All"), L("Cancel")]) != 0 { return }
        remember()
        var total = 0
        do {
            for d in main.allDocuments where !d.isReadOnly && canStore(state.replaceText, in: d) {
                total += try main.withView(d) { v in try replaceAll(in: v, pattern: p, range: 0..<v.send(SCI_GETLENGTH)) }
            }
        } catch { searchFailed(error); return }
        main.refreshChrome()
        status = FindStatus(kind: total == 0 ? .notFound : .message,
                            text: "Replace in Opened Files: \(Self.plural(total, "occurrence was", "occurrences were")) replaced")
    }

    // MARK: Mark

    func markAll() {
        guard let v = editor, let p = pattern(state.findText, state.options) else { return }
        remember()
        if state.purgeMarks { clearMarks(in: v, range: 0..<v.send(SCI_GETLENGTH)) }
        let range = scopeRange(v)
        do {
            var matches: [Range<Int>] = []
            try v.withBytes { try p.each(in: $0, range: range) { r, _ in matches.append(r); return true } }
            v.send(SCI_SETINDICATORCURRENT, Indic.findMark)
            for r in matches {
                v.send(SCI_INDICATORFILLRANGE, r.lowerBound, r.count)
                if state.bookmarkLine {
                    let a = v.send(SCI_LINEFROMPOSITION, r.lowerBound), b = v.send(SCI_LINEFROMPOSITION, r.upperBound)
                    for line in a...b where v.send(SCI_MARKERGET, line) & (1 << Marker.bookmark) == 0 { v.send(SCI_MARKERADD, line, Marker.bookmark) }
                }
            }
            let msg = "Mark: \(Self.plural(matches.count, "match", "matches")) \(scope.text)"
            if matches.isEmpty { status = FindStatus(kind: .notFound, text: msg, hint: lenient ? nil : Self.forgottenHint) }
            else { status = FindStatus(kind: .message, text: msg, hint: p.matchedEmpty ? Self.emptyMatchHint : nil) }
        } catch { searchFailed(error) }
    }

    private func clearMarks(in v: ScintillaView, range: Range<Int>) {
        v.send(SCI_SETINDICATORCURRENT, Indic.findMark)
        v.send(SCI_INDICATORCLEARRANGE, range.lowerBound, range.count)
        if state.bookmarkLine { v.send(SCI_MARKERDELETEALL, Marker.bookmark) }
    }

    func clearAllMarks() {
        guard let v = editor else { return }
        clearMarks(in: v, range: state.inSelection ? v.selectionRange : 0..<v.send(SCI_GETLENGTH))
        status = .clear
    }

    /// Text of every run carrying `indicator`, in order; runs with line breaks are separated by "----" lines.
    static func runs(of indicator: Int, in v: ScintillaView) -> [Range<Int>] {
        var out: [Range<Int>] = []
        let len = v.send(SCI_GETLENGTH)
        var pos = 0
        while pos < len {
            if v.send(SCI_INDICATORVALUEAT, indicator, pos) != 0 {
                let end = v.send(SCI_INDICATOREND, indicator, pos)
                out.append(pos..<max(end, pos + 1)); pos = max(end, pos + 1)
            } else {
                let next = v.send(SCI_INDICATOREND, indicator, pos)
                if next <= pos { break }
                pos = next
            }
        }
        return out
    }

    static func copyRuns(_ ranges: [Range<Int>], in v: ScintillaView) {
        guard !ranges.isEmpty else { return }
        let texts = ranges.map { v.textRange($0) }
        let sep = texts.contains { $0.contains("\n") || $0.contains("\r") } ? "\n----\n" : "\n"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(texts.joined(separator: sep), forType: .string)
    }

    func copyMarkedText() {
        guard let v = editor else { return }
        Self.copyRuns(Self.runs(of: Indic.findMark, in: v), in: v)
    }

    // MARK: Find All (results panel)

    func header(text: String, hits: Int, files: Int, searched: Int, selections: Bool = false, suffix: String = "") -> String {
        let flat = text.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        let what = selections ? "\(Self.plural(files, "selection", "selections"))" : "\(Self.plural(files, "file", "files"))"
        return "Search \"\(flat)\" (\(Self.plural(hits, "hit", "hits")) in \(what) of \(searched) searched) [\(state.options.headerLabel)]\(suffix)"
    }

    func label(for d: EditorDocument) -> String { d.url?.path ?? d.untitledName }
    func source(for d: EditorDocument) -> ResultSource { d.url.map { .path($0.path) } ?? .document(ObjectIdentifier(d)) }

    /// Multi-line search text in Normal mode becomes Extended for Find All (as the original does).
    private func optionsForFindAll() -> (String, SearchOptions) {
        var o = state.options, t = state.findText
        if o.mode == .normal && (t.contains("\n") || t.contains("\r")) {
            o.mode = .extended
            t = t.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\r", with: "\\r").replacingOccurrences(of: "\n", with: "\\n")
            state.options.mode = .extended
            state.findText = t
        }
        return (t, o)
    }

    func findAll(allDocuments: Bool) {
        guard let main, let v = editor else { return }
        let (text, opts) = optionsForFindAll()
        guard let p = pattern(text, opts) else { return }
        remember()
        let docs = allDocuments ? main.allDocuments : main.current.map { [$0] } ?? []
        let selection = !allDocuments && state.inSelection ? v.selectionRange : nil
        var files: [ResultFile] = []
        do {
            for d in docs {
                let hits = try main.withView(d) { view in
                    try view.withBytes { try HitCollector.collect(p, in: $0, range: selection, oneEntryPerLine: settings.oneEntryPerLine) }
                }
                if !hits.isEmpty { files.append(ResultFile(label: label(for: d), source: source(for: d), hits: hits)) }
            }
        } catch { searchFailed(error); return }
        let block = ResultBlock(header: "", files: files)
        let hdr = header(text: text, hits: block.hitCount, files: selection != nil ? (files.isEmpty ? 0 : 1) : files.count,
                         searched: selection != nil ? 1 : docs.count, selections: selection != nil)
        main.showResults(ResultBlock(header: hdr, files: files))
        finishFindAll(hits: block.hitCount)
    }

    func finishFindAll(hits: Int) {
        if hits > 0 {
            status = .clear
            if !settings.findRemainsOpen { main?.findPanel?.orderOut(nil) }
        } else {
            status = FindStatus(kind: .notFound, text: "Find: Can't find the text \"\(Self.short(state.findText))\"",
                                hint: state.options.isMostLenient ? nil : Self.forgottenHint)
        }
    }
}
