# zparades in Graven

zparades (https://github.com/Mnemopyx/zparades) became a repository of its own on 2026-12-10, its history kept; Graven takes it as a package (`build.zig.zon`, pinned by commit; `zig build --fork=../zparades` for work on both). This table moved here from its README.

Its 2D is a module of its own since 2026-12-23 (Mnemopyx): `zparades_2d` holds the curves, wires, faces, booleans, planar operations, paths and units; `zparades_constraint` and `zparades_sketch` need only it and gom4z. `zparades` (the builder of solids and remote calls) names everything in it again, the same types, so Graven's code imports what it did.

## What in Graven uses it

| User | Uses |
| --- | --- |
| `lib/geom` | re-exports the curves and the planar operations; keeps Graven's own: snap, spring, the stroke font, MSDF |
| everything using `zparades_constraint` (`lib/sketch`, `lib/layout`, the GUI) | the constraint library |
| sketch parameters and dimension expressions (their text, sheet cells by dotted name) | `zparades_constraint.expr`: zparades keeps the texts and asks its `reader` for their values (Mnemopyx, 2026-12-23: "Graven hands them to zparades"). Graven's is `lib/layout/sketch_exprs.zig`, set as a document is made: the text read as a formula, compiled by Castle, kept for the whole program |
| sheet formulas | nothing since 2026-12-23: read by `lib/sheet/formula.zig`, run by Castle |
| `lib/layout/fab.zig` | `outlineOf`: Part Design's pad and pocket take faces |
| `bridge/occt/fab.zig` (graven-fab, the GUI's 3D views) | a part recorded as a block (`layout.fab.program`) run on `zparades_occt.Engine`; parts hold `solid.Shape`s |
| `bridge/occt/view3d.zig` | `solid.mesh`, `solid.doc` (STEP, glTF, OBJ), `mesh.readStep`/`faces` for 3D references |
| `apps/gui/wasm_widgets.zig` (geometry for Wasm extensions) | `zparades_script` (was `bridge/occt/wasm_geom.zig`): import module `zparades`, also under its earlier name `graven_geom` |
| the GUI (`gen_objects.zig`, `view3d/`) | `zparades_occt.section`, `zparades_occt.project` |

