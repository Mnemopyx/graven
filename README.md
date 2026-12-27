# Graven

Graven composes control-panel and keycap legends, and the faces of tabletop game pieces, from Unicode glyphs and emits exact planar vector geometry, ready for manufacture.

Legends on a panel are recognised as pictures more than read, so Graven treats each label as an icon: spacing follows the ink, styles are inherited so many legends change at once, and production output passes design-rule checks (DRC) for the process that will make it.

- **First application:** HP-15C keypad legends.
- **Final goal:** aircraft control-panel legends, set and checked against specification.
- **Applications:** keypads and keycaps; control panels; tabletop gaming: game boards, tiles, tokens and markers.
- **Outputs:** SVG, and STEP (with colours and names) through an OCCT bridge.
- **Processes, in order:** colour FDM 3D printing, PCB legends, dye sublimation.

The full design is in the [Graven design blueprint](https://claude.ai/artifact/QGhg35uPYQE2q4crhg2uFQ). For working on the code, start with [CLAUDE.md](CLAUDE.md) (setup, commands, conventions), [docs/handoff.md](docs/handoff.md) (open threads) and [docs/ui-inventory.md](docs/ui-inventory.md) (the GUI as it stands). What Graven makes things for, and what follows for its exports: [docs/production-focus.md](docs/production-focus.md).

## Status

Early, with a working editor. For the full inventory, what is agreed but not built, and the gaps against the goals above, see [docs/status.md](docs/status.md).

**Legend engine (glyphic).**
- Legends entered in LaTeX as KaTeX takes it, or a Typst-style syntax, both to the same objects (`graven parse` prints them, `graven label` sets one). Text with `$…$` has math between the dollars; an equation is all math. An element's overrides are kept in the source in Graven's call form: `\set(scale: 1.2){x}`.
- Text styles as glyphic style contexts: faces by role (text, italic, bold, math, fallbacks), parameter rules, bases; math font packages (`stix-two`, `libertinus`) as ready-made faces and rules.
- HarfBuzz shaping and exact glyph outlines (lines, quadratics, cubics).
- Scripts, `\frac` (stacked, slashed, diagonal), `\sqrt`, large operators with limits, fences, accents, relative rotation, and TeX atom-class spacing.
- Bold and italic text and bold math; operator names.
- Line breaks at spaces, soft hyphens, relations and binary operators; tracks straight or curved, rows or columns.

**Layout library.**
- **Canvas:** in mm, inches or mils, with frames, views, layers, images and groups.
- **Panels:** with margins and compliance checks, made from closed paths with cutouts.
- **Tiles:** made from tile prototypes.
- **Tracks:**
  - rows or columns along a path, with one flow each of tiles, text, equations, breaks and paragraphs;
  - tracks can be threaded so one flow runs through several, across panels too.
- **Constraints:** parametric constraints between object features, solved per axis.
- **RTF import:** RTF text can be imported into a flow.

**GUI editor (DVUI and SDL3).**
- Opens on a canvas, with overlay panes for the tree, tools and properties.
- Text and equations are edited in place in flows, like a word processor:
  - Ctrl+\ starts equation mode, which builds an equation in the expression line;
  - Tab steps through an equation's slots.
- **Selection and moving:** Ctrl-click selects. Moves and resizes stay within constraints.
- **Background reflow:** changes that spread across pages reflow on a worker thread.
- **Export:** File › Export SVG writes the canvas.
- **Text display:** glyphs drawn from multi-channel distance fields (made off the drawing thread, at three resolutions), crisp on the pixel grid; exact outlines remain the truth for export and checks.

**Documents.**
- `.gnf` files keep their undo history across saves.
- Unsaved work is autosaved and offered back after a crash.
- A file changed by another session is never written over without asking.
- `graven dump` prints a document as text, and `graven compact` drops its history.

**Fonts.**
- `graven-fonts` and the editor's Fonts window index, search and compare installed fonts and set them as text styles' faces.

**Manufacture.**
- **Colour 3D printing:** each part has a stack of layer operations (add, subtract, inlay), built into one closed mesh per colour and height range and written as 3MF (`graven export [--parts colours|bands] [--bed bottom|top] <document> <out.3mf>`, or File › Export panel as 3MF); `graven-fab <document> <out.step>` (built with OCCT, `zig build fab`) writes the same parts as STEP solids.

**Examples.** Documents in `examples/`: a PC keyboard, the HP-15C keypad from EverCalc's measurements (`graven export examples/hp15c.gnf hp15c.svg`, or `.3mf`), a Eurorack panel and hexagonal game tiles; `examples/features/` holds one small document for each thing Graven does, and `examples/starters/` those the start screen and its guide open. `zig build test` opens, lays out and saves them all.

**Not yet built.**
- **Design-rule checks and per-process output:** not started beyond a layer-height flag.
- **Manufacture mode in the GUI.**
- **Proof sheet.**
- **Engine v2 against v1:** weight matching of member faces, spacing by ink, drawn arrows, math alphabets (\mathbb), MATH-table size variants; see the blueprint.

## Layout

| Path | What |
| --- | --- |
| `lib/geom` | Planar geometry: points, affine transforms, segments (line, quad, cubic, conic), contours, exact areas and bounds; exact booleans, overlap removal, earcut, outline growth, MSDF fields; `spring`, the 1-D tension solver |
| `lib/font` | Font library: a thin Zig layer over HarfBuzz (faces from bytes, outlines in font units, measured metrics) |
| `lib/layout` | Layout library: `model` (panels, tracks and their flows, tile prototypes and their tracks, tiles, actions), `art` (tile art drawn at 1u and stretched), `place` (the flow pass, solve and label cache), `fonts` (styles' fonts resolved, math packages), `legend` (legends set by glyphic), `render` (the placed glyphs and rules legends are set into), `edit` (editing a run's source in place), `fab` and `threemf` (colour FDM), `output` (SVG), `drc` (margins) |
| `lib/sketch` | Parametric sketches and their solver |
| `lib/glyphic` | The legend engine: legends as objects with typed parameters resolved through style contexts; LaTeX and Typst entry; layout, ground and setting |
| `apps/gui` | GUI editor on DVUI over SDL3 |
| `docs` | Project notes: [status.md](docs/status.md), what exists today and what is still to come |
| `examples` | Example parts (HP-15C keypad, PC keyboard, Eurorack panel, hex tiles), read-only, with their fonts, keycap models and tests (see `examples/README.md`) |
| `lib/testdata` | Test fonts with known glyph areas, made by `tools/make-test-fonts.py` |
| `apps/cli` | `graven` command-line tool |
| zparades | [github.com/Mnemopyx/zparades](https://github.com/Mnemopyx/zparades) (LGPL-3.0-or-later), a package in `build.zig.zon` pinned by commit: Graven's geometric core, split from Graven 2026-12-10 with its history. Exact 2D geometry (curves, wires, regions, booleans, the planar operations), constraints, parametric sketches, the builder, and its OCCT side over generated direct Zig bindings to OCCT 8 (solids, STEP, meshes, glTF, OBJ); its own build pins the prebuilt OCCT archives. What Graven uses of it: [docs/zparades.md](docs/zparades.md) |
| `bridge/occt` | Graven's uses of OCCT through the topology library's OCCT side: parts as solids (`fab.zig`, graven-fab), the 3D views (`view3d.zig`) |

Planned application not yet started: the proof sheet. Libraries never touch the file system or console; applications do.

## Building

Requires Zig 0.17.0.

```sh
zig build            # builds the graven CLI
zig build test       # library tests
zig build run -- svg <font file> "<text>" <cap mm> out.svg   # one run of text as SVG
zig build run -- parse 'Area $\pi r^2$'                          # a legend's objects
zig build run -- label <upright> <italic|-> <cap mm> '$x_i^2$' out.svg [fallback ...]   # a legend set
zig build run -- keyboard examples/fonts/Inter-Medium.otf out.svg                 # the sample PC keyboard
zig build gui        # builds and runs the GUI editor (fetches DVUI and SDL3 on first use)
zig build run -- label --width 12 --centre <upright> - 3 'CAPS LOCK' out.svg         # wrapped in a 12 mm box
```

HarfBuzz 15.1.0 is fetched by `zig build` (pinned in `build.zig.zon`) and built from its amalgamated source with `zig c++`, so no system HarfBuzz is needed.

The GUI needs an X11 or Wayland display. DVUI is pre-1.0, so it is pinned to a commit in `build.zig.zon` as a lazy dependency: plain `zig build` and `zig build test` never fetch it.

### Fonts for math

Equations need a math font. Graven's math font packages (`lib/layout/fonts.zig`) are named sets of faces from one family, each face with a role: text, the math face (its OpenType MATH table gives the math constants; it also sets symbols), Greek, and variables. The first, **STIX Two**, sets text in Geist SemiBold, Greek in STIX Two Text Bold, variables in TeX Gyre Schola Bold Italic (1.15 times), and symbols and the constants from STIX Two Math 2.12 (the choices of EverCalc's legend tool). Fetch its faces, pinned by SHA-256, with:

```sh
scripts/fetch-fonts.py          # into fonts/ (git ignores it), or $GRAVEN_FONTS
zig build run -- export examples/hp15c.gnf hp15c.svg   # the HP-15C, set in STIX Two
```

A missing glyph is reported, never taken silently from a system font.

### OCCT

OCCT 8.0.1 is part of Graven: the GUI (its 3D manufacturing views, STEP files and 3D references), `graven-fab` and the bridge test link it. A build fetches a prebuilt static OCCT for its target (below) on first use, so nothing needs doing for Linux x86-64 or Windows x86-64. The command-line tools (`graven`, `graven-fonts`) do not need it.

**macOS** has no prebuilt OCCT until after the first release: `zig build -Dtarget=aarch64-macos` builds the command-line tools, and the GUI and `graven-fab` steps say to build OCCT on a Mac with the script below and pass `-Docct=<prefix>`.

OCCT comes through zparades: its `build.zig.zon` pins the prebuilt archives per target, its `scripts/build-occt.sh` builds one (the same zig, libc++, baseline CPU; about 17 minutes on 4 cores), and its **OCCT prebuilt** workflow publishes them. Graven's `-Docct=<prefix>` is passed on to it. `zig build occt-test` runs zparades' OCCT test against the OCCT Graven links.

To work on zparades and Graven together, check zparades out beside Graven and build Graven against it with Zig's own override:

```sh
zig build --fork=../zparades gui-build
```

When the zparades change is pushed, pin Graven to its commit: `zig fetch --save git+https://github.com/Mnemopyx/zparades#<commit>` (in a cloud session, where Zig cannot fetch through the proxy, `zig fetch <a clean git archive of that commit>` gives the hash and caches it; `scripts/zig-prefetch.py` fetches it afterwards).

## Licence

The libraries (`lib/`, `bridge/`) are under the GNU Lesser General Public License, version 3 or later; the applications (`apps/`) and everything else under the GNU Affero General Public License, version 3 or later. See [LICENSE](LICENSE) and the texts in `LICENSES/`. What you make with Graven is yours. Third-party packages and fonts keep their own licences, as do the libraries Graven depends on by commit: [zparades](https://github.com/Mnemopyx/zparades) and [Castle](https://github.com/Mnemopyx/castle), the AssemblyScript compiler (both LGPL-3.0-or-later) and [gom4z](https://github.com/Mnemopyx/gom4z), the Graven Object Model (MIT, as Zig's runtime is).
