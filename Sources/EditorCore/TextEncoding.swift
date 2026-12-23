import Foundation

/// How a document's bytes are read and written. Mirrors the Encoding menu: ANSI, UTF-8, UTF-8 with BOM,
/// UTF-16 BE/LE with BOM, or one of the legacy character sets.
public struct TextEncoding: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case ansi, utf8, utf8BOM, utf16BE, utf16LE, charset }
    public var kind: Kind
    /// IANA name, for `.charset` only (e.g. "windows-1251", "koi8-r", "shift_jis").
    public var charset: String?

    public init(_ kind: Kind, charset: String? = nil) { self.kind = kind; self.charset = kind == .charset ? charset : nil }
    public static let ansi = TextEncoding(.ansi), utf8 = TextEncoding(.utf8), utf8BOM = TextEncoding(.utf8BOM),
        utf16BE = TextEncoding(.utf16BE), utf16LE = TextEncoding(.utf16LE)
    public static func charset(_ iana: String) -> TextEncoding { TextEncoding(.charset, charset: iana) }
    /// OEM-US (CP437), the code page of MS-DOS text and ASCII art.
    public static let oemUS = TextEncoding.charset("ibm437")

    /// The Mac has no system "ANSI" code page; the app uses Windows-1252 unless the user picks another.
    public static var ansiCharset = "windows-1252"

    /// Status-bar and menu name.
    public var displayName: String {
        switch kind {
        case .ansi: return "ANSI"
        case .utf8: return "UTF-8"
        case .utf8BOM: return "UTF-8-BOM"
        case .utf16BE: return "UTF-16 BE BOM"
        case .utf16LE: return "UTF-16 LE BOM"
        case .charset: return CharacterSets.all.first { $0.iana == charset }?.name ?? (charset ?? "?")
        }
    }

    var bom: [UInt8] {
        switch kind {
        case .utf8BOM: return [0xEF, 0xBB, 0xBF]
        case .utf16BE: return [0xFE, 0xFF]
        case .utf16LE: return [0xFF, 0xFE]
        default: return []
        }
    }

    public var stringEncoding: String.Encoding {
        switch kind {
        case .utf8, .utf8BOM: return .utf8
        case .utf16BE: return .utf16BigEndian
        case .utf16LE: return .utf16LittleEndian
        case .ansi: return Self.encoding(iana: Self.ansiCharset) ?? .windowsCP1252
        case .charset: return Self.encoding(iana: charset ?? "") ?? .isoLatin1
        }
    }

    /// Whether this machine can read and write the character set (system codec or a built-in table).
    public static func isSupported(iana: String) -> Bool { SingleByteTables.high[iana] != nil || encoding(iana: iana) != nil }

    static func encoding(iana: String) -> String.Encoding? {
        let cf = CFStringConvertIANACharSetNameToEncoding(iana as CFString)
        guard cf != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
    }

    // MARK: Reading

    public struct DetectOptions: Sendable {
        /// "Apply to opened ANSI files": pure-ASCII files open as UTF-8 (default on).
        public var asciiAsUTF8 = true
        /// "Autodetect character encoding": guess legacy character sets from byte patterns (default on).
        public var guessLegacy = true
        public init() {}
    }

    /// Decides the encoding in the documented order: BOM, then an XML/HTML declaration, then pure ASCII,
    /// then valid UTF-8, then a byte-pattern guess (if on), else ANSI.
    public static func detect(_ data: Data, options: DetectOptions = DetectOptions()) -> TextEncoding {
        let b = [UInt8](data.prefix(4))
        if b.starts(with: [0xEF, 0xBB, 0xBF]) { return .utf8BOM }
        if b.starts(with: [0xFF, 0xFE]) { return .utf16LE }
        if b.starts(with: [0xFE, 0xFF]) { return .utf16BE }
        if let declared = declaredCharset(data) {
            let lower = declared.lowercased()
            if lower == "utf-8" || lower == "utf8" { return .utf8 }
            if let known = CharacterSets.all.first(where: { $0.iana == lower || $0.aliases.contains(lower) }) { return .charset(known.iana) }
            if isSupported(iana: lower) { return .charset(lower) }
        }
        if data.allSatisfy({ $0 < 0x80 }) { return options.asciiAsUTF8 ? .utf8 : .ansi }
        if String(data: data, encoding: .utf8) != nil { return .utf8 }
        if options.guessLegacy, let guess = guessLegacy(data) { return guess }
        return .ansi
    }

    /// `<?xml … encoding="…"?>`, `<meta charset="…">` or `content="…charset=…"` in the first 1 KB.
    static func declaredCharset(_ data: Data) -> String? {
        guard let head = String(data: data.prefix(1024), encoding: .isoLatin1) else { return nil }
        let patterns = [#"<\?xml[^>]*encoding\s*=\s*["']([A-Za-z0-9_.:-]+)["']"#,
                        #"<meta[^>]*charset\s*=\s*["']?([A-Za-z0-9_.:-]+)"#]
        for p in patterns {
            if let r = head.range(of: p, options: [.regularExpression, .caseInsensitive]) {
                let match = String(head[r])
                if let v = match.range(of: #"(?<=charset=|encoding=)\s*["']?[A-Za-z0-9_.:-]+"#, options: [.regularExpression, .caseInsensitive]) {
                    return match[v].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                }
            }
        }
        return nil
    }

    /// Apple's detector, limited to the character sets the app offers.
    static func guessLegacy(_ data: Data) -> TextEncoding? {
        let offered = CharacterSets.all.compactMap { cs -> NSNumber? in encoding(iana: cs.iana).map { NSNumber(value: $0.rawValue) } }
        var converted: NSString?
        var lossy = ObjCBool(false)
        let raw = NSString.stringEncoding(for: data, encodingOptions: [.suggestedEncodingsKey: offered, .useOnlySuggestedEncodingsKey: true,
                                                                        .allowLossyKey: false],
                                          convertedString: &converted, usedLossyConversion: &lossy)
        guard raw != 0, !lossy.boolValue else { return nil }
        if let cs = CharacterSets.all.first(where: { encoding(iana: $0.iana)?.rawValue == raw }) {
            return cs.iana == ansiCharset ? .ansi : .charset(cs.iana)
        }
        return nil
    }

    /// Decodes bytes (BOM removed). Legacy sets never fail: undecodable bytes fall back to ISO 8859-1.
    public func decode(_ data: Data) -> String {
        let body = data.starts(with: bom) ? data.dropFirst(bom.count) : data[...]
        if kind == .charset, let t = SingleByteTables.high[charset ?? ""] { return SingleByteTables.decode(Data(body), table: t) }
        if let s = String(data: Data(body), encoding: stringEncoding) { return s }
        if kind == .utf8 || kind == .utf8BOM { return String(decoding: body, as: UTF8.self) }
        return String(data: Data(body), encoding: .isoLatin1) ?? ""
    }

    // MARK: Writing

    /// Encodes with the BOM. Returns nil when some characters can't be stored in this encoding.
    public func encode(_ text: String) -> Data? {
        if kind == .charset, let t = SingleByteTables.high[charset ?? ""] { return SingleByteTables.encode(text, table: t) }
        guard let body = text.data(using: stringEncoding, allowLossyConversion: false) else { return nil }
        return Data(bom) + body
    }
}

/// The legacy character sets of the Encoding › Character sets submenu, grouped by region as in the original.
public enum CharacterSets {
    public struct Entry: Sendable { public let region: String, name: String, iana: String; public let aliases: [String] }
    static func e(_ region: String, _ name: String, _ iana: String, _ aliases: [String] = []) -> Entry {
        Entry(region: region, name: name, iana: iana, aliases: aliases)
    }
    public static let all: [Entry] = [
        e("Arabic", "ISO 8859-6", "iso-8859-6"), e("Arabic", "OEM 720", "ibm720"), e("Arabic", "Windows-1256", "windows-1256"),
        e("Baltic", "ISO 8859-4", "iso-8859-4"), e("Baltic", "ISO 8859-13", "iso-8859-13"), e("Baltic", "OEM 775", "ibm775"),
        e("Baltic", "Windows-1257", "windows-1257"),
        e("Celtic", "ISO 8859-14", "iso-8859-14"),
        e("Cyrillic", "ISO 8859-5", "iso-8859-5"), e("Cyrillic", "KOI8-R", "koi8-r"), e("Cyrillic", "KOI8-U", "koi8-u"),
        e("Cyrillic", "Macintosh", "x-mac-cyrillic", ["macintosh-cyrillic"]), e("Cyrillic", "OEM 855", "ibm855"),
        e("Cyrillic", "OEM 866", "ibm866", ["cp866"]), e("Cyrillic", "Windows-1251", "windows-1251", ["cp1251"]),
        e("Central European", "OEM 852", "ibm852"), e("Central European", "Windows-1250", "windows-1250", ["cp1250"]),
        e("Chinese", "Big5 (Traditional)", "big5"), e("Chinese", "GB2312 (Simplified)", "gb2312", ["gbk", "gb18030"]),
        e("Eastern European", "ISO 8859-2", "iso-8859-2"),
        e("Greek", "ISO 8859-7", "iso-8859-7"), e("Greek", "OEM 737", "ibm737"), e("Greek", "OEM 869", "ibm869"),
        e("Greek", "Windows-1253", "windows-1253"),
        e("Hebrew", "ISO 8859-8", "iso-8859-8"), e("Hebrew", "OEM 862", "ibm862"), e("Hebrew", "Windows-1255", "windows-1255"),
        e("Japanese", "Shift-JIS", "shift_jis", ["sjis", "shift-jis", "windows-31j"]),
        e("Korean", "Windows 949", "windows-949", ["cp949", "ks_c_5601-1987"]), e("Korean", "EUC-KR", "euc-kr"),
        e("North European", "OEM 861 : Icelandic", "ibm861"), e("North European", "OEM 865 : Nordic", "ibm865"),
        e("Thai", "TIS-620", "tis-620", ["windows-874"]),
        e("Turkish", "ISO 8859-3", "iso-8859-3"), e("Turkish", "ISO 8859-9", "iso-8859-9"), e("Turkish", "OEM 857", "ibm857"),
        e("Turkish", "Windows-1254", "windows-1254"),
        e("Western European", "ISO 8859-1", "iso-8859-1", ["latin1", "iso8859-1"]), e("Western European", "ISO 8859-15", "iso-8859-15"),
        e("Western European", "OEM 850", "ibm850"), e("Western European", "OEM 858", "ibm00858"),
        e("Western European", "OEM 860 : Portuguese", "ibm860"), e("Western European", "OEM 863 : French", "ibm863"),
        e("Western European", "OEM-US : CP437", "ibm437", ["cp437"]), e("Western European", "Windows-1252", "windows-1252", ["cp1252"]),
        e("Vietnamese", "Windows-1258", "windows-1258"),
    ]
    /// Regions in menu order.
    public static var regions: [String] { all.reduce(into: [String]()) { if !$0.contains($1.region) { $0.append($1.region) } } }
}
