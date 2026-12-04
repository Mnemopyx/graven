# What gets saved where

How Graven decides what is saved together, what is saved separately, and in which formats: what was decided, when and by whom, what is built, and what is still open. Written 2026-12-04, from `docs/status.md`, the project memory, the code on `ui-dev` (90a79b7) and the example projects. Decisions are the owner's unless marked as a proposal.

## Why this came up

The owner opened an example from the repository, made a new sketch that had nothing to do with the example, and did not save. The example's file changed on disk anyway. That is what pushed the move to several open files (2026-11-28), and it is still possible today, for the reason under "Autosave" below: autosave writes into the document's own file.

## The layers, from outside in

| What | File | Format | Holds |
|---|---|---|---|
| Project | `graven-project.toml` at the root of a project folder | TOML | Metadata, the list of parts, the files that go with them, links to files kept elsewhere |
| Part | `<name>.graven` | Graven's native binary format | One document: its spaces (canvas, sketches), objects, styles, sheets, plans, image bytes, undo history, its views |
| Project files | Anywhere in the folder (`fonts/`, `images/`, `keycaps/` …) | As they come (OTF/TTF, PNG/JPEG, STEP, licence texts) | Listed in the project file with role, SHA-256 and licence |
| Linked files | Not in the project; fetched into `<cache>/links/<sha256>/<name>` | As they come | Fonts and other files that cannot or should not be shipped |
| Exports | Wherever asked; a plan's go in a folder beside the part | SVG, 3MF, STEP (PDF planned) | What machines and services take; never read back as the design |
| Settings | Per-user config folders (`appDir(.config)`, `appDir(.machine)`) | TOML | Shared settings, this machine's settings (recent files, autosave interval, pane layouts) |

## Project and parts (decided 2026-11-28, built)

- **One instance holds several parts**, each its own `.graven` file with its own object tree, undo, autosave, selection and fonts. Split tabs can show different parts side by side. There is no implicit canvas: a new part asks whether to start with a canvas or a sketch.
- **The top level is the project**: a folder with `graven-project.toml` (agreed as "seems reasonable"). Named tables: `[project]` (name, description, authors, licence, version), `[parts.<key>]` (file, description), `[files.<key>]` (path, role, sha256, licence), `[links.<key>]` (uri, role, sha256, licence, note). Unknown keys are kept, so a hand-edited file survives a round trip.
- **One project is open per window.** A `.graven` opened alone opens in the project whose folder it is in, or in an untitled project held in memory until Save project gives it a folder.
- **Project metadata is saved with the project**, not in the parts: the home page writes it at once when the project has a folder.
- **Save project** writes each open part that has no file of its own (or was *loaded*, that is, copied in) to `<project>/parts/<key>.graven`, saves any other part that has changes where it already is, then writes the project file listing every part by its path relative to the folder. **Refer to a part** lists a part where it is, outside the folder if need be.
- Not built: assemblies of parts; missing or mismatched links as Checks entries; editing a file's or link's role and licence on the home page.

## Fonts: by name, never embedded (built)

- A document names a font by family and style, never by file (`model.FontName`), so it opens alike on any machine that has the font.
- Lookup order for a part: a `fonts/` folder beside it, then `<project>/fonts`, the folders of the project's font files, the cache folders of its fetched font links, then `$GRAVEN_FONTS` or `fonts/`, then installed fonts (`apps/fonts/folders.zig`; the CLI uses the same order).
- A font the project may ship goes in its folder as a project file (the PC keyboard's Inter Medium and its OFL text). A font that should not be shipped is a link, by URI and SHA-256 (the HP-15C's STIX Two). A link without a hash is pinned to whatever is fetched first, and the project file is rewritten.
- Font embedding permissions are indexed by the font search, but nothing embeds a font in a `.graven` or in an export's source. SVG exports carry outlines, not fonts.

## Images: embedded in the part (built 2026-11-30)

- Raster images (PNG or JPEG) are kept in the `.graven` as their original bytes: reference images placed on a space (`Space.images`), and the document's image library that image fills paint with (`Model.image_files`, each with the URI it came from).
- The hex-tiles example also keeps the same six PNGs in `images/`, listed as project files. So its images are stored twice: about 450 KB of its 500 KB part is image bytes. See open question 4.

## 3D models: linked, never embedded (decided 2026-12-01)

- The owner: STEP only to start, and the file is a project file or a link, **never embedded**. A 3D reference (`Model.references3d`) stores a path relative to the part's folder (or absolute), its up axis and colour; the mesh is made again from the file each time it is opened. References are read-only; only their placement and face bindings change.
- The PC keyboard's DSA keycaps live in `keycaps/dsa/` and are listed as project files with their MIT licence.

## Other data copied into the part

- Built-in sheets (fastener sizes, colour catalogues) are **copied into the document** when used, so a part does not change when Graven's tables do. A copied built-in sheet is read-only, with **Make an editable copy** (2026-11-28). This is a precedent for the read-only proposal below.
- Process profiles, materials and manufacturing plans are saved in the part.
- Imported text records its source on the flow (URI, SHA-256, time); imported sheets do the same.

## The `.graven` format and undo (built)

- A checkpoint (the document encoded at a point) followed by an operation log. Undo history is kept in the file, so undo still works after reopening.
- A save normally **appends a segment** (the steps since the last write, then a trailer with checksums); it writes the whole file only when it has to (Save as, or a file changed elsewhere), beside it first and renamed over it, so there is never half a file.
- Past a history limit the oldest steps are folded into the checkpoint and can no longer be undone. `graven compact` folds them on demand; `graven dump` shows the document (`--log` adds the segments and steps).
- **The part's views** (tabs, splits, zoom, Browser folds) are written into the file with every save and autosave. When several parts share a window, only that part's own views are meant to be written; that is noted as not yet built.

## Autosave, recovery and other writers (built)

- Every `files.autosave_minutes` (default 2, 0 turns it off, maximum 30), if anything changed, the steps since the last write are **appended to the document's own file**, marked as unsaved. The status line says "Autosaved at … (unsaved until you save)".
- On opening a file whose tail holds unsaved steps, Graven offers **Keep them, Discard them, Not now**. Discarding opens the file as last saved and keeps the file as it was as `<name> (backup <time>).graven`.
- Closing without saving drops the autosaved steps from the file, so they are not offered back later.
- Before every write the file is read again. If another run (or anything else) changed it, nothing is written and the user chooses **Load theirs, Overwrite with mine, Save mine as…**. Overwriting keeps a backup copy first.
- A part with no file yet (untitled) is not autosaved.
- **Consequence:** an autosave changes the file's bytes even though the saved state has not changed. That is what happened to the example. In a git checkout it shows as a modified file; in an install folder it would change the shipped example. The unsaved steps are discarded if the user later closes without saving, but a crash, a kill, or a commit in between keeps them.

## Exports (built, except PDF)

- **SVG**: from the GUI and from `graven export <part> out.svg`. Text is outlined. `--drawing <name>` writes one drawing's ink only, strokes as centrelines (or `--outline-strokes`).
- **3MF**: `graven export <part> out.3mf`, one part per colour (or per colour and height band); a part in several pieces gives one object per piece (2026-12-02).
- **Manufacturing plans**: `graven export --plan <name> <part> [folder]` writes each part's print as 3MF and an SVG per cutting or engraving operation, into the folder given or `<part> <plan>` beside the part.
- **STEP**: through OCCT, `graven-fab <part> <out.step>` (`--plan` for a plan's parts).
- **PDF**: decided as the print-shop format (PDF/X-4, CMYK with an output intent, 3 mm bleed, die lines as named spot colours: `docs/production-focus.md`, 2026-11-30); not built.
- Exports are outputs only. Nothing reads them back as the design, and the project file does not list them.

## Several open files (decided 2026-11-28, built)

- Parts, not windows, are the unit: each open part is parked (`Parked` in `apps/gui/main.zig`) and swapped in when its view is drawn or chosen. Undo, autosave and file state are per part.
- File › New part (Ctrl+N), Close part (Ctrl+Shift+W), Open part (O on the start page), Open project (P), Save project. Ctrl+S saves the active part only.
- Recent files (up to nine, parts and project files) are kept in this machine's config as `files.recent`.

## Open issues

### From turning the samples into projects (ui-dev 90a79b7)

1. **Parts at the root versus `parts/`.** Each example keeps its part at the project's root (`examples/hp15c/hp15c.graven`), but Save project writes a new or loaded part to `<project>/parts/`. Opening and saving the examples works, because a part that already has a file is saved where it is. But a new part added to an example lands in `parts/`, so the folder ends up mixed. Either the examples move to `parts/`, or Save project puts new parts at the root (or beside the project's existing parts).
2. **`examples/eurorack/eddy.graven` is 4.7 MB, even compacted.** Measured with `graven dump`: almost all of it is the panel's placed copy of the ink art ("Eddy panel figure1"), whose sine stroke is stored as its outline, 55,962 straight segments (the figure itself is small). A stroke flattened into an outline is derived geometry. Storing the stroke's path and its width, caps and joins, and making the outline when the part is opened, would bring the file down to tens of kilobytes. The fix belongs wherever placed art copies a figure's shapes.

### Proposal: read-only files (the owner, 2026-12-04; not decided, not built)

> Ability to specify config in the file that makes it read-only. Upon load, the user is notified that the file is read-only and that, although in-memory changes are allowed, auto-save is disabled until the file is save-as a different, non-read-only filename.

Notes for deciding it:
- Where the flag lives: in the `.graven` (travels with the part when copied), in `graven-project.toml` (one switch for a whole example project, readable without opening the part), or both. A Save as to a new name would have to clear the flag in the copy.
- It fits the existing pattern for read-only built-in sheets, which allow edits only through Make an editable copy.
- Ctrl+S on a read-only part would go to Save as. Closing it with changes would ask, as now.
- It fixes the examples, but not the general problem that autosave writes into the user's own file between saves (question 2 below).

### Questions for the owner

1. **Read-only files**: adopt the proposal, and where does the flag go (part, project file, or both)?
2. **Where autosave writes**: keep appending unsaved steps to the document's own file (one file, recoverable anywhere the file goes), or write them to a recovery file beside it or in the user's cache folder, so the document's file changes only on Save? The second would have prevented the example being changed, read-only or not.
3. **Where a project's parts go**: at the project's root, as the examples have them, or in `parts/`, as Save project writes them?
4. **Images**: keep embedding image bytes in the part (self-contained, but duplicated when they are also project files), or link them as project files the way 3D models are?
5. **Views in the part file**: keep writing tabs, zoom and folds into the `.graven` on every save, or keep them per user beside it, so looking around does not change a shared file?
6. **Where exports go by default**: beside the part (as plans do now), or an `exports/` (or `out/`) folder in the project that version control can ignore?
