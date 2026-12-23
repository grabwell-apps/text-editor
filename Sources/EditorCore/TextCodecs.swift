import Foundation
import Compression

/// Encoders and decoders behind Tools › MIME Tools and Tools › Converter (the original's bundled plugins, built in).
/// They work on the selected text's UTF-8 bytes; results are text (decoded bytes that aren't UTF-8 read as Latin-1).
public enum TextCodecs {
    public enum Failure: Error, Equatable {
        case base64, quotedPrintable, urlDecode, hex
        case saml(step: String)
        /// The message the original shows, as title and text.
        public var message: (title: String, text: String) {
            switch self {
            case .base64: return ("Problem!", "Encoding Invalid!")
            case .quotedPrintable: return ("Quoted-printable decode error", "It's not a valid Quoted-printable text")
            case .urlDecode: return ("Problem!", "Could not URL Decode text.")
            case .hex: return ("Problem!", "Hex format is not conformed")
            case let .saml(step): return ("SAML Decode", "SAML decoding failed at the \(step) step.")
            }
        }
    }

    public static func text(_ bytes: [UInt8]) -> String {
        String(bytes: bytes, encoding: .utf8) ?? String(bytes.map { Character(UnicodeScalar($0)) })
    }

    /// Splits text into lines, keeping each line's own ending.
    static func lines(_ s: String) -> [(body: String, eol: String)] {
        var out: [(String, String)] = []
        var cur = ""
        var it = Array(s.unicodeScalars).makeIterator()
        var pending: UnicodeScalar? = nil
        while let c = pending ?? it.next() {
            pending = nil
            if c == "\r" {
                if let n = it.next() { if n == "\n" { out.append((cur, "\r\n")) } else { out.append((cur, "\r")); pending = n } } else { out.append((cur, "\r")) }
                cur = ""
            } else if c == "\n" { out.append((cur, "\n")); cur = "" }
            else { cur.unicodeScalars.append(c) }
        }
        if !cur.isEmpty || out.isEmpty { out.append((cur, "")) }
        return out
    }

    static func byLine(_ s: String, _ f: (String) throws -> String) rethrows -> String {
        try lines(s).map { try ($0.body.isEmpty ? "" : f($0.body)) + $0.eol }.joined()
    }

    // MARK: Base64

    public enum Base64Encode { case plain, padded, unixEOL, byLine }

    /// Encode: 64-character lines joined by `eol` (no padding); padded adds "="; Unix EOL uses LF with padding;
    /// by line encodes each line on its own.
    public static func base64Encode(_ s: String, _ kind: Base64Encode, eol: String = "\n") -> String {
        func enc(_ t: String, pad: Bool) -> String {
            var b = Data(t.utf8).base64EncodedString()
            if !pad { while b.hasSuffix("=") { b.removeLast() } }
            return b
        }
        func wrap(_ b: String, _ sep: String) -> String {
            var out: [String] = [], cur = b[...]
            while cur.count > 64 { out.append(String(cur.prefix(64))); cur = cur.dropFirst(64) }
            out.append(String(cur))
            return out.joined(separator: sep)
        }
        switch kind {
        case .plain: return wrap(enc(s, pad: false), eol)
        case .padded: return wrap(enc(s, pad: true), eol)
        case .unixEOL: return wrap(enc(s, pad: true), "\n")
        case .byLine: return byLine(s) { enc($0, pad: true) }
        }
    }

    public enum Base64Decode { case lenient, strict, byLine }

    /// Decode ignores spaces and line breaks and accepts missing padding; strict allows only line breaks besides the
    /// alphabet and needs whole 4-character groups; by line decodes each line on its own.
    public static func base64Decode(_ s: String, _ kind: Base64Decode) throws -> String {
        func dec(_ t: String, strict: Bool) throws -> [UInt8] {
            let alphabet = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")
            var clean = ""
            for ch in t {
                if ch == "\n" || ch == "\r" { continue }
                if !strict && (ch == " " || ch == "\t") { continue }
                guard alphabet.contains(ch) else { throw Failure.base64 }
                clean.append(ch)
            }
            if let eq = clean.firstIndex(of: "="), clean[eq...].contains(where: { $0 != "=" }) { throw Failure.base64 }
            if strict { guard clean.count % 4 == 0 else { throw Failure.base64 } }
            else { while clean.count % 4 != 0 { clean += "=" } }
            guard let d = Data(base64Encoded: clean) else { throw Failure.base64 }
            return [UInt8](d)
        }
        switch kind {
        case .lenient: return text(try dec(s, strict: false))
        case .strict: return text(try dec(s, strict: true))
        case .byLine: return try byLine(s) { text(try dec($0, strict: false)) }
        }
    }

    // MARK: Quoted-printable (RFC 2045)

    public static func quotedPrintableEncode(_ s: String) -> String {
        var out = ""
        for (body, eol) in lines(s) {
            let bytes = Array(body.utf8)
            var line = ""
            for (i, b) in bytes.enumerated() {
                let last = i == bytes.count - 1
                var piece: String
                if (b >= 33 && b <= 126 && b != 61) || ((b == 32 || b == 9) && !last) { piece = String(UnicodeScalar(b)) }
                else { piece = String(format: "=%02X", b) }
                if line.count + piece.count > 75 { out += line + "=" + (eol.isEmpty ? "\n" : eol); line = "" }
                line += piece
            }
            out += line + eol
        }
        return out
    }

    public static func quotedPrintableDecode(_ s: String) throws -> String {
        var out: [UInt8] = []
        let b = Array(s.utf8)
        var i = 0
        while i < b.count {
            if b[i] == 61 {   // "="
                if i + 1 < b.count, b[i + 1] == 10 { i += 2; continue }
                if i + 2 < b.count, b[i + 1] == 13, b[i + 2] == 10 { i += 3; continue }
                if i + 1 == b.count { i += 1; continue }
                guard i + 2 < b.count, let v = UInt8(String(bytes: b[(i + 1)...(i + 2)], encoding: .ascii) ?? "", radix: 16) else { throw Failure.quotedPrintable }
                out.append(v); i += 3
            } else { out.append(b[i]); i += 1 }
        }
        return text(out)
    }

    // MARK: URL

    public enum URLEncode { case rfc1738, extended, full }

    /// RFC1738 keeps letters, digits and $-_.+!*'(),; Extended keeps only letters, digits and -_.~; Full encodes
    /// every byte. Line breaks are encoded unless working by line.
    public static func urlEncode(_ s: String, _ kind: URLEncode, byLine lineByLine: Bool = false) -> String {
        func enc(_ t: String) -> String {
            let keep: Set<UInt8>
            switch kind {
            case .rfc1738: keep = Set(Array("$-_.+!*'(),".utf8))
            case .extended: keep = Set(Array("-_.~".utf8))
            case .full: keep = []
            }
            return t.utf8.map { b -> String in
                let alnum = (b >= 48 && b <= 57) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122)
                return kind != .full && (alnum || keep.contains(b)) ? String(UnicodeScalar(b)) : String(format: "%%%02X", b)
            }.joined()
        }
        return lineByLine ? byLine(s, enc) : enc(s)
    }

    public static func urlDecode(_ s: String) throws -> String {
        var out: [UInt8] = []
        let b = Array(s.utf8)
        var i = 0
        while i < b.count {
            if b[i] == 37 {   // "%"
                guard i + 2 < b.count, let v = UInt8(String(bytes: b[(i + 1)...(i + 2)], encoding: .ascii) ?? "", radix: 16) else { throw Failure.urlDecode }
                out.append(v); i += 3
            } else { out.append(b[i]); i += 1 }
        }
        return text(out)
    }

    // MARK: SAML (URL decode → Base64 decode → inflate)

    public static func samlDecode(_ s: String) throws -> String {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let url: String
        do { url = try urlDecode(trimmed) } catch { throw Failure.saml(step: "URL decode") }
        let compact = url.filter { !$0.isWhitespace }
        var padded = compact
        while padded.count % 4 != 0 { padded += "=" }
        guard let raw = Data(base64Encoded: padded), !raw.isEmpty else { throw Failure.saml(step: "Base64 decode") }
        guard let inflated = inflate([UInt8](raw)), !inflated.isEmpty else { throw Failure.saml(step: "inflate") }
        return text(inflated)
    }

    /// Raw DEFLATE (no zlib header), as SAML redirect bindings use.
    public static func inflate(_ input: [UInt8]) -> [UInt8]? {
        var capacity = max(1024, input.count * 8)
        while capacity <= 64 << 20 {
            var out = [UInt8](repeating: 0, count: capacity)
            let n = compression_decode_buffer(&out, capacity, input, input.count, nil, COMPRESSION_ZLIB)
            if n == 0 { return nil }
            if n < capacity { return Array(out[0..<n]) }
            capacity *= 4
        }
        return nil
    }

    public static func deflate(_ input: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: input.count + 1024)
        let n = compression_encode_buffer(&out, out.count, input, input.count, nil, COMPRESSION_ZLIB)
        return Array(out[0..<n])
    }

    // MARK: Converter

    public struct HexOptions: Equatable, Sendable {
        public var space = false, uppercase = true, perLine = 16
        public init(space: Bool = false, uppercase: Bool = true, perLine: Int = 16) { self.space = space; self.uppercase = uppercase; self.perLine = perLine }
    }

    /// ASCII -> HEX: each byte as two hex digits, optionally spaced, broken into lines of `perLine` bytes (0 = one line).
    public static func toHex(_ s: String, _ o: HexOptions, eol: String = "\n") -> String {
        let codes = s.utf8.map { String(format: o.uppercase ? "%02X" : "%02x", $0) }
        let sep = o.space ? " " : ""
        guard o.perLine > 0 else { return codes.joined(separator: sep) }
        return stride(from: 0, to: codes.count, by: o.perLine).map { codes[$0..<min($0 + o.perLine, codes.count)].joined(separator: sep) }
            .joined(separator: eol)
    }

    /// HEX -> ASCII: pairs of hex digits; spaces and line breaks between them are ignored.
    public static func fromHex(_ s: String) throws -> String {
        let digits = s.filter { !$0.isWhitespace }
        guard !digits.isEmpty, digits.count % 2 == 0 else { throw Failure.hex }
        var out: [UInt8] = []
        var i = digits.startIndex
        while i < digits.endIndex {
            let j = digits.index(i, offsetBy: 2)
            guard let v = UInt8(digits[i..<j], radix: 16) else { throw Failure.hex }
            out.append(v); i = j
        }
        return text(out)
    }

    /// Conversion panel: one value shown as a character and in four bases. Nil when the text isn't a valid value.
    public struct Conversion: Equatable, Sendable {
        public var value: UInt32
        public var character: String { UnicodeScalar(value).map { $0.properties.generalCategory == .control ? "" : String($0) } ?? "" }
        public var decimal: String { String(value) }
        public var hex: String { String(value, radix: 16, uppercase: true) }
        public var binary: String { String(value, radix: 2) }
        public var octal: String { String(value, radix: 8) }
        public init?(character s: String) { guard s.unicodeScalars.count == 1, let u = s.unicodeScalars.first else { return nil }; value = u.value }
        public init?(_ s: String, radix: Int) {
            let t = s.trimmingCharacters(in: .whitespaces)
            guard let v = UInt32(t, radix: radix), v <= 0x10FFFF else { return nil }
            value = v
        }
    }
}
