#!/usr/bin/env python3
"""Writes Resources/Completion/python.json: Python keywords and built-in functions with their call signatures,
taken from the running Python's own introspection (signatures only, no documentation text).

Usage: python3 -I scripts/make-completion.py Resources/Completion/python.json
"""
import builtins, inspect, json, keyword, sys

# Our own signatures for built-ins whose introspection gives none (facts about the call, written here).
FALLBACK = {
    "print": ["*objects", "sep=' '", "end='\\n'", "file=None", "flush=False"], "max": ["iterable_or_first", "*rest", "key=None", "default=None"],
    "min": ["iterable_or_first", "*rest", "key=None", "default=None"], "range": ["start_or_stop", "stop=None", "step=1"],
    "iter": ["obj", "sentinel=None"], "next": ["iterator", "default=None"], "getattr": ["obj", "name", "default=None"],
    "dict": ["mapping_or_iterable=None", "**kwargs"], "int": ["x=0", "base=10"], "str": ["obj=''", "encoding=None", "errors=None"],
    "bytes": ["source=b''", "encoding=None", "errors=None"], "list": ["iterable=()"], "tuple": ["iterable=()"], "set": ["iterable=()"],
    "open": ["file", "mode='r'", "buffering=-1", "encoding=None", "errors=None", "newline=None", "closefd=True", "opener=None"],
    "sorted": ["iterable", "key=None", "reverse=False"], "enumerate": ["iterable", "start=0"], "zip": ["*iterables"],
    "map": ["function", "*iterables"], "filter": ["function", "iterable"], "super": ["type=None", "obj=None"],
    "type": ["obj_or_name", "bases=None", "namespace=None"], "slice": ["start_or_stop", "stop=None", "step=None"],
    "float": ["x=0.0"], "bool": ["x=False"], "complex": ["real=0", "imag=0"], "frozenset": ["iterable=()"],
    "bytearray": ["source=b''", "encoding=None", "errors=None"], "property": ["fget=None", "fset=None", "fdel=None", "doc=None"],
    "reversed": ["sequence"], "object": [], "vars": ["obj=None"], "dir": ["obj=None"],
}

entries = [{"name": k, "isFunction": False, "overloads": []} for k in keyword.kwlist if not k.startswith("_")]
for name in sorted(dir(builtins)):
    if name.startswith('_'):
        continue
    obj = getattr(builtins, name)
    if not callable(obj):
        entries.append({"name": name, "isFunction": False, "overloads": []})
        continue
    params = []
    try:
        sig = inspect.signature(obj)
        params = [str(p) for p in sig.parameters.values() if p.name != 'self']
        ok = True
    except (ValueError, TypeError):
        ok = name in FALLBACK
        params = FALLBACK.get(name, [])
    entries.append({"name": name, "isFunction": True,
                    "overloads": [{"returns": "", "params": params, "description": ""}] if ok else []})

json.dump({"ignoreCase": False, "startFunc": "(", "stopFunc": ")", "separator": ",", "extraWordChars": "",
           "entries": entries}, open(sys.argv[1], 'w'), indent=1, sort_keys=True)
print(len(entries), "entries,", sum(1 for e in entries if e["overloads"]), "with call tips")
