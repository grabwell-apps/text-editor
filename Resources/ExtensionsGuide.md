# Writing extensions

An extension adds commands to the **Extensions** menu and can react to what happens in the editor. It is a folder
with two files:

```
my-extension/
  manifest.json
  main.js
```

`manifest.json` describes it:

```json
{
  "id": "my-extension",
  "name": "My Extension",
  "version": "1.0",
  "description": "What it does, in one or two sentences.",
  "author": "Your name",
  "minAppVersion": "1.0",
  "homepage": "https://example.com"
}
```

Only `name` is required. `id` defaults to the folder name, `version` to 1.0 and the script to `main.js` (set `main` to
use another file). `minAppVersion` keeps the extension from loading in an older version of the app.

## Installing and testing

- **Extensions › Manage Extensions…** lists the extensions that come with the app (Available), newer copies of
  them (Updates) and the ones you have (Installed). The checkbox switches an extension on or off.
- **Install from File…** (also **Settings › Import › Install Extension…**) takes an extension folder, a `.zip` with
  one inside, or a single `.js` file. A single file becomes its own extension.
- You can also put the folder in the extensions folder (**Extensions › Open Extensions Folder…**).
- The app watches that folder: save `main.js` and the extension reloads half a second later. Nothing ever needs a
  relaunch.
- Errors are shown in a message with the line number and written to the log (**Preferences › MISC. › Show Log
  Folder**). `console.log` writes to the log too when **Write a diagnostic log** is on.
- Start the app with `-noPlugin` to start without any extensions.

## What an extension can do

Extensions run in JavaScript (the same engine as Safari) with the `app` object below and nothing else: they
can't read or write files, use the network or start other programs. They see the text of your documents, so install
only extensions you trust.

### Commands

```js
app.addCommand('Shout', () => {
  app.editor.selectedText = app.editor.selectedText.toUpperCase();
}, { key: 'cmd+alt+u' });
```

Each command becomes an item under **Extensions › (your extension)**. `key` is an optional default shortcut written
as `cmd`, `shift`, `alt` (or `option`), `ctrl` and a key, joined with `+`: `cmd+shift+j`, `ctrl+alt+f5`, `alt+up`.
Users can change it in **Settings › Shortcut Mapper… › Plugin commands**. One run of a command is one Undo step.

### The editor

`app.editor` is the document in the front window.

| Name | What it is |
| --- | --- |
| `text` | The whole text; assign to replace it (the caret keeps its line and column) |
| `selectedText` | The selected text; assign to replace it, the new text stays selected |
| `insert(text)` | Replaces the selection (or types at the caret) and puts the caret after it |
| `selectionStart`, `selectionEnd` | The selection, as positions in `text` |
| `select(start, end)` | Selects (or puts the caret at `start` when `end` is left out) and scrolls to it |
| `lineCount`, `line(n)`, `currentLine` | Lines, counted from 1 |
| `language` | The language's name, such as `"JSON"`; assign a name to change it |
| `fileName`, `path`, `isModified` | The document's name, its file (`null` when not saved yet), unsaved changes |

Changing a read-only document raises an error.

### Documents and messages

| Name | What it does |
| --- | --- |
| `app.documents` | Every open document: `{ name, path, language, isModified }` |
| `app.newDocument(text, language)` | Opens a new tab with the text (language optional) |
| `app.message(text)` | Shows a message |
| `app.ask(question)` | OK / Cancel; returns `true` for OK |
| `app.prompt(question, value)` | Asks for text; returns it, or `null` for Cancel |
| `app.clipboard` | The clipboard's text; assign to copy |
| `app.storage.get(key)`, `.set(key, value)` | Values kept between launches (any JSON value) |
| `app.version`, `app.extension` | The app's version; your extension's `{ id, name, version }` |
| `setTimeout(fn, ms)`, `clearTimeout(id)` | Run something later |
| `console.log(…)`, `console.error(…)` | Write to the log |

### Events

```js
app.on('beforeSave', (doc) => {
  app.editor.text = app.editor.text.replace(/[ \t]+$/gm, '');
});
```

| Event | When | Gets |
| --- | --- | --- |
| `open` | A file was opened | the document |
| `beforeSave` | A document is about to be saved; changes you make are saved | the document |
| `save` | A document was saved | the document |
| `activate` | Another document came to the front | the document |
| `language` | A document's language changed | the document |
| `message` | The app was started with `-pluginMessage="text"` | the text |

During an event, `app.editor` is the document the event is about, even when it isn't the one in front.

## Examples

The extensions that come with the app are small and readable: open the extensions folder after installing one, or
see them in Manage Extensions. They show commands with shortcuts (JSON Tools, Markdown Table Formatter), new
documents (Word Frequency), and events with stored settings (Trim on Save).
