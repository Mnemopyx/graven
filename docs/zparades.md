# zparades in Graven

zparades (https://github.com/Mnemopyx/zparades) became a repository of its own on 2026-12-10, its history kept; Graven takes it as a package (`build.zig.zon`, pinned by commit; `zig build --fork=../zparades` for work on both). This table moved here from its README.

## What in Graven uses it

| User | Uses |
| --- | --- |
| `lib/geom` | re-exports the curves and the planar operations; keeps Graven's own: snap, spring, the stroke font, MSDF |
| everything using `zparades_constraint` (`lib/sketch`, `lib/layout`, the GUI) | the constraint library |
| sketch parameters and dimension expressions (their text, sheet cells by dotted name) | zliveval (zparades' runtime expressions, `zparades.zliveval`): the text is parsed by `zliveval.text` and evaluated as one zliveval program per sketch (since 2026-12-11) |
| sheet formulas (a number, length or angle cell starting `=`: `row.column`, `sheet.row.column`, ranges `a:b`) | zliveval, lenient: every value cell one parameter of one program per document (`lib/sheet/calc.zig`, derived, never saved; run per sheet by the reactive step `sheet.formulas`, `lib/layout/sheet_react.zig`), a formula its assignment; an edit runs only what reads the cell. Lengths and angles in mm and degrees. Errors shown by label (#DIV/0!, #NAME?, #CYCLE!, #VALUE!, #ERROR!) |
| `lib/layout/fab.zig` | `outlineOf`: Part Design's pad and pocket take faces |
| `bridge/occt/fab.zig` (graven-fab, the GUI's 3D views) | a part recorded as a block (`layout.fab.program`) run on `zparades_occt.Engine`; parts hold `solid.Shape`s |
| `bridge/occt/view3d.zig` | `solid.mesh`, `solid.doc` (STEP, glTF, OBJ), `mesh.readStep`/`faces` for 3D references |
| `bridge/occt/wasm_geom.zig` (geometry for Wasm extensions) | `topo.rpc` sessions on `zparades_occt.Engine` |
| the GUI (`gen_objects.zig`, `view3d/`) | `zparades_occt.section`, `zparades_occt.project` |

