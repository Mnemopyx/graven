# Examples

Each example is a Graven project: a folder holding its project file (`graven-project.toml`: name, description, licence, its parts, its files, links to fonts fetched separately), its part (a `.graven` file) and the files that go with it. Open the project with File › Open project… (P), or open a part on its own.

| Project | What |
| --- | --- |
| `hp15c/` | The HP-15C keypad, from EverCalc's measurements and legend list: a plate with key holes, gold legends and CLEAR, and the keys with white and blue legends, on a rectangular array (a Cartesian grid object: the keys centred on its points) and a grid that follows it; legends in the STIX Two math package (linked, pinned by SHA-256: Fetch linked files, or `python3 scripts/fetch-fonts.py`); fabrication layers for 3MF |
| `pc-keyboard/` | A PC keyboard (ANSI, 104 keys) on six tracks of tiles: each key's legends one a slot (`top`, `bottom`, `words`), set in Inter Medium (`fonts/`, SIL Open Font License 1.1); DSA keycaps as 3D references (`keycaps/dsa/`, MIT) |
| `eurorack/` | "Eddy", a 6 HP Eurorack front panel (Doepfer A-100: 128.5 × 30 mm, mounting slots) for an original module: holes for a pot, toggle, LED and six jacks, ink art and centred labels, a plan that cuts it from card |
| `hex-tiles/` | A sheet of hexagonal game tiles, each a tessellation cell filled with a placeholder terrain image (`images/`, from `scripts/terrain-tiles.py`; the images are kept in the part too), with a plan that prints it and laser cuts the pieces with tabs |
| `figures/` | An SVG drawing for File › Import figure |
| `examples_test.zig` | Checks that the HP-15C and keyboard parts open and lay out as they should (part of `zig build test`) |

A part's fonts are found first in a `fonts` folder beside it, then in the project's `fonts` folder and its font files and fetched font links, then in `$GRAVEN_FONTS` or `fonts/` in the working folder, then among the installed fonts. The GUI and the CLI look in the same places.

```sh
zig build run -- export examples/pc-keyboard/pc-keyboard.graven kb.svg
zig build run -- export examples/hp15c/hp15c.graven hp15c.svg      # hp15c-HP-15C plate.svg, hp15c-HP-15C keys.svg
zig build run -- export examples/hp15c/hp15c.graven hp15c.3mf      # the same, as 3MF for multi-colour printing
zig build gui -- examples/hp15c/hp15c.graven                        # or GRAVEN_SAMPLE=hp15c, as an untitled copy
```

The HP-15C and keyboard parts were made in Graven's GUI, step by step as a person would (`zig build gui-test` makes them again and checks that their SVG and 3MF are the same as these files', byte for byte), then compacted (`graven compact`). Each carries its legend sheet (`legends` as a CSV: File › Export legend sheet). The Eurorack and hex-tile parts were written by their built-in samples (`GRAVEN_SAMPLE=eurorack` or `hex-tiles` with `GRAVEN_SAVE=<part>.graven`).
