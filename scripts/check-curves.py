#!/usr/bin/env python3
"""Check that every curve the GUI draws is made into straight pieces by
apps/gui/curves.zig, as close as the screen shows (Mnemopyx, 2026-12-30),
never within a number of millimetres or by a number of pieces.

What is not for the screen says so in a comment on its line or the one
before, holding "not drawn". Prints each line of apps/gui that does
otherwise; exit status 1 if there are any. Run from anywhere.
"""
import glob, os, re, sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
rules = [
    (r"\.flatten\(|\barc\.steps\(|\bar\.steps\(", "flattened to a tolerance of its own: curves.run or curves.ring"),
    (r"\.at\(@as\(f(32|64), @floatFromInt\(", "a curve in a fixed number of pieces: curves.run"),
    (r"@cos\((t|a)\).*@sin\((t|a)\)", "a circle in a fixed number of pieces: curves.circle, or an arc given to curves.run"),
]
found = []
base = os.path.join(root, "apps/gui")
for p in sorted(glob.glob(base + "/**/*.zig", recursive=True)):
    if p.endswith("_test.zig") or os.path.basename(p) == "curves.zig":
        continue
    before = ""
    for n, line in enumerate(open(p, encoding="utf-8"), 1):
        if not line.lstrip().startswith("//") and "not drawn" not in line + before:
            for rx, what in rules:
                if re.search(rx, line):
                    found.append(f"{os.path.relpath(p, root)}:{n}: {what}: {line.strip()[:100]}")
        before = line
for f in found:
    print(f)
sys.exit(1 if found else 0)
