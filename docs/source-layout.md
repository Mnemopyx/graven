# Source layout

Which files live where (the owner asked for a plan, 2026-12-11). Status: **proposed**; stage 1 (sheets) and `lib/format` are built. Whether the document is `lib/doc` or `lib/file` is open (the owner, 2026-12-11: "we're in transition").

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

`platform`, `config`, `testdata` → `core` (ids, source records) → `colour` → `sheet` → `geom` → `font` → `richtext`, `glyphic`, `keys` → `layout` ⇄ `format` → `doc` (the document; in `layout` for now) → `project` → `apps/*`.

zparades (`zparades`, `zparades_2d`, `zparades_constraint`, `zparades_sketch`, `zparades_occt`) sits beside `geom`, and any of these may use it.

## lib/

| Folder | Module | Holds |
|---|---|---|
| `lib/platform` | graven_platform | OS differences, per-user folders |
| `lib/config` | graven_config | the config (its TOML reader is `lib/format/toml`) |
| `lib/testdata` | graven_testdata | test fonts, extension CSVs for tests |
| `lib/core` *(new)* | graven_core | logical models and their data-agnostic operations only, no dependencies (Mnemopyx, 2026-12-13: understandable and auditable; no layers, styles or properties): `counted_tree.zig` (a content-agnostic counted B+ tree over opaque keys, optional summary, `verify()`), `id.zig` (128-bit random IDs, generated once and kept), each model a folder of `model.zig` (the struct, its reads, its operations as plain functions; views read it directly; a `generation` every change bumps) and `action.zig` (actions as plain data with numbered tags, `apply` giving each change's inverse for undo, `program` the fewest actions re-creating it): `sequence/` (an indexed sequence of IDs), `table/` (two sequences and their crossings, 0-based: content by ID at a cell, spans, ranges, moves; Mnemopyx: "the grid model goes beyond basic grids … this is what becomes table"), `space/` (spaces holding objects by ID in layers, nested, admitting kinds), `facet/` (model facets: plain values by ID, the storage of the spatial, styling … models; their controller and view facets live above core); `codec.zig` (actions to bytes by reflection), `exercise.zig` (the check every model passes: random actions, refusals, replay, program, undo), `address/a1.zig` (A1 text, one addressing scheme over 0-based positions); plus `ObjectId`, `Source`, `FormatInfo` |
| `lib/ui` *(new, 2026-12-15)* | graven_ui | the interface's own models, no GUI (Mnemopyx: MVC for UI as for CAD elements): `track.zig` (tracks of tiles read from a layout file), `live.zig` (the live ribbon sequence, reconfigured in place per view). Views in `apps/gui` (`ribbon_tiles.zig`); control by action in `apps/gui/control/` (Mnemopyx, 2026-12-15: controller files separate from views, grouped by action) |
| `lib/jobs` *(new, 2026-12-23)* | graven_jobs | work off the event thread: lanes, cancelling, drains ([jobs.md](jobs.md)); imports nothing; the only starter of threads |
| `lib/line` *(new, 2026-12-25)* | graven_line | a line edited at a terminal with linenoise's keys, and its history; imports nothing |
| `lib/tools` *(new, 2026-12-23)* | graven_tools | what tools are made with, and each tool ([tools.md](tools.md)); imports layout and jobs, never the GUI |
| `lib/colour` *(new)* | graven_colour | `Color` (sRGB), CSS Color 4 values, Lab, named colours; `data/css-named-colours.csv` (was `lib/layout/colour.zig`, `art.Color`, `lib/layout/sheets/`) |
| `lib/sheet` *(new)* | graven_sheet | the sheet model: `model.zig` (grid, rows, merges, column formats), `style.zig`, `block.zig`, `formula.zig` (formula text read into Castle's tree), `calc.zig` (formulas over a set of sheets, kept as their trees, references by cell ID), `compiled.zig` (run as Wasm by Castle), `direct.zig` (one worked out before its sheets are synced), `values.zig` (values, references and their provider), `book.zig` (the sheets on their grids: formulas' reference provider), `cells/` (the sheets' present grid, axis and references, moved from `lib/core` on 2026-12-13 until sheets move onto the core grid), `builtins.zig` (built-in sheets, was `datasheets.zig`) |
| `lib/geom` | graven_geom | geometry over zparades' curves, snapping, MSDF, stroke font |
| `lib/font` | graven_font | faces, outlines, measures |
| `lib/richtext` | graven_richtext | styled text (its RTF reader is `lib/format/rtf`) |
| `lib/format` | graven_format, graven_format_<id> | every file format Graven reads or writes itself (below) |
| `lib/glyphic` | graven_glyphic | the legend engine |
| `lib/assemblyscript` *(new, 2026-12-22)* | graven_assemblyscript | AssemblyScript's syntax, asc's parser ported (Apache-2.0 parts, `NOTICE.md`); no dependencies |
| `lib/castle` *(new, 2026-12-22)* | graven_castle, graven_castle_wamr | Castle, the AssemblyScript compiler: its public typed tree (`tree.zig`), which front ends make, to IR to Wasm; what formulas call outside Wasm (`host.zig`); its WAMR runner (`wamr.zig`); no dependencies but WAMR for the runner |
| `lib/keys` | graven_keys | key positions, layouts |
| `lib/layout` | graven_layout | for now the document too (`model.zig`, history); later text layout, placement, fabrication and output only, the document moving to `lib/doc` |
| `lib/fontsearch` | | as now |
| `lib/brotli`, `lib/hb` | | C headers |

## lib/format/ (the owner, 2026-12-11)

One folder per file format Graven reads or writes **itself**, not through zparades or OCCT (STEP, glTF and OBJ go through OCCT and are not here). Each folder is a module, `graven_format_<id>`, and its `root.zig` declares `pub const info: core.FormatInfo` (`lib/core`): `id`, `name`, `description`, `extensions` (the first is the default), `media_type`, `reads`, `writes`. `graven_format` (`lib/format/root.zig`) lists them all (`all`, `byId`, `ofPath`), so callers can ask what a format is and find one by a file's extension.

| Folder | Format | Was |
|---|---|---|
| `native/` | Graven's own file (`.gnf`, read and written): records only; OCCT 3D geometry is not stored, zparades re-creates it. `root.zig` (the archive's entries as gom4z trees, values as gom4z value files, `graven dump`), `archive.zig` (the `.gnf` ZIP), `file.zig` (the recovery log: segments, saving, opening, metadata) | `lib/layout/native.zig`, `legacy.zig`, `native_schema.txt`, `schema_main.zig` |
| `export/` | Graven's export file (`.gxf`): the records plus full 3D geometry, so it can be read without zparades or Graven. **Not built yet**: `info` and the intent only (`README.md`) | new |
| `svg/` | SVG: `read.zig` (figures), `write.zig` (output) | `lib/layout/svg.zig`, `output.zig` |
| `threemf/` | 3MF: `write.zig` (multi-colour parts), `read.zig` (meshes as 3D references) | `lib/layout/threemf.zig`, part of `meshfile.zig` |
| `stl/` | STL, read (ASCII and binary) | part of `lib/layout/meshfile.zig` |
| `gerber/` | Gerber X2 + Excellon (PCB panels), written | `lib/layout/gerber.zig` |
| `csv/` | CSV tables, read and written | `lib/sheet/csv.zig` |
| `rtf/` | RTF, read into styled text | `lib/richtext/rtf.zig` |
| `toml/` | TOML, read (`toml.zig` stays dependency-free: the build script imports it) | `lib/config/toml.zig` |

Formats use `layout` (the model they read and write) and `layout` imports some of them back; Zig allows the cycle between modules. The old names stay as re-exports (`layout.native`, `layout.svg`, `layout.output`, `layout.threemf`, `layout.gerber`, `sheet.csv`, `richtext.rtf`, `config.toml`), and `lib/layout/meshfile.zig` picks STL or 3MF by extension, its triangle mesh now `geom.TriMesh`. The native file's log (checkpoint, segments, trailers: writing, appending, metadata, opening) is `native/file.zig` (moved from `history.zig`, the owner 2026-12-11); `history.zig` keeps the op log and undo, and re-exports the file's names.

## apps/

| Folder | Holds |
|---|---|
| `apps/cli` | `graven` |
| `apps/fab` | `graven-fab` (OCCT) |
| `apps/fonts` | `graven-fonts`, document font folders |
| `apps/tools` | `ext_pack` and other build tools |
| `apps/gui` | the editor. The proposed later stage splits it by activity: `sheet/` (done 2026-12-12, the owner: each viewport type gets a directory: view, formula_bar, select, edit, properties, files, links, ribbon, and `root.zig` naming what other files use), `flow/` (done 2026-12-12: view, styles, props, caret, edit, cases, and `root.zig`), `sketch/` (done 2026-12-12: one file per operation, docs/sketch-editor-review.md), `canvas/` (done 2026-12-12: one file per operation, its code out of main.zig; see the code map in CLAUDE.md), `settings/` (done 2026-12-12: view, controls, prefs, ext_manager, `root.zig`), `view3d/` (already), `panes/` (`browser_pane`, `ribbon_pane`, `ghost`, `title_bar`, `layouts`), `text/` (`glyphs`, `eq_edit`, `style_props`, `digraphs`), and `main.zig`, `doc.zig`, `actions.zig`, `keymap.zig`, `elements.zig` at the top |

## Stages

1. **Sheets** (now): `lib/core`, `lib/colour` and `lib/sheet` made. `lib/layout/sheet/` and `lib/layout/sheets/` are gone. A block's edits to the sheet are `lib/sheet/edit.zig`; the document side (a row's name, a column from slots, the sync) stays in `Model.applySheetBlock` and `syncSheets` until `lib/doc` exists. `layout.sheet` and the old names in `model.zig` are re-exported, so callers don't change.
2. `lib/doc`: the document (`model.zig`, `history.zig`, the syncs as `sync.zig`) out of `lib/layout`.
3. The same split for flows, then sketches on the canvas (when their MVC work starts).
4. `apps/gui` split into activity folders (pure moves with `scripts/move-decls.py`).
