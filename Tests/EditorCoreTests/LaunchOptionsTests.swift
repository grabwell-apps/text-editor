import XCTest
@testable import EditorCore

final class LaunchOptionsTests: XCTestCase {
    func testParse() {
        let o = LaunchOptions.parse(["-n12", "-c3", "-lpython", "-udl=\"My UDL\"", "-ro", "-nosession", "a.txt", "-titleAdd=Work",
                                     "-qSpeed3", "-qt=hello world", "-x40", "-y-5", "-zzz", "-psn_0_123", "-NSDocumentRevisionsDebugMode", "YES", "b.txt"],
                                    fileExists: { _ in false })
        XCTAssertEqual(o.line, 12); XCTAssertEqual(o.column, 3)
        XCTAssertEqual(o.language, "python"); XCTAssertEqual(o.udl, "My UDL")
        XCTAssertTrue(o.readOnly && o.noSession)
        XCTAssertEqual(o.files, ["a.txt", "b.txt"])
        XCTAssertEqual(o.titleAdd, "Work"); XCTAssertEqual(o.ghostSpeed, 3); XCTAssertEqual(o.ghost, .text("hello world"))
        XCTAssertEqual(o.x, 40); XCTAssertEqual(o.y, -5)
        XCTAssertEqual(o.unknown, ["-zzz"])
        XCTAssertTrue(LaunchOptions.parse(["-fullReadOnlySavingForbidden"]).savingForbidden)
        XCTAssertFalse(LaunchOptions.parse(["-NOSESSION"]).noSession, "options are case-sensitive")
        XCTAssertTrue(LaunchOptions.parse([]).isEmpty)
    }

    func testWholeLineAsOneFile() {
        var o = LaunchOptions.parse(["/tmp/my", "notes.txt"], fileExists: { $0 == "/tmp/my notes.txt" })
        XCTAssertEqual(o.files, ["/tmp/my notes.txt"])
        o = LaunchOptions.parse(["/tmp/a", "/tmp/b"], fileExists: { _ in true })
        XCTAssertEqual(o.files, ["/tmp/a", "/tmp/b"])
    }

    func testAbsoluteAndWildcards() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        for f in ["a.txt", "b.md", "sub/c.txt"] { try Data().write(to: dir.appendingPathComponent(f)) }
        var o = LaunchOptions.parse(["*.txt"]); o.cwd = dir.path
        XCTAssertEqual(o.expandedFiles().map { ($0 as NSString).lastPathComponent }, ["a.txt"])
        o.recursive = true
        XCTAssertEqual(o.expandedFiles().map { ($0 as NSString).lastPathComponent }, ["a.txt", "c.txt"])
        XCTAssertEqual(o.absolute("x/../b.md"), dir.appendingPathComponent("b.md").standardizedFileURL.path)
        let abs = LaunchOptions.absolutized(["-n3", "b.md", "-qf=a.txt"], cwd: dir.path)
        XCTAssertEqual(abs.first, "-n3")
        XCTAssertTrue(abs.contains("-qf=" + dir.appendingPathComponent("a.txt").standardizedFileURL.path))
        XCTAssertEqual(abs.last, dir.appendingPathComponent("b.md").standardizedFileURL.path)
        try? FileManager.default.removeItem(at: dir)
    }

    func testGhostAndEggs() {
        XCTAssertLessThan(LaunchOptions.ghostDelay(speed: 3), LaunchOptions.ghostDelay(speed: 1))
        XCTAssertNotNil(EasterEggs.quote("random"))
        XCTAssertNotNil(EasterEggs.quote("Grabwell"))
        XCTAssertNil(EasterEggs.quote("nobody"))
        XCTAssertTrue(LaunchOptions.usage(command: "gtext").contains("-openFoldersAsWorkspace"))
    }
}
