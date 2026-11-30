# Production focus

Decided by the owner on 2026-11-30. Graven makes things for two kinds of production, and its processes, checks and exports are chosen for them.

## 1. Devices and processes you own or rent time on

Consumer and low-end commercial machines, for prototyping a design, making one-offs and very small runs:

- **FDM printers** (colour by filament: Graven's `fdm` process, 3MF out).
- **Desktop and small-shop lasers** (CO2 and diode; `laser_cut`, `laser_engrave`; SVG out).
- **Craft blade cutters** (the `blade_cut` process being designed: drag or rotary blades on a mat, print-then-cut by optical marks).
- **Home and office printers** (inkjet, laser, and flatbed UV where a maker space has one; the `print` process: images past the cut by their bleed, registration marks for the cutter).
- **Waterjet and router time** bought by the hour at a maker space or a job shop.

What follows: output is what the machine's own software takes, usually SVG (or DXF, 3MF, PNG), sized 1:1 and named plainly. The machine's software does its own compensation (kerf, blade offset); Graven's checks predict what the machine can and cannot make (minimum hole, gap, corner, piece) so a first try works. Registration marks are the cutter's own scheme, drawn where the cutting profile asks.

## 2. Production houses taking orders from one piece to a large run

Services that accept files and make the part: print and die-cut (game components, puzzles, cards, stickers), PCB and front-panel makers, sheet-metal, laser and waterjet services, engraving and UV-print services.

What follows: their files are an exchange standard, not a machine's format:

- **Print:** PDF/X (PDF/X-4 now; PDF/X-1a where a house still asks for it), CMYK with a stated output intent (FOGRA39/51 in Europe, GRACoL/CRPC6 in North America), images at 300 ppi at final size, a **3 mm (1/8 in) bleed** past the trim, a safe zone inside it, TrimBox and BleedBox set.
- **Cut lines:** a die line or cut path as a **named spot colour** set to overprint and never printed (names the house gives: *CutContour*, *Dieline*, *Thru-cut*, *Kiss-cut*, *Crease*), on its own layer, or as a separate PDF or DXF for the die maker.
- **Marks:** crop marks and print registration marks (in every separation) outside the bleed; for digitally cut sheets, the cutter's optical marks; nicks or ties (Graven's tabs) where the house wants pieces held in the sheet.
- **Fabrication:** DXF or STEP for sheet metal and machining, Gerber for PCBs, each to the house's own design rules (their minimum features become a process profile).

The house's published specification is a process profile in Graven, so a design is checked against it before it is sent.

## Out of scope

High-end in-house industrial production: running a press line, plate making, press colour control, imposition and job tickets (JDF), MES and machine scheduling. A production house does those; Graven hands it a correct file.

## Background: how printed game pieces and puzzles are made

Notes behind the export choices above.

- **Large runs** are printed by **sheetfed offset lithography** (CMYK plus spot colours, plates per colour), the printed sheet laminated ("mounted") onto greyboard (puzzles about 1.5 to 2 mm; game tiles and punchboards 2 to 3 mm), coated or varnished, then **die-cut** on a platen press with a steel-rule die (a puzzle die for puzzles). Tokens stay in the punchboard on small uncut nicks. A backer sheet on the other face keeps the board from warping.
- **Short runs and print on demand** use **digital presses** (toner or liquid ink) or **UV flatbed inkjet** straight onto board, then a **digital flatbed cutter** (oscillating knife or router) or a laser, following the file's cut path: no die to make.
- **Print to print registration** is held by the press and checked with registration marks and colour control strips (ISO 12647-2 is the process standard; G7 is the North American calibration method).
- **Print to cut registration** is mechanical on a die-cutting press (the sheet's gripper and side lay edges: expect about ±0.5 to 1 mm), which is why bleed is 3 mm and nothing important sits near the cut. A digital cutter instead finds printed optical marks with a camera and fits the cut to them, so registration is tighter but the marks' shapes and positions are the cutter's.
