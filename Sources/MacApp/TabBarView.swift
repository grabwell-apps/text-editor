import AppKit
import EditorCore

protocol TabBarDelegate: AnyObject {
    var tabCount: Int { get }
    var activeTab: Int { get }
    func tabTitle(_ i: Int) -> String
    func tabToolTip(_ i: Int) -> String
    func tabState(_ i: Int) -> TabBarView.TabState
    /// Unsaved, whether or not the tab shows it (for VoiceOver).
    func tabModified(_ i: Int) -> Bool
    func selectTab(_ i: Int)
    func closeTab(_ i: Int)
    func moveTab(from: Int, to: Int)
    func newTab()
    func contextMenu(forTab i: Int) -> NSMenu
    func documentListMenu() -> NSMenu
    // M4 (optional): colour 1–5, pin, drag out of the bar, hover.
    func tabColor(_ i: Int) -> Int?
    func tabPinned(_ i: Int) -> Bool
    func togglePin(_ i: Int)
    func tabDraggedOut(_ i: Int, at screenPoint: NSPoint, clone: Bool)
    func tabHovered(_ i: Int?)
}

extension TabBarDelegate {
    func tabColor(_ i: Int) -> Int? { nil }
    func tabPinned(_ i: Int) -> Bool { false }
    func togglePin(_ i: Int) {}
    func tabDraggedOut(_ i: Int, at screenPoint: NSPoint, clone: Bool) {}
    func tabHovered(_ i: Int?) {}
}

/// Tab colours 1–5 (View › Tab › Apply Color), from the theme's Tab color styles (the dark-mode set in dark appearance).
enum TabColors {
    static func color(_ n: Int, appearance: NSAppearance = NSApp.effectiveAppearance) -> NSColor {
        let t = Themes.shared
        return t.theme(for: appearance).tabColor(n, dark: t.isDark(appearance))
    }
}

/// Colours of the tab strip: the theme's tab styles, tinted by the Dark Mode tone.
struct TabLook {
    let bar: NSColor, active: NSColor, inactiveBG: NSColor?, activeText: NSColor, inactiveText: NSColor
    let focused: NSColor, unfocused: NSColor, edge: NSColor
    init(_ appearance: NSAppearance) {
        let theme = Themes.shared.theme(for: appearance)
        let tone = Themes.shared.tone(for: appearance)
        let g = theme.data.globals
        bar = tone?.control ?? NSColor.windowBackgroundColor.blended(withFraction: 0.04, of: .black) ?? .windowBackgroundColor
        active = tone?.content ?? .textBackgroundColor
        inactiveBG = g["inactiveTabs"]?.bg.map(Theme.color)
        activeText = g["tabText"]?.fg.map(Theme.color) ?? tone?.text ?? .labelColor
        inactiveText = g["inactiveTabs"]?.fg.map(Theme.color) ?? tone?.darkerText ?? .secondaryLabelColor
        focused = g["tabFocused"]?.fg.map(Theme.color) ?? .controlAccentColor
        unfocused = g["tabUnfocused"]?.fg.map(Theme.color) ?? .tertiaryLabelColor
        edge = tone?.edge ?? .separatorColor
    }
}

/// The tab strip: one tab per document. Click selects; × or middle-click closes; drag reorders; double-click on
/// the empty area makes a new document; right-click opens the tab menu. Overflowing tabs scroll with the wheel;
/// ⌘-wheel switches tabs and ⌥-wheel moves the active tab. "+" and "▾" buttons sit at the right end.
final class TabBarView: NSView {
    enum TabState { case saved, modified, readOnly, monitoring }
    weak var delegate: TabBarDelegate?
    /// The view this bar belongs to has keyboard focus (accent-coloured bar on the active tab; grey otherwise).
    var focused = true { didSet { if focused != oldValue { strip.needsDisplay = true } } }

    /// Preferences › Tab Bar › Reduce (default on) gives the compact bar; off gives a taller bar with a larger font.
    static var height: CGFloat { AppState.shared.settings.reduceTabBar ? 28 : 34 }
    static var font: NSFont { .systemFont(ofSize: AppState.shared.settings.reduceTabBar ? 12 : 13) }
    /// Width of the vertical tab column.
    static let verticalWidth: CGFloat = 190
    /// Tabs stacked in a column (set by the pane from Preferences › Tab Bar › Vertical).
    var vertical = false { didSet { if vertical != oldValue { needsLayout = true; needsDisplay = true } } }
    /// Multi-line: rows wrap and the bar grows; this constraint gets the height.
    weak var heightConstraint: NSLayoutConstraint?
    var multiLine: Bool { AppState.shared.settings.multiLineTabs && !vertical }
    private let strip = TabStripView()
    private let scroll = NSScrollView()
    private let plus = NSButton()
    private let list = NSButton()

    override init(frame: NSRect) {
        super.init(frame: frame)
        strip.owner = self
        scroll.documentView = strip
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.drawsBackground = false
        scroll.horizontalScrollElasticity = .none
        scroll.verticalScrollElasticity = .none
        addSubview(scroll)
        for (b, symbol, tip, action) in [(plus, "plus", L("New document"), #selector(plusClicked)),
                                         (list, "chevron.down", L("List of open documents"), #selector(listClicked))] {
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
            b.isBordered = false
            b.bezelStyle = .regularSquare
            b.toolTip = tip
            b.target = self
            b.action = action
            b.setAccessibilityLabel(tip)
            addSubview(b)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: Self.height) }

    override func layout() {
        super.layout()
        let b: CGFloat = 26
        if vertical {
            // "+" and "▾" head the column; the tabs scroll below them.
            let row = Self.height
            list.frame = NSRect(x: bounds.maxX - b, y: bounds.maxY - row, width: b, height: row)
            plus.frame = NSRect(x: bounds.maxX - 2 * b, y: bounds.maxY - row, width: b, height: row)
            scroll.frame = NSRect(x: 0, y: 0, width: bounds.width - 1, height: bounds.height - row)
        } else {
            let row = multiLine ? Self.height : bounds.height
            list.frame = NSRect(x: bounds.maxX - b, y: bounds.maxY - row, width: b, height: row)
            plus.frame = NSRect(x: bounds.maxX - 2 * b, y: bounds.maxY - row, width: b, height: row)
            scroll.frame = NSRect(x: 0, y: 0, width: bounds.width - 2 * b, height: bounds.height)
        }
        reload()
    }

    override func draw(_ dirtyRect: NSRect) {
        let look = TabLook(effectiveAppearance)
        look.bar.setFill()
        bounds.fill()
        look.edge.setFill()
        if vertical { NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height).fill() }
        else { NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill() }
    }

    func reload() {
        let mode: TabStripView.Mode = vertical ? .column : multiLine ? .rows : .line
        strip.rebuild(visibleWidth: scroll.contentSize.width, height: vertical || multiLine ? Self.height : bounds.height, mode: mode)
        if mode == .rows, let h = heightConstraint, !isHidden, h.constant != strip.frame.height, strip.frame.height > 0 {
            // The bar grows to show every row (deferred: this runs during layout).
            let want = strip.frame.height
            DispatchQueue.main.async { [weak self] in
                guard let self, self.multiLine, !self.isHidden else { return }
                h.constant = want
            }
        }
        scrollActiveIntoView()
    }

    /// Rows of tabs in multi-line mode (1 otherwise).
    var rowCount: Int { Set(strip.tabRects.map(\.minY)).count }

    func scrollActiveIntoView() {
        guard let d = delegate, d.activeTab < strip.tabRects.count else { return }
        strip.scrollToVisible(strip.tabRects[d.activeTab].insetBy(dx: vertical ? 0 : -8, dy: vertical ? -8 : 0))
    }

    @objc private func plusClicked() { delegate?.newTab() }
    @objc private func listClicked() {
        guard let menu = delegate?.documentListMenu() else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: list.frame.minX, y: list.frame.minY), in: self)
    }

    func wheel(_ e: NSEvent) -> Bool {
        guard let d = delegate, d.tabCount > 1 else { return false }
        let delta = abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX) ? e.scrollingDeltaY : e.scrollingDeltaX
        guard delta != 0, e.phase == [] || e.phase == .began || e.momentumPhase == [] else { return true }
        let step = delta > 0 ? -1 : 1
        // ⌘⇧-wheel: first or last tab.
        if e.modifierFlags.contains(.command) && e.modifierFlags.contains(.shift) {
            d.selectTab(step < 0 ? 0 : d.tabCount - 1); return true
        }
        if e.modifierFlags.contains(.command) {
            d.selectTab((d.activeTab + step + d.tabCount) % d.tabCount); return true
        }
        if e.modifierFlags.contains(.option) {
            d.moveTab(from: d.activeTab, to: (d.activeTab + step + d.tabCount) % d.tabCount); return true
        }
        return false
    }
}

/// The scrolling content of the tab bar.
private final class TabStripView: NSView, NSViewToolTipOwner {
    weak var owner: TabBarView?
    var tabRects: [NSRect] = []
    private var hovered: Int?
    private var hoverClose = false
    private var dragIndex: Int?
    private var dragStart = NSPoint.zero
    private var dragged = false
    private var tracking: NSTrackingArea?
    private var font: NSFont { TabBarView.font }
    private var prefs: EditorSettings { AppState.shared.settings }
    private let minWidth: CGFloat = 70, maxWidth: CGFloat = 220

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel(L("Documents"))
    }
    required init?(coder: NSCoder) { fatalError() }

    private var delegate: TabBarDelegate? { owner?.delegate }

    /// The title as shown: Max. tab label length cuts long names to N characters with "…".
    func shownTitle(_ i: Int) -> String {
        guard let d = delegate else { return "" }
        let t = d.tabTitle(i), n = prefs.maxTabLabelLength
        return n > 0 && t.count > n ? String(t.prefix(n)) + "…" : t
    }
    /// The close button shows on the active and hovered tabs, or on every tab with Show buttons on inactive tabs.
    private func showsClose(_ i: Int) -> Bool {
        prefs.tabCloseButton && (i == delegate?.activeTab || i == hovered || prefs.buttonsOnInactiveTabs)
    }
    private func showsPin(_ i: Int) -> Bool {
        guard let d = delegate else { return false }
        return d.tabPinned(i) || (prefs.showTabPin && (i == d.activeTab || i == hovered || prefs.buttonsOnInactiveTabs))
    }

    enum Mode { case line, rows, column }
    private(set) var mode = Mode.line

    func rebuild(visibleWidth: CGFloat, height: CGFloat, mode: Mode = .line) {
        guard let d = delegate else { return }
        self.mode = mode
        var x: CGFloat = 0, y: CGFloat = 0
        let limit = prefs.maxTabLabelLength > 0 ? CGFloat.greatestFiniteMagnitude : maxWidth
        tabRects = (0..<d.tabCount).map { i in
            // Room for the label, pin, state icon (dot, pencil, lock, eye or check) and close button.
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let state = d.tabState(i)
            let icon: CGFloat = state == .saved ? (prefs.alternateTabIcons && prefs.showUnsavedMarks && !dark ? 14 : 0) : state == .modified ? 15 : 18
            let pin: CGFloat = prefs.showTabPin || d.tabPinned(i) ? 0 : -14
            var w = min(limit, max(minWidth, (shownTitle(i) as NSString).size(withAttributes: [.font: font]).width + 62 + icon + pin))
            switch mode {
            case .line: break
            case .column:
                defer { y += height }
                return NSRect(x: 0, y: y, width: visibleWidth, height: height)
            case .rows:
                w = min(w, visibleWidth)
                if x > 0 && x + w > visibleWidth { x = 0; y += height }
            }
            defer { x += w }
            return NSRect(x: x, y: y, width: w, height: height)
        }
        switch mode {
        case .line: frame = NSRect(x: 0, y: 0, width: max(x, visibleWidth), height: height)
        case .rows: frame = NSRect(x: 0, y: 0, width: visibleWidth, height: tabRects.isEmpty ? height : y + height)
        case .column: frame = NSRect(x: 0, y: 0, width: visibleWidth, height: max(y, superview?.bounds.height ?? 0))
        }
        removeAllToolTips()
        for (i, r) in tabRects.enumerated() { addToolTip(r, owner: self, userData: UnsafeMutableRawPointer(bitPattern: i + 1)) }
        needsDisplay = true
        updateAccessibilityChildren()
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        let i = Int(bitPattern: data) - 1
        guard let d = delegate, i >= 0, i < d.tabCount else { return "" }
        return d.tabToolTip(i)
    }

    private func closeRect(_ r: NSRect) -> NSRect { NSRect(x: r.maxX - 22, y: r.midY - 8, width: 16, height: 16) }
    private func pinRect(_ r: NSRect) -> NSRect { NSRect(x: r.minX + 4, y: r.midY - 7, width: 14, height: 14) }

    override func draw(_ dirtyRect: NSRect) {
        guard let d = delegate else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let look = TabLook(effectiveAppearance)
        for (i, r) in tabRects.enumerated() where r.intersects(dirtyRect) {
            let active = i == d.activeTab
            // Change inactive tab color: inactive tabs take the theme's inactive-tab colour and light up on hover.
            let bg: NSColor = active ? look.active
                : !prefs.inactiveTabColor ? look.active.withAlphaComponent(0.55)
                : (i == hovered ? NSColor.labelColor.withAlphaComponent(0.06) : (look.inactiveBG ?? .clear))
            bg.setFill(); r.fill()
            if let c = d.tabColor(i) {
                TabColors.color(c, appearance: effectiveAppearance).withAlphaComponent(active ? 0.28 : 0.2).setFill(); r.fill()
            }
            if active && prefs.activeTabBar {
                (owner?.focused == false ? look.unfocused : look.focused).setFill()
                (mode == .column ? NSRect(x: r.minX, y: r.minY, width: 3, height: r.height) : NSRect(x: r.minX, y: r.minY, width: r.width, height: 2)).fill()
            }
            look.edge.setFill()
            if mode == .column { NSRect(x: r.minX + 6, y: r.maxY - 1, width: r.width - 12, height: 1).fill() }
            else { NSRect(x: r.maxX - 1, y: r.minY + 5, width: 1, height: r.height - 10).fill() }

            var textX = r.minX + 10
            let pinned = d.tabPinned(i)
            if showsPin(i) {
                let pin = pinRect(r)
                if let img = NSImage(systemSymbolName: pinned ? "pin.fill" : "pin", accessibilityDescription: pinned ? "pinned" : "pin")?
                    .withSymbolConfiguration(.init(pointSize: 9, weight: .regular)) {
                    let tinted = img.copy() as! NSImage
                    tinted.lockFocus(); (pinned ? NSColor.labelColor : NSColor.tertiaryLabelColor).set()
                    NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop); tinted.unlockFocus()
                    tinted.draw(in: NSRect(x: pin.midX - tinted.size.width / 2, y: pin.midY - tinted.size.height / 2,
                                           width: tinted.size.width, height: tinted.size.height), from: .zero, operation: .sourceOver,
                                fraction: 1, respectFlipped: true, hints: nil)
                }
            }
            if prefs.showTabPin || pinned { textX += 14 }
            switch d.tabState(i) {
            case .modified where prefs.alternateTabIcons:
                // Alternate icons (for colour-blind users): a pencil instead of the coloured dot.
                if let pencil = NSImage(systemSymbolName: "pencil", accessibilityDescription: "modified")?
                    .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold)) {
                    pencil.draw(in: NSRect(x: textX, y: r.midY - 6, width: 11, height: 12))
                }
                textX += 15
            case .modified:
                let dot = NSRect(x: textX, y: r.midY - 3.5, width: 7, height: 7)
                (dark ? NSColor.systemOrange : NSColor.systemRed).setFill()
                NSBezierPath(ovalIn: dot).fill()
                textX += 13
            case .readOnly:
                if let lock = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "read-only") {
                    let tinted = lock.withSymbolConfiguration(.init(pointSize: 10, weight: .regular))
                    tinted?.draw(in: NSRect(x: textX, y: r.midY - 6, width: 10, height: 12))
                }
                textX += 15
            case .monitoring:
                if let eye = NSImage(systemSymbolName: "eye", accessibilityDescription: "monitoring") {
                    eye.withSymbolConfiguration(.init(pointSize: 10, weight: .regular))?.draw(in: NSRect(x: textX, y: r.midY - 5, width: 14, height: 10))
                }
                textX += 18
            case .saved where prefs.alternateTabIcons && prefs.showUnsavedMarks && !dark:
                if let check = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "saved")?
                    .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold)) {
                    check.draw(in: NSRect(x: textX, y: r.midY - 5, width: 10, height: 10))
                }
                textX += 14
            case .saved: break
            }
            let showClose = showsClose(i)
            let textWidth = r.maxX - textX - (showClose ? 26 : 8)
            let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingMiddle
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: para,
                                                        .foregroundColor: active ? look.activeText : look.inactiveText]
            let title = shownTitle(i) as NSString
            let h = title.size(withAttributes: attrs).height
            title.draw(in: NSRect(x: textX, y: r.midY - h / 2, width: max(0, textWidth), height: h), withAttributes: attrs)
            if showClose {
                let c = closeRect(r)
                if i == hovered && hoverClose { NSColor.labelColor.withAlphaComponent(0.12).setFill(); NSBezierPath(roundedRect: c, xRadius: 3, yRadius: 3).fill() }
                let p = NSBezierPath(); p.lineWidth = 1.3
                p.move(to: NSPoint(x: c.minX + 4.5, y: c.minY + 4.5)); p.line(to: NSPoint(x: c.maxX - 4.5, y: c.maxY - 4.5))
                p.move(to: NSPoint(x: c.maxX - 4.5, y: c.minY + 4.5)); p.line(to: NSPoint(x: c.minX + 4.5, y: c.maxY - 4.5))
                NSColor.secondaryLabelColor.setStroke(); p.stroke()
            }
        }
    }

    private func index(at p: NSPoint) -> Int? { tabRects.firstIndex { $0.contains(p) } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }
    override func mouseMoved(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        let i = index(at: p)
        let onClose = i.map { closeRect(tabRects[$0]).contains(p) } ?? false
        if i != hovered || onClose != hoverClose {
            if i != hovered { delegate?.tabHovered(i) }
            hovered = i; hoverClose = onClose; needsDisplay = true
        }
    }
    override func mouseExited(with e: NSEvent) { hovered = nil; hoverClose = false; needsDisplay = true; delegate?.tabHovered(nil) }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        guard let i = index(at: p) else {
            if e.clickCount == 2 { delegate?.newTab() }
            return
        }
        if showsClose(i) && closeRect(tabRects[i]).contains(p) { delegate?.closeTab(i); return }
        if showsPin(i) && pinRect(tabRects[i]).contains(p) { delegate?.togglePin(i); return }
        if e.clickCount == 2 && prefs.doubleClickClosesTab { delegate?.closeTab(i); return }
        delegate?.selectTab(i)
        // Lock (no drag and drop): tabs can't be reordered or pulled out.
        guard !prefs.lockTabs else { return }
        dragIndex = i; dragStart = p; dragged = false; draggedOut = false
    }
    private var draggedOut = false
    override func mouseDragged(with e: NSEvent) {
        guard let from = dragIndex else { return }
        let p = convert(e.locationInWindow, from: nil)
        if !dragged && hypot(p.x - dragStart.x, p.y - dragStart.y) < 4 { return }
        dragged = true
        // Pulled well away from the bar (above or below it; sideways for a tab column): dropping it moves the
        // document to the other view or a new window.
        let visible = visibleRect
        let outside = mode == .column ? (p.x < -24 || p.x > bounds.width + 24)
            : mode == .rows ? (p.y < -24 || p.y > bounds.height + 24) : (p.y < visible.minY - 24 || p.y > visible.maxY + 24)
        if outside != draggedOut {
            draggedOut = outside
            (outside ? (e.modifierFlags.contains(.option) ? NSCursor.dragCopy : NSCursor.closedHand) : NSCursor.arrow).set()
        }
        if outside { return }
        autoscroll(with: e)
        let probe: NSPoint
        switch mode {
        case .line: probe = NSPoint(x: max(0, min(p.x, frame.width - 1)), y: 2)
        case .rows: probe = NSPoint(x: max(0, min(p.x, frame.width - 1)), y: max(0, min(p.y, frame.height - 1)))
        case .column: probe = NSPoint(x: 2, y: max(0, min(p.y, frame.height - 1)))
        }
        if let to = index(at: probe), to != from {
            delegate?.moveTab(from: from, to: to)
            dragIndex = to
        }
    }
    override func mouseUp(with e: NSEvent) {
        if draggedOut, let i = dragIndex, let w = window {
            NSCursor.arrow.set()
            delegate?.tabDraggedOut(i, at: w.convertPoint(toScreen: e.locationInWindow), clone: e.modifierFlags.contains(.option))
        }
        dragIndex = nil; draggedOut = false
    }
    override func otherMouseUp(with e: NSEvent) {
        if e.buttonNumber == 2, let i = index(at: convert(e.locationInWindow, from: nil)) { delegate?.closeTab(i) }
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        guard let i = index(at: convert(e.locationInWindow, from: nil)) else { return nil }
        return delegate?.contextMenu(forTab: i)
    }
    override func scrollWheel(with e: NSEvent) {
        if owner?.wheel(e) == true { return }
        super.scrollWheel(with: e)
    }

    // Accessibility: expose each tab as a radio button so VoiceOver and UI tests can find them.
    private func updateAccessibilityChildren() {
        guard let d = delegate else { return }
        let items: [NSAccessibilityElement] = tabRects.enumerated().map { i, r in
            let el = TabAccessibilityElement()
            el.index = i; el.strip = self
            el.setAccessibilityRole(.radioButton)
            el.setAccessibilityLabel(d.tabTitle(i) + (d.tabModified(i) ? ", modified" : ""))
            el.setAccessibilityValue(i == d.activeTab ? 1 : 0)
            el.setAccessibilityFrameInParentSpace(r)
            el.setAccessibilityParent(self)
            return el
        }
        setAccessibilityChildren(items)
    }
    fileprivate func pressTab(_ i: Int) { delegate?.selectTab(i) }
}

private final class TabAccessibilityElement: NSAccessibilityElement {
    var index = 0
    weak var strip: TabStripView?
    override func accessibilityPerformPress() -> Bool { strip?.pressTab(index); return true }
}
