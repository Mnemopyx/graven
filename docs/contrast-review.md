# Perceptual contrast review

Mnemopyx, 2026-12-15: "When setting colors for glyphs against a solid background, apply a perceptual assessment of contrast and flag combinations that don't pass to a log that is readable through MCP."

- **Measure** (`lib/colour/contrast.zig`): APCA Lc (SAPC 0.0.98G-4g constants; tests check APCA's reference values). What a pair needs follows APCA's simple levels by em size in CSS px (1/96 in), bold as 1.5x: Lc 90 under 18 px, 75 to 24, 60 to 36, 45 above; `spot` text (labels, legends, UI) 15 lower, never under 30; non-text marks 15.
- **Where it is applied:**
  - Tiles' text on the solid fill under its centre (`place.zig` `lowContrast`, `groundAt`): issue `low_contrast` (front and back faces; `back` set for a back). Text with no colour is taken as black, as SVG draws it. Weight is not known yet: taken as regular.
  - The GUI: those issues become problems (Choose the tile…), and the interface's own text colours (`chrome.zig`, both schemes) are assessed at the theme's body size when the theme is applied (`apps/gui/contrast_review.zig`).
  - What is really drawn, whatever its colours come from: the audit, below.
- **Log:** the GUI writes failures to `contrast-review.json` in the state folder (`$XDG_STATE_HOME/graven`, or `$GRAVEN_CONTRAST_LOG`) whenever it changes.
- **MCP:** `graven mcp` (stdio). Tools `contrast_check {text, background, size_px | cap_height_mm, bold, use}` and `contrast_review {document?}` (the GUI's log, and a document assessed now); resource `graven://contrast-review`. `.mcp.json` at the repo root registers it for Claude Code (after `zig build`). `graven contrast <document>` prints the same document review as JSON.

## The audit: every element as drawn

Mnemopyx, 2026-12-30: "the new undo/redo icons are barely visible against the dark UI background. There must be a way to audit all visual elements for sufficient human-perceived visual contrast."

```sh
zig build gui-build
python3 scripts/contrast-audit.py                          # 13 scenes, light and dark: about 80 s
python3 scripts/contrast-audit.py --scheme dark --scene sheet
```

It needs no list of elements or colours, so a new one is covered as soon as a scene shows it. The GUI, run with `GRAVEN_CONTRAST_AUDIT=folder` (`apps/gui/contrast_audit.zig`), records one frame's drawing and draws it into a texture in layers, reading the pixels back after each. Every piece of text, icon, mark and line is then compared with the pixels it covered (`lib/colour/visibility.zig`): opacity, gradients and thin strokes count as they came out. The script lists what fails, by element, and frames each on a picture of its scene (`marked.png`). It exits 1 when anything fails.

| Drawn | Needs (APCA Lc) | Drawn faint (cannot be used now) |
|---|---|---|
| Text | 60 | 30 |
| Icon | 45 | 30 |
| Small mark (a dot, an underline) | 30 | 15 |
| Border, hairline | 15, counted only | |

These are APCA's published floors, lower than what `needed` asks of a pair of theme colours by size: they say "people cannot see this", not "this could read better". An icon also fails when a fifth of it cannot be told from its ground (a dark arrow beside a white page), or when more than 45 % of it is drawn over. What was looked at and accepted is in the script (`ACCEPTED`), each with why. Drawings (a canvas, a sketch, a plan) are left out: their colours are the document's; `--views` takes them in.

**When something fails**, use the shared values rather than a number: `chrome_muted`, `words.ink(.quiet)`, `words.ink(.faint)`, `chrome.quiet()` and `chrome.faint()` (opacities, one per scheme: light on dark needs more), `Scheme.warning` and `Scheme.wrong`. Icons take the scheme's colours from the icon file: after adding one to `scripts/icons.py`, run its `build` as well as `svg` (an icon in only one of them is logged as an error, which fails the GUI tests).

Not covered: states no scene shows (hover, pressed, an open menu, a dialog). Add a scene to `SCENES` for them.
