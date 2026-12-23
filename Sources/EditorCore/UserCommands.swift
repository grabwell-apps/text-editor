import Foundation
import CryptoKit

/// One recorded step: an editor message (typing, caret moves…) or an app menu command.
public enum MacroStep: Codable, Equatable, Sendable {
    case editor(message: Int, wParam: Int, lParam: Int, text: String?)
    case command(String, tag: Int)
    /// M7: a Find-window action with its settings.
    case search(SearchStep)
}

/// A key equivalent: the character and the modifier flags (NSEvent.ModifierFlags raw value).
public struct KeyBinding: Codable, Equatable, Sendable {
    public var key: String
    public var modifiers: UInt
    public init(key: String, modifiers: UInt) { self.key = key; self.modifiers = modifiers }
}

public struct Macro: Codable, Equatable, Sendable {
    public var name: String
    public var folder: String?
    public var key: KeyBinding?
    public var steps: [MacroStep]
    public init(name: String, folder: String? = nil, key: KeyBinding? = nil, steps: [MacroStep]) {
        self.name = name; self.folder = folder; self.key = key; self.steps = steps
    }
}

public struct RunCommand: Codable, Equatable, Sendable {
    public var name: String
    public var folder: String?
    public var key: KeyBinding?
    public var command: String
    public init(name: String, folder: String? = nil, key: KeyBinding? = nil, command: String) {
        self.name = name; self.folder = folder; self.key = key; self.command = command
    }
}

/// Saved macros and Run commands, kept in the settings with a trust record: the app writes a digest whenever it
/// saves them, and refuses to run them (after a warning) when the stored lists no longer match it — the same
/// safeguard the original applies to a hand-edited shortcuts file.
public struct UserCommands: @unchecked Sendable {
    public let defaults: UserDefaults
    public init(defaults: UserDefaults) { self.defaults = defaults }

    static let shiftOption: UInt = (1 << 17) | (1 << 19), command: UInt = 1 << 20

    public static let defaultMacros = [
        Macro(name: "Trim Trailing Space and Save", key: KeyBinding(key: "s", modifiers: shiftOption | command),
              steps: [.command("trimTrailingSpace:", tag: 0), .command("saveDocumentAction:", tag: 0)]),
    ]
    public static let defaultRunCommands = [
        RunCommand(name: "Get PHP help", command: "https://www.php.net/$(CURRENT_WORD)"),
        RunCommand(name: "Wikipedia Search", command: "https://en.wikipedia.org/wiki/Special:Search?search=$(CURRENT_WORD)"),
        RunCommand(name: "Open selected file path in new instance", command: "open -n -a \"$(NPP_DIRECTORY)\" \"$(CURRENT_WORD)\""),
    ]

    public var macros: [Macro] {
        get { defaults.data(forKey: "macros").flatMap { try? JSONDecoder().decode([Macro].self, from: $0) } ?? Self.defaultMacros }
        nonmutating set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "macros"); trust() }
    }
    public var runCommands: [RunCommand] {
        get { defaults.data(forKey: "runCommands").flatMap { try? JSONDecoder().decode([RunCommand].self, from: $0) } ?? Self.defaultRunCommands }
        nonmutating set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "runCommands"); trust() }
    }

    private var digest: String {
        var d = Data()
        d += defaults.data(forKey: "macros") ?? Data()
        d += Data([0])
        d += defaults.data(forKey: "runCommands") ?? Data()
        return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    /// Never-saved lists (the built-in defaults) are trusted; saved ones must match the trust record.
    public var isTrusted: Bool {
        if defaults.data(forKey: "macros") == nil && defaults.data(forKey: "runCommands") == nil { return true }
        return defaults.string(forKey: "commandsTrust") == digest
    }

    /// Run › Validate saved commands and macros: marks the current lists as trusted.
    public func trust() { defaults.set(digest, forKey: "commandsTrust") }
}

/// Run dialog variables: `$(FULL_CURRENT_PATH)` and the others, plus `%ENV%` / `$ENV` style environment variables.
public enum RunVariables {
    public static let names = ["FULL_CURRENT_PATH", "CURRENT_DIRECTORY", "FILE_NAME", "NAME_PART", "EXT_PART", "CURRENT_WORD",
                               "NPP_DIRECTORY", "NPP_FULL_FILE_PATH", "CURRENT_LINE", "CURRENT_COLUMN", "CURRENT_LINESTR"]

    public static func expand(_ command: String, variables: [String: String], environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        var s = command
        for (k, v) in variables { s = s.replacingOccurrences(of: "$(\(k))", with: v) }
        // %NAME% environment variables (as on Windows); unknown names stay as typed.
        let re = try! NSRegularExpression(pattern: "%([A-Za-z_][A-Za-z0-9_]*)%")
        let ns = s as NSString
        var out = "", last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let name = ns.substring(with: m.range(at: 1))
            out += environment[name] ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    public static func fileVariables(path: String?, untitledName: String) -> [String: String] {
        guard let p = path else { return ["FULL_CURRENT_PATH": untitledName, "FILE_NAME": untitledName, "NAME_PART": untitledName,
                                          "EXT_PART": "", "CURRENT_DIRECTORY": ""] }
        let u = URL(fileURLWithPath: p)
        let ext = u.pathExtension
        return ["FULL_CURRENT_PATH": p, "CURRENT_DIRECTORY": u.deletingLastPathComponent().path, "FILE_NAME": u.lastPathComponent,
                "NAME_PART": u.deletingPathExtension().lastPathComponent, "EXT_PART": ext.isEmpty ? "" : "." + ext]
    }
}

/// Tools › MD5 / SHA-1 / SHA-256 / SHA-512.
public enum HashKind: Int, CaseIterable, Sendable {
    case md5, sha1, sha256, sha512
    public var name: String { ["MD5", "SHA-1", "SHA-256", "SHA-512"][rawValue] }
    public func hex(_ data: Data) -> String {
        let bytes: [UInt8]
        switch self {
        case .md5: bytes = Array(Insecure.MD5.hash(data: data))
        case .sha1: bytes = Array(Insecure.SHA1.hash(data: data))
        case .sha256: bytes = Array(SHA256.hash(data: data))
        case .sha512: bytes = Array(SHA512.hash(data: data))
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
    /// Digest of the text's UTF-8 bytes; with `perLine`, one digest per line.
    public func digest(text: String, perLine: Bool) -> String {
        guard perLine else { return hex(Data(text.utf8)) }
        return text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" })
            .map { hex(Data($0.utf8)) }.joined(separator: "\n")
    }
}

/// Column Editor numbering (Edit › Column Editor…).
public enum ColumnNumbers {
    public enum Leading: Int, Codable, Sendable { case none, zeros, spaces }
    public static func digitsValid(_ s: String, base: Int) -> Bool {
        s.isEmpty || Int(s, radix: base) != nil
    }
    /// The numbers for `rows` rows: start, step, each repeated `repeat` times, formatted in `base`, padded to the widest.
    public static func make(rows: Int, start: Int, step: Int, repeat rep: Int, base: Int, uppercase: Bool, leading: Leading) -> [String] {
        let r = max(1, rep)
        let values = (0..<rows).map { start + step * ($0 / r) }
        var strs = values.map { v -> String in
            let s = String(abs(v), radix: base, uppercase: uppercase)
            return v < 0 ? "-" + s : s
        }
        let width = strs.map(\.count).max() ?? 0
        strs = strs.map { s in
            let pad = width - s.count
            switch leading {
            case .none: return s
            case .zeros: return s.hasPrefix("-") ? "-" + String(repeating: "0", count: pad) + s.dropFirst() : String(repeating: "0", count: pad) + s
            case .spaces: return String(repeating: " ", count: pad) + s
            }
        }
        return strs
    }
}
