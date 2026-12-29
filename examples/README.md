# Examples

Four example files (more in `features/` and `starters/`, below), each a self-contained `.gnf` archive (no projects: Mnemopyx, 2026-12-15; each file holds its own sheets) marked read-only in the file (the owner, 2026-12-04): opened, they say so in the title, and Save as makes a writable copy. File › Examples opens one as an untitled copy. Each also carries a title and a description in the file (`graven describe`): the start screen lists the examples by title, the description as a tooltip.

| Path | What |
| --- | --- |
| `hp15c.gnf` | The HP-15C keypad, from EverCalc's measurements and legend list: a plate with key holes, gold legends and CLEAR, and the keys with white and blue legends, on a rectangular array (a Cartesian grid object: the keys centred on its points) and a grid that follows it; legends in the STIX Two math package (`python3 scripts/fetch-fonts.py`); fabrication layers for 3MF |
| `pc-keyboard.gnf` | A PC keyboard (ANSI, 104 keys) on six tracks of tiles: each key's legends one a slot (`top`, `bottom`, `words`), set in Inter Medium; a `front` slot holding, on the letter keys, the PETSCII graphic Shift and the letter types on a Commodore 64, set in Cascadia Mono; DSA keycaps as 3D references (STEP from `keycaps/dsa/`, MIT, embedded in the file as assets by `graven embed`), each with Top and Front reference planes: in 3D the top legends are projected onto the cap's dish, the front one onto its front face |
| `eurorack.gnf` | "Eddy", a 6 HP Eurorack front panel (Doepfer A-100: 128.5 × 30 mm, mounting slots) for an original module: holes for a pot, toggle, LED and six jacks, ink art and centred labels, a plan that cuts it from card |
| `hex-tiles.gnf` | A sheet of hexagonal game tiles, each a tessellation cell filled with a placeholder terrain image (embedded; its sources in `terrain/`, from `scripts/terrain-tiles.py`), with a plan that prints it and laser cuts the pieces with tabs |
| `fonts/Inter-Medium.otf` | Inter Medium, the keyboard's legend font. SIL Open Font License 1.1: see `fonts/OFL.txt` |
| `fonts/CascadiaMono-Regular.ttf` | Cascadia Mono 2407.24 (Microsoft), the keyboard's front-legend font: box drawing, card suits and Symbols for Legacy Computing. SIL Open Font License 1.1: see `fonts/CascadiaMono-OFL.txt` |
| `keycaps/dsa/` | The DSA keycap models (STEP, MIT) the keyboard's 3D references point to |
| `figures/` | An SVG drawing for File › Import figure |
| `examples_test.zig` | Checks that the HP-15C and keyboard parts open and lay out as they should, and that every file opens and is the same saved and read back (part of `zig build test`) |

A part's fonts are found first in a `fonts` folder beside it (here, `examples/fonts`), then in `$GRAVEN_FONTS` or `fonts/` in the working folder (the math packages' fonts: `python3 scripts/fetch-fonts.py`), then among the installed fonts. Its 3D references are found by their paths, relative to its folder. The GUI and the CLI look in the same places.

```sh
zig build run -- export examples/pc-keyboard.gnf kb.svg
zig build run -- export examples/hp15c.gnf hp15c.svg      # hp15c-HP-15C plate.svg, hp15c-HP-15C keys.svg
zig build run -- export examples/hp15c.gnf hp15c.3mf      # the same, as 3MF for multi-colour printing
zig build gui -- examples/hp15c.gnf                        # or GRAVEN_SAMPLE=hp15c, as an untitled copy
```

The files are the source: nothing in Graven's code makes them (Mnemopyx, 2026-12-27). To change one, open it, Save as over it, then `graven compact` it and mark it read-only again (`graven read-only on`).

After a change to the file format, save each again with the new build: `graven compact <file>` reads a document and writes it whole. `zig build test` fails on a file that no longer opens, or that holds a field this Graven does not know.

```sh
for f in examples/*.gnf examples/features/*.gnf examples/starters/*.gnf; do ./zig-out/bin/graven compact "$f"; done
```

The HP-15C and keyboard each read their legends from a worksheet in the file (one row a key, a column a slot) that the keys' tracks read by each key's number (2026-12-12): the keyboard's keys numbered K1 to K104 on through its six rows, the HP-15C's by grid point (K1 to K40, the point's number, a key and the gold legend above it sharing a row).

## `starters/`

What the start screen's cards and the chapters of its board-game guide open, as untitled copies. The guide's leave out what their chapter teaches; the finished ones are in `features/`.

| File | What |
| --- | --- |
| `dial.gnf` | A gauge face from 0 to 100 over 270°, and a dial of construction lines. |
| `nameplate.gnf` | An engraved nameplate with a border and two screw holes, ready for a name. |
| `board.gnf` | The board as the guide's first chapter starts it. |
| `money.gnf` | The credit notes as the guide's second chapter starts them. |
| `cards.gnf` | The Transmission cards as the guide's third chapter starts them. |
| `deeds.gnf` | The title deeds as the guide's fourth chapter starts them. |
| `pieces.gnf` | The playing pieces as the guide's fifth chapter starts them. |
| `rulebook.gnf` | The rules as the guide's last chapter starts them. |

## `features/`

One small document for each thing Graven does, to look at and to test with (`GRAVEN_SAMPLE=<name>` opens one). They are not in the release packages.

| File | What |
| --- | --- |
| `text.gnf` | A line of text with an equation in it, on two rows. |
| `typography.gnf` | The same words in two text styles, ligatures off and on, with letters carrying combining accents. |
| `flow-turned.gnf` | Three columns joined into one flow, the first turned 15°. |
| `columns.gnf` | Three text columns in a panel, held to two construction lines by constraints. |
| `columns-free.gnf` | The same three columns and construction lines before any constraint. |
| `shapes.gnf` | Text fitted inside a circle, flowing round an ellipse, and round a hexagon on a round-rect panel. |
| `outlines.gnf` | A track whose outline is drawn by hand, and a placed figure with an outline its ink reaches past. |
| `outlines-open.gnf` | A track whose hand-drawn outline is open, so it is flagged. |
| `connections.gnf` | A sketch panel with text, a caption and connections between them. |
| `sketch.gnf` | A fully constrained rectangle, its dimensions placed as in drafting practice. |
| `diameters.gnf` | Circles and an arc dimensioned across: driving and reference diameters, and a radius. |
| `arcs.gnf` | Arcs as library objects, one tangent to a line. |
| `circles.gnf` | Circles about a center, on a diameter, tangent to a line and tangent to a circle. |
| `ellipses.gnf` | An ellipse turned 20° and an elliptical arc. |
| `bezier.gnf` | An S-curve with a segment across it, and an arch closed by a segment, its area filled. |
| `round-rect.gnf` | Rounded rectangles as library objects. |
| `slots.gnf` | Straight and curved slots as library objects. |
| `objects.gnf` | A polygon and a polar grid as objects in a sketch. |
| `fillets.gnf` | Corners filleted with the constraints on them kept. |
| `trim.gnf` | Lines, arcs and a circle that cross, to try Trim and Extend on. |
| `symmetry.gnf` | A half outline beside an axis, and shapes to try Mirror, Radial and Offset on. |
| `fan-grill.gnf` | An 80 mm fan grill drawn in a symmetry guide of four sections: one screw hole and one spoke repeated in each. |
| `sketch-transforms.gnf` | A circle skewed and squashed with a line held tangent to it, and a turned rectangle. |
| `sigils.gnf` | Each kind of constraint that has a mark, some sharing a point. |
| `wires.gnf` | A curve, a circle and a path of lines and an arc, each divided evenly by marks. |
| `builder.gnf` | A plate outline whose width comes from a parameter that reads a cell of a fastener sheet. |
| `sketch-space.gnf` | Two circles in a sketch space. |
| `sketch-text.gnf` | A plate with stroke font text held to it, two inked and one a note, and a panel cut from it. |
| `sketch-panel.gnf` | A rectangle and a circle inked and made a panel, the circle a hole, with text beside it. |
| `sketch-fab.gnf` | The sketch panel with its ink and fills as the sources of fabrication layers. |
| `sketch-texts.gnf` | The sketch panel with its texts in a sheet, a column for each language. |
| `drawing-panel.gnf` | A sketch holding a drawing, and a plain panel with text to place it on. |
| `turned.gnf` | A turned panel with text, a figure and a grid on it, a skewed group, a skewed figure and a turned sketch, each by a transform of its own. |
| `transforms.gnf` | One drawing placed four times on a panel: as made, turned, skewed, and mirrored and stretched. |
| `faces.gnf` | A plate, a disc and a triangle from one sketch, each a panel. |
| `faces-open.gnf` | The three panels with the plate's top edge taken away, so its panel is flagged. |
| `holes.gnf` | A 12 mm plate with counterbored, countersunk and drilled holes, two of each. |
| `overhangs.gnf` | That plate with a recess in its top, and a plan that prints it with its top on the bed: what would be printed on air is marked (`GRAVEN_VIEW3D=1`). |
| `print-finishes.gnf` | A plate with a hole and a circle drawn on its top, and a plan that prints its sides fuzzy, its front smooth and the circle ironed (`GRAVEN_VIEW3D=1`). |
| `following.gnf` | A sketch beside the panel made from it: drag a corner and the panel follows. |
| `array.gnf` | A polar array of eight. |
| `grid-fill.gnf` | A face filled with triangles, a hexagon cut at each corner, clipped to the fill. |
| `tessellation.gnf` | Three faces filled with hexagons, squares and triangles. |
| `faults.gnf` | Two arrays of holes with faults to find: corner radii too large, and holes that overlap. |
| `sequence.gnf` | Tiles numbered by their place in a grid and in a track, their labels read from a sheet by that number. |
| `interface.gnf` | The PC keyboard with a sheet of Graven's own labels, part of its German column filled in. |
| `keycap-tile.gnf` | The PC keyboard with a sketched keycap outline on its keys. |
| `keycap-sketch.gnf` | The sketch of the keycap outline, open in its own space. |
| `unhandled.gnf` | The Eurorack panel with three objects of kinds this Graven does not know. |
| `eurorack-tiles.gnf` | The Eurorack panel with each control a panel tile: hole, ink and label together. |
| `eurorack-pcb.gnf` | The Eurorack panel made as a circuit board, its jack surrounds bare metal. |
| `eurorack-cutter.gnf` | The Eurorack panel with a plan for a blade cutter. |
| `hex-tiles-cutter.gnf` | The hexagonal game tiles with a plan for a blade cutter. |
| `board.gnf` | The finished board: 32 spaces on a closed track, each lot reading its deed's row. |
| `money.gnf` | The finished credit notes: seven values from a sheet, each in its color and quantity. |
| `deck.gnf` | The finished Transmission cards, a card a row, each with its picture. |
| `deeds.gnf` | The finished deeds: 22 from a sheet, a band in each group's color. |
| `pieces.gnf` | The finished pieces: rockets from an STL, domes and towers, laid out on a printer's bed. |
| `rulebook.gnf` | The finished rules, set on pages and printed as a folded booklet. |
