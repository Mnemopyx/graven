#!/usr/bin/env python3
"""What draws a sketch or a canvas takes its colours by name, from
sketch/colours.zig and canvas/colours.zig.

Lists drawing in apps/gui/sketch and apps/gui/canvas that uses the window's
palette (`app.colors`) or a literal colour instead. Exit status 1 when
there is any.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent / "apps/gui"
# The window's widgets, not the sketch's drawing: they keep the window's.
WIDGETS = {"strip.zig", "properties.zig", "ribbon.zig", "colours.zig", "theme.zig", "layers.zig", "handlers.zig"}
# The window's ground and its rulers, which follow the desktop.
WINDOW = r"app\.colors\.(?!desk\b|ruler\b|ruler_ink\b|edge\b)"
found = 0
for f in sorted([*ROOT.glob("sketch/*.zig"), *ROOT.glob("canvas/*.zig")]):
    if f.name in WIDGETS:
        continue
    for n, line in enumerate(f.read_text().splitlines(), 1):
        code = line.split("//")[0]
        if "dvui.label(" in code or "in_sketch" in code:
            continue
        if re.search(WINDOW + r"|\.\{ \.r = 0x", code):
            print(f"{f.parent.name}/{f.name}:{n}: {line.strip()}")
            found += 1
sys.exit(1 if found else 0)
