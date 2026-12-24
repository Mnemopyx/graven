#!/usr/bin/env python3
"""What draws a sketch takes its colours by name from sketch/colours.zig.

Lists drawing in apps/gui/sketch that uses the canvas's or the window's
palette (`app.colors`) or a literal colour instead. Exit status 1 when
there is any.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent / "apps/gui/sketch"
# The window's widgets, not the sketch's drawing: they keep the window's.
WIDGETS = {"strip.zig", "properties.zig", "ribbon.zig", "colours.zig"}
found = 0
for f in sorted(ROOT.glob("*.zig")):
    if f.name in WIDGETS:
        continue
    for n, line in enumerate(f.read_text().splitlines(), 1):
        code = line.split("//")[0]
        if "dvui.label(" in code or "in_sketch" in code:
            continue
        if f.name == "on_canvas.zig" and "haloPath" in code:
            continue  # A sketch chosen on a canvas: the canvas's selection.
        if re.search(r"app\.colors\.|\.\{ \.r = 0x", code):
            print(f"{f.name}:{n}: {line.strip()}")
            found += 1
sys.exit(1 if found else 0)
