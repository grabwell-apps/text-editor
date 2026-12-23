import XCTest
@testable import EditorCore

final class DiagnosticsTests: XCTestCase {
    func testConfigCheckNamesTheLine() {
        XCTAssertNil(ConfigCheck.problem(in: Data("<a><b/></a>".utf8), json: false))
        let xml = ConfigCheck.problem(in: Data("<a>\n<b>\n</c>\n</a>".utf8), json: false)
        XCTAssertTrue(xml?.hasPrefix("line 3") == true, xml ?? "nil")
        XCTAssertNil(ConfigCheck.problem(in: Data("{\"a\": 1}".utf8), json: true))
        let json = ConfigCheck.problem(in: Data("{\n\"a\": 1,\n\"b\" 2\n}".utf8), json: true)
        XCTAssertTrue(json?.hasPrefix("line 3") == true, json ?? "nil")
    }

    func testLogRotatesAndKeepsDetailsOptional() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nw-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir); DiagnosticLog.folderOverride = nil; DiagnosticLog.limit = 1 << 20; DiagnosticLog.detailed = false }
        DiagnosticLog.folderOverride = dir
        DiagnosticLog.limit = 200
        DiagnosticLog.detailed = false
        DiagnosticLog.detail("t", "hidden")
        DiagnosticLog.error("t", String(repeating: "x", count: 250))
        DiagnosticLog.error("t", "after rotation")
        DiagnosticLog.flush()
        let current = try String(contentsOf: DiagnosticLog.file, encoding: .utf8)
        let old = try String(contentsOf: dir.appendingPathComponent("editor.1.log"), encoding: .utf8)
        XCTAssertTrue(current.contains("after rotation") && !current.contains("xxxx"))
        XCTAssertTrue(old.contains("ERROR [t] xxxx") && !old.contains("hidden"))
    }

    func testResetAllKeepsTheUsersWork() {
        let name = "nw.test.reset.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        let s = EditorSettings(defaults: d)
        s.diagnosticLogging = true
        d.set(["/a.txt"], forKey: "recentFiles")
        d.set(["m"], forKey: "macros")
        s.resetAll()
        XCTAssertFalse(s.diagnosticLogging)
        XCTAssertEqual(d.stringArray(forKey: "recentFiles"), ["/a.txt"])
        XCTAssertEqual(d.stringArray(forKey: "macros"), ["m"])
    }

    func testBrokenLanguageFileIsNeverOverwritten() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nw-udl-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let broken = "<NotepadPlus><UserLang name=\"A\">\n</NotepadPlus>"
        try broken.write(to: dir.appendingPathComponent("userDefineLang.xml"), atomically: true, encoding: .utf8)
        let store = UserLanguageStore(folder: dir)
        XCTAssertEqual(store.failed.map(\.lastPathComponent), ["userDefineLang.xml"])
        store.put(UserLanguage(name: "New/One"))
        try store.save()
        XCTAssertEqual(try String(contentsOf: store.mainFile, encoding: .utf8), broken)
        XCTAssertNotNil(UserLanguageStore(folder: dir).language(named: "New/One"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.separateFolder.appendingPathComponent("New_One.xml").path))
    }

    func testModelFilesAndDefaults() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("nw-model-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let bundle = root.appendingPathComponent("bundle"), admin = root.appendingPathComponent("admin"), user = root.appendingPathComponent("user")
        for f in [bundle, admin, user] { try fm.createDirectory(at: f, withIntermediateDirectories: true) }
        try "bundle".write(to: bundle.appendingPathComponent("keyBindings.json"), atomically: true, encoding: .utf8)
        try "admin".write(to: admin.appendingPathComponent("keyBindings.json"), atomically: true, encoding: .utf8)
        try "mine".write(to: user.appendingPathComponent("contextMenu.xml"), atomically: true, encoding: .utf8)
        try "model".write(to: admin.appendingPathComponent("contextMenu.xml"), atomically: true, encoding: .utf8)
        (["tabSize": 2] as NSDictionary).write(to: bundle.appendingPathComponent(ModelSettings.plistName), atomically: true)
        (["tabSize": 8] as NSDictionary).write(to: admin.appendingPathComponent(ModelSettings.plistName), atomically: true)
        XCTAssertEqual(ModelSettings.copyMissingFiles(into: user, from: [bundle, admin]), ["keyBindings.json"])
        XCTAssertEqual(try String(contentsOf: user.appendingPathComponent("keyBindings.json"), encoding: .utf8), "admin")
        XCTAssertEqual(try String(contentsOf: user.appendingPathComponent("contextMenu.xml"), encoding: .utf8), "mine")
        let name = "nw.test.model.\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        defer { d.removePersistentDomain(forName: name) }
        ModelSettings.registerDefaults(in: d, from: [bundle, admin])
        XCTAssertEqual(d.integer(forKey: "tabSize"), 8)
    }
}
