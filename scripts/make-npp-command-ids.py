#!/usr/bin/env python3
"""Builds Resources/NppCommandIDs.json: Notepad++ menu command numbers -> the app menu command ids.

Used only to read a user's own shortcuts.xml (changed menu shortcuts and macros that run menu commands). The output
holds numbers and the app's own command ids, no Notepad++ text.

    MacApp --dump-menu /tmp/menu.json
    scripts/make-npp-command-ids.py <Notepad_plus.rc> <menuCmdID.h> /tmp/menu.json > Resources/NppCommandIDs.json

The menu layout (which item sits in which submenu) and the command numbers are read from Notepad++'s menu resource
and command header; items are matched to the app's menus by top menu, submenu and title, with the renames below.
Unmatched items are listed on stderr.
"""
import json
import os
import re
import sys

# The app's name as its menus show it (About …, Quit …), from branding.env.
APP = re.search(r'^APP_NAME="(.*)"', open(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'branding.env'),
                                           encoding='utf-8').read(), re.M).group(1).lower()

# Notepad++ title (normalised) -> the app title (normalised), where the Mac app names an item differently.
RENAMES = {
    "explorer": "reveal in finder", "cmd": "open in terminal", "powershell": "open in terminal",
    "move to recycle bin": "move to trash", "exit": "quit " + APP, "close all but active document": "close all but current document",
    "preferences": "preferences", "about notepad++": "about " + APP, "show all characters": "show all characters",
    "find characters in range": "find characters in range", "open in new instance": "open in new window",
    "set read-only for all documents": "read-only for all documents", "clear read-only for all documents": "clear read-only for all documents",
"post-it": "post-it", "distraction free mode": "distraction free mode",
    "move to other view": "move to other view", "clone to other view": "clone to other view",
    "open default viewer": "open in default viewer", "start recording": "start recording", "stop recording": "stop recording",
    "modify shortcut/delete macro": "modify shortcut/delete macro", "modify shortcut/delete command": "modify shortcut/delete command",
    "windows": "windows", "shortcut mapper": "shortcut mapper", "style configurator": "style configurator",
    "copy current full file path": "copy current full file path", "copy current filename": "copy current filename",
    "copy current dir. path": "copy current dir. path",
    "inverse bookmarks": "inverse bookmark", "move to new instance": "move to new window",
    "import style theme(s)": "import style themes",
    "sort lines lex. ascending ignoring case": "sort lines lex. ignoring case ascending",
    "sort lines lex. descending ignoring case": "sort lines lex. ignoring case descending",
    "open containing folder in explorer": "reveal in finder",
    "notepad++ user defined languages collection": "user defined languages collection (online)", "validate shortcuts.xml": "validate saved commands and macros",
    "update notepad++": "check for updates",
}
TOP = {"file": "file", "edit": "edit", "search": "search", "view": "view", "encoding": "encoding", "language": "language",
       "settings": "settings", "tools": "tools", "macro": "macro", "run": "run", "window": "window", "?": "help"}


def norm(s, mnemonics=True):
    if mnemonics:
        s = s.replace("&&", "\0").replace("&", "").replace("\0", "&")
        s = re.sub(r"\s*\(ctrl\+[^)]*\)", "", s, flags=re.I)
    s = s.split("\\t")[0]
    s = re.sub(r"(\.\.\.|…)$", "", s.strip())
    return re.sub(r"\s+", " ", s).strip().lower()


def defines(header):
    raw = {}
    for m in re.finditer(r"#define\s+(\w+)\s+(.+?)\s*(?://.*)?$", open(header, encoding="utf-8", errors="replace").read(), re.M):
        raw[m.group(1)] = m.group(2).strip()
    vals = {}

    def ev(name, depth=0):
        if name in vals:
            return vals[name]
        if depth > 20 or name not in raw:
            return None
        expr = raw[name]
        for tok in set(re.findall(r"[A-Za-z_]\w*", expr)):
            v = ev(tok, depth + 1)
            if v is None:
                return None
            expr = re.sub(r"\b%s\b" % tok, str(v), expr)
        if not re.fullmatch(r"[\d\s+\-*()x]+", expr):
            return None
        vals[name] = eval(expr, {"__builtins__": {}})
        return vals[name]
    for n in raw:
        ev(n)
    return vals


def menu_items(rc, ids):
    text = open(rc, encoding="utf-8", errors="replace").read()
    start = text.index("IDR_M30_MENU MENU")
    lines = text[start:].splitlines()[1:]
    stack, out, depth = [], [], 0
    pending = None
    for line in lines:
        s = line.strip()
        if s.startswith("POPUP"):
            pending = re.search(r'"(.*?)"', s).group(1)
        elif s == "BEGIN":
            depth += 1
            if pending is not None:
                stack.append(pending)
                pending = None
        elif s == "END":
            depth -= 1
            if stack:
                stack.pop()
            if depth == 0:
                break
        elif s.startswith("MENUITEM") and "SEPARATOR" not in s:
            m = re.match(r'MENUITEM\s+"(.*?)"\s*,\s*(\w+)', s)
            if m and m.group(2) in ids:
                out.append((ids[m.group(2)], [norm(x) for x in stack], norm(m.group(1))))
    return out


def main():
    rc, header, dump = sys.argv[1:4]
    ids = defines(header)
    ours = json.load(open(dump))
    for o in ours:
        parts = [norm(p, False) for p in o["name"].split(" › ")]
        o["leaf"], o["subs"], o["top"] = parts[-1], parts[:-1], norm(o["menu"], False)
    table, missing = {}, []
    for num, path, title in menu_items(rc, ids):
        top = TOP.get(path[0] if path else "", "")
        leaf = RENAMES.get(title, title)
        cands = [o for o in ours if o["leaf"] == leaf and o["top"] == top]
        if len(cands) > 1:
            narrowed = [o for o in cands if o["subs"] and path[1:] and o["subs"][-1] == path[-1]]
            cands = narrowed or cands
        if not cands:
            cands = [o for o in ours if o["leaf"] == leaf]
            if len(cands) > 1:
                cands = []
        if cands:
            table[str(num)] = cands[0]["id"]
        else:
            missing.append(" › ".join(path + [title]))
    json.dump(dict(sorted(table.items(), key=lambda kv: int(kv[0]))), sys.stdout, indent=1)
    sys.stdout.write("\n")
    print("matched %d, unmatched %d:" % (len(table), len(missing)), file=sys.stderr)
    for m in missing:
        print("  " + m, file=sys.stderr)


main()
