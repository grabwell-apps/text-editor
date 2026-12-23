import XCTest
@testable import EditorCore

final class PanelTests: XCTestCase {
    static let parsers: [String: FunctionParser] = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/FunctionList/parsers.json")
        let list = (try? JSONDecoder().decode([FunctionParser].self, from: Data(contentsOf: url))) ?? []
        return Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }()

    /// "Class: m1, m2" and "f" lines, in position order.
    func outline(_ lang: String, _ src: String, file: StaticString = #filePath, line: UInt = #line) -> [String] {
        guard let p = Self.parsers[lang] else { XCTFail("no parser \(lang)", file: file, line: line); return [] }
        return FunctionList.parse(Data(src.utf8), with: p).map { i in
            i.kind == .class ? "\(i.name): " + i.children.map(\.name).joined(separator: ", ") : i.name
        }
    }

    func testAllParsersCompile() {
        XCTAssertGreaterThan(Self.parsers.count, 40)
        for (id, p) in Self.parsers {
            for e in [p.commentExpr, p.function?.mainExpr, p.classRange?.mainExpr, p.classRange?.function?.mainExpr].compactMap({ $0 })
                + (p.function?.nameExprs ?? []) + (p.classRange?.nameExprs ?? []) + (p.classRange?.function?.nameExprs ?? []) {
                XCTAssertNotNil(ByteRegex(e), "\(id): \(e)")
            }
        }
    }

    func testCFamily() {
        XCTAssertEqual(outline("c", """
            /* int hidden(void) { } */
            static int add(int a, int b) {
                if (a) { return a; }
                return b;
            }
            // void gone() {}
            void *make(size_t n)
            {
                return 0;
            }
            """), ["add", "make"])
        XCTAssertEqual(outline("cpp", """
            class Shape : public Base {
            public:
                Shape(int n) { }
                virtual double area() const { return 0; }
                int sides;
            };
            void Shape::draw(int x) {
                for (;;) { }
            }
            int main(int argc, char **argv) {
                return 0;
            }
            """), ["Shape: Shape, area, draw", "main"])
        XCTAssertEqual(outline("java", """
            public class Hello extends Base {
                private int x;
                public static void main(String[] args) {
                    if (x > 0) { run(); }
                }
                protected <T> List<T> items(int n) throws IOException {
                    return null;
                }
            }
            """), ["Hello: main, items"])
        XCTAssertEqual(outline("csharp", """
            namespace N {
                public sealed class Repo : IRepo {
                    public async Task<int> CountAsync(string q) {
                        while (true) { }
                    }
                }
            }
            """), ["Repo: CountAsync"])
    }

    func testScripts() {
        XCTAssertEqual(outline("javascript", """
            function top(a) { return a }
            export const arrow = (x) => x * 2;
            class Car extends Vehicle {
              constructor(n) { super(n) }
              async drive(speed) {
                if (speed) { }
              }
            }
            """), ["top", "arrow", "Car: constructor, drive"])
        XCTAssertEqual(outline("python", """
            # def commented():
            def first(a, b):
                return a

            class Animal(Base):
                \"\"\"Doc.\"\"\"
                def __init__(self):
                    pass

                async def speak(self):
                    def inner():
                        pass

            def last():
                pass
            """), ["first", "Animal: __init__, speak, inner", "last"])
        XCTAssertEqual(outline("php", """
            <?php
            function helper($x) { }
            final class Store {
                public static function make(): self { }
                private function load($id) { }
            }
            """), ["helper", "Store: make, load"])
        XCTAssertEqual(outline("ruby", """
            module Shop
              def self.open?
              end
            end
            def free
            end
            """), ["Shop: open?", "free"])
        XCTAssertEqual(outline("shell", "build() {\n  make\n}\nfunction clean {\n  rm -rf out\n}\n# x() {\n"), ["build", "clean"])
        XCTAssertEqual(outline("lua", "local function a() end\nfunction M.b(x) end\nc = function() end\n"), ["a", "M.b", "c"])
        XCTAssertEqual(outline("perl", "sub one {\n}\n# sub no {\nsub Two::three { }\n"), ["one", "Two::three"])
        XCTAssertEqual(outline("powershell", "function Get-Thing {\n}\n<# function Hidden {} #>\n"), ["Get-Thing"])
        XCTAssertEqual(outline("batch", ":start\necho hi\n:: note\n:end\n"), ["start", "end"])
    }

    func testSystemsLanguages() {
        XCTAssertEqual(outline("go", """
            func main() {
            }
            func (s *Server) Start(port int) error {
            }
            func (Server) Stop() {}
            """), ["main", "Server: Start, Stop"])
        XCTAssertEqual(outline("rust", """
            pub fn top() {}
            impl Parser {
                pub(crate) fn new() -> Self { Self {} }
                async unsafe fn run(&mut self) { if x { } }
            }
            """), ["top", "Parser: new, run"])
        XCTAssertEqual(outline("swift", """
            func global() {}
            final class View: NSView {
                override init(frame: NSRect) { }
                private func draw(_ r: NSRect) { if x { } }
            }
            extension View {
                static func make() -> View { View() }
            }
            """), ["global", "View: init, draw", "View: make"])
        XCTAssertEqual(outline("pascal", """
            procedure TForm1.Button1Click(Sender: TObject);
            begin
            end;
            function Add(a, b: Integer): Integer;
            begin
            end;
            """), ["TForm1: Button1Click", "Add"])
    }

    func testDataLanguages() {
        XCTAssertEqual(outline("inifile", "; c\n[General]\na=1\n[Paths]\n"), ["General", "Paths"])
        XCTAssertEqual(outline("toml", "[package]\nname = \"x\"\n[[bin]]\n"), ["package", "bin"])
        XCTAssertEqual(outline("sql", "-- create table no\nCREATE OR REPLACE FUNCTION calc() ...\ncreate table users (id int);\n"), ["calc", "users"])
        XCTAssertEqual(outline("makefile", "all: build\n\tcc x\nCC := clang\nbuild clean:\n"), ["all", "build clean"])
        XCTAssertEqual(outline("css", "/* a {} */\nbody { margin: 0 }\n.a > b, .c { }\n"), ["body", ".a > b, .c"])
        XCTAssertEqual(outline("latex", "\\section{Intro}\n% \\section{No}\n\\subsection*{Detail}\n"), ["Intro", "Detail"])
        XCTAssertEqual(outline("r", "f <- function(x) x\ng = function() {}\n"), ["f", "g"])
        XCTAssertEqual(outline("vhdl", "entity counter is\narchitecture rtl of counter is\n"), ["counter", "rtl of counter"])
    }

    func testSortFilterAndCaret() {
        let items = [OutlineItem(name: "beta", kind: .function, position: 0),
                     OutlineItem(name: "Alpha", kind: .class, position: 10, children: [OutlineItem(name: "zed", kind: .function, position: 20),
                                                                                       OutlineItem(name: "add", kind: .function, position: 30)])]
        XCTAssertEqual(FunctionList.sorted(items).map(\.name), ["Alpha", "beta"])
        XCTAssertEqual(FunctionList.sorted(items)[0].children.map(\.name), ["add", "zed"])
        XCTAssertEqual(FunctionList.filtered(items, "e").map(\.name), ["beta", "zed"])
        XCTAssertEqual(FunctionList.item(containing: 25, in: items)?.name, "zed")
        XCTAssertEqual(FunctionList.item(containing: 5, in: items)?.name, "beta")
    }

    func testNotepadPlusPlusXML() {
        // A user's own parser file in Notepad++'s layout (written here for the test).
        let xml = """
            <?xml version="1.0"?>
            <NotepadPlus><functionList>
              <parser displayName="Mini" id="mini" commentExpr="#.*?$">
                <classRange mainExpr="^box\\s+\\w+" openSymbole="\\[" closeSymbole="\\]">
                  <className><nameExpr expr="\\w+$"/></className>
                  <function mainExpr="^\\s*fn\\s+\\w+"><functionName><funcNameExpr expr="\\w+$"/></functionName></function>
                </classRange>
                <function mainExpr="^fn\\s+\\w+"><functionName><nameExpr expr="\\w+$"/></functionName></function>
              </parser>
            </functionList></NotepadPlus>
            """
        guard let p = FunctionList.parseNotepadPlusPlusXML(Data(xml.utf8)) else { return XCTFail("not read") }
        XCTAssertEqual(p.id, "mini")
        XCTAssertEqual(p.classRange?.openSymbol, "\\[")
        let items = FunctionList.parse(Data("fn a\nbox B [\n  fn c\n]\n# fn d\n".utf8), with: p)
        XCTAssertEqual(items.map(\.name), ["a", "B"])
        XCTAssertEqual(items[1].children.map(\.name), ["c"])
    }

    func testWorkspaceRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nw-ws-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("src"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let ws = WorkspaceNode(.workspace, name: "ws")
        let proj = WorkspaceNode(.project, name: "App")
        let folder = WorkspaceNode(.folder, name: "Code")
        folder.add(WorkspaceNode(.file, name: "main.swift", path: dir.appendingPathComponent("src/main.swift").path))
        proj.add(folder)
        proj.add(WorkspaceNode(.file, name: "README", path: dir.appendingPathComponent("README").path))
        ws.add(proj)
        let url = dir.appendingPathComponent("app.workspace")
        try ws.write(to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("src/main.swift") || text.contains("src\\main.swift"), text)
        let back = try XCTUnwrap(WorkspaceNode.read(url))
        XCTAssertEqual(back.children.map(\.name), ["App"])
        XCTAssertEqual(back.children[0].children.map(\.name), ["Code", "README"])
        XCTAssertEqual(back.allFiles.map { URL(fileURLWithPath: $0).standardized.path },
                       [dir.appendingPathComponent("src/main.swift").standardized.path, dir.appendingPathComponent("README").standardized.path])
        // Windows-style relative paths in an existing file.
        try "<NotepadPlus><Project name=\"P\"><File name=\"src\\main.swift\"/></Project></NotepadPlus>".write(to: url, atomically: true, encoding: .utf8)
        let win = try XCTUnwrap(WorkspaceNode.read(url))
        XCTAssertEqual(win.allFiles.map { URL(fileURLWithPath: $0).standardized.path }, [dir.appendingPathComponent("src/main.swift").standardized.path])
        // Moving within a parent.
        let readme = back.children[0].children[1]
        XCTAssertTrue(readme.move(by: -1))
        XCTAssertFalse(readme.move(by: -1))
        XCTAssertEqual(back.children[0].children.map(\.name), ["README", "Code"])
    }

    func testStatsAndCharacters() {
        let s = DocumentStats("héllo wörld\r\nsecond_line 2\n\nend")
        XCTAssertEqual(s.lines, 4)
        XCTAssertEqual(s.words, 5)
        XCTAssertEqual(s.characters, 11 + 13 + 3)
        XCTAssertEqual(s.bytes, "héllo wörld\r\nsecond_line 2\n\nend".utf8.count)
        let rows = CharacterTable.rows(encoding: .windowsCP1252)
        XCTAssertEqual(rows.count, 256)
        XCTAssertEqual(rows[9].character, "TAB")
        XCTAssertEqual(rows[38].htmlName, "&amp;")
        XCTAssertEqual(rows[0x80].character, "€")
        XCTAssertEqual(rows[0x80].htmlName, "&euro;")
        XCTAssertEqual(rows[0x80].htmlDecimal, "&#8364;")
        XCTAssertEqual(rows[0xE9].htmlHex, "&#xE9;")
        XCTAssertEqual(rows[0xA0].character, "NBSP")
    }

    func testOldSessionsStillDecode() throws {
        // A session written before M4: no sub view, no pinned/colour keys.
        let e = Session.Entry(path: "/tmp/a.txt", untitledName: nil, backupPath: nil, encoding: .utf8, lineEnding: .lf, languageID: "text")
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(Session(entries: [e]))) as? [String: Any])
        for k in ["subEntries", "subActiveIndex", "activeView"] { obj[k] = nil }
        let old = try JSONDecoder().decode(Session.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertNil(old.subEntries)
        XCTAssertNil(old.entries.first?.pinned)
        XCTAssertEqual(old.entries.first?.path, "/tmp/a.txt")
        var s = Session(entries: [], activeIndex: 0, subEntries: [], subActiveIndex: 0, activeView: 1)
        s.subEntries = []
        let back = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.activeView, 1)
        XCTAssertEqual(back, s)
    }
}
