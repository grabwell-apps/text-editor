import AppKit
import ScintillaKit
import EditorCore

/// Auto-completion, call tips, auto-indent, auto-pairs and HTML/XML close tags (M3).
final class CompletionController {
    unowned let main: MainWindowController
    init(main: MainWindowController) { self.main = main }

    private var editor: ScintillaView { main.editor }
    private var settings: EditorSettings { main.settings }
    private var apis: [String: CompletionAPI] = [:]
    private var monitor: Any?

    /// Image types in completion lists: functions ("fx") and other keywords (a cube); document words have none.
    static let functionImage = 1, keywordImage = 2

    /// Languages whose keywords ignore case (their completion matching does too).
    static let caseInsensitive: Set<String> = ["sql", "mssql", "pascal", "vb", "batch", "fortran", "fortran77", "ada", "powershell", "autoit",
                                               "nsis", "inno", "baanc", "cobol", "sas", "vhdl", "asm", "lisp", "visualprolog", "kix", "purebasic",
                                               "freebasic", "blitzbasic", "nim", "spice", "avs", "erlang", "escript"]

    // MARK: Data

    /// Keywords from the language's keyword lists, then our bundled data (Resources/Completion/<id>.json), then the
    /// user's own Notepad++-format file (Application Support/<app name>/autoCompletion/<id>.xml), each adding to the last.
    func api(for lang: Language) -> CompletionAPI {
        if let a = apis[lang.id] { return a }
        var a = CompletionAPI.fromKeywords(lang.keywords, ignoreCase: Self.caseInsensitive.contains(lang.id))
        if let u = Resources.url("Completion/\(lang.id).json"), let d = try? Data(contentsOf: u),
           let bundled = try? JSONDecoder().decode(CompletionAPI.self, from: d) { a.merge(bundled) }
        let user = AppFolders.userData.appendingPathComponent("autoCompletion/\(lang.id).xml")
        if let d = try? Data(contentsOf: user), let own = CompletionAPI.parseNotepadPlusPlusXML(d) { a.merge(own) }
        apis[lang.id] = a
        return a
    }

    func reloadData() { apis = [:] }

    // MARK: Setup

    func setUp() {
        let e = editor
        e.send(SCI_AUTOCSETSEPARATOR, Int(UInt8(ascii: "\n")))
        e.send(SCI_AUTOCSETTYPESEPARATOR, Int(UInt8(ascii: "\u{1}")))
        e.send(SCI_AUTOCSETORDER, Int(SC_ORDER_PERFORMSORT))
        e.send(SCI_AUTOCSETMAXHEIGHT, 10)
        e.send(SCI_AUTOCSETCANCELATSTART, 0)
        e.send(SCI_AUTOCSETDROPRESTOFWORD, 0)
        registerImage(Self.functionImage, color: NSColor(hex: 0x7B4FD0), label: L("fx"))
        registerImage(Self.keywordImage, color: NSColor(hex: 0x2A9D8F), label: "")
        e.send(SCI_CALLTIPUSESTYLE, 0)
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in self?.keyDown(ev) ?? ev }
        }
    }

    private func registerImage(_ type: Int, color: NSColor, label: String) {
        let size = 14, scale = 2, px = size * scale
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: px * 4, bitsPerPixel: 32) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let r = NSRect(x: 2, y: 2, width: px - 4, height: px - 4)
        color.setFill()
        if label.isEmpty {
            // A small cube: front face plus a lighter top.
            NSBezierPath(rect: r.insetBy(dx: 3, dy: 3).offsetBy(dx: -1, dy: -1)).fill()
            color.blended(withFraction: 0.4, of: .white)?.setFill()
            let top = NSBezierPath()
            top.move(to: NSPoint(x: r.minX + 2, y: r.maxY - 4)); top.line(to: NSPoint(x: r.minX + 6, y: r.maxY))
            top.line(to: NSPoint(x: r.maxX, y: r.maxY)); top.line(to: NSPoint(x: r.maxX - 4, y: r.maxY - 4)); top.close(); top.fill()
        } else {
            NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .bold), .foregroundColor: NSColor.white]
            let s = NSAttributedString(string: label, attributes: attrs)
            let sz = s.size()
            s.draw(at: NSPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2))
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.bitmapData else { return }
        editor.send(SCI_RGBAIMAGESETWIDTH, px)
        editor.send(SCI_RGBAIMAGESETHEIGHT, px)
        editor.send(SCI_RGBAIMAGESETSCALE, scale * 100)
        editor.send(SCI_REGISTERRGBAIMAGE, type, Int(bitPattern: data))
    }

    // MARK: Text helpers

    private func byte(_ p: Int) -> UInt8? { p >= 0 && p < editor.send(SCI_GETLENGTH) ? UInt8(truncatingIfNeeded: editor.send(SCI_GETCHARAT, p)) : nil }

    private func isWordByte(_ b: UInt8, extra: String) -> Bool {
        b >= 0x80 || (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x5F
            || extra.utf8.contains(b) || settings.extraWordChars.utf8.contains(b)
    }

    /// Start of the word that ends at `pos`.
    private func wordStart(_ pos: Int, extra: String) -> Int {
        var p = pos
        while p > 0, let b = byte(p - 1), isWordByte(b, extra: extra) { p -= 1 }
        return p
    }

    private var language: Language? { main.current?.language }

    private func meaning(at pos: Int) -> String {
        let style = editor.send(SCI_GETSTYLEAT, pos)
        return language?.styles[String(style)]?.meaning ?? "default"
    }

    // MARK: Typing

    /// SCN_CHARADDED.
    func charAdded(_ ch: Int) {
        guard let doc = main.current, !doc.isReadOnly, let scalar = UnicodeScalar(UInt32(truncatingIfNeeded: ch)) else { return }
        let c = Character(scalar)
        let eolMode = editor.send(SCI_GETEOLMODE)
        if c == "\n" || (c == "\r" && eolMode == Int(SC_EOL_CR)) { autoIndentNewLine(); return }
        if c == "}" { alignClosingBrace() }
        if handlePairs(c) { return }
        if c == ">" { closeTag() }
        // Performance › Allow Auto-Completion decides whether large files get the list and hints.
        guard !doc.isLarge || settings.largeFileAllowCompletion else { return }
        callTipTyped(c)
        autoList(c)
    }

    // MARK: Auto-indent

    private var indentSize: Int { max(1, editor.send(SCI_GETINDENT) > 0 ? editor.send(SCI_GETINDENT) : editor.send(SCI_GETTABWIDTH)) }

    /// The last character of a line that isn't white space or comment, with its position.
    private func lastCodeChar(line: Int) -> (Character, Int)? {
        let start = editor.send(SCI_POSITIONFROMLINE, line)
        var p = editor.send(SCI_GETLINEENDPOSITION, line) - 1
        editor.send(SCI_COLOURISE, 0, p + 1)
        while p >= start {
            guard let b = byte(p) else { return nil }
            if b == 0x20 || b == 0x09 || meaning(at: p) == "comment" { p -= 1; continue }
            return (Character(UnicodeScalar(b)), p)
        }
        return nil
    }

    func autoIndentNewLine() {
        let mode = settings.autoIndent
        guard mode != .none, let lang = language else { return }
        let e = editor
        let line = e.send(SCI_LINEFROMPOSITION, e.currentPos)
        guard line > 0 else { return }
        let base = e.send(SCI_GETLINEINDENTATION, line - 1)
        var indent = base
        var splitBraces = false
        if mode == .advanced {
            if AutoIndent.braceLanguages.contains(lang.id), let (c, p) = lastCodeChar(line: line - 1), c == "{", meaning(at: p) != "string" {
                indent += indentSize
                let rest = main.lineText(line).drop { $0 == " " || $0 == "\t" }
                splitBraces = rest.hasPrefix("}")
            } else if lang.id == "python", let (c, p) = lastCodeChar(line: line - 1), c == ":", meaning(at: p) == "operator" {
                indent += indentSize
            }
        }
        if splitBraces {
            // Enter between "{" and "}": the brace goes to its own line, aligned with the opener's line.
            let caret = e.send(SCI_GETLINEINDENTPOSITION, line)
            e.send(SCI_INSERTTEXT, caret, string: main.eol)
            e.send(SCI_SETLINEINDENTATION, line + 1, base)
        }
        e.send(SCI_SETLINEINDENTATION, line, indent)
        e.send(SCI_GOTOPOS, e.send(SCI_GETLINEINDENTPOSITION, line))
    }

    /// A "}" typed as the first thing on a line lines up with the line of its opening brace.
    private func alignClosingBrace() {
        guard settings.autoIndent == .advanced, let lang = language, AutoIndent.braceLanguages.contains(lang.id) else { return }
        let e = editor
        let pos = e.currentPos - 1
        let line = e.send(SCI_LINEFROMPOSITION, pos)
        guard e.send(SCI_GETLINEINDENTPOSITION, line) == pos else { return }
        e.send(SCI_COLOURISE, 0, pos + 1)
        let open = e.send(SCI_BRACEMATCH, pos, 0)
        guard open >= 0 else { return }
        e.send(SCI_SETLINEINDENTATION, line, e.send(SCI_GETLINEINDENTATION, e.send(SCI_LINEFROMPOSITION, open)))
        e.send(SCI_GOTOPOS, e.send(SCI_GETLINEINDENTPOSITION, line) + 1)
    }

    // MARK: Auto-pairs and close tags

    /// Closers we inserted and the user hasn't typed over yet (positions just after the caret).
    private var pendingClosers: [Int] = []

    private var pairs: [Character: Character] {
        var p: [Character: Character] = [:]
        for (o, c) in [("(", ")"), ("[", "]"), ("{", "}"), ("\"", "\""), ("'", "'")] as [(Character, Character)] where settings.autoPair(String(o)) { p[o] = c }
        for s in settings.customPairs where s.count == 2 && !s.contains(" ") { p[s.first!] = s.last! }
        return p
    }

    /// Returns true when the typed character only stepped over an auto-inserted closer.
    private func handlePairs(_ c: Character) -> Bool {
        let e = editor
        let pos = e.currentPos
        let typed = String(c).utf8.count
        pendingClosers = pendingClosers.compactMap { $0 >= pos - typed ? $0 + typed : $0 }
        if let i = pendingClosers.firstIndex(of: pos), let b = byte(pos), String(c).utf8.count == 1, b == String(c).utf8.first!,
           pairs.values.contains(c) {
            e.send(SCI_DELETERANGE, pos, 1)
            pendingClosers.remove(at: i)
            pendingClosers = pendingClosers.map { $0 > pos ? $0 - 1 : $0 }
            return true
        }
        guard e.send(SCI_GETSELECTIONS) == 1, let close = pairs[c] else { return false }
        let before = byte(pos - typed - 1).map { Character(UnicodeScalar($0)) }
        let after = byte(pos).map { Character(UnicodeScalar($0)) }
        guard CompletionRules.shouldInsertCloser(open: c, close: close, before: before, after: after) else { return false }
        e.send(SCI_INSERTTEXT, pos, string: String(close))
        pendingClosers = pendingClosers.map { $0 >= pos ? $0 + 1 : $0 }
        pendingClosers.append(pos)
        return false
    }

    private func closeTag() {
        guard settings.autoPair("html"), let id = language?.id, ["html", "xml", "php", "asp", "jsp"].contains(id) else { return }
        let e = editor
        let pos = e.currentPos
        let line = e.send(SCI_LINEFROMPOSITION, pos)
        let before = e.textRange(e.send(SCI_POSITIONFROMLINE, line)..<pos)
        guard let tag = CompletionRules.tagToClose(lineBefore: before) else { return }
        e.send(SCI_INSERTTEXT, pos, string: "</\(tag)>")
    }

    // MARK: Lists

    private var documentWords: (doc: ObjectIdentifier, revision: Int, words: [String])?

    private func words(excluding prefix: String) -> [String] {
        guard let doc = main.current else { return [] }
        let id = ObjectIdentifier(doc)
        if documentWords?.doc != id || documentWords?.revision != doc.editRevision {
            let len = min(editor.send(SCI_GETLENGTH), 4 << 20)
            let text = editor.textRange(0..<len)
            documentWords = (id, doc.editRevision, CompletionRules.words(in: text, extraWordChars: language.map { api(for: $0).extraWordChars } ?? ""))
        }
        return documentWords!.words.filter { $0 != prefix }
    }

    private func show(_ items: [(String, Int?)], typed: Int, ignoreCase: Bool) {
        guard !items.isEmpty else { editor.send(SCI_AUTOCCANCEL); return }
        var seen = Set<String>()
        let list = items.filter { seen.insert($0.0).inserted }.map { item in item.1.map { "\(item.0)\u{1}\($0)" } ?? item.0 }
        editor.send(SCI_AUTOCSETIGNORECASE, ignoreCase ? 1 : 0)
        editor.send(SCI_AUTOCSETCASEINSENSITIVEBEHAVIOUR, Int(SC_CASEINSENSITIVEBEHAVIOUR_RESPECTCASE))
        editor.send(SCI_AUTOCSHOW, typed, string: list.joined(separator: "\n"))
    }

    private func functionItems(_ api: CompletionAPI, prefix: String) -> [(String, Int?)] {
        api.entries.filter { e in api.ignoreCase ? e.name.lowercased().hasPrefix(prefix.lowercased()) : e.name.hasPrefix(prefix) }
            .map { ($0.name, $0.isFunction || !$0.overloads.isEmpty ? Self.functionImage : Self.keywordImage) }
    }

    private func autoList(_ c: Character) {
        guard settings.autoCompletion, let lang = language else { return }
        let a = api(for: lang)
        let e = editor
        let pos = e.currentPos
        let start = wordStart(pos, extra: a.extraWordChars)
        let prefix = e.textRange(start..<pos)
        guard !prefix.isEmpty, prefix.count >= settings.autoCompletionFrom else {
            if e.send(SCI_AUTOCACTIVE) != 0 && prefix.isEmpty { e.send(SCI_AUTOCCANCEL) }
            return
        }
        if settings.autoCompletionIgnoreNumbers && prefix.allSatisfy(\.isNumber) { return }
        // A full list stays as opened and Scintilla moves the highlight; a brief list is rebuilt to the matches.
        if e.send(SCI_AUTOCACTIVE) != 0 && !settings.briefCompletionList { return }
        var items: [(String, Int?)] = []
        let src = settings.autoCompletionSource
        if src == 0 || src == 2 { items += functionItems(a, prefix: prefix) }
        if src == 1 || src == 2 { items += CompletionRules.matches(words(excluding: prefix), prefix: prefix, ignoreCase: a.ignoreCase).map { ($0, nil) } }
        if items.count == 1 && items[0].0 == prefix { e.send(SCI_AUTOCCANCEL); return }
        show(items, typed: prefix.utf8.count, ignoreCase: a.ignoreCase)
    }

    /// Edit › Auto-Completion › Function Completion / Word Completion: a single match is inserted at once.
    func complete(functions: Bool) {
        guard let lang = language, main.canEdit else { return }
        let a = api(for: lang)
        let pos = editor.currentPos
        let start = wordStart(pos, extra: a.extraWordChars)
        let prefix = editor.textRange(start..<pos)
        let items: [(String, Int?)] = functions ? functionItems(a, prefix: prefix)
            : CompletionRules.matches(words(excluding: prefix), prefix: prefix, ignoreCase: a.ignoreCase).map { ($0, nil) }
        if items.count == 1 {
            editor.replaceRange(start..<pos, with: Array(items[0].0.utf8))
            editor.send(SCI_GOTOPOS, start + items[0].0.utf8.count)
            return
        }
        show(items, typed: prefix.utf8.count, ignoreCase: a.ignoreCase)
    }

    /// Path Completion: the path typed before the caret (absolute, ~, or relative to the document's folder).
    func completePath() {
        guard main.canEdit else { return }
        let e = editor
        let pos = e.currentPos
        let line = e.send(SCI_LINEFROMPOSITION, pos)
        let before = e.textRange(e.send(SCI_POSITIONFROMLINE, line)..<pos)
        let raw = String(before.reversed().prefix { !"\"'<>|\t ".contains($0) }.reversed())
        guard !raw.isEmpty else { return }
        let expanded = (raw as NSString).expandingTildeInPath
        let base = main.current?.url?.deletingLastPathComponent().path ?? FileManager.default.homeDirectoryForCurrentUser.path
        let full = expanded.hasPrefix("/") ? expanded : base + "/" + expanded
        let dir: String, partial: String
        if full.hasSuffix("/") { dir = full; partial = "" } else { dir = (full as NSString).deletingLastPathComponent; partial = (full as NSString).lastPathComponent }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        let matches = names.filter { $0.lowercased().hasPrefix(partial.lowercased()) && !$0.hasPrefix(".") || (partial.hasPrefix(".") && $0.hasPrefix(partial)) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        show(matches.map { ($0, nil) }, typed: partial.utf8.count, ignoreCase: true)
    }

    // MARK: Call tips

    private struct Tip { var entry: CompletionAPI.Entry; var overload: Int; var open: Int; var api: CompletionAPI }
    private var tip: Tip?

    private func callTipTyped(_ c: Character) {
        guard let lang = language else { return }
        let a = api(for: lang)
        if c == a.startFunc {
            if settings.paramHintOnInput { showTip(openAt: editor.currentPos - 1, api: a) }
        } else if tip != nil {
            if c == a.stopFunc && depth(from: tip!.open + 1, to: editor.currentPos - 1) == 0 { cancelTip() } else { updateTipHighlight() }
        }
    }

    /// Bracket depth between two positions (0 = directly inside the tip's parentheses).
    private func depth(from: Int, to: Int) -> Int {
        guard let t = tip, from <= to else { return 0 }
        let s = editor.textRange(from..<to)
        var d = 0
        for ch in s { if ch == t.api.startFunc { d += 1 } else if ch == t.api.stopFunc { d -= 1 } }
        return d
    }

    private func showTip(openAt open: Int, api a: CompletionAPI) {
        var end = open
        while end > 0, let b = byte(end - 1), b == 0x20 || b == 0x09 { end -= 1 }
        let start = wordStart(end, extra: a.extraWordChars)
        let name = editor.textRange(start..<end)
        guard !name.isEmpty, let entry = a.entry(named: name), !entry.overloads.isEmpty else { return }
        tip = Tip(entry: entry, overload: 0, open: open, api: a)
        drawTip(at: start)
    }

    private func tipText(_ t: Tip) -> (String, Int) {
        let body = t.api.callTip(t.entry, overload: t.overload)
        guard t.entry.overloads.count > 1 else { return (body, 0) }
        let prefix = "\u{1}\(t.overload + 1) of \(t.entry.overloads.count)\u{2}"
        return (prefix + body, prefix.utf8.count)
    }

    private func drawTip(at pos: Int? = nil) {
        guard let t = tip else { return }
        let (text, _) = tipText(t)
        let at = pos ?? editor.send(SCI_CALLTIPPOSSTART)
        editor.send(SCI_CALLTIPSHOW, at, string: text)
        updateTipHighlight()
    }

    private func updateTipHighlight() {
        guard let t = tip else { return }
        let e = editor
        let pos = e.currentPos
        if pos <= t.open || e.send(SCI_CALLTIPACTIVE) == 0 { cancelTip(); return }
        // Which parameter the caret is in: separators at depth 0 since the opening bracket.
        let typed = e.textRange(t.open + 1..<pos)
        var d = 0, index = 0
        for ch in typed {
            if ch == t.api.startFunc { d += 1 } else if ch == t.api.stopFunc { d -= 1 } else if ch == t.api.separator && d == 0 { index += 1 }
        }
        if d < 0 { cancelTip(); return }
        let params = t.entry.overloads[t.overload].params
        let (text, _) = tipText(t)
        guard params.indices.contains(index), let openRange = text.range(of: String(t.api.startFunc)) else { e.send(SCI_CALLTIPSETHLT, 0, 0); return }
        var search = openRange.upperBound
        var range: Range<String.Index>?
        for (i, p) in params.enumerated() {
            guard let r = text.range(of: p, range: search..<text.endIndex) else { break }
            if i == index { range = r; break }
            search = r.upperBound
        }
        guard let r = range else { return }
        let s = text.utf8.distance(from: text.startIndex, to: r.lowerBound), l = text.utf8.distance(from: r.lowerBound, to: r.upperBound)
        e.send(SCI_CALLTIPSETHLT, s, s + l)
    }

    func cancelTip() { tip = nil; editor.send(SCI_CALLTIPCANCEL) }

    /// SCN_CALLTIPCLICK: 1 = up arrow (previous overload), 2 = down arrow (next).
    func tipClicked(_ position: Int) {
        if position == 1 { cycleTip(-1) } else if position == 2 { cycleTip(1) }
    }

    func cycleTip(_ delta: Int) {
        guard var t = tip, t.entry.overloads.count > 1 else { return }
        t.overload = (t.overload + delta + t.entry.overloads.count) % t.entry.overloads.count
        tip = t
        drawTip()
    }

    /// Edit › Auto-Completion › Function Parameters Hint: the tip for the call the caret is inside.
    func showParameterHint() {
        guard let lang = language else { return }
        let a = api(for: lang)
        let e = editor
        let pos = e.currentPos
        let lineStart = e.send(SCI_POSITIONFROMLINE, max(0, e.send(SCI_LINEFROMPOSITION, pos) - 10))
        let text = Array(e.textRange(lineStart..<pos).utf8)
        let open = UInt8(String(a.startFunc).utf8.first ?? 40), close = UInt8(String(a.stopFunc).utf8.first ?? 41)
        var d = 0, i = text.count - 1
        while i >= 0 {
            if text[i] == close { d += 1 } else if text[i] == open { if d == 0 { break }; d -= 1 }
            i -= 1
        }
        guard i >= 0 else { return }
        showTip(openAt: lineStart + i, api: a)
    }

    // MARK: Keys

    /// Tab/Enter accept the list only when allowed; ⌥↑ / ⌥↓ step through call-tip overloads.
    private func keyDown(_ ev: NSEvent) -> NSEvent? {
        guard ev.window === main.window, main.editorHasFocus else { return ev }
        let e = editor
        if e.send(SCI_AUTOCACTIVE) != 0 {
            if ev.keyCode == 48 && !settings.insertWithTab { e.send(SCI_AUTOCCANCEL) }
            if (ev.keyCode == 36 || ev.keyCode == 76) && !settings.insertWithEnter { e.send(SCI_AUTOCCANCEL) }
        }
        if tip != nil, e.send(SCI_CALLTIPACTIVE) != 0, ev.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.option, .numericPad] || ev.modifierFlags.contains(.option),
           ev.keyCode == 126 || ev.keyCode == 125 {
            cycleTip(ev.keyCode == 126 ? -1 : 1)
            return nil
        }
        main.columnToMultiEdit(keyCode: ev.keyCode, modifiers: ev.modifierFlags)
        return ev
    }
}

extension MainWindowController {
    /// Editing 2 › Enable Column Selection to Multi-Editing: in a column selection, arrows, Home, End, Return and
    /// Backspace first turn its rows into separate carets (in the order the column was made); Escape keeps only the
    /// main caret. Option-arrows still extend the column. The key then does its usual work.
    func columnToMultiEdit(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        let e = editor
        let mode = e.send(SCI_GETSELECTIONMODE)
        guard settings.multiEditing, settings.columnToMultiEditing,
              mode == Int(SC_SEL_RECTANGLE) || mode == Int(SC_SEL_THIN) else { return }
        switch keyCode {
        case 123, 124, 125, 126, 115, 119, 36, 76, 51:
            guard !modifiers.contains(.option) else { return }
            // The second call drops the selection left over from the column (Scintilla's advice).
            e.send(SCI_SETSELECTIONMODE, Int(SC_SEL_STREAM))
            e.send(SCI_SETSELECTIONMODE, Int(SC_SEL_STREAM))
        case 53:
            let caret = e.send(SCI_GETSELECTIONNCARET, e.send(SCI_GETMAINSELECTION))
            e.send(SCI_SETSELECTION, caret, caret)
            e.send(SCI_SETSELECTIONMODE, Int(SC_SEL_STREAM))
        default: break
        }
    }
}

// MARK: - Menu actions

extension MainWindowController {
    @objc func functionCompletion(_ s: Any?) { completion.complete(functions: true) }
    @objc func wordCompletion(_ s: Any?) { completion.complete(functions: false) }
    @objc func parameterHint(_ s: Any?) { completion.showParameterHint() }
    @objc func previousParameterHint(_ s: Any?) { completion.cycleTip(-1) }
    @objc func nextParameterHint(_ s: Any?) { completion.cycleTip(1) }
    @objc func pathCompletion(_ s: Any?) { completion.completePath() }

    /// ⌘-double-click selects the text between the Delimiter page's characters (one line unless multi-line is on).
    func selectBetweenDelimiters(at pos: Int) {
        let open = Array(settings.delimiterOpen.utf8).first ?? 40, close = Array(settings.delimiterClose.utf8).first ?? 41
        let e = editor
        let line = e.send(SCI_LINEFROMPOSITION, pos)
        let lo = settings.delimiterMultiLine ? 0 : e.send(SCI_POSITIONFROMLINE, line)
        let hi = settings.delimiterMultiLine ? e.send(SCI_GETLENGTH) : e.send(SCI_GETLINEENDPOSITION, line)
        var a = pos - 1
        while a >= lo && UInt8(truncatingIfNeeded: e.send(SCI_GETCHARAT, a)) != open { a -= 1 }
        var b = pos
        while b < hi && UInt8(truncatingIfNeeded: e.send(SCI_GETCHARAT, b)) != close { b += 1 }
        guard a >= lo, b < hi else { return }
        e.send(SCI_SETSEL, a + 1, b)
    }
}

// MARK: - Editor context menu

/// The editor's right-click menu; "Copy link" appears when a URL is under the pointer.
final class EditorContextMenu: NSObject, NSMenuDelegate {
    unowned let main: MainWindowController
    let menu = NSMenu()
    private var link: String?

    init(main: MainWindowController) {
        self.main = main
        super.init()
        menu.delegate = self
        menu.autoenablesItems = true
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let e = main.editor
        link = nil
        if let ev = NSApp.currentEvent, ev.window === main.window, let line = bookmarkMarginLine(at: ev.locationInWindow) {
            // Right-click in the bookmark margin: the Bookmark menu, acting on the clicked line.
            e.send(SCI_GOTOLINE, line)
            menu.removeAllItems()
            MenuBuilder.fillBookmarkMenu(menu)
            return
        }
        if let ev = NSApp.currentEvent, ev.window === main.window {
            // Scintilla's text area is the scroll view's document; positions are relative to the text view's origin.
            let content = e.scrollView.contentView
            let p = content.convert(ev.locationInWindow, from: nil)
            let pos = e.send(SCI_POSITIONFROMPOINTCLOSE, Int(p.x - content.bounds.origin.x), Int(p.y - content.bounds.origin.y))
            if pos >= 0 {
                let r = e.selectionRange
                if !main.settings.keepSelectionOnRightClick && !(r.lowerBound <= pos && pos <= r.upperBound && !r.isEmpty) { e.send(SCI_GOTOPOS, pos) }
                link = url(at: pos)
            }
        }
        rebuild()
    }

    /// The line under a window point when the point is in the bookmark margin (Scintilla's margins are the scroll
    /// view's vertical ruler), else nil.
    func bookmarkMarginLine(at windowPoint: NSPoint) -> Int? {
        let e = main.editor
        guard let ruler = e.scrollView.verticalRulerView, !ruler.isHiddenOrHasHiddenAncestor else { return nil }
        let p = ruler.convert(windowPoint, from: nil)
        guard ruler.bounds.contains(p) else { return nil }
        let start = e.send(SCI_GETMARGINWIDTHN, 0), width = e.send(SCI_GETMARGINWIDTHN, 1)
        guard width > 0, CGFloat(start) <= p.x, p.x < CGFloat(start + width) else { return nil }
        let content = e.scrollView.contentView
        let y = content.convert(windowPoint, from: nil).y - content.bounds.origin.y
        let line = e.send(SCI_LINEFROMPOSITION, e.send(SCI_POSITIONFROMPOINT, 0, Int(y)))
        return line
    }

    /// The URL around a position, if the text there looks like one.
    private func url(at pos: Int) -> String? {
        let e = main.editor
        let line = e.send(SCI_LINEFROMPOSITION, pos)
        let start = e.send(SCI_POSITIONFROMLINE, line)
        let text = e.textRange(start..<e.send(SCI_GETLINEENDPOSITION, line))
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let offset = e.textRange(start..<pos).utf16.count
        for m in det.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
        where m.range.location <= offset && offset < m.range.location + m.range.length {
            let s = (text as NSString).substring(with: m.range)
            if s.contains("://") || s.hasPrefix("mailto:") { return s }
        }
        return nil
    }

    private func rebuild() {
        menu.removeAllItems()
        if link != nil {
            let i = menu.addItem(withTitle: L("Copy Link"), action: #selector(copyLink(_:)), keyEquivalent: ""); i.target = self
            menu.addItem(.separator())
        }
        // The user's contextMenu.xml when there is one (row 83@5), else the built-in layout (row 86@5).
        let file = ContextMenus.load(.editor) ?? ContextMenus.defaultEditor
        ContextMenus.build(file, into: menu, commands: Shortcuts.menuCommands(NSApp.mainMenu), table: ContextMenus.nppTable, target: main)
    }

    @objc func copyLink(_ s: Any?) { main.copyString(link) }
}
