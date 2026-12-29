#!/usr/bin/env python3
"""Check the English overlay (apps/gui/i18n/en-001.toml) against the interface.

Lists (1) US spellings in interface string literals with no en-001 entry
covering them, and (2) en-001 keys that no longer occur in the source.
Exit status 1 if either list is non-empty. Run from the repository root.
"""
import re, sys, glob, tomllib

US = r"\b(colou?r(?:s|ed|ing)?|center(?:s|ed|ing|line|lines)?|license[ds]?|gr[a]y|meters?|millimeters?|centimeters?|catalog(?:s|ue)?|behavior|favorite|analyz\w*|organiz\w*|recogniz\w*|optimiz\w*)\b"
us_re = re.compile(US.replace("colou?r", "color").replace("catalog(?:s|ue)?", "catalogs?"), re.I)
skip = {"apps/gui/harness_test.zig", "apps/gui/i18n.zig", "apps/gui/desktop.zig", "apps/gui/ext_icon_rules.zig", "apps/gui/inspector.zig"}
files = [f for f in glob.glob("apps/gui/**/*.zig", recursive=True) if f not in skip and not f.endswith("_test.zig")]
# What the tools ask and say.
files += [f for f in glob.glob("lib/tools/**/*.zig", recursive=True) if not f.endswith("_test.zig")]

with open("apps/gui/i18n/en-001.toml", "rb") as fh:
    cat = tomllib.load(fh)
ids = cat.get("ids", {})
texts = cat.get("texts", {})

def unzig(t):
    t = re.sub(r"\\u\{([0-9a-fA-F]+)\}", lambda m: chr(int(m.group(1), 16)), t)
    return t.replace("\\n", "\n").replace('\\"', '"').replace("\\\\", "\\")


src = {f: open(f, encoding="utf-8").read() for f in files}
lit = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
uncovered = []
for f, s in src.items():
    for n, line in enumerate(s.splitlines(), 1):
        if line.lstrip().startswith("//"):
            continue
        rid = re.search(r'\.id = "([^"]+)"', line) if f.endswith("elements.zig") else None
        for m in lit.finditer(line):
            t = unzig(m.group(1))
            if not us_re.search(t) or " " not in t and "." in t:
                continue  # ids such as fill.color are keys, not text
            if '.name = "' + m.group(1) + '"' in line and '.label' in line:
                continue  # a setting's value
            if rid and (ids.get(rid.group(1)) or ids.get(rid.group(1) + ":tip")) and (
                    'label = "' + m.group(1) in line and rid.group(1) in ids
                    or 'tip = "' + m.group(1) in line and rid.group(1) + ":tip" in ids
                    or 'tip_alt = "' + m.group(1) in line and rid.group(1) + ":tip-alt" in ids):
                continue
            if t in texts:
                continue
            uncovered.append(f"{f}:{n}: {t}")
everything = unzig("\n".join(src.values()))
stale = [k for k in texts if k not in everything]
stale += [k for k in ids if k.split(":")[0] not in everything and k != "motd.builtin"]

for u in uncovered:
    print("no en-001 entry:", u)
for k in stale:
    print("stale en-001 key:", k)
sys.exit(1 if uncovered or stale else 0)
