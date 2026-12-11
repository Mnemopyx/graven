# Source layout

Which files live where (the owner asked for a plan, 2026-12-11). Status: **proposed**; stage 1 (sheets) is being built.

## Rules

1. `lib/<name>/` is one Zig module, `graven_<name>`, with `root.zig` as its entry. Its imports go one way only, and a library never imports `apps/`.
2. `apps/<name>/` is one executable, or a set of tools that share one entry.
3. Data a module embeds (CSV, TOML, fonts for tests) lives in that module's own `data/` folder. It never sits in a sibling folder named like a module, as `lib/layout/sheets/` did.
4. An activity (sheet, flow, sketch, canvas …) is split MVC, the way Blender, Godot, Qt and Zed place it (the owner, 2026-12-11: no controller folder):
   - its **model** is a library of its own (`lib/<activity>/`). It holds the data, its style, its edit blocks *and the edits themselves* (`edit.zig`, like Blender's kernel or Zed's model crates), with no dependency on the document or the GUI;
   - the **document** (`lib/doc/`, to be split from `lib/layout`'s `model.zig` and `history.zig`) holds every activity's model, the history and the propagation (`sync.zig`, like Blender's depsgraph: what one activity's change drives in others);
   - its **view** and its input handling (keys and pointer turned into blocks) are `apps/gui/<activity>/`, like Blender's `editors/<area>/` and Godot's editor plugins.
5. A folder holds no more than about 40 files. When it outgrows that, it is split by activity rather than by kind of file.

## Dependency order (lowest first)

`platform`, `config`, `testdata` → `core` (ids, source records) → `colour` → `sheet` → `geom` → `font` → `richtext`, `glyphic`, `keys` → `layout` → `doc` (the document; in `layout` for now) → `project` → `apps/*`.

zparades (`zparades`, `zparades_constraint`, `zparades_sketch`, `zparades_occt`) sits beside `geom`, and any of these may use it.

## lib/

| Folder | Module | Holds |
|---|---|---|
| `lib/platform` | graven_platform | OS differences, per-user folders |
| `lib/config` | graven_config | TOML config |
| `lib/testdata` | graven_testdata | test fonts, extension CSVs for tests |
| `lib/core` *(new)* | graven_core | `ObjectId`, `Source` (where content was imported from): what every model shares |
| `lib/colour` *(new)* | graven_colour | `Color` (sRGB), CSS Color 4 values, Lab, named colours; `data/css-named-colours.csv` (was `lib/layout/colour.zig`, `art.Color`, `lib/layout/sheets/`) |
| `lib/sheet` *(new)* | graven_sheet | the sheet model: `model.zig` (grid, rows, merges, column formats), `style.zig`, `block.zig`, `calc.zig` (formulas over a set of sheets, zliveval), `csv.zig` (table reading), `builtins.zig` (built-in sheets, was `datasheets.zig`) |
| `lib/geom` | graven_geom | geometry over zparades' curves, snapping, MSDF, stroke font |
| `lib/font` | graven_font | faces, outlines, measures |
| `lib/richtext` | graven_richtext | styled-text readers (RTF) |
| `lib/glyphic` | graven_glyphic | the legend engine |
| `lib/keys` | graven_keys | key positions, layouts |
| `lib/layout` | graven_layout | for now the document too (`model.zig`, history); later text layout, placement, fabrication and output only, the document moving to `lib/doc` |
| `lib/fontsearch`, `lib/project` | | as now |
| `lib/brotli`, `lib/hb` | | C headers |

## apps/

| Folder | Holds |
|---|---|
| `apps/cli` | `graven` |
| `apps/fab` | `graven-fab` (OCCT) |
| `apps/fonts` | `graven-fonts`, document font folders |
| `apps/tools` | `ext_pack` and other build tools |
| `apps/gui` | the editor. The proposed later stage splits it by activity: `sheet/` (`sheet_view.zig`), `flow/` (`flow_view`, `flow_edit`), `sketch/` (`sketch_*`), `canvas/` (`canvas_*`, `tracks_edit`, `construction`), `view3d/` (already), `panes/` (`browser_pane`, `ribbon_pane`, `ghost`, `title_bar`, `layouts`), `text/` (`glyphs`, `eq_edit`, `style_props`, `digraphs`), and `main.zig`, `doc.zig`, `actions.zig`, `keymap.zig`, `elements.zig` at the top |

## Stages

1. **Sheets** (now): `lib/core`, `lib/colour` and `lib/sheet` made. `lib/layout/sheet/` and `lib/layout/sheets/` are gone. A block's edits to the sheet are `lib/sheet/edit.zig`; the document side (a row's name, a column from slots, the sync) stays in `Model.applySheetBlock` and `syncSheets` until `lib/doc` exists. `layout.sheet` and the old names in `model.zig` are re-exported, so callers don't change.
2. `lib/doc`: the document (`model.zig`, `history.zig`, the syncs as `sync.zig`) out of `lib/layout`.
3. The same split for flows, then sketches on the canvas (when their MVC work starts).
4. `apps/gui` split into activity folders (pure moves with `scripts/move-decls.py`).
