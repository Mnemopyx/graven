// Graven geometry for AssemblyScript extensions: a prototype SDK
// (investigation, 2026-12-09; not an agreed API). Thin classes over the
// host imports of module "graven_geom" (bridge/occt/wasm_geom.zig), in the
// manner of build123d's algebra mode: shapes are values, `+` fuses, `-`
// cuts, `&` keeps what is common, and every operation returns a new shape.
//
// Shapes live on the host; an object here holds a handle. When the
// collector frees the object, `__finalize` releases its handle, so an
// extension never calls `release` (the host also frees what is left when
// a call ends). A failed host call aborts the run with the host's message
// (AssemblyScript has no exceptions to catch).

// ── host imports ────────────────────────────────────────────────────────

@external("graven_geom", "path_new") declare function g_path_new(out: usize): i32;
@external("graven_geom", "path_move") declare function g_path_move(p: u32, x: f64, y: f64): i32;
@external("graven_geom", "path_line") declare function g_path_line(p: u32, x: f64, y: f64): i32;
@external("graven_geom", "path_arc_centre") declare function g_path_arc_centre(p: u32, cx: f64, cy: f64, x: f64, y: f64, cw: u32): i32;
@external("graven_geom", "path_arc_through") declare function g_path_arc_through(p: u32, tx: f64, ty: f64, x: f64, y: f64): i32;
@external("graven_geom", "path_tangent_arc") declare function g_path_tangent_arc(p: u32, x: f64, y: f64): i32;
@external("graven_geom", "path_cubic") declare function g_path_cubic(p: u32, x1: f64, y1: f64, x2: f64, y2: f64, x: f64, y: f64): i32;
@external("graven_geom", "path_close") declare function g_path_close(p: u32): i32;
@external("graven_geom", "path_wire") declare function g_path_wire(p: u32, out: usize): i32;
@external("graven_geom", "round_rect") declare function g_round_rect(cx: f64, cy: f64, w: f64, h: f64, r: f64, out: usize): i32;
@external("graven_geom", "polygon") declare function g_polygon(pts: usize, n: usize, out: usize): i32;
@external("graven_geom", "face") declare function g_face(wire: u32, out: usize): i32;
@external("graven_geom", "sweep") declare function g_sweep(face: u32, wire: u32, out: usize): i32;
@external("graven_geom", "extrude") declare function g_extrude(face: u32, z0: f64, z1: f64, out: usize): i32;
@external("graven_geom", "fuse") declare function g_fuse(a: u32, b: u32, out: usize): i32;
@external("graven_geom", "cut") declare function g_cut(a: u32, b: u32, out: usize): i32;
@external("graven_geom", "common") declare function g_common(a: u32, b: u32, out: usize): i32;
@external("graven_geom", "translate") declare function g_translate(s: u32, dx: f64, dy: f64, dz: f64, out: usize): i32;
@external("graven_geom", "fillet_in") declare function g_fillet_in(s: u32, x0: f64, y0: f64, z0: f64, x1: f64, y1: f64, z1: f64, r: f64, out: usize): i32;
@external("graven_geom", "chamfer_in") declare function g_chamfer_in(s: u32, x0: f64, y0: f64, z0: f64, x1: f64, y1: f64, z1: f64, d: f64, out: usize): i32;
@external("graven_geom", "cut_faces") declare function g_cut_faces(s: u32, plane: usize, n: usize, face: u32, d0: f64, d1: f64, out: usize): i32;
@external("graven_geom", "volume") declare function g_volume(s: u32, out: usize): i32;
@external("graven_geom", "release") declare function g_release(h: u32): i32;
@external("graven_geom", "result") declare function g_result(s: u32): i32;
@external("graven_geom", "error") declare function g_error(buf: usize, len: usize): i32;
@external("graven", "log") declare function g_log(p: usize, len: usize): void;

// ── plumbing ────────────────────────────────────────────────────────────

// Room for the host's out-parameters: a handle or an f64.
const OUT: usize = memory.data(8);

/// A line in Graven's log (UTF-16 here, UTF-8 there).
export function log(msg: string): void {
  const b = String.UTF8.encode(msg);
  g_log(changetype<usize>(b), <usize>b.byteLength);
}

function check(status: i32, what: string): void {
  if (status == 0) return;
  const buf = new ArrayBuffer(200);
  const n = g_error(changetype<usize>(buf), 200);
  const why = n > 0 ? String.UTF8.decodeUnsafe(changetype<usize>(buf), <usize>n) : "";
  log(what + " failed (" + status.toString() + "): " + why);
  unreachable();
}

function handle(status: i32, what: string): u32 {
  check(status, what);
  return load<u32>(OUT);
}

/// The `abort` AssemblyScript calls (bounds, assertions), to Graven's log
/// rather than an import from "env" (`--use abort=<this file>/graven_abort`).
export function graven_abort(msg: string | null, file: string | null, line: u32, col: u32): void {
  log("abort: " + (msg ? msg : "") + " at " + (file ? file : "?") + ":" + line.toString());
  unreachable();
}

// ── an operation's arguments ─────────────────────────────────────────────

const INPUT_SIZE: usize = 4096;
const INPUT: usize = memory.data(4096);

/// Room for `len` bytes of arguments, or 0: Graven writes them there before
/// it calls `op_run(len)`. An extension with operations exports this too.
export function op_input(len: usize): usize {
  return len <= INPUT_SIZE ? INPUT : 0;
}

/// What an operation is given: a JSON object, its values by name. Those
/// that are objects or lists themselves are passed over.
export class Arguments {
  /// Whether it could be read.
  valid: bool = false;
  private values: Map<string, string> = new Map();
  private text: string = "";
  private at: i32 = 0;

  /// Those in the `len` bytes that `op_run` is told of.
  constructor(len: usize) {
    if (len <= INPUT_SIZE) {
      this.text = String.UTF8.decodeUnsafe(INPUT, len);
      this.valid = this.object();
    }
  }

  number(name: string, otherwise: f64): f64 {
    return this.values.has(name) ? parseFloat(this.values.get(name)) : otherwise;
  }
  flag(name: string, otherwise: bool): bool {
    return this.values.has(name) ? this.values.get(name) == "true" : otherwise;
  }
  string(name: string, otherwise: string): string {
    return this.values.has(name) ? this.values.get(name) : otherwise;
  }

  /// The next character that is no space; 0 at the end.
  private next(): i32 {
    while (this.at < this.text.length && this.text.charCodeAt(this.at) <= 32) this.at++;
    return this.at < this.text.length ? this.text.charCodeAt(this.at) : 0;
  }
  private take(c: i32): bool {
    if (this.next() != c) return false;
    this.at++;
    return true;
  }

  private object(): bool {
    if (!this.take(0x7b)) return false; // {
    if (this.take(0x7d)) return this.next() == 0; // }
    do {
      const name = this.quoted();
      if (name === null || !this.take(0x3a)) return false; // :
      const c = this.next();
      if (c == 0x22) {
        const value = this.quoted();
        if (value === null) return false;
        this.values.set(name, value);
      } else if (c == 0x7b || c == 0x5b) {
        if (!this.pass()) return false;
      } else {
        const from = this.at;
        while (this.at < this.text.length && !this.ends(this.text.charCodeAt(this.at))) this.at++;
        if (this.at == from) return false;
        this.values.set(name, this.text.substring(from, this.at));
      }
    } while (this.take(0x2c)); // ,
    return this.take(0x7d) && this.next() == 0;
  }

  private ends(c: i32): bool {
    return c <= 32 || c == 0x2c || c == 0x7d;
  }

  /// Past an object or a list.
  private pass(): bool {
    let depth = 0;
    for (let c = this.next(); c != 0; c = this.next()) {
      if (c == 0x22) {
        if (this.quoted() === null) return false;
        continue;
      }
      this.at++;
      if (c == 0x7b || c == 0x5b) depth++;
      else if ((c == 0x7d || c == 0x5d) && --depth == 0) return true;
    }
    return false;
  }

  /// A string; null: there is none, or it does not end.
  private quoted(): string | null {
    if (!this.take(0x22)) return null;
    let out = "";
    let from = this.at;
    while (this.at < this.text.length) {
      const c = this.text.charCodeAt(this.at);
      if (c == 0x22) return out + this.text.substring(from, this.at++);
      if (c != 0x5c) { // not a backslash
        this.at++;
        continue;
      }
      out += this.text.substring(from, this.at);
      const e = this.text.charAt(this.at + 1);
      this.at += 2;
      if (e == "u") {
        out += String.fromCharCode(<i32>parseInt(this.text.substr(this.at, 4), 16));
        this.at += 4;
      } else out += e == "n" ? "\n" : e == "t" ? "\t" : e == "r" ? "\r" : e == "b" ? "\b" : e == "f" ? "\f" : e;
      from = this.at;
    }
    return null;
  }
}

// ── shapes ──────────────────────────────────────────────────────────────

/// Anything held on the host by a handle. Released when collected.
export abstract class Shape {
  constructor(public readonly h: u32) {}
}

/// The collector's hook: a shape's handle released when the shape goes.
// @ts-ignore: decorator
@global function __finalize(ptr: usize): void {
  // Every collected object comes here; only shapes hold handles.
  if (Shape_is(ptr)) g_release(load<u32>(ptr));
}

function Shape_is(ptr: usize): bool {
  const id = load<u32>(ptr - 8); // the object header's rtId (OBJECT.rtId)
  return id == idof<Wire>() || id == idof<Face>() || id == idof<Solid>();
}

/// Connected oriented edges in a plane, open or closed (OCCT's sense).
export class Wire extends Shape {
  /// A rounded rectangle centred on (cx, cy).
  static roundRect(w: f64, h: f64, r: f64, cx: f64 = 0, cy: f64 = 0): Wire {
    return new Wire(handle(g_round_rect(cx, cy, w, h, r, OUT), "round_rect"));
  }
  /// The face this closed wire bounds.
  face(): Face {
    return new Face(handle(g_face(this.h, OUT), "face"));
  }
}

/// A wire drawn step by step: each call adds an edge and returns the
/// builder, so a path reads as one chain. Edges keep how they were drawn.
export class Path {
  private p: u32;
  constructor(x: f64, y: f64) {
    this.p = handle(g_path_new(OUT), "path_new");
    check(g_path_move(this.p, x, y), "path_move");
  }
  static from(x: f64, y: f64): Path { return new Path(x, y); }
  lineTo(x: f64, y: f64): Path { check(g_path_line(this.p, x, y), "line"); return this; }
  /// An arc about (cx, cy) to (x, y), anticlockwise unless `cw`.
  arcAbout(cx: f64, cy: f64, x: f64, y: f64, cw: bool = false): Path {
    check(g_path_arc_centre(this.p, cx, cy, x, y, cw ? 1 : 0), "arc"); return this;
  }
  arcThrough(tx: f64, ty: f64, x: f64, y: f64): Path { check(g_path_arc_through(this.p, tx, ty, x, y), "arc"); return this; }
  tangentArcTo(x: f64, y: f64): Path { check(g_path_tangent_arc(this.p, x, y), "arc"); return this; }
  cubicTo(x1: f64, y1: f64, x2: f64, y2: f64, x: f64, y: f64): Path {
    check(g_path_cubic(this.p, x1, y1, x2, y2, x, y), "cubic"); return this;
  }
  close(): Path { check(g_path_close(this.p), "close"); return this; }
  wire(): Wire {
    const w = new Wire(handle(g_path_wire(this.p, OUT), "path"));
    g_release(this.p);
    this.p = 0;
    return w;
  }
  face(): Face { return this.wire().face(); }
}

/// A planar region (outer boundary and holes).
export class Face extends Shape {
  /// A polygon from x, y pairs.
  static polygon(pts: StaticArray<f64>): Face {
    return new Face(handle(g_polygon(changetype<usize>(pts), <usize>pts.length, OUT), "polygon"));
  }
  /// Swept straight up from z0 to z1.
  extrude(z0: f64, z1: f64): Solid {
    return new Solid(handle(g_extrude(this.h, z0, z1, OUT), "extrude"));
  }
  /// Swept along a wire (u to the spine's right, outward on an
  /// anticlockwise wire; v up).
  sweep(along: Wire): Solid {
    return new Solid(handle(g_sweep(this.h, along.h, OUT), "sweep"));
  }
}

/// A plane for drawing on a solid: origin, x direction, normal.
export class Plane {
  constructor(
    public ox: f64, public oy: f64, public oz: f64,
    public xx: f64, public xy: f64, public xz: f64,
    public nx: f64, public ny: f64, public nz: f64,
  ) {}
}

/// A box in space, for picking the edges an operation acts on.
export class Box3 {
  constructor(public x0: f64, public y0: f64, public z0: f64, public x1: f64, public y1: f64, public z1: f64) {}
}

export class Solid extends Shape {
  @operator("+") fuse(o: Solid): Solid { return new Solid(handle(g_fuse(this.h, o.h, OUT), "fuse")); }
  @operator("-") cut(o: Solid): Solid { return new Solid(handle(g_cut(this.h, o.h, OUT), "cut")); }
  @operator("&") common(o: Solid): Solid { return new Solid(handle(g_common(this.h, o.h, OUT), "common")); }

  moved(dx: f64, dy: f64, dz: f64 = 0): Solid {
    return new Solid(handle(g_translate(this.h, dx, dy, dz, OUT), "translate"));
  }
  /// Every edge lying wholly in `box` rounded to radius r.
  fillet(box: Box3, r: f64): Solid {
    return new Solid(handle(g_fillet_in(this.h, box.x0, box.y0, box.z0, box.x1, box.y1, box.z1, r, OUT), "fillet"));
  }
  chamfer(box: Box3, d: f64): Solid {
    return new Solid(handle(g_chamfer_in(this.h, box.x0, box.y0, box.z0, box.x1, box.y1, box.z1, d, OUT), "chamfer"));
  }
  /// A face drawn on `plane` swept along its normal from d0 to d1 and cut out.
  cutFace(plane: Plane, f: Face, d0: f64, d1: f64): Solid {
    return new Solid(handle(g_cut_faces(this.h, changetype<usize>(plane), 9, f.h, d0, d1, OUT), "cut_faces"));
  }
  get volume(): f64 {
    check(g_volume(this.h, OUT), "volume");
    return load<f64>(OUT);
  }
}

/// Hands a solid to Graven as the extension's result.
export function result(s: Solid): void {
  check(g_result(s.h), "result");
  // Graven owns it now: forget the handle so the finalizer leaves it.
  store<u32>(changetype<usize>(s), 0);
}
