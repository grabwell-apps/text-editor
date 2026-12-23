import XCTest
@testable import EditorCore

final class ContextMenuFileTests: XCTestCase {
    func testParseWriteAndGroups() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8" ?>
        <NotepadPlus>
            <ScintillaContextMenu>
                <Item MenuEntryName="Edit" MenuItemName="Cut" />
                <Item id="0" />
                <Item FolderName="Style" TranslateID="x" MenuEntryName="Search" MenuItemName="Using 1st style" />
                <Item FolderName="Style" id="43023" ItemNameAs="2nd &amp; more" />
                <Item PluginEntryName="MIME Tools" PluginCommandItemName="Base64 Encode" />
                <Item FolderName="Style" Command="styleOneToken:#1" />
            </ScintillaContextMenu>
        </NotepadPlus>
        """
        let f = try XCTUnwrap(ContextMenuFile.parse(Data(xml.utf8)))
        XCTAssertEqual(f.kind, .editor)
        XCTAssertEqual(f.entries.count, 6)
        XCTAssertTrue(f.entries[1].isSeparator)
        XCTAssertEqual(f.entries[3].nameAs, "2nd & more")
        XCTAssertEqual(f.entries[4].plugin, "MIME Tools")
        // Only consecutive items with the same folder form one submenu.
        XCTAssertEqual(f.groups.map(\.folder), [nil, nil, "Style", nil, "Style"])
        XCTAssertEqual(f.groups[2].entries.count, 2)
        // Written back, it reads the same.
        XCTAssertEqual(ContextMenuFile.parse(Data(f.xml().utf8)), f)
        XCTAssertEqual(ContextMenuFile.parse(Data("<NotepadPlus><TabContextMenu><Item id=\"41003\"/></TabContextMenu></NotepadPlus>".utf8))?.kind, .tab)
        XCTAssertNil(ContextMenuFile.parse(Data("<NotepadPlus><Other/></NotepadPlus>".utf8)))
        XCTAssertTrue(ContextMenuFile.sameName("Select &all...", "Select All…"))
    }
}
