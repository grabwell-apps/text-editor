import XCTest
@testable import EditorCore

final class LocalizationTests: XCTestCase {
    override func tearDown() { Localization.select(nil) }

    func testKeys() {
        let n = 3, file = "a.txt"
        XCTAssertEqual(UIText("Replaced \(n) occurrences in \(file).").key, "Replaced %@ occurrences in %@.")
        XCTAssertEqual(UIText("50% off").key, "50%% off")
        XCTAssertEqual(L("Replaced \(n) occurrences in \(file)."), "Replaced 3 occurrences in a.txt.")
        XCTAssertEqual(L("50% off"), "50% off")
        XCTAssertEqual(L(UIText(verbatim: "100%")), "100%")
    }

    func testLanguageCodes() {
        XCTAssertEqual(Localization.lprojName(for: "fr"), "fr")
        XCTAssertEqual(Localization.lprojName(for: "zh-CN"), "zh-Hans")
        XCTAssertEqual(Localization.lprojName(for: "zh_TW"), "zh-Hant")
        XCTAssertEqual(Localization.lprojName(for: "pt_br"), "pt-BR")
        XCTAssertEqual(LaunchOptions.parse(["-Lzh-CN"]).uiLanguage, "zh-CN")
    }

    func testSelectingATranslation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("nw-l10n-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let de = root.appendingPathComponent("de.lproj")
        try FileManager.default.createDirectory(at: de, withIntermediateDirectories: true)
        try "\"Replaced %@ occurrences in %@.\" = \"%2$@: %1$@ Treffer ersetzt.\";\n\"Save All\" = \"Alle sichern\";"
            .write(to: de.appendingPathComponent("Localizable.strings"), atomically: true, encoding: .utf8)
        XCTAssertFalse(Localization.select("fr", in: [root]))
        XCTAssertTrue(Localization.select("de", in: [root]))
        XCTAssertEqual(Localization.available(in: [root]), ["de", "en"])
        let n = 3, file = "a.txt"
        XCTAssertEqual(L("Save All"), "Alle sichern")
        XCTAssertEqual(L("Replaced \(n) occurrences in \(file)."), "a.txt: 3 Treffer ersetzt.", "translators can reorder values")
        XCTAssertEqual(L("Not translated"), "Not translated")
        Localization.select(nil)
        XCTAssertEqual(L("Save All"), "Save All")
    }
}
