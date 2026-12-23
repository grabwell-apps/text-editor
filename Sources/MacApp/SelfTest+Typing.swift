import AppKit
import ScintillaKit
import EditorCore

extension SelfTest {
    /// Keys reach the editor: after launch-style focusing, switching tabs, and returning from the results panel.
    static func typingTests(dir: URL) {
        let c = MainWindowController()
        MenuBuilder.controller = c
        defer { c.window?.orderOut(nil) }
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 900, height: 600), display: false)
        c.newDocument()
        func type(_ ch: String, _ code: UInt16) {
            guard let w = c.window, let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: code) else { return }
            w.sendEvent(ev)
        }
        c.focusEditor()
        check(c.window?.firstResponder === c.editor.content(), "the editor's text view (not its container) takes the keyboard focus")
        type("a", 0)
        check(c.editor.text == "a", "a typed key reaches the editor")
        c.newDocument()
        c.focus(c.panes[0], makeKey: true)
        type("b", 11)
        check(c.editor.text == "b", "typing works in a new tab")
        c.activate(0)
        c.focus(c.panes[0], makeKey: true)
        type("c", 8)
        check(c.editor.text == "ac", "typing works after switching back to a tab")
        c.searchResultsWindow(nil)
        c.searchResultsWindow(nil)
        type("d", 2)
        check(c.editor.text == "acd", "typing works after going to the results panel and back")
        c.setResultsVisible(false)

        // Mouse clicks move the caret, whatever happened before.
        c.editor.send(SCI_SETTEXT, 0, string: "alpha beta\ngamma delta\nepsilon zeta\neta theta\n")
        // Clicks go to the view AppKit's hit test finds (the test window can't become key, so the window wouldn't
        // deliver them itself); a click that lands on the wrong view does nothing, as in the app.
        func deliver(_ inWindow: NSPoint, count: Int = 1) {
            guard let w = c.window, let root = w.contentView?.superview,
                  let hit = root.hitTest(root.convert(inWindow, from: nil)) else { return }
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                guard let e = NSEvent.mouseEvent(with: type, location: inWindow, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1) else { continue }
                if type == .leftMouseDown { hit.mouseDown(with: e) } else { hit.mouseUp(with: e) }
            }
        }
        func click(at pos: Int, in v: ScintillaView? = nil, count: Int = 1) -> Int {
            let ed = v ?? c.editor
            guard let content = ed.content() else { return -1 }
            let p = NSPoint(x: CGFloat(ed.send(SCI_POINTXFROMPOSITION, 0, pos)) + 2, y: CGFloat(ed.send(SCI_POINTYFROMPOSITION, 0, pos)) + 4)
            deliver(content.convert(p, to: nil), count: count)
            return ed.currentPos
        }
        // The click must put the caret on the target's line (Scintilla's point-from-position counts the margins, which
        // on the Mac sit outside the text view, so the exact column is a few characters off).
        func lands(_ pos: Int, emptySelection: Bool = false) -> Bool {
            let caret = click(at: pos)
            return c.editor.send(SCI_LINEFROMPOSITION, caret) == c.editor.send(SCI_LINEFROMPOSITION, pos)
                && (!emptySelection || c.editor.send(SCI_GETSELECTIONEMPTY) == 1)
        }
        let gamma = c.editor.send(SCI_POSITIONFROMLINE, 1) + 2, eta = c.editor.send(SCI_POSITIONFROMLINE, 3) + 1
        var clickLog: [String] = []
        if !lands(gamma) { clickLog.append("plain") }
        type("x", 7)
        if !lands(eta) { clickLog.append("after typing") }
        c.editor.send(SCI_SETSEL, 0, 20)
        if !lands(gamma, emptySelection: true) { clickLog.append("inside a selection") }
        c.editor.send(SCI_SETSEL, 0, 5)
        if !lands(eta, emptySelection: true) { clickLog.append("outside a selection") }
        c.searchResultsWindow(nil)
        if !lands(gamma) { clickLog.append("from the results panel") }
        c.setResultsVisible(false)
        if !lands(eta) || !lands(gamma) { clickLog.append("two quick clicks in different places") }
        // Right of a line's end (the text view used to end at the longest line drawn).
        if let content = c.editor.content() {
            let y = CGFloat(c.editor.send(SCI_POINTYFROMPOSITION, 0, gamma)) + 4
            deliver(content.convert(NSPoint(x: content.visibleRect.maxX - 30, y: y), to: nil))
            if c.editor.currentPos != c.editor.send(SCI_GETLINEENDPOSITION, 1) { clickLog.append("right of the line end") }
        }
        check(clickLog.isEmpty, "a mouse click moves the caret (failed: \(clickLog))")
        check(c.editor.send(SCI_GETCARETLINELAYER) == Int(SC_LAYER_BASE), "the current line is drawn under a selection, so selections show on it")

        // Unsaved marks: off by default (no dot on the tab or in the close button, no "* "); the Tab Bar setting brings them back.
        let s = AppState.shared.settings
        c.refreshChrome()
        let i = c.panes[0].active
        check(c.current?.isModified == true && c.panes[0].tabState(i) == .saved && c.window?.isDocumentEdited == false
              && s.unsavedPrefix(true).isEmpty && c.panes[0].tabModified(i), "unsaved documents aren't marked by default")
        s.showUnsavedMarks = true
        c.settingsChanged()
        check(c.panes[0].tabState(i) == .modified && c.window?.isDocumentEdited == true && s.unsavedPrefix(true) == "* ",
              "Tab Bar › Show unsaved changes marks them again")
        s.showUnsavedMarks = false
        c.settingsChanged()
        check(c.window?.isDocumentEdited == false, "…and switching it off clears the close button's dot")

        // Toolbar: below the title with icons from the left by default; Mac style puts it in the title bar.
        check(c.window?.toolbarStyle == .expanded && !MainWindowController.defaultToolbar.contains(NSToolbarItem.Identifier.flexibleSpace.rawValue),
              "the toolbar sits below the title with its icons from the left")
        s.toolbarBelowTitle = false
        c.settingsChanged()
        check(c.window?.toolbarStyle == .unifiedCompact, "Toolbar › In the title bar gives the Mac layout")
        s.toolbarBelowTitle = true
        c.settingsChanged()

        // Colourful icons (the default) are full-colour images, so the toolbar doesn't draw them in grey; Default stays grey.
        let specs = MainWindowController.toolbarItems
        check(s.toolbarTint == MainWindowController.colourfulTint
              && specs.allSatisfy { c.toolbarImage(id: $0.id, symbol: $0.symbol, label: $0.label)?.isTemplate == false }
              && specs.allSatisfy { MainWindowController.colourfulIcons[$0.id] != nil },
              "every toolbar button has its own colours by default")
        s.toolbarTint = 0
        check(specs.allSatisfy { c.toolbarImage(id: $0.id, symbol: $0.symbol, label: $0.label)?.isTemplate == true },
              "Icon colour › Default keeps the grey template icons")
        s.toolbarTint = MainWindowController.colourfulTint

        // Change History: its own thin column (3 pt by default), green for unsaved lines, width and colours adjustable.
        let ed = c.editor
        let theme = Theme.current(for: ed.effectiveAppearance)
        check(ed.send(SCI_GETMARGINWIDTHN, Marker.historyMargin) == 3 && ed.send(SCI_GETMARGINMASKN, 1) & Marker.historyMask == 0
              && ed.send(SCI_GETMARGINMASKN, Marker.historyMargin) == Marker.historyMask
              && theme.data.globals["changeModified"]?.bg == 0x3FA34D,
              "Change History is a thin green bar in its own column")
        s.changeHistoryWidth = 6
        c.settingsChanged()
        check(ed.send(SCI_GETMARGINWIDTHN, Marker.historyMargin) == 6, "Margins › Change History bar width applies at once")
        s.changeHistoryInMargin = false
        c.settingsChanged()
        check(ed.send(SCI_GETMARGINWIDTHN, Marker.historyMargin) == 0, "…and the column goes when the margin display is off")
        s.changeHistoryInMargin = true
        s.changeHistoryWidth = 3
        c.settingsChanged()
        let themeName = Themes.shared.themeName(dark: Themes.shared.isDark(NSApp.effectiveAppearance))
        Preferences.setThemeColour("changeModified", 0x2255CC)
        check(Theme.current(for: NSApp.effectiveAppearance).data.globals["changeModified"]?.fg == 0x2255CC,
              "the Unsaved colour well saves the colour into the theme in use")
        Themes.shared.store.reset(themeName)
        Themes.shared.reloadThemes()
    }
}
