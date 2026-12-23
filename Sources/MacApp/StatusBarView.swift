import AppKit
import EditorCore

protocol StatusBarDelegate: AnyObject {
    func statusLanguageMenu() -> NSMenu
    func statusLineEndingMenu() -> NSMenu
    func statusEncodingMenu() -> NSMenu
    func statusToggleOvertype()
    func statusShowSummary()
    func statusShowGoTo()
}

/// Bottom bar with six fields: language · length and lines · caret or selection · line ending · encoding · INS/OVR.
/// Clicking language, line ending or encoding opens that menu; clicking INS/OVR toggles overtype; double-clicking
/// the length opens Summary and double-clicking the caret position opens Go To.
final class StatusBarView: NSView {
    static let height: CGFloat = 22
    weak var delegate: StatusBarDelegate?

    let language = StatusField(), counts = StatusField(), caret = StatusField(),
        lineEnding = StatusField(), encoding = StatusField(), overtype = StatusField()
    private let stack = NSStackView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        let fields = [language, counts, caret, lineEnding, encoding, overtype]
        for f in fields { stack.addArrangedSubview(f) }
        stack.orientation = .horizontal
        stack.spacing = 0
        stack.distribution = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
                                     stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                                     stack.topAnchor.constraint(equalTo: topAnchor, constant: 1),
                                     stack.bottomAnchor.constraint(equalTo: bottomAnchor)])
        // The language name gives way first (the original hides it when the window is narrow).
        language.setContentCompressionResistancePriority(.init(100), for: .horizontal)
        language.setContentHuggingPriority(.init(1), for: .horizontal)
        for f in [counts, caret, lineEnding, encoding, overtype] {
            f.setContentCompressionResistancePriority(.init(749), for: .horizontal)
            f.setContentHuggingPriority(.init(750), for: .horizontal)
        }
        overtype.showsDivider = false
        language.onClick = { [weak self] f in self?.popUp(self?.delegate?.statusLanguageMenu(), from: f) }
        lineEnding.onClick = { [weak self] f in self?.popUp(self?.delegate?.statusLineEndingMenu(), from: f) }
        encoding.onClick = { [weak self] f in self?.popUp(self?.delegate?.statusEncodingMenu(), from: f) }
        overtype.onClick = { [weak self] _ in self?.delegate?.statusToggleOvertype() }
        counts.onDoubleClick = { [weak self] _ in self?.delegate?.statusShowSummary() }
        caret.onDoubleClick = { [weak self] _ in self?.delegate?.statusShowGoTo() }
        counts.help = L("Length and lines — double-click for the summary")
        caret.help = L("Caret position — double-click to go to a line")
        for (f, name) in [(language, L("Language")), (counts, L("Length and lines")), (caret, L("Caret position")),
                          (lineEnding, L("Line ending")), (encoding, "Encoding"), (overtype, L("Typing mode"))] {
            f.setAccessibilityLabel(name)
        }
        language.help = L("Language — click to change")
        lineEnding.help = L("Line ending — click to convert")
        encoding.help = L("Encoding — click to change")
        overtype.help = L("Insert / overtype — click to toggle")
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: Self.height) }

    /// Width the fields other than the language name need.
    var minimumWidth: CGFloat {
        [counts, caret, lineEnding, encoding, overtype].reduce(12) { $0 + $1.intrinsicContentSize.width }
    }

    override func draw(_ dirtyRect: NSRect) {
        let tone = Themes.shared.tone(for: effectiveAppearance)
        (tone?.dialog ?? NSColor.windowBackgroundColor).setFill(); bounds.fill()
        (tone?.edge ?? NSColor.separatorColor).setFill(); NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }
    override var isFlipped: Bool { false }

    private func popUp(_ menu: NSMenu?, from f: StatusField) {
        menu?.popUp(positioning: nil, at: NSPoint(x: 0, y: f.bounds.maxY + 2), in: f)
    }
}

final class StatusField: NSView {
    var onClick: ((StatusField) -> Void)?
    var onDoubleClick: ((StatusField) -> Void)?
    var showsDivider = true
    var help: String? { didSet { toolTip = help } }
    private let label = NSTextField(labelWithString: "")

    var stringValue: String {
        get { label.stringValue }
        set { if label.stringValue != newValue { label.stringValue = newValue; invalidateIntrinsicContentSize(); setAccessibilityValue(newValue) } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        label.setAccessibilityElement(false)
        label.cell?.setAccessibilityElement(false)
        addSubview(label)
        NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                                     label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                                     label.centerYAnchor.constraint(equalTo: centerYAnchor)])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }
    override func accessibilityRole() -> NSAccessibility.Role? { onClick == nil ? .staticText : .button }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: label.intrinsicContentSize.width + 16, height: StatusBarView.height) }

    override func draw(_ dirtyRect: NSRect) {
        guard showsDivider else { return }
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: 4, width: 1, height: bounds.height - 8).fill()
    }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let d = onDoubleClick { d(self) } else { onClick?(self) }
    }
    override func accessibilityPerformPress() -> Bool { (onClick ?? onDoubleClick)?(self); return onClick != nil || onDoubleClick != nil }
    override func resetCursorRects() { if onClick != nil { addCursorRect(bounds, cursor: .pointingHand) } }
}
