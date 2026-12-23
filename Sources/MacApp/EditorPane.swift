import AppKit
import ScintillaKit
import EditorCore

/// One of the window's two views: a tab bar over an editor, with its own list of documents. A document can be in
/// both views at once (a clone); each view keeps its own caret and scroll position for it.
final class EditorPane: NSObject, ScintillaNotificationProtocol, TabBarDelegate {
    weak var main: MainWindowController?
    let index: Int
    let editor: ScintillaView
    let tabBar = TabBarView()
    let container = PaneContainerView()
    var documents: [EditorDocument] = []
    var active = 0
    var current: EditorDocument? { documents.indices.contains(active) ? documents[active] : nil }

    struct ViewState { var caret = 0, anchor = 0, firstLine = 0; var folds: [Int] = [] }
    private var states: [ObjectIdentifier: ViewState] = [:]
    var tabBarHeight: NSLayoutConstraint?
    var tabBarSuppressed = false
    private(set) var horizontalTabs: [NSLayoutConstraint] = []
    private(set) var verticalTabs: [NSLayoutConstraint] = []

    init(index: Int, main: MainWindowController) {
        self.index = index
        self.main = main
        editor = ScintillaView(frame: NSRect(x: 0, y: 0, width: 480, height: 400))
        super.init()
        container.pane = self
        for v in [tabBar, editor] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; container.addSubview(v) }
        let h = tabBar.heightAnchor.constraint(equalToConstant: TabBarView.height)
        tabBarHeight = h
        tabBar.heightConstraint = h
        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: container.topAnchor), tabBar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            editor.bottomAnchor.constraint(equalTo: container.bottomAnchor), editor.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        // Tabs across the top, or (Preferences › Tab Bar › Vertical) in a column on the left.
        horizontalTabs = [tabBar.trailingAnchor.constraint(equalTo: container.trailingAnchor), h,
                          editor.topAnchor.constraint(equalTo: tabBar.bottomAnchor), editor.leadingAnchor.constraint(equalTo: container.leadingAnchor)]
        verticalTabs = [tabBar.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                        tabBar.widthAnchor.constraint(equalToConstant: TabBarView.verticalWidth),
                        editor.topAnchor.constraint(equalTo: container.topAnchor), editor.leadingAnchor.constraint(equalTo: tabBar.trailingAnchor)]
        NSLayoutConstraint.activate(horizontalTabs)
        tabBar.delegate = self
        editor.delegate = self
        EditorLook.setUpView(editor)
        Shortcuts.applyEditor(editor)
    }

    func contains(_ d: EditorDocument) -> Bool { documents.contains { $0 === d } }
    func index(of d: EditorDocument) -> Int? { documents.firstIndex { $0 === d } }

    // MARK: Per-view caret and scroll state

    /// Remembers where the current document's caret and scroll position are in this view.
    func saveState() {
        guard let d = current, editor.send(SCI_GETDOCPOINTER) == d.docPointer else { return }
        let s = ViewState(caret: editor.currentPos, anchor: editor.anchor, firstLine: editor.send(SCI_GETFIRSTVISIBLELINE), folds: editor.contractedFolds)
        states[ObjectIdentifier(d)] = s
        d.caret = s.caret; d.anchorPos = s.anchor; d.firstVisibleLine = s.firstLine
    }
    func state(of d: EditorDocument) -> ViewState {
        states[ObjectIdentifier(d)] ?? ViewState(caret: d.caret, anchor: d.anchorPos, firstLine: d.firstVisibleLine)
    }
    func setState(_ s: ViewState, for d: EditorDocument) { states[ObjectIdentifier(d)] = s }
    func forget(_ d: EditorDocument) { states[ObjectIdentifier(d)] = nil }

    // MARK: Scintilla

    func notification(_ n: UnsafeMutablePointer<SCNotification>!) { main?.notification(n, from: self) }

    // MARK: TabBarDelegate (focus this view first, then act as the window would)

    var tabCount: Int { documents.count }
    var activeTab: Int { active }
    func tabTitle(_ i: Int) -> String { main?.tabName(documents[i]) ?? documents[i].displayName }
    func tabToolTip(_ i: Int) -> String { documents[i].toolTip }
    func tabState(_ i: Int) -> TabBarView.TabState {
        let d = documents[i]
        if d.monitoring { return .monitoring }
        let marked = d.isModified && AppState.shared.settings.showUnsavedMarks
        return marked ? .modified : (d.isReadOnly ? .readOnly : .saved)
    }
    func tabModified(_ i: Int) -> Bool { documents[i].isModified }
    func tabColor(_ i: Int) -> Int? { documents[i].tabColor }
    func tabPinned(_ i: Int) -> Bool { documents[i].pinned }
    func selectTab(_ i: Int) { main?.focus(self); if i != active { main?.activate(i) } else { main?.focusEditor() } }
    func closeTab(_ i: Int) { main?.focus(self); main?.closeTab(i) }
    func moveTab(from: Int, to: Int) { main?.focus(self); main?.moveTab(from: from, to: to) }
    func newTab() { main?.focus(self); main?.newDocument() }
    func togglePin(_ i: Int) { main?.focus(self); main?.togglePin(at: i) }
    func contextMenu(forTab i: Int) -> NSMenu {
        main?.focus(self)
        if i != active { main?.activate(i) }
        let builtIn = MenuBuilder.tabMenu(for: i, document: documents[i])
        // The user's tabContextMenu.xml (row 87@5); its commands act on this tab where the built-in menu has them.
        guard let f = ContextMenus.load(.tab), let main else { return builtIn }
        let m = NSMenu()
        ContextMenus.build(f, into: m, commands: Shortcuts.menuCommands(NSApp.mainMenu), table: ContextMenus.nppTable, local: builtIn, target: main)
        return m.items.isEmpty ? builtIn : m
    }
    func documentListMenu() -> NSMenu { main?.focus(self); return main?.documentListMenu() ?? NSMenu() }
    func tabDraggedOut(_ i: Int, at screenPoint: NSPoint, clone: Bool) { main?.tabDraggedOut(from: self, index: i, at: screenPoint, clone: clone) }
    func tabHovered(_ i: Int?) { main?.tabHovered(i.map { documents[$0] }, in: self) }
}

/// Holds a view's tab bar and editor.
final class PaneContainerView: NSView {
    weak var pane: EditorPane?
}
