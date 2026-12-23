import AppKit
import EditorCore
import ScintillaKit

/// Notepad++'s system tray, as a menu bar extra. Settings › MISC. › Menu bar icon (menuBarIconMode: 0 no action,
/// 1 minimize to, 2 close to, 3 both) sends the main window there; `-systemtray` starts there and makes Minimize,
/// Close and Quit go there too. While there, the app leaves the Dock and the ⌘Tab switcher (like leaving Alt+Tab).
/// Click the icon to bring the window back; right-click (or ⌃-click) for the menu.
final class MenuBarExtra: NSObject {
    static let shared = MenuBarExtra()

    /// Tests turn these off: no real menu bar icon, no Dock changes, no activation.
    var createsIcon = true
    var changesPolicy = true
    var pasteboard = NSPasteboard.general
    /// `-systemtray`: the icon stays, and Minimize / Close / Quit hide to it.
    var sticky = false
    private(set) var hidden = false
    private(set) var iconShown = false
    private var item: NSStatusItem?
    private var quitting = false
    private var hiddenWindows: [NSWindow] = []

    private var controller: MainWindowController? { AppDelegate.shared.controller }
    private var mode: Int { AppState.shared.settings.menuBarIconMode }

    // MARK: The menu

    let menu: NSMenu = {
        let m = NSMenu()
        for (title, action) in [(L("Activate \(AppFolders.appName)"), #selector(activate(_:))), ("New", #selector(newDocument(_:))), // l10n
                                (L("New and Paste"), #selector(newAndPaste(_:))), ("Open…", #selector(open(_:))), // l10n
                                (L("Find in Files…"), #selector(findInFiles(_:))), ("", nil), (L("Close Menu Bar Icon"), #selector(quit(_:)))] as [(String, Selector?)] { // l10n
            if action == nil { m.addItem(.separator()); continue }
            m.addItem(withTitle: L(UIText(key: title)), action: action, keyEquivalent: "")
        }
        return m
    }()

    override init() {
        super.init()
        for i in menu.items { i.target = self }
    }

    @objc func activate(_ sender: Any?) { restore() }
    @objc func newDocument(_ sender: Any?) { restore(); controller?.newDocument() }
    @objc func newAndPaste(_ sender: Any?) {
        restore()
        guard let c = controller else { return }
        c.newDocument()
        if let s = pasteboard.string(forType: .string) { c.editor.send(SCI_ADDTEXT, s.utf8.count, string: s) }
    }
    @objc func open(_ sender: Any?) { restore(); controller?.openDocumentAction(nil) }
    /// Only the Find in Files dialog comes up; the main window stays in the menu bar (results wait in it).
    @objc func findInFiles(_ sender: Any?) {
        if changesPolicy { NSApp.activate(ignoringOtherApps: true) }
        controller?.findInFilesAction(nil)
    }
    /// Notepad++'s "Close Tray Icon": quits completely.
    @objc func quit(_ sender: Any?) {
        quitting = true
        if hidden { restore(activate: false) }
        NSApp.terminate(nil)
        quitting = false
    }

    // MARK: Icon

    private func showIcon() {
        guard !iconShown else { return }
        iconShown = true
        guard createsIcon else { return }
        let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        it.button?.image = NSImage(systemSymbolName: "doc.plaintext", accessibilityDescription: AppFolders.appName)
        it.button?.toolTip = AppFolders.appName
        it.button?.target = self
        it.button?.action = #selector(clicked(_:))
        it.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item = it
    }

    private func removeIcon() {
        guard iconShown else { return }
        iconShown = false
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    @objc private func clicked(_ sender: Any?) {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true, let item {
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        } else {
            hidden ? restore() : hide()
        }
    }

    // MARK: Hiding and showing

    /// Every app window goes; the app leaves the Dock and ⌘Tab.
    func hide() {
        showIcon()
        hiddenWindows = NSApp.windows.filter { $0.isVisible && !$0.className.contains("StatusBar") }
        for w in hiddenWindows {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.orderOut(nil)
        }
        hidden = true
        if changesPolicy { NSApp.setActivationPolicy(.accessory) }
    }

    func restore(activate: Bool = true) {
        guard hidden else { if activate && changesPolicy { NSApp.activate(ignoringOtherApps: true) }; return }
        hidden = false
        if changesPolicy { NSApp.setActivationPolicy(.regular) }
        let windows = hiddenWindows.isEmpty ? [controller?.window].compactMap { $0 } : hiddenWindows
        hiddenWindows = []
        for w in windows { w.orderFront(nil) }
        controller?.window?.makeKeyAndOrderFront(nil)
        if activate && changesPolicy { NSApp.activate(ignoringOtherApps: true) }
        if !sticky { removeIcon() }
    }

    /// Before the main window opens: `-systemtray` starts in the menu bar.
    func startHidden() {
        sticky = true
        showIcon()
        hide()
    }

    // MARK: Hooks (main window and quit)

    /// Minimize on the main window: true when it went to the menu bar instead.
    func interceptMinimize() -> Bool {
        guard sticky || mode == 1 || mode == 3 else { return false }
        hide(); return true
    }

    /// Close on the main window: true when it went to the menu bar instead of quitting.
    func interceptClose() -> Bool {
        guard sticky || mode == 2 || mode == 3 else { return false }
        hide(); return true
    }

    /// Quit from inside the app (menu or ⌘Q) under -systemtray: hide instead. Quit requests from outside (log out,
    /// restart, the Dock, scripts) and Close Menu Bar Icon still quit.
    func interceptQuit() -> Bool {
        guard sticky, !quitting, NSAppleEventManager.shared().currentAppleEvent == nil else { return false }
        hide(); return true
    }

    /// Tests: back to the start.
    func reset() { restore(activate: false); sticky = false; removeIcon() }

    /// Files opened from outside while hidden bring the window back.
    func restoreForOpen() { if hidden { restore(activate: false) } }
}

/// The main window: Minimize can go to the menu bar instead of the Dock.
final class MainWindow: NSWindow {
    var isPrimary = false
    override func performMiniaturize(_ sender: Any?) {
        if isPrimary, MenuBarExtra.shared.interceptMinimize() { return }
        super.performMiniaturize(sender)
    }
    override func miniaturize(_ sender: Any?) {
        if isPrimary, MenuBarExtra.shared.interceptMinimize() { return }
        super.miniaturize(sender)
    }
}
