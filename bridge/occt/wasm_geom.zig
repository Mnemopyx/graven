//! Geometry for Wasm extensions (blueprint, "Geometry API for extensions";
//! the owner, 2026-12-06): host functions in import module "graven_geom"
//! over lib/topo and OCCT. Shapes stay on the host; a module holds `u32`
//! handles into its host's table (an index and a generation, so a handle
//! used after `release` is refused, not taken for another shape). Every
//! call returns a status (`Status`); results go through out-pointers in
//! the module's memory, checked against its bounds. Freeing the host frees
//! everything the module left in its table.
//!
//!   round_rect(cx, cy, w, h, r, *wire)      a rounded rectangle's wire
//!   path_new(*path)                         a path drawn step by step
//!                                           through lib/topo's builder:
//!   path_move(path, x, y)                     its start
//!   path_line(path, x, y)                     a line to a point
//!   path_arc_centre(path, cx, cy, x, y, cw)   an arc about a centre to a
//!                                             point (cw 0: anticlockwise)
//!   path_arc_through(path, tx, ty, x, y)      an arc through a point
//!   path_tangent_arc(path, x, y)              an arc on from the last edge
//!   path_cubic(path, x1, y1, x2, y2, x, y)    a cubic Bézier
//!   path_close(path)                          a line back to the start
//!   path_wire(path, *wire)                    the wire drawn (the path's
//!                                             first error, if a step met
//!                                             one); edges named by step
//!   polygon(*pts, n, *face)                 a face of n points (x, y pairs)
//!   face(wire, *face)                       the face an enclosed wire bounds
//!   sweep(face, wire, *solid)               a profile swept along a wire
//!   extrude(face, z0, z1, *solid)           a face swept straight up
//!   fuse / cut / common(a, b, *solid)       set operations on solids
//!   translate(solid, dx, dy, dz, *solid)    a moved copy
//!   fillet_in(solid, x0, y0, z0, x1, y1, z1, r, *solid)
//!                                           a copy with every edge lying
//!                                           wholly in that box rounded to
//!                                           radius r (none there: failed)
//!   chamfer_in(solid, x0, y0, z0, x1, y1, z1, d, *solid)
//!                                           the same, bevelled d back
//!   section(solid, *plane, *faces)          the exact section by a plane
//!                                           (plane: 9 numbers, origin,
//!                                           x direction, normal): faces in
//!                                           the plane's (u, v)
//!   faces_count(faces, *u32)                how many
//!   area(face or faces, *f64)               area, mm²
//!   cut_faces(solid, *plane, face or faces, d0, d1, *solid)
//!                                           2D faces drawn on the plane
//!                                           swept along its normal from d0
//!                                           to d1 (infinite: through all)
//!                                           and cut out of the solid
//!   volume(solid, *f64)                     its volume, mm³
//!   release(handle)                         done with it
//!   result(solid)                           what the extension made, given
//!                                           to Graven (no longer the module's)
//!   error(*buf, len) -> len                 the last failure's message

const std = @import("std");
const c = @import("wamr");
const occt = @import("occt_shim");
const topo = @import("graven_topo");
pub const occt_topo = @import("occt_topo");

/// An OCCT solid, as `Host.take` hands one over.
pub const Solid = occt.os_solid;

const Allocator = std.mem.Allocator;

pub const Status = enum(i32) {
    ok = 0,
    /// Not a handle the table holds (never made, released, or 0).
    bad_handle = 1,
    /// A handle of another kind (a wire where a face was wanted).
    wrong_kind = 2,
    /// The geometry could not be made (`error` says why).
    failed = 3,
    /// A pointer outside the module's memory.
    bad_pointer = 4,
    /// The table is full (`max_handles`).
    full = 5,
};

pub const max_handles = 1 << 16;

const Value = union(enum) {
    empty,
    wire: topo.Wire,
    face: topo.Face,
    solid: *occt.os_solid,
    path: *topo.Builder,
    /// Several faces (a section).
    faces: []const topo.Face,
};

const Entry = struct { gen: u16 = 0, v: Value = .empty };

/// One module's shapes, and what it gave back.
pub const Host = struct {
    arena: std.heap.ArenaAllocator,
    entries: std.ArrayList(Entry) = .empty,
    /// The solid the extension handed over with `result`, Graven's to free.
    result: ?*occt.os_solid = null,
    err: [256]u8 = undefined,
    err_len: usize = 0,

    pub fn init(gpa: Allocator) Host {
        return .{ .arena = .init(gpa) };
    }

    pub fn deinit(h: *Host) void {
        for (h.entries.items) |e| switch (e.v) {
            .solid => |so| occt.os_solid_free(so),
            .path => |b| b.deinit(),
            else => {},
        };
        if (h.result) |r| occt.os_solid_free(r);
        h.arena.deinit();
        h.* = undefined;
    }

    /// The solid handed over, now the caller's (null if none).
    pub fn take(h: *Host) ?*occt.os_solid {
        defer h.result = null;
        return h.result;
    }

    /// Shapes the module still holds.
    pub fn live(h: *const Host) usize {
        var n: usize = 0;
        for (h.entries.items) |e| n += @intFromBool(e.v != .empty);
        return n;
    }

    fn put(h: *Host, v: Value) error{ OutOfMemory, Full }!u32 {
        const a = h.arena.allocator();
        for (h.entries.items, 0..) |*e, i| if (e.v == .empty) {
            e.gen +%= 1;
            e.v = v;
            return handle(i, e.gen);
        };
        if (h.entries.items.len >= max_handles) return error.Full;
        try h.entries.append(a, .{ .gen = 1, .v = v });
        return handle(h.entries.items.len - 1, 1);
    }

    fn handle(i: usize, gen: u16) u32 {
        return (@as(u32, gen) << 16) | @as(u32, @intCast(i + 1));
    }

    fn get(h: *Host, hd: u32) ?*Entry {
        const i = hd & 0xffff;
        if (i == 0 or i > h.entries.items.len) return null;
        const e = &h.entries.items[i - 1];
        if (e.gen != @as(u16, @truncate(hd >> 16)) or e.v == .empty) return null;
        return e;
    }

    fn fail(h: *Host, comptime fmt: []const u8, args: anytype) Status {
        const m = std.fmt.bufPrint(&h.err, fmt, args) catch h.err[0..];
        h.err_len = m.len;
        return .failed;
    }
};

/// The host the module's calls go to: set by whoever calls into it.
pub var current: ?*Host = null;

fn host() *Host {
    return current.?;
}

// Out-pointers and arrays in the module's memory, as host parameters.
const OutU32 = struct { p: *align(1) u32 };
const OutF64 = struct { p: *align(1) f64 };
const F64s = struct { s: []align(1) const f64 };
const Buf = struct { s: []u8 };

fn wire(hd: u32) error{ Bad, Wrong }!topo.Wire {
    const e = host().get(hd) orelse return error.Bad;
    return switch (e.v) {
        .wire => |w| w,
        else => error.Wrong,
    };
}

fn face(hd: u32) error{ Bad, Wrong }!topo.Face {
    const e = host().get(hd) orelse return error.Bad;
    return switch (e.v) {
        .face => |f| f,
        else => error.Wrong,
    };
}

fn solid(hd: u32) error{ Bad, Wrong }!*occt.os_solid {
    const e = host().get(hd) orelse return error.Bad;
    return switch (e.v) {
        .solid => |s| s,
        else => error.Wrong,
    };
}

fn status(err: anyerror) Status {
    return switch (err) {
        error.Bad => .bad_handle,
        error.Wrong => .wrong_kind,
        error.Full => .full,
        else => .failed,
    };
}

fn give(v: Value, out: OutU32) Status {
    const hd = host().put(v) catch |e| {
        if (v == .solid) occt.os_solid_free(v.solid);
        return status(e);
    };
    out.p.* = hd;
    return .ok;
}

fn occtFailed(what: []const u8) Status {
    return host().fail("{s}: {s}", .{ what, std.mem.span(occt.os_last_error()) });
}

fn hRoundRect(cx: f64, cy: f64, w: f64, h: f64, r: f64, out: OutU32) Status {
    if (!(w > 0 and h > 0)) return host().fail("round_rect: width and height must be above 0", .{});
    const wr = topo.roundRect(host().arena.allocator(), cx, cy, w, h, r, 0) catch return host().fail("round_rect: could not be made", .{});
    return give(.{ .wire = wr }, out);
}

fn path(hd: u32) error{ Bad, Wrong }!*topo.Builder {
    const e = host().get(hd) orelse return error.Bad;
    return switch (e.v) {
        .path => |b| b,
        else => error.Wrong,
    };
}

fn at(x: f64, y: f64) topo.builder.At {
    return .at(x, y);
}

fn hPathNew(out: OutU32) Status {
    const h = host();
    const a = h.arena.allocator();
    const b = a.create(topo.Builder) catch return .failed;
    // Keys: the path's edges are named by step, under a key per path.
    b.* = .init(a, (@as(u64, h.entries.items.len) + 1) << 16);
    return give(.{ .path = b }, out);
}

fn step(ph: u32, comptime f: anytype, args: anytype) Status {
    const b = path(ph) catch |e| return status(e);
    _ = @call(.auto, f, .{b} ++ args);
    return .ok;
}

fn hPathMove(ph: u32, x: f64, y: f64) Status {
    return step(ph, topo.Builder.moveTo, .{at(x, y)});
}
fn hPathLine(ph: u32, x: f64, y: f64) Status {
    return step(ph, topo.Builder.lineTo, .{at(x, y)});
}
fn hPathArcCentre(ph: u32, cx: f64, cy: f64, x: f64, y: f64, cw: u32) Status {
    return step(ph, topo.Builder.arcCentre, .{ at(cx, cy), at(x, y), if (cw != 0) topo.builder.Turn.cw else .ccw });
}
fn hPathArcThrough(ph: u32, tx: f64, ty: f64, x: f64, y: f64) Status {
    return step(ph, topo.Builder.arcThrough, .{ at(tx, ty), at(x, y) });
}
fn hPathTangentArc(ph: u32, x: f64, y: f64) Status {
    return step(ph, topo.Builder.tangentArcTo, .{at(x, y)});
}
fn hPathCubic(ph: u32, x1: f64, y1: f64, x2: f64, y2: f64, x: f64, y: f64) Status {
    return step(ph, topo.Builder.cubicTo, .{ at(x1, y1), at(x2, y2), at(x, y) });
}
fn hPathClose(ph: u32) Status {
    return step(ph, topo.Builder.close, .{});
}

fn hPathWire(ph: u32, out: OutU32) Status {
    const b = path(ph) catch |e| return status(e);
    const p = b.path() catch |e| return host().fail("path: {s}", .{@errorName(e)});
    const w = p.wire(host().arena.allocator(), .none) catch |e| return host().fail("path_wire: {s}", .{@errorName(e)});
    return give(.{ .wire = w }, out);
}

fn hPolygon(pts: F64s, out: OutU32) Status {
    const a = host().arena.allocator();
    const n = pts.s.len / 2;
    if (n < 3) return host().fail("polygon: needs 3 points or more", .{});
    const es = a.alloc(topo.Edge, n) catch return .failed;
    for (es, 0..) |*e, i| {
        const j = (i + 1) % n;
        e.* = .line(.{ .x = pts.s[2 * i], .y = pts.s[2 * i + 1] }, .{ .x = pts.s[2 * j], .y = pts.s[2 * j + 1] }, .{ .key = i });
    }
    const w = topo.Wire.init(a, es) catch return host().fail("polygon: its points do not join", .{});
    const f = topo.Face.fromWire(a, w) catch return host().fail("polygon: not a face", .{});
    return give(.{ .face = f }, out);
}

fn hFace(wh: u32, out: OutU32) Status {
    const w = wire(wh) catch |e| return status(e);
    const f = topo.Face.fromWire(host().arena.allocator(), w) catch return host().fail("face: the wire is not closed", .{});
    return give(.{ .face = f }, out);
}

fn hSweep(fh: u32, wh: u32, out: OutU32) Status {
    const f = face(fh) catch |e| return status(e);
    const w = wire(wh) catch |e| return status(e);
    const s = occt_topo.sweep(host().arena.allocator(), f, w) catch return occtFailed("sweep");
    return give(.{ .solid = s }, out);
}

fn hExtrude(fh: u32, z0: f64, z1: f64, out: OutU32) Status {
    const f = face(fh) catch |e| return status(e);
    if (!(z1 > z0)) return host().fail("extrude: z1 must be above z0", .{});
    const a = host().arena.allocator();
    const cs = a.alloc(occt.os_contour, 1 + f.holes.len) catch return .failed;
    for (cs, 0..) |*ct, i| {
        const w = if (i == 0) f.outer else f.holes[i - 1];
        const segs = occt_topo.toSegs(a, w) catch return .failed;
        ct.* = .{ .segs = segs.ptr, .count = segs.len };
    }
    var s: ?*occt.os_solid = null;
    if (occt.os_solid_extrude_face(cs.ptr, cs.len, z0, z1, &s) != occt.OS_OK) return occtFailed("extrude");
    return give(.{ .solid = s.? }, out);
}

fn binary(comptime which: enum { fuse, cut, common }, ah: u32, bh: u32, out: OutU32) Status {
    const a = solid(ah) catch |e| return status(e);
    const b = solid(bh) catch |e| return status(e);
    var s: ?*occt.os_solid = null;
    const rc = switch (which) {
        .fuse => occt.os_solid_fuse(&[_]*const occt.os_solid{ a, b }, 2, &s),
        .cut => occt.os_solid_cut(a, b, &s),
        .common => occt.os_solid_common(a, b, &s),
    };
    if (rc != occt.OS_OK) return occtFailed(@tagName(which));
    return give(.{ .solid = s.? }, out);
}

fn hFuse(a: u32, b: u32, out: OutU32) Status {
    return binary(.fuse, a, b, out);
}
fn hCut(a: u32, b: u32, out: OutU32) Status {
    return binary(.cut, a, b, out);
}
fn hCommon(a: u32, b: u32, out: OutU32) Status {
    return binary(.common, a, b, out);
}

fn hTranslate(sh: u32, dx: f64, dy: f64, dz: f64, out: OutU32) Status {
    const s = solid(sh) catch |e| return status(e);
    var m: ?*occt.os_solid = null;
    if (occt.os_solid_translate(s, dx, dy, dz, &m) != occt.OS_OK) return occtFailed("translate");
    return give(.{ .solid = m.? }, out);
}

fn rounding(comptime chamfer: bool, sh: u32, x0: f64, y0: f64, z0: f64, x1: f64, y1: f64, z1: f64, size: f64, out: OutU32) Status {
    const what = if (chamfer) "chamfer_in" else "fillet_in";
    const s = solid(sh) catch |e| return status(e);
    if (!(size > 0)) return host().fail("{s}: the size must be above 0", .{what});
    var info: [*c]occt.os_edge_info = null;
    var n: usize = 0;
    if (occt.os_solid_edges(s, &info, &n) != occt.OS_OK) return occtFailed(what);
    defer occt.os_mem_free(info);
    const a = host().arena.allocator();
    var picked: std.ArrayList(c_uint) = .empty;
    const lo = [3]f64{ @min(x0, x1), @min(y0, y1), @min(z0, z1) };
    const hi = [3]f64{ @max(x0, x1), @max(y0, y1), @max(z0, z1) };
    const tol = 1e-6;
    for (0..n) |i| {
        const e = info[i];
        if (e.degenerate != 0) continue;
        const inside = for ([_][3]f64{ e.a, e.b, e.mid }) |p| {
            if (!(p[0] >= lo[0] - tol and p[0] <= hi[0] + tol and p[1] >= lo[1] - tol and p[1] <= hi[1] + tol and p[2] >= lo[2] - tol and p[2] <= hi[2] + tol)) break false;
        } else true;
        if (inside) picked.append(a, @intCast(i)) catch return .failed;
    }
    if (picked.items.len == 0) return host().fail("{s}: no edges lie in the box", .{what});
    var m: ?*occt.os_solid = null;
    const rc = if (chamfer)
        occt.os_solid_chamfer(s, picked.items.ptr, picked.items.len, size, &m)
    else
        occt.os_solid_fillet(s, picked.items.ptr, picked.items.len, size, &m);
    if (rc != occt.OS_OK) return occtFailed(what);
    return give(.{ .solid = m.? }, out);
}

fn hFilletIn(sh: u32, x0: f64, y0: f64, z0: f64, x1: f64, y1: f64, z1: f64, r: f64, out: OutU32) Status {
    return rounding(false, sh, x0, y0, z0, x1, y1, z1, r, out);
}
fn hChamferIn(sh: u32, x0: f64, y0: f64, z0: f64, x1: f64, y1: f64, z1: f64, d: f64, out: OutU32) Status {
    return rounding(true, sh, x0, y0, z0, x1, y1, z1, d, out);
}

fn plane(p: F64s) ?occt_topo.Plane {
    if (p.s.len != 9) return null;
    var out: occt_topo.Plane = undefined;
    for (0..3) |k| {
        out.o[k] = p.s[k];
        out.x[k] = p.s[3 + k];
        out.n[k] = p.s[6 + k];
    }
    return out;
}

fn facesOf(hd: u32) error{ Bad, Wrong }![]const topo.Face {
    const e = host().get(hd) orelse return error.Bad;
    return switch (e.v) {
        .face => |*f| @as(*const [1]topo.Face, f),
        .faces => |fs| fs,
        else => error.Wrong,
    };
}

fn hSection(sh: u32, p: F64s, out: OutU32) Status {
    const s = solid(sh) catch |e| return status(e);
    const pl = plane(p) orelse return host().fail("section: a plane is 9 numbers", .{});
    const fs = occt_topo.section(host().arena.allocator(), s, pl) catch return occtFailed("section");
    return give(.{ .faces = fs }, out);
}

fn hFacesCount(hd: u32, out: OutU32) Status {
    const fs = facesOf(hd) catch |e| return status(e);
    out.p.* = @intCast(fs.len);
    return .ok;
}

fn hArea(hd: u32, out: OutF64) Status {
    const fs = facesOf(hd) catch |e| return status(e);
    var a: f64 = 0;
    for (fs) |f| a += @abs(f.area());
    out.p.* = a;
    return .ok;
}

fn hCutFaces(sh: u32, p: F64s, fh: u32, d0: f64, d1: f64, out: OutU32) Status {
    const s = solid(sh) catch |e| return status(e);
    const pl = plane(p) orelse return host().fail("cut_faces: a plane is 9 numbers", .{});
    const fs = facesOf(fh) catch |e| return status(e);
    if (!(d1 > d0)) return host().fail("cut_faces: d1 must be beyond d0", .{});
    const m = occt_topo.cutFaces(host().arena.allocator(), s, pl, fs, d0, d1) catch return occtFailed("cut_faces");
    return give(.{ .solid = m }, out);
}

fn hVolume(sh: u32, out: OutF64) Status {
    const s = solid(sh) catch |e| return status(e);
    var v: f64 = 0;
    if (occt.os_solid_props(s, &v, null) != occt.OS_OK) return occtFailed("volume");
    out.p.* = v;
    return .ok;
}

fn hRelease(hd: u32) Status {
    const e = host().get(hd) orelse return .bad_handle;
    switch (e.v) {
        .solid => |so| occt.os_solid_free(so),
        .path => |b| b.deinit(),
        else => {},
    }
    // Wires and faces live in the host's arena until it goes.
    e.v = .empty;
    return .ok;
}

fn hResult(sh: u32) Status {
    const h = host();
    const e = h.get(sh) orelse return .bad_handle;
    if (e.v != .solid) return .wrong_kind;
    if (h.result) |r| occt.os_solid_free(r);
    h.result = e.v.solid;
    e.v = .empty;
    return .ok;
}

fn hError(buf: Buf) i32 {
    const h = host();
    const n = @min(buf.s.len, h.err_len);
    @memcpy(buf.s[0..n], h.err[0..n]);
    return @intCast(n);
}

/// A host function as a WAMR raw native (see wasm_widgets.zig's
/// `rawThunk`): 64-bit argument slots in, the result in the first. An
/// out-pointer is one slot, checked for its size; an array or buffer two
/// (pointer, count). A pointer outside the module's memory: `bad_pointer`.
fn rawThunk(comptime f: anytype) *const anyopaque {
    const P = @typeInfo(@TypeOf(f)).@"fn".param_types;
    const R = @typeInfo(@TypeOf(f)).@"fn".return_type.?;
    const T = struct {
        fn call(e: c.wasm_exec_env_t, args: [*]u64) callconv(.c) void {
            const mi = c.wasm_runtime_get_module_inst(e);
            var vals: std.meta.ArgsTuple(@TypeOf(f)) = undefined;
            comptime var slot = 0;
            inline for (P, 0..) |pt, i| {
                switch (pt.?) {
                    u32 => {
                        vals[i] = @truncate(args[slot]);
                        slot += 1;
                    },
                    f64 => {
                        vals[i] = @bitCast(args[slot]);
                        slot += 1;
                    },
                    OutU32, OutF64 => {
                        const off: u32 = @truncate(args[slot]);
                        slot += 1;
                        const size = if (pt.? == OutU32) 4 else 8;
                        const p = native(mi, off, size) orelse return bad(args);
                        vals[i] = .{ .p = @ptrCast(p) };
                    },
                    F64s, Buf => {
                        const off: u32 = @truncate(args[slot]);
                        const n: u32 = @truncate(args[slot + 1]);
                        slot += 2;
                        const size: u64 = if (pt.? == F64s) @as(u64, n) * 8 else n;
                        if (size > std.math.maxInt(u32)) return bad(args);
                        const p = native(mi, off, @intCast(size)) orelse return bad(args);
                        vals[i] = if (pt.? == F64s) .{ .s = @as([*]align(1) const f64, @ptrCast(p))[0..n] } else .{ .s = p[0..n] };
                    },
                    else => @compileError("host function parameter type"),
                }
            }
            const r = @call(.auto, f, vals);
            switch (R) {
                Status => args[0] = @as(u32, @bitCast(@intFromEnum(r))),
                i32 => args[0] = @as(u32, @bitCast(r)),
                else => @compileError("host function result type"),
            }
        }

        fn native(mi: c.wasm_module_inst_t, off: u32, size: u32) ?[*]u8 {
            if (!c.wasm_runtime_validate_app_addr(mi, off, size)) return null;
            return @ptrCast(c.wasm_runtime_addr_app_to_native(mi, off) orelse return null);
        }

        fn bad(args: [*]u64) void {
            if (R == Status) args[0] = @intFromEnum(Status.bad_pointer);
        }
    };
    return @ptrCast(&T.call);
}

fn sym(comptime name: [:0]const u8, comptime f: anytype, comptime sig: [:0]const u8) c.NativeSymbol {
    return .{ .symbol = name.ptr, .func_ptr = @constCast(rawThunk(f)), .signature = sig.ptr, .attachment = null };
}

var natives = [_]c.NativeSymbol{
    sym("round_rect", hRoundRect, "(FFFFFi)i"),
    sym("path_new", hPathNew, "(i)i"),
    sym("path_move", hPathMove, "(iFF)i"),
    sym("path_line", hPathLine, "(iFF)i"),
    sym("path_arc_centre", hPathArcCentre, "(iFFFFi)i"),
    sym("path_arc_through", hPathArcThrough, "(iFFFF)i"),
    sym("path_tangent_arc", hPathTangentArc, "(iFF)i"),
    sym("path_cubic", hPathCubic, "(iFFFFFF)i"),
    sym("path_close", hPathClose, "(i)i"),
    sym("path_wire", hPathWire, "(ii)i"),
    sym("polygon", hPolygon, "(iii)i"),
    sym("face", hFace, "(ii)i"),
    sym("sweep", hSweep, "(iii)i"),
    sym("extrude", hExtrude, "(iFFi)i"),
    sym("fuse", hFuse, "(iii)i"),
    sym("cut", hCut, "(iii)i"),
    sym("common", hCommon, "(iii)i"),
    sym("translate", hTranslate, "(iFFFi)i"),
    sym("fillet_in", hFilletIn, "(iFFFFFFFi)i"),
    sym("chamfer_in", hChamferIn, "(iFFFFFFFi)i"),
    sym("section", hSection, "(iiii)i"),
    sym("faces_count", hFacesCount, "(ii)i"),
    sym("area", hArea, "(ii)i"),
    sym("cut_faces", hCutFaces, "(iiiiFFi)i"),
    sym("volume", hVolume, "(ii)i"),
    sym("release", hRelease, "(i)i"),
    sym("result", hResult, "(i)i"),
    sym("error", hError, "(ii)i"),
};

/// Registers module "graven_geom" with WAMR (once, after it starts).
pub fn register() bool {
    return c.wasm_runtime_register_natives_raw("graven_geom", &natives, natives.len);
}
