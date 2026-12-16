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
- **Planned:** flow track order, workbooks (sheets in order), pages in an article, tiles in a track.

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

Layers are part of a space, not a concept of their own: a layer is an ordered partition of one space's contents (Mnemopyx's question, 2026-12-16). A layer's look (name, visibility, lock, opacity, blend, output, hidden tags) is not in core. It stays in Graven's `model.Layer` for now and is to become a styling facet keyed by the layer's Id.

Proposed and awaiting Mnemopyx: every space has at least one layer (its base layer, made with the space, never removed), and how many layers a space may have is policy beside admission (one for a sketch's own space or a flow's galley).

**In Graven:** `Model.logic` is a `LogicStore` holding `Spaces(LogicKind)`. It is the authority for layer order and for which layer each object is on.
- `LogicKind` is the `Space` list an object comes from (`regions`, `tables`, `grids`, `groups`, `generated`, `projections`, `ref_planes`, `views`, `images`, `figure_places`, `sketch_views`, `guides`), or `panels`.
- `Model.syncLogic` runs after every action. It adds what is new (an object goes on the layer its `layer` field names; with none, the base layer) and removes what is gone.
- Objects' `layer` fields and the order of `Space.layers` are derived from the store.
- Edits go through it: `moveLayer`, and `putOnLayer` from `setPanelLayer`, `setImage`, `setFigurePlace`.
- Code that reads an object's layer still reads the fields; moving those readers onto the store is next.

**Saved** as `LogicFile`, in the document entry:

```
spaces: [ { id, layers: [ { id, members: [ { id, kind } ] } ] } ]
```

Spaces are sorted by Id, layers bottom first, and members in order. `kind` is written as its tag name.

### Facet (`lib/core/facet/`)
`Facet(T)` holds plain values (no pointers) attached by Id. `node.zig` is a structured facet: a flat tree of named nodes with typed attributes, which may name cells by row and column Ids. **Used by:** a sheet's imported extras (conditional formats, validations and the like, written back on export). **Planned:** layer looks, positions (`Facet(Placement)`).

### Codec (`lib/core/codec.zig`)
Writes action arguments by reflection: integers and enums little-endian, a union as its tag then its payload, a slice as its length then its items, a struct as its fields in order.

## Graven's document, kind by kind

| Kind | Identity | Container and order | Looks and place | On core? |
|---|---|---|---|---|
| Space (canvas, frame, sketch's own, galley, page) | ObjectId + core Id | Spaces store | `Space` fields | Containment and layers: yes |
| Layer | ObjectId + core Id | Spaces store (order) | `model.Layer` | Order and membership: yes; looks: no (facet planned) |
| Panel | ObjectId + core Id | Spaces store (its layer); `Model.panels` list | `Panel` fields | Membership: yes |
| Space-held objects (the `LogicKind` lists) | ObjectId + core Id | Spaces store (its layer); the space's list | Their own fields | Membership: yes |
| Sheet | ObjectId (workbook sheet keys) | project workbooks | sheet style | Cells, merges, ranges: Table |
| Flow, tracks, tiles, sketches, figures, styles | ObjectId or index | Graven lists | Graven fields | Not yet |

ObjectId is being retired kind by kind as core Ids take over (Mnemopyx chose "Core ID beside ObjectId", 2026-12-16).

## Feature coverage

| Feature | Rests on | State |
|---|---|---|
| Layers: order, add, remove, move, put an object on one | Spaces | Built |
| Layer looks (visible, lock, opacity, blend, output) | `model.Layer` | Built; facet planned |
| Objects in spaces, nesting (panels or groups as spaces) | Spaces | Membership built; nesting not used yet |
| What a space may hold | Spaces `admits` | In core; Graven admits every kind for now |
| Undo and redo of all of the above | Actions, recorded Ids, checkpoint | Built |
| Sheet cells, merges, kept ranges, references by Id | Table | Built |
| Positions of objects | Graven fields | Facet planned |
| Flow track order, workbooks, pages | Graven lists | Sequence planned |

## Compatibility

Until the move onto core is complete, files may break. Each break shows as a diff in `lib/format/native/schema.txt`, and the code that converts older files is removed once the move is done (Mnemopyx, 2026-12-16).

The saved form of the models now on core is meant to last. For Spaces from 2026-12-16:
- **Never reuse or remake an Id.** A file's Ids are what everything else refers to.
- **`LogicKind` tags are written by name.** Adding a tag is safe. Renaming or removing one breaks files, so keep the old name as the tag even if the `Space` list it comes from is renamed. A test pins the names (`LogicKind names are the saved ones`).
- **`LogicFile` gains fields only with defaults.** A reader that meets an unknown field skips it, and a missing field reads as its default.
- **Layer order is bottom first,** and members are in insertion order unless an edit moved them. Never reinterpret either.
- **Policy is not structure.** Admission (and any layer limit) is given when a space is made, so a file never depends on a policy changing.
