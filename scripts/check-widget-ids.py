#!/usr/bin/env python3
"""Lists GUI helpers at risk of duplicate DVUI widget ids.

A widget's id comes from its @src() and its id_extra. A helper that makes
widgets with its own @src() and takes their id_extra from a number its
callers pick (`.id_extra = n`, n a parameter) gives every call the same
@src(), so two callers picking the same number collide ("duplicate widget
id"). Such a helper should derive id_extra from its unique name instead
(`title_bar.nameId(name, arg)`), as menuAction, keyButton, keyIcon and
ribbonButton do. Exit status 1 when any is found outside the allowed list.

    python3 scripts/check-widget-ids.py
"""
import glob
import os
import re
import sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
# Helpers checked by hand: their number is a view's, leaf's or item's own
# index or ID (unique by construction), not one picked per call site.
# Checked 2026-12-11; a new one needs the same check before it is added.
allowed = {
    # a view's, leaf's, pane's or list item's own index or ID
    "extensionView", "viewNode", "dividerGrip", "dividerMenu", "viewLeaf", "pageControl", "canvas",
    "manufactureView", "view", "sheetView", "familyRow", "drawRow", "useCaseCard", "canvasDepth",
    "weightBox", "fileRow", "begin", "tab", "sideStrip", "panelMargins", "sectionIcon", "extensionRow",
    "bedEditor", "imposeEditor", "operationEditor", "stampShape", "valueEditor", "statusSegment", "chip",
    # one per properties section, callers' numbers apart
    "borderProps", "layerChoice", "styleChoice",
    # checked 2026-12-18: a list item's index (the start cards, Settings'
    # style rows), one caller whose number comes from the element's name
    # (a ribbon tile's tooltip), one caller per page (the work folder's rows)
    "workspaceCard", "styleRow", "tooltip", "rows",
    # a sheet view's index (one formula bar and context menu per view)
    "formulaBar", "contextMenu",
    # checked 2026-12-27: a table's column, a pull-down's column and item,
    # a view's index (one timeline a view)
    "cell", "drawColumn", "drawItem", "timeline",
}
found = []
for p in sorted(glob.glob(os.path.join(root, "apps", "gui", "**", "*.zig"), recursive=True)):
    s = open(p, encoding="utf-8").read()
    for m in re.finditer(r"\n\s*(?:pub )?fn (\w+)\(([^)]*)\)[^{]*\{", s):
        params = {x.split(":")[0].replace("comptime", "").strip() for x in m.group(2).split(",") if ":" in x}
        i, d = m.end(), 1
        while d and i < len(s):
            d += {"{": 1, "}": -1}.get(s[i], 0)
            i += 1
        body = s[m.end():i]
        # Ids from the caller's own place (`src`) are its to keep apart.
        if "@src()" not in body or "std.builtin.SourceLocation" in m.group(2):
            continue
        hits = set(re.findall(r"\.id_extra = (\w+)\b(?! *[-+*^|(])", body)) & params
        if hits and m.group(1) not in allowed:
            found.append(f"{os.path.relpath(p, root)}: {m.group(1)} takes id_extra from parameter {', '.join(sorted(hits))}")
for f in found:
    print(f)
sys.exit(1 if found else 0)
