import Foundation

/// Single-byte code pages macOS does not provide, as the 128 characters for bytes 0x80–0xFF
/// (generated from the standard Unicode mapping tables, via Python's codecs). Bytes below 0x80 are ASCII.
enum SingleByteTables {
    static let high: [String: [Character]] = [
        "ibm720": Array("\u{80}\u{81}\u{E9}\u{E2}\u{84}\u{E0}\u{86}\u{E7}\u{EA}\u{EB}\u{E8}\u{EF}\u{EE}\u{8D}\u{8E}\u{8F}\u{90}\u{651}\u{652}\u{F4}\u{A4}\u{640}\u{FB}\u{F9}\u{621}\u{622}\u{623}\u{624}\u{A3}\u{625}\u{626}\u{627}\u{628}\u{629}\u{62A}\u{62B}\u{62C}\u{62D}\u{62E}\u{62F}\u{630}\u{631}\u{632}\u{633}\u{634}\u{635}\u{AB}\u{BB}\u{2591}\u{2592}\u{2593}\u{2502}\u{2524}\u{2561}\u{2562}\u{2556}\u{2555}\u{2563}\u{2551}\u{2557}\u{255D}\u{255C}\u{255B}\u{2510}\u{2514}\u{2534}\u{252C}\u{251C}\u{2500}\u{253C}\u{255E}\u{255F}\u{255A}\u{2554}\u{2569}\u{2566}\u{2560}\u{2550}\u{256C}\u{2567}\u{2568}\u{2564}\u{2565}\u{2559}\u{2558}\u{2552}\u{2553}\u{256B}\u{256A}\u{2518}\u{250C}\u{2588}\u{2584}\u{258C}\u{2590}\u{2580}\u{636}\u{637}\u{638}\u{639}\u{63A}\u{641}\u{B5}\u{642}\u{643}\u{644}\u{645}\u{646}\u{647}\u{648}\u{649}\u{64A}\u{2261}\u{64B}\u{64C}\u{64D}\u{64E}\u{64F}\u{650}\u{2248}\u{B0}\u{2219}\u{B7}\u{221A}\u{207F}\u{B2}\u{25A0}\u{A0}"),
        "ibm00858": Array("\u{C7}\u{FC}\u{E9}\u{E2}\u{E4}\u{E0}\u{E5}\u{E7}\u{EA}\u{EB}\u{E8}\u{EF}\u{EE}\u{EC}\u{C4}\u{C5}\u{C9}\u{E6}\u{C6}\u{F4}\u{F6}\u{F2}\u{FB}\u{F9}\u{FF}\u{D6}\u{DC}\u{F8}\u{A3}\u{D8}\u{D7}\u{192}\u{E1}\u{ED}\u{F3}\u{FA}\u{F1}\u{D1}\u{AA}\u{BA}\u{BF}\u{AE}\u{AC}\u{BD}\u{BC}\u{A1}\u{AB}\u{BB}\u{2591}\u{2592}\u{2593}\u{2502}\u{2524}\u{C1}\u{C2}\u{C0}\u{A9}\u{2563}\u{2551}\u{2557}\u{255D}\u{A2}\u{A5}\u{2510}\u{2514}\u{2534}\u{252C}\u{251C}\u{2500}\u{253C}\u{E3}\u{C3}\u{255A}\u{2554}\u{2569}\u{2566}\u{2560}\u{2550}\u{256C}\u{A4}\u{F0}\u{D0}\u{CA}\u{CB}\u{C8}\u{20AC}\u{CD}\u{CE}\u{CF}\u{2518}\u{250C}\u{2588}\u{2584}\u{A6}\u{CC}\u{2580}\u{D3}\u{DF}\u{D4}\u{D2}\u{F5}\u{D5}\u{B5}\u{FE}\u{DE}\u{DA}\u{DB}\u{D9}\u{FD}\u{DD}\u{AF}\u{B4}\u{AD}\u{B1}\u{2017}\u{BE}\u{B6}\u{A7}\u{F7}\u{B8}\u{B0}\u{A8}\u{B7}\u{B9}\u{B3}\u{B2}\u{25A0}\u{A0}"),
    ]

    static func decode(_ data: Data, table: [Character]) -> String {
        var s = String(); s.reserveCapacity(data.count)
        for b in data { s.append(b < 0x80 ? Character(Unicode.Scalar(b)) : table[Int(b) - 0x80]) }
        return s
    }

    static func encode(_ text: String, table: [Character]) -> Data? {
        var reverse: [Character: UInt8] = [:]
        for (i, c) in table.enumerated() where c != "\u{FFFD}" { reverse[c] = UInt8(0x80 + i) }
        var out = Data(); out.reserveCapacity(text.utf8.count)
        for c in text {
            if let a = c.asciiValue { out.append(a) } else if let b = reverse[c] { out.append(b) } else if c == "\r\n" { out.append(contentsOf: [13, 10]) } else { return nil }
        }
        return out
    }
}
