//! An example Graven extension (the owner, 2026-12-06): a Gridfinity bin
//! generator, written against Graven's geometry imports (module
//! "graven_geom": zparades' src/script/host.zig) and its widget imports
//! (module "graven": apps/gui/wasm_widgets.zig), built for
//! wasm32-freestanding. Gridfinity is an open modular storage system
//! (42 mm grid, 7 mm height units); the measurements here follow its
//! published base and lip profiles, simplified (no magnet holes yet).
//!
//! A bin: for each grid cell a base, its stepped chamfer (0.8 at 45°,
//! 1.8 upright, 2.15 at 45°) swept round a 35.6 mm rounded foot and the
//! inside filled; on them a body 0.5 mm under the grid, corner radius
//! 3.75, its cavity 1.2 mm in; round its top a stacking lip swept inward.
//!
//! `make(x, y, h, lip)` builds one and hands it to Graven (`result`).
//! The extension declares that as an operation with a parameter schema
//! (`schema.json`, packaged as section `graven.schema`) and draws no widgets: Graven makes its panel.

const std = @import("std");

const geom = struct {
    extern "graven_geom" fn path_new(out: *u32) i32;
    extern "graven_geom" fn path_move(p: u32, x: f64, y: f64) i32;
    extern "graven_geom" fn path_line(p: u32, x: f64, y: f64) i32;
    extern "graven_geom" fn path_arc_centre(p: u32, cx: f64, cy: f64, x: f64, y: f64, cw: u32) i32;
    extern "graven_geom" fn path_wire(p: u32, out: *u32) i32;
    extern "graven_geom" fn polygon(pts: [*]const f64, n: usize, out: *u32) i32;
    extern "graven_geom" fn face(wire: u32, out: *u32) i32;
    extern "graven_geom" fn sweep(face: u32, wire: u32, out: *u32) i32;
    extern "graven_geom" fn extrude(face: u32, z0: f64, z1: f64, out: *u32) i32;
    extern "graven_geom" fn fuse(a: u32, b: u32, out: *u32) i32;
    extern "graven_geom" fn cut(a: u32, b: u32, out: *u32) i32;
    extern "graven_geom" fn translate(s: u32, dx: f64, dy: f64, dz: f64, out: *u32) i32;
    extern "graven_geom" fn fillet_in(s: u32, x0: f64, y0: f64, z0: f64, x1: f64, y1: f64, z1: f64, r: f64, out: *u32) i32;
    extern "graven_geom" fn path_close(p: u32) i32;
    extern "graven_geom" fn cut_faces(s: u32, plane: [*]const f64, n: usize, face: u32, d0: f64, d1: f64, out: *u32) i32;
    extern "graven_geom" fn volume(s: u32, out: *f64) i32;
    extern "graven_geom" fn release(h: u32) i32;
    extern "graven_geom" fn result(s: u32) i32;
    extern "graven_geom" fn @"error"(buf: [*]u8, len: usize) i32;
};

const ui = struct {
    extern "graven" fn log(p: [*]const u8, len: usize) void;
};

// Gridfinity's measurements, mm.
const pitch = 42.0;
const clearance = 0.5;
const unit_height = 7.0;
const base_height = 4.75;
const foot = 35.6;
const foot_r = 0.8;
const outer_r = 3.75;
const wall = 1.2;
const floor_thickness = 1.2;
/// The floor's fillet into the walls stays inside the cavity's rounded
/// corners (radius outer_r - wall).
const max_fillet = outer_r - wall - 0.05;

const Fail = error{Geometry};

/// A geometry call's status checked; its message logged when it failed.
fn ok(status: i32) Fail!void {
    if (status == 0) return;
    var buf: [200]u8 = undefined;
    const n = geom.@"error"(&buf, buf.len);
    var msg: [240]u8 = undefined;
    const line = std.fmt.bufPrint(&msg, "Gridfinity: failed ({d}): {s}", .{ status, buf[0..@intCast(@max(n, 0))] }) catch "Gridfinity: failed";
    ui.log(line.ptr, line.len);
    return error.Geometry;
}

/// A rounded rectangle about the origin, drawn edge by edge through the
/// host's path builder: four sides, each corner an arc about its centre.
fn roundRect(w: f64, h: f64, r: f64) Fail!u32 {
    var p: u32 = 0;
    try ok(geom.path_new(&p));
    defer _ = geom.release(p);
    const x0 = -w / 2;
    const x1 = w / 2;
    const y0 = -h / 2;
    const y1 = h / 2;
    try ok(geom.path_move(p, x0 + r, y0));
    try ok(geom.path_line(p, x1 - r, y0));
    try ok(geom.path_arc_centre(p, x1 - r, y0 + r, x1, y0 + r, 0));
    try ok(geom.path_line(p, x1, y1 - r));
    try ok(geom.path_arc_centre(p, x1 - r, y1 - r, x1 - r, y1, 0));
    try ok(geom.path_line(p, x0 + r, y1));
    try ok(geom.path_arc_centre(p, x0 + r, y1 - r, x0, y1 - r, 0));
    try ok(geom.path_line(p, x0, y0 + r));
    try ok(geom.path_arc_centre(p, x0 + r, y0 + r, x0 + r, y0, 0));
    var out: u32 = 0;
    try ok(geom.path_wire(p, &out));
    return out;
}

fn polygon(pts: []const f64) Fail!u32 {
    var out: u32 = 0;
    try ok(geom.polygon(pts.ptr, pts.len, &out));
    return out;
}

fn faceOf(w: u32) Fail!u32 {
    var out: u32 = 0;
    try ok(geom.face(w, &out));
    return out;
}

fn sweep(f: u32, w: u32) Fail!u32 {
    var out: u32 = 0;
    try ok(geom.sweep(f, w, &out));
    return out;
}

fn extrude(f: u32, z0: f64, z1: f64) Fail!u32 {
    var out: u32 = 0;
    try ok(geom.extrude(f, z0, z1, &out));
    return out;
}

/// `a` and `b` fused; both released.
fn fuse(a: u32, b: u32) Fail!u32 {
    var out: u32 = 0;
    try ok(geom.fuse(a, b, &out));
    _ = geom.release(a);
    _ = geom.release(b);
    return out;
}

/// `b` cut from `a`; both released.
fn cut(a: u32, b: u32) Fail!u32 {
    var out: u32 = 0;
    try ok(geom.cut(a, b, &out));
    _ = geom.release(a);
    _ = geom.release(b);
    return out;
}

fn moved(s: u32, dx: f64, dy: f64) Fail!u32 {
    var out: u32 = 0;
    try ok(geom.translate(s, dx, dy, 0, &out));
    return out;
}

/// One cell's base, about the origin: the stepped chamfer swept round the
/// foot (u outward, v up), the inside filled.
fn base() Fail!u32 {
    const foot_w = try roundRect(foot, foot, foot_r);
    const chamfer = try polygon(&.{ 0, 0, 0.8, 0.8, 0.8, 2.6, 2.95, base_height, 0, base_height });
    const ring = try sweep(chamfer, foot_w);
    const foot_f = try faceOf(foot_w);
    const core = try extrude(foot_f, 0, base_height);
    for ([_]u32{ foot_w, chamfer, foot_f }) |h| _ = geom.release(h);
    return fuse(ring, core);
}

fn build(nx: u32, ny: u32, nh: u32, lip: bool, fillet: f64, notch: bool) Fail!u32 {
    const w = pitch * @as(f64, @floatFromInt(nx)) - clearance;
    const d = pitch * @as(f64, @floatFromInt(ny)) - clearance;
    const top = unit_height * @as(f64, @floatFromInt(nh));

    // A base under every cell.
    const one = try base();
    var bases: ?u32 = null;
    for (0..nx) |i| for (0..ny) |j| {
        const x = pitch * (@as(f64, @floatFromInt(i)) - @as(f64, @floatFromInt(nx - 1)) / 2);
        const y = pitch * (@as(f64, @floatFromInt(j)) - @as(f64, @floatFromInt(ny - 1)) / 2);
        const cell = try moved(one, x, y);
        bases = if (bases) |b| try fuse(b, cell) else cell;
    };
    _ = geom.release(one);

    // The body, its cavity, its lip.
    const outer = try roundRect(w, d, outer_r);
    const outer_f = try faceOf(outer);
    const body = try extrude(outer_f, base_height, top);
    var bin = try fuse(bases.?, body);
    const inner = try roundRect(w - 2 * wall, d - 2 * wall, outer_r - wall);
    const inner_f = try faceOf(inner);
    const cavity = try extrude(inner_f, base_height + floor_thickness, top + 1);
    for ([_]u32{ outer_f, inner, inner_f }) |h| _ = geom.release(h);
    bin = try cut(bin, cavity);
    if (fillet > 0) {
        // The floor rounded into the walls: every edge where the cavity's
        // floor meets them (they all lie at the floor's height, inside
        // the walls).
        const z = base_height + floor_thickness;
        var out: u32 = 0;
        try ok(geom.fillet_in(bin, -w / 2 + wall, -d / 2 + wall, z, w / 2 - wall, d / 2 - wall, z, fillet, &out));
        _ = geom.release(bin);
        bin = out;
    }
    defer _ = geom.release(outer);
    if (lip) {
        // Gridfinity's stacking lip, swept round the top edge inward
        // (u negative): 0.7 at 45°, 1.8 upright, 1.9 at 45°.
        const profile = try polygon(&.{ 0, top, 0, top + 4.4, -0.7, top + 3.7, -0.7, top + 1.9, -2.6, top });
        const lip_ring = try sweep(profile, outer);
        _ = geom.release(profile);
        bin = try fuse(bin, lip_ring);
    }
    if (notch) {
        // A finger notch in the front wall: a U drawn on the wall's outer
        // face (u along x, v up), swept in along its normal through the
        // wall and the lip that leans in over it, and cut out.
        var p: u32 = 0;
        try ok(geom.path_new(&p));
        defer _ = geom.release(p);
        const half = 10.0;
        const low = top - notch_depth;
        try ok(geom.path_move(p, -half, top + 6));
        try ok(geom.path_line(p, -half, low + half));
        try ok(geom.path_arc_centre(p, 0, low + half, half, low + half, 0));
        try ok(geom.path_line(p, half, top + 6));
        try ok(geom.path_close(p));
        var w_: u32 = 0;
        try ok(geom.path_wire(p, &w_));
        defer _ = geom.release(w_);
        const f = try faceOf(w_);
        defer _ = geom.release(f);
        // The front wall's outer face: at y = -d/2, facing -y; x across and
        // z up on it.
        const plane = [9]f64{ 0, -d / 2, 0, 1, 0, 0, 0, -1, 0 };
        var out: u32 = 0;
        try ok(geom.cut_faces(bin, &plane, plane.len, f, -(wall + 2.6), 1, &out));
        _ = geom.release(bin);
        bin = out;
    }
    return bin;
}

/// How far the finger notch reaches down from the bin's top edge, mm.
const notch_depth = 12.0;

var made_volume: f64 = 0;

/// Builds an `x` by `y` bin `h` units high (with its stacking lip unless
/// `lip` is 0) and hands it to Graven. 0 when made.
export fn make(x: i32, y: i32, h: i32, lip: i32, fillet: f64, notch: i32) i32 {
    if (x < 1 or y < 1 or h < 1 or x > 8 or y > 8 or h > 20) return 1;
    if (!(fillet >= 0 and fillet <= max_fillet)) return 1;
    const bin = build(@intCast(x), @intCast(y), @intCast(h), lip != 0, fillet, notch != 0) catch return 3;
    _ = geom.volume(bin, &made_volume);
    ok(geom.result(bin)) catch return 3;
    return 0;
}

// The declared operation (blueprint, "Extension operations, generated UI
// and MCP"; the owner, 2026-12-06): this extension draws no widgets of its
// own. Its operation and the operation's parameters are declared as a JSON
// schema, the shape of an MCP tool's, in `schema.json` beside this file,
// packaged into the .wasm as section `graven.schema` (the owner,
// 2026-12-07: resources live in the extension's directory; the runtime
// reads the schema). Graven makes the panel from it, and the same
// declaration can be offered as a tool to an AI client.
//
//   op_input(len) -> ptr    room for `len` bytes of arguments (JSON), or 0
//   op_run(len) -> status   runs it on the `len` bytes written there:
//                           0 made (the solid handed over with `result`),
//                           1 bad arguments, 3 the geometry failed

var input: [4096]u8 = undefined;

export fn op_input(len: usize) ?[*]u8 {
    return if (len <= input.len) &input else null;
}

const Args = struct { x: i32 = 2, y: i32 = 1, h: i32 = 3, lip: bool = true, fillet: f64 = 2, notch: bool = false };

export fn op_run(len: usize) i32 {
    if (len > input.len) return 1;
    var buf: [16 * 1024]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    const args = std.json.parseFromSliceLeaky(Args, fba.allocator(), input[0..len], .{ .ignore_unknown_fields = true }) catch return 1;
    return make(args.x, args.y, args.h, @intFromBool(args.lip), args.fillet, @intFromBool(args.notch));
}

export fn init() void {
    const hello = "Gridfinity bin generator: loaded";
    ui.log(hello.ptr, hello.len);
}
