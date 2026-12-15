# Perceptual contrast review

Mnemopyx, 2026-12-15: "When setting colors for glyphs against a solid background, apply a perceptual assessment of contrast and flag combinations that don't pass to a log that is readable through MCP."

- **Measure** (`lib/colour/contrast.zig`): APCA Lc (SAPC 0.0.98G-4g constants; tests check APCA's reference values). What a pair needs follows APCA's simple levels by em size in CSS px (1/96 in), bold as 1.5x: Lc 90 under 18 px, 75 to 24, 60 to 36, 45 above; `spot` text (labels, legends, UI) 15 lower, never under 30; non-text marks 15.
- **Where it is applied:**
  - Tiles' text on the solid fill under its centre (`place.zig` `lowContrast`, `groundAt`): issue `low_contrast` (front and back faces; `back` set for a back). Text with no colour is taken as black, as SVG draws it. Weight is not known yet: taken as regular.
  - The GUI: those issues become problems (Choose the tile…), and the interface's own text colours (`chrome.zig`, both schemes) are assessed at the theme's body size when the theme is applied (`apps/gui/contrast_review.zig`).
- **Log:** the GUI writes failures to `contrast-review.json` in the state folder (`$XDG_STATE_HOME/graven`, or `$GRAVEN_CONTRAST_LOG`) whenever it changes.
- **MCP:** `graven mcp` (stdio). Tools `contrast_check {text, background, size_px | cap_height_mm, bold, use}` and `contrast_review {document?}` (the GUI's log, and a document assessed now); resource `graven://contrast-review`. `.mcp.json` at the repo root registers it for Claude Code (after `zig build`). `graven contrast <document>` prints the same document review as JSON.
