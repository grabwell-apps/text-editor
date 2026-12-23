// swift-tools-version:5.10
import PackageDescription

// Target names are neutral on purpose: the product name lives only in branding.env.
let package = Package(
    name: "GrabwellTextEditor",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MacApp", targets: ["MacApp"]),
    ],
    targets: [
        // Scintilla 5.7.0 (upstream, permissive licence): the editing component and its Cocoa view.
        .target(
            name: "ScintillaKit",
            path: "Vendor/scintilla",
            exclude: ["License.txt", "version.txt", "cocoa/res", "src/SciTE.properties"],
            sources: ["src", "cocoa/PlatCocoa.mm", "cocoa/ScintillaCocoa.mm", "cocoa/ScintillaView.mm", "cocoa/InfoBar.mm"],
            publicHeadersPath: "public",
            cSettings: [.headerSearchPath("include"), .headerSearchPath("src"), .headerSearchPath("cocoa")],
            cxxSettings: [.headerSearchPath("include"), .headerSearchPath("src"), .headerSearchPath("cocoa")],
            linkerSettings: [.linkedFramework("Cocoa"), .linkedFramework("QuartzCore")]
        ),
        // Lexilla 5.6.0 (upstream, same licence): syntax highlighters, created by name (CreateLexer).
        .target(
            name: "Lexilla",
            path: "Vendor/lexilla",
            exclude: ["License.txt", "version.txt"],
            sources: ["src/Lexilla.cxx", "lexlib", "lexers"],
            publicHeadersPath: "public",
            cxxSettings: [.headerSearchPath("include"), .headerSearchPath("lexlib"), .headerSearchPath("../scintilla/include")]
        ),
        // Our adapter over Boost.Regex 1.90 (standalone headers, Boost licence): Perl-style search over UTF-8 bytes.
        .target(
            name: "RegexKit",
            path: "Sources/RegexKit",
            publicHeadersPath: "include",
            cxxSettings: [.headerSearchPath("../../Vendor/boost-regex/include"), .define("BOOST_REGEX_STANDALONE")]
        ),
        // Our own lexer for user-defined languages (C++, Scintilla's ILexer5 interface).
        .target(
            name: "UDLLexer",
            path: "Sources/UDLLexer",
            publicHeadersPath: "include",
            cxxSettings: [.headerSearchPath("../../Vendor/scintilla/include")]
        ),
        // Editor logic with no UI: encodings, line endings, languages, sessions, recent files, settings, search.
        .target(name: "EditorCore", dependencies: ["RegexKit"]),
        .testTarget(name: "EditorCoreTests", dependencies: ["EditorCore"]),
        // The Mac app.
        .executableTarget(name: "MacApp", dependencies: ["ScintillaKit", "Lexilla", "UDLLexer", "EditorCore"]),
    ],
    cxxLanguageStandard: .cxx20
)
