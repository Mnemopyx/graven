# Graven's data model

What Graven's documents are made of, model by model: what each holds, what it is for, how it is saved, and which features rest on it. Mnemopyx (2026-12-16): "We must maintain clear documentation of our data model to make sure it provides feature coverage. For the spaces we define now, it will be important to maintain compatibility into the future."

Keep this file in step with the code. A change to a model, to its saved form, or to what a feature rests on changes this file in the same commit.

## Layers of the model

| Layer | Where | Knows |
|---|---|---|
| Logical models (core) | `lib/core/` (`graven_core`, no Graven dependencies) | Identity, order, containment, crossing. No sizes, places, units or looks. |
| Model facets | `lib/core/facet/` storage; the meaning is defined above core | Values attached to logical objects by ID: spatial (placement), styling, later behavioural. |
| Graven's document | `lib/layout/model.zig` (`Model`), `lib/sheet/` | Everything not yet on core, plus the kinds of object and what they mean. |
| Saved form | `lib/format/native/` (`.gnf` archive, `docs/saving.md`) | Each entry is a program of actions; derived data is never saved. |

Graven changes core models only through their actions (`action.zig` in each model's folder). Each action gives its inverse (for undo) and each model gives the shortest program that re-creates it (for saving).

## Core models

### Id (`lib/core/id.zig`)
128 random bits from the system's secure source. An Id is made once, by the action that creates the thing it names, and recorded with that action. Replay, undo and loading reuse the recorded Id and never make one. An Id is never derived from a counter or seed. Only things referred to for longer than one edit get an Id; everything else is named by its index.

### Counted tree (`lib/core/counted_tree.zig`)
A B+ tree of opaque u32 handles, where every node counts the keys under it. Finding the key at a position, the position of a key, and inserting or removing anywhere are all O(log n). An optional per-key summary (a size, a width) gives O(log n) running totals (`prefix`, `seek`). It knows nothing of what it holds.

### Sequence (`lib/core/sequence/`)
Members in order, each named by an Id and by its current index. It is built on the counted tree plus an Id ↔ handle map. Actions: insert, remove, move.
- **Used by:** layer order and layer members (inside Spaces), each axis of a table.
- **Used by:** a flow's track order (`Flow.order`, a `TrackOrder`: a `Sequence(void)` of the tracks' core Ids, saved as their list; the only record of a flow's tracks, read with `Flow.trackCount` / `trackAt` / `trackIndex` / `trackIds` (an in-order iterator over the sequence's B+ tree, O(n) a pass); tracks gone are dropped from it on opening). Every track has a core Id, panels' tracks too. A flow's content order (`Flow.content`, an `IdOrder` of its items' core Ids, `Item.uid`): a tile's sequence number is its place among the tiles in it. Items get their Id when they first appear in a flow (a copy sharing one gets its own); `syncFlowContent` (end of `syncLogic`) keeps the order in step with `Flow.items`, which are saved as the items' records, and on opening `itemsInOrder` puts them in the saved order. A prototype's tile flows carry no Ids.
- **Planned:** workbooks (sheets in order), pages in an article, tiles in a track.

### Table (`lib/core/table/`)
Two sequences (rows and columns) and what lies where they cross.
- A cell has no Id: it is the pair (row Id, column Id).
- Content placed in a cell has an Id.
- A span is a merge, kept on its top-left cell.
- A range is two corners, or whole rows or columns, given by their tracks.

**Used by:** sheets (`LegendSheet.cells`), including merges and kept ranges. **Planned:** the cells-and-tiles shared grid.

### Spaces (`lib/core/space/`): stable from 2026-12-16
A store of spaces. Each space has:
- **admits**, the set of object kinds it accepts. This is policy, given when the space is made.
- **layers**, a sequence of layer Ids, bottom first.

Each **layer** belongs to one space and holds its **members** as a sequence of object Ids. Each **object** is in exactly one layer and has one kind. An object may itself be a space (nesting), and a space may never contain itself.

Layers are part of a space, not a concept of their own: a layer is an ordered partition of one space's contents (Mnemopyx's question, 2026-12-16). A layer's look (visibility, lock, opacity, blend, output, hidden tags: `LayerLook`) is a core facet keyed by the layer's Id (`LogicStore.looks`, a `Facet(LayerLook)`), saved with the layer in `LogicFile` (`look`), read through `Model.layerLook` and changed only by the `setLayer` action. Its name is core text (`LogicStore.names`).

Proposed and awaiting Mnemopyx: every space has at least one layer (its base layer, made with the space, never removed), and how many layers a space may have is policy beside admission (one for a sketch's own space or a flow's galley).

**In Graven:** `Model.logic` is a `LogicStore` holding `Spaces(LogicKind)`. It is the authority for layer order and for which layer each object is on.
- `LogicKind` is the `Space` list an object comes from (`regions`, `tables`, `grids`, `groups`, `generated`, `projections`, `ref_planes`, `views`, `images`, `figure_places`, `sketch_views`, `guides`, `models`), or `panels`. A new tag goes last (`models` came after `panels`), since files of 16 Dec wrote kinds by number.
- Placed 3D models (`PlacedModel`, `Space.models`, Mnemopyx 2026-12-16): a `Reference3d` (STEP, or STL/3MF; the Browser's "3D models") placed in a space by its footprint's centre (`at`) and a turn about the up axis; it stands on the space's plane. Read-only: actions `addPlacedModel`, `setPlacedModel` (place, turn, name, layer), `removePlacedModel`; a reference with placements can't be removed. `foot` keeps its footprint's size as last read, only for its extent (`bounds`), so an older Graven draws its turned footprint's box. Drawn from above in 2D (shaded mesh), as its mesh in a canvas's 3D view.
- An object's layer is kept in the store alone: objects have no `layer` field. `Model.layerOf(space, uid)` (`panelLayer` for panels) reads it; an action that makes an object puts it on its layer with `Model.admit`.
- `Model.syncLogic` runs after every action. It adds what is new (on the base layer, unless `admit` placed it) and removes what is gone.
- The order of `Space.layers` is derived from the store.
- Edits go through it: `moveLayer`, and `putOnLayer` from `setPanelLayer`, `setImage`, `setFigurePlace`.
- Raster images (`Image` placed in a space, `ImageFile` for image fills) keep their file's bytes and its `ImageFormat` (png, jpeg, bmp, gif, tga, psd, pnm, pic: what DVUI's decoder reads; saved by name). `addImage` takes the bytes, their format, their pixel size and the bounding box they fill (Mnemopyx, 2026-12-16). What a file says of itself is read from its bytes when shown, never saved: `graven_format_image.properties` gives the properties every image has (format, pixels, bit depth, colour, resolution in file, colour profile, frames, file size) and those its format embeds (PNG text chunks, gamma, time; JPEG JFIF, EXIF, XMP, comments, coding; GIF frames, loops, comments; BMP header and compression; TGA type and origin; PSD mode, layers, EXIF; PNM maxval and comments; PIC comment), shown in Properties.
- Code that reads an object's layer still reads the fields; moving those readers onto the store is next.

**Saved** as `LogicFile`, in the document entry:

```
spaces: [ { id, layers: [ { id, members: [ { id, kind } ] } ] } ]
```

Spaces are sorted by Id, layers bottom first, and members in order. `kind` is written as its tag name.

### Graven Object Model (gom4z): type information, 2026-12-19

Mnemopyx (2026-12-19): a run-time type system for Zig, opt-in, single inheritance. Its own library since 2026-12-19: [gom4z](https://github.com/Mnemopyx/gom4z) (moved out of `lib/core/typed/` with its history; design in its `docs/design.md`), MIT as Zig's runtime is. Graven depends on it by commit (`build.zig.zon`, module `gom4z`, imported by `graven_layout`); to work on both at once, `zig build --fork=../gom4z`; to re-pin, `git archive` the gom4z commit into an empty folder and `zig fetch` it, as for zparades (`docs/zparades.md`). What follows describes gom4z as Graven uses it. One type table (`Registry`): every known type has an `Info` at its `TypeId` (index) with name, scope, size, alignment, `holds_refs` (the pointer map: walks skip values that cannot hold a reference) and a `Kind`: void, bool, int, float, enum (names and values), struct (fields: name, type, offset from `@offsetOf`, notes), union (fields; tagged ones reached through comptime-made access functions), optional, array, pointer/slice, `ref` (a typed reference, `Ref(C)`), class (parent, depth, own part's struct type, part offset), namespace, opaque.

A Zig struct joins by a tag: `pub const _class = .{ .name = "WorkArea", .extends = Canvas };` (both optional), with field notes `pub const _fields = .{ .cache = .unsaved, .home = .{ .id_of = Space } };`. `class(T)` / `zigType(T)` describe it and everything it is made of at comptime (memoized); `defineClass` adds a class at run time from a field list (an extension's), in a `namespace`. An instance is a `Header` (its `TypeId`) then each class's part, root first, each exactly its Zig struct; sizes per type only. Objects are essentially structs (Mnemopyx, 19 Dec), never forced into a collected heap: `Instance(C)` is an instance as a plain Zig value (static memory, the stack, inside another struct), laid out by `layoutOf(C)` exactly as `create` lays one out, its parts reached at compile-time offsets (`part(P)`), `bind` setting its type; `create` puts one wherever an allocator says. Debug builds (`checks`, runtime safety on) catch stack escapes (Mnemopyx, 19 Dec): the `Header` also records the object's `Segment` (static, stack, heap, gone), the registry keeps the live objects, `verify()` at a safepoint flags any reference from a longer-lived object to a stack object (or to a younger frame's), and `Instance.release` (deferred at scope end) or `destroy` flags every live object still referring to the one going; reports are logged (`gom` warn) and counted. Release builds keep the bare header and no checks. `isA`, `create` (zeroed) / `destroy`, `part` / `partAs(T, obj)`, `chain`, `lookup` / `resolve` (scope chain) / `qualifiedName`, `walk` (every field by name and type, depth-first, through structs, arrays, slices, optionals, tagged unions), `eachRef`, `format`. First use: `lib/layout/space_list.zig` (stage 1, 19 Dec): the project's spaces as one list of `*Header`, `Space` the base class (its ID) and `Canvas`, `Sketch`, `Sheet`, `Flow`, `ManufacturingPlan` extending it (parts still empty: each kind's data still in its list, found by ID). `Model.space_order` (an `IdOrder`, saved) is the project's order.

Step 5 (19 Dec, gom4z 953ee6b): the space classes are a static type table (`space_list.S`, one process-wide registry, escape tracking off as the objects live in the model's arena). A manufacturing plan's data lives in its `ManufacturingPlan` part (`plan: manufacture.Plan`); `Model.plans` holds pointers into those parts (`adoptPlan`, `addPlan`, `plansFromSpaces` after loading). `Model.space_list` is saved: its `File` hook writes the objects through gom4z serialization (JSON, refs by index, `typed.serial`), in place of the old `plans` list. Files from before it (a `make.plans` entry) still load, each plan adopted into a new object. Stage 3 (19 Dec): every kind's data lives in its object's part: `Model.spaces`, `sketches`, `sheets` and `flows` are lists of pointers into their objects (`Canvas.space`, `Sketch.sketch`, `Sheet.sheet`, `Flow.flow`), new items go in through `Model.adopt` (`adoptAt`), and the native reader makes the object for each item it reads (a `*T` read as a new object of its kind). Those four kinds are still written by the native writer, an entry per item (their parts' data `.unsaved` in the gom4z JSON), so the file format did not change; only plans are saved in the JSON. `Model.itemOf` reads an item pointer either way in generic code. The Browser lists it in order; "By type" (a preference) groups it.

Sheets on the reactive model (19 Dec, Mnemopyx: "getting Graven sheets onto the reactive design"; gom4z 94322e7, its `txn` and `react` layers): `lib/layout/sheet_react.zig`. A `Sheet` object's part carries `edits` (`$state`: its cells as the calc last took them, `Calc.fingerprint`, texts by identity), `values` (written by the step) and `sources` (references to the sheets its formulas name, `Calc.sourcesOf`), all unsaved. One step, `sheet.formulas`, reads `edits` and, through `sources`, their `values`; it applies the sheet's formulas through zliveval (`Calc.syncSheet`: its cells taken, the program run) and bumps `values` when any of its cells' text or value moved. A model sync (once per action; a block's edits once) is one transaction: each sheet's `edits` set, the safepoint running the steps in dependency order; the sources found then are set in a second transaction (wiring the steps again). The document subscribes every sheet (its content reads them all), and each sheet view subscribes the sheet it shows. `Model.sheet_react` (unsaved) holds the runtime and the calc (`Model.sheetCalc()`), made again together when the sheets' shape changes or the model moves; `Model.sheet_calc` is gone. The zliveval program is still one for every sheet: it holds the cell-level graph, the react layer the sheet-level one. Units unchanged; undo unchanged.

Sheets saved through the Graven Object Model (19 Dec, Mnemopyx: sheets' data structures brought into the GOM first; gom4z 147a0d7). A sheet's data (`Sheet.sheet`, a `LegendSheet`) is no longer written by the native writer (`Model.sheets` is skipped; the sheet entries' programs `sheet.make`/`sheet.table`/`sheet.cell` are only read, for files from before): it is saved with the space list, through gom4z serialization, every type in it by its field table (lists as their items, `Cells` in its own file form through gom4z's codec hook, `_fields` notes for what is never saved: `moves`, `printed`, `inherited`; the native writer honours those notes too). After reading, `Model.sheets` is made from the sheet objects (`sheetsFromSpaces`). Examples re-saved (`graven compact`); every example's export byte-identical. Then (same day): a formula cell saves only its source (`Cell` `_fields`: `code`, `targets`, `spans` unsaved, derived again by parsing on reading; the source is saved after a sync, its references printed with current addresses). DECIDED (Mnemopyx, 19 Dec): a formula's chain is source → AST → Wasm (then native); the AST is one, common to every language Graven supports (Excel-style formulas, the reactive language, sketch expressions), each language's parser producing it; zliveval's bytecode interpreter is a stopgap, kept working until AST → Wasm codegen replaces it, not invested in. Next: a cell as a content union in the GOM, a formula a `Formula` object (source saved; AST and compiled Wasm derived).

Cells as GOM structs with a content union; formulas GOM objects (20 Dec, Mnemopyx: "Cells are structs with a sub-union that should exist within the GOM. Formula cell is the advanced case."; then "allowing snippets of liveval bytecode representing formulas to run in a lightweight context to calculate cell values ... we keep liveval bytecode execution and tie it into the reactive system"). `Cell` = `content: union { empty, text, formula: Ref(Formula) }` + `link`; `Cell.text()` gives what was typed or a formula's source, `setText` makes a new `Formula` object for a formula typed (never changes another's). `Formula` (lib/sheet/model.zig, a GOM class, first in Graven's static type table and in the sheet model's own so its type ID is the same in both): `source` saved; `code` (zliveval bytecode), `targets`, `spans`, `printed` derived. Snapshots (edit inverses), `restore` and `Cells.copy` copy formula objects (a snapshot stays as taken). The native codec (action log, bindings) writes a `Ref` by value, a new object on reading. A binding's formula is a `Formula` value (no object). Files carry their type descriptors (gom4z ba00cd6, Mnemopyx 20 Dec: "The new type descriptors should be serialized into the file"): a cell saved before (its `text` field) is brought over by `Cell._upgrade`. Examples re-saved; exports byte-identical. Then (same day) a formula's bytecode runs on its own: `calc.Snippet` (made by `Calc.snippet(gpa, sheets, place)`), a builder and a program holding that one formula, loaded from its kept code with this calc's references; each `run()` reads what it references through the provider (a cell's value as its sheet holds it; a formula's cell: that formula's `value`, a derived field the calc sets as it runs) and gives the formula's value. A test compares every snippet with the sheets' one program (references across sheets, a range sum, IF over text, an error value). Then each formula is a node of the reactive model (`sheet_react.zig`): `Formula` `$state` `inputs` (its code and the fingerprints of the sheets it names) and `result` (bumped when its value changes), `reads` (the formulas whose cells it reads, ranges included, `Calc.upstream`); step `formula.value` runs its snippet and sets `value` (`fault` "#CYCLE!" for every formula on a loop of reads, found by Tarjan's algorithm at each sync, as Excel flags a circular reference). One transaction per sync after the sheets' own; formulas no longer in a cell let go. Under test every node's value is checked against the one program (all sheet, formula, xlsx, example, spill and binding tests agree). The views still show the one program's results; next: views and bindings read the nodes, then the one program goes (parsing, references, spills and growth move to per-formula code). Cost to watch: each sync walks every formula's references (`upstream`), proportional to all formulas, not to what changed.

### Facet (`lib/core/facet/`)
`Facet(T)` holds plain values (no pointers) attached by Id. `node.zig` is a structured facet: a flat tree of named nodes with typed attributes, which may name cells by row and column Ids. **Used by:** a sheet's imported extras (conditional formats, validations and the like, written back on export); layer looks (`Facet(LayerLook)`); positions (`Facet(Position)`, `LogicStore.places`).

### Text (`lib/core/text/`)
`Texts` holds strings attached by Id, owned by the store (a facet's values are plain data, so text lives here). Actions `set` and `clear`, each undone by putting the old text back. **Used by:** names (`LogicStore.names`, saved as `LogicFile.names`: `[ { id, text } ]` in Id order) of spaces, layers, panels, tracks and every object a space holds, and of the document's own lists outside spaces (`Model.top_named`: text, paragraph, stroke, connector and fill styles, colours, style templates, sketches, figures, tile prototypes), which have core Ids too (`giveIds`). Those (figures too) keep no `name` field either (read with `Model.nameOf`; made with a name argument: `addPrototype(name, p)`, `addFillStyle(name, st)`, `addParagraphStyle(name, ps)`; renamed by the action `renameObject(uid, name)` or their kind's rename; `setPrototype` / `setFillStyle` / `setParagraphStyle` / `setConnectorStyle` keep the name). Cases have a core Id (`giveIds`) but keep their own saved `name`, since Graven's own (`builtin_cases`) are constants. The model no longer keeps an ID counter (`next_id`): every new object takes a fresh random Id. No object of these kinds keeps a `name` field: read with `Model.nameOf`, named by actions with `setName` / `nameItem` (`addRegion(parent, name, region, origin)`, `placePanel(m, name, panel, origin)`, `setCanvasTable(…, origin, name)`, `setPlacedModel(id, p, at, name)`); the layout engine's own tracks for slots and cells have none. A 3D reference's planes (`RefPlane`) keep their own saved `name`: they sit inside `Reference3d.planes` and have no core Id.

### Codec (`lib/core/codec.zig`)
Writes action arguments by reflection: integers and enums little-endian, a union as its tag then its payload, a slice as its length then its items, a struct as its fields in order.

## Graven's document, kind by kind

| Kind | Identity | Container and order | Looks and place | On core? |
|---|---|---|---|---|
| Space (canvas, frame, sketch's own, galley, page) | ID (core Id) | Spaces store | `Space` fields | Containment and layers: yes |
| Layer | ID (core Id) | Spaces store (order) | look: core facet; name: core text (`LogicStore.names`) | Yes |
| Panel | ID (core Id) | Spaces store (its layer); `Model.panels` list | `Panel` fields | Membership: yes |
| Space-held objects (the `LogicKind` lists) | ID (core Id) | Spaces store (its layer); the space's list | Their own fields | Membership: yes |
| Sheet | ObjectId | the document | sheet style | Cells, merges, ranges: Table |
| Styles, colours, templates, sketches, figures, tile prototypes, cases | ID (core Id) | Graven lists | name: core text; the rest Graven fields | Names |
| Flow, tiles | ObjectId or index | Graven lists | Graven fields | Order (core Sequence) |

An object has one ID, `id` (ObjectId is the core `Id` itself, 2026-12-17; Mnemopyx chose "One swap to core IDs"): 128 random bits, made by the action that makes the object and recorded with it, what core stores (spaces, names, places, looks, fallbacks) and every reference know it by. A manifest entry's `id` is 32 hex digits. A formula's saved reference names its sheet by ID (`RefTarget.sheet_id`); in memory zliveval's 64-bit references carry a small per-process key for it (`refs.keyOf`, never saved). Model version 7: files of earlier versions are not read (the conversions were removed, 2026-12-17; a document holds every sheet it reads, no workbooks lent from other files).

## Feature coverage

| Feature | Rests on | State |
|---|---|---|
| Layers: order, add, remove, move, put an object on one | Spaces | Built |
| Layer looks (visible, lock, opacity, blend, output, hidden) | `LogicStore.looks` (core facet) | Built |
| Objects in spaces, nesting (panels or groups as spaces) | Spaces | Membership built; nesting not used yet |
| What a space may hold | Spaces `admits` | In core; Graven admits every kind for now |
| Undo and redo of all of the above | Actions, recorded Ids, checkpoint | Built |
| Sheet cells, merges, kept ranges, references by Id | Table | Built |
| Positions of objects (`at` / `origin` of panels, tracks (panels' too), tables, images, figure places, insets, sketch views, placed models, guides) | `LogicStore.places` (core facet by core Id, `LogicFile.places`, mm in the parent's frame), the one record for every placed kind (panels, tracks, guides, images, figure places, insets, sketch views, placed models, tables): read with `Model.posOf` / `placeOf`, set by actions with `setPlace`; a copy (`giveIds` re-giving a shared Id) starts at its original's place. A track's geometry (`bounds`, `boxAt`, `softArea`, `pivotAt`, `matrix`) takes its position; the layout engine's own tracks for tiles' slots and tables' cells (never in the document) carry theirs beside them (`Path.at`). A pending move from a newer file (`Fallback.moved`) is applied to the facet | On core |
| Flow track order | `Flow.order` (core Sequence) | Built |
| Flow content (tiles, runs, breaks) order | `Flow.content` (core Sequence of item Ids) | Built; items' records still a Graven list |
| Paragraph kinds (body, heading 1 to 3) | A separator's `Item.what.paragraph` is a `ParaBreak { style, kind }`; the first paragraph's kind is `Flow.first_kind`. A style template assigns each heading level a template (`StyleTemplate.heading_1..3`, `.none`: none); placement sets a heading's runs in the flow's own text style in the assignment's text style and its separator (no style of its own) in its paragraph style. Actions `setParaKindAt(In)`, `setHeadingStyle`, `addHeadingStyles`, `setFlowTemplate` | Graven fields (Mnemopyx, 2026-12-17) |
| Tables in flows | `Item.what.table: FlowTable { cols, cells (row by row, plain text), header, style, header_style, columns: []TableColumn, rules: TableRules { frame, header, rows, columns }, pen, padding, alignments }`, a paragraph of its own (a separator follows). Read from and written as Markdown pipe tables. Actions `insertTable`, `setTableCell`, `setTable` | Graven fields (Mnemopyx, 2026-12-17) |
| Workbooks, pages | Graven lists | Sequence planned |

## Objects of kinds a reader does not know

Mnemopyx, 2026-12-16: as Graven gains new kinds of object that go in layers, older versions must show the ones they don't handle in a consistent way. Built (`4f899c0`, `bacb64f`):

- **Kind by name.** `LogicFile` writes each object's kind as its name, never as an enum value. A reader that doesn't know the name keeps the object as `LogicKind.unhandled`, under that name, instead of refusing the file.
- **A fallback look per object** (`Fallback`, written for every object in a layer by the version that made it):
  - `extent` (required): a bounding box whose four edges are each a coordinate, which may be ±∞ ("infinite per axis"), or an inset in from the same edge of the parent container. Each edge is a `Length`: the value and unit as specified plus its size in mm, which any reader can draw with. The unit is zparades' `Unit` enum, written by name; a reader that meets a unit name it does not know reads the length as its size in mm.
  - `outline` (optional): a closed polyline in mm.
  - `drawn` + `drawn_hash` (optional, per kind): a cached drawing as basic geometry (lines, arcs, cubics with stroke and fill), derived, with the hash of its inputs. A kind whose drawing would be large or infinite leaves it out.
  - `unbounded` (optional): lines and rays (a point and a direction) for objects without end, drawn clipped to the viewport.
- **Older readers.** An unhandled object is drawn from its cached drawing, else its outline, else its box, or its rays, and marked "unhandled: <kind>". It may be moved, which adds to `pending_move` (an `Offset` of `Length`s); a Graven that handles the kind applies that move to the object on opening, then clears it. It may also be moved between layers, which goes through the core store that every version reads. In the GUI (`apps/gui/canvas/unhandled.zig`) one is picked by its outline's box, its own box or near its rays; the arrow keys add to its pending move (`moveUnhandled`), and Properties puts it on another layer (`setUnhandledLayer`); both are actions, undone like any other. `GRAVEN_SAMPLE=unhandled` shows three made-up kinds and a second layer.
- **Nothing is lost.** Struct fields a reader doesn't know (`unknown_fields`, on the model, spaces, layers, panels and every space-held object) and archive entries of unknown kinds (`Model.kept_parts`) are kept as raw bytes and written back unchanged.
- **Versions.** The manifest's `reads_from.version` and `reads_from.model_version` name the oldest Graven that can read the file. A newer file opens unless those exclude the reader. Raise them only for a change older readers would get wrong. A new kind of content goes in a new field or a new entry kind; adding actions to an existing entry's program needs a `reads_from` raise.

Extents: panels, images, figure placements, placed 3D models, regions, reference planes (their square), grids (the union of their instances), groups (the union of their members) and canvas tables (across their width, unbounded down) come from their records (`Model.extentIn`); construction lines are infinite along them. Insets, sketch views and generated objects need the GUI's measures, so the GUI sets `Model.extent_hook` for them. Projections (3D only) and anything without a measure (a CLI save of those kinds) write `everywhere`.

## Units

Mnemopyx, 2026-12-16: there is no single native unit system. Graven supports every unit zparades supports (the units STEP allows: every SI prefix of the metre, inch, foot, mile, mil, microinch, pt, pc, `u`; degrees, radians, milliradians, microradians). A space specifies default units for itself, and a value may override them. The standard units Graven understands directly (length, angle, ratio %) are a fixed enum, zparades' `Unit`, written by name (Mnemopyx, 2026-12-16); any other unit would come by name from outside that set, and a reader that does not know a name falls back to the size in mm. Today values are stored in mm (or degrees) with the typed unit beside them (`docs/units.md`), and `Length` (value + unit + mm) carries a specified length in the saved fallbacks. Next: a space's default units, and values stored in their own or their space's unit, converted only where spaces meet, on export and for display.

Two levels only (Mnemopyx, 2026-12-16): a value with no unit takes its space's default units; a value with a unit keeps it. Containers within a space do not set their own defaults, so a bare number means the same wherever it sits in a space and moving an object between containers or layers never changes it. What is stored stays in the unit it was specified in, and is converted only for display (to the viewport's display units) and where spaces meet, on export or measurement. Something with different defaults (a sketch, a sheet) is its own space.

Open, to revisit before 1.0 (Mnemopyx, 2026-12-16): the units design as a whole (space defaults, per-value units, the fixed enum, units outside it). What is built stands until then.

## Compatibility

Until the move onto core is complete, files may break. Each break shows as a diff in `lib/format/native/schema.txt`, and the code that converts older files is removed once the move is done (Mnemopyx, 2026-12-16). Removed 2026-12-17: files written before then (objects' own names, positions, layers, layer looks, flow track lists, sheet cells, merges and kept ranges, logic members by number) no longer open as they were; the examples were re-saved. Kinds whose names and positions live on core say so with `named_on_core` / `placed_on_core` declarations.

The saved form of the models now on core is meant to last. For Spaces from 2026-12-16:
- **Never reuse or remake an Id.** A file's Ids are what everything else refers to.
- **`LogicKind` tags are written by name.** Adding a tag is safe. Renaming or removing one breaks files, so keep the old name as the tag even if the `Space` list it comes from is renamed. A test pins the names (`LogicKind names are the saved ones`).
- **A kind is written by name; an object's fallback look and pending move are read by every version** (see above).
- **`LogicFile` gains fields only with defaults.** A reader that meets an unknown field skips it, and a missing field reads as its default.
- **Layer order is bottom first,** and members are in insertion order unless an edit moved them. Never reinterpret either.
- **Policy is not structure.** Admission (and any layer limit) is given when a space is made, so a file never depends on a policy changing.
