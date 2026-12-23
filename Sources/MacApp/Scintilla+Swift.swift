import AppKit
import ScintillaKit
import Lexilla

/// Small Swift layer over Scintilla's message interface.
extension ScintillaView {
    /// Gives the editor the keyboard focus. The text view inside takes the keys: NSWindow lets the ScintillaView itself
    /// become first responder too, but then typing goes nowhere.
    @discardableResult
    func takeFocus() -> Bool { window?.makeFirstResponder(content()) ?? false }

    /// Scintilla sizes its text view to the scroll width, which here grows with the longest line drawn (width tracking
    /// from 1). A click to the right of that width lands on the clip view behind it and does nothing, so the scroll
    /// width is kept at least as wide as the visible area; longer lines still widen it (and bring a scroll bar).
    func keepFullWidth() {
        guard let clip = scrollView?.contentView else { return }
        clip.postsFrameChangedNotifications = true
        var fitted = 0
        let fit = { [weak self] in
            guard let self else { return }
            let visible = max(1, Int(clip.bounds.width))
            let current = self.send(SCI_GETSCROLLWIDTH)
            // Grow to the visible width; shrink with the window only if the width is still the one set here.
            if current < visible || current == fitted {
                self.send(SCI_SETSCROLLWIDTH, visible)
                fitted = visible
            }
        }
        NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: clip, queue: .main) { _ in fit() }
        fit()
    }

    /// The keyboard focus is in this editor.
    var hasFocus: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: content()) == true }

    @discardableResult
    func send(_ m: Int32, _ w: Int = 0, _ l: Int = 0) -> Int {
        Int(message(UInt32(m), wParam: UInt(bitPattern: w), lParam: l))
    }

    @discardableResult
    func send(_ m: Int32, _ w: Int = 0, string: String) -> Int {
        string.withCString { send(m, w, Int(bitPattern: $0)) }
    }

    /// A string wParam with a string or integer lParam (representations).
    @discardableResult
    func send(_ m: Int32, key w: String, string l: String) -> Int {
        w.withCString { a in l.withCString { b in send(m, Int(bitPattern: a), Int(bitPattern: b)) } }
    }
    @discardableResult
    func send(_ m: Int32, key w: String, _ l: Int = 0) -> Int {
        w.withCString { send(m, Int(bitPattern: $0), l) }
    }

    func setLexerProperty(_ key: String, _ value: String) {
        key.withCString { k in value.withCString { v in _ = send(SCI_SETPROPERTY, Int(bitPattern: k), Int(bitPattern: v)) } }
    }

    /// The document's bytes (UTF-8; the app edits every document as UTF-8).
    var utf8Data: Data {
        let length = send(SCI_GETLENGTH)
        guard length > 0, let p = UnsafeRawPointer(bitPattern: send(SCI_GETCHARACTERPOINTER)) else { return Data() }
        return Data(bytes: p, count: length)
    }

    var text: String { String(decoding: utf8Data, as: UTF8.self) }

    /// Replaces the whole text without an undo step (used for loading).
    func load(utf8 data: Data) {
        send(SCI_SETCHANGEHISTORY, 0)
        send(SCI_SETUNDOCOLLECTION, 0)
        send(SCI_CLEARALL)
        data.withUnsafeBytes { raw in
            if let base = raw.baseAddress { _ = send(SCI_APPENDTEXT, raw.count, Int(bitPattern: base)) }
        }
        send(SCI_SETUNDOCOLLECTION, 1)
        send(SCI_EMPTYUNDOBUFFER)
        enableChangeHistory()
    }

    /// Change History margin marks (modified / saved / reverted); can only start with an empty undo history.
    /// Shown in the margin, in the text, both, or not at all (Margins/Border/Edge › Change History).
    func enableChangeHistory() {
        let s = AppState.shared.settings
        guard s.changeHistoryInMargin || s.changeHistoryInText else { send(SCI_SETCHANGEHISTORY, Int(SC_CHANGE_HISTORY_DISABLED)); return }
        send(SCI_SETCHANGEHISTORY, Int(SC_CHANGE_HISTORY_ENABLED) | (s.changeHistoryInMargin ? Int(SC_CHANGE_HISTORY_MARKERS) : 0)
             | (s.changeHistoryInText ? Int(SC_CHANGE_HISTORY_INDICATORS) : 0))
    }

    /// Runs `body` over the document's bytes. The pointer stays valid only until the next edit.
    func withBytes<T>(_ body: (UnsafeRawBufferPointer) throws -> T) rethrows -> T {
        let length = send(SCI_GETLENGTH)
        guard length > 0, let p = UnsafeRawPointer(bitPattern: send(SCI_GETCHARACTERPOINTER)) else {
            return try body(UnsafeRawBufferPointer(start: nil, count: 0))
        }
        return try body(UnsafeRawBufferPointer(start: p, count: length))
    }

    func replaceRange(_ r: Range<Int>, with bytes: [UInt8]) {
        send(SCI_SETTARGETRANGE, r.lowerBound, r.upperBound)
        bytes.withUnsafeBufferPointer { p in
            if let base = p.baseAddress { _ = send(SCI_REPLACETARGET, p.count, Int(bitPattern: base)) }
            else { _ = "".withCString { send(SCI_REPLACETARGET, 0, Int(bitPattern: $0)) } }
        }
    }

    func textRange(_ r: Range<Int>) -> String {
        withBytes { buf in
            let lo = max(0, min(r.lowerBound, buf.count)), hi = max(lo, min(r.upperBound, buf.count))
            return String(decoding: UnsafeRawBufferPointer(rebasing: buf[lo..<hi]), as: UTF8.self)
        }
    }

    var selectionRange: Range<Int> { send(SCI_GETSELECTIONSTART)..<send(SCI_GETSELECTIONEND) }

    /// The word around the caret (Scintilla's word characters), or nil in white space.
    func wordAtCaret() -> Range<Int>? {
        let pos = currentPos
        let s = send(SCI_WORDSTARTPOSITION, pos, 1), e = send(SCI_WORDENDPOSITION, pos, 1)
        return s < e ? s..<e : nil
    }

    /// Selects a range, unfolding and scrolling so that it's centred when it was off screen.
    func reveal(_ r: Range<Int>) {
        let line = send(SCI_LINEFROMPOSITION, r.lowerBound)
        send(SCI_ENSUREVISIBLE, line)
        let display = send(SCI_VISIBLEFROMDOCLINE, line)
        let first = send(SCI_GETFIRSTVISIBLELINE), onScreen = send(SCI_LINESONSCREEN)
        if display < first || display >= first + onScreen {
            send(SCI_SETFIRSTVISIBLELINE, max(0, display - onScreen / 2))
        }
        send(SCI_SETSEL, r.lowerBound, r.upperBound)
        send(SCI_SCROLLRANGE, r.lowerBound, r.upperBound)
    }

    func firstLine(maxBytes: Int = 512) -> String {
        let end = min(send(SCI_GETLINEENDPOSITION, 0), maxBytes)
        guard end > 0, let p = UnsafeRawPointer(bitPattern: send(SCI_GETCHARACTERPOINTER)) else { return "" }
        return String(decoding: Data(bytes: p, count: end), as: UTF8.self)
    }

    var currentPos: Int { send(SCI_GETCURRENTPOS) }
    var anchor: Int { send(SCI_GETANCHOR) }
    var lineCount: Int { send(SCI_GETLINECOUNT) }
    var isOvertype: Bool { send(SCI_GETOVERTYPE) != 0 }
}

/// Colour as Scintilla wants it: 0xBBGGRR, or 0xAABBGGRR for element colours.
extension NSColor {
    var sciBGR: Int {
        let c = usingColorSpace(.sRGB) ?? self
        return Int(c.redComponent * 255) | Int(c.greenComponent * 255) << 8 | Int(c.blueComponent * 255) << 16
    }
    var sciABGR: Int {
        let c = usingColorSpace(.sRGB) ?? self
        return sciBGR | Int(c.alphaComponent * 255) << 24
    }
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

// MARK: Bookmarks and folds kept with sessions and per tab

extension ScintillaView {
    /// Lines carrying a bookmark.
    var bookmarkedLines: [Int] {
        var out: [Int] = [], line = 0
        while true {
            let next = send(SCI_MARKERNEXT, line, 1 << Marker.bookmark)
            if next < 0 { break }
            out.append(next); line = next + 1
        }
        return out
    }

    /// Fold header lines that are folded (contracted).
    var contractedFolds: [Int] {
        var out: [Int] = [], line = 0
        while true {
            let next = send(SCI_CONTRACTEDFOLDNEXT, line)
            if next < 0 { break }
            out.append(next); line = next + 1
        }
        return out
    }

    /// Folds these header lines (after the lexer has worked out the fold levels up to them).
    func contract(_ lines: [Int]) {
        guard let last = lines.max() else { return }
        let count = send(SCI_GETLINECOUNT)
        send(SCI_COLOURISE, 0, last + 1 < count ? send(SCI_POSITIONFROMLINE, last + 1) : -1)
        for l in lines where l < count && send(SCI_GETFOLDLEVEL, l) & Int(SC_FOLDLEVELHEADERFLAG) != 0 && send(SCI_GETFOLDEXPANDED, l) != 0 {
            send(SCI_FOLDLINE, l, Int(SC_FOLDACTION_CONTRACT))
        }
    }
}
