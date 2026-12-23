#!/usr/bin/env python3
"""Interface text for the app (M9).

  localize.py wrap      wrap interface string literals in Sources/MacApp in L(...) (run once; safe to re-run)
  localize.py extract   write Resources/Localizable.xcstrings from the sources, keeping existing translations
  localize.py check     exit 1 when the catalog is missing keys the sources use (selftest.sh runs this)
  localize.py unwrapped list literals that look like interface text but aren't wrapped (for review)

Keys are the English text. An interpolation becomes %@ and a literal % becomes %%, exactly as UIText builds them at
run time. Menu titles passed to MenuBuilder.item/submenu are looked up by the builder itself (so the item keeps its
English title for lookups) and are extracted as they are, without %% escaping.
"""
import glob
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCES = sorted(f for f in glob.glob(os.path.join(ROOT, "Sources/MacApp/*.swift"))
                 if "SelfTest" not in os.path.basename(f) and os.path.basename(f) != "main.swift")
CATALOG = os.path.join(ROOT, "Resources/Localizable.xcstrings")

# Text right before a literal that marks it as interface text (matched against the code before it on its line).
SINGLE = [
    r"\bL\($", r"UI\.label\($", r"UI\.button\($", r"UI\.box\($", r"UI\.message\($", r"\.check\($", r"PrefForm\.note\($",
    r"\balert\($", r"\bask\($", r"\binfo: $", r"messageText = $", r"informativeText = $", r"\.title = $",
    r"placeholderString = $", r"toolTip = $", r"addButton\(withTitle: $", r"[lL]abelWithString: $",
    r"(checkbox|radioButton)WithTitle: $", r"NSButton\(title: $", r"setAccessibilityLabel\($", r"\btitle: $",
    r"message = $", r"\.prompt = $", r"setLabel\($", r"label: $", r"addItem\(withTitle: $", r"\.help = $", r"stringValue = $",
]
MENU = [r"\bitem\([\w.]+, $", r"\bsubmenu\([\w.]+, $"]
# Arrays whose literal elements are all interface text.
ARRAYS = [r"radios\(\[$", r"popup\(\[$", r"buttons: \[$", r"UI\.segmented\(\[$"]
# Arrays of tuples whose first element is a label: UI.form([("Label:", control), …]).
TUPLE_ARRAYS = [r"UI\.form\(\[$"]


def literals(src):
    """(start, end, is_multiline) of every string literal outside comments, top level only."""
    out, i, n = [], 0, len(src)
    while i < n:
        c = src[i]
        if src.startswith("//", i):
            i = src.find("\n", i)
            if i < 0:
                break
            continue
        if src.startswith("/*", i):
            j = src.find("*/", i + 2)
            i = n if j < 0 else j + 2
            continue
        if c == '"' or (c == "#" and src.startswith('#"', i)):
            end, multi = skip_string(src, i)
            out.append((i, end, multi))
            i = end
            continue
        i += 1
    return out


def skip_string(src, i):
    """End index of the literal starting at i (handles \\( … ) with nested literals, raw and multi-line strings)."""
    hashes = 0
    while src[i] == "#":
        hashes += 1
        i += 1
    multi = src.startswith('"""', i)
    quote = '"""' if multi else '"'
    i += len(quote)
    close = quote + "#" * hashes
    esc = "\\" + "#" * hashes
    while i < len(src):
        if src.startswith(esc + "(", i):
            i += len(esc) + 1
            depth = 1
            while i < len(src) and depth:
                if src[i] == '"' or (src[i] == "#" and src.startswith('#"', i)):
                    i, _ = skip_string(src, i)
                    continue
                depth += {"(": 1, ")": -1}.get(src[i], 0)
                i += 1
            continue
        if src.startswith(esc, i):
            i += len(esc) + 1
            continue
        if src.startswith(close, i):
            return i + len(close), multi
        i += 1
    return i, multi


def key_of(lit, escape_percent=True):
    """The catalog key for a Swift literal's source text (with quotes), or None for raw/multi-line ones."""
    if lit.startswith("#") or lit.startswith('"""'):
        return None
    body, out, i = lit[1:-1], [], 0
    pct = (lambda s: s.replace("%", "%%")) if escape_percent else (lambda s: s)
    while i < len(body):
        if body.startswith("\\(", i):
            depth, j = 1, i + 2
            while j < len(body) and depth:
                if body[j] == '"':
                    j, _ = skip_string(body, j)
                    continue
                depth += {"(": 1, ")": -1}.get(body[j], 0)
                j += 1
            out.append("%@")
            i = j
            continue
        if body[i] == "\\" and i + 1 < len(body):
            e = body[i + 1]
            if e == "u" and body.startswith("{", i + 2):
                j = body.index("}", i)
                out.append(pct(chr(int(body[i + 3:j], 16))))
                i = j + 1
                continue
            out.append(pct({"n": "\n", "t": "\t", "r": "\r", "0": "\0", '"': '"', "'": "'", "\\": "\\"}.get(e, e)))
            i += 2
            continue
        out.append(pct(body[i]))
        i += 1
    return "".join(out)


def line_before(src, start):
    return src[src.rfind("\n", 0, start) + 1:start]


def bracket_spans(src, patterns):
    """(open, close) of each [ … ] that starts right after one of the patterns."""
    spans = []
    for p in patterns:
        for m in re.finditer(p.rstrip("$"), src):
            o = m.end() - 1
            depth, i = 0, o
            lits = {s: e for s, e, _ in literals(src[o:o + 20000])}
            while i < len(src):
                if (i - o) in lits:
                    i = o + lits[i - o]
                    continue
                if src[i] in "([":
                    depth += 1
                elif src[i] in ")]":
                    depth -= 1
                    if depth == 0:
                        spans.append((o, i))
                        break
                i += 1
    return spans


def depth_at(src, o, pos):
    """Bracket depth of pos inside the span opened at o (1 = an element of the array)."""
    d, i = 0, o
    lits = {s: e for s, e, _ in literals(src[o:pos])}
    while i < pos:
        if (i - o) in lits:
            i = o + lits[i - o]
            continue
        d += {"(": 1, "[": 1, ")": -1, "]": -1}.get(src[i], 0)
        i += 1
    return d


def classify(src):
    """For each literal: 'wrap' (needs L), 'wrapped', 'menu' (builder localizes), or None."""
    arrays = bracket_spans(src, ARRAYS)
    tuples = bracket_spans(src, TUPLE_ARRAYS)
    out = []
    for s, e, multi in literals(src):
        before = line_before(src, s)
        lit = src[s:e]
        kind = None
        if re.search(r"\bL\($", before) or re.search(r"\bL\(UIText\(key: $", before):
            kind = "wrapped"
        elif any(re.search(p, before) for p in MENU):
            kind = "wrap" if "\\(" in lit else "menu"
        elif any(re.search(p, before) for p in SINGLE):
            kind = "wrap"
        else:
            for o, c in arrays:
                if o < s < c and depth_at(src, o, s) == 1 and re.search(r"[\[,]\s*$", src[:s]):
                    kind = "wrap"
            for o, c in tuples:
                if o < s < c and depth_at(src, o, s) == 2 and re.search(r"\(\s*$", src[:s]):
                    kind = "wrap"
        if kind == "wrap" and (multi or lit.startswith("#") or key_of(lit) in ("", None) or not re.search(r"[A-Za-z]", key_of(lit) or "")):
            kind = None
        out.append((s, e, kind))
    return out


def wrap():
    changed = 0
    for f in SOURCES:
        src = open(f).read()
        edits = [(s, e) for s, e, k in classify(src) if k == "wrap"]
        if not edits:
            continue
        for s, e in reversed(edits):
            src = src[:s] + "L(" + src[s:e] + ")" + src[e:]
        if "import EditorCore" not in src:
            src = src.replace("import AppKit\n", "import AppKit\nimport EditorCore\n", 1)
        open(f, "w").write(src)
        changed += len(edits)
        print(f"{os.path.basename(f)}: {len(edits)}")
    print(f"wrapped {changed} literals")


def keys():
    found = {}
    for f in SOURCES:
        src = open(f).read()
        for s, e, k in classify(src):
            if k == "wrapped":
                key = key_of(src[s:e])
            elif k == "menu":
                key = key_of(src[s:e], escape_percent=False)
            else:
                continue
            if key:
                found.setdefault(key, os.path.basename(f))
        # Arrays marked `// l10n`: their literals are keys used through L(UIText(key:)).
        for m in re.finditer(r"^.*// l10n\s*$", src, re.M):
            stmt_start = m.start()
            for s, e, _ in literals(src[stmt_start:m.end()]):
                key = key_of(src[stmt_start + s:stmt_start + e], escape_percent=False)
                # Column ids and other lowercase identifiers on the same line aren't interface text.
                if key and not re.fullmatch(r"[a-z][a-z0-9_]*", key):
                    found.setdefault(key, os.path.basename(f))
    return found


def load_catalog():
    if os.path.exists(CATALOG):
        return json.load(open(CATALOG))
    return {"sourceLanguage": "en", "strings": {}, "version": "1.0"}


def extract():
    cat = load_catalog()
    found = keys()
    strings = {}
    for k in sorted(found, key=lambda s: s.lower()):
        entry = cat["strings"].get(k, {})
        entry.setdefault("comment", f"{found[k]}")
        entry["extractionState"] = "manual"
        strings[k] = entry
    stale = [k for k in cat["strings"] if k not in found]
    # Keys no longer used are kept only if they carry translations (marked stale).
    for k in stale:
        if cat["strings"][k].get("localizations"):
            cat["strings"][k]["extractionState"] = "stale"
            strings[k] = cat["strings"][k]
    cat["strings"] = strings
    with open(CATALOG, "w") as fh:
        json.dump(cat, fh, ensure_ascii=False, indent=2, sort_keys=True)
        fh.write("\n")
    print(f"{len(found)} keys ({len(stale)} no longer used)")


def check():
    cat = load_catalog()
    missing = sorted(set(keys()) - set(cat["strings"]))
    for k in missing[:20]:
        print("missing:", repr(k))
    if missing:
        print(f"{len(missing)} keys missing from Resources/Localizable.xcstrings (run scripts/localize.py extract)")
        sys.exit(1)
    print(f"catalog up to date: {len(cat['strings'])} keys")


def unwrapped():
    for f in SOURCES:
        src = open(f).read()
        for s, e, k in classify(src):
            if k:
                continue
            lit = src[s:e]
            text = key_of(lit) or ""
            if re.match(r"^[A-Z][a-z]+( [A-Za-z]+)+[.…:?!]?$", text) or re.match(r"^[A-Z][^\n]{12,}[.?!…]$", text):
                ln = src.count("\n", 0, s) + 1
                print(f"{os.path.basename(f)}:{ln}: {lit[:90]}")


if __name__ == "__main__":
    {"wrap": wrap, "extract": extract, "check": check, "unwrapped": unwrapped}[sys.argv[1] if len(sys.argv) > 1 else "check"]()
