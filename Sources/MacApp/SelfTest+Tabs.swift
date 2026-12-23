import AppKit
import ScintillaKit
import EditorCore

extension SelfTest {
    /// M7 part 6: vertical and multi-line tab bars, ⌘⇧-wheel to the first or last tab.
    static func tabLayoutTests(dir: URL) {
        let st = AppState.shared.settings
        let saved = (st.verticalTabs, st.multiLineTabs)
        defer { st.verticalTabs = saved.0; st.multiLineTabs = saved.1 }
        let c = MainWindowController()
        MenuBuilder.controller = c
        defer { c.window?.orderOut(nil) }
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 700, height: 500), display: false)
        for _ in 0..<12 { c.newDocument() }
        let bar = c.pane.tabBar
        // Two rounds: multi-line tabs measure their rows during layout and grow the bar on the next turn of the run
        // loop, and a release build can get through one round before that turn comes.
        func settle() {
            for _ in 0..<2 {
                c.window?.contentView?.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            c.window?.contentView?.layoutSubtreeIfNeeded()
        }

        st.verticalTabs = true; st.multiLineTabs = false
        c.settingsChanged(); settle()
        check(bar.vertical && bar.frame.width == TabBarView.verticalWidth && c.pane.editor.frame.minX >= bar.frame.maxX - 1
              && bar.rowCount == c.pane.documents.count, "Vertical: tabs in a column left of the editor")

        st.verticalTabs = false; st.multiLineTabs = true
        c.settingsChanged(); settle()
        check(!bar.vertical && bar.rowCount > 1 && abs(bar.frame.height - CGFloat(bar.rowCount) * TabBarView.height) < 1
              && c.pane.editor.frame.maxY <= bar.frame.minY + 1, "Multi-line: tabs wrap and the bar grows (\(bar.rowCount) rows; bar \(Int(bar.frame.height)) pt high, \(Int(bar.frame.minY)) from the bottom; editor top \(Int(c.pane.editor.frame.maxY)))")

        st.multiLineTabs = false
        c.settingsChanged(); settle()
        check(bar.rowCount == 1 && bar.frame.height == TabBarView.height, "one row again with both off")

        // ⌘⇧-wheel: first / last tab.
        func wheel(_ lines: Int32, _ flags: CGEventFlags) -> NSEvent? {
            guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0) else { return nil }
            cg.flags = flags
            return NSEvent(cgEvent: cg)
        }
        c.activate(5)
        if let up = wheel(1, [.maskCommand, .maskShift]) { _ = bar.wheel(up) }
        check(c.pane.active == 0, "⌘⇧-wheel up goes to the first tab")
        if let down = wheel(-1, [.maskCommand, .maskShift]) { _ = bar.wheel(down) }
        check(c.pane.active == c.pane.documents.count - 1, "⌘⇧-wheel down goes to the last tab")

        // Drag a panel's title to dock it (row PN1): the drop target follows the pointer.
        c.window?.contentView?.layoutSubtreeIfNeeded()
        let dock = c.dock!
        let f = c.window!.convertToScreen(dock.root.convert(dock.root.bounds, to: nil))
        check(dock.dropTarget(at: NSPoint(x: f.minX + 20, y: f.midY)) == .left && dock.dropTarget(at: NSPoint(x: f.midX, y: f.minY + 10)) == .bottom
              && dock.dropTarget(at: NSPoint(x: f.midX, y: f.midY)) == .float && dock.dropTarget(at: NSPoint(x: f.maxX + 300, y: f.midY)) == .float,
              "drop targets: near an edge docks there, elsewhere floats")
        dock.show(PanelID.clipboard)
        dock.drop(PanelID.clipboard, at: NSPoint(x: f.minX + 20, y: f.midY))
        check(dock.panel(PanelID.clipboard, create: false)?.side == .left, "dropping near the left edge docks the panel on the left")
        dock.drop(PanelID.clipboard, at: NSPoint(x: f.midX, y: f.midY))
        let floated = dock.floatingWindow(PanelID.clipboard)
        check(dock.panel(PanelID.clipboard, create: false)?.side == .float && floated?.isVisible == true, "dropping in the middle floats it")
        dock.drop(PanelID.clipboard, at: NSPoint(x: f.midX, y: f.maxY - 10))
        check(dock.panel(PanelID.clipboard, create: false)?.side == .top && floated?.isVisible == false, "dropping near the top docks it there")
        let outline = dock.dropOutline(for: .right, at: .zero, panel: dock.panel(PanelID.clipboard, create: false)!)
        check(abs(outline.maxX - f.maxX) < 1 && outline.height == f.height, "the outline shows the strip the dock would take")
        dock.hide(PanelID.clipboard)
    }
}
