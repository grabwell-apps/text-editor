import Foundation

/// A Project panel's workspace: projects of virtual folders and files, not tied to the disk layout. Stored in the
/// same small XML layout Notepad++ uses (NotepadPlus > Project > Folder > File), so existing workspace files open;
/// file paths are relative to the workspace file.
public final class WorkspaceNode: NSObject, @unchecked Sendable {
    public enum Kind: Sendable { case workspace, project, folder, file }
    public var kind: Kind
    public var name: String
    /// Absolute path, for files.
    public var path: String?
    public var children: [WorkspaceNode]
    public weak var parent: WorkspaceNode?

    public init(_ kind: Kind, name: String, path: String? = nil, children: [WorkspaceNode] = []) {
        self.kind = kind; self.name = name; self.path = path; self.children = children
        super.init()
        for c in children { c.parent = self }
    }

    public func add(_ n: WorkspaceNode, at index: Int? = nil) {
        n.parent = self
        children.insert(n, at: min(index ?? children.count, children.count))
    }
    public func remove() { parent?.children.removeAll { $0 === self }; parent = nil }

    /// Moves within the parent by `delta` places; returns false at either end.
    @discardableResult
    public func move(by delta: Int) -> Bool {
        guard let p = parent, let i = p.children.firstIndex(where: { $0 === self }) else { return false }
        let j = i + delta
        guard p.children.indices.contains(j) else { return false }
        p.children.swapAt(i, j)
        return true
    }

    public var allFiles: [String] { kind == .file ? [path].compactMap { $0 } : children.flatMap(\.allFiles) }

    // MARK: XML

    public static func read(_ url: URL) -> WorkspaceNode? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        final class Reader: NSObject, XMLParserDelegate {
            let base: URL
            var root: WorkspaceNode
            var stack: [WorkspaceNode]
            var sawRoot = false
            init(base: URL, name: String) { self.base = base; root = WorkspaceNode(.workspace, name: name); stack = [root] }
            func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
                switch e {
                case "NotepadPlus": sawRoot = true
                case "Project", "Folder":
                    let n = WorkspaceNode(e == "Project" ? .project : .folder, name: a["name"] ?? "")
                    stack.last!.add(n); stack.append(n)
                case "File":
                    let raw = (a["name"] ?? "").replacingOccurrences(of: "\\", with: "/")
                    let abs = raw.hasPrefix("/") ? raw : base.appendingPathComponent(raw).standardizedFileURL.path
                    stack.last!.add(WorkspaceNode(.file, name: (abs as NSString).lastPathComponent, path: abs))
                default: break
                }
            }
            func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
                if (e == "Project" || e == "Folder") && stack.count > 1 { stack.removeLast() }
            }
        }
        let r = Reader(base: url.deletingLastPathComponent(), name: url.deletingPathExtension().lastPathComponent)
        let x = XMLParser(data: data)
        x.delegate = r
        guard x.parse(), r.sawRoot else { return nil }
        return r.root
    }

    public func xml(relativeTo dir: URL) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        func rel(_ p: String) -> String {
            let base = dir.standardizedFileURL.pathComponents, parts = URL(fileURLWithPath: p).standardizedFileURL.pathComponents
            var i = 0
            while i < min(base.count, parts.count) && base[i] == parts[i] { i += 1 }
            guard i > 1 else { return p }
            return (Array(repeating: "..", count: base.count - i) + parts[i...]).joined(separator: "/")
        }
        var out = "<?xml version=\"1.0\" encoding=\"UTF-8\" ?>\n<NotepadPlus>\n"
        func emit(_ n: WorkspaceNode, _ depth: Int) {
            let pad = String(repeating: "    ", count: depth)
            switch n.kind {
            case .file: out += "\(pad)<File name=\"\(esc(rel(n.path ?? n.name)))\" />\n"
            case .project, .folder:
                let tag = n.kind == .project ? "Project" : "Folder"
                out += "\(pad)<\(tag) name=\"\(esc(n.name))\">\n"
                n.children.forEach { emit($0, depth + 1) }
                out += "\(pad)</\(tag)>\n"
            case .workspace: n.children.forEach { emit($0, depth) }
            }
        }
        emit(self, 1)
        return out + "</NotepadPlus>\n"
    }

    public func write(to url: URL) throws {
        try Data(xml(relativeTo: url.deletingLastPathComponent()).utf8).write(to: url, options: .atomic)
    }
}

/// View › Summary counts.
public struct DocumentStats: Equatable, Sendable {
    public var characters: Int   // without line endings
    public var words: Int
    public var lines: Int
    public var bytes: Int

    public init(_ text: String) {
        bytes = text.utf8.count
        var chars = 0, words = 0, inWord = false, lines = 1
        var prevCR = false
        for u in text.unicodeScalars {
            if u == "\n" { if !prevCR { lines += 1 }; prevCR = false; inWord = false; continue }
            if u == "\r" { lines += 1; prevCR = true; inWord = false; continue }
            prevCR = false
            chars += 1
            let w = CharacterSet.alphanumerics.contains(u) || u == "_"
            if w && !inWord { words += 1 }
            inWord = w
        }
        characters = chars; self.words = words; self.lines = lines
    }
}

/// The Character panel's 256 rows for an 8-bit encoding: value, hex, character, HTML name and numeric entities.
public enum CharacterTable {
    public struct Row: Equatable, Sendable {
        public var value: Int
        public var hex: String
        public var character: String
        /// What gets inserted for the Character column: the real Unicode character.
        public var scalar: Unicode.Scalar?
        public var htmlName: String
        public var htmlDecimal: String
        public var htmlHex: String
    }

    static let controlNames = ["NUL", "SOH", "STX", "ETX", "EOT", "ENQ", "ACK", "BEL", "BS", "TAB", "LF", "VT", "FF", "CR", "SO", "SI",
                               "DLE", "DC1", "DC2", "DC3", "DC4", "NAK", "SYN", "ETB", "CAN", "EM", "SUB", "ESC", "FS", "GS", "RS", "US"]

    /// HTML 4 character entity names by code point (the ones an 8-bit code page can produce).
    public static let entityNames: [UInt32: String] = {
        var m: [UInt32: String] = [34: "&quot;", 38: "&amp;", 60: "&lt;", 62: "&gt;"]
        let latin1 = ["nbsp", "iexcl", "cent", "pound", "curren", "yen", "brvbar", "sect", "uml", "copy", "ordf", "laquo", "not", "shy",
                      "reg", "macr", "deg", "plusmn", "sup2", "sup3", "acute", "micro", "para", "middot", "cedil", "sup1", "ordm", "raquo",
                      "frac14", "frac12", "frac34", "iquest", "Agrave", "Aacute", "Acirc", "Atilde", "Auml", "Aring", "AElig", "Ccedil",
                      "Egrave", "Eacute", "Ecirc", "Euml", "Igrave", "Iacute", "Icirc", "Iuml", "ETH", "Ntilde", "Ograve", "Oacute",
                      "Ocirc", "Otilde", "Ouml", "times", "Oslash", "Ugrave", "Uacute", "Ucirc", "Uuml", "Yacute", "THORN", "szlig",
                      "agrave", "aacute", "acirc", "atilde", "auml", "aring", "aelig", "ccedil", "egrave", "eacute", "ecirc", "euml",
                      "igrave", "iacute", "icirc", "iuml", "eth", "ntilde", "ograve", "oacute", "ocirc", "otilde", "ouml", "divide",
                      "oslash", "ugrave", "uacute", "ucirc", "uuml", "yacute", "thorn", "yuml"]
        for (i, n) in latin1.enumerated() { m[UInt32(160 + i)] = "&\(n);" }
        let extra: [(UInt32, String)] = [(0x152, "OElig"), (0x153, "oelig"), (0x160, "Scaron"), (0x161, "scaron"), (0x178, "Yuml"),
                                         (0x192, "fnof"), (0x2C6, "circ"), (0x2DC, "tilde"), (0x2013, "ndash"), (0x2014, "mdash"),
                                         (0x2018, "lsquo"), (0x2019, "rsquo"), (0x201A, "sbquo"), (0x201C, "ldquo"), (0x201D, "rdquo"),
                                         (0x201E, "bdquo"), (0x2020, "dagger"), (0x2021, "Dagger"), (0x2022, "bull"), (0x2026, "hellip"),
                                         (0x2030, "permil"), (0x2039, "lsaquo"), (0x203A, "rsaquo"), (0x20AC, "euro"), (0x2122, "trade"),
                                         (0x17D, "Zcaron"), (0x17E, "zcaron")]
        for (k, n) in extra { m[k] = "&\(n);" }
        return m
    }()

    public static func rows(encoding: String.Encoding) -> [Row] {
        (0..<256).map { v in
            let scalar: Unicode.Scalar? = v < 128 ? Unicode.Scalar(UInt8(v))
                : String(data: Data([UInt8(v)]), encoding: encoding)?.unicodeScalars.first
            let ch: String
            if v < 32 { ch = controlNames[v] } else if v == 127 { ch = "DEL" }
            else if v == 0xA0 && scalar?.value == 0xA0 { ch = "NBSP" } else if v == 0xAD && scalar?.value == 0xAD { ch = "SHY" }
            else { ch = scalar.map { String(Character($0)) } ?? "" }
            let code = scalar?.value ?? UInt32(v)
            return Row(value: v, hex: String(format: "%02X", v), character: ch, scalar: scalar,
                       htmlName: scalar.flatMap { entityNames[$0.value] } ?? "",
                       htmlDecimal: v < 32 && v != 9 && v != 10 && v != 13 ? "" : "&#\(code);",
                       htmlHex: v < 32 && v != 9 && v != 10 && v != 13 ? "" : "&#x\(String(code, radix: 16, uppercase: true));")
        }
    }
}
