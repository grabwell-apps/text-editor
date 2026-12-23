import XCTest
@testable import EditorCore

final class ExtensionsTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("nw-ext-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func folder(_ name: String, manifest: String?, script: String? = "// ok") throws -> URL {
        let f = root.appendingPathComponent("src/\(name)")
        try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        if let manifest { try manifest.write(to: f.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8) }
        if let script { try script.write(to: f.appendingPathComponent("main.js"), atomically: true, encoding: .utf8) }
        return f
    }

    func testManifestDefaultsAndProblems() throws {
        let ok = ExtensionPackage.read(try folder("plain", manifest: "{\"name\": \"Plain\"}"))
        XCTAssertNil(ok.problem)
        XCTAssertEqual(ok.manifest.id, "plain")
        XCTAssertEqual(ok.manifest.version, "1.0")
        XCTAssertEqual(ok.manifest.main, "main.js")
        XCTAssertEqual(ExtensionPackage.read(try folder("none", manifest: nil)).problem, "manifest.json is missing")
        XCTAssertEqual(ExtensionPackage.read(try folder("noscript", manifest: "{\"name\": \"N\"}", script: nil)).problem, "main.js is missing")
        let broken = ExtensionPackage.read(try folder("broken", manifest: "{\n\"name\": \"B\"\n\"version\": \"2\"\n}"))
        XCTAssertTrue(broken.problem?.hasPrefix("manifest.json: line") == true, broken.problem ?? "nil")
        let future = ExtensionPackage.read(try folder("future", manifest: "{\"name\": \"F\", \"minAppVersion\": \"2.0\"}"))
        XCTAssertTrue(future.needsNewerApp(than: "1.9.3"))
        XCTAssertFalse(future.needsNewerApp(than: "2.0"))
    }

    func testInstallFolderScriptAndZipReplacingSameID() throws {
        let store = ExtensionStore(folder: root.appendingPathComponent("installed"))
        let a = try store.install(from: try folder("a", manifest: "{\"id\": \"tools\", \"name\": \"Tools\", \"version\": \"1.0\"}"))
        XCTAssertEqual(a.folder.lastPathComponent, "tools")
        // The same id again (a newer copy) replaces it.
        _ = try store.install(from: try folder("a2", manifest: "{\"id\": \"tools\", \"name\": \"Tools\", \"version\": \"1.1\"}"))
        XCTAssertEqual(store.packages().map(\.manifest.version), ["1.1"])

        let js = root.appendingPathComponent("Quick Fix.js")
        try "app.addCommand('x', () => {});".write(to: js, atomically: true, encoding: .utf8)
        let single = try store.install(from: js)
        XCTAssertEqual(single.id, "Quick-Fix")
        XCTAssertEqual(single.manifest.name, "Quick Fix")
        XCTAssertEqual(try String(contentsOf: single.script, encoding: .utf8), "app.addCommand('x', () => {});")

        let zipSource = try folder("zipped", manifest: "{\"id\": \"zipped\", \"name\": \"Zipped\"}")
        let zip = root.appendingPathComponent("zipped.zip")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", "--keepParent", zipSource.path, zip.path]
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(try store.install(from: zip).id, "zipped")
        XCTAssertEqual(store.packages().map(\.id), ["Quick-Fix", "tools", "zipped"])

        XCTAssertThrowsError(try store.install(from: try folder("bad", manifest: nil)))
        try store.remove(store.packages()[0])
        XCTAssertEqual(store.packages().count, 2)
    }

    func testSignatureChangesWithFiles() throws {
        let store = ExtensionStore(folder: root.appendingPathComponent("installed"))
        let p = try store.install(from: try folder("s", manifest: "{\"name\": \"S\"}"))
        let before = store.signature()
        try "// changed, longer".write(to: p.script, atomically: true, encoding: .utf8)
        XCTAssertNotEqual(store.signature(), before)
    }

    func testShortcutText() {
        XCTAssertEqual(KeyBinding.parse("cmd+shift+J"), KeyBinding(key: "j", modifiers: KeyMods.command | KeyMods.shift))
        XCTAssertEqual(KeyBinding.parse("ctrl+alt+f5"), KeyBinding(key: SpecialKey.f(5), modifiers: KeyMods.control | KeyMods.option))
        XCTAssertEqual(KeyBinding.parse("⌘⌥U"), KeyBinding(key: "u", modifiers: KeyMods.command | KeyMods.option))
        XCTAssertEqual(KeyBinding.parse("alt+up"), KeyBinding(key: SpecialKey.up, modifiers: KeyMods.option))
        XCTAssertEqual(KeyBinding.parse("F6"), KeyBinding(key: SpecialKey.f(6), modifiers: 0))
        XCTAssertNil(KeyBinding.parse("j"))
        XCTAssertNil(KeyBinding.parse("hyper+j"))
        XCTAssertNil(KeyBinding.parse("cmd+banana"))
    }
}
