import AppKit
import EditorCore
import ScintillaKit

// `--snapshot <png> [--size WxH] [--dark|--light] [files…]` draws the main window off screen into a PNG and exits. No window is shown,
// no focus is taken, and the user's session, settings and backups are not touched.
let args = CommandLine.arguments
_ = LaunchClock.start
let app = NSApplication.shared

// `--cli …`: the command-line tool (Contents/Resources/bin). Hands the arguments to the app and exits.
if let i = args.firstIndex(of: "--cli") {
    app.setActivationPolicy(.prohibited)
    exit(LaunchCommands.runClient(Array(args[(i + 1)...])))
}
if args.dropFirst().first == "--help" { print(LaunchCommands.usage); exit(0) }

// Snapshots and tests can pick the interface language from the environment.
if let l = ProcessInfo.processInfo.environment["TEXT_EDITOR_LANGUAGE"] { Localization.select(l) }
if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    app.setActivationPolicy(.prohibited)
    AppState.shared.persistent = false
    var size = NSSize(width: 900, height: 520)
    var files: [String] = []
    var findAll: String?, panelTab: String?, panelPNG: String?, incremental: String?, edit: String?, select: (Int, Int)?
    var dialogs: [(String, String)] = []
    var panels: [String] = [], clone = false, mode = ""
    var j = i + 2
    while j < args.count {
        if args[j] == "--dark" { app.appearance = NSAppearance(named: .darkAqua); j += 1 }
        else if args[j] == "--frame" { j += 1 }
        else if args[j] == "--light" { app.appearance = NSAppearance(named: .aqua); j += 1 }
        else if args[j] == "--size", j + 1 < args.count {
            let p = args[j + 1].split(separator: "x").compactMap { Double($0) }
            if p.count == 2 { size = NSSize(width: p[0], height: p[1]) }
            j += 2
        } else if args[j] == "--find-all", j + 1 < args.count { findAll = args[j + 1]; j += 2
        } else if args[j] == "--incremental", j + 1 < args.count { incremental = args[j + 1]; j += 2
        } else if args[j] == "--edit", j + 1 < args.count { edit = args[j + 1]; j += 2
        } else if args[j] == "--select", j + 1 < args.count {
            let p = args[j + 1].split(separator: ":").compactMap { Int($0) }
            if p.count == 2 { select = (p[0], p[1]) }
            j += 2
        } else if args[j] == "--find-panel", j + 2 < args.count { panelTab = args[j + 1]; panelPNG = args[j + 2]; j += 3
        } else if args[j] == "--dialog", j + 2 < args.count { dialogs.append((args[j + 1], args[j + 2])); j += 3
        } else if args[j] == "--panels", j + 1 < args.count { panels = args[j + 1].split(separator: ",").map(String.init); j += 2
        } else if args[j] == "--clone" { clone = true; j += 1
        } else if args[j] == "--mode", j + 1 < args.count { mode = args[j + 1]; j += 2
        } else { files.append(args[j]); j += 1 }
    }
    let c = MainWindowController()
    MenuBuilder.controller = c
    c.window!.setFrame(NSRect(origin: NSPoint(x: -10000, y: -10000), size: size), display: false)
    c.open(files.map { URL(fileURLWithPath: $0) })
    if c.documents.isEmpty { c.newDocument() }
    if clone { c.moveToOtherView(clone: true) }
    for p in panels { c.dock.show(p) }
    if mode == "postit" { c.setWindowMode(.postIt) }
    if let f = findAll {
        AppState.shared.find.findText = f
        c.search.findAll(allDocuments: true)
    }
    // --edit TEXT: typed at the start of line 2 after loading (unsaved), so Change History marks it.
    if let t = edit {
        let pos = c.editor.send(SCI_POSITIONFROMLINE, 1)
        c.editor.send(SCI_INSERTTEXT, pos, string: t)
    }
    // --select START:END: a selection (byte positions), with the editor focused as after launch.
    if let (a, b) = select {
        c.editor.takeFocus()
        c.editor.send(SCI_SETFOCUS, 1)   // drawn as in a window in front
        c.editor.send(SCI_SETSEL, a, b)
    }
    if let t = incremental {
        c.incrementalBar.isHidden = false
        c.layoutIncrementalBar()
        c.incrementalBar.field.stringValue = t
        c.incrementalBar.search(forward: true, step: false)
    }
    if let t = panelTab, let png = panelPNG {
        let p = FindPanel(main: c)
        c.findPanel = p
        p.show(FindPanel.Tab.allCases.first { "\($0)" == t } ?? .find)
        if let tabPanel = p.contentView {
            tabPanel.layoutSubtreeIfNeeded()
            let rep = tabPanel.bitmapImageRepForCachingDisplay(in: tabPanel.bounds)!
            tabPanel.cacheDisplay(in: tabPanel.bounds, to: rep)
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: png))
            print("find panel \(t): \(Int(tabPanel.bounds.width))x\(Int(tabPanel.bounds.height)), min \(Int(p.contentMinSize.width))")
        }
    }
    // `--dialog run|column|multimacro|hash|hashfiles <png>`: M3 windows.
    for (name, png) in dialogs {
        let w: NSWindow? = ["run": RunWindow.shared.window, "column": ColumnEditorWindow.shared.window,
                            "multimacro": MultiMacroWindow.shared.window, "hash": HashTextWindow(.sha256).window,
                            "hashfiles": HashFilesWindow(.md5).window][name] ?? nil
        var extra: NSWindow?
        switch name {
        case "styles":
            StyleConfigurator.shared.beginEditing()
            StyleConfigurator.shared.select(language: "Python")
            extra = StyleConfigurator.shared.window
        case "styles-global":
            StyleConfigurator.shared.beginEditing()
            StyleConfigurator.shared.select(language: StyleConfigurator.globalStylesRow, style: "globalOverride")
            extra = StyleConfigurator.shared.window
        case "prefs": PreferencesWindowController.shared.select("Dark Mode"); extra = PreferencesWindowController.shared.window
        case let n where n.hasPrefix("prefs"):
            // `prefs0` … `prefs23`: one Preferences page, in a window tall enough to show all of it.
            let p = PreferencesWindowController.shared, i = Int(n.dropFirst(5)) ?? 0
            p.select(PreferencesWindowController.pages[min(i, PreferencesWindowController.pages.count - 1)])
            p.load()
            p.window?.setContentSize(NSSize(width: 780, height: 940))
            extra = p.window
        case "udl", "udl1", "udl2", "udl3":
            let u = UDLPanel(main: c)
            u.showPage(name == "udl" ? 0 : Int(String(name.last!))!)
            let win = NSWindow(contentRect: NSRect(origin: .zero, size: UDLPanel.floatSize), styleMask: [.titled], backing: .buffered, defer: false)
            win.contentView = u.view
            extra = win
        case "shortcuts", "shortcuts-macros", "shortcuts-editor", "shortcut-sheet", "shortcut-sheet-editor":
            // The Shortcut Mapper on a tab, or its change sheet showing a conflict.
            if NSApp.mainMenu == nil {
                NSApp.mainMenu = MenuBuilder.mainMenu(appName: AppFolders.appName, recentDelegate: RecentMenuDelegate(), windowDelegate: WindowMenuDelegate())
            }
            let m = ShortcutMapper.shared
            m.main = c
            m.reload()
            m.select(tab: name == "shortcuts-macros" ? .macros : name.hasSuffix("editor") ? .editor : .menu)
            m.select(row: 3)
            if name.hasPrefix("shortcut-sheet") {
                let multi = name.hasSuffix("editor")
                let sheet = ShortcutSheet(name: multi ? "SCI_LINEDOWN" : "Open…", keys: multi ? [KeyBinding(key: SpecialKey.down, modifiers: 0)] : [],
                                          nameEditable: false, multiple: multi, defaults: []) { m.conflicts(for: $0, except: nil) }
                sheet.recorder.key = KeyBinding(key: "n", modifiers: KeyMods.command)
                sheet.panel.contentView?.layoutSubtreeIfNeeded()
                extra = sheet.panel
                withExtendedLifetime(sheet) {}
                ShortcutMapper.keep = sheet
            } else {
                extra = m.window
            }
        case "cmdline": extra = CommandLineHelpWindow.shared.window
        case "filetypes":
            let types = c.fileTypes()
            let (row, _) = MainWindowController.typePopup(types, label: "Save as type:", selected: types.firstIndex { $0.name == "Python" } ?? 0)
            let col = UI.column([row, NSButton(checkboxWithTitle: "Append extension", target: nil, action: nil)], spacing: 6)
            col.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
            w.contentView = col
            extra = w
        case "debuginfo": DebugInfoWindow.shared.show(); extra = DebugInfoWindow.shared.window
        case "extensions", "extensions-available":
            // Two bundled extensions installed (into the snapshot's settings folder), the window on one tab.
            for p in ExtensionsWindow.catalogue.prefix(2) { _ = try? ExtensionHost.shared.store.install(from: p.folder) }
            ExtensionHost.shared.reload()
            let ew = ExtensionsWindow.make()
            ew.select(tab: name == "extensions" ? .installed : .available)
            extra = ew.window
        case "update": extra = Updater.alert(for: .available(AppUpdate(version: "v9.1.0", download: URL(string: "https://example.com/the app-9.1.0.dmg"), notes: "• Faster search in big files\n• New Markdown theme"), current: AppLinks.version), userInitiated: false).map { $0.layout(); return $0.window }
        case "conversion": ConversionPanel.shared.set(text: "é", in: 0); extra = ConversionPanel.shared.window
        case "toolbar-icons":
            // Every toolbar button's icon in the current colour setting, in rows of 16.
            let rows = stride(from: 0, to: MainWindowController.toolbarItems.count, by: 16).map { start in
                UI.row(MainWindowController.toolbarItems[start..<min(start + 16, MainWindowController.toolbarItems.count)].map { spec in
                    let v = NSImageView(image: c.toolbarImage(id: spec.id, symbol: spec.symbol, label: spec.label) ?? NSImage())
                    v.widthAnchor.constraint(equalToConstant: 28).isActive = true
                    return v
                }, spacing: 6)
            }
            let col = UI.column(rows, spacing: 10)
            col.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 90), styleMask: [.titled], backing: .buffered, defer: false)
            w.contentView = col
            extra = w
        case "styler":
            extra = UDLStylerSheet(style: 16, value: UserLanguage.Style(), theme: c.theme, defaults: UserLanguage.Style()).panel
        default: break
        }
        guard let v = (w ?? extra)?.contentView else { print("unknown dialog \(name)"); continue }
        v.layoutSubtreeIfNeeded()
        let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: png))
        print("dialog \(name): \(Int(v.bounds.width))x\(Int(v.bounds.height))")
    }
    let content = c.window!.contentView!
    content.layoutSubtreeIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.4))
    content.layoutSubtreeIfNeeded()
    // --frame: the whole window, title bar and toolbar included.
    let shot = args.contains("--frame") ? (content.superview ?? content) : content
    shot.layoutSubtreeIfNeeded()
    let rep = shot.bitmapImageRepForCachingDisplay(in: shot.bounds)!
    shot.cacheDisplay(in: shot.bounds, to: rep)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[i + 1]))
    print("snapshot written: \(c.documents.count) tab(s); active \(c.current!.displayName); language \(c.current!.language.name); "
          + "encoding \(c.current!.encoding.displayName); EOL \(c.current!.lineEnding.displayName); min width \(Int(c.window!.contentMinSize.width))")
    exit(0)
}

if args.contains("--selftest") { exit(SelfTest.run()) }

// `--dump-menu <json>`: every menu command (id, name, menu), for scripts/make-npp-command-ids.py. Shows nothing.
if let i = args.firstIndex(of: "--dump-menu"), i + 1 < args.count {
    app.setActivationPolicy(.prohibited)
    AppState.shared.persistent = false
    let recent = RecentMenuDelegate(), windows = WindowMenuDelegate()
    let menu = MenuBuilder.mainMenu(appName: AppFolders.appName, recentDelegate: recent, windowDelegate: windows)
    let list = Shortcuts.menuCommands(menu, fill: true).map { ["id": $0.id, "name": $0.name, "menu": $0.category] }
    try! JSONSerialization.data(withJSONObject: list, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: args[i + 1]))
    print("\(list.count) menu commands")
    withExtendedLifetime((recent, windows)) {}
    exit(0)
}

LaunchCommands.prepare(Array(args.dropFirst()))
// Interface language (M9): -L for this launch, else the Preferences choice, else macOS's choice for the app.
Localization.select(LaunchCommands.startup.uiLanguage ?? AppState.shared.settings.interfaceLanguage)
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
