#!/usr/bin/env python3
"""Check that what holds text is sized by it (apps/gui/fitted.zig).

Lists, in apps/gui: text entries not made by fitted.entry (DVUI's own is as
tall as a line of the body font, whatever font it is in); lines of text given
a rectangle where they are drawn (fitted.label). Exit status 1 if there are
any. What is cut all the same is found as the app runs: clipped.zig.
"""
import glob, os, re, sys

base = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "apps/gui")
found = 0
for p in sorted(glob.glob(base + "/**/*.zig", recursive=True)):
    name = os.path.relpath(p, base)
    if name in ("fitted.zig", "inspector.zig") or name.endswith("_test.zig"):
        continue
    for n, line in enumerate(open(p, encoding="utf-8"), 1):
        if line.lstrip().startswith("//"):
            continue
        for pattern, what in (
            (r"dvui\.textEntry\(", "a text entry of DVUI's: fitted.entry"),
            (r"dvui\.label(NoFmt)?\(.*\.rect = ", "a line of text in a rectangle: fitted.label"),
        ):
            if re.search(pattern, line):
                print(f"apps/gui/{name}:{n}: {what}")
                found = 1
sys.exit(found)
