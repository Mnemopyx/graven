#!/usr/bin/env python3
"""Every menu bar item is an action (Mnemopyx, 2026-12-20: plan phase 1).

The menu bar (apps/gui/title_bar.zig, `fn menu`) may draw items only
through `menuAction`, which runs a keymap action, so each command has one
definition that a ribbon tile, a pop-up, a key or command search can share.
A `tmenuE` / `tmenu` / `tmenuNamed` there is allowed only to open a
submenu. Prints each offending line and exits 1; silent means pass.
"""
import re, sys, pathlib

src = pathlib.Path(__file__).resolve().parent.parent / "apps/gui/title_bar.zig"
text = src.read_text()
start = text.index("\nfn menu() ")
# The function ends at the first line that is a lone closing brace.
end = text.index("\n}\n", start)
bad = []
for n, line in enumerate(text[start:end].splitlines(), text[:start].count("\n") + 2):
    if re.search(r"\b(tmenuE|tmenu|tmenuNamed|dvui\.menuItem(Label)?)\(", line) and ".submenu = true" not in line:
        bad.append(f"{src.name}:{n}: menu item without an action: {line.strip()}")
for b in bad:
    print(b)
sys.exit(1 if bad else 0)
