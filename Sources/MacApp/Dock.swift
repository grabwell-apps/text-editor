import AppKit
import EditorCore

/// Where a panel lives: one of the window's four edges, or its own floating window.
enum DockSide: String, CaseIterable { case left, right, top, bottom, float
    var title: String { ["Left", "Right", "Top", "Bottom", "Float"][DockSide.allCases.firstIndex(of: self)!] }
}

/// What a panel can be told about. Every method is optional.
protocol DockContent: AnyObject {
    var view: NSView { get }
    /// The panel became visible (or was brought to the front of its dock).
    func shown()
    func activeDocumentChanged()
    /// A document was opened, closed, renamed, moved between views, or its modified state changed.
    func documentsChanged()
    func editorScrolled()
    func caretMoved()
    func documentSaved()
    func textChanged()
    /// A title for the dock header that changes with the content (e.g. a hit count); nil uses the panel's title.
    var headerTitle: String? { get }
}
extension DockContent {
    var headerTitle: String? { nil }
    func shown() {}
    func activeDocumentChanged() {}
    func documentsChanged() {}
    func editorScrolled() {}
    func caretMoved() {}
    func documentSaved() {}
    func textChanged() {}
}

final class DockPanel {
    let id: String
    let title: String
    let symbol: String
    let content: DockContent
    var side: DockSide
    /// Where it goes back to from floating.
    var lastDocked: DockSide
    var visible = false
    /// Size of its floating window the first time (default: a narrow tool window).
    var floatSize: NSSize?
    /// Called when it moves between floating and docked.
    var onSideChange: (() -> Void)?
    init(id: String, title: String, symbol: String, content: DockContent, side: DockSide) {
        self.id = id; self.title = title; self.symbol = symbol; self.content = content
        self.side = side; lastDocked = side == .float ? .right : side
    }
}

/// Our own docking (macOS has none): four dock areas around the editors, built from nested split views, each
/// holding one or more panels (tabbed when several), plus floating panel windows. Positions, sizes and which
/// panels are open are remembered (main window only).
final class DockManager: NSObject, NSSplitViewDelegate {
    weak var main: MainWindowController?
    /// [left | center | right]
    let root = NSSplitView()
    /// [top / editors / bottom]
    let center = NSSplitView()
    let editors: NSView
    private(set) var areas: [DockSide: DockArea] = [:]
    private(set) var panels: [String: DockPanel] = [:]
    private var floats: [String: FloatingDockWindow] = [:]
    /// Makes a panel the first time it's shown.
    var factory: ((String) -> DockPanel?)?
    let persistent: Bool
    private var sizes: [DockSide: CGFloat] = [.left: 220, .right: 240, .top: 160, .bottom: 200]
    private var restoring = false
    static let minDock: CGFloat = 120, minDockHeight: CGFloat = 70, minEditor: CGFloat = 220

    init(main: MainWindowController, editors: NSView, persistent: Bool) {
        self.main = main
        self.editors = editors
        self.persistent = persistent
        super.init()
        root.isVertical = true
        center.isVertical = false
        for s in [root, center] { s.dividerStyle = .thin; s.delegate = self }
        editors.translatesAutoresizingMaskIntoConstraints = true   // split-view children are sized by their split view
        for side in [DockSide.left, .right, .top, .bottom] {
            let a = DockArea(side: side, manager: self)
            a.isHidden = true
            areas[side] = a
        }
        // Classic (frame-based) split views: the docks keep their remembered size and the editors take the rest.
        center.translatesAutoresizingMaskIntoConstraints = true
        root.addSubview(areas[.left]!)
        root.addSubview(center)
        root.addSubview(areas[.right]!)
        center.addSubview(areas[.top]!)
        center.addSubview(editors)
        center.addSubview(areas[.bottom]!)
        if persistent, let d = AppState.shared.settings.defaults.dictionary(forKey: Self.sizesKey) as? [String: Double] {
            for (k, v) in d { if let s = DockSide(rawValue: k) { sizes[s] = CGFloat(v) } }
        }
    }

    // MARK: Panels

    func panel(_ id: String, create: Bool = true) -> DockPanel? {
        if let p = panels[id] { return p }
        guard create, let p = factory?(id) else { return nil }
        if persistent, let saved = Self.savedState[id] {
            if let s = saved["side"].flatMap(DockSide.init) { p.side = s }
            if let s = saved["lastDocked"].flatMap(DockSide.init), s != .float { p.lastDocked = s }
        }
        panels[id] = p
        return p
    }
    var createdPanels: [DockPanel] { Array(panels.values) }
    func isVisible(_ id: String) -> Bool { panels[id]?.visible == true }

    func show(_ id: String, focus: Bool = false) {
        guard let p = panel(id) else { return }
        let wasVisible = p.visible
        p.visible = true
        if p.side == .float { showFloating(p) }
        else { areas[p.side]!.add(p); areas[p.side]!.select(p); updateArea(p.side) }
        _ = wasVisible
        p.content.shown()
        if focus { p.content.view.window?.makeFirstResponder(firstKeyView(in: p.content.view)) }
        save()
    }

    func hide(_ id: String) {
        guard let p = panels[id], p.visible else { return }
        let hadFocus = (p.content.view.window?.firstResponder as? NSView)?.isDescendant(of: p.content.view) == true
        p.visible = false
        if p.side == .float { floats[id]?.area.remove(p); floats[id]?.orderOut(nil) } else { areas[p.side]!.remove(p); updateArea(p.side) }
        if hadFocus { main?.focusEditor() }
        save()
    }

    /// Re-reads header titles (content whose title changes calls this).
    func refreshHeaders() {
        for a in areas.values where !a.isHidden { a.reload() }
        for w in floats.values { w.area.reload() }
    }

    func toggle(_ id: String) { isVisible(id) ? hide(id) : show(id, focus: true) }

    func move(_ id: String, to side: DockSide) {
        guard let p = panel(id), p.side != side else { return }
        let wasVisible = p.visible
        if wasVisible { hide(id) }
        if side != .float { p.lastDocked = side }
        p.side = side
        show(id)
        if !wasVisible { p.content.shown() }
        p.onSideChange?()
    }

    /// Floating ↔ docked (double-click on the title).
    func toggleFloat(_ id: String) {
        guard let p = panels[id] else { return }
        move(id, to: p.side == .float ? p.lastDocked : .float)
    }

    func broadcast(_ body: (DockContent) -> Void) {
        for p in panels.values where p.visible { body(p.content) }
    }

    private func firstKeyView(in v: NSView) -> NSView {
        if v.acceptsFirstResponder && !(v is NSScrollView) { return v }
        for s in v.subviews { let f = firstKeyView(in: s); if f.acceptsFirstResponder { return f } }
        return v
    }

    // MARK: Areas

    private func updateArea(_ side: DockSide) {
        guard let a = areas[side] else { return }
        let show = !a.panels.isEmpty
        if a.isHidden == !show { a.reload(); return }
        a.isHidden = !show
        a.reload()
        let sv = side == .left || side == .right ? root : center
        layOut(sv)
        if sv === root { layOut(center) }
    }

    /// Places the two docks of a split view at their remembered sizes; the middle (editors) takes the rest.
    /// When the editors would drop below their minimum, the docks give way down to their own minimum.
    private func layOut(_ sv: NSSplitView) {
        let vertical = sv.isVertical
        let total = vertical ? sv.bounds.width : sv.bounds.height
        let across = vertical ? sv.bounds.height : sv.bounds.width
        let (first, last) = ends(sv)
        let mid: NSView = sv === root ? center : editors
        let (firstSide, lastSide): (DockSide, DockSide) = sv === root ? (.left, .right) : (.top, .bottom)
        let t = sv.dividerThickness
        let minDock = sv === root ? Self.minDock : Self.minDockHeight
        var a = first.isHidden ? 0 : max(minDock, sizes[firstSide] ?? 200)
        var b = last.isHidden ? 0 : max(minDock, sizes[lastSide] ?? 200)
        let dividers = (first.isHidden ? 0 : t) + (last.isHidden ? 0 : t)
        var short = Self.minEditor - (total - a - b - dividers)
        if short > 0 { let take = min(short, max(0, b - minDock)); b -= take; short -= take }
        if short > 0 { let take = min(short, max(0, a - minDock)); a -= take; short -= take }
        let midStart = first.isHidden ? 0 : a + t
        let midLength = max(0, total - midStart - (last.isHidden ? 0 : b + t))
        func rect(_ start: CGFloat, _ length: CGFloat) -> NSRect {
            vertical ? NSRect(x: start, y: 0, width: length, height: across) : NSRect(x: 0, y: start, width: across, height: length)
        }
        if !first.isHidden { first.frame = rect(0, a) }
        mid.frame = rect(midStart, midLength)
        if !last.isHidden { last.frame = rect(total - b, b) }
        sv.needsDisplay = true
    }

    func splitView(_ sv: NSSplitView, resizeSubviewsWithOldSize old: NSSize) { layOut(sv) }

    func splitView(_ sv: NSSplitView, shouldHideDividerAt i: Int) -> Bool {
        let (first, last) = ends(sv)
        return i == 0 ? first.isHidden : last.isHidden
    }

    func splitViewDidResizeSubviews(_ n: Notification) {
        // Only a divider drag changes the remembered sizes; window resizes squeeze docks without forgetting them.
        guard !restoring, let sv = n.object as? NSSplitView, sv.window != nil,
              n.userInfo?["NSSplitViewDividerIndex"] != nil else { return }
        for (side, a) in areas where !a.isHidden && a.frame.width > 0 && a.frame.height > 0 {
            if (side == .left || side == .right) && sv === root { sizes[side] = a.frame.width }
            if (side == .top || side == .bottom) && sv === center { sizes[side] = a.frame.height }
        }
        if persistent {
            AppState.shared.settings.defaults.set(Dictionary(uniqueKeysWithValues: sizes.map { ($0.key.rawValue, Double($0.value)) }), forKey: Self.sizesKey)
        }
    }

    // Minimum sizes: a dock can't shrink to nothing and the editors keep room.
    func splitView(_ sv: NSSplitView, constrainMinCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat {
        let (first, last) = ends(sv)
        let total = sv.isVertical ? sv.bounds.width : sv.bounds.height
        _ = total
        if i == 0 { return first.isHidden ? p : max(p, sv === root ? Self.minDock : Self.minDockHeight) }
        return max(p, (first.isHidden ? 0 : extent(first, sv)) + Self.minEditor + (last.isHidden ? 0 : 0))
    }
    func splitView(_ sv: NSSplitView, constrainMaxCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat {
        let (_, last) = ends(sv)
        let total = sv.isVertical ? sv.bounds.width : sv.bounds.height
        if i == 0 { return min(p, total - (last.isHidden ? 0 : extent(last, sv)) - Self.minEditor) }
        return last.isHidden ? p : min(p, total - (sv === root ? Self.minDock : Self.minDockHeight) - sv.dividerThickness)
    }
    private func ends(_ sv: NSSplitView) -> (NSView, NSView) {
        sv === root ? (areas[.left]!, areas[.right]!) : (areas[.top]!, areas[.bottom]!)
    }
    private func extent(_ v: NSView, _ sv: NSSplitView) -> CGFloat { sv.isVertical ? v.frame.width : v.frame.height }

    // MARK: Drag to dock (row PN1)

    /// How near an edge of the window a drop docks there.
    static let snapDistance: CGFloat = 80

    /// Where a panel dropped at `screenPoint` goes: the edge whose dock is under the point or whose border is within
    /// `snapDistance`; anywhere else, its own floating window.
    func dropTarget(at screenPoint: NSPoint) -> DockSide {
        guard let w = main?.window, w.isVisible || w.frame.width > 0 else { return .float }
        let frame = w.convertToScreen(root.convert(root.bounds, to: nil))
        guard frame.contains(screenPoint) else { return .float }
        for (side, a) in areas where !a.isHidden && a.window === w {
            if w.convertToScreen(a.convert(a.bounds, to: nil)).contains(screenPoint) { return side }
        }
        let d: [(DockSide, CGFloat)] = [(.left, screenPoint.x - frame.minX), (.right, frame.maxX - screenPoint.x),
                                        (.top, frame.maxY - screenPoint.y), (.bottom, screenPoint.y - frame.minY)]
        if let near = d.min(by: { $0.1 < $1.1 }), near.1 <= Self.snapDistance { return near.0 }
        return .float
    }

    /// The outline shown while dragging: the strip the dock would take, or the floating window's frame.
    func dropOutline(for side: DockSide, at screenPoint: NSPoint, panel p: DockPanel) -> NSRect {
        guard side != .float, let w = main?.window else {
            let size = floats[p.id]?.frame.size ?? p.floatSize ?? NSSize(width: 280, height: 420)
            return NSRect(x: screenPoint.x - 40, y: screenPoint.y - size.height + 10, width: size.width, height: size.height)
        }
        if let a = areas[side], !a.isHidden { return w.convertToScreen(a.convert(a.bounds, to: nil)) }
        let f = w.convertToScreen(root.convert(root.bounds, to: nil))
        let e = min(sizes[side] ?? 200, (side == .left || side == .right ? f.width : f.height) / 3)
        switch side {
        case .left: return NSRect(x: f.minX, y: f.minY, width: e, height: f.height)
        case .right: return NSRect(x: f.maxX - e, y: f.minY, width: e, height: f.height)
        case .top: return NSRect(x: f.minX, y: f.maxY - e, width: f.width, height: e)
        default: return NSRect(x: f.minX, y: f.minY, width: f.width, height: e)
        }
    }

    /// Drops a dragged panel: docks it, or floats it with its window's top-left corner near the pointer.
    func drop(_ id: String, at screenPoint: NSPoint) {
        guard let p = panels[id] else { return }
        let side = dropTarget(at: screenPoint)
        if side != p.side { move(id, to: side) }
        if side == .float, let f = floats[id] {
            f.setFrameTopLeftPoint(NSPoint(x: screenPoint.x - 40, y: screenPoint.y + 10))
            f.keepOnScreen(near: main?.window)
        }
        save()
    }

    // MARK: Floating

    func floatingWindow(_ id: String) -> NSWindow? { floats[id] }

    /// Makes a side dock at least `extent` wide or tall (a panel that needs room, such as the UDL window).
    func widen(_ side: DockSide, to extent: CGFloat) {
        guard side != .float, (sizes[side] ?? 0) < extent else { return }
        sizes[side] = extent
        layOut(side == .left || side == .right ? root : center)
        if side == .left || side == .right { layOut(center) }
    }

    private func showFloating(_ p: DockPanel) {
        let w = floats[p.id] ?? {
            let w = FloatingDockWindow(panel: p, manager: self)
            floats[p.id] = w
            return w
        }()
        w.area.add(p); w.area.select(p); w.area.reload()
        w.keepOnScreen(near: main?.window)
        w.orderFront(nil)
    }

    func floatingClosed(_ p: DockPanel) {
        guard p.visible else { return }
        p.visible = false
        floats[p.id]?.area.remove(p)
        save()
    }

    // MARK: Memory

    private static let stateKey = "DockPanels", sizesKey = "DockSizes"
    private static var savedState: [String: [String: String]] {
        (AppState.shared.settings.defaults.dictionary(forKey: stateKey) as? [String: [String: String]]) ?? [:]
    }

    /// With -nosession, only these panels are reopened and remembered ("project" stands for the three project panels).
    var remembered: [String]?
    func isRemembered(_ id: String) -> Bool {
        remembered.map { r in r.contains { id == $0 || ($0 == "project" && id.hasPrefix("project")) } } ?? true
    }

    func save() {
        guard persistent, !restoring else { return }
        var d = Self.savedState
        for p in panels.values where isRemembered(p.id) {
            let front = p.side != .float && areas[p.side]?.selected === p
            d[p.id] = ["side": p.side.rawValue, "lastDocked": p.lastDocked.rawValue, "visible": p.visible ? "1" : "0", "front": front ? "1" : "0"]
        }
        AppState.shared.settings.defaults.set(d, forKey: Self.stateKey)
    }

    /// Re-opens the panels that were open last time (main window).
    func restore() {
        guard persistent else { return }
        let state = Self.savedState
        restoring = true
        for (id, s) in state.sorted(by: { $0.key < $1.key }) where s["visible"] == "1" && isRemembered(id) { show(id) }
        // The tab that was in front of each shared dock comes back to the front.
        for (id, s) in state where s["visible"] == "1" && s["front"] == "1" && isRemembered(id) {
            if let p = panels[id], p.side != .float { areas[p.side]?.select(p) }
        }
        restoring = false
        save()
    }

    /// Panels that were open, for the self-test and menus.
    var visibleIDs: [String] { panels.values.filter(\.visible).map(\.id).sorted() }
}

/// A dock edge: a title row (title, close button, menu), the active panel, and a tab row when it holds several.
final class DockArea: NSView {
    let side: DockSide
    weak var manager: DockManager?
    private(set) var panels: [DockPanel] = []
    private(set) var selected: DockPanel?
    private let header = DockHeaderView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    private let tabs = NSSegmentedControl()
    static let headerHeight: CGFloat = 24, tabsHeight: CGFloat = 26

    init(side: DockSide, manager: DockManager) {
        self.side = side
        self.manager = manager
        super.init(frame: NSRect(x: 0, y: 0, width: 220, height: 200))
        header.area = self
        titleLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")
        closeButton.isBordered = false
        closeButton.bezelStyle = .regularSquare
        closeButton.toolTip = L("Close")
        closeButton.target = self
        closeButton.action = #selector(closeClicked(_:))
        tabs.segmentStyle = .automatic
        tabs.trackingMode = .selectOne
        tabs.target = self
        tabs.action = #selector(tabClicked(_:))
        tabs.controlSize = .small
        tabs.font = .systemFont(ofSize: 11)
        header.addSubview(titleLabel)
        header.addSubview(closeButton)
        addSubview(header)
        addSubview(tabs)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    func add(_ p: DockPanel) {
        if !panels.contains(where: { $0 === p }) { panels.append(p) }
        if p.content.view.superview !== self { p.content.view.removeFromSuperview(); addSubview(p.content.view) }
    }
    func remove(_ p: DockPanel) {
        panels.removeAll { $0 === p }
        if p.content.view.superview === self { p.content.view.removeFromSuperview() }
        if selected === p { selected = panels.last }
        reload()
    }
    func select(_ p: DockPanel) { selected = p; reload(); p.content.shown() }

    func reload() {
        if selected == nil || !panels.contains(where: { $0 === selected }) { selected = panels.first }
        titleLabel.stringValue = selected.map { $0.content.headerTitle ?? $0.title } ?? ""
        setAccessibilityLabel(selected.map { "\($0.title) panel" })
        tabs.segmentCount = panels.count
        for (i, p) in panels.enumerated() {
            tabs.setLabel(p.title, forSegment: i)
            tabs.setImage(NSImage(systemSymbolName: p.symbol, accessibilityDescription: nil), forSegment: i)
            tabs.setImageScaling(.scaleProportionallyDown, forSegment: i)
            tabs.setWidth(0, forSegment: i)
        }
        if let s = selected, let i = panels.firstIndex(where: { $0 === s }) { tabs.selectedSegment = i }
        tabs.isHidden = panels.count < 2
        for p in panels { p.content.view.isHidden = p !== selected }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        header.frame = NSRect(x: 0, y: 0, width: w, height: Self.headerHeight)
        closeButton.frame = NSRect(x: w - 24, y: 2, width: 20, height: 20)
        titleLabel.frame = NSRect(x: 8, y: 4, width: max(0, w - 36), height: 16)
        let tabsH = tabs.isHidden ? 0 : Self.tabsHeight
        tabs.frame = NSRect(x: 4, y: h - tabsH + 2, width: max(0, w - 8), height: tabsH - 4)
        let contentFrame = NSRect(x: 0, y: Self.headerHeight, width: w, height: max(0, h - Self.headerHeight - tabsH))
        for p in panels { p.content.view.frame = contentFrame }
    }

    override func draw(_ dirtyRect: NSRect) {
        let tone = Themes.shared.tone(for: effectiveAppearance)
        (tone?.dialog ?? NSColor.windowBackgroundColor).setFill(); bounds.fill()
        (tone?.edge ?? NSColor.separatorColor).setFill()
        NSRect(x: 0, y: Self.headerHeight - 1, width: bounds.width, height: 1).fill()
    }

    @objc private func closeClicked(_ s: Any?) {
        // ⇧-click closes every panel in this dock.
        let all = NSEvent.modifierFlags.contains(.shift)
        for p in (all ? panels : [selected].compactMap { $0 }) { manager?.hide(p.id) }
    }
    @objc private func tabClicked(_ s: NSSegmentedControl) {
        guard panels.indices.contains(s.selectedSegment) else { return }
        select(panels[s.selectedSegment])
        manager?.save()
        if NSApp.currentEvent?.clickCount == 2 { manager?.toggleFloat(panels[s.selectedSegment].id) }
    }

    /// Title-row menu: move the active panel to another edge or float it; close it.
    func headerMenu() -> NSMenu {
        let m = NSMenu()
        guard let p = selected else { return m }
        for s in DockSide.allCases where s != side {
            let it = m.addItem(withTitle: s == .float ? "Float" : "Move to \(s.title)", action: #selector(moveItem(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = s.rawValue
        }
        m.addItem(.separator())
        let c = m.addItem(withTitle: L("Close \(p.title)"), action: #selector(closeClicked(_:)), keyEquivalent: "")
        c.target = self
        return m
    }
    @objc private func moveItem(_ s: NSMenuItem) {
        guard let p = selected, let raw = s.representedObject as? String, let side = DockSide(rawValue: raw) else { return }
        let win = window as? FloatingDockWindow
        manager?.move(p.id, to: side)
        if let win, win.area.panels.isEmpty { win.orderOut(nil) }
    }
    /// Dragging the title: an outline follows the pointer showing where the panel will dock or float.
    func headerDragged(from down: NSEvent) {
        guard let p = selected, let manager, let win = window else { return }
        let start = down.locationInWindow
        var outline: NSWindow?
        defer { outline?.orderOut(nil) }
        var last = win.convertPoint(toScreen: start)
        var moved = false
        while let e = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
            let pt = e.window.map { $0.convertPoint(toScreen: e.locationInWindow) } ?? NSEvent.mouseLocation
            if e.type == .leftMouseUp { break }
            if !moved && hypot(pt.x - last.x, pt.y - last.y) < 5 { continue }
            moved = true; last = pt
            let side = manager.dropTarget(at: pt)
            let r = manager.dropOutline(for: side, at: pt, panel: p)
            if outline == nil { outline = Self.makeOutline() }
            outline?.setFrame(r, display: true)
            outline?.orderFront(nil)
        }
        guard moved else { return }
        let floatWin = win as? FloatingDockWindow
        manager.drop(p.id, at: last)
        if let floatWin, floatWin.area.panels.isEmpty { floatWin.orderOut(nil) }
    }

    private static func makeOutline() -> NSWindow {
        let w = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.level = .floating
        w.isReleasedWhenClosed = false
        let v = NSBox()
        v.boxType = .custom
        v.borderWidth = 2
        v.cornerRadius = 6
        v.borderColor = .controlAccentColor
        v.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.15)
        w.contentView = v
        return w
    }

    func headerDoubleClicked() {
        guard let p = selected else { return }
        let win = window as? FloatingDockWindow
        manager?.toggleFloat(p.id)
        if let win, win.area.panels.isEmpty { win.orderOut(nil) }
    }
}

private final class DockHeaderView: NSView {
    weak var area: DockArea?
    override var isFlipped: Bool { true }
    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2 { area?.headerDoubleClicked() } else { area?.headerDragged(from: e) }
    }
    override func menu(for event: NSEvent) -> NSMenu? { area?.headerMenu() }
}

/// A panel floating in its own small window; closing it hides the panel.
final class FloatingDockWindow: NSPanel, NSWindowDelegate {
    let area: DockArea
    weak var manager: DockManager?
    let panel: DockPanel

    init(panel: DockPanel, manager: DockManager) {
        self.panel = panel
        self.manager = manager
        area = DockArea(side: .float, manager: manager)
        let size = panel.floatSize ?? NSSize(width: 280, height: 420)
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable, .utilityWindow],
                   backing: .buffered, defer: true)
        title = panel.title
        isFloatingPanel = false
        hidesOnDeactivate = true
        becomesKeyOnlyIfNeeded = false
        isReleasedWhenClosed = false
        contentView = area
        delegate = self
        contentMinSize = NSSize(width: DockManager.minDock, height: 140)
        if manager.persistent { setFrameAutosaveName("DockFloat.\(panel.id)") }
    }

    override var canBecomeKey: Bool { true }

    /// A floating panel always comes back where it can be seen (a monitor may have been unplugged).
    func keepOnScreen(near w: NSWindow?) {
        let visible = NSScreen.screens.contains { $0.visibleFrame.intersects(frame.insetBy(dx: 40, dy: 40)) }
        if !visible || frame.origin == .zero {
            if let w { setFrameOrigin(NSPoint(x: w.frame.maxX - frame.width - 40, y: w.frame.maxY - frame.height - 80)) } else { center() }
        }
    }

    func windowWillClose(_ n: Notification) { manager?.floatingClosed(panel) }
}
