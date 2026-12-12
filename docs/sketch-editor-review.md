# The sketch editor's code, by operation (review, 2026-12-12)

The owner asked for a review of `apps/gui/sketch/` to determine the different operations its code sections perform. The figures here are from ui-dev 0ed15a1:

| File | Lines |
|---|---|
| `mode.zig` | 2,600 |
| `ops.zig` | 1,820 |
| `draw.zig` | 1,730 |
| `palette.zig` | 1,810 |
| `tools.zig` | 5 |

Each section below names one operation and where its code is now, as `file:line` of its first declaration. The end of the review lists what the files mix and proposes a layout.

## Operations

**1. Entering, leaving, accepting.** Enter a sketch (in its own space or at a place), Finish, Discard, accept the draft, delete a sketch with its space, make a new drawing or sketch in its own space, and follow the home space (showing it means editing it).
- `mode.zig:430-445`: `editInOwnSpace`, `enterSketch`.
- `mode.zig:485`: `enterSketchAt`.
- `mode.zig:1319-1431`: `finishSketch`, `deleteSketchNow`, `closeSpaceViewports`, `leaveSketch`, `skAccept`, `skPending`, `newDrawing`, `newSketchInOwnSpace`.
- `mode.zig:1766-1850`: `openHome`, `followHome`, `skMarks`, `skDiscard`, `sk_note`, `skEdit`, `skOnWorkspace`.

**2. Layers and visibility.** The edited sketch's layer, and Ink only (W).
- `mode.zig:63-105`.

**3. Tool choice and tool state.**
- The geometry buttons and their remembered variants, tool icons, which tools are allowed, M to cycle, and the tessellate and polygon settings: `mode.zig:116-246`.
- The construction toggle (G): the selection's tag or the default for new geometry: `mode.zig:246-305`.
- The Transform tool (Q): `mode.zig:310-324`.
- The tool table itself: `tools.zig`.

**4. Hit-testing (what is under the pointer).**
- The pick and hit types, and pointer state: `mode.zig:328-430`.
- Nearest points on geometry, a geometry's points with their roles, and finding hits (135 lines): `mode.zig:1923-2125`.
- Constraint marks as hit targets (`skMarkSpot`, `skMarkHit`, `skMarkText`, the equal-set member): `mode.zig:2260-2342`.
- `skTarget`: `mode.zig:2351`.

**5. Where a click lands.**
- Lock or pointer: `skClickPoint`, `mode.zig:2359`.
- Auto-constraint modes (coincident, on curve, level): `mode.zig:2376-2484`.
- Snapping through `geom.snap`: `mode.zig:2484-2571`.
- Typed values for the step being placed: `mode.zig:2571-2601`. Their fields are drawn in `palette.zig:469-571` (`skStepFields`, `skGivenNow`).

**6. Making geometry with the drawing tools.**
- A click: `skToolClick`, `ops.zig:137`.
- The edit sink `SkMake` (document or preview copy): `ops.zig:199`.
- `skToolMake`: one 300-line switch over the 31 tools, `ops.zig:229-528`.
- Per-tool geometry math:

  | Tools | Where |
  |---|---|
  | round-rect radius, arc-slot width, fillet and chamfer corners | `ops.zig:15-126` |
  | tangent arcs and circles, ellipse minor axis | `ops.zig:529-635` |
  | polar grid and dial staging | `ops.zig:635-706` |
  | circle through 3 points | `ops.zig:799` |

- Constraints given by clicks and typed values: `skClickConstraints`, `ops.zig:706-799`.
- The preview made by the same tool in a copy: `draw.zig:1485-1614` (`skToolPreview`, `skStageClicks`, `skPreview`).

**7. Applying constraints.**
- Joints (angles at a curve's end, Bézier handles turned first): `ops.zig:818-921`.
- Selection parts, and crossings made points: `ops.zig:921-1022`.
- FreeCAD-style choices (A, R, D): `ops.zig:1038-1069` and `ops.zig:1237`.
- `skConstraintsFor` (136 lines) and `skConstrain`: `ops.zig:1069-1237`.
- A new radius turned clear of another: `ops.zig:1249`.
- The dimension value entry: `draw.zig:1614` (`skDimEntry`).

**8. Showing constraints and dimensions.**
- Values as shown, and angle anchors: `ops.zig:1277-1320`.
- Equal sets (computed and drawn): `ops.zig:1320-1516`.
- Constraint text, anchors, and radius leaders: `ops.zig:1516-1642`.
- Drafting dimensions (`drawRound`, `drawDimension`, `skDimMeasure`, `skAnchor`): `ops.zig:1642-1818`.
- The constraint tag: `draw.zig:1268`.

**9. Selecting.**
- Working inside an object, and objects chosen whole: `draw.zig:337-474`.
- Click select: `draw.zig:474`.
- Shift: pieces and paths: `draw.zig:501-555`.
- Region picking: `draw.zig:555-582`.
- Double-click chains: `draw.zig:582-617`.
- Box select: `draw.zig:633`.
- Delete the selection: `draw.zig:665`.
- Pruning after undo: `ops.zig:993`.

**10. Dragging.**
- The sandboxed drag (the document changes on release): `mode.zig:510-568`.
- A straight segment dragged (an object's sides kept): `mode.zig:568`.
- A selected path moved whole: `mode.zig:585`.
- A Bézier pulled by a point on it: `mode.zig:610`.
- The press, motion and release handling for all of these lives inside `sketchEvent` (`draw.zig:35`).

**11. Ink and fills.**
- Stroke (K) and its stroke tool: `mode.zig:694-774`.
- The area tools (fill, tessellate): Tab levels, the fill at a click, tessellation cells, stroke at a click: `mode.zig:774-919`.
- Fill (F): `mode.zig:1073-1115`.
- Tessellate the selection: `mode.zig:201-232`.
- The area preview drawn: `draw.zig:1167-1209`.
- Their Properties sections (described under 15): ink with dash presets and new stroke style at `mode.zig:919-1073`; fill (190 lines) with new fill style at `mode.zig:1115-1319`.

**12. Paths and divisions.**
- Divide path (Y), the selection's length, a held wire length, and drawing the marks: `draw.zig:967-1121`.
- Path Properties: `draw.zig:1121-1167`.

**13. Captions.** The caption target, and Add caption: `mode.zig:627-694`.

**14. Events.**
- `sketchEvent`, 282 lines (`draw.zig:35`), does three jobs:
  - key dispatch;
  - pointer motion with lock release;
  - press and release, which pick among chain, fill/stroke click, path drag, Bézier pull, box select, pan, sandbox drag and click select.
- Tab lock: `draw.zig:317`.
- The canvas let go a press: `draw.zig:26`.

**15. Drawing the editor and its Properties.**
- Drawing:
  - `drawSketchMode`, 209 lines (`draw.zig:1276`): dimmed canvas, Ink only, conflicts, origin and box, geometry per layer and construction style, handles, external corners, equal sets, constraint glyphs and dimensions, the pointer's point of interest.
  - Its helpers: `draw.zig:803-967` (geometry stroked, external-geometry corners, dashed lines, selected pieces) and `draw.zig:1209-1268` (found pieces, the constraint flash, dots and rings).
  - Bézier handles: `draw.zig:1536`.
- The summary before leaving: `draw.zig:1694`.
- Properties:
  - The sketch's readout and constraint list (91 lines), with constraint and primitive icons and names: `palette.zig:578-1030`.
  - The ink and fill sections: `mode.zig:919-1319` (see 11).
  - Auto modes: `palette.zig:783`.
  - Physical-when and parameters: `palette.zig:1034-1104`.
  - The sketch outside the editor: `palette.zig:1104-1169`.

**16. The ribbon (sketch palette).**
- Geometry keys and variant strips: `palette.zig:30-222`.
- Constrain keys: `palette.zig:222-266`.
- Ink keys and the drawing choice: `palette.zig:266-374`.
- Tool drops (array counts, tessellate options, polygon sides): `palette.zig:374-469`.

**17. External geometry.**
- 3D references' faces, z up: `palette.zig:603-679`.
- Add a face's edges: `palette.zig:679-783`.
- Reference planes as cut sections: `palette.zig:726`.

**18. Sketches outside the editor (on the canvas).**
- Drawn faintly, their pictures, and their figure: `draw.zig:708-803`.
- Box, boundary and extent, under the pointer, and pick to enter: `mode.zig:1850-1923`.

## Code here that is not the sketch editor

**Part Design.** About 330 lines, `mode.zig:1432-1766`:
- `faceSketch`, `topFace`, `addFabLayer`, `showDepth`, `otherViewport` (key 3).
- Pad (E), round edges, pocket (D).
- A new sketch on a face.
- `partDemo` (`GRAVEN_PART`) and `env_export_mesh_done`.

These act on panels and 3D views; only "sketch on a face" touches sketches.

**Figures, images, 3D references and prototypes.** About 700 lines, `palette.zig:1169-1807`:
- 3D references' properties and `addReference3d`.
- `prototypeSolids`.
- Image files.
- Figures: properties, Replace from SVG, figure ink, `drawInk`, `importFigure`.
- The sketch panel's properties.
- A prototype's sketch: `prototypeSketch`, `sketchPreview`, `tileSketchParams`.

**Samples.** `loadFlowTurned` and `sineCubics` (`mode.zig:444-485`).

## What the files mix

**The file names don't match their contents.**
- `mode.zig` is a grab-bag: session, tool state, hit-testing, snapping, drags, ink and fill (actions and Properties UI), and Part Design.
- `palette.zig` is half ribbon, half Properties for other kinds of object.
- `draw.zig` holds the event handler, selection and path division as well as drawing.

**Properties UI is spread over three files:** ink and fill in `mode`, paths in `draw`, everything else in `palette`.

**Some functions do several operations at once:**

| Function | Lines | What it holds |
|---|---|---|
| `skToolMake` | 300 | 31 tools |
| `sketchEvent` | 282 | keys, and every press and drag kind |
| `drawSketchMode` | 209 | about a dozen layers of drawing |
| `sketchFillProperties` | 190 | |
| `skConstraintsFor` | 136 | |
| `skFindHits` | 135 | |

**Model-level logic sits in the GUI.** It has no dvui in it and could live with the model (`zparades_sketch`), as the MVC layout puts edit logic with the model:
- tool geometry math: `circleThrough`, `ellipseMinor`, tangents, the round-rect radius, polar grid and dial staging, fillet corners;
- `skPointsOf` and `skNearestOn`;
- equal-set computation;
- `skFoundCloses` and `skFoundOnePath`.

## Layout (built 2026-12-12, the owner: "Proceed with the proposed refactoring")

Built as proposed: ui-dev 3a76238 moved the declarations; then `sketchEvent` split into `onSummaryKey`, `onKey`, `skCancel`, `onPosition`, `onPress`, `onMotion`, `onRelease`; `drawSketchMode` into `drawGeometryLayer`, `drawConstraintLayer`, `drawPointerTarget`, `drawPlacing`, `writeReadout`; `skToolMake` into `makeLines`, `makeRound`, `makeShapes`, `makeMacros`, `makeCorners`. Not done: moving model-level logic into zparades_sketch; splitting `sketchFillProperties`, `skConstraintsFor`, `skFindHits`.

The proposal was:

`apps/gui/sketch/`, one operation a file:

| File | Holds | From |
|---|---|---|
| `session.zig` | 1 and 2 | |
| `tools.zig` | 3 and the table | |
| `pick.zig` | 4 | |
| `place.zig` | 5 | |
| `make.zig` | 6, with its preview | |
| `constrain.zig` | 7 | |
| `annotate.zig` | 8 | |
| `select.zig` | 9 | |
| `drag.zig` | 10 | |
| `ink.zig` | 11's actions | |
| `paths.zig` | 12 | |
| `captions.zig` | 13 | |
| `events.zig` | 14, `sketchEvent` split into keys / press / motion / release | |
| `draw.zig` | `drawSketchMode`, split by layer | 15 |
| `properties.zig` | all Properties sections | 11, 12, 15 |
| `ribbon.zig` | 16 | |
| `external.zig` | 17 | |
| `on_canvas.zig` | 18 | |

Out of `sketch/`:
- Part Design goes to `canvas/` or `view3d/part.zig`.
- Figures, images and 3D references go to their own files.
- The prototype sketch goes with tiles.
- The samples go to `samples.zig`.

`skToolMake` could split by tool family: lines and points, circles and arcs, rectangles and slots, macros (grid, dial, array, polygon, tessellate), and corners (fillet, chamfer).
