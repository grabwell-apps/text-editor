# Grabwell Text Editor

A free text and code editor for the Mac. Tabs and split views, syntax highlighting for 95 languages, powerful
search, macros and a colourful toolbar, and it never loses your unsaved work.

![Grabwell Text Editor with a Python file and the Function List](docs/screenshot-light.png)

**[Download the latest release](https://github.com/grabwell-apps/text-editor/releases/latest)** · macOS 14 or later ·
Apple silicon · free and open source (MIT)

## Features

**Write and edit**
- Tabs, and two views side by side: move a document to the other view, or show the same document in both.
- Column (box) selection and multiple carets, a Column Editor for inserting numbers and text down a column.
- Line tools: sort, remove duplicates or empty lines, join, split, trim, move lines up and down.
- Comment and uncomment, change case, auto-completion of words and keywords with parameter hints.
- Macros: record what you do, play it back once or many times, save it with its own shortcut.
- Change History: a thin green bar marks the lines you changed (colour and width in Settings).

**Languages and looks**
- Syntax highlighting and code folding for 95 languages, from C, Python and JavaScript to SQL, YAML and Markdown.
- Your own languages: define keywords, comments, numbers and operators in a window, no programming needed.
- Eight themes in light and dark, and a Style Configurator to change any colour or font.

**Find anything**
- Find and Replace with regular expressions, incremental search, and Mark to highlight every match.
- Find in Files and Find in Projects, with a results panel you can browse and search again.
- Bookmarks, Go to line, and matching-brace navigation.

**Panels**
- Function List (every class and function in the file), Document Map (the whole file at a glance), Document List,
  Folder as Workspace, Projects, Clipboard History and a Character Panel.

**Never lose work**
- Unsaved text is saved in the background every few seconds. Quit whenever you like: next time every tab comes back,
  untitled ones included.
- Sessions, recent files, reload when a file changes on disk, and Monitoring mode to follow a growing log file.

**At home on the Mac**
- Light and Dark Mode, full-screen and distraction-free modes, a menu bar icon, printing, and export to HTML and RTF.
- Many encodings (UTF-8, UTF-16 and the common code pages) and line endings (Unix, Windows, classic Mac).
- "Open in Grabwell Text Editor" in Finder's Services menu, and a command-line tool for Terminal.
- Extensions written in JavaScript, with four bundled ones: JSON tools, Markdown tables, trim on save and word counts.
- Works with Notepad++ files: themes, user-defined languages, shortcuts, sessions and auto-completion files open as
  they are.

![The dark theme with search results and the Document Map](docs/screenshot-dark.png)

## Install

1. Download `Grabwell-Text-Editor-<version>.dmg` from the
   [latest release](https://github.com/grabwell-apps/text-editor/releases/latest), open it and drag
   **Grabwell Text Editor** to Applications.
2. The app is free and isn't signed with an Apple Developer ID, so macOS refuses to open it the first time. Open it
   once, then choose **System Settings › Privacy & Security › Open Anyway**. Or, in Terminal:
   `xattr -dr com.apple.quarantine "/Applications/Grabwell Text Editor.app"`
3. Optional: to open files from Terminal, link the command-line tool into your PATH:
   `ln -s "/Applications/Grabwell Text Editor.app/Contents/Resources/bin/gtext" /usr/local/bin/`

The app checks for new versions on its own (Grabwell Text Editor › Check for Updates…).

## Getting started

| To… | Do this |
|---|---|
| Open files | Drag them onto the window or the Dock icon, use File › Open (⌘O), or type `gtext file.txt` in Terminal |
| Find and replace | ⌘F to find, ⌥⌘F to replace, ⇧⌘F to search a whole folder |
| Work side by side | Right-click a tab › Move to Other View, or Clone to Other View to see one file twice |
| See a file's outline | View › Function List, or View › Document Map |
| Repeat a task | Macro › Start Recording (⇧⌘R), do it once, stop, then Macro › Playback (⌥⇧⌘P) |
| Change colours and fonts | Settings › Style Configurator…, or pick another theme there |
| Change how it behaves | Grabwell Text Editor › Settings… (⌘,) |
| Add a language | Language › User Defined Language › Define your language… |
| Add extensions | Extensions › Manage Extensions…; Help › Writing Extensions explains how to make one |

`gtext --help` lists every command-line option. Your session, themes, languages and other files are kept in
`~/Library/Application Support/Grabwell Text Editor/`; errors are logged in `~/Library/Logs/Grabwell Text Editor/`.

## Build from source

You need macOS 14 or later and Xcode (or the Xcode command-line tools) with Swift 6.

```sh
scripts/build-app.sh            # builds "build/Grabwell Text Editor.app"
scripts/selftest.sh             # unit tests and the app's own checks, in a scratch folder
scripts/make-release.sh         # the dmg, INSTALL.txt and SHA256SUMS.txt in build/release
```

The code is Swift on top of Scintilla and Lexilla. `Sources/EditorCore` holds everything without a user interface
(encodings, languages, sessions, settings, search rules, themes, macros, extension packages), tested in `Tests/`;
`Sources/MacApp` is the app; `Sources/UDLLexer` highlights user-defined languages; `Sources/RegexKit` connects
Boost.Regex for search.

## Licence

MIT, see [LICENSE](LICENSE). The app includes Scintilla, Lexilla and SciTE's language data (Historical Permission
Notice and Disclaimer), Boost.Regex (Boost Software License) and the Solarized palette (MIT); see
[Vendor/README.md](Vendor/README.md). Their notices are also shown in the app's About box.

Made by Grabwell Utilities. Changes are listed in [CHANGELOG.md](CHANGELOG.md).
