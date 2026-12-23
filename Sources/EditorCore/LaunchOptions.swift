import Foundation

/// The command-line options, as the original takes them (case-sensitive, any order), read from the app's launch
/// arguments or from the command-line tool.
public struct LaunchOptions: Equatable, Sendable {
    public enum Ghost: Equatable, Sendable { case egg(String), text(String), file(String) }

    public var files: [String] = []
    public var help = false, multiInstance = false, noPlugin = false
    public var language: String?, udl: String?, uiLanguage: String?
    public var line: Int?, column: Int?, position: Int?
    public var x: Int?, y: Int?
    public var monitor = false, monitorAll = false
    public var noSession = false, noTabBar = false
    public var readOnly = false, fullReadOnly = false, savingForbidden = false
    public var systemTray = false, loadingTime = false, alwaysOnTop = false
    public var openSession = false, recursive = false
    public var ghost: Ghost?, ghostSpeed: Int?
    public var quickPrint = false
    public var settingsDir: String?
    public var foldersAsWorkspace = false
    public var titleAdd: String?, pluginMessage: String?
    /// The folder relative paths start from (the tool passes the terminal's folder; our own option).
    public var cwd: String?
    /// Options the app doesn't know (reported, otherwise ignored).
    public var unknown: [String] = []

    public init() {}

    /// True when nothing beyond files was asked for.
    public var isEmpty: Bool { self == LaunchOptions() }

    private static func value(_ s: Substring) -> String {
        var v = String(s)
        if v.count >= 2, let f = v.first, f == v.last, f == "\"" || f == "'" { v = String(v.dropFirst().dropLast()) }
        return v
    }

    /// Reads the arguments (without the program path). `fileExists` decides whether the whole command line names one
    /// file with spaces (tried first, as the original does for an unquoted path).
    public static func parse(_ args: [String], fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> LaunchOptions {
        var o = LaunchOptions()
        var plain: [String] = []
        var i = 0
        func int(_ s: Substring) -> Int? { Int(value(s)) }
        while i < args.count {
            let a = args[i]; i += 1
            // macOS adds its own arguments: process serial numbers and `-NSKey value` / `-AppleKey value` defaults.
            if a.hasPrefix("-psn_") { continue }
            if a.hasPrefix("-NS") || a.hasPrefix("-Apple") { if i < args.count, !args[i].hasPrefix("-") { i += 1 }; continue }
            guard a.hasPrefix("-"), a.count > 1 else { plain.append(a); continue }
            switch a {
            case "--help": o.help = true
            case "-multiInst": o.multiInstance = true
            case "-noPlugin": o.noPlugin = true
            case "-monitor": o.monitor = true
            case "-monitoringMode": o.monitorAll = true
            case "-nosession": o.noSession = true
            case "-notabbar": o.noTabBar = true
            case "-ro": o.readOnly = true
            case "-fullReadOnly": o.fullReadOnly = true
            case "-fullReadOnlySavingForbidden": o.fullReadOnly = true; o.savingForbidden = true
            case "-systemtray": o.systemTray = true
            case "-loadingTime": o.loadingTime = true
            case "-alwaysOnTop": o.alwaysOnTop = true
            case "-openSession": o.openSession = true
            case "-r": o.recursive = true
            case "-quickPrint": o.quickPrint = true
            case "-openFoldersAsWorkspace": o.foldersAsWorkspace = true
            case "-qSpeed1", "-qSpeed2", "-qSpeed3": o.ghostSpeed = Int(String(a.last!))
            default:
                if let r = a.range(of: "=") {
                    let key = a[..<r.lowerBound], v = value(a[r.upperBound...])
                    switch key {
                    case "-udl": o.udl = v
                    case "-qn": o.ghost = .egg(v)
                    case "-qt": o.ghost = .text(v)
                    case "-qf": o.ghost = .file(v)
                    case "-settingsDir": o.settingsDir = v
                    case "-titleAdd": o.titleAdd = v
                    case "-pluginMessage": o.pluginMessage = v
                    case "--cwd": o.cwd = v
                    default: o.unknown.append(a)
                    }
                    continue
                }
                let rest = a.dropFirst(2)
                switch a.prefix(2) {
                case "-l" where !rest.isEmpty: o.language = value(rest)
                case "-L" where !rest.isEmpty: o.uiLanguage = value(rest)
                case "-n" where int(rest) != nil: o.line = int(rest)
                case "-c" where int(rest) != nil: o.column = int(rest)
                case "-p" where int(rest) != nil: o.position = int(rest)
                case "-x" where int(rest) != nil: o.x = int(rest)
                case "-y" where int(rest) != nil: o.y = int(rest)
                default: o.unknown.append(a)
                }
            }
        }
        if plain.count > 1 {
            let whole = plain.joined(separator: " ")
            if fileExists(o.absolute(whole)) && !plain.allSatisfy({ fileExists(o.absolute($0)) }) { plain = [whole] }
        }
        o.files = plain
        return o
    }

    /// A path from the command line as an absolute path (relative ones start from `cwd`).
    public func absolute(_ path: String) -> String {
        var p = path
        if p == "~" || p.hasPrefix("~/") { p = NSString(string: p).expandingTildeInPath }
        if p.hasPrefix("/") { return URL(fileURLWithPath: p).standardizedFileURL.path }
        let base = cwd ?? FileManager.default.currentDirectoryPath
        return URL(fileURLWithPath: base).appendingPathComponent(p).standardizedFileURL.path
    }

    /// The arguments again, with every path made absolute (what the tool hands to the running app).
    public static func absolutized(_ args: [String], cwd: String) -> [String] {
        var o = LaunchOptions(); o.cwd = cwd
        let parsed = parse(args) { FileManager.default.fileExists(atPath: o.absolute($0)) }
        var out = args.filter { $0.hasPrefix("-") && !$0.hasPrefix("--cwd=") }.map { a -> String in
            a.hasPrefix("-qf=") ? "-qf=" + o.absolute(value(a.dropFirst(4))) : a.hasPrefix("-settingsDir=") ? "-settingsDir=" + o.absolute(value(a.dropFirst(13))) : a
        }
        out.append("--cwd=" + cwd)
        return out + parsed.files.map { o.absolute($0) }
    }

    /// Files to open: wildcards (* ? [..]) in the last part of a path match names in that folder, and with -r in its
    /// subfolders too. Paths without wildcards are kept as they are.
    public func expandedFiles() -> [String] {
        files.flatMap { f -> [String] in
            let p = absolute(f)
            let name = (p as NSString).lastPathComponent
            guard name.contains(where: { "*?[".contains($0) }) else { return [p] }
            let dir = (p as NSString).deletingLastPathComponent
            return Self.matches(name, in: dir, recursive: recursive)
        }
    }

    static func matches(_ pattern: String, in dir: String, recursive: Bool) -> [String] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
        var out: [String] = [], subdirs: [String] = []
        for n in names.sorted() {
            let full = (dir as NSString).appendingPathComponent(n)
            var isDir: ObjCBool = false
            fm.fileExists(atPath: full, isDirectory: &isDir)
            if isDir.boolValue { if recursive && !n.hasPrefix(".") { subdirs.append(full) }; continue }
            if fnmatch(pattern, n, 0) == 0 { out.append(full) }
        }
        for d in subdirs { out += matches(pattern, in: d, recursive: true) }
        return out
    }

    /// Ghost typing delay per character for -qSpeed1…3 (slow, fast, fastest); easter eggs always type at speed 2.
    public static func ghostDelay(speed: Int?) -> TimeInterval { [0.12, 0.03, 0.004][max(1, min(3, speed ?? 2)) - 1] }

    /// The usage text (--help and Help › Command Line Arguments…).
    public static func usage(command: String) -> String {
        """
        Usage:
          \(command) [--help] [-multiInst] [-noPlugin] [-lLanguage] [-udl="My UDL Name"] [-LlangCode]
            [-nLineNumber] [-cColumnNumber] [-pPosition] [-xLeftPos] [-yTopPos] [-monitor] [-monitoringMode]
            [-nosession] [-notabbar] [-ro] [-fullReadOnly] [-fullReadOnlySavingForbidden] [-systemtray]
            [-loadingTime] [-alwaysOnTop] [-openSession] [-r] [-qn="Easter egg name" | -qt="Text" | -qf="File"]
            [-qSpeed1|2|3] [-quickPrint] [-settingsDir="folder"] [-openFoldersAsWorkspace] [-titleAdd="text"]
            [-pluginMessage="text"] [file or folder …]

        Options are case-sensitive and can come in any order.
          --help                  show this text
          -multiInst              open the files in a new window
          -noPlugin               start without loading extensions
          -lLanguage              open the files with this language (e.g. -lpython, -lcss)
          -udl="My UDL Name"      open the files with this user-defined language (wins over -l)
          -LlangCode              interface language for this launch (fr, de, zh-CN…) when \(AppFolders.appName) has it
          -nLineNumber            go to this line
          -cColumnNumber          go to this column
          -pPosition              go to this position (0-based, in bytes)
          -xLeftPos / -yTopPos    move the window (points from the top-left corner of the main screen)
          -monitor                open the files with live monitoring (tail -f)
          -monitoringMode         monitor every file opened from now on
          -nosession              start without the last session (and don't save it at quit)
          -notabbar               start without the tab bar
          -ro                     open the files read-only
          -fullReadOnly           open every file read-only (it can be switched off, and saving is allowed)
          -fullReadOnlySavingForbidden   the same, with saving forbidden
          -systemtray             start in the menu bar extra and stay there
          -loadingTime            show how long starting took
          -alwaysOnTop            keep the window above other windows
          -openSession            the file is a session file
          -r                      with wildcards (* ?), look in subfolders too
          -qn="name" / -qt="text" / -qf="file"   ghost typing: an easter egg, a text or a file's contents
          -qSpeed1|2|3            ghost typing speed: slow, fast, fastest
          -quickPrint             print the file, then quit
          -settingsDir="folder"   keep settings in this folder instead of Application Support
          -openFoldersAsWorkspace folders open in Folder as Workspace (files aren't opened)
          -titleAdd="text"        add " - text" to the window title
          -pluginMessage="text"   hand text to extensions (their "message" event)
          file or folder          what to open (absolute, or relative to the current folder)
        """
    }
}

/// Easter-egg quotes for ghost typing (-qn=name, or a name selected when About opens). Our own lines.
public enum EasterEggs {
    public static let quotes: [String: String] = [
        "grabwell": "A good editor stays out of the way.\nThis one tries to.",
        "typist": "Every long file began with a single keystroke.",
        "mac": "Think different, type the same.",
        "bug": "It's not a bug. It's an undocumented line ending.",
        "coffee": "while (awake) { code(); }\n// TODO: sleep",
    ]
    /// The quote for a name (`random` picks one); nil when there is none.
    public static func quote(_ name: String, random: () -> Int = { Int.random(in: 0..<1_000_000) }) -> String? {
        let key = name.lowercased()
        if key == "random" { let all = quotes.keys.sorted(); return quotes[all[random() % all.count]] }
        return quotes[key]
    }
}
