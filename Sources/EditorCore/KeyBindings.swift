import Foundation

/// Modifier flags as NSEvent.ModifierFlags raw values (EditorCore has no AppKit).
public enum KeyMods {
    public static let shift: UInt = 1 << 17, control: UInt = 1 << 18, option: UInt = 1 << 19, command: UInt = 1 << 20
    public static let all = shift | control | option | command
}

/// Special keys as NSMenuItem key equivalents use them.
public enum SpecialKey {
    public static let up = "\u{F700}", down = "\u{F701}", left = "\u{F702}", right = "\u{F703}"
    public static let home = "\u{F729}", end = "\u{F72B}", pageUp = "\u{F72C}", pageDown = "\u{F72D}"
    public static let forwardDelete = "\u{F728}", insert = "\u{F727}", backspace = "\u{8}", tab = "\t", returnKey = "\r", escape = "\u{1b}"
    public static func f(_ n: Int) -> String { String(UnicodeScalar(0xF704 + n - 1)!) }
}

extension KeyBinding {
    public var hasCommand: Bool { modifiers & KeyMods.command != 0 }

    /// "⌃⌥⇧⌘K", "F5", "⌘↓", "⌥Space".
    public var display: String {
        var s = ""
        if modifiers & KeyMods.control != 0 { s += "⌃" }
        if modifiers & KeyMods.option != 0 { s += "⌥" }
        if modifiers & KeyMods.shift != 0 { s += "⇧" }
        if modifiers & KeyMods.command != 0 { s += "⌘" }
        return s + Self.keyName(key)
    }

    public static func keyName(_ key: String) -> String {
        guard let u = key.unicodeScalars.first else { return "" }
        switch u.value {
        case 0xF700: return "↑"
        case 0xF701: return "↓"
        case 0xF702: return "←"
        case 0xF703: return "→"
        case 0xF704...0xF71A: return "F\(u.value - 0xF704 + 1)"
        case 0xF729: return "↖"
        case 0xF72B: return "↘"
        case 0xF72C: return "⇞"
        case 0xF72D: return "⇟"
        case 0xF728: return "⌦"
        case 0xF727: return "Insert"
        case 0x8, 0x7F: return "⌫"
        case 0x9: return "⇥"
        case 0xD, 0x3: return "↩"
        case 0x1B: return "⎋"
        case 0x20: return "Space"
        default: return key.uppercased()
        }
    }

    var isFunctionKey: Bool { (key.unicodeScalars.first?.value).map { (0xF704...0xF71A).contains($0) } ?? false }

    /// Why this combination can't be a shortcut, or nil when it can. Printable keys need ⌘ or ⌃ (⌥ alone types
    /// characters on a Mac); editing and moving keys need a modifier other than ⇧; function keys may stand alone.
    public var problem: String? {
        if key.isEmpty { return "Press a key combination." }
        if isFunctionKey { return nil }
        let printable = key.unicodeScalars.first.map { $0.value >= 0x20 && $0.value < 0xF700 && $0.value != 0x7F } ?? false
        if printable { return modifiers & (KeyMods.command | KeyMods.control) == 0 ? "Letters, digits and symbols need ⌘ or ⌃." : nil }
        return modifiers & (KeyMods.command | KeyMods.control | KeyMods.option) == 0 ? "This key needs ⌘, ⌃ or ⌥." : nil
    }

    /// The same combination (letters compare without case).
    public func same(as o: KeyBinding) -> Bool { key.lowercased() == o.key.lowercased() && modifiers & KeyMods.all == o.modifiers & KeyMods.all }

    // MARK: Scintilla

    /// Scintilla key definition (key code | modifiers << 16). On macOS Scintilla's Ctrl is ⌘ and Meta is ⌃.
    public var scintillaDefinition: Int? {
        guard let u = key.unicodeScalars.first else { return nil }
        let code: Int
        switch u.value {
        case 0xF701: code = 300
        case 0xF700: code = 301
        case 0xF702: code = 302
        case 0xF703: code = 303
        case 0xF729: code = 304
        case 0xF72B: code = 305
        case 0xF72C: code = 306
        case 0xF72D: code = 307
        case 0xF728: code = 308
        case 0xF727: code = 309
        case 0x1B: code = 7
        case 0x8, 0x7F: code = 8
        case 0x9: code = 9
        case 0xD: code = 13
        case 0x20...0x7E: code = Int(Character(u).uppercased().unicodeScalars.first!.value)
        default: return nil
        }
        var m = 0
        if modifiers & KeyMods.shift != 0 { m |= 1 }
        if modifiers & KeyMods.command != 0 { m |= 2 }
        if modifiers & KeyMods.option != 0 { m |= 4 }
        if modifiers & KeyMods.control != 0 { m |= 16 }
        return code | (m << 16)
    }
}

/// Editor commands of the Scintilla commands tab, with Scintilla's own default keys on macOS. Defaults that a menu
/// shortcut takes first are removed from the editors (see Shortcuts.editorDefaults), so the tab shows what works.
public struct EditorKeyCommand: Equatable, Sendable {
    public var name: String
    public var message: Int
    public var defaults: [KeyBinding]
}

public enum EditorKeyCommands {
    private static let s = KeyMods.shift, c = KeyMods.command, o = KeyMods.option, k = KeyMods.control
    private static func b(_ key: String, _ m: UInt = 0) -> KeyBinding { KeyBinding(key: key, modifiers: m) }
    public static let all: [EditorKeyCommand] = {
        typealias K = SpecialKey
        let list: [(String, Int, [KeyBinding])] = [
            ("SCI_LINEDOWN", 2300, [b(K.down)]), ("SCI_LINEDOWNEXTEND", 2301, [b(K.down, s)]),
            ("SCI_LINEDOWNRECTEXTEND", 2426, [b(K.down, o | s)]), ("SCI_LINESCROLLDOWN", 2342, [b(K.down, k)]),
            ("SCI_LINEUP", 2302, [b(K.up)]), ("SCI_LINEUPEXTEND", 2303, [b(K.up, s)]),
            ("SCI_LINEUPRECTEXTEND", 2427, [b(K.up, o | s)]), ("SCI_LINESCROLLUP", 2343, [b(K.up, k)]),
            ("SCI_PARADOWN", 2413, [b("]", c)]), ("SCI_PARADOWNEXTEND", 2414, [b("]", c | s)]),
            ("SCI_PARAUP", 2415, [b("[", c)]), ("SCI_PARAUPEXTEND", 2416, [b("[", c | s)]),
            ("SCI_CHARLEFT", 2304, [b(K.left)]), ("SCI_CHARLEFTEXTEND", 2305, [b(K.left, s)]),
            ("SCI_CHARLEFTRECTEXTEND", 2428, [b(K.left, o | s)]),
            ("SCI_CHARRIGHT", 2306, [b(K.right)]), ("SCI_CHARRIGHTEXTEND", 2307, [b(K.right, s)]),
            ("SCI_CHARRIGHTRECTEXTEND", 2429, [b(K.right, o | s)]),
            ("SCI_WORDLEFT", 2308, [b(K.left, k)]), ("SCI_WORDLEFTEXTEND", 2309, [b(K.left, k | s)]),
            ("SCI_WORDRIGHT", 2310, [b(K.right, k)]), ("SCI_WORDRIGHTEXTEND", 2311, [b(K.right, k | s)]),
            ("SCI_WORDPARTLEFT", 2390, [b("/", c)]), ("SCI_WORDPARTLEFTEXTEND", 2391, [b("/", c | s)]),
            ("SCI_WORDPARTRIGHT", 2392, [b("\\", c)]), ("SCI_WORDPARTRIGHTEXTEND", 2393, [b("\\", c | s)]),
            ("SCI_VCHOME", 2331, [b(K.home), b(K.left, c)]), ("SCI_VCHOMEEXTEND", 2332, [b(K.home, s), b(K.left, c | s)]),
            ("SCI_VCHOMERECTEXTEND", 2430, [b(K.home, o | s)]), ("SCI_HOMEDISPLAY", 2345, [b(K.home, o)]),
            ("SCI_LINEEND", 2314, [b(K.end), b(K.right, c)]), ("SCI_LINEENDEXTEND", 2315, [b(K.end, s), b(K.right, c | s)]),
            ("SCI_LINEENDRECTEXTEND", 2432, [b(K.end, o | s)]), ("SCI_LINEENDDISPLAY", 2347, [b(K.end, o)]),
            ("SCI_DOCUMENTSTART", 2316, [b(K.up, c), b(K.home, c)]), ("SCI_DOCUMENTSTARTEXTEND", 2317, [b(K.up, c | s), b(K.home, c | s)]),
            ("SCI_DOCUMENTEND", 2318, [b(K.down, c), b(K.end, c)]), ("SCI_DOCUMENTENDEXTEND", 2319, [b(K.down, c | s), b(K.end, c | s)]),
            ("SCI_PAGEUP", 2320, [b(K.pageUp)]), ("SCI_PAGEUPEXTEND", 2321, [b(K.pageUp, s)]), ("SCI_PAGEUPRECTEXTEND", 2433, [b(K.pageUp, o | s)]),
            ("SCI_PAGEDOWN", 2322, [b(K.pageDown)]), ("SCI_PAGEDOWNEXTEND", 2323, [b(K.pageDown, s)]),
            ("SCI_PAGEDOWNRECTEXTEND", 2434, [b(K.pageDown, o | s)]),
            ("SCI_CLEAR", 2180, [b(K.forwardDelete)]), ("SCI_DELWORDRIGHT", 2336, [b(K.forwardDelete, c)]),
            ("SCI_DELLINERIGHT", 2396, [b(K.forwardDelete, c | s)]),
            ("SCI_DELETEBACK", 2326, [b(K.backspace), b(K.backspace, s)]), ("SCI_DELWORDLEFT", 2335, [b(K.backspace, c)]),
            ("SCI_UNDO", 2176, [b("z", c), b(K.backspace, o)]), ("SCI_REDO", 2011, [b("z", c | s)]),
            ("SCI_CUT", 2177, [b("x", c), b(K.forwardDelete, s)]), ("SCI_COPY", 2178, [b("c", c), b(K.insert, c)]),
            ("SCI_PASTE", 2179, [b("v", c), b(K.insert, s)]), ("SCI_SELECTALL", 2013, [b("a", c)]),
            ("SCI_ZOOMIN", 2333, []), ("SCI_ZOOMOUT", 2334, []),
            ("SCI_LINECUT", 2337, [b("l", c)]), ("SCI_LINEDELETE", 2338, [b("l", c | s)]), ("SCI_LINECOPY", 2455, [b("t", c | s)]),
            ("SCI_LINETRANSPOSE", 2339, [b("t", c)]), ("SCI_SELECTIONDUPLICATE", 2469, [b("d", c)]),
            ("SCI_LOWERCASE", 2340, [b("u", c)]), ("SCI_UPPERCASE", 2341, [b("u", c | s)]),
            ("SCI_DELLINELEFT", 2395, [b(K.backspace, c | s)]),
            ("SCI_EDITTOGGLEOVERTYPE", 2324, [b(K.insert)]), ("SCI_CANCEL", 2325, [b(K.escape)]),
            ("SCI_TAB", 2327, [b(K.tab)]), ("SCI_BACKTAB", 2328, [b(K.tab, s)]),
            ("SCI_NEWLINE", 2329, [b(K.returnKey), b(K.returnKey, s)]),
            ("SCI_HOME", 2312, []), ("SCI_HOMEEXTEND", 2313, []), ("SCI_SCROLLTOSTART", 2628, []), ("SCI_SCROLLTOEND", 2629, []),
            ("SCI_STUTTEREDPAGEUP", 2435, []), ("SCI_STUTTEREDPAGEDOWN", 2437, []), ("SCI_LINEDUPLICATE", 2404, []),
            ("SCI_LINEREVERSE", 2354, []), ("SCI_WORDLEFTEND", 2439, []), ("SCI_WORDRIGHTEND", 2441, []), ("SCI_DELWORDRIGHTEND", 2518, []),
            ("SCI_HOMEWRAP", 2349, []), ("SCI_LINEENDWRAP", 2451, []), ("SCI_VCHOMEWRAP", 2453, []),
            ("SCI_VERTICALCENTRECARET", 2619, []), ("SCI_MOVESELECTEDLINESUP", 2620, []), ("SCI_MOVESELECTEDLINESDOWN", 2621, []),
        ]
        return list.map { EditorKeyCommand(name: $0.0, message: $0.1, defaults: $0.2) }
    }()
    public static func command(message: Int) -> EditorKeyCommand? { all.first { $0.message == message } }
}

/// The user's key bindings: changed menu shortcuts and editor commands, in `keyBindings.json` (macros and Run
/// commands keep their shortcuts with them). Only changes from the defaults are stored.
public struct KeyBindingFile: Codable, Equatable, Sendable {
    /// Menu command id → its shortcut; an entry with a nil key removes the default shortcut.
    public var menu: [String: OptionalBinding] = [:]
    /// Scintilla command name → its shortcuts (an empty list removes them all).
    public var editor: [String: [KeyBinding]] = [:]
    public init() {}

    public struct OptionalBinding: Codable, Equatable, Sendable {
        public var key: KeyBinding?
        public init(_ k: KeyBinding?) { key = k }
    }

    public static func read(from url: URL) -> KeyBindingFile? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(KeyBindingFile.self, from: d)
    }
    public func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(self).write(to: url, options: .atomic)
    }
}

/// Reads a Notepad++ `shortcuts.xml` (the user's own file): changed menu shortcuts, macros, Run commands and editor
/// keys. Ctrl becomes ⌘, Alt ⌥, Shift ⇧; Windows key numbers become Mac keys.
public struct NppShortcuts: Equatable, Sendable {
    public struct Action: Equatable, Sendable { public var type: Int, message: Int, wParam: Int, lParam: Int, text: String }
    public struct MacroEntry: Equatable, Sendable { public var name: String, key: KeyBinding?, actions: [Action] }
    public struct CommandEntry: Equatable, Sendable { public var name: String, key: KeyBinding?, command: String }
    public var internalCommands: [(id: Int, key: KeyBinding?)] = []
    public var macros: [MacroEntry] = []
    public var runCommands: [CommandEntry] = []
    public var editorKeys: [(message: Int, keys: [KeyBinding])] = []
    public var skippedKeys = 0

    public static func == (a: NppShortcuts, b: NppShortcuts) -> Bool {
        a.macros == b.macros && a.runCommands == b.runCommands && a.internalCommands.map(\.id) == b.internalCommands.map(\.id)
            && a.internalCommands.map(\.key) == b.internalCommands.map(\.key) && a.editorKeys.map(\.message) == b.editorKeys.map(\.message)
    }

    /// Windows virtual-key number → Mac key equivalent.
    public static func macKey(vk: Int) -> String? {
        switch vk {
        case 65...90: return String(UnicodeScalar(UInt8(vk + 32)))
        case 48...57: return String(UnicodeScalar(UInt8(vk)))
        case 96...105: return String(UnicodeScalar(UInt8(vk - 48)))
        case 112...130: return SpecialKey.f(vk - 111)
        case 37: return SpecialKey.left
        case 38: return SpecialKey.up
        case 39: return SpecialKey.right
        case 40: return SpecialKey.down
        case 36: return SpecialKey.home
        case 35: return SpecialKey.end
        case 33: return SpecialKey.pageUp
        case 34: return SpecialKey.pageDown
        case 45: return SpecialKey.insert
        case 46: return SpecialKey.forwardDelete
        case 8: return SpecialKey.backspace
        case 9: return SpecialKey.tab
        case 13: return SpecialKey.returnKey
        case 27: return SpecialKey.escape
        case 32: return " "
        case 106: return "*"
        case 107, 187: return vk == 107 ? "+" : "="
        case 109, 189: return "-"
        case 110, 190: return "."
        case 111, 191: return "/"
        case 186: return ";"
        case 188: return ","
        case 192: return "`"
        case 219: return "["
        case 220: return "\\"
        case 221: return "]"
        case 222: return "'"
        default: return nil
        }
    }

    public static func parse(_ data: Data) -> NppShortcuts? {
        let p = Parser()
        let x = XMLParser(data: data)
        x.delegate = p
        guard x.parse(), p.sawRoot else { return nil }
        return p.result
    }

    private final class Parser: NSObject, XMLParserDelegate {
        var result = NppShortcuts()
        var sawRoot = false
        var section = ""
        var text = ""
        var currentMacro: MacroEntry?
        var currentCommand: CommandEntry?
        var currentEditor: (Int, [KeyBinding])?

        func key(_ a: [String: String]) -> KeyBinding? {
            guard let vk = Int(a["Key"] ?? ""), vk != 0 else { return nil }
            guard let k = macKey(vk: vk) else { result.skippedKeys += 1; return nil }
            var m: UInt = 0
            if a["Ctrl"] == "yes" { m |= KeyMods.command }
            if a["Alt"] == "yes" { m |= KeyMods.option }
            if a["Shift"] == "yes" { m |= KeyMods.shift }
            return KeyBinding(key: k, modifiers: m)
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            switch name {
            case "NotepadPlus": sawRoot = true
            case "InternalCommands", "Macros", "UserDefinedCommands", "PluginCommands", "ScintillaKeys": section = name
            case "Shortcut" where section == "InternalCommands":
                if let id = Int(a["id"] ?? "") { result.internalCommands.append((id, key(a))) }
            case "Macro": currentMacro = MacroEntry(name: a["name"] ?? "", key: key(a), actions: [])
            case "Action":
                currentMacro?.actions.append(Action(type: Int(a["type"] ?? "") ?? 0, message: Int(a["message"] ?? "") ?? 0,
                                                    wParam: Int(a["wParam"] ?? "") ?? 0, lParam: Int(a["lParam"] ?? "") ?? 0, text: a["sParam"] ?? ""))
            case "Command" where section == "UserDefinedCommands": currentCommand = CommandEntry(name: a["name"] ?? "", key: key(a), command: ""); text = ""
            case "ScintKey":
                if let id = Int(a["ScintID"] ?? "") { currentEditor = (id, key(a).map { [$0] } ?? []) }
            case "NextKey": if let k = key(a) { currentEditor?.1.append(k) }
            default: break
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "Macro": if let m = currentMacro { result.macros.append(m) }; currentMacro = nil
            case "Command":
                if var c = currentCommand { c.command = text.trimmingCharacters(in: .whitespacesAndNewlines); result.runCommands.append(c) }
                currentCommand = nil
            case "ScintKey": if let e = currentEditor { result.editorKeys.append((e.0, e.1)) }; currentEditor = nil
            case "InternalCommands", "Macros", "UserDefinedCommands", "PluginCommands", "ScintillaKeys": section = ""
            default: break
            }
        }
    }
}

/// Shortcut conflicts across every group of commands.
public enum KeyConflicts {
    public struct Entry: Equatable, Sendable {
        public var group: String, row: Int, name: String, key: KeyBinding
        public init(group: String, row: Int, name: String, key: KeyBinding) { self.group = group; self.row = row; self.name = name; self.key = key }
    }
    /// Entries (other than `me`) using the same combination as `key`.
    public static func clashes(_ key: KeyBinding, among all: [Entry], except me: (group: String, row: Int)? = nil) -> [Entry] {
        all.filter { e in e.key.same(as: key) && !(e.group == me?.group && e.row == me?.row) }
    }
}

/// Menu command ids: "selector#tag", plus "@object" when the item carries a name (languages, encodings…).
public struct MenuCommandID: Equatable, Hashable, Sendable {
    public var selector: String, tag: Int, object: String?
    public init(selector: String, tag: Int, object: String? = nil) { self.selector = selector; self.tag = tag; self.object = object }
    public var string: String { "\(selector)#\(tag)" + (object.map { "@" + $0 } ?? "") }
    public init?(_ s: String) {
        guard let hash = s.firstIndex(of: "#") else { return nil }
        selector = String(s[..<hash])
        let rest = s[s.index(after: hash)...]
        if let at = rest.firstIndex(of: "@") { tag = Int(rest[..<at]) ?? 0; object = String(rest[rest.index(after: at)...]) }
        else { tag = Int(rest) ?? 0; object = nil }
        if selector.isEmpty { return nil }
    }
}

/// Notepad++ command numbers → the app's menu commands (Resources/NppCommandIDs.json, made by
/// scripts/make-npp-command-ids.py). Used only to read the user's own shortcuts.xml.
public enum NppCommandTable {
    public static func load(from url: URL? = Resources.url("NppCommandIDs.json")) -> [Int: MenuCommandID] {
        guard let url, let d = try? Data(contentsOf: url), let raw = try? JSONDecoder().decode([String: String].self, from: d) else { return [:] }
        var out: [Int: MenuCommandID] = [:]
        for (k, v) in raw { if let n = Int(k), let id = MenuCommandID(v) { out[n] = id } }
        return out
    }
}

extension NppShortcuts {
    /// A macro's steps in the app's form, or nil when a step has no counterpart in the app (unknown search actions,
    /// menu commands the app lacks): such macros are skipped rather than played half-way.
    public static func steps(of m: MacroEntry, table: [Int: MenuCommandID]) -> [MacroStep]? {
        var out: [MacroStep] = []
        var search: [(message: Int, lParam: Int, text: String)] = []
        for a in m.actions {
            // Type 3: a Find-window sequence, from 1700 to the 1701 action.
            if a.type == 3 {
                if a.message == 1700 { search = [] }
                search.append((a.message, a.lParam, a.text))
                if a.message == 1701 {
                    guard let s = SearchStep.fromNpp(search) else { return nil }
                    out.append(.search(s)); search = []
                }
                continue
            }
            switch a.type {
            case 0: out.append(.editor(message: a.message, wParam: a.wParam, lParam: a.lParam, text: nil))
            case 1: out.append(.editor(message: a.message, wParam: a.wParam, lParam: 0, text: a.text))
            case 2:
                guard let id = table[a.wParam], id.object == nil else { return nil }
                out.append(.command(id.selector, tag: id.tag))
            default: return nil
            }
        }
        // A search sequence that never reached its action is incomplete: skip the macro.
        return out.isEmpty || !search.isEmpty ? nil : out
    }
}
