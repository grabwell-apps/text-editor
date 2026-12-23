import AppKit
import ScintillaKit
import EditorCore

/// A piece of the document with its syntax styles, read from an editor view: the source for printing and for the
/// HTML / RTF export (the original's NppExport plugin, built in).
struct StyledText {
    struct Style: Equatable {
        var fore: NSColor, back: NSColor
        var bold = false, italic = false, underline = false
        var font: String, size: CGFloat
        func nsFont() -> NSFont {
            var f = NSFont(name: font, size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
            let m = NSFontManager.shared
            if bold { f = m.convert(f, toHaveTrait: .boldFontMask) }
            if italic { f = m.convert(f, toHaveTrait: .italicFontMask) }
            return f
        }
    }

    var text = ""
    /// Style runs over `text`, in UTF-16 offsets.
    var runs: [(range: NSRange, style: Int)] = []
    var styles: [Int: Style] = [:]
    var base: Style
    var lineNumberStyle: Style
    /// The document line `text` starts on (0-based).
    var firstLine = 0
    var tabWidth = 4

    /// Reads `range` (bytes) from a view, styling it first.
    static func capture(_ v: ScintillaView, range: Range<Int>, tabWidth: Int) -> StyledText {
        v.send(SCI_COLOURISE, range.lowerBound, range.upperBound)
        let lo = range.lowerBound, hi = range.upperBound
        var bytes = [UInt8](repeating: 0, count: 2 * (hi - lo) + 2)
        bytes.withUnsafeMutableBufferPointer { p in
            var tr = Sci_TextRangeFull(chrg: Sci_CharacterRangeFull(cpMin: lo, cpMax: hi), lpstrText: UnsafeMutableRawPointer(p.baseAddress!).assumingMemoryBound(to: CChar.self))
            _ = withUnsafeMutablePointer(to: &tr) { v.send(SCI_GETSTYLEDTEXTFULL, 0, Int(bitPattern: $0)) }
        }
        var st = StyledText(base: style(v, Int(STYLE_DEFAULT)), lineNumberStyle: style(v, Int(STYLE_LINENUMBER)))
        st.firstLine = v.send(SCI_LINEFROMPOSITION, lo)
        st.tabWidth = tabWidth
        // Decode UTF-8, noting each character's style.
        var scalars = String.UnicodeScalarView()
        var utf16 = 0, i = 0, n = hi - lo
        var runStart = 0, runStyle = -1
        while i < n {
            let b0 = bytes[2 * i]
            let len = b0 < 0x80 ? 1 : b0 >> 5 == 0x6 ? 2 : b0 >> 4 == 0xE ? 3 : b0 >> 3 == 0x1E ? 4 : 1
            var value = UInt32(len == 1 ? b0 : len == 2 ? b0 & 0x1F : len == 3 ? b0 & 0x0F : b0 & 0x07)
            var ok = len == 1 ? b0 < 0x80 : i + len <= n
            if ok { for k in 1..<max(1, len) { let b = bytes[2 * (i + k)]; if b >> 6 != 2 { ok = false; break }; value = value << 6 | UInt32(b & 0x3F) } }
            let scalar = ok ? (UnicodeScalar(value) ?? "\u{FFFD}") : "\u{FFFD}"
            let s = Int(bytes[2 * i + 1])
            if s != runStyle {
                if runStyle >= 0 { st.runs.append((NSRange(location: runStart, length: utf16 - runStart), runStyle)) }
                runStart = utf16; runStyle = s
            }
            scalars.append(scalar)
            utf16 += scalar.utf16.count
            i += ok ? len : 1
        }
        if runStyle >= 0 { st.runs.append((NSRange(location: runStart, length: utf16 - runStart), runStyle)) }
        st.text = String(scalars)
        for s in Set(st.runs.map(\.style)) { st.styles[s] = style(v, s) }
        return st
    }

    static func color(_ bgr: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(bgr & 0xFF) / 255, green: CGFloat(bgr >> 8 & 0xFF) / 255, blue: CGFloat(bgr >> 16 & 0xFF) / 255, alpha: 1)
    }

    static func style(_ v: ScintillaView, _ s: Int) -> Style {
        var buf = [CChar](repeating: 0, count: 256)
        _ = buf.withUnsafeMutableBufferPointer { v.send(SCI_STYLEGETFONT, s, Int(bitPattern: $0.baseAddress)) }
        let name = String(cString: buf)
        return Style(fore: color(v.send(SCI_STYLEGETFORE, s)), back: color(v.send(SCI_STYLEGETBACK, s)),
                     bold: v.send(SCI_STYLEGETBOLD, s) != 0, italic: v.send(SCI_STYLEGETITALIC, s) != 0,
                     underline: v.send(SCI_STYLEGETUNDERLINE, s) != 0,
                     font: name.isEmpty ? EditorLook.fontName : name, size: CGFloat(v.send(SCI_STYLEGETSIZEFRACTIONAL, s)) / 100)
    }

    // MARK: Colour modes (Preferences › Print)

    enum ColorMode: Int { case wysiwyg, invert, blackOnWhite, noBackground }

    static func adjust(_ c: NSColor, _ mode: ColorMode, back: Bool) -> NSColor? {
        switch mode {
        case .wysiwyg: return c
        case .invert:
            let s = c.usingColorSpace(.sRGB) ?? c
            return NSColor(hue: s.hueComponent, saturation: s.saturationComponent, brightness: 1 - s.brightnessComponent, alpha: 1)
        case .blackOnWhite: return back ? nil : .black
        case .noBackground: return back ? nil : c
        }
    }

    /// The text as an attributed string (fonts, colours per mode, tab stops).
    func attributed(mode: ColorMode = .wysiwyg) -> NSAttributedString {
        let out = NSMutableAttributedString(string: text)
        let para = NSMutableParagraphStyle()
        let space = (" " as NSString).size(withAttributes: [.font: base.nsFont()]).width
        para.tabStops = []
        para.defaultTabInterval = space * CGFloat(max(1, tabWidth))
        para.lineBreakMode = .byWordWrapping
        out.addAttributes([.font: base.nsFont(), .paragraphStyle: para], range: NSRange(location: 0, length: out.length))
        for r in runs {
            let s = styles[r.style] ?? base
            var a: [NSAttributedString.Key: Any] = [.font: s.nsFont()]
            if let f = Self.adjust(s.fore, mode, back: false) { a[.foregroundColor] = f }
            if let b = Self.adjust(s.back, mode, back: true) { a[.backgroundColor] = b }
            if s.underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            out.addAttributes(a, range: r.range)
        }
        return out
    }

    // MARK: Export

    func rtf() -> Data? {
        let a = attributed()
        return try? a.data(from: NSRange(location: 0, length: a.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }

    static func hex(_ c: NSColor) -> String {
        let s = c.usingColorSpace(.sRGB) ?? c
        return String(format: "#%02X%02X%02X", Int((s.redComponent * 255).rounded()), Int((s.greenComponent * 255).rounded()), Int((s.blueComponent * 255).rounded()))
    }

    static func escape(_ s: Substring) -> String {
        var o = ""
        for ch in s { switch ch { case "&": o += "&amp;"; case "<": o += "&lt;"; case ">": o += "&gt;"; case "\"": o += "&quot;"; default: o.append(ch) } }
        return o
    }

    /// A standalone HTML page: one CSS class per style used, the text in a pre-formatted block.
    func html(title: String) -> String {
        func css(_ s: Style, defaults: Bool) -> String {
            var p = ["color: \(Self.hex(s.fore))", "background: \(Self.hex(s.back))"]
            if s.bold { p.append("font-weight: bold") }
            if s.italic { p.append("font-style: italic") }
            if s.underline { p.append("text-decoration: underline") }
            if defaults || s.font != base.font { p.append("font-family: '\(s.font)', monospace") }
            if defaults || s.size != base.size { p.append("font-size: \(Int(s.size))pt") }
            return p.joined(separator: "; ")
        }
        var head = "<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"UTF-8\">\n<title>\(Self.escape(Substring(title)))</title>\n<style>\n"
        head += "pre { margin: 0; tab-size: \(tabWidth); -moz-tab-size: \(tabWidth); white-space: pre; \(css(base, defaults: true)); }\n"
        for (n, s) in styles.sorted(by: { $0.key < $1.key }) { head += ".s\(n) { \(css(s, defaults: false)); }\n" }
        head += "</style>\n</head>\n<body>\n<pre>"
        let ns = text as NSString
        var body = ""
        for r in runs { body += "<span class=\"s\(r.style)\">" + Self.escape(Substring(ns.substring(with: r.range))) + "</span>" }
        return head + body + "</pre>\n</body>\n</html>\n"
    }
}

// MARK: - Print view

/// Lays the styled text out on pages (margins, header and footer, line numbers, form-feed breaks) and draws one page
/// at a time for NSPrintOperation.
final class PrintView: NSView {
    struct Line { var range: NSRange; var number: Int?; var pageBreakAfter = false }
    let styled: StyledText
    let settings: EditorSettings
    let docName: String, docPath: String?
    let paper: NSSize
    let margins: NSEdgeInsets
    private let body: NSAttributedString
    private(set) var pages: [[Line]] = []
    private var lineHeight: CGFloat = 14
    private var gutter: CGFloat = 0
    private let headerFont: NSFont, footerFont: NSFont
    private var headerHeight: CGFloat = 0, footerHeight: CGFloat = 0
    private let mode: StyledText.ColorMode

    override var isFlipped: Bool { true }

    init(styled: StyledText, settings: EditorSettings, name: String, path: String?, printInfo: NSPrintInfo) {
        self.styled = styled; self.settings = settings; docName = name; docPath = path
        paper = printInfo.paperSize
        let mm: CGFloat = 72 / 25.4
        let m = settings.printMargins
        // The printer's own unprintable edges plus the margins set in Preferences › Print.
        let imageable = printInfo.imageablePageBounds
        let edge = NSEdgeInsets(top: max(0, paper.height - imageable.maxY), left: max(0, imageable.minX),
                                bottom: max(0, imageable.minY), right: max(0, paper.width - imageable.maxX))
        margins = NSEdgeInsets(top: edge.top + CGFloat(m[1]) * mm, left: edge.left + CGFloat(m[0]) * mm,
                               bottom: edge.bottom + CGFloat(m[3]) * mm, right: edge.right + CGFloat(m[2]) * mm)
        mode = StyledText.ColorMode(rawValue: settings.printColorMode) ?? .noBackground
        body = styled.attributed(mode: mode)
        func hf(_ name: String, _ size: Int, _ bold: Bool, _ italic: Bool) -> NSFont {
            var s = styled.base; s.font = name.isEmpty ? s.font : name; s.size = size > 0 ? CGFloat(size) : max(8, s.size - 1)
            s.bold = bold; s.italic = italic
            return s.nsFont()
        }
        headerFont = hf(settings.printHeaderFont, settings.printHeaderSize, settings.printHeaderBold, settings.printHeaderItalic)
        footerFont = hf(settings.printFooterFont, settings.printFooterSize, settings.printFooterBold, settings.printFooterItalic)
        super.init(frame: .zero)
        paginate()
        frame = NSRect(x: 0, y: 0, width: paper.width, height: paper.height * CGFloat(max(1, pages.count)))
    }
    required init?(coder: NSCoder) { fatalError() }

    private var bodyRect: NSRect {
        NSRect(x: margins.left, y: margins.top + headerHeight, width: paper.width - margins.left - margins.right,
               height: paper.height - margins.top - margins.bottom - headerHeight - footerHeight)
    }

    private func paginate() {
        let lm = NSLayoutManager()
        var fonts = Set(styled.styles.values.map { $0.nsFont() }); fonts.insert(styled.base.nsFont())
        lineHeight = fonts.map { lm.defaultLineHeight(for: $0) }.max() ?? 14
        if settings.printHeader.contains(where: { !$0.isEmpty }) { headerHeight = lm.defaultLineHeight(for: headerFont) + 8 }
        if settings.printFooter.contains(where: { !$0.isEmpty }) { footerHeight = lm.defaultLineHeight(for: footerFont) + 8 }
        if settings.printLineNumbers {
            let last = styled.firstLine + styled.text.reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
            gutter = (String(last) as NSString).size(withAttributes: [.font: styled.base.nsFont()]).width + 12
        }
        let width = max(40, bodyRect.width - gutter)
        let perPage = max(1, Int(bodyRect.height / lineHeight))
        let typesetter = CTTypesetterCreateWithAttributedString(body)
        let ns = body.string as NSString
        var lines: [Line] = []
        var start = 0, number = styled.firstLine + 1
        while start <= ns.length {
            // One document line (without its line ending).
            var end = start
            while end < ns.length, ns.character(at: end) != 10, ns.character(at: end) != 13 { end += 1 }
            var segStart = start
            var first = true
            // Form feeds start a new page when that option is on.
            let segments: [NSRange] = {
                guard settings.printFormFeedBreaks else { return [NSRange(location: start, length: end - start)] }
                var out: [NSRange] = [], s = start
                for k in start..<end where ns.character(at: k) == 12 { out.append(NSRange(location: s, length: k - s)); s = k + 1 }
                out.append(NSRange(location: s, length: end - s))
                return out
            }()
            for (si, seg) in segments.enumerated() {
                segStart = seg.location
                if seg.length == 0 { lines.append(Line(range: seg, number: first ? number : nil)) }
                while segStart < NSMaxRange(seg) {
                    var count = CTTypesetterSuggestLineBreak(typesetter, segStart, Double(width))
                    count = max(1, min(count, NSMaxRange(seg) - segStart))
                    lines.append(Line(range: NSRange(location: segStart, length: count), number: first ? number : nil))
                    first = false
                    segStart += count
                }
                first = false
                if si < segments.count - 1 { lines[lines.count - 1].pageBreakAfter = true }
            }
            if end >= ns.length { break }
            start = end + (ns.character(at: end) == 13 && end + 1 < ns.length && ns.character(at: end + 1) == 10 ? 2 : 1)
            number += 1
            if start == ns.length { break }
        }
        var page: [Line] = []
        for l in lines {
            page.append(l)
            if page.count >= perPage || l.pageBreakAfter { pages.append(page); page = [] }
        }
        if !page.isEmpty || pages.isEmpty { pages.append(page) }
    }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1, length: pages.count); return true
    }
    override func rectForPage(_ page: Int) -> NSRect {
        NSRect(x: 0, y: CGFloat(page - 1) * paper.height, width: paper.width, height: paper.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let index = Int(dirtyRect.midY / paper.height)
        guard pages.indices.contains(index) else { return }
        let top = CGFloat(index) * paper.height
        let b = bodyRect.offsetBy(dx: 0, dy: top)
        var y = b.minY
        let numberAttrs: [NSAttributedString.Key: Any] = [.font: styled.base.nsFont(),
            .foregroundColor: StyledText.adjust(styled.lineNumberStyle.fore, mode == .wysiwyg ? .noBackground : mode, back: false) ?? NSColor.gray]
        for l in pages[index] {
            if let n = l.number {
                let s = String(n) as NSString
                let w = s.size(withAttributes: numberAttrs).width
                s.draw(at: NSPoint(x: b.minX + gutter - 12 - w, y: y), withAttributes: numberAttrs)
            }
            if l.range.length > 0 {
                let part = body.attributedSubstring(from: l.range)
                part.draw(with: NSRect(x: b.minX + gutter, y: y, width: b.width - gutter + 200, height: lineHeight),
                          options: [.usesLineFragmentOrigin], context: nil)
            }
            y += lineHeight
        }
        drawBand(settings.printHeader, font: headerFont, y: top + margins.top, page: index + 1, header: true)
        drawBand(settings.printFooter, font: footerFont, y: top + paper.height - margins.bottom - footerHeight, page: index + 1, header: false)
    }

    /// Header or footer: left, middle and right parts with their variables, and a thin rule towards the text.
    private func drawBand(_ parts: [String], font: NSFont, y: CGFloat, page: Int, header: Bool) {
        guard parts.contains(where: { !$0.isEmpty }) else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let left = margins.left, right = paper.width - margins.right
        let textY = header ? y : y + 8
        for (i, raw) in parts.prefix(3).enumerated() where !raw.isEmpty {
            let s = PrintVariables.expand(raw, path: docPath, name: docName, page: page) as NSString
            let w = s.size(withAttributes: attrs).width
            let x = i == 0 ? left : i == 1 ? (left + right - w) / 2 : right - w
            s.draw(at: NSPoint(x: x, y: textY), withAttributes: attrs)
        }
        NSColor.gray.setStroke()
        let ruleY = header ? y + headerHeight - 4 : y + 3
        let p = NSBezierPath(); p.move(to: NSPoint(x: left, y: ruleY)); p.line(to: NSPoint(x: right, y: ruleY)); p.lineWidth = 0.5; p.stroke()
    }
}

// MARK: - Commands

extension MainWindowController {
    /// The printable text: the selection when there is one, else the whole document.
    func printView(for doc: EditorDocument, info: NSPrintInfo, selectionOnly: Bool = true) -> PrintView {
        let styled: StyledText = withView(doc) { v in
            let r = v.selectionRange
            let range = selectionOnly && !r.isEmpty && v.send(SCI_GETSELECTIONS) == 1 ? r : 0..<v.send(SCI_GETLENGTH)
            return StyledText.capture(v, range: range, tabWidth: v.send(SCI_GETTABWIDTH))
        }
        return PrintView(styled: styled, settings: settings, name: doc.displayName, path: doc.url?.path, printInfo: info)
    }

    /// Prints a document; `panel` false prints at once with the default settings (Print Now, -quickPrint).
    @discardableResult
    func printDocument(_ doc: EditorDocument, panel: Bool, info: NSPrintInfo = NSPrintInfo.shared.copy() as! NSPrintInfo) -> Bool {
        info.topMargin = 0; info.bottomMargin = 0; info.leftMargin = 0; info.rightMargin = 0
        info.horizontalPagination = .clip; info.verticalPagination = .automatic
        let v = printView(for: doc, info: info)
        let op = NSPrintOperation(view: v, printInfo: info)
        op.jobTitle = doc.displayName
        op.showsPrintPanel = panel
        op.showsProgressPanel = panel
        if panel { op.printPanel.options.insert([.showsPageSetupAccessory, .showsPreview]) }
        let ok = op.run()
        if !ok && !panel { alert(L("Cannot start printer document.")) }
        return ok
    }

    @objc func printAction(_ s: Any?) { if let t = target(s) { printDocument(t.doc, panel: true) } }
    @objc func printNowAction(_ s: Any?) { if let t = target(s) { printDocument(t.doc, panel: false) } }
    @objc func pageSetupAction(_ s: Any?) { NSPageLayout().runModal(with: NSPrintInfo.shared) }

    // MARK: Export (NppExport)

    func styledForExport(_ doc: EditorDocument, selectionOnly: Bool) -> StyledText {
        withView(doc) { v in
            let r = v.selectionRange
            let range = selectionOnly && !r.isEmpty ? r : 0..<v.send(SCI_GETLENGTH)
            return StyledText.capture(v, range: range, tabWidth: v.send(SCI_GETTABWIDTH))
        }
    }

    /// The pasteboard the Copy … commands write to (self-tests use a private one).
    static var exportPasteboard = NSPasteboard.general

    @objc func exportHTML(_ s: Any?) { export(as: "html") }
    @objc func exportRTF(_ s: Any?) { export(as: "rtf") }

    private func export(as kind: String) {
        guard let doc = current, let w = window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [kind == "html" ? .html : .rtf]
        panel.nameFieldStringValue = (doc.displayName as NSString).deletingPathExtension + "." + kind
        panel.beginSheetModal(for: w) { [weak self] r in
            guard r == .OK, let url = panel.url, let self else { return }
            if !self.writeExport(doc, kind: kind, to: url) { self.alert(L("Failed to write the file."), info: url.path) }
        }
    }

    func writeExport(_ doc: EditorDocument, kind: String, to url: URL) -> Bool {
        let st = styledForExport(doc, selectionOnly: false)
        let data = kind == "html" ? st.html(title: doc.displayName).data(using: .utf8) : st.rtf()
        guard let data else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    /// Copy as RTF / HTML / all formats (tag 0, 1, 2): the selection, or the whole document; plain text goes along.
    @objc func copyStyled(_ s: Any?) {
        guard let doc = current else { return }
        let tag = (s as? NSMenuItem)?.tag ?? 2
        let st = styledForExport(doc, selectionOnly: true)
        let pb = Self.exportPasteboard
        pb.clearContents()
        var ok = pb.setString(st.text, forType: .string)
        if tag != 1, let rtf = st.rtf() { ok = pb.setData(rtf, forType: .rtf) && ok }
        if tag != 0 { ok = pb.setString(st.html(title: doc.displayName), forType: .html) && ok }
        if !ok { alert(L("Failed to copy to the clipboard.")) }
    }
}
