# What gets saved where

> **2026-12-17 (Mnemopyx: remove every unused path):** folder projects are gone: no `graven-project.toml`, no project page, project files or links, no projects folder. One `.gnf` per running Graven holds everything it needs (images and STEP embedded, or linked beside it); exports go beside the document. The sections on projects below are history.

How Graven decides what is saved together, what is saved separately, and in which formats: what was decided, when and by whom, what is built, and what is still open. Written 2026-12-04 and updated the same day with the owner's answers, from `docs/status.md`, the project memory, the code on `ui-dev` (90a79b7) and the example projects. Decisions are the owner's unless marked as a proposal.

## Why this came up

The owner opened an example from the repository, made a new sketch that had nothing to do with the example, and did not save. The example's file changed on disk anyway. That is what pushed the move to several open files (2026-11-28), Autosave writes into the document's own file, so any opened file can change between saves. The owner kept that (a hidden recovery file is worse on remote file systems) and made the examples **read-only** instead (below).

## The layers, from outside in

| What | File | Format | Holds |
|---|---|---|---|
| Project | `graven-project.toml` at the root of a project folder | TOML | Metadata, the list of parts, the files that go with them, links to files kept elsewhere |
| Part | `<name>.gnf` | Graven's native binary format | One document: its spaces (canvas, sketches), objects, styles, sheets, plans, image bytes, undo history, its views |
| Project files | Anywhere in the folder (`fonts/`, `images/`, `keycaps/` …) | As they come (OTF/TTF, PNG/JPEG, STEP, licence texts) | Listed in the project file with role, SHA-256 and licence |
| Linked files | Not in the project; fetched into `<cache>/links/<sha256>/<name>` | As they come | Fonts and other files that cannot or should not be shipped |
| Exports | Wherever asked; a plan's go in a folder beside the part | SVG, 3MF, STEP (PDF planned) | What machines and services take; never read back as the design |
| Settings | Per-user config folders (`appDir(.config)`, `appDir(.machine)`) | TOML | Shared settings, this machine's settings (recent files, autosave interval, pane layouts) |

## Project and parts (decided 2026-11-28, built)

- **One instance holds several parts**, each its own `.gnf` file with its own object tree, undo, autosave, selection and fonts. Split tabs can show different parts side by side. There is no implicit canvas: a new part asks whether to start with a canvas or a sketch.
- **The top level is the project**: a folder with `graven-project.toml` (agreed as "seems reasonable"). Named tables: `[project]` (name, description, authors, licence, version), `[parts.<key>]` (file, description), `[files.<key>]` (path, role, sha256, licence), `[links.<key>]` (uri, role, sha256, licence, note). Unknown keys are kept, so a hand-edited file survives a round trip.
- **One project is open per window.** A `.gnf` opened alone opens in the project whose folder it is in, or in an untitled project held in memory until Save project gives it a folder.
- **Project metadata is saved with the project**, not in the parts: the home page writes it at once when the project has a folder.
- **Parts sit at the project's root** (the owner, 2026-12-04), beside `graven-project.toml`. **Save project** writes each open part that has no file of its own (or was *loaded*, that is, copied in) to `<project>/<key>.gnf` (with " 2", " 3" … when that name is taken), saves any other part that has changes where it already is, then writes the project file listing every part by its path relative to the folder. A read-only part is listed but never written; the status line counts any with changes. **Refer to a part** lists a part where it is, outside the folder if need be.
- Not built: assemblies of parts; missing or mismatched links as Checks entries; editing a file's or link's role and licence on the home page.

## Fonts: by name, never embedded (built)

- A document names a font by family and style, never by file (`model.FontName`), so it opens alike on any machine that has the font.
- Lookup order for a part: a `fonts/` folder beside it, then `<project>/fonts`, the folders of the project's font files, the cache folders of its fetched font links, then `$GRAVEN_FONTS` or `fonts/`, then installed fonts (`apps/fonts/folders.zig`; the CLI uses the same order).
- A font the project may ship goes in its folder as a project file (the PC keyboard's Inter Medium and its OFL text). A font that should not be shipped is a link, by URI and SHA-256 (the HP-15C's STIX Two). A link without a hash is pinned to whatever is fetched first, and the project file is rewritten.
- Font embedding permissions are indexed by the font search, but nothing embeds a font in a `.gnf` or in an export's source. SVG exports carry outlines, not fonts.

## Images: embedded outside a project, linked inside one (decided and built 2026-12-04)

The owner: a single file someone can use without unpacking is worth having, and a folder of assets lets files be swapped with ordinary tools, which could be dangerous. So both, by where the part is:

- **A part in no project embeds its images**: reference images placed on a space (`Space.images`) and the image library image fills paint with (`Model.image_files`) keep their original PNG or JPEG bytes in the `.gnf`.
- **A part in a project links them**, by path (relative to the part's folder) and SHA-256, as 3D models are linked. Their bytes are not written into the part (`forSaving`); they are read from the file when the part opens, kept for the run by hash (`lib/layout/linked.zig`), and taken back from there after undo. An image imported or placed in a project is linked; one from outside the project's folder is copied into `<project>/images/` first. Each is listed in the project's files (role image, SHA-256). Save project links a part's embedded images the same way: written into `images/` (a file with the same bytes is reused), then linked, one step each.
- **A swapped or missing file is never used silently.** On opening, each linked image whose file is missing or no longer matches its hash is left out (its fills show their flat tint; it is not made), and a notice lists them: "Hills (images/Hills.png): changed since it was linked, not used". **Use the files as they are now** takes the changed files as they stand (their hashes renewed, a step); **OK** leaves them out. The CLI prints the same as warnings.
- An example opened as an untitled copy (File › Examples) embeds its images, being in no project.
- `graven link-images <part>` links a part's embedded images from an `images/` folder beside it. Bytes already in its undo history stay until `graven compact`.
- The examples are standalone parts again (the owner, 2026-12-04: parts, not projects, each read-only in the file), so the hex-tiles example embeds its six terrain images (the sample's sources in `examples/terrain/`).
- Not yet: switching one image between linked and embedded by hand; missing images as entries in Checks.

## 3D models: linked, never embedded (decided 2026-12-01)

- The owner: STEP only to start, and the file is a project file or a link, **never embedded**. A 3D reference (`Model.references3d`) stores a path relative to the part's folder (or absolute), its up axis and colour; the mesh is made again from the file each time it is opened. References are read-only; only their placement and face bindings change.
- The PC keyboard's DSA keycaps live in `keycaps/dsa/` and are listed as project files with their MIT licence.

## Other data copied into the part

- Built-in sheets (fastener sizes, colour catalogues) are **copied into the document** when used, so a part does not change when Graven's tables do. A copied built-in sheet is read-only, with **Make an editable copy** (2026-11-28). This is a precedent for the read-only proposal below.
- Process profiles, materials and manufacturing plans are saved in the part.
- Imported text records its source on the flow (URI, SHA-256, time); imported sheets do the same.

## The `.gnf` format and undo (built)

> 2026-12-17: superseded for documents, which are ZIP archives with no history (below). The segment form here survives only as the recovery log's content, always written whole (no appended segments).

- A checkpoint (the document encoded at a point) followed by an operation log. Undo history is kept in the file, so undo still works after reopening.
- A save normally **appends a segment** (the steps since the last write, then a trailer with checksums); it writes the whole file only when it has to (Save as, or a file changed elsewhere), beside it first and renamed over it, so there is never half a file.
- Past a history limit the oldest steps are folded into the checkpoint and can no longer be undone. `graven compact` folds them on demand; `graven dump` shows the document (`--log` adds the segments and steps).
- **The part's views** (tabs, splits, zoom, Browser folds) are written into the file with every save and autosave. The owner, 2026-12-04: kept as it is, and noted in the blueprint to revisit (saved and scripted views may become part of a future tutorial interface). When several parts share a window, only that part's own views are meant to be written; that is noted as not yet built.

## Direction: the save file as an action program (2026-12-10, to refine)

The owner, 2026-12-10. This is a direction to refine, not a final design or anything built. A saved part becomes the minimal list of actions that regenerates its scene. OCCT's 3D results then count as derived data, like layout and meshes: rebuilt on open, never stored.

- **The ops are the actions Graven already logs.** Undo already records these actions, and they are tagged by effect for extension and MCP permission scopes (domain protection is coming). They are the saved vocabulary, so there is no second vocabulary and no raw OCCT calls. A pad, pocket or sweep is saved as that action with its inputs.
- **Parameterized objects are the precedent.** Macro and library objects already store the values they were made from, plus the type info needed to invoke their builder. The action program extends that model to the whole document.
- **Two logs.** The undo log is fine-grained and per session, with every drag step in it. The saved program is the minimal op list, roughly a feature list with parameters. Flattening means answering "how would we generate the current scene minimally if starting fresh?". An edit such as a new pad depth changes that entry in place instead of appending one.
- **References by provenance, not index.** An op names a face or edge by where it came from, such as "top face of pad 2" or "edge made from sketch line L4", never "face 7". An upstream edit that renumbers faces then breaks nothing. The topology library's provenance IDs are the hook.
- **The file is independent of memory layout and kernel.** The format changes only when what an action means changes. In-memory structures, call layers and bindings can change underneath it. The OCCT version is pinned in the file.
- **Structured data comes from running the program.** Exports (STEP, 3MF, SVG) and any snapshot representation are made by instantiating the actions. They are outputs, never the source.
- **The reverse direction starts naive.** Imported or other structured data becomes actions by generating one literal build call per element. Recognising higher-level operations (a pad, a pattern) comes later.
- **2D may stay as actions; 3D is external geometry.** Graven's UI is immediate mode, so 2D can stay stored as actions that are evaluated when needed (memoized by input hash) rather than as retained data structures. Imported 3D and 3D that OCCT generates are both an "external geometry" reference on the Zig side: a handle, the action and provenance that produced it, and a mesh cache. OCCT owns the B-rep.
- **Display follows the same model** (the owner, 2026-12-10, a direction recorded in the blueprint under the glyph atlas). The UI is immediate mode over GPU data retained in one cache keyed by content hash plus a zoom band, shared by glyph bitmaps (built), 2D tessellations and 3D meshes. Vector results are cached per region that shares a natural group and frame of reference (tile prototype, sketch, panel, glyph run), so panning, moving and instancing reuse them through transforms. The sort is the indivisible unit of bitmap caching.
- **The geometric layer lives in the core library.** The format is still called Graven's file format. The code that integrates 2D and 3D becomes a new library (the z-named topology library, zparades, its own repository since 2026-12-10): Graven's geometric core, with a hard dependency on OCCT for 3D and none on Graven. Its geometric actions, their replay and its external-geometry references live there. Graven's format layers its own actions (pages, flows, UI) on top. The core's builder is block-oriented (the owner, 2026-12-10): calls record ops into a `topo.Block` (zparades' `block.zig`) and return typed lazy refs, so the recorded block is the geometric part of the saved program. Its op records need stable op ids (not positions), references by provenance, arguments as plain data, a version per op kind, and an input hash per op.

Trade-offs:

- **The vocabulary is the format.** Each action needs a version, and a change in what an action means needs a migration of saved programs. Breaking changes are allowed until 1.0 (`file-format` policy, 2026-12-07).
- **Opening replays the program.** OCCT-heavy parts cost time on open, so results are cached by a hash of each op's inputs. The cache is never saved in the part.
- **Determinism.** The same program must give the same result across OCCT versions and platforms. Each new OCCT version is tested by rebuilding the examples and comparing them. Extension features already have to be deterministic.
- **Stage 1 built (2026-12-16, the owner chose it): entries are action programs.** Each model entry of a `.gnf` archive is a program (`lib/format/native/program.zig`: magic `GNP\x01`, then actions, each named by a hash of its name, with a version of its own and its arguments). For now each entry is one literal make action, `make.document` or `make.<list>` (`make_version` 1), carrying the object's fields as the reflection writes them; opening runs every entry's program in order (`native.decodeParts`, `runAction`), and an unknown action or a newer version is refused. The archive's layout version is 2; version-1 archives are not read (pre-1.0), and the four examples were written again (dumps identical, keyboard SVG byte-identical). Release build, open and save together: HP-15C 18 ms (17 before), PC keyboard 97 ms (97). Next stages: sheets as their core table's program, Part Design features as zparades block programs with results cached by input hash, then each kind's own fewest actions as it moves onto `lib/core`.
- **Stage 2 built (2026-12-16, "Proceed."): a sheet is its own program.** A sheet's entry is `sheet.make` (the sheet with its cells left out: grid, formats, merges, style, kept ranges, facets), then its cells' table as the core table's own fewest actions (`core.table.Actions.program`: rows, columns, each content placed), each a `sheet.table` action written by `core.codec`, then each content's cell, `sheet.cell` (ID and cell), in reading order (`native.sheetProgram`, `runSheetAction`; all version 1). Replay applies the table's actions through `Actions.apply`, the same path undo uses. Archive layout version 3; version-2 archives are not read, and the examples were written again (dumps identical, keyboard SVG byte-identical; the HP-15C sheet is 317 actions). Release build, open and save together: HP-15C about 20 ms, PC keyboard about 86 ms.
- **Stage 3 built (2026-12-16, "Proceed."): Part Design results cached by input hash.** A part's features stay saved as what they are (its fabrication layers and the sketches they take): those are its program, and the block of zparades operations recorded from them (`layout.fab.program`) is derived, so it is not saved. What changed is replay: zparades' blocks take a `Cache` (zparades 566c40b), and a solid operation whose input hash it keeps is not run again, wherever it stands in the program; the faces a cached solid carries keep their names, held by their making operations' hashes and placed under those operations in the block asking. OCCT's `ResultCache` keeps the solids (shared handles, least recently used dropped past 8192); the GUI's 3D builds use one for the session (`mesh_jobs.part_results`), and part meshes are kept by the solid's hash too (`view3d.part_meshes`), since meshing cost more than building. The Part Design sample (one panel, 280 solids): a rebuild after undo or redo went from about 1.2 s to about 0.1 s (Debug build).
- **Stage 4, first step (2026-12-16): sheets wholly on the core table.** Only sheets sit on `lib/core` models so far; their merges and the ranges formulas keep were still lists beside the table. Both are now the table's own spans and ranges (`LegendSheet.mergeList`, `eachMerge`, `addMerge`, `dropMerge`, `keptRanges`, `keepRange`), so they follow rows and columns by the table's rules (a merge whose first row is removed goes on from the next, as Excel's; a cut through part of a merge splits it), undo carries them in `CellsFile`, and the save writes them as the table's `span` and `range` actions with the rest of its program. Files from before have them put in the table on opening (`upgradeSpans`). Which kind moves onto `lib/core` next is the owner's choice (asked 2026-12-16).
- **Stage 4, second step (2026-12-16, Mnemopyx chose "Core ID beside ObjectId"): core IDs on the document's objects.** Spaces, their layers and every object a space holds (canvas tables, tile regions, guides, sketch insets, generated objects, projections, reference planes, images, figure placements, insets, grids, groups) and panels carry `uid`, a 128-bit `core.Id` beside their `ObjectId`. `Model.giveIds` gives one to each that has none (or a copy's duplicate) after every action, under the history's ID source, so undo and redo give the same IDs back and the save keeps them; files from before get them on opening. Core models will key on these; `ObjectId` retires kind by kind. Next: spaces and layers onto core `Spaces`.
- **Stage 4, third step (2026-12-16): the document's spaces on core `Spaces`, as a mirror.** `Model.logic` (`core.Spaces(LogicKind)`, the kind being the `Space` list an object comes from, or `panels`) holds every space by its core ID, its layers in order (bottom first) and every object and panel on its layer (none of its own: the base layer). `Model.syncLogic` makes it again from the document after every action and on opening; it is never saved. Still to do: layer and membership edits as core `Spaces` actions with the document's lists made from the store, then the save writing the space's program in place of the `layers` lists and the objects' `layer` fields.
- **Stage 4, fourth step (2026-12-16): layer order and membership saved as core data.** `Model.logic` (`LogicStore`) is saved, written as `LogicFile` (each space by core ID, its layers in order, each with its members and their kinds), made fresh before every write (`native.freshLogic`). The objects' `layer` fields are no longer written (`unsaved`); on opening, the layer order and every object's layer come from it (`layersFromLogic`). Files from before have each object's layer read from its old field (`old_layer`, `layersFromOld`). That conversion, like every other one, goes once the move onto `lib/core` is complete (Mnemopyx, 2026-12-16). Next: layer edits as core `Spaces` actions and readers moved off the fields.
- **Stage 4, fifth step (2026-12-16): core `Spaces` the authority for layers.** `syncLogic` no longer rebuilds the store: what it has keeps its place and layer, and the objects' `layer` fields are made from it; new spaces, layers and objects are added (an object on the layer its field names), gone ones taken out. Layer moves (`moveLayer`) and putting an object on a layer (`setPanelLayer`, `setImage`, `setFigurePlace`) change the store (`putOnLayer`). The store lives in the model's arena. Readers still use the fields.
- **Stage 4, sixth step (2026-12-16): the store the only record of an object's layer.** The `layer` fields are gone from panels, images, figure placements, insets, sketch views and placed models; readers ask `Model.layerOf` / `panelLayer`, actions that make an object call `Model.admit`, `layerUsed` asks the store (any kind, unknown ones too), placed models change layer with `setPlacedModelLayer`. Older files' `layer` fields are read as `old_layer` and put on the store after `syncLogic` (conversion).
- **Lock-in trap.** Importing into Graven becomes easy, but other software can't read an action program, so getting Graven files out becomes hard. To consider: an opt-in save or export mode that embeds the final evaluated geometry (3D as STEP, 2D as flat paths) beside the program. It would be marked derived and stamped with its input hash, and Graven ignores it and rebuilds on open. It is a deliberate exception to "derived data is never saved".
- **File names (decided, the owner 2026-12-11).** `.gnf` (Graven native format, `lib/format/native`, magic `GNF\r\n\x1a\n\x01`) is the native file; `.graven` files are no longer read (support dropped before 1.0) and the examples were written again as `.gnf`. `.gxf` (Graven export format, `lib/format/export`) holds embedded geometry; not built yet. The `.gxf` extension is already used, by Geosoft's grid exchange format and by SMPTE's GXF video format. One shape for the export: a plain zip container like 3MF, holding the actions, STEP, SVG and a manifest.
- **Saved state and history are separate (the owner, 2026-12-16; settles the earlier open point).** A save the user asks for writes the current state, with no history, as actions in the file. The recovery log, kept on this computer, holds every action since that save. There is no conflict between them.

## Autosave, recovery and other writers (built)

- Every `files.autosave_minutes` (default 2, 0 turns it off, maximum 30), if anything changed, the steps since the last write are **appended to the document's own file**, marked as unsaved. The status line says "Autosaved at … (unsaved until you save)".
- On opening a file whose tail holds unsaved steps, Graven offers **Keep them, Discard them, Not now**. Discarding opens the file as last saved and keeps the file as it was as `<name> (backup <time>).gnf`.
- Closing without saving drops the autosaved steps from the file, so they are not offered back later.
- Before every write the file is read again. If another run (or anything else) changed it, nothing is written and the user chooses **Load theirs, Overwrite with mine, Save mine as…**. Overwriting keeps a backup copy first.
- A part with no file yet (untitled) is not autosaved.
- **Consequence:** an autosave changes the file's bytes even though the saved state has not changed. That is what happened to the example. The owner (2026-12-04): keep autosaving into the document, and write no file the user is not told about (no hidden recovery file: remote file systems among the reasons). Files that must not change are marked read-only.

## Read-only files (decided and built 2026-12-04)

- The owner's proposal, adopted: the flag lives in the `.gnf` file. It is written with each segment (`Segment.read_only`) and read from the last intact one (`History.read_only`), so it needs no change to the model.
- On opening, a notice says the file is read-only: changes are allowed in memory, nothing is written to its file, and autosave is off until it is saved under another name. **OK** (Enter, Esc) dismisses it; **Save as…** asks for the name at once. Opening a project with several read-only parts gives one notice ("… and 2 more are read-only").
- The title shows "(read-only)". Save (Ctrl+S) goes to Save as, which offers `<name> copy.gnf` beside it. Writing over the read-only file itself is refused. The copy written under another name is writable, and autosave works on it again. Save project lists a read-only part but never writes it.
- `graven read-only on|off <file>` sets or clears the flag (the file written whole, its history and views kept). `graven dump` prints `read_only: true` first.
- The four example parts are read-only. Opening an example from File › Examples (or `GRAVEN_SAMPLE`) still makes an untitled, writable copy.

## Exports (built, except PDF)

- **SVG**: from the GUI and from `graven export <part> out.svg`. Text is outlined. `--drawing <name>` writes one drawing's ink only, strokes as centrelines (or `--outline-strokes`).
- **3MF**: `graven export <part> out.3mf`, one part per colour (or per colour and height band); a part in several pieces gives one object per piece (2026-12-02).
- **Manufacturing plans**: `graven export --plan <name> <part> [folder]` (and the plan's "Write files" in the GUI) writes each part's print as 3MF and an SVG per cutting or engraving operation, into the folder given or a `<part> <plan>` folder where exports go (below).
- **STEP**: through OCCT, `graven-fab <part> <out.step>` (`--plan` for a plan's parts).
- **PDF**: decided as the print-shop format (PDF/X-4, CMYK with an output intent, 3 mm bleed, die lines as named spot colours: `docs/production-focus.md`, 2026-11-30); not built.
- **Where exports go** (the owner, 2026-12-04; built): in a project, its `exports/` folder (made on the first export); a part in no project, beside the part file. The GUI's export prompts start there; the CLI's plan folder too (`graven export --plan` finds the project by its `graven-project.toml` above the part).
- Exports are outputs only. Nothing reads them back as the design, and the project file does not list them.

## Every part is in a project (decided and built 2026-12-05)

The owner, 2026-12-05: new work is always a project; a part may be self-contained (one file to share) and is then brought into a project; Graven never edits other formats in place (import and export only); one project is open per running Graven.

- **New work makes a project at once.** New project (M on the start screen, Ctrl+N with none open), a use-case card or an example makes a folder in the projects folder (`files.projects_folder` in the config, `~/` the home folder; else `Documents/Graven` in the home folder, or `Graven` there with no Documents; `GRAVEN_PROJECTS` for a run), named after it (" 2" … when taken), writes its `graven-project.toml`, and writes the first part into it straight away, so autosave covers it from the start. A use case's starter and an example are copied in under their own names (`eurorack.gnf`, `dial-or-gauge-face.gnf`).
- **No part without a project.** Opening a part (Open, a recent file, the command line) with no project open: a part inside a project's folder opens that project, as before; any other asks "… needs a project": **Make a project for it** (Enter: a new project named after the file) or **Open a project…** (the project chosen, then the part brought into it), or Cancel.
- **Brought in, not edited in place.** A part from outside the open project's folder is copied into it: its images linked from `images/`, its 3D references copied into `references/` (a STEP file a self-contained part carries written out there), the fonts in a `fonts/` folder beside it copied into the project's `fonts/`, all listed in the project file; the copy starts its own history (so nothing embedded stays in it) and is writable even when the file opened was read-only. The file opened is left as it was. **Refer to a part** (the home page) still lists a part where it is.
- **Self-contained parts.** File › Export self-contained part… writes the current part as one `.gnf` to share (to the project's `exports/`): its images and the STEP files of its 3D references in it (`Reference3d.data`, `sha256`), fonts still named, no undo history. A part in a project never keeps STEP bytes. Where a part carries them, Graven reads them from `<cache>/parts3d/<sha256>.step`.
- **One project per running Graven.** Opening another project closes the open one's parts (each with unsaved changes asked about), then opens it.
- Not built: offering to delete a project folder never saved by hand; a lock note so two runs cannot open the same project; the keycaps' licence file brought in with their STEP files; the CLI reading embedded STEP. The GUI's tests (and `GRAVEN_SAMPLE`) still open parts in an untitled project held in memory.

## Several open files (decided 2026-11-28, built)

- Parts, not windows, are the unit: each open part is parked (`Parked` in `apps/gui/main.zig`) and swapped in when its view is drawn or chosen. Undo, autosave and file state are per part.
- File › New part (Ctrl+N), Close part (Ctrl+Shift+W), Open part (O on the start page), Open project (P), Save project. Ctrl+S saves the active part only.
- Recent files (up to nine, parts and project files) are kept in this machine's config as `files.recent`.

## Open issues

1. **View state** in the part file: kept; to revisit with saved and scripted views (blueprint).
2. **The save file as an action program** (direction, 2026-12-10, above): to refine before any build.

### Settled on 2026-12-04

| Question | The owner's answer | State |
|---|---|---|
| Read-only files: adopt, and where the flag goes | In `.gnf` files | Built; the examples are read-only |
| Autosave into the document, or a recovery file | Into the document; no files the user is not told about | As before |
| Parts at the root or in `parts/` | Project root | Built |
| Images embedded or linked | Embedded in a part in no project, linked (path, SHA-256) in a project; a swapped file flagged | Built; the hex-tiles example (standalone) embeds its images |
| Views in the part file | Keep; revisit for saved and scripted views | Blueprint item |
| Where exports go | `exports/` in a project, beside the part otherwise | Built |
| `eddy.gnf` at 4.7 MB | Fixed in another thread: a placement's shapes are made again on reading, not stored (ui-dev 44b36f5) | Now 60 KB |
