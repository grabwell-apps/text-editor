#!/usr/bin/env python3
"""Writes the app's bundled colour themes (Resources/Themes/*.json). Every colour here is our own choice, except
the two Solarized themes, which use Ethan Schoonover's published Solarized palette (MIT licence).

Usage: python3 -I scripts/make-themes.py Resources/Themes
"""
import json, os, sys


def mix(a, b, t):
    """Blend two #RRGGBB colours (t = share of b)."""
    a = int(a[1:], 16); b = int(b[1:], 16)
    ch = [round(((a >> s) & 255) * (1 - t) + ((b >> s) & 255) * t) for s in (16, 8, 0)]
    return "#%02X%02X%02X" % tuple(ch)


def theme(name, dark, bg, fg, p, accent, extra=None):
    """p: palette colours by meaning. accent: selection/indicator colour."""
    style = lambda fg=None, bg=None, s=None: {k: v for k, v in (("fg", fg), ("bg", bg), ("style", s)) if v is not None}
    palette = {m: style(c) for m, c in p.items()}
    palette["keyword"]["style"] = 1
    palette.setdefault("commentDoc", style(p["comment"]))
    if "comment" in palette and name not in ("High Contrast",):
        palette["comment"]["style"] = 2 if extra and extra.get("italicComments") else 0
    margin = mix(bg, fg, 0.06)
    soft = lambda c, t: mix(bg, c, t)
    g = {
        "default": {"fg": fg, "bg": bg, "font": "Menlo", "size": 13, "style": 0},
        "indentGuide": style(mix(bg, fg, 0.25), bg),
        "braceHighlight": style(p["keyword"], soft(accent, 0.22), 1),
        "badBrace": style("#FFFFFF" if not dark else "#1E1E1E", "#D83A3A", 1),
        "currentLine": style(bg=mix(bg, accent, 0.07 if not dark else 0.10)),
        "selection": style(fg, soft(accent, 0.32 if not dark else 0.40)),
        "multiSelection": style(bg=soft(accent, 0.22 if not dark else 0.30)),
        "caret": style(fg), "multiCaret": style(mix(fg, accent, 0.5)),
        "edge": style(mix(bg, fg, 0.22)),
        "lineNumber": style(mix(bg, fg, 0.45), margin),
        "bookmarkMargin": style(bg=margin), "changeHistoryMargin": style(bg=margin),
        "changeModified": style("#3FA34D", "#3FA34D"), "changeRevertModified": style("#5AA0E0", "#5AA0E0"),
        "changeRevertOrigin": style("#8A8F98", "#8A8F98"), "changeSaved": style(soft("#3FA34D", 0.42), soft("#3FA34D", 0.42)),
        "fold": style(bg, mix(bg, fg, 0.45)), "foldActive": style(accent),
        "foldMargin": style(mix(bg, fg, 0.03), mix(bg, fg, 0.03)),
        "whitespace": style(mix(bg, fg, 0.35)),
        "smartHighlight": style(bg="#3CB44B"), "findMark": style(bg="#E0402A"),
        "findNotFound": style("#D83A3A"), "findMessage": style(accent), "findEndReached": style("#3FA34D"),
        "mark1": style(bg="#22B8C8"), "mark2": style(bg="#F08C28"), "mark3": style(bg="#F2D22E"),
        "mark4": style(bg="#9B59D0"), "mark5": style(bg="#3CB44B"),
        "incrementalAll": style(bg="#2F7FE0"), "tagMatch": style(bg="#9B59D0"), "tagAttribute": style(bg="#F2D22E"),
        "tabFocused": style(accent), "tabUnfocused": style(mix(bg, fg, 0.4)), "tabText": style(fg),
        "inactiveTabs": style(mix(bg, fg, 0.55), mix(bg, fg, 0.04)),
        "tabColor1": style(bg="#F4D35E"), "tabColor2": style(bg="#7BC67B"), "tabColor3": style(bg="#7FB2F0"),
        "tabColor4": style(bg="#F4A259"), "tabColor5": style(bg="#F28AB2"),
        "tabColorDark1": style(bg="#8F7A2A"), "tabColorDark2": style(bg="#3F7A3F"), "tabColorDark3": style(bg="#3F5F8F"),
        "tabColorDark4": style(bg="#8F5A2A"), "tabColorDark5": style(bg="#8F3F5F"),
        "urlHovered": style(accent), "documentMap": style(fg, accent),
        "eolColor": style(mix(bg, fg, 0.4)), "nonPrinting": style(mix(bg, fg, 0.4)),
        "globalOverride": {"fg": fg, "bg": bg, "font": "Menlo", "size": 13, "style": 0},
    }
    search = {
        "1": style(p["keyword"], mix(bg, accent, 0.12), 1), "2": style(p["string"], None, 1),
        "3": style(mix(bg, fg, 0.45)), "4": style(p["number"] if dark else "#A8321F", soft("#F2D22E", 0.5 if not dark else 0.35), 1),
        "5": style(bg=mix(bg, accent, 0.10)),
    }
    return {"name": name, "dark": dark, "palette": palette, "globals": g, "languages": {"searchResult": search}}


THEMES = [
    theme("Default", False, "#FFFFFF", "#1F2328", {
        "comment": "#3D7A3A", "commentDoc": "#4A6AAF", "keyword": "#1F3FBF", "keyword2": "#7B3DA6", "string": "#A8321F",
        "character": "#A8321F", "number": "#0E7C6B", "operator": "#3A3F47", "preprocessor": "#946100", "error": "#CC1F1F",
        "tag": "#1F3FBF", "attribute": "#A65A00", "label": "#7B3DA6", "regex": "#8C2C5C"}, "#3D7BD9"),
    theme("Default Dark", True, "#1E1F22", "#D6D8DC", {
        "comment": "#6FA05F", "commentDoc": "#7C9BD1", "keyword": "#6FA8E8", "keyword2": "#C792D9", "string": "#D99A76",
        "character": "#D99A76", "number": "#9FCFA8", "operator": "#C4C7CC", "preprocessor": "#D4B068", "error": "#F26B6B",
        "tag": "#6FA8E8", "attribute": "#8FCBEF", "label": "#C792D9", "regex": "#E08A8A"}, "#4C8DEB"),
    theme("Paper", False, "#FBF7EF", "#3B3630", {
        "comment": "#8A7F6A", "keyword": "#8B3A62", "keyword2": "#2E5E8C", "string": "#5A7A1E", "character": "#5A7A1E",
        "number": "#B35C00", "operator": "#5C544A", "preprocessor": "#7A5C00", "error": "#C0392B", "tag": "#8B3A62",
        "attribute": "#2E5E8C", "label": "#6B4E9B", "regex": "#A0457A"}, "#B07A3A", {"italicComments": True}),
    theme("Graphite", True, "#24262B", "#D0D3D8", {
        "comment": "#7E8590", "keyword": "#E0A85C", "keyword2": "#C58AD6", "string": "#9CC27A", "character": "#9CC27A",
        "number": "#E07F6A", "operator": "#B8BCC4", "preprocessor": "#D6C26A", "error": "#FF6B6B", "tag": "#E0A85C",
        "attribute": "#7FC4D8", "label": "#C58AD6", "regex": "#E58FB0"}, "#E0A85C", {"italicComments": True}),
    theme("Midnight", True, "#0F1A2B", "#CBD6E6", {
        "comment": "#5F7895", "keyword": "#6FB6FF", "keyword2": "#B79CFF", "string": "#F2C46D", "character": "#F2C46D",
        "number": "#7FE0C8", "operator": "#9FB3CC", "preprocessor": "#F29E6D", "error": "#FF6B81", "tag": "#6FB6FF",
        "attribute": "#7FE0C8", "label": "#B79CFF", "regex": "#FF9EC7"}, "#3D8BFF"),
    theme("Solarized Light", False, "#FDF6E3", "#657B83", {
        "comment": "#93A1A1", "keyword": "#859900", "keyword2": "#268BD2", "string": "#2AA198", "character": "#2AA198",
        "number": "#D33682", "operator": "#586E75", "preprocessor": "#CB4B16", "error": "#DC322F", "tag": "#268BD2",
        "attribute": "#B58900", "label": "#6C71C4", "regex": "#DC322F"}, "#268BD2", {"italicComments": True}),
    theme("Solarized Dark", True, "#002B36", "#839496", {
        "comment": "#586E75", "keyword": "#859900", "keyword2": "#268BD2", "string": "#2AA198", "character": "#2AA198",
        "number": "#D33682", "operator": "#93A1A1", "preprocessor": "#CB4B16", "error": "#DC322F", "tag": "#268BD2",
        "attribute": "#B58900", "label": "#6C71C4", "regex": "#DC322F"}, "#268BD2", {"italicComments": True}),
    theme("High Contrast", False, "#FFFFFF", "#000000", {
        "comment": "#006400", "keyword": "#0000C8", "keyword2": "#800080", "string": "#A00000", "character": "#A00000",
        "number": "#005A5A", "operator": "#000000", "preprocessor": "#804000", "error": "#FF0000", "tag": "#0000C8",
        "attribute": "#A04000", "label": "#800080", "regex": "#A00050"}, "#0050E0"),
]

if __name__ == "__main__":
    out = sys.argv[1]
    os.makedirs(out, exist_ok=True)
    for t in THEMES:
        with open(os.path.join(out, t["name"] + ".json"), "w") as f:
            json.dump(t, f, indent=1, sort_keys=True)
            f.write("\n")
    print(len(THEMES), "themes")
