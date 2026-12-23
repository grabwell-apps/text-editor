import AppKit
import ScintillaKit
import EditorCore

extension SelfTest {
    /// M7 part 3: find and edit leftovers.
    static func findExtrasTests(dir: URL) {
        let app = AppState.shared
        let c = MainWindowController()
        MenuBuilder.controller = c
        defer { c.window?.orderOut(nil) }
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 1000, height: 640), display: false)
        let savedFind = app.find
        defer { app.find = savedFind }

        // A Find-window action is recorded as one step with its settings, and replays with them.
        c.newDocument()
        let v = c.editor
        v.send(SCI_SETTEXT, 0, string: "a a\n")
        var s = FindState(); s.findText = "a"; s.replaceText = "b"; s.options.matchCase = true
        app.find = s
        let panel = FindPanel(main: c)
        panel.show(.replace); panel.reloadFromState()
        c.macros.startRecording()
        button(in: panel.contentView, "Replace All")?.performClick(nil)
        c.macros.stopRecording()
        check(v.text == "b b\n", "Replace All from the Find window: \(v.text)")
        let rec = c.macros.buffer
        if case let .search(step)? = rec.first {
            check(rec.count == 1 && step.action == SearchStep.Action.replaceAll && step.find == "a" && step.replace == "b" && step.options.matchCase,
                  "macro records the Find-window action with its settings")
        } else { check(false, "macro records the Find-window action: \(rec)") }
        var other = FindState(); other.findText = "zzz"; app.find = other
        v.send(SCI_SETTEXT, 0, string: "a a a\n")
        c.macros.playBuffer()
        check(v.text == "b b b\n", "recorded search replays with its own settings: \(v.text)")
        check(app.find.findText == "zzz", "playback leaves the Find window's fields as they were")

        // History keys: Down = older, Up = newer, Up past the newest restores what was typed; Shift+Forward Delete removes.
        var h = FindState(); h.findHistory.add("old"); h.findHistory.add("mid"); h.findHistory.add("new")
        app.find = h
        panel.show(.find); panel.reloadFromState()
        panel.findField.stringValue = "draft"
        panel.cycleHistory(panel.findField, older: true)
        let first = panel.findField.stringValue
        panel.cycleHistory(panel.findField, older: true)
        check(first == "new" && panel.findField.stringValue == "mid" && app.find.findText == "mid", "Down walks the Find history from the newest")
        check(panel.removeHistoryEntry(panel.findField) && app.find.findHistory.items == ["new", "old"] && panel.findField.stringValue == "old",
              "Shift+Forward Delete removes the entry shown: \(app.find.findHistory.items)")
        panel.cycleHistory(panel.findField, older: false); panel.cycleHistory(panel.findField, older: false)
        check(panel.findField.stringValue == "draft", "Up past the newest entry brings back the typed text")
        check(!panel.removeHistoryEntry(panel.findField), "text that isn't in the history isn't removed")
        panel.close()

        // Right-click in the bookmark margin: the point maps to the clicked line; the text area doesn't.
        v.send(SCI_SETTEXT, 0, string: (1...30).map { "line \($0)" }.joined(separator: "\n"))
        c.window?.contentView?.layoutSubtreeIfNeeded()
        let content = v.scrollView.contentView
        let lineY = CGFloat(v.send(SCI_POINTYFROMPOSITION, 0, v.send(SCI_POSITIONFROMLINE, 3)) + v.send(SCI_TEXTHEIGHT, 3) / 2)
        let inContent = content.convert(NSPoint(x: 40, y: lineY + content.bounds.origin.y), to: nil)
        if let ruler = v.scrollView.verticalRulerView {
            let x = ruler.convert(NSPoint(x: CGFloat(v.send(SCI_GETMARGINWIDTHN, 0)) + 3, y: 0), to: nil).x
            let hit = c.contextMenu.bookmarkMarginLine(at: NSPoint(x: x, y: inContent.y))
            check(hit == 3, "right-click in the bookmark margin finds the line: \(String(describing: hit))")
        } else { check(false, "editor has a margin ruler") }
        check(c.contextMenu.bookmarkMarginLine(at: inContent) == nil, "right-click in the text isn't a margin click")
        let bm = NSMenu(); MenuBuilder.fillBookmarkMenu(bm)
        check(bm.items.map(\.title).contains("Inverse Bookmark"), "the margin menu is the Bookmark menu")

        // Column selection to multi-editing: the rows become carets, in the order the column was made.
        let st = app.settings
        let savedMulti = (st.multiEditing, st.columnToMultiEditing)
        defer { st.multiEditing = savedMulti.0; st.columnToMultiEditing = savedMulti.1 }
        st.multiEditing = true; st.columnToMultiEditing = true
        v.send(SCI_SETTEXT, 0, string: "abc\ndef\nghi\n")
        func column(bottomUp: Bool) {
            v.send(SCI_SETSELECTIONMODE, Int(SC_SEL_RECTANGLE))
            v.send(SCI_SETRECTANGULARSELECTIONANCHOR, bottomUp ? 9 : 1); v.send(SCI_SETRECTANGULARSELECTIONCARET, bottomUp ? 1 : 9)
        }
        column(bottomUp: false)
        c.columnToMultiEdit(keyCode: 124, modifiers: [])
        check(v.send(SCI_GETSELECTIONMODE) == Int(SC_SEL_STREAM) && v.send(SCI_GETSELECTIONS) == 3, "Right arrow turns a column into 3 carets")
        column(bottomUp: false)
        c.columnToMultiEdit(keyCode: 124, modifiers: [.option, .shift])
        check(v.send(SCI_GETSELECTIONMODE) == Int(SC_SEL_RECTANGLE), "Option-arrows keep extending the column")
        c.columnToMultiEdit(keyCode: 53, modifiers: [])
        check(v.send(SCI_GETSELECTIONS) == 1 && v.send(SCI_GETCURRENTPOS) == 9, "Escape keeps only the main caret: \(v.send(SCI_GETCURRENTPOS))")
        column(bottomUp: true)
        c.columnToMultiEdit(keyCode: 124, modifiers: [])
        let firstLine = v.send(SCI_LINEFROMPOSITION, v.send(SCI_GETSELECTIONNCARET, 0))
        check(v.send(SCI_GETSELECTIONS) == 3 && firstLine == 2, "a column made bottom-up converts bottom-up (first caret on line \(firstLine))")
        st.columnToMultiEditing = false
        column(bottomUp: false)
        c.columnToMultiEdit(keyCode: 124, modifiers: [])
        check(v.send(SCI_GETSELECTIONMODE) == Int(SC_SEL_RECTANGLE), "with the setting off, the column stays a column")

        // Toggle Macro Recording: hidden, listed in the Shortcut Mapper, its key works while hidden.
        let mm = NSMenu(); MenuBuilder.fillMacroMenu(mm, macros: [])
        let tog = mm.items.first { $0.title == "Toggle Macro Recording" }
        check(tog?.isHidden == true && tog?.allowsKeyEquivalentWhenHidden == true, "Toggle Macro Recording is a shortcut-only command")
        let bar = NSMenu(); bar.addItem(withTitle: "Macro", action: nil, keyEquivalent: "").submenu = mm
        check(Shortcuts.menuCommands(bar).contains { $0.item === tog }, "the Shortcut Mapper lists Toggle Macro Recording")
        c.toggleRecordingMacro(nil); let on = c.macros.isRecording
        c.toggleRecordingMacro(nil)
        check(on && !c.macros.isRecording, "Toggle Macro Recording starts and stops recording")

        // Find in Files: the discovering stage, then the usual title.
        let prog = FindProgressWindow(title: "Find In Files progress...", job: SearchController.Job())
        prog.beginDiscovering(in: "/tmp")
        let t1 = prog.title
        prog.endDiscovering()
        check(t1 == "Discovering file candidates..." && prog.title == "Find In Files progress..." && !prog.isDiscovering,
              "Find in Files shows a discovering stage first")
        prog.close()

        // Very long search text works now but isn't kept for the next session.
        var long = FindState()
        let huge = String(repeating: "x", count: SearchHistory.longestSaved + 1)
        long.findHistory.add("short"); long.findHistory.add(huge); long.findText = huge
        check(long.forSaving.findHistory.items == ["short"] && long.forSaving.findText.isEmpty && long.findHistory.items.count == 2,
              "entries over 2,046 characters aren't saved for the next session")
        app.find = FindState()
        panel.show(.find); panel.reloadFromState()
        panel.findField.stringValue = huge
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: panel.findField))
        check(panel.statusText == FindPanel.longInputTip, "a note says very long input won't be saved")
        panel.findField.stringValue = "x"
        panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: panel.findField))
        check(panel.statusText.isEmpty, "the note goes when the text is short again")
        panel.close()

        // Status bar: double-click length → Summary, caret → Go To (not run here: both open windows).
        check(c.statusBar.counts.onDoubleClick != nil && c.statusBar.caret.onDoubleClick != nil, "status bar length and caret fields take double-clicks")

        v.send(SCI_SETSAVEPOINT)
    }

    static func button(in view: NSView?, _ title: String) -> NSButton? {
        guard let view else { return nil }
        if let b = view as? NSButton, b.title == title, !b.isHiddenOrHasHiddenAncestor { return b }
        for sub in view.subviews { if let b = button(in: sub, title) { return b } }
        return nil
    }
}
