import AppKit
import ScintillaKit
import EditorCore

extension SelfTest {
    /// M6 part 5: Tools › MIME Tools and Tools › Converter.
    static func mimeTests(dir: URL) {
        let s = AppState.shared.settings
        let c = MainWindowController()
        MenuBuilder.controller = c
        c.window!.setFrame(NSRect(x: -10000, y: -10000, width: 1200, height: 760), display: false)
        c.newDocument()
        let e = c.editor
        func run(_ tag: Int, on text: String) -> String {
            e.send(SCI_SETTEXT, 0, string: text); e.send(SCI_SELECTALL)
            let it = NSMenuItem(); it.tag = tag
            c.mimeTool(it)
            return e.text
        }
        check(run(1, on: "hello") == "aGVsbG8=" && run(0, on: "hello") == "aGVsbG8", "Base64 Encode, with and without padding")
        check(run(4, on: "aGVsbG8") == "hello" && e.selectionRange == 0..<5, "Base64 Decode replaces the selection and keeps it selected")
        check(run(5, on: "aGVsbG8") == "aGVsbG8" && c.lastCodecFailure == .base64, "Base64 Decode strict refuses missing padding; the text is left alone")
        check(run(7, on: "naïve = 1") == "na=C3=AFve =3D 1" && run(8, on: "na=C3=AFve =3D 1") == "naïve = 1", "Quoted-printable Encode / Decode")
        check(run(10, on: "a b\nc&d") == "a%20b\nc%26d" && run(15, on: "a%20b") == "a b", "URL Encode (RFC1738) by line, URL Decode")
        let saml = TextCodecs.urlEncode(Data(TextCodecs.deflate(Array("<Response/>".utf8))).base64EncodedString(), .extended)
        check(run(16, on: saml) == "<Response/>", "SAML Decode")
        // Several selections at once.
        e.send(SCI_SETTEXT, 0, string: "aa bb")
        e.send(SCI_SETSELECTION, 2, 0); e.send(SCI_ADDSELECTION, 5, 3)
        let it = NSMenuItem(); it.tag = 1
        c.mimeTool(it)
        check(e.text == "YWE= YmI=", "every selection is converted")

        // Converter.
        let saved = s.converterHexOptions
        s.converterHexOptions = .init(space: true, uppercase: false, perLine: 2)
        e.send(SCI_SETTEXT, 0, string: "abc"); e.send(SCI_SELECTALL)
        c.asciiToHex(nil)
        check(e.text == "61 62\n63", "ASCII -> HEX follows the converter options")
        c.hexToAscii(nil)
        check(e.text == "abc", "HEX -> ASCII")
        e.send(SCI_SETTEXT, 0, string: "zz"); e.send(SCI_SELECTALL)
        c.hexToAscii(nil)
        check(e.text == "zz" && c.lastCodecFailure == .hex, "bad hex: \"Hex format is not conformed\", text unchanged")
        s.converterHexOptions = saved
        let empty = NSMenuItem(title: "", action: #selector(MainWindowController.asciiToHex(_:)), keyEquivalent: "")
        e.send(SCI_SETSEL, 0, 0)
        check(c.validateMenuItem(empty) == false, "the commands need a selection")

        // Conversion panel.
        let p = ConversionPanel.shared
        p.main = c
        p.set(text: "A", in: 0)
        check(p.fields.map(\.stringValue) == ["A", "65", "41", "1000001", "101"], "Conversion panel fills every field from one")
        p.set(text: "11111111", in: 3)
        check(p.fields[1].stringValue == "255" && p.fields[2].stringValue == "FF", "…from any field")
        e.send(SCI_SETTEXT, 0, string: ""); p.insert(2)
        check(e.text == "FF", "Insert types the field into the document")

        // Menu.
        let tools = MenuBuilder.mainMenu(appName: AppFolders.appName, recentDelegate: RecentMenuDelegate(), windowDelegate: WindowMenuDelegate())
            .items.first { $0.title == "Tools" }?.submenu
        check(tools?.item(withTitle: "MIME Tools")?.submenu?.items.filter { !$0.isSeparatorItem }.count == 17
              && tools?.item(withTitle: "Converter")?.submenu?.item(withTitle: "Conversion Panel") != nil, "Tools › MIME Tools and Converter")
    }
}
