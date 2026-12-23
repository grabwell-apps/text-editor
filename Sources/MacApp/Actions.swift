import AppKit
import ScintillaKit
import EditorCore
import UniformTypeIdentifiers

/// Menu commands. Tab-menu items carry the clicked tab's index as `representedObject`; menu-bar items act on the
/// active document.
extension MainWindowController {
    func target(_ sender: Any?) -> (index: Int, doc: EditorDocument)? {
        if let i = (sender as? NSMenuItem)?.representedObject as? Int, documents.indices.contains(i) { return (i, documents[i]) }
        return current.map { (active, $0) }
    }

    @objc func newDocumentAction(_ s: Any?) { recorded(s) { newDocument() } }

    @objc func openDocumentAction(_ s: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = startDirectory(for: current)
        let keep = configureOpenPanel(panel)
        let answer = panel.runModal()
        withExtendedLifetime(keep) {}
        guard answer == .OK else { return }
        noteUsedDirectory(panel.directoryURL)
        open(panel.urls)
    }

    @objc func saveDocumentAction(_ s: Any?) {
        recorded(s) {
            guard let t = target(s) else { return }
            if t.doc.isUntitled && t.index != active { activate(t.index) }
            save(t.doc)
        }
    }
    @objc func saveDocumentAsAction(_ s: Any?) { if let t = target(s) { saveAs(t.doc) } }
    @objc func saveCopyAs(_ s: Any?) { if let t = target(s) { saveAs(t.doc, copy: true) } }
    @objc func saveAllAction(_ s: Any?) { recorded(s) { saveAll() } }

    @objc func closeTabAction(_ s: Any?) { recorded(s) { if let t = target(s) { closeTab(t.index) } } }
    @objc func closeAll(_ s: Any?) { closeEverywhere() }
    @objc func closeOthers(_ s: Any?) { if let t = target(s) { closeDocuments(documents.filter { $0 !== t.doc }) } }
    @objc func closeLeft(_ s: Any?) { if let t = target(s) { closeDocuments(Array(documents[..<t.index])) } }
    @objc func closeRight(_ s: Any?) { if let t = target(s) { closeDocuments(Array(documents[(t.index + 1)...])) } }
    @objc func closeUnchanged(_ s: Any?) { closeDocuments(documents.filter { !$0.isModified }) }
    @objc func closeAllButPinned(_ s: Any?) { closeDocuments(documents.filter { !$0.pinned }) }
    /// File › Open Containing Folder › Folder as Workspace: the file's folder goes into the Folder as Workspace panel.
    @objc func containingFolderAsWorkspace(_ s: Any?) {
        guard let u = (target(s)?.doc ?? current)?.url else { Feedback.beep(); return }
        addWorkspaceFolder(u.deletingLastPathComponent())
    }
    @objc func openFolderAsWorkspace(_ s: Any?) {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true
        p.message = L("Choose folders to add to Folder as Workspace")
        p.prompt = L("Add")
        guard p.runModal() == .OK else { return }
        for u in p.urls { addWorkspaceFolder(u) }
    }

    @objc func reloadFromDisk(_ s: Any?) {
        guard let t = target(s), t.doc.url != nil else { return }
        if t.doc.isModified, ask(L("Are you sure you want to reload the current file and lose the changes made in \(AppFolders.appName)?"),
                                 buttons: [L("Reload"), L("Cancel")]) != 0 { return }
        reload(t.doc)
    }

    @objc func renameDocument(_ s: Any?) {
        guard let t = target(s) else { return }
        let doc = t.doc
        if let url = doc.url {
            let panel = NSSavePanel()
            panel.title = L("Rename")
            panel.prompt = L("Rename")
            panel.directoryURL = url.deletingLastPathComponent()
            panel.nameFieldStringValue = url.lastPathComponent
            guard panel.runModal() == .OK, let to = panel.url?.standardizedFileURL, to != url else { return }
            if documents.contains(where: { $0 !== doc && $0.url?.standardizedFileURL == to }) { alert(L("The file is already opened in \(AppFolders.appName).")); return }
            do {
                if FileManager.default.fileExists(atPath: to.path) { try FileManager.default.removeItem(at: to) }
                try FileManager.default.moveItem(at: url, to: to)
            } catch { alert(L("Cannot rename \"\(url.lastPathComponent)\".\n\(error.localizedDescription)")); return }
            doc.url = to
            doc.recordDiskState()
            let lang = app.catalog.detect(fileName: to.lastPathComponent, firstLine: withView(doc) { $0.firstLine() }, fallback: doc.language)
            if lang.id != doc.language.id && !doc.isLarge { setLanguage(lang, for: doc) }
        } else {
            let a = NSAlert()
            a.messageText = L("Rename Current Tab")
            a.informativeText = L("New name")
            let field = NSTextField(string: doc.untitledName)
            field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
            a.accessoryView = field
            a.addButton(withTitle: L("OK")); a.addButton(withTitle: L("Cancel"))
            a.window.initialFirstResponder = field
            while a.runModal() == .alertFirstButtonReturn {
                let name = field.stringValue
                if name.trimmingCharacters(in: .whitespaces).isEmpty {
                    alert(L("The specified name cannot be empty, or it cannot contain only space(s) or TAB(s).")); continue
                }
                if documents.contains(where: { $0 !== doc && $0.isUntitled && $0.untitledName == name }) {
                    alert(L("The specified name is already in use on another tab.")); continue
                }
                doc.untitledName = name
                if let old = doc.backupURL {
                    let new = SnapshotBackup.newURL(for: name)
                    if (try? FileManager.default.moveItem(at: old, to: new)) != nil { doc.backupURL = new }
                }
                break
            }
        }
        refreshChrome()
        sessionDirty = true
    }

    @objc func moveToTrash(_ s: Any?) {
        guard let t = target(s), let url = t.doc.url else { return }
        guard ask(L("The file \"\(url.path)\" will be moved to the Trash and this document will be closed.\nContinue?"),
                  buttons: [L("Move to Trash"), L("Cancel")]) == 0 else { return }
        do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) } catch { alert(L("Delete File failed")); return }
        if let i = documents.firstIndex(where: { $0 === t.doc }) { removeDocument(at: i) }
    }

    @objc func revealInFinder(_ s: Any?) {
        if let url = target(s)?.doc.url { SystemOpen.reveal([url]) }
    }

    @objc func openInTerminal(_ s: Any?) {
        guard let folder = target(s)?.doc.url?.deletingLastPathComponent() else { return }
        let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
            ?? URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        SystemOpen.open([folder], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    func defaultViewer(for url: URL?) -> URL? {
        guard let url, let app = NSWorkspace.shared.urlForApplication(toOpen: url) else { return nil }
        return app.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL ? nil : app
    }

    @objc func openInDefaultViewer(_ s: Any?) {
        guard let url = target(s)?.doc.url, let viewer = defaultViewer(for: url) else { return }
        SystemOpen.open([url], withApplicationAt: viewer, configuration: NSWorkspace.OpenConfiguration())
    }

    func copyString(_ s: String?) {
        guard let s else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
    @objc func copyFullPath(_ s: Any?) { if let t = target(s) { copyString(t.doc.url?.path ?? t.doc.untitledName) } }
    @objc func copyFileName(_ s: Any?) { if let t = target(s) { copyString(t.doc.displayName) } }
    @objc func copyFolderPath(_ s: Any?) { copyString(target(s)?.doc.url?.deletingLastPathComponent().path) }

    @objc func toggleReadOnly(_ s: Any?) {
        guard let t = target(s) else { return }
        t.doc.lockedInApp.toggle()
        _ = withView(t.doc) { $0.send(SCI_SETREADONLY, t.doc.isReadOnly ? 1 : 0) }
        refreshChrome()
        sessionDirty = true
    }

    @objc func moveTabToStart(_ s: Any?) { if let t = target(s) { moveTab(from: t.index, to: 0) } }
    @objc func moveTabToEnd(_ s: Any?) { if let t = target(s) { moveTab(from: t.index, to: documents.count - 1) } }
    @objc func selectDocumentFromMenu(_ s: NSMenuItem) { activate(s.tag) }
    @objc func nextTab(_ s: Any?) {
        if switchDocument(forward: true) { return }
        if documents.count > 1 { activate((active + 1) % documents.count) }
    }
    @objc func previousTab(_ s: Any?) {
        if switchDocument(forward: false) { return }
        if documents.count > 1 { activate((active - 1 + documents.count) % documents.count) }
    }
    @objc func moveTabForward(_ s: Any?) { if active + 1 < documents.count { moveTab(from: active, to: active + 1) } }
    @objc func moveTabBackward(_ s: Any?) { if active > 0 { moveTab(from: active, to: active - 1) } }

    @objc func sortTabs(_ s: NSMenuItem) {
        let activeDoc = current
        let lengths = Dictionary(uniqueKeysWithValues: documents.map { d in (ObjectIdentifier(d), withView(d) { $0.send(SCI_GETLENGTH) }) })
        func key(_ d: EditorDocument) -> String {
            switch s.tag / 2 {
            case 0: return d.displayName.lowercased()
            case 1: return (d.url?.path ?? d.untitledName).lowercased()
            default: return (d.url?.pathExtension ?? "").lowercased()
            }
        }
        let ascending = s.tag % 2 == 0
        documents.sort { a, b in
            switch s.tag / 2 {
            case 3: let x = lengths[ObjectIdentifier(a)]!, y = lengths[ObjectIdentifier(b)]!; return ascending ? x < y : x > y
            case 4: let x = a.diskModDate ?? a.created, y = b.diskModDate ?? b.created; return ascending ? x < y : x > y
            default:
                let r = key(a).localizedStandardCompare(key(b))
                return ascending ? r == .orderedAscending : r == .orderedDescending
            }
        }
        active = documents.firstIndex { $0 === activeDoc } ?? 0
        tabBar.reload()
        sessionDirty = true
    }

    // MARK: Encoding, line endings, language

    @objc func setEncoding(_ s: NSMenuItem) {
        guard let doc = current, let enc = s.representedObject as? TextEncoding, enc != doc.encoding else { return }
        if let url = doc.url, FileManager.default.fileExists(atPath: url.path) {
            if doc.isModified, ask(L("Reading the file as \(enc.displayName) reloads it from disk.\nYour unsaved changes will be lost and can't be undone. Continue?"),
                                   buttons: [L("Continue"), L("Cancel")]) != 0 { return }
            reload(doc, encoding: enc)
        } else {
            doc.encoding = enc
            refreshChrome()
        }
        sessionDirty = true
    }

    @objc func convertEncoding(_ s: NSMenuItem) {
        guard let doc = current, let enc = s.representedObject as? TextEncoding, enc != doc.encoding else { return }
        doc.encoding = enc
        doc.forcedDirty = true
        refreshChrome()
        sessionDirty = true
    }

    @objc func setLineEnding(_ s: NSMenuItem) {
        guard let doc = current, !doc.isReadOnly else { return }
        let le = LineEnding.allCases[s.tag]
        editor.send(SCI_CONVERTEOLS, le.scintillaMode)
        editor.send(SCI_SETEOLMODE, le.scintillaMode)
        doc.lineEnding = le
        refreshChrome()
        sessionDirty = true
    }

    @objc func setLanguageAction(_ s: NSMenuItem) {
        guard let doc = current, let id = s.representedObject as? String, let lang = app.catalog.language(id: id) else { return }
        setLanguage(lang, for: doc)
    }

    // MARK: View

    @objc func toggleWordWrap(_ s: Any?) { settings.wordWrap.toggle(); applyWrap() }
    @objc func zoomInAction(_ s: Any?) { editor.send(SCI_ZOOMIN) }
    @objc func zoomOutAction(_ s: Any?) { editor.send(SCI_ZOOMOUT) }
    @objc func zoomResetAction(_ s: Any?) { editor.send(SCI_SETZOOM, 0) }

    // MARK: Recent files and sessions

    @objc func openRecent(_ s: NSMenuItem) {
        guard let p = s.representedObject as? String else { return }
        if !FileManager.default.fileExists(atPath: p) {
            app.recent.remove(p)
        }
        open(URL(fileURLWithPath: p))
    }
    @objc func openAllRecent(_ s: Any?) { for p in app.recent.paths { open(URL(fileURLWithPath: p)) } }
    @objc func clearRecent(_ s: Any?) { app.recent.clear() }
    @objc func restoreRecentClosed(_ s: Any?) {
        if let p = app.recent.popMostRecent() { open(URL(fileURLWithPath: p)) }
    }

    @objc func loadSessionAction(_ s: Any?) {
        let panel = NSOpenPanel()
        // Our sessions (JSON), Notepad++ sessions (XML), and files with the session extension.
        panel.allowedContentTypes = [.json, .xml] + (settings.sessionExtension.isEmpty ? [] :
            [UTType(filenameExtension: settings.sessionExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". ")))].compactMap { $0 })
        panel.message = L("Choose a \(AppFolders.appName) or Notepad++ session file")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadSessionFile(url, allowNewWindow: false)
    }

    @objc func saveSessionAction(_ s: Any?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Session.json"
        // "Save Folder as Workspace": only while the panel is open; remembered.
        let folders = NSButton(checkboxWithTitle: L("Save Folder as Workspace"), target: nil, action: nil)
        let panelOpen = dock.isVisible(PanelID.folderWorkspace)
        folders.isEnabled = panelOpen
        folders.state = settings.saveSessionFolders && panelOpen ? .on : .off
        let box = UI.column([folders], spacing: 0)
        box.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        panel.accessoryView = box
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if panelOpen { settings.saveSessionFolders = folders.state == .on }
        var session = makeSession(includeUntitled: false, includeBackups: false)
        if folders.state == .on {
            session.folders = panelContent(PanelID.folderWorkspace, as: FolderWorkspacePanel.self)?.roots.map(\.url.path)
        }
        do { try session.write(to: url) }
        catch { alert(L("Cannot save the session.\n\(error.localizedDescription)")) }
    }

    // MARK: Validation

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let t = target(item)
        let doc = t?.doc
        // -fullReadOnlySavingForbidden: no saving, and read-only can't be switched off.
        if LaunchCommands.savingForbidden, let a = item.action,
           [#selector(saveDocumentAction(_:)), #selector(saveDocumentAsAction(_:)), #selector(saveCopyAs(_:)), #selector(saveAllAction(_:)),
            #selector(renameDocument(_:)), #selector(toggleReadOnly(_:)), #selector(clearReadOnlyAll(_:))].contains(a) {
            if a == #selector(toggleReadOnly(_:)) { item.state = doc?.lockedInApp == true ? .on : .off }
            return false
        }
        switch item.action {
        case #selector(setEncoding(_:)):
            item.state = (item.representedObject as? TextEncoding) == doc?.encoding ? .on : .off
        case #selector(convertEncoding(_:)):
            item.state = .off
            return (item.representedObject as? TextEncoding) != doc?.encoding
        case #selector(setLineEnding(_:)):
            item.state = doc?.lineEnding == LineEnding.allCases[item.tag] ? .on : .off
            return doc?.isReadOnly == false
        case #selector(setLanguageAction(_:)):
            item.state = (item.representedObject as? String) == doc?.language.id ? .on : .off
        case #selector(toggleReadOnly(_:)):
            item.state = doc?.lockedInApp == true ? .on : .off
            return doc?.fileReadOnly == false
        case #selector(toggleFileLocked(_:)):
            var u = doc?.url
            u?.removeAllCachedResourceValues()
            let locked = (try? u?.resourceValues(forKeys: [.isUserImmutableKey]))??.isUserImmutable == true
            item.state = locked ? .on : .off
            return doc?.url != nil
        case #selector(toggleWordWrap(_:)):
            item.state = settings.wordWrap ? .on : .off
        case #selector(revealInFinder(_:)), #selector(openInTerminal(_:)), #selector(moveToTrash(_:)), #selector(reloadFromDisk(_:)),
             #selector(copyFolderPath(_:)):
            return doc?.url != nil
        case #selector(openInDefaultViewer(_:)):
            return defaultViewer(for: doc?.url) != nil
        case #selector(saveDocumentAction(_:)):
            return (item.representedObject == nil) || doc?.isModified == true || doc?.isUntitled == true
        case #selector(saveAllAction(_:)):
            return allDocuments.contains { $0.isModified }
        case #selector(closeLeft(_:)):
            return (t?.index ?? 0) > 0
        case #selector(closeRight(_:)):
            return (t?.index ?? 0) < documents.count - 1
        case #selector(closeOthers(_:)), #selector(nextTab(_:)), #selector(previousTab(_:)), #selector(sortTabs(_:)):
            return documents.count > 1
        case #selector(moveTabForward(_:)): return active < documents.count - 1
        case #selector(moveTabBackward(_:)): return active > 0
        case #selector(moveTabToStart(_:)): return (t?.index ?? 0) > 0
        case #selector(moveTabToEnd(_:)): return (t?.index ?? 0) < documents.count - 1
        case #selector(restoreRecentClosed(_:)), #selector(openAllRecent(_:)), #selector(clearRecent(_:)):
            return !app.recent.paths.isEmpty
        case #selector(selectDocumentFromMenu(_:)): return true
        default:
            if let r = validateSearchItem(item) { return r }
            if let r = validateEditItem(item) { return r }
            if let r = validateMacroItem(item) { return r }
            if let r = validateCodecItem(item) { return r }
            if let r = validateViewItem(item) { return r }
            if let r = validatePanelItem(item) { return r }
        }
        return true
    }
}
