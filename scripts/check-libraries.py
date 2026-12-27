#!/usr/bin/env python3
"""Check that the GUI reaches the libraries the way they are meant to be.

What differs between systems is asked of lib/platform, and OCCT is reached
through graven_occt3d (bridge/occt/view3d.zig), not through the extensions'
host. Prints each line of apps/gui that does otherwise; exit status 1 if
there are any. Run from anywhere.
"""
import glob, os, re, sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
rules = [
    (r"builtin\.os\b|std\.c\.getenv|\bextern \"", "a system's own: lib/platform"),
    (r"geometry\.zparades_occt|@import\(\"zparades_occt\"\)", "OCCT: graven_occt3d (bridge/occt/view3d.zig)"),
]
found = []
base = os.path.join(root, "apps/gui")
for p in sorted(glob.glob(base + "/**/*.zig", recursive=True)):
    if p.endswith("_test.zig"):
        continue
    for n, line in enumerate(open(p, encoding="utf-8"), 1):
        if line.lstrip().startswith("//"):
            continue
        for rx, what in rules:
            if re.search(rx, line):
                found.append(f"{os.path.relpath(p, root)}:{n}: {what}: {line.strip()[:100]}")
for f in found:
    print(f)
sys.exit(1 if found else 0)
