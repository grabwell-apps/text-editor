import XCTest
@testable import EditorCore

final class KeyBindingsTests: XCTestCase {
    let c = KeyMods.command, s = KeyMods.shift, o = KeyMods.option, k = KeyMods.control

    func testDisplay() {
        XCTAssertEqual(KeyBinding(key: "k", modifiers: c | s | o | k).display, "⌃⌥⇧⌘K")
        XCTAssertEqual(KeyBinding(key: SpecialKey.f(5), modifiers: 0).display, "F5")
        XCTAssertEqual(KeyBinding(key: SpecialKey.down, modifiers: c).display, "⌘↓")
        XCTAssertEqual(KeyBinding(key: " ", modifiers: o).display, "⌥Space")
    }

    func testValidity() {
        XCTAssertNil(KeyBinding(key: "a", modifiers: c).problem)
        XCTAssertNil(KeyBinding(key: "a", modifiers: k).problem)
        XCTAssertNotNil(KeyBinding(key: "a", modifiers: o).problem, "⌥ letters type characters")
        XCTAssertNotNil(KeyBinding(key: "a", modifiers: s).problem)
        XCTAssertNil(KeyBinding(key: SpecialKey.f(3), modifiers: 0).problem)
        XCTAssertNotNil(KeyBinding(key: SpecialKey.left, modifiers: s).problem)
        XCTAssertNil(KeyBinding(key: SpecialKey.left, modifiers: o).problem)
    }

    func testConflicts() {
        let list = [KeyConflicts.Entry(group: "Main menu", row: 0, name: "New", key: KeyBinding(key: "n", modifiers: c)),
                    KeyConflicts.Entry(group: "Macros", row: 0, name: "M", key: KeyBinding(key: "N", modifiers: c)),
                    KeyConflicts.Entry(group: "Main menu", row: 1, name: "Open", key: KeyBinding(key: "o", modifiers: c))]
        XCTAssertEqual(KeyConflicts.clashes(KeyBinding(key: "n", modifiers: c), among: list, except: ("Main menu", 0)).map(\.name), ["M"])
        XCTAssertEqual(KeyConflicts.clashes(KeyBinding(key: "n", modifiers: c | s), among: list).count, 0)
    }

    func testScintillaDefinition() {
        XCTAssertEqual(KeyBinding(key: SpecialKey.down, modifiers: c).scintillaDefinition, 300 | (2 << 16))
        XCTAssertEqual(KeyBinding(key: "l", modifiers: k | s).scintillaDefinition, 76 | (17 << 16))
        XCTAssertNil(KeyBinding(key: SpecialKey.f(2), modifiers: 0).scintillaDefinition)
        XCTAssertEqual(EditorKeyCommands.command(message: 2318)?.defaults.count, 2)
    }

    func testBindingFileRoundTrip() throws {
        var f = KeyBindingFile()
        f.menu["newDocumentAction:#0"] = .init(KeyBinding(key: "n", modifiers: c | o))
        f.menu["openDocumentAction:#0"] = .init(nil)
        f.editor["SCI_LINECUT"] = []
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("kb-\(UUID().uuidString).json")
        try f.write(to: url)
        XCTAssertEqual(KeyBindingFile.read(from: url), f)
        try? FileManager.default.removeItem(at: url)
    }

    func testMenuCommandID() {
        XCTAssertEqual(MenuCommandID("setLanguage:#0@python"), MenuCommandID(selector: "setLanguage:", tag: 0, object: "python"))
        XCTAssertEqual(MenuCommandID(selector: "a:", tag: 3).string, "a:#3")
        XCTAssertNil(MenuCommandID("nohash"))
    }

    func testParseShortcutsXML() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8" ?>
        <NotepadPlus>
            <InternalCommands>
                <Shortcut id="41001" Ctrl="yes" Alt="yes" Shift="no" Key="78" />
                <Shortcut id="41002" Ctrl="no" Alt="no" Shift="no" Key="0" />
            </InternalCommands>
            <Macros>
                <Macro name="Trim" Ctrl="no" Alt="yes" Shift="yes" Key="83">
                    <Action type="2" message="0" wParam="42024" lParam="0" sParam="" />
                    <Action type="1" message="2170" wParam="0" lParam="0" sParam="hi" />
                    <Action type="0" message="2300" wParam="0" lParam="0" sParam="" />
                </Macro>
                <Macro name="Search" Ctrl="no" Alt="no" Shift="no" Key="0">
                    <Action type="3" message="1700" wParam="0" lParam="0" sParam="" />
                </Macro>
            </Macros>
            <UserDefinedCommands>
                <Command name="Wiki" Ctrl="no" Alt="no" Shift="no" Key="112">https://w/$(CURRENT_WORD)</Command>
            </UserDefinedCommands>
            <PluginCommands />
            <ScintillaKeys>
                <ScintKey ScintID="2337" menuCmdID="0" Ctrl="yes" Alt="no" Shift="no" Key="76">
                    <NextKey Ctrl="yes" Alt="no" Shift="yes" Key="88" />
                </ScintKey>
            </ScintillaKeys>
        </NotepadPlus>
        """
        guard let p = NppShortcuts.parse(Data(xml.utf8)) else { return XCTFail("parse") }
        XCTAssertEqual(p.internalCommands.map(\.id), [41001, 41002])
        XCTAssertEqual(p.internalCommands[0].key, KeyBinding(key: "n", modifiers: c | o))
        XCTAssertNil(p.internalCommands[1].key)
        XCTAssertEqual(p.macros.map(\.name), ["Trim", "Search"])
        XCTAssertEqual(p.macros[0].key, KeyBinding(key: "s", modifiers: o | s))
        XCTAssertEqual(p.runCommands, [.init(name: "Wiki", key: KeyBinding(key: SpecialKey.f(1), modifiers: 0), command: "https://w/$(CURRENT_WORD)")])
        XCTAssertEqual(p.editorKeys.first?.message, 2337)
        XCTAssertEqual(p.editorKeys.first?.keys, [KeyBinding(key: "l", modifiers: c), KeyBinding(key: "x", modifiers: c | s)])

        let table = [42024: MenuCommandID(selector: "trimTrailingSpace:", tag: 0)]
        XCTAssertEqual(NppShortcuts.steps(of: p.macros[0], table: table),
                       [.command("trimTrailingSpace:", tag: 0), .editor(message: 2170, wParam: 0, lParam: 0, text: "hi"),
                        .editor(message: 2300, wParam: 0, lParam: 0, text: nil)])
        XCTAssertNil(NppShortcuts.steps(of: p.macros[1], table: table), "recorded searches have no counterpart")
        XCTAssertNil(NppShortcuts.steps(of: p.macros[0], table: [:]), "unknown menu command")
        XCTAssertNil(NppShortcuts.parse(Data("<other/>".utf8)))
    }

    func testCommandTableLoads() {
        let t = NppCommandTable.load()
        XCTAssertEqual(t[41001]?.selector, "newDocumentAction:")
    }
}
