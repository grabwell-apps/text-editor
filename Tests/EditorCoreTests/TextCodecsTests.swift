import XCTest
@testable import EditorCore

final class TextCodecsTests: XCTestCase {
    typealias T = TextCodecs

    func testBase64() throws {
        XCTAssertEqual(T.base64Encode("hi", .plain), "aGk")
        XCTAssertEqual(T.base64Encode("hi", .padded), "aGk=")
        let long = String(repeating: "a", count: 60)
        XCTAssertEqual(T.base64Encode(long, .unixEOL).split(separator: "\n").map(\.count), [64, 16])
        XCTAssertEqual(T.base64Encode(long, .plain, eol: "\r\n").components(separatedBy: "\r\n").count, 2)
        XCTAssertEqual(T.base64Encode("hi\nyo\n", .byLine), "aGk=\neW8=\n")
        XCTAssertEqual(try T.base64Decode("aGk", .lenient), "hi")
        XCTAssertEqual(try T.base64Decode("aG k=\n", .lenient), "hi")
        XCTAssertThrowsError(try T.base64Decode("aGk", .strict))
        XCTAssertThrowsError(try T.base64Decode("a$Gk", .lenient)) { XCTAssertEqual($0 as? T.Failure, .base64) }
        XCTAssertEqual(try T.base64Decode("aGk=\neW8=\n", .byLine), "hi\nyo\n")
        XCTAssertEqual(try T.base64Decode(T.base64Encode("héllo ✓", .padded), .strict), "héllo ✓")
    }

    func testQuotedPrintable() throws {
        let s = "café = ok \nline2"
        let q = T.quotedPrintableEncode(s)
        XCTAssertEqual(q, "caf=C3=A9 =3D ok=20\nline2")
        XCTAssertEqual(try T.quotedPrintableDecode(q), s)
        let long = String(repeating: "x", count: 100)
        let ql = T.quotedPrintableEncode(long)
        XCTAssertTrue(ql.split(separator: "\n").allSatisfy { $0.count <= 76 })
        XCTAssertEqual(try T.quotedPrintableDecode(ql), long)
        XCTAssertThrowsError(try T.quotedPrintableDecode("bad =ZZ")) { XCTAssertEqual($0 as? T.Failure, .quotedPrintable) }
    }

    func testURL() throws {
        XCTAssertEqual(T.urlEncode("a b/c~(d)", .rfc1738), "a%20b%2Fc%7E(d)")
        XCTAssertEqual(T.urlEncode("a b/c~(d)", .extended), "a%20b%2Fc~%28d%29")
        XCTAssertEqual(T.urlEncode("ab", .full), "%61%62")
        XCTAssertEqual(T.urlEncode("a b\nc d", .rfc1738), "a%20b%0Ac%20d")
        XCTAssertEqual(T.urlEncode("a b\nc d", .rfc1738, byLine: true), "a%20b\nc%20d")
        XCTAssertEqual(try T.urlDecode("caf%C3%A9+x"), "café+x")
        XCTAssertThrowsError(try T.urlDecode("100%")) { XCTAssertEqual($0 as? T.Failure, .urlDecode) }
    }

    func testSAML() throws {
        let xml = "<samlp:AuthnRequest ID=\"x\"/>"
        let b64 = Data(T.deflate(Array(xml.utf8))).base64EncodedString()
        let url = T.urlEncode(b64, .extended)
        XCTAssertEqual(try T.samlDecode(url), xml)
        XCTAssertThrowsError(try T.samlDecode("%%%")) { XCTAssertEqual($0 as? T.Failure, .saml(step: "URL decode")) }
        XCTAssertThrowsError(try T.samlDecode("aGk="))
    }

    func testConverter() throws {
        XCTAssertEqual(T.toHex("AB", .init()), "4142")
        XCTAssertEqual(T.toHex("abc", .init(space: true, uppercase: false, perLine: 2)), "61 62\n63")
        XCTAssertEqual(T.toHex("abc", .init(perLine: 0)), "616263")
        XCTAssertEqual(try T.fromHex("41 42\n43"), "ABC")
        XCTAssertThrowsError(try T.fromHex("4G")) { XCTAssertEqual($0 as? T.Failure, .hex) }
        XCTAssertThrowsError(try T.fromHex("414"))
        let c = T.Conversion(character: "A")!
        XCTAssertEqual([c.decimal, c.hex, c.binary, c.octal], ["65", "41", "1000001", "101"])
        XCTAssertEqual(T.Conversion("ff", radix: 16)?.character, "ÿ")
        XCTAssertNil(T.Conversion("110000", radix: 16))
        XCTAssertEqual(T.Conversion("10", radix: 10)?.character, "", "control characters show no glyph")
    }
}
