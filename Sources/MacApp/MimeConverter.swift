import AppKit
import ScintillaKit
import EditorCore

/// Tools › MIME Tools and Tools › Converter: the original's two bundled plugins, built in. Each command replaces the
/// selected text with its result; a decoding error leaves the text alone and says why.
extension MainWindowController {
    var eolString: String {
        switch current?.lineEnding ?? .lf { case .crlf: return "\r\n"; case .cr: return "\r"; case .lf: return "\n" }
    }

    @objc func mimeTool(_ s: NSMenuItem) {
        let eol = eolString
        typealias T = TextCodecs
        let f: (String) throws -> String
        switch s.tag {
        case 0: f = { T.base64Encode($0, .plain, eol: eol) }
        case 1: f = { T.base64Encode($0, .padded, eol: eol) }
        case 2: f = { T.base64Encode($0, .unixEOL) }
        case 3: f = { T.base64Encode($0, .byLine) }
        case 4: f = { try T.base64Decode($0, .lenient) }
        case 5: f = { try T.base64Decode($0, .strict) }
        case 6: f = { try T.base64Decode($0, .byLine) }
        case 7: f = { T.quotedPrintableEncode($0) }
        case 8: f = { try T.quotedPrintableDecode($0) }
        case 9: f = { T.urlEncode($0, .rfc1738) }
        case 10: f = { T.urlEncode($0, .rfc1738, byLine: true) }
        case 11: f = { T.urlEncode($0, .extended) }
        case 12: f = { T.urlEncode($0, .extended, byLine: true) }
        case 13: f = { T.urlEncode($0, .full) }
        case 14: f = { T.urlEncode($0, .full, byLine: true) }
        case 15: f = { try T.urlDecode($0) }
        case 16: f = { try T.samlDecode($0) }
        default: return
        }
        recorded(s) { applyCodec(f) }
    }

    @objc func asciiToHex(_ s: Any?) {
        let o = settings.converterHexOptions, eol = eolString
        recorded(s) { applyCodec { TextCodecs.toHex($0, o, eol: eol) } }
    }
    @objc func hexToAscii(_ s: Any?) { recorded(s) { applyCodec { try TextCodecs.fromHex($0) } } }
    @objc func showConversionPanel(_ s: Any?) { ConversionPanel.shared.show(for: self) }
    @objc func showConverterOptions(_ s: Any?) { ConverterOptions.run(on: window, settings: settings) }

    /// Runs a codec over the selections: all results first, so a failure changes nothing.
    func applyCodec(_ f: (String) throws -> String) {
        guard canEdit else { return }
        let n = editor.send(SCI_GETSELECTIONS)
        let ranges = (0..<n).map { editor.send(SCI_GETSELECTIONNSTART, $0)..<editor.send(SCI_GETSELECTIONNEND, $0) }.filter { !$0.isEmpty }
        guard !ranges.isEmpty else { Feedback.beep(); return }
        var results: [String: String] = [:]
        do { for r in ranges { results["\(r)"] = try f(editor.textRange(r)) } }
        catch let e as TextCodecs.Failure {
            lastCodecFailure = e
            let a = NSAlert(); a.messageText = e.message.title; a.informativeText = e.message.text; a.alertStyle = .warning
            if let w = window, w.isVisible { a.beginSheetModal(for: w) }
            return
        } catch { return }
        lastCodecFailure = nil
        // Same order as the selections, so the results line up.
        var queue = ranges.sorted { $0.lowerBound < $1.lowerBound }.map { results["\($0)"]! }
        transformSelections { _ in queue.removeFirst() }
    }

    func validateCodecItem(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(mimeTool(_:)), #selector(asciiToHex(_:)), #selector(hexToAscii(_:)):
            return canEdit && !editor.selectionRange.isEmpty
        default: return nil
        }
    }
}

// MARK: - Conversion panel

/// Converter › Conversion Panel: one value as a character and in decimal, hexadecimal, binary and octal. Typing in
/// one field fills the others; Copy puts a field on the clipboard and Insert types it into the document.
final class ConversionPanel: NSWindowController, NSTextFieldDelegate {
    static let shared = ConversionPanel()
    weak var main: MainWindowController?
    let fields: [NSTextField] = (0..<5).map { _ in NSTextField() }
    static let titles = ["ASCII", "Decimal", "Hexadecimal", "Binary", "Octal"]
    private var handlers: [UI.Handler] = []
    private var updating = false

    init() {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 210), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: true)
        p.title = L("Conversion")
        p.isFloatingPanel = true
        p.hidesOnDeactivate = true
        p.isReleasedWhenClosed = false
        super.init(window: p)
        var rows: [[NSView]] = []
        for (i, f) in fields.enumerated() {
            f.delegate = self
            f.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            f.widthAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true
            let copy = UI.button(L("Copy"), &handlers) { [weak self] _ in self?.copy(i) }
            let insert = UI.button(L("Insert"), &handlers) { [weak self] _ in self?.insert(i) }
            rows.append([UI.label(Self.titles[i] + ":"), f, copy, insert])
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8; grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.translatesAutoresizingMaskIntoConstraints = false
        p.contentView!.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: p.contentView!.topAnchor, constant: 14),
            grid.leadingAnchor.constraint(equalTo: p.contentView!.leadingAnchor, constant: 14),
            grid.trailingAnchor.constraint(equalTo: p.contentView!.trailingAnchor, constant: -14),
            grid.bottomAnchor.constraint(equalTo: p.contentView!.bottomAnchor, constant: -14),
        ])
        for r in 0..<grid.numberOfRows { grid.row(at: r).yPlacement = .center }
        let fit = grid.fittingSize
        p.setContentSize(NSSize(width: fit.width + 28, height: fit.height + 28))
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(for m: MainWindowController) {
        main = m
        if window?.isVisible != true { window?.center() }
        showWindow(nil)
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let f = obj.object as? NSTextField, let i = fields.firstIndex(of: f) else { return }
        set(text: f.stringValue, in: i)
    }

    /// Fills the other fields from field `i`; an invalid value clears them.
    func set(text: String, in i: Int) {
        guard !updating else { return }
        updating = true; defer { updating = false }
        fields[i].stringValue = text
        let v: TextCodecs.Conversion? = i == 0 ? .init(character: text) : .init(text, radix: [0, 10, 16, 2, 8][i])
        let values = v.map { [$0.character, $0.decimal, $0.hex, $0.binary, $0.octal] } ?? Array(repeating: "", count: 5)
        for (k, f) in fields.enumerated() where k != i { f.stringValue = values[k] }
    }

    func copy(_ i: Int) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(fields[i].stringValue, forType: .string)
    }

    func insert(_ i: Int) {
        guard let m = main ?? MenuBuilder.controller, m.canEdit, !fields[i].stringValue.isEmpty else { return }
        m.editor.send(SCI_REPLACESEL, 0, string: fields[i].stringValue)
    }
}

// MARK: - Converter options

/// Converter › Options…: the settings the original keeps in converter.ini for ASCII -> HEX.
enum ConverterOptions {
    static func run(on window: NSWindow?, settings: EditorSettings) {
        let a = NSAlert()
        a.messageText = L("Converter Options")
        a.informativeText = L("How ASCII -> HEX writes its result.")
        let o = settings.converterHexOptions
        let space = NSButton(checkboxWithTitle: L("Insert a space between hex codes"), target: nil, action: nil)
        space.state = o.space ? .on : .off
        let upper = NSButton(checkboxWithTitle: L("Upper-case hex digits"), target: nil, action: nil)
        upper.state = o.uppercase ? .on : .off
        let per = NSTextField(string: String(o.perLine))
        per.widthAnchor.constraint(equalToConstant: 60).isActive = true
        let perRow = UI.row([UI.label(L("Bytes per line (0 = no line breaks):")), per])
        let col = UI.column([space, upper, perRow])
        col.frame = NSRect(x: 0, y: 0, width: 340, height: 80)
        a.accessoryView = col
        a.addButton(withTitle: L("OK")); a.addButton(withTitle: L("Cancel"))
        let apply = { (r: NSApplication.ModalResponse) in
            guard r == .alertFirstButtonReturn else { return }
            settings.converterHexOptions = .init(space: space.state == .on, uppercase: upper.state == .on, perLine: Int(per.stringValue) ?? 16)
        }
        if let window { a.beginSheetModal(for: window, completionHandler: apply) } else { apply(a.runModal()) }
    }
}
