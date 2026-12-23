import XCTest
@testable import EditorCore

final class NppSessionTests: XCTestCase {
    let xml = #"""
    <?xml version="1.0" encoding="UTF-8" ?>
    <NotepadPlus>
        <Session activeView="1">
            <mainView activeIndex="1">
                <File firstVisibleLine="3" xOffset="0" scrollWidth="1" startPos="10" endPos="12" selMode="0" offset="0" wrapCount="1" lang="C++" encoding="-1" userReadOnly="no" filename="Z:\Users\me\a.cpp" backupFilePath="" tabColourId="2" tabPinned="yes" RTL="no">
                    <Mark line="4" />
                    <Mark line="9" />
                    <Fold line="1" />
                </File>
                <File firstVisibleLine="0" startPos="0" endPos="0" lang="Normal Text" encoding="1251" userReadOnly="yes" filename="C:\work\b.txt" backupFilePath="" />
                <File lang="Python" encoding="-1" filename="new 3" backupFilePath="Z:\tmp\bk\new 3@2026" untitleTabRenamed="no" />
                <File lang="Python" encoding="-1" filename="new 4" backupFilePath="" />
            </mainView>
            <subView activeIndex="0">
                <File lang="Unknown Thing" encoding="-1" filename="Z:\Users\me\c.py" RTL="yes" />
            </subView>
            <FileBrowser latestSelectedItem="">
                <root foldername="Z:\Users\me\proj" />
                <root foldername="D:\gone" />
            </FileBrowser>
        </Session>
    </NotepadPlus>
    """#

    func testParse() throws {
        let existing: Set<String> = ["/Users/me/a.cpp", "/Users/me/c.py", "/tmp/bk/new 3@2026", "/Users/me/proj"]
        let r = try NppSession.parse(Data(xml.utf8), languageID: { ["c++": "cpp", "python": "python", "normal text": "normal"][$0.lowercased()] },
                                     exists: { existing.contains($0) })
        let m = r.session.entries
        XCTAssertEqual(m.count, 3)   // new 4 has no backup: left out
        XCTAssertEqual(m[0].path, "/Users/me/a.cpp")
        XCTAssertEqual(m[0].languageID, "cpp")
        XCTAssertEqual(m[0].detectEncoding, true)
        XCTAssertEqual([m[0].anchor, m[0].caret, m[0].firstVisibleLine], [10, 12, 3])
        XCTAssertEqual(m[0].pinned, true); XCTAssertEqual(m[0].tabColor, 3)
        XCTAssertEqual(m[0].bookmarks, [4, 9]); XCTAssertEqual(m[0].folds, [1])
        XCTAssertEqual(m[1].path, "C:\\work\\b.txt")         // kept: the app may make a placeholder
        XCTAssertEqual(m[1].encoding, .charset("windows-1251"))
        XCTAssertNil(m[1].detectEncoding)
        XCTAssertTrue(m[1].readOnly)
        XCTAssertNil(m[2].path); XCTAssertEqual(m[2].untitledName, "new 3"); XCTAssertEqual(m[2].backupPath, "/tmp/bk/new 3@2026")
        XCTAssertEqual(r.session.activeIndex, 1)
        XCTAssertEqual(r.session.subEntries?.first?.path, "/Users/me/c.py")
        XCTAssertEqual(r.session.subEntries?.first?.languageID, "")
        XCTAssertEqual(r.session.subEntries?.first?.rightToLeft, true)
        XCTAssertEqual(r.session.activeView, 1)
        XCTAssertEqual(r.folders, ["/Users/me/proj"])
        XCTAssertEqual(r.missing, ["C:\\work\\b.txt", "new 4", "D:\\gone"])
    }

    func testPathsAndEncodings() {
        XCTAssertEqual(NppSession.macPath("Z:\\Users\\me\\a b.txt"), "/Users/me/a b.txt")
        XCTAssertEqual(NppSession.macPath("z:/x"), "/x")
        XCTAssertEqual(NppSession.macPath("\\\\?\\Z:\\long"), "/long")
        XCTAssertEqual(NppSession.macPath("C:\\a"), "C:\\a")
        XCTAssertEqual(NppSession.encoding(codePage: 932), .charset("shift_jis"))
        XCTAssertNil(NppSession.encoding(codePage: -1))
    }

    func testRecognition() {
        XCTAssertTrue(NppSession.looks(like: Data(xml.utf8)))
        XCTAssertFalse(NppSession.looks(like: Data(#"{"entries":[]}"#.utf8)))
        XCTAssertThrowsError(try NppSession.parse(Data("<NotepadPlus><Project/></NotepadPlus>".utf8), languageID: { _ in nil }))
    }
}
