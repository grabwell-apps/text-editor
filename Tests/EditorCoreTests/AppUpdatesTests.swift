import XCTest
@testable import EditorCore

final class AppUpdatesTests: XCTestCase {
    func testOwnFeed() throws {
        let u = try UpdateCheck.parse(Data(#"{"version":"0.2.0","url":"https://x.org/N-0.2.0.dmg","page":"https://x.org/r","notes":"new"}"#.utf8))
        XCTAssertEqual(u, AppUpdate(version: "0.2.0", download: URL(string: "https://x.org/N-0.2.0.dmg"), page: URL(string: "https://x.org/r"), notes: "new"))
        // Non-web links are dropped; a missing version is an error.
        XCTAssertNil(try UpdateCheck.parse(Data(#"{"version":"1","url":"file:///etc/passwd"}"#.utf8)).download)
        XCTAssertThrowsError(try UpdateCheck.parse(Data(#"{"url":"https://x.org"}"#.utf8)))
        XCTAssertThrowsError(try UpdateCheck.parse(Data("[1]".utf8)))
    }

    func testGitHubRelease() throws {
        let json = #"{"tag_name":"v1.4.0","html_url":"https://github.com/o/r/releases/tag/v1.4.0","body":"notes","assets":[{"name":"src.zip","browser_download_url":"https://g/src.zip"},{"name":"the app-1.4.0.dmg","browser_download_url":"https://g/n.dmg"}]}"#
        let u = try UpdateCheck.parse(Data(json.utf8))
        XCTAssertEqual(u.version, "v1.4.0"); XCTAssertEqual(u.plainVersion, "1.4.0")
        XCTAssertEqual(u.download, URL(string: "https://g/n.dmg"))
        XCTAssertEqual(u.page?.host, "github.com")
    }

    func testVersionOrder() {
        XCTAssertTrue(UpdateCheck.isNewer("0.10", than: "0.9"))
        XCTAssertTrue(UpdateCheck.isNewer("v1.0", than: "1.0-beta"))
        XCTAssertFalse(UpdateCheck.isNewer("1.0.0", than: "1.0"))
        XCTAssertFalse(UpdateCheck.isNewer("0.0.1", than: "0.0.2"))
        XCTAssertTrue(UpdateCheck.isNewer("1.0-beta.10", than: "1.0-beta.9"))
    }

    func testDue() {
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        XCTAssertTrue(UpdateCheck.isDue(last: nil, days: 15, now: now))
        XCTAssertFalse(UpdateCheck.isDue(last: now.addingTimeInterval(-14 * 86_400), days: 15, now: now))
        XCTAssertTrue(UpdateCheck.isDue(last: now.addingTimeInterval(-15 * 86_400), days: 15, now: now))
        // A last check in the future (clock changed) doesn't block checks forever.
        XCTAssertTrue(UpdateCheck.isDue(last: now.addingTimeInterval(86_400), days: 15, now: now))
    }

    func testWebURL() {
        XCTAssertNil(UpdateCheck.webURL("")); XCTAssertNil(UpdateCheck.webURL("ftp://x.org")); XCTAssertNil(UpdateCheck.webURL("https://"))
        XCTAssertEqual(UpdateCheck.webURL(" https://x.org/a ")?.path, "/a")
    }
}
