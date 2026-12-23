import AppKit
import ScintillaKit
import EditorCore

enum WindowMode { case normal, postIt, distractionFree }

enum ViewCommands {
    /// View › View Current File in (Internet Explorer has no Mac version).
    static let browsers: [(name: String, bundleID: String)] = [("Safari", "com.apple.Safari"), ("Firefox", "org.mozilla.firefox"),
                                                               ("Chrome", "com.google.Chrome"), ("Edge", "com.microsoft.edgemac")]
}

/// Watches one file for Monitoring (tail -f). Changes are passed on at most every 250 ms; deleting or renaming the
/// file ends the watch.
final class FileMonitor {
    private var source: DispatchSourceFileSystemObject?
    private var pending = false
    static let throttle = 0.25

    init?(url: URL, onChange: @escaping () -> Void, onGone: @escaping () -> Void) {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .revoke], queue: .main)
        s.setEventHandler { [weak self] in
            guard let self, let src = self.source else { return }
            if !src.data.isDisjoint(with: [.delete, .rename, .revoke]) { onGone(); return }
            guard !self.pending else { return }
            self.pending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.throttle) { [weak self] in
                guard let self, self.source != nil else { return }
                self.pending = false
                onChange()
            }
        }
        s.setCancelHandler { close(fd) }
        source = s
        s.resume()
    }
    func stop() { source?.cancel(); source = nil }
    deinit { stop() }
}

extension MainWindowController {
    /// Every app window (this one included, also when it runs outside the app delegate, as in the self-test).
    var everyWindow: [MainWindowController] {
        let all = AppDelegate.shared.controllers
        return all.contains { $0 === self } ? all : all + [self]
    }

    // MARK: Window modes

    @objc func toggleAlwaysOnTop(_ s: Any?) {
        guard let w = window else { return }
        w.level = w.level == .floating ? .normal : .floating
    }

    @objc func togglePostIt(_ s: Any?) { setWindowMode(windowMode == .postIt ? .normal : .postIt) }
    @objc func toggleDistractionFree(_ s: Any?) { setWindowMode(windowMode == .distractionFree ? .normal : .distractionFree) }

    /// Post-It hides the title bar, toolbar and tab bars but keeps the window's size; Distraction Free adds full
    /// screen and wide side margins. A corner button (or the menu item again) goes back.
    func setWindowMode(_ mode: WindowMode) {
        guard let w = window, mode != windowMode else { return }
        let old = windowMode
        windowMode = mode
        let bare = mode != .normal
        w.titleVisibility = bare ? .hidden : .visible
        w.titlebarAppearsTransparent = bare
        if bare { w.styleMask.insert(.fullSizeContentView) } else { w.styleMask.remove(.fullSizeContentView) }
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = bare }
        if bare && old == .normal { savedToolbarVisible = w.toolbar?.isVisible ?? true }
        w.toolbar?.isVisible = bare ? false : savedToolbarVisible
        w.isMovableByWindowBackground = bare
        for p in panes { p.setTabBarHidden(bare) }
        exitModeButton.removeFromSuperview()
        if bare, let content = w.contentView {
            exitModeButton.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(exitModeButton, positioned: .above, relativeTo: nil)
            NSLayoutConstraint.activate([exitModeButton.topAnchor.constraint(equalTo: content.topAnchor, constant: 4),
                                         exitModeButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -6)])
        }
        let fullScreen = w.styleMask.contains(.fullScreen)
        if mode == .distractionFree && !fullScreen { w.toggleFullScreen(nil) }
        if old == .distractionFree && mode != .distractionFree && fullScreen { w.toggleFullScreen(nil) }
        applyDistractionFreePadding()
    }

    /// Side margins in Distraction Free mode: the text column takes the middle three fifths of the screen.
    func applyDistractionFreePadding() {
        // Margins › Distraction Free (3–9): each side gets 1/(level+1) of the screen; level 4 (default) = a fifth.
        let side = windowMode == .distractionFree ? Int((window?.screen?.frame.width ?? 1440) / CGFloat(settings.distractionFreeLevel + 1)) : 0
        for p in panes {
            p.editor.send(SCI_SETMARGINLEFT, 0, side > 0 ? side : 4 + settings.paddingLeft)
            p.editor.send(SCI_SETMARGINRIGHT, 0, side > 0 ? side : settings.paddingRight)
        }
    }

    @objc func exitWindowMode(_ s: Any?) { setWindowMode(.normal) }

    // MARK: View Current File in

    @objc func viewInBrowser(_ s: NSMenuItem) {
        guard let url = current?.url, ViewCommands.browsers.indices.contains(s.tag) else { return }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ViewCommands.browsers[s.tag].bundleID) else {
            alert(L("\(ViewCommands.browsers[s.tag].name) cannot be found on this Mac.")); return
        }
        SystemOpen.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: Show Symbol, zoom

    @objc func toggleSymbol(_ s: NSMenuItem) {
        let st = settings
        switch s.tag {
        case 0: st.showWhitespace.toggle()
        case 1: st.showEOL.toggle()
        case 2: st.showNonPrinting.toggle()
        case 3: st.showControlChars.toggle()
        case 4: st.showAllCharacters = !st.showAllCharacters
        case 5: st.showIndentGuide.toggle()
        default: st.showWrapSymbol.toggle()
        }
        for c in everyWindow { c.applyViewPreferences(); c.applyDistractionFreePadding() }
    }
    @objc func toggleShowAllCharacters(_ s: Any?) {
        settings.showAllCharacters = !settings.showAllCharacters
        for c in everyWindow { c.applyViewPreferences(); c.applyDistractionFreePadding() }
    }
    @objc func toggleIndentGuide(_ s: Any?) {
        settings.showIndentGuide.toggle()
        for c in everyWindow { c.applyViewPreferences(); c.applyDistractionFreePadding() }
    }

    @objc func toggleSyncZoom(_ s: Any?) {
        settings.syncZoom.toggle()
        if settings.syncZoom { otherPane.editor.send(SCI_SETZOOM, editor.send(SCI_GETZOOM)) }
    }

    // MARK: Move / clone, tabs

    @objc func moveToOtherViewAction(_ s: Any?) { moveToOtherView(clone: false) }
    @objc func cloneToOtherViewAction(_ s: Any?) { moveToOtherView(clone: true) }

    /// Moves the document, unsaved changes and undo history included, to a new window.
    @objc func moveToNewWindow(_ s: Any?) {
        guard let doc = current else { return }
        let target = AppDelegate.shared.newWindow()
        transfer(doc, to: target)
    }

    /// Opens the file again in a new window; only for saved, unmodified files (as in the original).
    @objc func openInNewWindow(_ s: Any?) {
        guard let doc = current, let url = doc.url else { return }
        guard !doc.isModified else { alert(L("Please save \"\(doc.displayName)\" before opening it in a new window.")); return }
        let target = AppDelegate.shared.newWindow()
        target.open(url)
        target.window?.makeKeyAndOrderFront(nil)
    }

    @objc func goToTab(_ s: NSMenuItem) {
        let i = s.tag == 100 ? 0 : (s.tag == 101 ? documents.count - 1 : s.tag)
        if documents.indices.contains(i) { activate(i) }
    }

    @objc func applyTabColor(_ s: NSMenuItem) {
        guard let t = target(s) else { return }
        t.doc.tabColor = s.tag == 0 ? nil : s.tag
        reloadTabs()
        sessionDirty = true
        dock.broadcast { $0.documentsChanged() }
    }

    @objc func togglePinAction(_ s: Any?) { if let t = target(s) { togglePin(at: t.index) } }

    @objc func focusOtherView(_ s: Any?) { if bothViewsShown { focus(otherPane) } }

    // MARK: Hide lines

    /// Hides the selected lines (or the caret line); a marker on the lines around the block shows them again.
    @objc func hideLinesAction(_ s: Any?) {
        let v = editor
        var first = v.send(SCI_LINEFROMPOSITION, v.send(SCI_GETSELECTIONSTART))
        let last = v.send(SCI_LINEFROMPOSITION, v.send(SCI_GETSELECTIONEND))
        if first == 0 { first = 1 }   // the first line always stays visible
        guard first <= last else { return }
        v.send(SCI_HIDELINES, first, last)
        v.send(SCI_MARKERADD, first - 1, Marker.hiddenAbove)
        if last + 1 < v.lineCount { v.send(SCI_MARKERADD, last + 1, Marker.hiddenBelow) }
        v.send(SCI_GOTOLINE, first - 1)
    }

    /// Shows the hidden block next to a marker line. Returns false when the line carries no marker.
    @discardableResult
    func unhideLines(at line: Int) -> Bool {
        let v = editor
        let marks = v.send(SCI_MARKERGET, line)
        if marks & (1 << Marker.hiddenAbove) != 0 {
            var e = line + 1
            while e < v.lineCount && v.send(SCI_GETLINEVISIBLE, e) == 0 { e += 1 }
            if e > line + 1 { v.send(SCI_SHOWLINES, line + 1, e - 1) }
            v.send(SCI_MARKERDELETE, line, Marker.hiddenAbove)
            if e < v.lineCount { v.send(SCI_MARKERDELETE, e, Marker.hiddenBelow) }
            return true
        }
        if marks & (1 << Marker.hiddenBelow) != 0 {
            var b = line - 1
            while b > 0 && v.send(SCI_GETLINEVISIBLE, b) == 0 { b -= 1 }
            if b < line - 1 { v.send(SCI_SHOWLINES, b + 1, line - 1) }
            v.send(SCI_MARKERDELETE, line, Marker.hiddenBelow)
            v.send(SCI_MARKERDELETE, b, Marker.hiddenAbove)
            return true
        }
        return false
    }

    // MARK: Folding

    @objc func foldAll(_ s: Any?) { recorded(s) { editor.send(SCI_COLOURISE, 0, -1); editor.send(SCI_FOLDALL, Int(SC_FOLDACTION_CONTRACT)) } }
    @objc func unfoldAll(_ s: Any?) { recorded(s) { editor.send(SCI_COLOURISE, 0, -1); editor.send(SCI_FOLDALL, Int(SC_FOLDACTION_EXPAND)) } }
    @objc func foldCurrent(_ s: Any?) { recorded(s) { foldAtCaret(Int(SC_FOLDACTION_CONTRACT)) } }
    @objc func unfoldCurrent(_ s: Any?) { recorded(s) { foldAtCaret(Int(SC_FOLDACTION_EXPAND)) } }

    /// The block holding the caret; with "toggleable" folding, either command toggles.
    private func foldAtCaret(_ action: Int) {
        let v = editor
        v.send(SCI_COLOURISE, 0, -1)
        let line = v.send(SCI_LINEFROMPOSITION, v.currentPos)
        let header = v.send(SCI_GETFOLDLEVEL, line) & Int(SC_FOLDLEVELHEADERFLAG) != 0 ? line : v.send(SCI_GETFOLDPARENT, line)
        guard header >= 0 else { return }
        v.send(SCI_FOLDLINE, header, settings.foldToggleable ? Int(SC_FOLDACTION_TOGGLE) : action)
        if action == Int(SC_FOLDACTION_CONTRACT) { v.send(SCI_GOTOLINE, header) }
    }

    @objc func foldLevel(_ s: NSMenuItem) { recorded(s) { foldLevel(s.tag, action: Int(SC_FOLDACTION_CONTRACT)) } }
    @objc func unfoldLevel(_ s: NSMenuItem) { recorded(s) { foldLevel(s.tag, action: Int(SC_FOLDACTION_EXPAND)) } }

    /// Every block at depth `n` (1 = outermost).
    func foldLevel(_ n: Int, action: Int) {
        let v = editor
        v.send(SCI_COLOURISE, 0, -1)
        for line in 0..<v.lineCount {
            let lv = v.send(SCI_GETFOLDLEVEL, line)
            guard lv & Int(SC_FOLDLEVELHEADERFLAG) != 0 else { continue }
            if (lv & Int(SC_FOLDLEVELNUMBERMASK)) - Int(SC_FOLDLEVELBASE) == n - 1 { v.send(SCI_FOLDLINE, line, action) }
        }
    }

    // MARK: Summary

    @objc func showSummary(_ s: Any?) {
        guard let doc = current else { return }
        let a = NSAlert()
        a.messageText = L("Summary")
        a.informativeText = summaryText(doc)
        a.addButton(withTitle: L("OK"))
        a.runModal()
    }

    func summaryText(_ doc: EditorDocument) -> String {
        let nf = NumberFormatter(); nf.numberStyle = .decimal
        func n(_ x: Int) -> String { nf.string(from: x as NSNumber) ?? "\(x)" }
        let df = DateFormatter(); df.dateStyle = .medium; df.timeStyle = .medium
        var lines: [String] = []
        if let url = doc.url {
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            lines.append("Full file path: \(url.path)")
            if let c = attrs?[.creationDate] as? Date { lines.append("Created: \(df.string(from: c))") }
            if let m = attrs?[.modificationDate] as? Date { lines.append("Modified: \(df.string(from: m))") }
            lines.append("")
        }
        let stats = DocumentStats(editor.text)
        lines.append("Characters (without line endings): \(n(stats.characters))")
        lines.append("Words: \(n(stats.words))")
        lines.append("Lines: \(n(stats.lines))")
        lines.append("Document length: \(n(stats.bytes)) bytes")
        let sels = editor.send(SCI_GETSELECTIONS)
        var chars = 0, bytes = 0, ranges = 0
        for i in 0..<sels {
            let a = editor.send(SCI_GETSELECTIONNSTART, i), b = editor.send(SCI_GETSELECTIONNEND, i)
            if b > a { chars += editor.send(SCI_COUNTCHARACTERS, a, b); bytes += b - a; ranges += 1 }
        }
        lines.append("\(n(chars)) selected characters (\(n(bytes)) bytes) in \(n(ranges)) range\(ranges == 1 ? "" : "s")")
        return lines.joined(separator: "\n")
    }

    // MARK: Synchronized scrolling

    @objc func toggleSyncVertical(_ s: Any?) { setSync(vertical: !syncVertical) }
    @objc func toggleSyncHorizontal(_ s: Any?) { setSync(horizontal: !syncHorizontal) }

    // MARK: Monitoring (tail -f)

    @objc func toggleMonitoring(_ s: Any?) {
        guard let doc = current else { return }
        if doc.monitoring { stopMonitoring(doc) } else { startMonitoring(doc, quiet: false) }
    }

    /// The document becomes read-only, is reloaded and scrolled to the end whenever the file changes.
    func startMonitoring(_ doc: EditorDocument, quiet: Bool) {
        guard let url = doc.url, FileManager.default.fileExists(atPath: url.path) else {
            if !quiet { alert(L("The file should exist to be monitored.")) }; return
        }
        guard !doc.isModified else { if !quiet { alert(L("The document is dirty. Please save the modification before monitoring it.")) }; return }
        doc.monitor = FileMonitor(url: url, onChange: { [weak self, weak doc] in
            guard let self, let doc else { return }
            self.reload(doc, toEnd: true)
        }, onGone: { [weak self, weak doc] in
            guard let self, let doc else { return }
            self.stopMonitoring(doc)
        })
        guard doc.monitor != nil else { if !quiet { alert(L("The file should exist to be monitored.")) }; return }
        doc.monitoring = true
        withView(doc) { $0.send(SCI_SETREADONLY, 1) }
        reload(doc, toEnd: true)
        reloadTabs()
        sessionDirty = true
    }

    func stopMonitoring(_ doc: EditorDocument) {
        guard doc.monitoring || doc.monitor != nil else { return }
        doc.monitor?.stop(); doc.monitor = nil
        doc.monitoring = false
        withView(doc) { $0.send(SCI_SETREADONLY, doc.isReadOnly ? 1 : 0) }
        reloadTabs()
        sessionDirty = true
    }

    // MARK: Panels

    @objc func toggleFunctionList(_ s: Any?) { dock.toggle(PanelID.functionList) }
    @objc func toggleDocumentMap(_ s: Any?) { dock.toggle(PanelID.documentMap) }
    @objc func toggleDocumentList(_ s: Any?) { dock.toggle(PanelID.documentList) }
    @objc func toggleFolderWorkspace(_ s: Any?) { dock.toggle(PanelID.folderWorkspace) }
    @objc func toggleProjectPanel(_ s: NSMenuItem) { dock.toggle(PanelID.project(s.tag)) }
    @objc func toggleClipboardHistory(_ s: Any?) { dock.toggle(PanelID.clipboard) }
    @objc func toggleCharacterPanel(_ s: Any?) { dock.toggle(PanelID.characters) }

    // MARK: Validation

    func validateViewItem(_ item: NSMenuItem) -> Bool? {
        func on(_ b: Bool) { item.state = b ? .on : .off }
        switch item.action {
        case #selector(toggleAlwaysOnTop(_:)): on(window?.level == .floating); return true
        case #selector(togglePostIt(_:)): on(windowMode == .postIt); return true
        case #selector(toggleDistractionFree(_:)): on(windowMode == .distractionFree); return true
        case #selector(viewInBrowser(_:)): return current?.url != nil
        case #selector(toggleSymbol(_:)):
            on([settings.showWhitespace, settings.showEOL, settings.showNonPrinting, settings.showControlChars, settings.showAllCharacters,
                settings.showIndentGuide, settings.showWrapSymbol][max(0, min(6, item.tag))])
            return true
        case #selector(toggleSyncZoom(_:)): on(settings.syncZoom); return true
        case #selector(moveToOtherViewAction(_:)): return current != nil && (documents.count > 1 || !otherPane.documents.isEmpty || true)
        case #selector(cloneToOtherViewAction(_:)): return current != nil && !(current.map { otherPane.contains($0) } ?? false)
        case #selector(openInNewWindow(_:)): return current?.url != nil
        case #selector(goToTab(_:)): return item.tag >= 100 ? documents.count > 1 : item.tag < documents.count
        case #selector(applyTabColor(_:)):
            let d = target(item)?.doc
            on(item.tag != 0 && d?.tabColor == item.tag)
            return item.tag != 0 || d?.tabColor != nil
        case #selector(togglePinAction(_:)): on(target(item)?.doc.pinned == true); return true
        case #selector(focusOtherView(_:)): return bothViewsShown
        case #selector(toggleSyncVertical(_:)): on(syncVertical); return bothViewsShown || syncVertical
        case #selector(toggleSyncHorizontal(_:)): on(syncHorizontal); return bothViewsShown || syncHorizontal
        case #selector(toggleMonitoring(_:)): on(current?.monitoring == true); return current?.url != nil
        case #selector(toggleFunctionList(_:)): on(dock.isVisible(PanelID.functionList)); return true
        case #selector(toggleDocumentMap(_:)): on(dock.isVisible(PanelID.documentMap)); return true
        case #selector(toggleDocumentList(_:)): on(dock.isVisible(PanelID.documentList)); return true
        case #selector(toggleFolderWorkspace(_:)): on(dock.isVisible(PanelID.folderWorkspace)); return true
        case #selector(toggleProjectPanel(_:)): on(dock.isVisible(PanelID.project(item.tag))); return true
        case #selector(toggleClipboardHistory(_:)): on(dock.isVisible(PanelID.clipboard)); return true
        case #selector(toggleCharacterPanel(_:)): on(dock.isVisible(PanelID.characters)); return true
        case #selector(hideLinesAction(_:)): return current != nil
        default: return nil
        }
    }
}

extension EditorPane {
    /// Post-It and Distraction Free hide the tab bars.
    func setTabBarHidden(_ hidden: Bool) {
        tabBarSuppressed = hidden
        updateTabBar()
    }

    /// Hidden in Post-It / Distraction Free or by Preferences › Tab Bar › Hide; height follows Reduce.
    func updateTabBar() {
        let s = AppState.shared.settings
        let hidden = tabBarSuppressed || s.hideTabBar
        let vertical = s.verticalTabs && !hidden
        if vertical != tabBar.vertical || (vertical && horizontalTabs.first?.isActive == true) {
            NSLayoutConstraint.deactivate(vertical ? horizontalTabs : verticalTabs)
            NSLayoutConstraint.activate(vertical ? verticalTabs : horizontalTabs)
        }
        tabBar.vertical = vertical
        tabBar.isHidden = hidden
        tabBarHeight?.constant = hidden ? 0 : TabBarView.height
        tabBar.reload()
        tabBar.needsDisplay = true
    }
}
