# Examples

The examples folder is a project (`graven-project.toml`, 2026-12-14): four example parts and two workbooks, each a `.gnf` file marked read-only in the file (the owner, 2026-12-04): opened, they say so in the title, and Save as makes a writable copy. File › Examples opens one as an untitled copy. Each also carries a title and a description in the file (`graven describe`): the start screen lists the examples by title, the description as a tooltip.

| Path | What |
| --- | --- |
| `hp15c.gnf` | The HP-15C keypad, from EverCalc's measurements and legend list: a plate with key holes, gold legends and CLEAR, and the keys with white and blue legends, on a rectangular array (a Cartesian grid object: the keys centred on its points) and a grid that follows it; legends in the STIX Two math package (`python3 scripts/fetch-fonts.py`); fabrication layers for 3MF |
| `pc-keyboard.gnf` | A PC keyboard (ANSI, 104 keys) on six tracks of tiles: each key's legends one a slot (`top`, `bottom`, `words`), set in Inter Medium; a `front` slot holding, on the letter keys, the PETSCII graphic Shift and the letter types on a Commodore 64, set in Cascadia Mono; DSA keycaps as 3D references (`keycaps/dsa/`, MIT), each with Top and Front reference planes: in 3D the top legends are projected onto the cap's dish, the front one onto its front face |
| `hp15c-sheets.gnf`, `pc-keyboard-sheets.gnf` | The workbooks holding the HP-15C's and the keyboard's legend sheets (sheets live in projects, not in parts: Mnemopyx, 2026-12-13), made from the parts by `graven sheets-out`. File › Examples copies the workbook an example reads into the project with it |
| `eurorack.gnf` | "Eddy", a 6 HP Eurorack front panel (Doepfer A-100: 128.5 × 30 mm, mounting slots) for an original module: holes for a pot, toggle, LED and six jacks, ink art and centred labels, a plan that cuts it from card |
| `hex-tiles.gnf` | A sheet of hexagonal game tiles, each a tessellation cell filled with a placeholder terrain image (embedded; its sources in `terrain/`, from `scripts/terrain-tiles.py`), with a plan that prints it and laser cuts the pieces with tabs |
| `fonts/Inter-Medium.otf` | Inter Medium, the keyboard's legend font. SIL Open Font License 1.1: see `fonts/OFL.txt` |
| `fonts/CascadiaMono-Regular.ttf` | Cascadia Mono 2407.24 (Microsoft), the keyboard's front-legend font: box drawing, card suits and Symbols for Legacy Computing. SIL Open Font License 1.1: see `fonts/CascadiaMono-OFL.txt` |
| `keycaps/dsa/` | The DSA keycap models (STEP, MIT) the keyboard's 3D references point to |
| `figures/` | An SVG drawing for File › Import figure |
| `examples_test.zig` | Checks that the HP-15C and keyboard parts open and lay out as they should (part of `zig build test`) |

A part's fonts are found first in a `fonts` folder beside it (here, `examples/fonts`), then in `$GRAVEN_FONTS` or `fonts/` in the working folder (the math packages' fonts: `python3 scripts/fetch-fonts.py`), then among the installed fonts. Its 3D references are found by their paths, relative to its folder. The GUI and the CLI look in the same places.

```sh
zig build run -- export examples/pc-keyboard.gnf kb.svg
zig build run -- export examples/hp15c.gnf hp15c.svg      # hp15c-HP-15C plate.svg, hp15c-HP-15C keys.svg
zig build run -- export examples/hp15c.gnf hp15c.3mf      # the same, as 3MF for multi-colour printing
zig build gui -- examples/hp15c.gnf                        # or GRAVEN_SAMPLE=hp15c, as an untitled copy
```

The HP-15C and keyboard parts were made in Graven's GUI, step by step as a person would (`zig build gui-test` makes them again and checks that their SVG and 3MF are the same as these files', byte for byte), then compacted (`graven compact`). Each read its legends from a worksheet, since 2026-12-14 in its workbook, (one row a key, a column a slot) that the keys' tracks read by each key's number (2026-12-12): the keyboard's keys numbered K1 to K104 on through its six rows, the HP-15C's by grid point (K1 to K40, the point's number, a key and the gold legend above it sharing a row). The Eurorack and hex-tile parts were written by their samples (`GRAVEN_SAMPLE=eurorack` or `hex-tiles` with `GRAVEN_SAVE=<part>.gnf`), then compacted and marked read-only (`graven read-only on`).
