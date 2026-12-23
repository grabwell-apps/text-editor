import AppKit
import JavaScriptCore
import ScintillaKit
import EditorCore

/// Runs script extensions (M8). Each one gets its own JavaScriptCore context with the `app` object (editor,
/// documents, commands, events, messages, storage, clipboard, timers) and nothing else: no files, no network, no
/// other apps. Extensions load, unload and reload while the app runs, so installing, removing, switching one on or
/// off, or editing its files never needs a relaunch.
final class ExtensionHost {
    static let shared = ExtensionHost()

    enum State: Equatable {
        case running, disabled, skipped, incompatible(String), failed(String)
        var label: String {
            switch self {
            case .running: return "Running"
            case .disabled: return "Off"
            case .skipped: return "Not loaded (-noPlugin)"
            case let .incompatible(v): return "Needs \(AppFolders.appName) \(v) or later"
            case let .failed(why): return "Failed: \(why)"
            }
        }
    }

    struct Command { let id: Int; let title: String; let key: KeyBinding?; let fn: JSValue }

    final class Loaded {
        let package: ExtensionPackage
        let context: JSContext
        var commands: [Command] = []
        var handlers: [String: [JSValue]] = [:]
        var timers: [Int: DispatchWorkItem] = [:]
        var nextTimer = 1
        var fingerprint = ""
        init(package: ExtensionPackage, context: JSContext) { self.package = package; self.context = context }
    }

    static let events: Set<String> = ["open", "beforeSave", "save", "activate", "language", "message"]

    var store = ExtensionStore()
    /// -noPlugin: nothing is loaded.
    var skipAll = false
    private(set) var packages: [ExtensionPackage] = []
    private(set) var loaded: [String: Loaded] = [:]
    private(set) var states: [String: State] = [:]
    /// The view extension edits go to while an event for a particular document runs (beforeSave of a hidden tab).
    private var target: ScintillaView?
    private var targetDoc: EditorDocument?
    /// The error the last call into an extension raised (cleared before each call).
    private var lastError: String?

    var settings: EditorSettings { AppState.shared.settings }
    var controller: MainWindowController? { MenuBuilder.controller }

    func state(of id: String) -> State { states[id] ?? .disabled }
    func package(_ id: String) -> ExtensionPackage? { packages.first { $0.id == id } }

    // MARK: Loading

    /// Reads the folder and brings every extension to the state it should be in. Returns the ones that newly
    /// failed or need a newer app, for one message.
    @discardableResult
    func reload() -> [ExtensionPackage] {
        packages = store.packages()
        let disabled = Set(settings.disabledExtensions)
        var problems: [ExtensionPackage] = []
        let ids = Set(packages.map(\.id))
        for id in loaded.keys where !ids.contains(id) { unload(id) }
        for id in states.keys where !ids.contains(id) { states[id] = nil }
        for p in packages {
            let before = states[p.id]
            let new: State
            if let why = p.problem { unload(p.id); new = .failed(why) }
            else if p.needsNewerApp(than: AppLinks.version) { unload(p.id); new = .incompatible(p.manifest.minAppVersion ?? "") }
            else if skipAll { unload(p.id); new = .skipped }
            else if disabled.contains(p.id) { unload(p.id); new = .disabled }
            else if let l = loaded[p.id], l.fingerprint == fingerprint(p) { new = .running }
            else { unload(p.id); new = load(p) }
            states[p.id] = new
            switch new {
            case .failed, .incompatible: if new != before { problems.append(p) }
            default: break
            }
        }
        ExtensionsMenu.rebuild()
        ExtensionsWindow.shared?.refresh()
        return problems
    }

    private func fingerprint(_ p: ExtensionPackage) -> String {
        let script = (try? String(contentsOf: p.script, encoding: .utf8)) ?? ""
        return "\(p.manifest)|\(p.folder.path)|\(script.hashValue)|\(script.count)"
    }

    private func load(_ p: ExtensionPackage) -> State {
        guard let source = try? String(contentsOf: p.script, encoding: .utf8) else { return .failed("\(p.manifest.main) can't be read") }
        guard let ctx = JSContext() else { return .failed("no script engine") }
        ctx.name = "\(AppFolders.appName) extension: \(p.manifest.name)"
        let l = Loaded(package: p, context: ctx)
        l.fingerprint = fingerprint(p)
        ctx.exceptionHandler = { [weak self] _, exc in
            guard let exc else { return }
            let line = exc.objectForKeyedSubscript("line").flatMap { $0.isUndefined ? nil : $0.toString() }
            self?.lastError = (exc.toString() ?? "error") + (line.map { " (line \($0))" } ?? "")
        }
        loaded[p.id] = l
        lastError = nil
        ctx.evaluateScript(Self.prelude, withSourceURL: URL(string: "extension://prelude.js"))?.call(withArguments: [bridge(for: l)])
        ctx.evaluateScript(source, withSourceURL: p.script)
        if let e = lastError {
            unload(p.id)
            DiagnosticLog.error("extension", "\(p.manifest.name) failed to load: \(e)")
            return .failed(e)
        }
        DiagnosticLog.detail("extension", "loaded \(p.manifest.name) \(p.manifest.version) (\(l.commands.count) commands)")
        return .running
    }

    func unload(_ id: String) {
        guard let l = loaded.removeValue(forKey: id) else { return }
        for t in l.timers.values { t.cancel() }
        l.timers = [:]; l.handlers = [:]; l.commands = []
        l.context.exceptionHandler = nil
    }

    func setEnabled(_ id: String, _ on: Bool) {
        var d = settings.disabledExtensions.filter { $0 != id }
        if !on { d.append(id) }
        settings.disabledExtensions = d
        report(reload())
    }

    // MARK: Running

    /// The menu item's object, which also keys its shortcut: "extension id\ncommand title".
    static func commandKey(_ ext: String, _ title: String) -> String { "\(ext)\n\(title)" }

    func run(commandKey key: String) {
        let parts = key.split(separator: "\n", maxSplits: 1).map(String.init)
        guard parts.count == 2, let l = loaded[parts[0]], let cmd = l.commands.first(where: { $0.title == parts[1] }) else { return }
        // One Undo step, closed on the document it was opened on even if the command switched documents.
        guard let c = controller else { call(cmd.fn, in: l, args: [], what: cmd.title); return }
        let doc = c.current
        c.editor.send(SCI_BEGINUNDOACTION)
        call(cmd.fn, in: l, args: [], what: cmd.title)
        if let doc, c.allDocuments.contains(where: { $0 === doc }) { c.withView(doc) { $0.send(SCI_ENDUNDOACTION) } }
    }

    /// Calls into an extension; an error is named in a message (and logged).
    @discardableResult
    private func call(_ fn: JSValue, in l: Loaded, args: [Any], what: String) -> JSValue? {
        lastError = nil
        let r = fn.call(withArguments: args)
        if let e = lastError {
            lastError = nil
            DiagnosticLog.error("extension", "\(l.package.manifest.name) › \(what): \(e)")
            controller?.alert(L("The extension “\(l.package.manifest.name)” stopped with an error."), info: "\(what): \(e)")
            return nil
        }
        return r
    }

    /// Tells the extensions listening for `event` (open, beforeSave, save, activate, language, message).
    func emit(_ event: String, doc: EditorDocument? = nil, in c: MainWindowController? = nil, text: String? = nil) {
        let listeners = loaded.values.filter { !($0.handlers[event] ?? []).isEmpty }
        guard !listeners.isEmpty else { return }
        let run = {
            for l in listeners {
                let arg: Any = text ?? (doc.map { self.info(of: $0) } ?? NSNull())
                for h in l.handlers[event] ?? [] { self.call(h, in: l, args: [arg], what: "on(\"\(event)\")") }
            }
        }
        if let doc, let c, c.current !== doc {
            c.withView(doc) { v in
                target = v; targetDoc = doc
                run()
                target = nil; targetDoc = nil
            }
        } else { run() }
    }

    private func info(of d: EditorDocument) -> [String: Any] {
        ["name": d.displayName, "path": d.url?.path ?? NSNull(), "language": d.language.name, "isModified": d.isModified]
    }

    // MARK: The app object

    private var view: ScintillaView? { target ?? controller?.editor }
    private var document: EditorDocument? { targetDoc ?? controller?.current }

    private func fail(_ message: String) {
        JSContext.current()?.exception = JSValue(newErrorFromMessage: message, in: JSContext.current())
    }
    private func editable() -> ScintillaView? {
        guard let v = view else { fail(L("No document is open.")); return nil }
        if v.send(SCI_GETREADONLY) != 0 { fail(L("The document is read-only.")); return nil }
        return v
    }
    private func position(_ units: Int, in v: ScintillaView) -> Int { v.send(SCI_POSITIONRELATIVECODEUNITS, 0, max(0, units)) }
    private func units(_ pos: Int, in v: ScintillaView) -> Int { v.send(SCI_COUNTCODEUNITS, 0, pos) }

    static var pasteboard: NSPasteboard { SelfTest.running ? NSPasteboard(name: .init("TextEditorSelfTestExtensions")) : .general }

    // swiftlint:disable:next function_body_length
    private func bridge(for l: Loaded) -> JSValue {
        let ctx = l.context
        let n = JSValue(newObjectIn: ctx)!
        let id = l.package.id
        func put(_ name: String, _ block: Any) { n.setObject(block, forKeyedSubscript: name as NSString) }

        n.setObject(AppLinks.version, forKeyedSubscript: "version" as NSString)
        n.setObject(["id": id, "name": l.package.manifest.name, "version": l.package.manifest.version], forKeyedSubscript: "extensionInfo" as NSString)

        put("addCommand", { [weak self, weak l] (title: String, fn: JSValue, key: String) in
            guard let self, let l else { return }
            var binding: KeyBinding?
            if !key.isEmpty {
                binding = KeyBinding.parse(key)
                if binding == nil { self.fail("\"\(key)\" isn't a shortcut (try \"cmd+shift+J\")."); return }
            }
            l.commands.append(Command(id: l.commands.count, title: title, key: binding, fn: fn))
            ExtensionsMenu.rebuildSoon()
        } as @convention(block) (String, JSValue, String) -> Void)
        put("on", { [weak self, weak l] (event: String, fn: JSValue) in
            guard let self, let l else { return }
            guard Self.events.contains(event) else { self.fail(L("Unknown event \"\(event)\"; use one of \(Self.events.sorted().joined(separator: ", ")).")); return }
            l.handlers[event, default: []].append(fn)
        } as @convention(block) (String, JSValue) -> Void)

        // Editor
        put("getText", { [weak self] () -> String in self?.view?.text ?? "" } as @convention(block) () -> String)
        put("setText", { [weak self] (s: String) in
            guard let self, let v = self.editable() else { return }
            // The caret keeps its line and column, and the view its first line, as far as the new text allows.
            let caret = v.currentPos, line = v.send(SCI_LINEFROMPOSITION, caret), column = v.send(SCI_GETCOLUMN, caret)
            let top = v.send(SCI_GETFIRSTVISIBLELINE)
            v.send(SCI_TARGETWHOLEDOCUMENT)
            let bytes = Array(s.utf8)
            bytes.withUnsafeBufferPointer { b in _ = v.send(SCI_REPLACETARGET, bytes.count, Int(bitPattern: b.baseAddress)) }
            let pos = v.send(SCI_FINDCOLUMN, min(line, v.lineCount - 1), column)
            v.send(SCI_SETSEL, pos, pos)
            v.send(SCI_SETFIRSTVISIBLELINE, top)
        } as @convention(block) (String) -> Void)
        put("getSelected", { [weak self] () -> String in
            guard let v = self?.view else { return "" }
            return v.textRange(v.selectionRange)
        } as @convention(block) () -> String)
        put("setSelected", { [weak self] (s: String, select: Bool) in
            guard let self, let v = self.editable() else { return }
            let start = v.selectionRange.lowerBound
            v.send(SCI_REPLACESEL, 0, string: s)
            if select { v.send(SCI_SETSEL, start, start + s.utf8.count) }
        } as @convention(block) (String, Bool) -> Void)
        put("selStart", { [weak self] () -> Int in
            guard let self, let v = self.view else { return 0 }
            return self.units(v.selectionRange.lowerBound, in: v)
        } as @convention(block) () -> Int)
        put("selEnd", { [weak self] () -> Int in
            guard let self, let v = self.view else { return 0 }
            return self.units(v.selectionRange.upperBound, in: v)
        } as @convention(block) () -> Int)
        put("select", { [weak self] (a: Int, b: Int) in
            guard let self, let v = self.view else { return }
            v.send(SCI_SETSEL, self.position(a, in: v), self.position(b, in: v))
            v.send(SCI_SCROLLCARET)
        } as @convention(block) (Int, Int) -> Void)
        put("lineCount", { [weak self] () -> Int in self?.view?.lineCount ?? 0 } as @convention(block) () -> Int)
        put("line", { [weak self] (k: Int) -> String in
            guard let v = self?.view, k >= 1, k <= v.lineCount else { return "" }
            return v.textRange(v.send(SCI_POSITIONFROMLINE, k - 1)..<v.send(SCI_GETLINEENDPOSITION, k - 1))
        } as @convention(block) (Int) -> String)
        put("currentLine", { [weak self] () -> Int in
            guard let v = self?.view else { return 0 }
            return v.send(SCI_LINEFROMPOSITION, v.currentPos) + 1
        } as @convention(block) () -> Int)
        put("language", { [weak self] () -> String in self?.document?.language.name ?? "" } as @convention(block) () -> String)
        put("setLanguage", { [weak self] (name: String) in
            guard let self, let c = self.controller, let doc = self.document else { return }
            let cat = AppState.shared.catalog
            let l = name.lowercased()
            guard let lang = (cat.languages + cat.userLanguages).first(where: { $0.name.lowercased() == l || $0.id == l }) else {
                self.fail(L("No language called \"\(name)\".")); return
            }
            c.setLanguage(lang, for: doc)
        } as @convention(block) (String) -> Void)
        put("fileName", { [weak self] () -> String in self?.document?.displayName ?? "" } as @convention(block) () -> String)
        put("path", { [weak self] () -> Any in self?.document?.url?.path ?? NSNull() } as @convention(block) () -> Any)
        put("modified", { [weak self] () -> Bool in self?.document?.isModified ?? false } as @convention(block) () -> Bool)

        // Documents
        put("documents", { [weak self] () -> String in
            guard let self, let c = self.controller else { return "[]" }
            let list = c.allDocuments.map { self.info(of: $0) }
            return (try? JSONSerialization.data(withJSONObject: list)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        } as @convention(block) () -> String)
        put("newDocument", { [weak self] (text: String, language: String) in
            guard let self, let c = self.controller else { return }
            c.newDocument()
            c.editor.send(SCI_SETTEXT, 0, string: text)
            c.editor.send(SCI_EMPTYUNDOBUFFER)
            if !language.isEmpty, let doc = c.current {
                let cat = AppState.shared.catalog, l = language.lowercased()
                if let lang = (cat.languages + cat.userLanguages).first(where: { $0.name.lowercased() == l || $0.id == l }) { c.setLanguage(lang, for: doc) }
            }
        } as @convention(block) (String, String) -> Void)

        // Messages
        let title = l.package.manifest.name
        put("message", { [weak self] (s: String) in
            if SelfTest.running { MainWindowController.testAlerts.append("\(title): \(s)"); return }
            let a = NSAlert(); a.messageText = title; a.informativeText = s
            _ = self
            a.runModal()
        } as @convention(block) (String) -> Void)
        put("ask", { (q: String) -> Bool in
            if SelfTest.running { MainWindowController.testAlerts.append("\(title): \(q)"); return true }
            let a = NSAlert(); a.messageText = title; a.informativeText = q
            a.addButton(withTitle: L("OK")); a.addButton(withTitle: L("Cancel"))
            return a.runModal() == .alertFirstButtonReturn
        } as @convention(block) (String) -> Bool)
        put("prompt", { (q: String, d: String) -> Any in
            if SelfTest.running { MainWindowController.testAlerts.append("\(title): \(q)"); return d }
            let a = NSAlert(); a.messageText = title; a.informativeText = q
            a.addButton(withTitle: L("OK")); a.addButton(withTitle: L("Cancel"))
            let f = NSTextField(string: d); f.frame = NSRect(x: 0, y: 0, width: 280, height: 22)
            a.accessoryView = f; a.window.initialFirstResponder = f
            return a.runModal() == .alertFirstButtonReturn ? f.stringValue : NSNull()
        } as @convention(block) (String, String) -> Any)

        // Clipboard, storage, log
        put("clipboardGet", { () -> String in Self.pasteboard.string(forType: .string) ?? "" } as @convention(block) () -> String)
        put("clipboardSet", { (s: String) in
            let p = Self.pasteboard; p.clearContents(); p.setString(s, forType: .string)
        } as @convention(block) (String) -> Void)
        put("storageGet", { [weak self] (k: String) -> Any in self?.settings.extensionStorage[id]?[k] ?? NSNull() } as @convention(block) (String) -> Any)
        put("storageSet", { [weak self] (k: String, v: JSValue) in
            guard let self else { return }
            var all = self.settings.extensionStorage
            var mine = all[id] ?? [:]
            mine[k] = v.isNull || v.isUndefined ? nil : v.toString()
            all[id] = mine.isEmpty ? nil : mine
            self.settings.extensionStorage = all
        } as @convention(block) (String, JSValue) -> Void)
        put("log", { (level: String, s: String) in
            if level == "ERROR" { DiagnosticLog.error("extension", "\(title): \(s)") } else { DiagnosticLog.detail("extension", "\(title): \(s)") }
        } as @convention(block) (String, String) -> Void)

        // Timers
        put("setTimeout", { [weak self, weak l] (fn: JSValue, ms: Double) -> Int in
            guard let self, let l else { return 0 }
            let t = l.nextTimer; l.nextTimer += 1
            let w = DispatchWorkItem { [weak self, weak l] in
                guard let self, let l, l.timers.removeValue(forKey: t) != nil else { return }
                self.call(fn, in: l, args: [], what: "setTimeout")
            }
            l.timers[t] = w
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, ms) / 1000, execute: w)
            return t
        } as @convention(block) (JSValue, Double) -> Int)
        put("clearTimeout", { [weak l] (t: Int) in l?.timers.removeValue(forKey: t)?.cancel() } as @convention(block) (Int) -> Void)
        return n
    }

    /// Our own JavaScript glue: turns the native functions into the documented `app` object.
    static let prelude = """
    (function (native) {
      'use strict';
      const str = (v) => (v === undefined || v === null) ? '' : String(v);
      const editor = Object.freeze({
        get text() { return native.getText(); }, set text(v) { native.setText(str(v)); },
        get selectedText() { return native.getSelected(); }, set selectedText(v) { native.setSelected(str(v), true); },
        insert(v) { native.setSelected(str(v), false); },
        get selectionStart() { return native.selStart(); }, get selectionEnd() { return native.selEnd(); },
        select(start, end) { native.select(Number(start) || 0, end === undefined ? (Number(start) || 0) : (Number(end) || 0)); },
        get lineCount() { return native.lineCount(); },
        line(n) { return native.line(Number(n) || 0); },
        get currentLine() { return native.currentLine(); },
        get language() { return native.language(); }, set language(v) { native.setLanguage(str(v)); },
        get fileName() { return native.fileName(); }, get path() { return native.path(); },
        get isModified() { return native.modified(); },
      });
      const storage = Object.freeze({
        get(key) { const s = native.storageGet(str(key)); return s === null ? undefined : JSON.parse(s); },
        set(key, value) { native.storageSet(str(key), value === undefined ? null : JSON.stringify(value)); },
      });
      globalThis.app = Object.freeze({
        version: native.version, extension: Object.freeze(native.extensionInfo), editor, storage,
        addCommand(title, fn, options) {
          if (typeof fn !== 'function') throw new TypeError('addCommand(title, function, {key}) needs a function');
          native.addCommand(str(title), fn, options && options.key ? String(options.key) : '');
        },
        on(event, fn) {
          if (typeof fn !== 'function') throw new TypeError('on(event, function) needs a function');
          native.on(str(event), fn);
        },
        get documents() { return JSON.parse(native.documents()); },
        newDocument(text, language) { native.newDocument(str(text), str(language)); },
        message(text) { native.message(str(text)); },
        ask(question) { return native.ask(str(question)); },
        prompt(question, value) { return native.prompt(str(question), str(value)); },
        get clipboard() { return native.clipboardGet(); }, set clipboard(v) { native.clipboardSet(str(v)); },
      });
      const join = (a) => a.map((x) => typeof x === 'string' ? x : JSON.stringify(x)).join(' ');
      globalThis.console = Object.freeze({
        log: (...a) => native.log('INFO', join(a)), info: (...a) => native.log('INFO', join(a)),
        warn: (...a) => native.log('INFO', join(a)), error: (...a) => native.log('ERROR', join(a)),
      });
      globalThis.setTimeout = (fn, ms) => native.setTimeout(fn, Number(ms) || 0);
      globalThis.clearTimeout = (t) => native.clearTimeout(Number(t) || 0);
    })
    """

    // MARK: Messages about extensions

    /// Extensions that failed to load or need a newer version of the app: one message, offering to switch off or remove the
    /// ones that failed (rows 148, 149@5).
    func report(_ problems: [ExtensionPackage]) {
        guard !problems.isEmpty, let c = controller else { return }
        let failed = problems.filter { if case .failed = state(of: $0.id) { return true }; return false }
        let lines = problems.map { "\($0.manifest.name): \(state(of: $0.id).label)" }.joined(separator: "\n")
        if failed.isEmpty {
            c.alert(L("Some extensions need a newer version of \(AppFolders.appName) and weren't loaded."), info: lines)
            return
        }
        let answer = c.ask(failed.count == 1 ? L("The extension “\(failed[0].manifest.name)” couldn't be loaded.") : L("Some extensions couldn't be loaded."),
                           info: lines, buttons: [L("Keep"), L("Switch Off"), L("Remove")])
        switch answer {
        case 1:
            settings.disabledExtensions = Array(Set(settings.disabledExtensions + failed.map(\.id)))
            reload()
        case 2:
            for p in failed { try? store.remove(p) }
            reload()
        default: break
        }
    }
}
