#!/usr/bin/env python3
"""Check that what the GUI draws of a drawing is worked out in screen
coordinates and cut to the view before it goes to the renderer (Mnemopyx,
2026-12-30): lines through apps/gui/in_view.zig, never DVUI's own paths
between places a view gave (`toPx`, `skPx`), which are f32 and may be far
off the screen.

A mark of the screen's own size at such a place is fine: it is not a line
between two of them. What is right as it is says so in a comment on its line
or the one before, holding "on the screen". Prints each line that does
otherwise; exit status 1 if there are any. Run from anywhere.
"""
import glob, os, re, sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
base = os.path.join(root, "apps/gui")
place = re.compile(r"\b(?:const|var) (\w+)[^=]*= [^;]*\b(?:toPx|skPx)\(")
into = re.compile(r"\b(\w+)(?:\[[^\]]*\]|\.\*) = [^;]*\b(?:toPx|skPx)\(")
points = re.compile(r"(?:Path\.(?:stroke|fillConvex)|\.addPoint)\((.*)")
found = []
for p in sorted(glob.glob(base + "/**/*.zig", recursive=True)):
    name = os.path.basename(p)
    if name.endswith("_test.zig") or name == "in_view.zig":
        continue
    given, before = set(), ""
    for n, line in enumerate(open(p, encoding="utf-8"), 1):
        if re.match(r"\s*(pub )?(inline )?fn ", line):
            given = set()
        code = "" if line.lstrip().startswith("//") else line
        for rx in (place, into):
            m = rx.search(code)
            if m:
                given.add(m.group(1))
        m = points.search(code)
        if m and "curves.circle(" not in code and "on the screen" not in line + before:
            arg = re.split(r"\}, \.\{ \.thickness|\}, \.\{ \.color", m.group(1))[0]
            names = set(re.findall(r"(?<![.\w])(\w+)(?!\w*\s*[.(])", arg))
            if re.search(r"\b(toPx|skPx)\(", arg) or names & given:
                found.append(f"{os.path.relpath(p, root)}:{n}: drawn between a view's f32 places: in_view.stroke, or curves.run: {line.strip()[:110]}")
        before = line
for f in found:
    print(f)
sys.exit(1 if found else 0)
