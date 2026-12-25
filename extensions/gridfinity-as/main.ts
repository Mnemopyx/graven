// The Gridfinity bin generator (extensions/gridfinity/main.zig) written
// again in AssemblyScript over the prototype SDK: an example of an
// extension in it. Same measurements, same operations.

import { Path, Face, Wire, Solid, Plane, Box3, Arguments, result, log } from "../../sdk/assemblyscript/graven";
export { op_input } from "../../sdk/assemblyscript/graven";

const pitch = 42.0;
const clearance = 0.5;
const unitHeight = 7.0;
const baseHeight = 4.75;
const foot = 35.6;
const footR = 0.8;
const outerR = 3.75;
const wall = 1.2;
const floorThickness = 1.2;
const notchDepth = 12.0;

/// One cell's base: the stepped chamfer swept round the foot, the inside filled.
function base(): Solid {
  const footWire = Wire.roundRect(foot, foot, footR);
  const chamfer = Face.polygon([0, 0, 0.8, 0.8, 0.8, 2.6, 2.95, baseHeight, 0, baseHeight]);
  return chamfer.sweep(footWire) + footWire.face().extrude(0, baseHeight);
}

function build(nx: i32, ny: i32, nh: i32, lip: bool, fillet: f64, notch: bool): Solid {
  const w = pitch * nx - clearance;
  const d = pitch * ny - clearance;
  const top = unitHeight * nh;

  const one = base();
  let bin = one.moved(-pitch * (nx - 1) / 2, -pitch * (ny - 1) / 2);
  for (let i = 0; i < nx; i++) for (let j = 0; j < ny; j++) {
    if (i == 0 && j == 0) continue;
    bin = bin + one.moved(pitch * (i - (nx - 1) / 2.0), pitch * (j - (ny - 1) / 2.0));
  }

  const outer = Wire.roundRect(w, d, outerR);
  const cavity = Wire.roundRect(w - 2 * wall, d - 2 * wall, outerR - wall).face()
    .extrude(baseHeight + floorThickness, top + 1);
  bin = bin + outer.face().extrude(baseHeight, top) - cavity;

  if (fillet > 0) {
    const z = baseHeight + floorThickness;
    bin = bin.fillet(new Box3(-w / 2 + wall, -d / 2 + wall, z, w / 2 - wall, d / 2 - wall, z), fillet);
  }
  if (lip) {
    const profile = Face.polygon([0, top, 0, top + 4.4, -0.7, top + 3.7, -0.7, top + 1.9, -2.6, top]);
    bin = bin + profile.sweep(outer);
  }
  if (notch) {
    const half = 10.0;
    const low = top - notchDepth;
    const u = Path.from(-half, top + 6)
      .lineTo(-half, low + half)
      .arcAbout(0, low + half, half, low + half)
      .lineTo(half, top + 6)
      .close()
      .face();
    const frontWall = new Plane(0, -d / 2, 0, 1, 0, 0, 0, -1, 0);
    bin = bin.cutFace(frontWall, u, -(wall + 2.6), 1);
  }
  return bin;
}

export function make(x: i32, y: i32, h: i32, lip: i32, fillet: f64, notch: i32): i32 {
  if (x < 1 || y < 1 || h < 1 || x > 8 || y > 8 || h > 20) return 1;
  if (!(fillet >= 0 && fillet <= outerR - wall - 0.05)) return 1;
  result(build(x, y, h, lip != 0, fillet, notch != 0));
  __collect(); // every intermediate shape's handle released now, not later
  return 0;
}

/// Runs the operation of schema.json on the arguments Graven has written:
/// 0 made, 1 they are refused.
export function op_run(len: usize): i32 {
  const args = new Arguments(len);
  if (!args.valid) return 1;
  return make(
    <i32>args.number("x", 2), <i32>args.number("y", 1), <i32>args.number("h", 3),
    args.flag("lip", true) ? 1 : 0, args.number("fillet", 2), args.flag("notch", false) ? 1 : 0,
  );
}

export function init(): void {
  log("Gridfinity bin generator (AssemblyScript): loaded");
}
