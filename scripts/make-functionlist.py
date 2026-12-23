#!/usr/bin/env python3
"""Writes Resources/FunctionList/parsers.json: our own Function List rules (regular expressions, Boost/Perl
syntax, dot matches newline). Written for this app; Notepad++'s functionList files are GPL and not used.
Each parser: commentExpr (blanked before matching), function {mainExpr, nameExprs, classNameExprs}, and classRange
{mainExpr, openSymbol, closeSymbol, nameExprs, function, indentBased}. Name expressions narrow the match in turn.

Usage: python3 -I scripts/make-functionlist.py Resources/FunctionList/parsers.json
"""
import json, sys

C_COMMENT = r"(?s:/\*.*?\*/)|(?-s://[^\r\n]*)"
HASH_COMMENT = r"(?-s:#[^\r\n]*)"
NOT_KW = r"(?!(?:if|while|for|switch|return|else|sizeof|catch|do|case|new|delete|throw|using|lock|foreach|typeof)\b)"
PARAMS = r"\([^;{}()]*(?:\([^;{}()]*\)[^;{}()]*)*\)"

def fn(main, names=None, cls=None):
    d = {"mainExpr": main, "nameExprs": names or [], "classNameExprs": cls or []}
    return d

def cr(main, names, function=None, open_=r"\{", close=r"\}", indent=False):
    d = {"mainExpr": main, "openSymbol": open_, "closeSymbol": close, "nameExprs": names}
    if function: d["function"] = function
    if indent: d["indentBased"] = True
    return d

cpp_function = fn(
    r"^[\t ]*(?:[\w:<>*&~,]+[\t ]+)*[*&]*" + NOT_KW + r"[\w~]+(?:::[\w~]+)*[\t ]*" + PARAMS + r"[^;{}]*\{",
    [r"[\w~]+(?:::[\w~]+)*(?=[\t ]*\()", r"[\w~]+$"],
    [r"[\w~]+(?:::[\w~]+)*(?=[\t ]*\()", r"^[\w:]+(?=::)"])
cpp_class = cr(
    r"^[\t ]*(?:template[\t ]*<[^>]*>\s*)?(?:class|struct)[\t ]+[\w\t ]+(?::[^{;]*)?\{",
    [r"(?:class|struct)[\t ]+[\w\t ]+", r"\w+(?=[\t ]*$)"],
    fn(r"^[\t ]*(?:[\w:<>*&~,]+[\t ]+)*[*&]*" + NOT_KW + r"[\w~]+[\t ]*" + PARAMS + r"[^;{}]*\{",
       [r"[\w~]+(?=[\t ]*\()"]))
c_function = fn(
    r"^[\t ]*(?:[\w*]+[\t ]+)*[*]*" + NOT_KW + r"\w+[\t ]*" + PARAMS + r"[^;{}]*\{",
    [r"\w+(?=[\t ]*\()"])

java_mods = r"(?:(?:public|private|protected|internal|static|final|abstract|synchronized|native|override|virtual|async|sealed|extern|unsafe|new|default|partial|readonly|strictfp)[\t ]+)*"
java_class = cr(
    r"^[\t ]*" + java_mods + r"(?:class|interface|enum|record|struct)[\t ]+\w+[^{;]*\{",
    [r"(?:class|interface|enum|record|struct)[\t ]+\w+", r"\w+$"],
    fn(r"^[\t ]*" + java_mods + r"(?:[\w<>\[\],.?]+[\t ]+){0,3}" + NOT_KW + r"\w+[\t ]*(?:<[^>]*>)?[\t ]*" + PARAMS + r"[^;{}]*\{",
       [r"\w+(?=[\t ]*(?:<[^>]*>)?[\t ]*\()"]))

js_function = fn(
    r"^[\t ]*(?:export[\t ]+)?(?:default[\t ]+)?(?:async[\t ]+)?function\b[\t ]*\*?[\t ]*\w+[\t ]*\("
    r"|^[\t ]*(?:export[\t ]+)?(?:const|let|var)[\t ]+\w+[\t ]*=[\t ]*(?:async[\t ]+)?(?:function\b|\([^()]*\)[\t ]*=>|\w+[\t ]*=>)",
    [r"function\b[\t ]*\*?[\t ]*\w+|(?:const|let|var)[\t ]+\w+", r"\w+$"])
js_class = cr(
    r"^[\t ]*(?:export[\t ]+)?(?:default[\t ]+)?(?:abstract[\t ]+)?class[\t ]+\w+[^{]*\{",
    [r"class[\t ]+\w+", r"\w+$"],
    fn(r"^[\t ]*(?:(?:static|async|get|set|public|private|protected|readonly|override|abstract)[\t ]+)*\*?" + NOT_KW
       + r"(?!function\b)#?\w+[\t ]*(?:<[^>]*>)?" + PARAMS + r"[^;{}]*\{",
       [r"#?\w+(?=[\t ]*(?:<[^>]*>)?\()"]))

parsers = [
    (["c"], {"commentExpr": C_COMMENT, "function": c_function}),
    (["cpp", "d"], {"commentExpr": C_COMMENT, "classRange": cpp_class, "function": cpp_function}),
    (["objectivec"], {"commentExpr": C_COMMENT,
                      "classRange": cr(r"^[\t ]*@(?:implementation|interface)[\t ]+\w+", [r"(?:implementation|interface)[\t ]+\w+", r"\w+$"],
                                       fn(r"^[\t ]*[-+][\t ]*\([^)]*\)[\t ]*\w+", [r"\w+$"]),
                                       open_=r"@(?:implementation|interface)\b", close=r"@end\b"),
                      "function": c_function}),
    (["java", "csharp"], {"commentExpr": C_COMMENT, "classRange": java_class}),
    (["javascript", "typescript", "embeddedjsnotinmenu"], {"commentExpr": C_COMMENT, "classRange": js_class, "function": js_function}),
    (["php"], {"commentExpr": r"(?s:/\*.*?\*/)|(?-s:(?://|#)[^\r\n]*)",
               "classRange": cr(r"^[\t ]*(?:(?:abstract|final|readonly)[\t ]+)*(?:class|interface|trait|enum)[\t ]+\w+[^{]*\{",
                                [r"(?:class|interface|trait|enum)[\t ]+\w+", r"\w+$"],
                                fn(r"^[\t ]*(?:(?:public|private|protected|static|abstract|final)[\t ]+)*function[\t ]+&?\w+[\t ]*\(",
                                   [r"\w+(?=[\t ]*\()"])),
               "function": fn(r"^[\t ]*function[\t ]+&?\w+[\t ]*\(", [r"\w+(?=[\t ]*\()"])}),
    (["python"], {"commentExpr": HASH_COMMENT,
                  "classRange": cr(r"^[\t ]*class[\t ]+\w+", [r"\w+$"], fn(r"^[\t ]*(?:async[\t ]+)?def[\t ]+\w+", [r"\w+$"]), indent=True),
                  "function": fn(r"^[\t ]*(?:async[\t ]+)?def[\t ]+\w+", [r"\w+$"])}),
    (["gdscript"], {"commentExpr": HASH_COMMENT,
                    "classRange": cr(r"^[\t ]*class[\t ]+\w+", [r"\w+$"], fn(r"^[\t ]*(?:static[\t ]+)?func[\t ]+\w+", [r"\w+$"]), indent=True),
                    "function": fn(r"^[\t ]*(?:static[\t ]+)?func[\t ]+\w+", [r"\w+$"])}),
    (["ruby"], {"commentExpr": HASH_COMMENT,
                "classRange": cr(r"^[\t ]*(?:class|module)[\t ]+[\w:]+", [r"[\w:]+$"],
                                 fn(r"^[\t ]*def[\t ]+(?:self\.)?[\w.?!=]+", [r"[\w?!=]+$"]), indent=True),
                "function": fn(r"^[\t ]*def[\t ]+(?:self\.)?[\w.?!=]+", [r"[\w?!=]+$"])}),
    (["rust"], {"commentExpr": C_COMMENT,
                "classRange": cr(r"^[\t ]*(?:pub[\t ]+)?(?:unsafe[\t ]+)?(?:impl|trait)\b[^{;]*\{",
                                 [r"(?:impl|trait)(?:[\t ]*<[^>]*>)?[\t ]+[^{\r\n]+", r"(?<=[\t ])[^\t ].*"],
                                 fn(r"^[\t ]*(?:pub(?:\([^)]*\))?[\t ]+)?(?:(?:const|async|unsafe|extern(?:[\t ]+\"[^\"]*\")?)[\t ]+)*fn[\t ]+\w+", [r"\w+$"])),
                "function": fn(r"^[\t ]*(?:pub(?:\([^)]*\))?[\t ]+)?(?:(?:const|async|unsafe|extern(?:[\t ]+\"[^\"]*\")?)[\t ]+)*fn[\t ]+\w+", [r"\w+$"])}),
    (["go"], {"commentExpr": C_COMMENT,
              "function": fn(r"^func[\t ]+(?:\([^)]*\)[\t ]*)?\w+", [r"\w+$"], [r"\([^)]*\)", r"\w+(?=[\t ]*\))"])}),
    (["swift"], {"commentExpr": C_COMMENT,
                 "classRange": cr(r"^[\t ]*(?:(?:public|private|internal|fileprivate|open|final|@\w+)[\t ]+)*(?:class|struct|enum|extension|protocol|actor)[\t ]+[\w.]+[^{]*\{",
                                  [r"(?:class|struct|enum|extension|protocol|actor)[\t ]+[\w.]+", r"[\w.]+$"],
                                  fn(r"^[\t ]*(?:(?:public|private|internal|fileprivate|open|final|static|class|override|mutating|nonisolated|@\w+(?:\([^)]*\))?)[\t ]+)*(?:func[\t ]+[^\s(<]+|init[?!]?(?=[\t ]*[(<])|deinit\b)",
                                     [r"(?:func[\t ]+[^\s(<]+|init[?!]?|deinit)$", r"\S+$"])),
                 "function": fn(r"^(?:(?:public|private|internal|fileprivate|@\w+)[\t ]+)*func[\t ]+[^\s(<]+", [r"\S+$"])}),
    (["perl"], {"commentExpr": r"(?m:^=\w.*?^=cut\b)|(?-s:#[^\r\n]*)", "function": fn(r"^[\t ]*sub[\t ]+[\w:]+", [r"[\w:]+$"])}),
    (["lua", "hollywood"], {"commentExpr": r"(?s:--\[\[.*?\]\])|(?-s:--[^\r\n]*)",
                            "function": fn(r"^[\t ]*(?:local[\t ]+)?function[\t ]+[\w.:]+|^[\t ]*(?:local[\t ]+)?[\w.]+[\t ]*=[\t ]*function\b",
                                           [r"(?<=function)[\t ]+[\w.:]+|[\w.]+(?=[\t ]*=)", r"[\w.:]+$"])}),
    (["shell"], {"commentExpr": r"(?-s:^[\t ]*#[^\r\n]*)",
                 "function": fn(r"^[\t ]*(?:function[\t ]+[\w.:-]+(?:[\t ]*\(\))?|[\w.:-]+[\t ]*\(\))", [r"(?:function[\t ]+)?[\w.:-]+", r"[\w.:-]+$"])}),
    (["batch"], {"commentExpr": r"(?i-s:^[\t ]*(?:rem\b|::)[^\r\n]*)", "function": fn(r"^:[^:\s]\S*", [r"[^:\s]\S*"])}),
    (["sql", "microsofttransactsql"], {"commentExpr": r"(?s:/\*.*?\*/)|(?-s:--[^\r\n]*)",
               "function": fn(r"(?i)^[\t ]*create[\t ]+(?:or[\t ]+(?:replace|alter)[\t ]+)?(?:procedure|proc|function|trigger|view|table)[\t ]+[\w.\[\]\"`]+",
                              [r"[\w.\[\]\"`]+$"])}),
    (["pascal", "innosetup"], {"commentExpr": r"(?s:\{.*?\}|\(\*.*?\*\))|(?-s://[^\r\n]*)",
                               "function": fn(r"(?i)^[\t ]*(?:class[\t ]+)?(?:procedure|function|constructor|destructor)[\t ]+[\w.]+|^[\t ]*\[\w+\]",
                                              [r"[\w.]+(?=\]?$)", r"\w+$"], [r"[\w.]+$", r"^\w+(?=\.)"])}),
    (["visualbasic"], {"commentExpr": r"(?-s:'[^\r\n]*)",
                       "function": fn(r"(?im)^[\t ]*(?:(?:public|private|friend|protected|shared|overrides|overridable|static|async)[\t ]+)*(?:sub|function|property(?:[\t ]+(?:get|let|set))?)[\t ]+\w+",
                                      [r"\w+$"])}),
    (["powershell"], {"commentExpr": r"(?s:<#.*?#>)|(?-s:#[^\r\n]*)", "function": fn(r"(?i)^[\t ]*(?:function|filter)[\t ]+[\w:.-]+", [r"[\w:.-]+$"])}),
    (["inifile", "properties", "toml"], {"commentExpr": r"(?-s:^[\t ]*[;#][^\r\n]*)", "function": fn(r"^[\t ]*\[\[?[^\]\r\n]+\]\]?", [r"[^\[\]]+"])}),
    (["makefile"], {"commentExpr": HASH_COMMENT, "function": fn(r"^[\w./%$(){}-]+(?:[\t ]+[\w./%$(){}-]+)*[\t ]*::?(?!=)", [r"^[^:]+"])}),
    (["css"], {"commentExpr": r"(?s:/\*.*?\*/)", "function": fn(r"^[\t ]*[^\s{};/@][^{};]*?(?=[\t ]*\{)")}),
    (["tex", "latex"], {"commentExpr": r"(?-s:(?<!\\)%[^\r\n]*)",
                        "function": fn(r"\\(?:part|chapter|section|subsection|subsubsection|paragraph)\*?\{[^}]*\}", [r"\{[^}]*\}", r"[^{}]+"])}),
    (["ada"], {"commentExpr": r"(?-s:--[^\r\n]*)",
               "function": fn(r"(?i)^[\t ]*(?:overriding[\t ]+)?(?:procedure|function|task|package|entry)[\t ]+(?:body[\t ]+)?[\w.]+", [r"[\w.]+$"])}),
    (["fortranfreeform", "fortranfixedform"], {"commentExpr": r"(?-s:![^\r\n]*)",
               "function": fn(r"(?i)^[\t ]*(?:(?:pure|elemental|recursive|module|impure)[\t ]+)*(?:[\w*()=]+[\t ]+)?(?:subroutine|function|program)[\t ]+\w+", [r"\w+$"])}),
    (["haskell"], {"commentExpr": r"(?s:\{-.*?-\})|(?-s:--[^\r\n]*)", "function": fn(r"^[a-z_][\w']*(?=[\t ]*::)", [])}),
    (["nim"], {"commentExpr": HASH_COMMENT, "function": fn(r"^[\t ]*(?:proc|func|method|iterator|macro|template|converter)[\t ]+\w+", [r"\w+$"])}),
    (["raku"], {"commentExpr": HASH_COMMENT, "function": fn(r"^[\t ]*(?:(?:multi|proto|our|my)[\t ]+)*(?:sub|method|submethod)[\t ]+[\w:'-]+", [r"[\w:'-]+$"])}),
    (["assembly"], {"commentExpr": r"(?-s:;[^\r\n]*)", "function": fn(r"^[\t ]*[A-Za-z_.$][\w.$@?]*:(?!:)|(?i)^\w+[\t ]+proc\b", [r"[\w.$@?]+"])}),
    (["autoit"], {"commentExpr": r"(?si:#c(?:s|omments-start)\b.*?#c(?:e|omments-end)\b)|(?-s:;[^\r\n]*)", "function": fn(r"(?i)^[\t ]*func[\t ]+\w+", [r"\w+$"])}),
    (["nsis"], {"commentExpr": r"(?s:/\*.*?\*/)|(?-s:[;#][^\r\n]*)",
                "function": fn(r"(?i)^[\t ]*(?:function|section(?:group)?|macro|pageex)[\t ]+(?:/o[\t ]+)?(?:\"[^\"\r\n]*\"|\S+)", [r"(?:\"[^\"\r\n]*\"|\S+)$"])}),
    (["vhdl"], {"commentExpr": r"(?-s:--[^\r\n]*)",
                "function": fn(r"(?i)^[\t ]*(?:entity|architecture|package(?:[\t ]+body)?|component|(?:(?:pure|impure)[\t ]+)?function|procedure)[\t ]+\w+(?:[\t ]+of[\t ]+\w+)?",
                               [r"(?i)\w+(?:[\t ]+of[\t ]+\w+)?$"])}),
    (["r"], {"commentExpr": HASH_COMMENT, "function": fn(r"^[\t ]*[\w.]+[\t ]*(?:<-|=)[\t ]*function\b", [r"[\w.]+"])}),
    (["tcl"], {"commentExpr": r"(?-s:^[\t ]*#[^\r\n]*)", "function": fn(r"^[\t ]*proc[\t ]+[\w:]+", [r"[\w:]+$"])}),
    (["matlab"], {"commentExpr": r"(?-s:%[^\r\n]*)", "function": fn(r"^[\t ]*function\b[^\r\n(]*", [r"\w+[\t ]*$", r"\w+"])}),
    (["erlang"], {"commentExpr": r"(?-s:%[^\r\n]*)", "function": fn(r"^[a-z]\w*(?=\()", [])}),
    (["coffeescript"], {"commentExpr": r"(?s:###.*?###)|(?-s:#[^\r\n]*)", "function": fn(r"^[\t ]*[\w.@$]+[\t ]*[:=][\t ]*(?:\([^)]*\)[\t ]*)?[-=]>", [r"[\w.@$]+"])}),
    (["cobol"], {"commentExpr": r"(?-s:^.{6}\*[^\r\n]*)", "function": fn(r"(?im)^[\t ]{0,7}[A-Za-z0-9][\w-]*(?:[\t ]+section)?[\t ]*\.[\t ]*$", [r"[\w-]+(?:[\t ]+section)?"])}),
    (["baanc"], {"commentExpr": r"(?s:/\*.*?\*/)|(?-s:\|[^\r\n]*)", "function": fn(r"(?i)^[\t ]*function\b[^(\r\n]*", [r"\w+[\t ]*$", r"\w+"])}),
    (["sas"], {"commentExpr": r"(?s:/\*.*?\*/)", "function": fn(r"(?i)^[\t ]*%macro[\t ]+\w+", [r"\w+$"])}),
]

out = []
for ids, p in parsers:
    for i in ids:
        q = dict(p); q["id"] = i
        out.append(q)
json.dump(out, open(sys.argv[1], "w"), indent=1, sort_keys=True)
print(f"{len(out)} languages")
