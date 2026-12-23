import XCTest
@testable import EditorCore

final class EncodingTests: XCTestCase {
    func testBOMs() {
        XCTAssertEqual(TextEncoding.detect(Data([0xEF, 0xBB, 0xBF, 0x41])), .utf8BOM)
        XCTAssertEqual(TextEncoding.detect(Data([0xFF, 0xFE, 0x41, 0])), .utf16LE)
        XCTAssertEqual(TextEncoding.detect(Data([0xFE, 0xFF, 0, 0x41])), .utf16BE)
    }
    func testASCIIOpensAsUTF8UnlessTurnedOff() {
        XCTAssertEqual(TextEncoding.detect(Data("hello".utf8)), .utf8)
        var o = TextEncoding.DetectOptions(); o.asciiAsUTF8 = false
        XCTAssertEqual(TextEncoding.detect(Data("hello".utf8), options: o), .ansi)
    }
    func testValidUTF8() { XCTAssertEqual(TextEncoding.detect(Data("naïve café".utf8)), .utf8) }
    func testInvalidUTF8FallsBackToAnsiWhenNotGuessing() {
        var o = TextEncoding.DetectOptions(); o.guessLegacy = false
        XCTAssertEqual(TextEncoding.detect(Data([0x63, 0x61, 0x66, 0xE9]), options: o), .ansi)
        XCTAssertEqual(TextEncoding.ansi.decode(Data([0x63, 0x61, 0x66, 0xE9])), "café")
    }
    func testXMLDeclaration() {
        let d = Data("<?xml version=\"1.0\" encoding=\"windows-1251\"?><a>\u{E0}</a>".utf8)
        XCTAssertEqual(TextEncoding.detect(d), .charset("windows-1251"))
        let h = Data("<html><head><meta charset=\"koi8-r\"></head>".utf8)
        XCTAssertEqual(TextEncoding.detect(h), .charset("koi8-r"))
    }
    func testRoundTrips() {
        let text = "Grüße – ok"
        for e in [TextEncoding.utf8, .utf8BOM, .utf16LE, .utf16BE] {
            let data = e.encode(text)!
            XCTAssertEqual(TextEncoding.detect(data), e == .utf8 ? .utf8 : e)
            XCTAssertEqual(e.decode(data), text)
        }
        XCTAssertNil(TextEncoding.charset("iso-8859-1").encode("日本"))
        XCTAssertEqual(TextEncoding.charset("windows-1251").decode(TextEncoding.charset("windows-1251").encode("Привет")!), "Привет")
    }
    func testEveryCharacterSetIsKnownToTheSystem() {
        for cs in CharacterSets.all { XCTAssertTrue(TextEncoding.isSupported(iana: cs.iana), cs.iana) }
        let e858 = TextEncoding.charset("ibm00858")
        XCTAssertEqual(e858.encode("€ ok"), Data([0xD5, 0x20, 0x6F, 0x6B]))
        XCTAssertEqual(e858.decode(Data([0xD5])), "€")
        XCTAssertEqual(CharacterSets.regions.first, "Arabic")
        XCTAssertEqual(TextEncoding.charset("koi8-r").displayName, "KOI8-R")
    }
}

final class LineEndingTests: XCTestCase {
    func testDetect() {
        XCTAssertEqual(LineEnding.detect(Data("a\r\nb".utf8)), .crlf)
        XCTAssertEqual(LineEnding.detect(Data("a\nb".utf8)), .lf)
        XCTAssertEqual(LineEnding.detect(Data("a\rb".utf8)), .cr)
        XCTAssertNil(LineEnding.detect(Data("ab".utf8)))
        XCTAssertEqual(LineEnding.detect("a\r\nb"), .crlf)
        XCTAssertEqual(LineEnding.detect("a\rb"), .cr)
        XCTAssertEqual(LineEnding.detect("a\nb\r\n"), .lf)
    }
}

final class LanguageTests: XCTestCase {
    let cat = LanguageCatalog.load()
    func testLoads() { XCTAssertGreaterThan(cat.languages.count, 90); XCTAssertEqual(cat.menuLanguages.first?.id, "normal") }
    func testByExtensionAndName() {
        XCTAssertEqual(cat.detect(fileName: "main.cpp", firstLine: "").id, "cpp")
        XCTAssertEqual(cat.detect(fileName: "x.PY", firstLine: "").id, "python")
        XCTAssertEqual(cat.detect(fileName: "Makefile", firstLine: "").id, "makefile")
        XCTAssertEqual(cat.detect(fileName: ".bashrc", firstLine: "").id, "shell")
        XCTAssertEqual(cat.detect(fileName: "notes", firstLine: "").id, "normal")
    }
    func testFirstLine() {
        XCTAssertEqual(cat.detect(fileName: "run", firstLine: "#!/usr/bin/env python3").id, "python")
        XCTAssertEqual(cat.detect(fileName: "run", firstLine: "#!/bin/sh").id, "shell")
        XCTAssertEqual(cat.detect(fileName: "doc", firstLine: "<?xml version=\"1.0\"?>").id, "xml")
        XCTAssertEqual(cat.detect(fileName: "page", firstLine: "<!DOCTYPE html>").id, "html")
    }
    func testHiddenLanguagesStayOutOfMenu() { XCTAssertFalse(cat.menuLanguages.contains { $0.hidden }) }
    func testPHPHasStyles() { XCTAssertFalse(cat.language(id: "php")!.styles.isEmpty) }
}

final class RecentAndNamesTests: XCTestCase {
    func testRecent() {
        var r = RecentFiles(limit: 3)
        for p in ["a", "b", "c", "d"] { r.add(p) }
        XCTAssertEqual(r.paths, ["d", "c", "b"])
        r.add("b"); XCTAssertEqual(r.paths, ["b", "d", "c"])
        r.limit = 99; XCTAssertEqual(r.limit, 30)
        XCTAssertEqual(r.popMostRecent(), "b")
        r.dropMissing { $0 == "c" }; XCTAssertEqual(r.paths, ["c"])
    }
    func testUntitled() {
        XCTAssertEqual(UntitledNames.next(existing: []), "new 1")
        XCTAssertEqual(UntitledNames.next(existing: ["new 1", "new 3", "x.txt"]), "new 2")
    }
}

final class SessionTests: XCTestCase {
    func testRoundTripAndBackups() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nw-test-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let b = SnapshotBackup.newURL(for: "new 1", in: dir)
        try SnapshotBackup.write("unsaved", to: b)
        let s = Session(entries: [Session.Entry(path: nil, untitledName: "new 1", backupPath: b.path, encoding: .charset("koi8-r"),
                                                lineEnding: .crlf, languageID: "cpp", caret: 3)], activeIndex: 0)
        try s.write(to: dir.appendingPathComponent("session.json"))
        let back = Session.read(from: dir.appendingPathComponent("session.json"))
        XCTAssertEqual(back, s)
        XCTAssertEqual(SnapshotBackup.read(b), "unsaved")
        XCTAssertNotEqual(SnapshotBackup.newURL(for: "new 1", in: dir), b)
        SnapshotBackup.prune(keeping: [b.path.replacingOccurrences(of: "/private/var/", with: "/var/")], in: dir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path), "kept despite the /var → /private/var symlink")
        SnapshotBackup.prune(keeping: [], in: dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: b.path))
    }
}
