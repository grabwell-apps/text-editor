import AppKit
import ScintillaKit
import EditorCore

extension Indic {
    static let tagMatch = 17, tagAttribute = 18, link = 19
}

/// Brace highlighting at the caret, Highlight Matching Tags and clickable links.
extension MainWindowController {
    static let tagLanguages: Set<String> = ["html", "xml", "php", "asp", "jsp", "xhtml", "svg"]

    /// After a caret move or an edit in the focused view.
    func updateMatching() {
        guard let doc = current else { return }
        let v = editor
        highlightBraces(v, allowed: !doc.isLarge || settings.largeFileAllowBraceMatch)
        highlightTags(v, doc)
    }

    private func highlightBraces(_ v: ScintillaView, allowed: Bool) {
        func isBrace(_ p: Int) -> Bool { p >= 0 && "()[]{}".utf8.contains(UInt8(truncatingIfNeeded: v.send(SCI_GETCHARAT, p))) }
        let caret = v.currentPos
        let p = !allowed ? -1 : isBrace(caret - 1) ? caret - 1 : isBrace(caret) ? caret : -1
        guard p >= 0 else { v.send(SCI_BRACEHIGHLIGHT, -1, -1); v.send(SCI_SETHIGHLIGHTGUIDE, 0); return }
        let m = v.send(SCI_BRACEMATCH, p, 0)
        if m < 0 {
            v.send(SCI_BRACEBADLIGHT, p)
            v.send(SCI_SETHIGHLIGHTGUIDE, 0)
        } else {
            v.send(SCI_BRACEHIGHLIGHT, p, m)
            if settings.showIndentGuide { v.send(SCI_SETHIGHLIGHTGUIDE, min(v.send(SCI_GETCOLUMN, p), v.send(SCI_GETCOLUMN, m))) }
        }
    }

    private func highlightTags(_ v: ScintillaView, _ doc: EditorDocument) {
        let len = v.send(SCI_GETLENGTH)
        for i in [Indic.tagMatch, Indic.tagAttribute] { v.send(SCI_SETINDICATORCURRENT, i); v.send(SCI_INDICATORCLEARRANGE, 0, len) }
        guard settings.matchTags, Self.tagLanguages.contains(doc.language.id), !doc.isLarge, len < 4 << 20 else { return }
        let caret = v.currentPos
        let result = v.withBytes {
            TagMatcher.match($0, caret: caret, html: doc.language.id != "xml", attributes: settings.matchTagAttributes, zones: settings.matchTagZones)
        }
        guard let result else { return }
        v.send(SCI_SETINDICATORCURRENT, Indic.tagMatch)
        for r in result.tags where !r.isEmpty { v.send(SCI_INDICATORFILLRANGE, r.lowerBound, r.count) }
        v.send(SCI_SETINDICATORCURRENT, Indic.tagAttribute)
        for r in result.attributes where !r.isEmpty { v.send(SCI_INDICATORFILLRANGE, r.lowerBound, r.count) }
    }

    /// Marks the links on the visible lines of a view (Cloud & Link › Clickable Link Settings).
    func updateLinks(_ p: EditorPane) {
        let v = p.editor
        v.send(SCI_SETINDICATORCURRENT, Indic.link)
        v.send(SCI_INDICATORCLEARRANGE, 0, v.send(SCI_GETLENGTH))
        guard settings.clickableLinks, let doc = p.current, !doc.isLarge || settings.largeFileAllowLinks else { return }
        let firstDisplay = v.send(SCI_GETFIRSTVISIBLELINE)
        let first = v.send(SCI_DOCLINEFROMVISIBLE, firstDisplay)
        let last = min(v.lineCount - 1, v.send(SCI_DOCLINEFROMVISIBLE, firstDisplay + v.send(SCI_LINESONSCREEN) + 1))
        let range = v.send(SCI_POSITIONFROMLINE, first)..<v.send(SCI_GETLINEENDPOSITION, last)
        let schemes = LinkScanner.schemes(custom: settings.linkSchemes)
        let links = v.withBytes { LinkScanner.links(in: $0, range: range, schemes: schemes) }
        v.send(SCI_SETINDICATORCURRENT, Indic.link)
        for r in links { v.send(SCI_INDICATORFILLRANGE, r.lowerBound, r.count) }
    }

    /// Double-click on a link opens it. Returns true when it did.
    func openLink(at pos: Int) -> Bool {
        let v = editor
        guard settings.clickableLinks, v.send(SCI_INDICATORVALUEAT, Indic.link, pos) != 0 else { return false }
        let start = v.send(SCI_INDICATORSTART, Indic.link, pos), end = v.send(SCI_INDICATOREND, Indic.link, pos)
        guard end > start, let url = LinkScanner.url(v.textRange(start..<end)) else { return false }
        SystemOpen.open(url)
        lastOpenedLink = url
        return true
    }
}
