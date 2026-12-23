import XCTest
@testable import EditorCore

final class PreferencesTests: XCTestCase {
    private func settings() -> EditorSettings {
        let suite = "texteditor.tests.prefs.\(UUID().uuidString)"
        return EditorSettings(defaults: UserDefaults(suiteName: suite)!)
    }

    private func match(_ text: String, caret marker: Character = "|", html: Bool = true, attributes: Bool = true, zones: Bool = true) -> [String] {
        let caret = text.utf8.distance(from: text.utf8.startIndex, to: text.firstIndex(of: marker)!.samePosition(in: text.utf8)!)
        let clean = text.replacingOccurrences(of: String(marker), with: "")
        let bytes = Array(clean.utf8)
        let r = bytes.withUnsafeBytes { TagMatcher.match($0, caret: caret, html: html, attributes: attributes, zones: zones) }
        guard let r else { return [] }
        return (r.tags + r.attributes.map { $0 }).map { String(decoding: bytes[$0], as: UTF8.self) }
    }

    func testTagMatchInsideOpeningTag() {
        XCTAssertEqual(match("<d|iv class=\"a\"><p>x</p></div>"), ["<div", ">", "</div", ">", "class=\"a\""])
    }

    func testTagMatchInsideClosingTagSkipsNestedSameName() {
        XCTAssertEqual(match("<div><div></div></di|v>", attributes: false), ["<div", ">", "</div", ">"])
    }

    func testTagMatchFromTextFindsEnclosingTag() {
        XCTAssertEqual(match("<ul><li>one</li><li>t|wo</li></ul>"), ["<li", ">", "</li", ">"])
        XCTAssertEqual(match("<ul><li>one</li>|<li>two</li></ul>"), ["<ul", ">", "</ul", ">"])
    }

    func testVoidElementsAndSelfClosingDontNest() {
        XCTAssertEqual(match("<p>a<br>b<img src=x/>|c</p>", attributes: false), ["<p", ">", "</p", ">"])
        // In XML, case matters: <B> isn't closed by </b>, so it is the enclosing tag (alone, with no partner).
        XCTAssertEqual(match("<a><B></b>|</a>", html: false), ["<B", ">"])
        XCTAssertEqual(match("<a><b></b>|</a>", html: false), ["<a", ">", "</a", ">"])
    }

    func testCommentZoneAndAttributeQuotesWithBrackets() {
        XCTAssertEqual(match("<p><!-- a <b> |c --></p>"), ["<!--", "-->"])
        XCTAssertEqual(match("<p><!-- a <b> |c --></p>", zones: false), ["<p", ">", "</p", ">"])
        XCTAssertEqual(match("<a title=\"x>y\" h|ref='q'>t</a>"), ["<a", ">", "</a", ">", "title=\"x>y\"", "href='q'"])
    }

    func testScriptContentIsNotMarkup() {
        XCTAssertEqual(match("<script>if (a<b) { x = \"</p>\" }</script><p>|z</p>", attributes: false), ["<p", ">", "</p", ">"])
    }

    func testLinks() {
        let text = "see https://example.com/a_(b), mailto:x@y.z and xhttp://no. Also svn://host/r."
        let b = Array(text.utf8)
        let found = b.withUnsafeBytes { LinkScanner.links(in: $0, range: 0..<b.count, schemes: LinkScanner.schemes(custom: "svn:// git://")) }
        XCTAssertEqual(found.map { String(decoding: b[$0], as: UTF8.self) }, ["https://example.com/a_(b)", "mailto:x@y.z", "svn://host/r"])
    }

    func testSaveBackupNames() {
        let s = settings()
        let file = URL(fileURLWithPath: "/tmp/dir/notes.txt")
        XCTAssertNil(s.saveBackupURL(for: file))
        s.backupOnSave = 1
        XCTAssertEqual(s.saveBackupURL(for: file)?.path, "/tmp/dir/notes.txt.bak")
        s.backupOnSave = 2
        let date = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 12, day: 17, hour: 9, minute: 5, second: 3).date!
        XCTAssertEqual(s.saveBackupURL(for: file, now: date)?.path, "/tmp/dir/nppBackup/notes.txt.2026-12-17_090503.bak")
        s.useCustomBackupDirectory = true
        s.customBackupDirectory = "/tmp/bk"
        XCTAssertEqual(s.saveBackupURL(for: file, now: date)?.path, "/tmp/bk/notes.txt.2026-12-17_090503.bak")
    }

    func testRecentTitlesAndPrintVariables() {
        let s = settings()
        let path = "/Users/someone/projects/notes/today.txt"
        XCTAssertEqual(s.recentTitle(path), path)
        s.recentDisplay = 0
        XCTAssertEqual(s.recentTitle(path), "today.txt")
        s.recentDisplay = 2; s.recentMaxLength = 12
        XCTAssertEqual(s.recentTitle(path), "…s/today.txt")   // 12 characters in all
        XCTAssertEqual(PrintVariables.expand("$(FILE_NAME) – page $(CURRENT_PRINTING_PAGE) in $(CURRENT_DIRECTORY)", path: path, name: "today.txt", page: 3),
                       "today.txt – page 3 in /Users/someone/projects/notes")
    }

    func testRangesAreClamped() {
        let s = settings()
        s.distractionFreeLevel = 20
        XCTAssertEqual(s.distractionFreeLevel, 9)
        s.printMargins = [5, -3, 500, 10]
        XCTAssertEqual(s.printMargins, [5, 0, 100, 10])
        XCTAssertEqual(s.printColorMode, 3)
        XCTAssertTrue(s.reduceTabBar)
    }
}
