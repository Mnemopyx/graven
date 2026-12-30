#!/usr/bin/env python3
"""Every menu bar command has another way in (Mnemopyx, 2026-12-30: the
menu bar goes, so nothing may be reachable only from it).

For each action the menu bar runs (`menuAction(..., kact("x"), ...)` in
apps/gui/title_bar.zig), one of these must reach it too:
  a key bound to it (apps/gui/keymap.zig: `.action = "x"`);
  a ribbon or title-bar tile (apps/gui/ribbons/default.toml: a track
    entry, a tile's variants, or a registry button whose `.action` it is);
  the pop-up at the pointer (apps/gui/pointer_menu.zig) or a thing's
    verbs (apps/gui/verbs.zig);
  the Import or Export key's lists (apps/gui/ribbon_pane.zig);
  a place named in `elsewhere` below, with why.
Command search reaches every action, so it does not count. Prints each
command with no other way in and exits 1; silent means pass.
"""
import re, sys, pathlib

root = pathlib.Path(__file__).resolve().parent.parent
gui = root / "apps/gui"
read = lambda p: (gui / p).read_text()

# Reached another way that this script cannot see, and why.
elsewhere = {
    "file.quit": "the window's close button",
    "file.example-hp15c": "the start screen's Examples",
    "file.example-pc-keyboard": "the start screen's Examples",
    "file.new-sheet": "the Browser's Sheets row: New sheet (sheets.new-sheet)",
    "file.new-plan": "the Browser's Plans row: Add a plan (plans.add-a-plan)",
    "tools.developer-mode": "Settings, Developer",
    "view.grid": "the ribbon's Layers panel (the grid is a view layer)",
    "panes.layout-next": "Settings, Panes: the pane layout chosen",
    "panes.toggle-auto": "each pane's tab at the window's edge",
}

title = read("title_bar.zig")
start = title.index("\nfn menu() ")
end = title.index("\n}\n", start)
menu_actions = sorted(set(re.findall(r'menuAction\([^;]*?kact\("([^"]+)"\)', title[start:end])))

keymap = read("keymap.zig")
keyed = set(re.findall(r'\.action = "([^"]+)"', keymap))

toml = read("ribbons/default.toml")
tiles = set(re.findall(r'"([a-z0-9][a-z0-9.\-]*)"', toml))
elements = read("elements.zig")
# A registry button's id is the tile's; its `.action` is what it runs.
button_action = dict(re.findall(r'\.id = "([^"]+)"[^\n]*?\.action = "([^"]+)"', elements))
tile_actions = set(tiles) | {button_action[t] for t in tiles if t in button_action}

# A registry button with an `.action`, drawn in Settings.
settings = "".join(p.read_text() for p in (gui / "settings").glob("*.zig"))
tile_actions |= {a for i, a in button_action.items() if f'"{i}"' in settings}

others = read("pointer_menu.zig") + read("verbs.zig") + read("ribbon_pane.zig")
listed = set(re.findall(r'"([a-z0-9][a-z0-9.\-]*)"', others))

bad = []
for a in menu_actions:
    if a in keyed or a in tile_actions or a in listed or a in elsewhere:
        continue
    bad.append(f"title_bar.zig: menu command {a} has no other way in (a key, a tile, the pointer's pop-up)")
for b in bad:
    print(b)
sys.exit(1 if bad else 0)
