import Foundation

/// Windows (CR LF), Unix (LF) or Macintosh (CR), as in Edit › EOL Conversion and the status bar.
public enum LineEnding: String, Codable, CaseIterable, Sendable {
    case crlf, lf, cr

    public var displayName: String {
        switch self { case .crlf: return "Windows (CR LF)"; case .lf: return "Unix (LF)"; case .cr: return "Macintosh (CR)" }
    }
    /// Scintilla's SC_EOL_* value.
    public var scintillaMode: Int { switch self { case .crlf: return 0; case .cr: return 1; case .lf: return 2 } }

    /// The style of the first line ending in the text; nil when the text has none.
    public static func detect(_ data: Data) -> LineEnding? {
        var i = data.startIndex
        while i < data.endIndex {
            let c = data[i]
            if c == 0x0A { return .lf }
            if c == 0x0D { return (data.index(after: i) < data.endIndex && data[data.index(after: i)] == 0x0A) ? .crlf : .cr }
            i = data.index(after: i)
        }
        return nil
    }

    public static func detect(_ text: String) -> LineEnding? {
        for u in text.utf8 {
            if u == 0x0A { return .lf }
            if u == 0x0D { break }
        }
        if let r = text.utf8.firstIndex(of: 0x0D) {
            let next = text.utf8.index(after: r)
            return next < text.utf8.endIndex && text.utf8[next] == 0x0A ? .crlf : .cr
        }
        return nil
    }
}
