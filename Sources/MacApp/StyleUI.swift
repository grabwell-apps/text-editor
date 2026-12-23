import AppKit
import EditorCore

/// Small building blocks shared by the Style Configurator, the UDL window and Preferences.
enum UI {
    /// A target for a control whose action is a closure (kept alive by the control's owner).
    final class Handler: NSObject {
        let body: (Any?) -> Void
        init(_ body: @escaping (Any?) -> Void) { self.body = body }
        @objc func fire(_ sender: Any?) { body(sender) }
    }

    static func label(_ text: String, bold: Bool = false, small: Bool = false) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = bold ? .boldSystemFont(ofSize: small ? 11 : 13) : .systemFont(ofSize: small ? 11 : 13)
        l.setContentHuggingPriority(.required, for: .horizontal)
        return l
    }

    static func button(_ title: String, _ handlers: inout [Handler], _ body: @escaping (Any?) -> Void) -> NSButton {
        let h = Handler(body); handlers.append(h)
        let b = NSButton(title: title, target: h, action: #selector(Handler.fire(_:)))
        b.bezelStyle = .rounded
        return b
    }

    static func check(_ title: String, _ handlers: inout [Handler], _ body: @escaping (NSButton) -> Void) -> NSButton {
        let h = Handler { if let b = $0 as? NSButton { body(b) } }; handlers.append(h)
        return NSButton(checkboxWithTitle: title, target: h, action: #selector(Handler.fire(_:)))
    }

    static func radio(_ title: String, _ handlers: inout [Handler], _ body: @escaping () -> Void) -> NSButton {
        let h = Handler { _ in body() }; handlers.append(h)
        return NSButton(radioButtonWithTitle: title, target: h, action: #selector(Handler.fire(_:)))
    }

    static func link(_ title: String, _ handlers: inout [Handler], _ body: @escaping () -> Void) -> NSButton {
        let h = Handler { _ in body() }; handlers.append(h)
        let b = NSButton(title: title, target: h, action: #selector(Handler.fire(_:)))
        b.isBordered = false
        b.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue, .font: NSFont.systemFont(ofSize: 12)])
        return b
    }

    static func row(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.alignment = .centerY
        s.spacing = spacing
        return s
    }

    static func column(_ views: [NSView], spacing: CGFloat = 8, alignment: NSLayoutConstraint.Attribute = .leading) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = alignment
        s.spacing = spacing
        return s
    }

    /// A titled group whose content fills it.
    static func box(_ title: String, _ content: NSView) -> GroupBox { GroupBox(title: title, content: content) }

    /// Label/field rows with the labels right-aligned in one column.
    static func form(_ rows: [(String, NSView)]) -> NSGridView {
        let g = NSGridView(views: rows.map { [label($0.0), $0.1] })
        g.column(at: 0).xPlacement = .trailing
        g.rowAlignment = .firstBaseline
        g.rowSpacing = 6
        g.columnSpacing = 6
        g.setContentHuggingPriority(.defaultHigh, for: .vertical)
        return g
    }

    /// A scrolling multi-line text box of a given height.
    static func textBox(height: CGFloat) -> (NSScrollView, NSTextView) {
        let sv = NSTextView.scrollableTextView()
        let tv = sv.documentView as! NSTextView
        tv.isRichText = false
        tv.allowsUndo = true
        tv.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        sv.borderType = .bezelBorder
        sv.translatesAutoresizingMaskIntoConstraints = false
        sv.heightAnchor.constraint(equalToConstant: height).isActive = true
        sv.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        return (sv, tv)
    }

    /// A popup of installed fixed-pitch and common fonts; the first entry (blank) means "inherit".
    static func fontPopup() -> NSPopUpButton {
        let p = NSPopUpButton()
        p.addItem(withTitle: "")
        p.menu?.addItem(.separator())
        let fm = NSFontManager.shared
        var names = Set(fm.availableFontNames(with: .fixedPitchFontMask) ?? []).compactMap { NSFont(name: $0, size: 12)?.familyName }
        names = Array(Set(names + ["Menlo", "Monaco", L("Courier New"), "SF Mono", "Helvetica", "Arial", L("Times New Roman")]))
            .filter { fm.availableMembers(ofFontFamily: $0) != nil }
        for n in names.sorted() { p.addItem(withTitle: n) }
        return p
    }

    static func selectFont(_ p: NSPopUpButton, _ name: String) {
        if name.isEmpty { p.selectItem(at: 0); return }
        if p.item(withTitle: name) == nil { p.addItem(withTitle: name) }
        p.selectItem(withTitle: name)
    }

    static let fontSizes = ["", "5", "6", "7", "8", "9", "10", "11", "12", "13", "14", "15", "16", "18", "20", "22", "24", "26", "28", "36"]

    static func sizeCombo() -> NSComboBox {
        let c = NSComboBox()
        c.addItems(withObjectValues: fontSizes)
        c.numberOfVisibleItems = 12
        c.widthAnchor.constraint(equalToConstant: 64).isActive = true
        return c
    }

    /// The document view of a scroll view that is at least `minWidth` wide and otherwise follows the visible width,
    /// so a panel squeezed into a narrow dock scrolls instead of hiding controls.
    static func scrolling(_ content: NSView, in scroll: NSScrollView, minWidth: CGFloat) {
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(content)
        scroll.documentView = doc
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let clip = scroll.contentView
        let follow = doc.widthAnchor.constraint(equalTo: clip.widthAnchor)
        follow.priority = .defaultHigh
        let fill = doc.heightAnchor.constraint(greaterThanOrEqualTo: clip.heightAnchor)
        fill.priority = .defaultLow
        NSLayoutConstraint.activate([
            doc.topAnchor.constraint(equalTo: clip.topAnchor), doc.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            doc.widthAnchor.constraint(greaterThanOrEqualToConstant: minWidth), follow, fill,
            content.topAnchor.constraint(equalTo: doc.topAnchor, constant: 10),
            content.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 12),
            content.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -12),
            content.bottomAnchor.constraint(lessThanOrEqualTo: doc.bottomAnchor, constant: -10),
        ])
    }

    /// Asks for a name in a small prompt. Returns nil on Cancel.
    static func askName(title: String, value: String = "", window: NSWindow?) -> String? {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = L("Name:")
        a.addButton(withTitle: L("OK"))
        a.addButton(withTitle: L("Cancel"))
        let f = NSTextField(string: value)
        f.frame = NSRect(x: 0, y: 0, width: 260, height: 22)
        a.accessoryView = f
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        return f.stringValue.trimmingCharacters(in: .whitespaces)
    }

    static func message(_ text: String, info: String = "", title: String? = nil) {
        let a = NSAlert()
        a.messageText = title ?? text
        a.informativeText = title == nil ? info : text
        a.runModal()
    }
}

/// A titled group: a small heading over a lightly framed area that sizes itself to its content.
final class GroupBox: NSView {
    let titleLabel: NSTextField
    let frameView = NSView()
    let content: NSView

    init(title: String, content: NSView) {
        titleLabel = NSTextField(labelWithString: title)
        self.content = content
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.defaultHigh, for: .vertical)
        titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        frameView.wantsLayer = true
        frameView.layer?.cornerRadius = 6
        frameView.layer?.borderWidth = 1
        for v in [titleLabel, frameView, content] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(titleLabel)
        addSubview(frameView)
        frameView.addSubview(content)
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor), titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            frameView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 3),
            frameView.leadingAnchor.constraint(equalTo: leadingAnchor), frameView.trailingAnchor.constraint(equalTo: trailingAnchor),
            frameView.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.topAnchor.constraint(equalTo: frameView.topAnchor, constant: 8),
            content.leadingAnchor.constraint(equalTo: frameView.leadingAnchor, constant: 10),
            content.trailingAnchor.constraint(lessThanOrEqualTo: frameView.trailingAnchor, constant: -10),
            content.bottomAnchor.constraint(equalTo: frameView.bottomAnchor, constant: -8),
        ])
        updateColors()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Content that should use the full width of the group.
    func stretchContent() { content.trailingAnchor.constraint(equalTo: frameView.trailingAnchor, constant: -10).isActive = true }

    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateColors() }
    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            frameView.layer?.borderColor = NSColor.separatorColor.cgColor
            frameView.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.025).cgColor
        }
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// A colour well with an "inherit" switch: when inherited, the well shows the colour that will be used and is dimmed.
final class InheritableColor: NSStackView {
    let well = NSColorWell(style: .default)
    let inherit: NSButton
    var onChange: (() -> Void)?
    private var handlers: [UI.Handler] = []

    init(inheritTitle: String) {
        inherit = NSButton(checkboxWithTitle: inheritTitle, target: nil, action: nil)
        super.init(frame: .zero)
        orientation = .horizontal
        spacing = 6
        let h = UI.Handler { [weak self] _ in self?.changed() }; handlers.append(h)
        well.target = h; well.action = #selector(UI.Handler.fire(_:))
        inherit.target = h; inherit.action = #selector(UI.Handler.fire(_:))
        well.widthAnchor.constraint(equalToConstant: 44).isActive = true
        well.heightAnchor.constraint(equalToConstant: 22).isActive = true
        addArrangedSubview(well)
        addArrangedSubview(inherit)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func changed() {
        well.alphaValue = inherit.state == .on ? 0.45 : 1
        onChange?()
    }

    var rgb: Int {
        get {
            let c = well.color.usingColorSpace(.sRGB) ?? .black
            return (Int((c.redComponent * 255).rounded()) << 16) | (Int((c.greenComponent * 255).rounded()) << 8) | Int((c.blueComponent * 255).rounded())
        }
        set { well.color = Theme.color(newValue) }
    }
    var inherited: Bool {
        get { inherit.state == .on }
        set { inherit.state = newValue ? .on : .off; well.alphaValue = newValue ? 0.45 : 1 }
    }
    var enabled: Bool {
        get { well.isEnabled }
        set { well.isEnabled = newValue; inherit.isEnabled = newValue; alphaValue = newValue ? 1 : 0.5 }
    }
}
