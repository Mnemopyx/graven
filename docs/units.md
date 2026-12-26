# Units for property values

Decided 2026-11-23 (the owner): a person may type a value with its unit in any size field; Graven keeps the value and its unit and converts when it needs to, not once on entry. There is one code path for this, so no field takes a unit another field of the same kind does not, and a unit added later works in every field at once.

Redesigned for 1.0 (Mnemopyx, 2026-12-20 and 21; thread "Settle the units design for 1.0"; GOM design doc, "Units (decided and built)"). The sections below "How it stood before" are history.

## The design for 1.0

- **Units are types, not values of an enum** (Mnemopyx: as Numbat lets people define units). gom4z's `units.zig` holds them: each unit declared with its symbol, aliases and size, SI prefixes interned on use, products and quotients made as units on first use. Every unit a STEP file may carry is built in and always available.
- **Length, Angle and the rest are interfaces a unit implements** (they decide how a value may be used), with dimension exponents underneath, so Area = Length², and same-exponent meanings (torque, energy) are kept apart once a value is named in a typed field.
- **A value keeps the unit it was given** (`Quantity{v, unit}`, 16 bytes; fields `Length`, `Angle` = `Measure(iface)`); nothing is stored canonical. `+` and `-` convert the right to the left's unit; products within an interface keep the left's unit.
- **Saved** as `{v, unit symbol}`; older files' bare numbers read as mm or degrees.
- **Every measurement field** shows its own unit in a pop-up (Settings › Units chooses which length units the pop-ups offer); `measure_units`, zparades' `Unit` enum and gom4z's context unit `u` are retired.
- **Plain-number positions** (origins, shape parameters) show in the part's units; their pop-up sets the part's units.
- **π rad** is an angle unit: typed and shown as `π/2`, `3π/4`. Degrees stay the default.

## Default units (Settings, Mnemopyx 2026-12-21)

Settings › General has a default length unit (any offered length unit) and a default angle unit (°, rad, π rad, mrad); preferences `units.default_length` and `units.default_angle`. A value typed in a unit keeps it.

Mnemopyx, 2026-12-21: "Default units should be applied when creating a new sketch or canvas. This will set units pop-ups to default to the default units." Each space (canvas, frame, a sketch's own space) has its own units, `Space.units` (`measure.SpaceUnits`, saved as symbols; `Model.unitsOf`), set from the defaults when it is made; a space from an older file has none and uses the part's units and degrees. In it:

- plain lengths and angles (origins, turns) show in its units, and their pop-ups (every offered length unit; the angle units) set its units (`setSpaceUnits`, undoable);
- new panels and tracks are measured in its units (`measure.freshenIn`: lengths still in mm and angles still in degrees converted);
- the pointer's position in the status bar is in its length unit.
- new grids are measured in its units;
- a sketch's dimensions, the values its drawing tools take (x, y, length, angle) and its path lengths are shown and typed in its space's units (Mnemopyx 2026-12-21: "apply this to grids and sketch geometry"); the sketch still solves in mm and radians.

Changing the defaults later leaves existing spaces as they are. A new part still starts in the part units nearest the default length (mm, in or mil), which the rulers use.

## Relative values: formulas, not units

Mnemopyx, 2026-12-20: "u is not a unit type, but a reference to a unitized value"; "scaling is code. It's like what a formula does in a cell."

- **`u`**: a tile track's sizes in u are formulas bound to the field (`=16*u`, typed `16 u`), `u` the track's own; changing the track's u moves them.
- **`em`** (built 2026-12-21): a text track's size typed `1.5 em` is the formula `=1.5*em`, `em` its style's em size (from its cap height until its font is resolved); resizing the style moves it.
- **What may be typed, the same everywhere** (2026-12-26): every number field in Properties, the ribbon and prompts, a sketch's dimensions and its values box read through one function, `typed_units.read`: `12` or `12,5` in the unit shown; `1in` in that unit; `+2`, `+2pt` added to the value; `-2` a negative number, or taken from the value where nothing negative is allowed; `120%` that share of it; `+10%`, `-10%` that much more or less. (Before, `-5` in a position moved it by 5, `+10%` in a measurement gave a tenth of it, and the values box took digits only.)
- **A leading's `+2pt`, `120%`** is kept as typed (`typed_units.Quantity.relative`, a share) and resolved against the font size when used.

## Units in formulas (light, Mnemopyx 2026-12-21)

Formulas (sheet cells, bindings, sketch parameters and dimension expressions) take numbers with units: `=2in + 3mm`, `90deg - 30deg`, `w = 1in + 2mm`. The interpreter works in mm and degrees; a formula's result keeps the unit of its first operand for display (through `+`, `-`, `min`, `max`, products and quotients by plain numbers, and references to other formulas), so `=A1 * 2` of an inch value shows in inches. A unit divided by a unit gives a plain number; no areas or speeds (the interpreter is to be replaced by Wasm codegen). A bound length field takes its formula's unit.

## Sketch parameters

- A sketch's parameter is a value (`w = 30mm`) or a formula of other parameters, sheet cells (`Mine.M3.Clearance_loose * 12`), another sketch's parameter or named dimension (`Base_plate.w`), or one of its own named dimensions (what it measures, external geometry's too). Sketches reading each other settle over passes; a loop stops.
- Not yet: sketch inputs as references on the reactive model (they are re-read each sync).

## How it stood before (2026-11-26)

- Every measurement in Properties had its unit in a pop-up; each measurement's chosen unit was kept by the object's ID and element id (`Model.measure_units`), the value stored in base units. Retired 2026-12-20: the value now carries its unit.
- One widget, in `apps/gui/fields.zig`: `unitNumberField` and `quantityField`. The pop-up's id is the field's with `:unit` (`r.choose("panel.width:unit", "in")` in the GUI tests).

## Later

- Fields still without the pop-up: an expression object's parameters (their unit is glyphic's), lists of sizes ("Widths, u"), the tools' options above Properties.
- Default units for more of what is made new (grids, sketch geometry); `px` at a stated resolution; turns.
