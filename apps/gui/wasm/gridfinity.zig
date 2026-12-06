//! An example Graven extension (the owner, 2026-12-06): a Gridfinity bin
//! generator, written against Graven's geometry imports (module
//! "graven_geom": bridge/occt/wasm_geom.zig) and its widget imports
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
//! `make(x, y, h)` builds one and hands it to Graven (`result`); `frame()`
//! draws its controls.

const std = @import("std");

const geom = struct {
    extern "graven_geom" fn round_rect(cx: f64, cy: f64, w: f64, h: f64, r: f64, out: *u32) i32;
    extern "graven_geom" fn polygon(pts: [*]const f64, n: usize, out: *u32) i32;
    extern "graven_geom" fn face(wire: u32, out: *u32) i32;
    extern "graven_geom" fn sweep(face: u32, wire: u32, out: *u32) i32;
    extern "graven_geom" fn extrude(face: u32, z0: f64, z1: f64, out: *u32) i32;
    extern "graven_geom" fn fuse(a: u32, b: u32, out: *u32) i32;
    extern "graven_geom" fn cut(a: u32, b: u32, out: *u32) i32;
    extern "graven_geom" fn translate(s: u32, dx: f64, dy: f64, dz: f64, out: *u32) i32;
    extern "graven_geom" fn volume(s: u32, out: *f64) i32;
    extern "graven_geom" fn release(h: u32) i32;
    extern "graven_geom" fn result(s: u32) i32;
    extern "graven_geom" fn @"error"(buf: [*]u8, len: usize) i32;
};

const ui = struct {
    extern "graven" fn label(p: [*]const u8, len: usize) void;
    extern "graven" fn heading(p: [*]const u8, len: usize) void;
    extern "graven" fn button(p: [*]const u8, len: usize) i32;
    extern "graven" fn checkbox(p: [*]const u8, len: usize, on: i32) i32;
    extern "graven" fn slider(value: f32, lo: f32, hi: f32) f32;
    extern "graven" fn row_begin() void;
    extern "graven" fn row_end() void;
    extern "graven" fn gap(h: f32) void;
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

fn roundRect(w: f64, h: f64, r: f64) Fail!u32 {
    var out: u32 = 0;
    try ok(geom.round_rect(0, 0, w, h, r, &out));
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

fn build(nx: u32, ny: u32, nh: u32, lip: bool) Fail!u32 {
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
    defer _ = geom.release(outer);
    if (lip) {
        // Gridfinity's stacking lip, swept round the top edge inward
        // (u negative): 0.7 at 45°, 1.8 upright, 1.9 at 45°.
        const profile = try polygon(&.{ 0, top, 0, top + 4.4, -0.7, top + 3.7, -0.7, top + 1.9, -2.6, top });
        const lip_ring = try sweep(profile, outer);
        _ = geom.release(profile);
        bin = try fuse(bin, lip_ring);
    }
    return bin;
}

var made_volume: f64 = 0;

/// Builds an `x` by `y` bin `h` units high (with its stacking lip unless
/// `lip` is 0) and hands it to Graven. 0 when made.
export fn make(x: i32, y: i32, h: i32, lip: i32) i32 {
    if (x < 1 or y < 1 or h < 1 or x > 8 or y > 8 or h > 20) return 1;
    const bin = build(@intCast(x), @intCast(y), @intCast(h), lip != 0) catch return 3;
    _ = geom.volume(bin, &made_volume);
    ok(geom.result(bin)) catch return 3;
    return 0;
}

// The controls.

var units_x: f32 = 1;
var units_y: f32 = 1;
var units_h: f32 = 3;
var with_lip = true;
var made: u32 = 0;
var last_status: i32 = -1;

fn text(s: []const u8) void {
    ui.label(s.ptr, s.len);
}

fn printed(comptime fmt: []const u8, args: anytype) void {
    var buf: [96]u8 = undefined;
    text(std.fmt.bufPrint(&buf, fmt, args) catch "…");
}

fn whole(v: f32) i32 {
    return @intFromFloat(@round(v));
}

export fn init() void {
    const hello = "Gridfinity bin generator: loaded";
    ui.log(hello.ptr, hello.len);
}

export fn frame() void {
    const h = "Gridfinity bin";
    ui.heading(h.ptr, h.len);
    text("An extension making geometry through Graven's OCCT bridge.");
    ui.gap(6);
    const rows = [_]struct { name: []const u8, v: *f32, hi: f32 }{
        .{ .name = "Width", .v = &units_x, .hi = 6 },
        .{ .name = "Depth", .v = &units_y, .hi = 6 },
        .{ .name = "Height", .v = &units_h, .hi = 12 },
    };
    for (rows) |r| {
        ui.row_begin();
        printed("{s} {d}", .{ r.name, whole(r.v.*) });
        r.v.* = ui.slider(r.v.*, 1, r.hi);
        ui.row_end();
    }
    const ck = "Stacking lip";
    with_lip = ui.checkbox(ck.ptr, ck.len, @intFromBool(with_lip)) != 0;
    printed("{d} x {d} cells, {d} units: {d:.1} x {d:.1} x {d:.2} mm", .{
        whole(units_x),                                     whole(units_y), whole(units_h),
        pitch * @as(f64, @floatFromInt(whole(units_x))) - clearance, pitch * @as(f64, @floatFromInt(whole(units_y))) - clearance,
        unit_height * @as(f64, @floatFromInt(whole(units_h))) + @as(f64, if (with_lip) 4.4 else 0),
    });
    ui.gap(6);
    const b = "Make bin";
    if (ui.button(b.ptr, b.len) != 0) {
        last_status = make(whole(units_x), whole(units_y), whole(units_h), @intFromBool(with_lip));
        if (last_status == 0) made += 1;
    }
    if (last_status == 0) printed("Made {d}: {d:.0} mm³ of plastic", .{ made, made_volume });
    if (last_status > 0) text("It could not be made: see the log.");
}
