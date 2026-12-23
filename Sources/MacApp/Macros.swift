import AppKit
import ScintillaKit
import EditorCore

/// Macro recording and playback, saved macros, Run commands and the Run dialog (M3).
final class MacroController {
    unowned let main: MainWindowController
    init(main: MainWindowController) { self.main = main }

    var users: UserCommands { UserCommands(defaults: main.settings.defaults) }
    private var editor: ScintillaView { main.editor }

    private(set) var isRecording = false
    /// The current (unsaved) recording.
    private(set) var buffer: [MacroStep] = []
    private var commandDepth = 0
    private var playing = false
    var isPlaying: Bool { playing }
    func appendStep(_ s: MacroStep) { buffer.append(s) }
    /// Runs `body` without Scintilla recording the edits it makes.
    func pauseEditorRecording(_ body: () -> Void) {
        commandDepth += 1
        editor.send(SCI_STOPRECORD)
        body()
        editor.send(SCI_STARTRECORD)
        commandDepth -= 1
    }

    // MARK: Recording

    func startRecording() {
        guard !isRecording else { return }
        buffer = []
        isRecording = true
        editor.send(SCI_STARTRECORD)
        NSCursor.pointingHand.set()
    }

    func stopRecording() {
        guard isRecording else { return }
        isRecording = false
        editor.send(SCI_STOPRECORD)
        NSCursor.iBeam.set()
    }

    /// Runs a menu command, noting it in the recording. The editor's own recording pauses meanwhile, so the edits
    /// the command makes aren't recorded twice.
    func run(command function: String, tag: Int, _ body: () -> Void) {
        guard isRecording, commandDepth == 0, !playing else { body(); return }
        buffer.append(.command(Self.selectorName(function), tag: tag))
        commandDepth += 1
        editor.send(SCI_STOPRECORD)
        body()
        editor.send(SCI_STARTRECORD)
        commandDepth -= 1
    }

    /// Automatic edits (auto-indent, auto-pairs, close tags) aren't recorded: Scintilla would store them with absolute
    /// positions, and playing back a typed Enter re-runs auto-indent anyway.
    func paused(_ body: () -> Void) {
        guard isRecording, commandDepth == 0 else { body(); return }
        editor.send(SCI_STOPRECORD)
        body()
        editor.send(SCI_STARTRECORD)
    }

    /// "trimTrailingSpace(_:)" → "trimTrailingSpace:".
    static func selectorName(_ function: String) -> String {
        guard let p = function.firstIndex(of: "(") else { return function }
        let base = function[..<p]
        let labels = function[function.index(after: p)...].dropLast().split(separator: ":", omittingEmptySubsequences: false).dropLast()
        return labels.enumerated().map { i, l in i == 0 ? base + ":" : (l == "_" ? ":" : l + ":") }.joined()
    }

    /// SCN_MACRORECORD: keeps the message and copies any text it points to.
    func noteEditorMessage(_ n: SCNotification) {
        guard isRecording, commandDepth == 0 else { return }
        let m = Int32(n.message), w = Int(bitPattern: n.wParam), l = n.lParam
        var text: String?
        switch m {
        case SCI_REPLACESEL, SCI_INSERTTEXT, SCI_SEARCHNEXT, SCI_SEARCHPREV:
            if l != 0, let p = UnsafePointer<CChar>(bitPattern: l) { text = String(cString: p) }
        case SCI_ADDTEXT, SCI_APPENDTEXT:
            if l != 0, let p = UnsafeRawPointer(bitPattern: l) { text = String(decoding: Data(bytes: p, count: w), as: UTF8.self) }
        default: break
        }
        buffer.append(.editor(message: Int(m), wParam: w, lParam: text == nil ? l : 0, text: text))
    }

    // MARK: Playback

    private func playOnce(_ steps: [MacroStep]) {
        for s in steps {
            switch s {
            case let .editor(m, w, l, text):
                if let text {
                    if Int32(m) == SCI_ADDTEXT || Int32(m) == SCI_APPENDTEXT {
                        let bytes = Array(text.utf8)
                        bytes.withUnsafeBufferPointer { if let b = $0.baseAddress { _ = editor.send(Int32(m), bytes.count, Int(bitPattern: b)) } }
                    } else {
                        editor.send(Int32(m), w, string: text)
                    }
                } else {
                    editor.send(Int32(m), w, l)
                }
            case let .command(name, tag):
                let item = NSMenuItem(title: "", action: Selector(name), keyEquivalent: "")
                item.tag = tag
                NSApp.sendAction(Selector(name), to: main, from: item)
            case let .search(step):
                main.search.perform(step)
            }
        }
    }

    /// Plays a macro `times` times, or until the end of the file; all of it is one undo step.
    func play(_ steps: [MacroStep], times: Int = 1, untilEndOfFile: Bool = false) {
        guard !isRecording, !steps.isEmpty, main.current != nil else { return }
        playing = true
        editor.send(SCI_BEGINUNDOACTION)
        if untilEndOfFile {
            var direction = 0, guardCount = 0
            while guardCount < 1_000_000 {
                guardCount += 1
                let lineBefore = editor.send(SCI_LINEFROMPOSITION, editor.currentPos), linesBefore = editor.lineCount
                playOnce(steps)
                let lineAfter = editor.send(SCI_LINEFROMPOSITION, editor.currentPos)
                if lineAfter == lineBefore && editor.lineCount >= linesBefore { break }
                let d = lineAfter > lineBefore ? 1 : (lineAfter < lineBefore ? -1 : 0)
                if direction != 0 && d != 0 && d != direction { break }
                if d != 0 { direction = d }
            }
        } else {
            for _ in 0..<max(1, times) { playOnce(steps) }
        }
        editor.send(SCI_ENDUNDOACTION)
        playing = false
    }

    func playBuffer() { play(buffer) }

    func playSaved(_ index: Int, times: Int = 1, untilEndOfFile: Bool = false) {
        let list = users.macros
        guard list.indices.contains(index), ensureTrusted() else { return }
        play(list[index].steps, times: times, untilEndOfFile: untilEndOfFile)
    }

    var hasBuffer: Bool { !buffer.isEmpty }

    // MARK: Saving

    func saveBuffer() {
        guard !buffer.isEmpty, let w = main.window else { return }
        CommandSaveSheet.run(on: w, title: L("Save Current Recorded Macro"), name: "") { [self] name, key in
            var list = users.macros
            list.append(Macro(name: name, key: key, steps: buffer))
            users.macros = list
            rebuildMenus()
        }
    }

    func deleteMacro(_ i: Int) {
        var list = users.macros
        guard list.indices.contains(i), main.ask(L("Delete the macro \"\(list[i].name)\"?"), buttons: [L("Delete"), L("Cancel")]) == 0 else { return }
        list.remove(at: i); users.macros = list; rebuildMenus()
    }

    func deleteRunCommand(_ i: Int) {
        var list = users.runCommands
        guard list.indices.contains(i), main.ask(L("Delete the command \"\(list[i].name)\"?"), buttons: [L("Delete"), L("Cancel")]) == 0 else { return }
        list.remove(at: i); users.runCommands = list; rebuildMenus()
    }

    // MARK: Security

    /// Saved macros and commands that were changed outside the app don't run until reviewed and validated.
    func ensureTrusted() -> Bool {
        if users.isTrusted { return true }
        let answer = main.ask(L("Security Warning\n\nThe saved macros and Run commands were changed outside \(AppFolders.appName), or have no trust record. ")
                              + L("They won't run until you review them and choose Run › Validate Saved Commands and Macros."),
                              buttons: [L("Review"), L("Cancel")])
        if answer == 0 { showForReview() }
        return false
    }

    func showForReview() {
        struct Dump: Encodable { let macros: [Macro]; let runCommands: [RunCommand] }
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(Dump(macros: users.macros, runCommands: users.runCommands)) else { return }
        main.newDocument()
        main.editor.load(utf8: data)
        if let d = main.current, let json = main.app.catalog.language(id: "json") { main.setLanguage(json, for: d) }
        main.current?.lockedInApp = true
        main.editor.send(SCI_SETREADONLY, 1)
        main.refreshChrome()
    }

    // MARK: Run commands

    /// The variables the Run dialog and saved commands can use.
    func runVariables() -> [String: String] {
        var v = RunVariables.fileVariables(path: main.current?.url?.path, untitledName: main.current?.untitledName ?? "")
        let e = editor
        let r = e.selectionRange
        v["CURRENT_WORD"] = !r.isEmpty ? e.textRange(r) : (e.wordAtCaret().map { e.textRange($0) } ?? "")
        v["NPP_DIRECTORY"] = Bundle.main.bundlePath
        v["NPP_FULL_FILE_PATH"] = Bundle.main.executablePath ?? Bundle.main.bundlePath
        let line = e.send(SCI_LINEFROMPOSITION, e.currentPos)
        v["CURRENT_LINE"] = String(line + 1)
        v["CURRENT_COLUMN"] = String(e.send(SCI_GETCOLUMN, e.currentPos) + 1)
        v["CURRENT_LINESTR"] = main.lineText(line)
        return v
    }

    enum RunOutcome: Equatable { case opened, launched, failed(String) }

    /// Opens a URL, a file or an app, or runs the text as a shell command. `done` reports a shell command's failure
    /// once it ends (exit 126/127: not found or not executable).
    @discardableResult
    func execute(_ raw: String, done: ((String?) -> Void)? = nil) -> RunOutcome {
        let cmd = RunVariables.expand(raw, variables: runVariables()).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return .failed(L("The command is empty.")) }
        if let u = URL(string: cmd), let scheme = u.scheme?.lowercased(), ["http", "https", "ftp", "mailto", "file"].contains(scheme) {
            return SystemOpen.open(u) ? .opened : .failed(L("No application can open \(cmd)."))
        }
        let unquoted = cmd.count > 1 && cmd.hasPrefix("\"") && cmd.hasSuffix("\"") ? String(cmd.dropFirst().dropLast()) : cmd
        let path = (unquoted as NSString).expandingTildeInPath
        if path.hasPrefix("/"), FileManager.default.fileExists(atPath: path) {
            return SystemOpen.open(URL(fileURLWithPath: path)) ? .opened : .failed(L("No application can open \(path)."))
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", cmd]
        if let dir = main.current?.url?.deletingLastPathComponent() { p.currentDirectoryURL = dir }
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        p.terminationHandler = { proc in
            let status = proc.terminationStatus
            let text = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            DispatchQueue.main.async {
                done?(status == 126 || status == 127 ? "\(text.trimmingCharacters(in: .whitespacesAndNewlines))\n(error code \(status))" : nil)
            }
        }
        do { try p.run() } catch { return .failed(error.localizedDescription) }
        return .launched
    }

    func runSaved(_ index: Int) {
        let list = users.runCommands
        guard list.indices.contains(index), ensureTrusted() else { return }
        report(execute(list[index].command) { [weak self] err in if let err { self?.showRunError(list[index].command, err) } }, list[index].command)
    }

    func report(_ outcome: RunOutcome, _ command: String) {
        if case let .failed(why) = outcome { showRunError(command, why) }
    }

    func showRunError(_ command: String, _ why: String) {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = L("Run - Error")
        a.informativeText = L("\(why)\n\nCommand: \(command)")
        a.runModal()
    }

    func saveRunCommand(_ command: String, on window: NSWindow) {
        CommandSaveSheet.run(on: window, title: L("Save Run Command"), name: "") { [self] name, key in
            var list = users.runCommands
            list.append(RunCommand(name: name, key: key, command: command))
            users.runCommands = list
            rebuildMenus()
        }
    }

    // MARK: Menus

    func rebuildMenus() {
        guard let main = NSApp.mainMenu else { return }
        if let m = main.item(english: "Macro")?.submenu { MenuBuilder.fillMacroMenu(m, macros: users.macros) }
        if let m = main.item(english: "Run")?.submenu { MenuBuilder.fillRunMenu(m, commands: users.runCommands) }
        Shortcuts.applyMenus()
    }
}

// MARK: - Menu actions

extension MainWindowController {
    @objc func startRecordingMacro(_ s: Any?) { macros.startRecording() }
    @objc func stopRecordingMacro(_ s: Any?) { macros.stopRecording() }
    @objc func toggleRecordingMacro(_ s: Any?) { macros.isRecording ? macros.stopRecording() : macros.startRecording() }
    @objc func playbackMacro(_ s: Any?) { macros.playBuffer() }
    @objc func saveRecordedMacro(_ s: Any?) { macros.saveBuffer() }
    @objc func runMacroMultipleTimes(_ s: Any?) { MultiMacroWindow.shared.show(for: self) }
    @objc func runSavedMacro(_ s: NSMenuItem) { macros.playSaved(s.tag) }
    @objc func deleteSavedMacro(_ s: NSMenuItem) { macros.deleteMacro(s.tag) }
    @objc func runDialog(_ s: Any?) { RunWindow.shared.show(for: self) }
    @objc func runSavedCommand(_ s: NSMenuItem) { macros.runSaved(s.tag) }
    @objc func deleteSavedCommand(_ s: NSMenuItem) { macros.deleteRunCommand(s.tag) }
    @objc func validateSavedCommands(_ s: Any?) { macros.users.trust() }

    func validateMacroItem(_ item: NSMenuItem) -> Bool? {
        switch item.action {
        case #selector(startRecordingMacro(_:)): return !macros.isRecording && current != nil
        case #selector(stopRecordingMacro(_:)): return macros.isRecording
        case #selector(playbackMacro(_:)): return !macros.isRecording && macros.hasBuffer && canEdit
        case #selector(saveRecordedMacro(_:)): return !macros.isRecording && macros.hasBuffer
        case #selector(runMacroMultipleTimes(_:)): return !macros.isRecording && (macros.hasBuffer || !macros.users.macros.isEmpty)
        case #selector(runSavedMacro(_:)): return !macros.isRecording && canEdit
        default: return nil
        }
    }
}

// MARK: - Save (name + shortcut) sheet

enum CommandSaveSheet {
    static let keys: [String] = (65...90).map { String(UnicodeScalar($0)!) } + (48...57).map { String(UnicodeScalar($0)!) }
        + (1...12).map { "F\($0)" }

    /// Asks for a name and an optional shortcut (modifiers + key). An empty name is refused.
    static func run(on window: NSWindow, title: String, name: String, done: @escaping (String, KeyBinding?) -> Void) {
        let a = NSAlert()
        a.messageText = title
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 84))
        let nameLabel = NSTextField(labelWithString: L("Name:"))
        nameLabel.frame = NSRect(x: 0, y: 58, width: 60, height: 20)
        let field = NSTextField(frame: NSRect(x: 64, y: 56, width: 256, height: 24))
        field.stringValue = name
        let mods: [(String, NSEvent.ModifierFlags)] = [("⌃", .control), ("⌥", .option), ("⇧", .shift), ("⌘", .command)]
        var checks: [NSButton] = []
        for (i, (t, _)) in mods.enumerated() {
            let c = NSButton(checkboxWithTitle: t, target: nil, action: nil)
            c.frame = NSRect(x: CGFloat(i) * 48, y: 24, width: 46, height: 20)
            checks.append(c); box.addSubview(c)
        }
        checks[3].state = .on
        let keyPop = NSPopUpButton(frame: NSRect(x: 196, y: 20, width: 124, height: 26), pullsDown: false)
        keyPop.addItem(withTitle: L("None"))
        keyPop.addItems(withTitles: keys)
        let hint = NSTextField(labelWithString: L("Shortcut"))
        hint.frame = NSRect(x: 0, y: 0, width: 300, height: 18)
        hint.textColor = .secondaryLabelColor
        for v in [nameLabel, field, keyPop, hint] { box.addSubview(v) }
        a.accessoryView = box
        a.addButton(withTitle: L("OK")); a.addButton(withTitle: L("Cancel"))
        a.window.initialFirstResponder = field
        a.beginSheetModal(for: window) { r in
            guard r == .alertFirstButtonReturn else { return }
            let n = field.stringValue.trimmingCharacters(in: .whitespaces)
            guard !n.isEmpty else { Feedback.beep(); return }
            var key: KeyBinding?
            if keyPop.indexOfSelectedItem > 0 {
                var flags: NSEvent.ModifierFlags = []
                for (c, m) in zip(checks, mods) where c.state == .on { flags.insert(m.1) }
                let title = keyPop.titleOfSelectedItem!
                let k = title.hasPrefix("F") && title.count > 1 ? MenuBuilder.fkey(Int(title.dropFirst())!) : title.lowercased()
                key = KeyBinding(key: k, modifiers: flags.rawValue)
            }
            done(n, key)
        }
    }
}

// MARK: - Run a Macro Multiple Times

final class MultiMacroWindow: NSWindowController {
    static let shared = MultiMacroWindow()
    private weak var main: MainWindowController?
    private let macroPop = NSPopUpButton()
    private let timesRadio = NSButton(radioButtonWithTitle: L("Run"), target: nil, action: nil)
    private let eofRadio = NSButton(radioButtonWithTitle: L("Run until the end of file"), target: nil, action: nil)
    private let timesField = NSTextField(string: "1")

    init() {
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 330, height: 170), styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: true)
        w.title = L("Run a Macro Multiple Times")
        w.isFloatingPanel = false
        super.init(window: w)
        let v = w.contentView!
        let label = NSTextField(labelWithString: L("Macro to run:"))
        label.frame = NSRect(x: 20, y: 132, width: 100, height: 20)
        macroPop.frame = NSRect(x: 118, y: 127, width: 192, height: 26)
        timesRadio.frame = NSRect(x: 20, y: 96, width: 60, height: 20)
        timesField.frame = NSRect(x: 80, y: 94, width: 60, height: 22)
        let timesLabel = NSTextField(labelWithString: L("times"))
        timesLabel.frame = NSRect(x: 146, y: 96, width: 60, height: 20)
        eofRadio.frame = NSRect(x: 20, y: 68, width: 280, height: 20)
        timesRadio.target = self; timesRadio.action = #selector(modeChanged(_:))
        eofRadio.target = self; eofRadio.action = #selector(modeChanged(_:))
        timesRadio.state = .on
        timesField.formatter = { let f = NumberFormatter(); f.minimum = 0; f.maximum = 1_000_000; f.allowsFloats = false; return f }()
        let run = NSButton(title: L("Run"), target: self, action: #selector(runMacro(_:)))
        run.keyEquivalent = "\r"
        run.frame = NSRect(x: 226, y: 16, width: 90, height: 32)
        let cancel = NSButton(title: L("Cancel"), target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = NSRect(x: 132, y: 16, width: 90, height: 32)
        for x in [label, macroPop, timesRadio, timesField, timesLabel, eofRadio, run, cancel] as [NSView] { v.addSubview(x) }
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(for main: MainWindowController) {
        guard !main.macros.isRecording else { return }
        self.main = main
        macroPop.removeAllItems()
        if main.macros.hasBuffer { macroPop.addItem(withTitle: L("Current recorded macro")); macroPop.lastItem?.tag = -1 }
        for (i, m) in main.macros.users.macros.enumerated() { macroPop.addItem(withTitle: m.name); macroPop.lastItem?.tag = i }
        guard macroPop.numberOfItems > 0 else { return }
        if let w = window, let mw = main.window, !w.isVisible {
            w.setFrameOrigin(NSPoint(x: mw.frame.midX - w.frame.width / 2, y: mw.frame.midY - w.frame.height / 2))
        }
        showWindow(nil)
    }

    @objc private func modeChanged(_ s: NSButton) {
        timesRadio.state = s === timesRadio ? .on : .off
        eofRadio.state = s === eofRadio ? .on : .off
        timesField.isEnabled = timesRadio.state == .on
    }

    var times: Int { max(1, timesField.integerValue) }

    @objc func runMacro(_ s: Any?) {
        guard let main, let item = macroPop.selectedItem else { return }
        if timesField.integerValue < 1 { timesField.integerValue = 1 }
        let untilEOF = eofRadio.state == .on
        if item.tag < 0 { main.macros.play(main.macros.buffer, times: times, untilEndOfFile: untilEOF) }
        else { main.macros.playSaved(item.tag, times: times, untilEndOfFile: untilEOF) }
    }
    @objc private func cancel(_ s: Any?) { window?.orderOut(nil) }
}

// MARK: - Run… dialog

final class RunWindow: NSWindowController, NSWindowDelegate {
    static let shared = RunWindow()
    private weak var main: MainWindowController?
    let combo = NSComboBox()
    private var history: [String] = []

    init() {
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 116), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        w.title = L("Run…")
        super.init(window: w)
        w.delegate = self
        let v = w.contentView!
        let label = NSTextField(labelWithString: L("The Program to Run"))
        label.frame = NSRect(x: 20, y: 82, width: 300, height: 18)
        combo.frame = NSRect(x: 20, y: 54, width: 446, height: 26)
        combo.completes = true
        let browse = NSButton(title: "…", target: self, action: #selector(browse(_:)))
        browse.frame = NSRect(x: 470, y: 50, width: 36, height: 32)
        browse.toolTip = L("Choose a program or file")
        let plus = NSButton(title: "+", target: self, action: #selector(variables(_:)))
        plus.frame = NSRect(x: 506, y: 50, width: 36, height: 32)
        plus.toolTip = L("Insert a variable")
        let run = NSButton(title: L("Run"), target: self, action: #selector(runCommand(_:)))
        run.keyEquivalent = "\r"
        run.frame = NSRect(x: 452, y: 10, width: 92, height: 32)
        let save = NSButton(title: L("Save…"), target: self, action: #selector(save(_:)))
        save.frame = NSRect(x: 356, y: 10, width: 92, height: 32)
        let cancel = NSButton(title: L("Cancel"), target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = NSRect(x: 260, y: 10, width: 92, height: 32)
        for x in [label, combo, browse, plus, run, save, cancel] as [NSView] { v.addSubview(x) }
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(for main: MainWindowController) {
        self.main = main
        if let w = window, let mw = main.window, !w.isVisible {
            w.setFrameOrigin(NSPoint(x: mw.frame.midX - w.frame.width / 2, y: mw.frame.midY - w.frame.height / 2 + 80))
        }
        showWindow(nil)
        window?.makeFirstResponder(combo)
    }

    @objc private func browse(_ s: Any?) {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.treatsFilePackagesAsDirectories = false
        guard p.runModal() == .OK, let u = p.url else { return }
        combo.stringValue = u.path.contains(" ") ? "\"\(u.path)\"" : u.path
    }

    @objc private func variables(_ s: NSButton) {
        let m = NSMenu()
        for n in RunVariables.names {
            let i = m.addItem(withTitle: "$(\(n))", action: #selector(insertVariable(_:)), keyEquivalent: "")
            i.target = self
        }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: s.bounds.height), in: s)
    }
    @objc private func insertVariable(_ s: NSMenuItem) { combo.stringValue += s.title }

    @objc func runCommand(_ s: Any?) {
        guard let main else { return }
        let cmd = combo.stringValue
        let outcome = main.macros.execute(cmd) { [weak self] err in
            guard let err else { return }
            self?.forget(cmd)
            main.macros.showRunError(cmd, err)
        }
        if case .failed = outcome { forget(cmd); main.macros.report(outcome, cmd); return }
        remember(cmd)
        window?.orderOut(nil)
    }

    private func remember(_ c: String) {
        history.removeAll { $0 == c }
        history.insert(c, at: 0)
        combo.removeAllItems(); combo.addItems(withObjectValues: history)
    }
    private func forget(_ c: String) {
        history.removeAll { $0 == c }
        combo.removeAllItems(); combo.addItems(withObjectValues: history)
    }

    @objc private func save(_ s: Any?) {
        guard let main, let w = window, !combo.stringValue.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        main.macros.saveRunCommand(combo.stringValue, on: w)
    }
    @objc private func cancel(_ s: Any?) { window?.orderOut(nil) }
}
