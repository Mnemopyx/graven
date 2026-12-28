//! A plan's print against its design, in its 3D view (Mnemopyx, 2026-12-28,
//! "print against design"): what the program lays outside the parts as
//! designed, and what of them it leaves out (`layout.print_compare`, on a
//! lane), drawn as beads where they are, with how much there is of each in
//! the view's key.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const doc = @import("doc.zig");
const display = @import("display.zig");
const docviews = @import("graven_ui").views;
const off_thread = @import("off_thread.zig");
const beads3d = @import("view3d/beads.zig");
const gpu = @import("gpu.zig");
const occt3d = @import("graven_occt3d");
const gcode = layout.gcode;
const print_compare = layout.print_compare;

pub const extra_colour: dvui.Color = .{ .r = 0x1e, .g = 0x6c, .b = 0xf0 };
pub const missing_colour: dvui.Color = .{ .r = 0xe8, .g = 0x1e, .b = 0x3c };

/// The two compared, a job on a lane.
const Comparing = struct {
    arena: std.heap.ArenaAllocator,
    print: print_compare.Print,
    design: layout.geom.TriMesh,

    pub const name = "print against design";
    pub const order: jobs.Order = .newest;
    pub const Result = struct {
        arena: std.heap.ArenaAllocator,
        report: print_compare.Report,
        beads: beads3d.Beads,
        /// Whether each bead is extra; else it is missing.
        extra: []const bool,
        /// How many beads there are up to the end of each layer.
        upto: []const u32,
    };

    pub fn run(w: *Comparing, t: *jobs.Task) !Result {
        try t.at("comparing the print with its design");
        const stop: gcode.Stop = .{ .ctx = t, .asked = jobs.Task.hook };
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const a = arena.allocator();
        const r = try print_compare.compare(gpa, a, w.design, w.print, stop);
        const n = r.extra.marks.len + r.missing.marks.len;
        const beads = try a.alloc(gpu.Bead, n);
        const extra = try a.alloc(bool, n);
        const upto = try a.alloc(u32, r.extra.upto.len);
        var k: usize = 0;
        for (upto, 0..) |*u, l| {
            for ([_]print_compare.Side{ r.extra, r.missing }, [_]bool{ true, false }) |s, is_extra| {
                for (s.marks[if (l > 0) s.upto[l - 1] else 0..s.upto[l]]) |m| {
                    try gcode.Stop.check(stop, k);
                    // A little proud of what is laid there, to be seen on it.
                    beads[k] = .{ .p0 = .{ m.x0, m.y, m.z + 0.03 }, .p1 = .{ m.x1, m.y, m.z + 0.03 }, .size = .{ @floatCast(r.step * 1.6), m.high } };
                    extra[k] = is_extra;
                    k += 1;
                }
            }
            u.* = @intCast(k);
        }
        return .{ .arena = arena, .report = r, .beads = .{ .beads = beads, .boxes = try beads3d.boxesOf(a, beads) }, .extra = extra, .upto = upto };
    }

    pub fn deinit(w: *Comparing) void {
        w.arena.deinit();
    }

    pub fn drop(r: *Result) void {
        r.arena.deinit();
    }
};

const Lane = jobs.Lane(Comparing);

/// (Large: not the debugging allocator's.)
const gpa = std.heap.c_allocator;

/// A view's: what was last asked for, and what was last found.
const Kept = struct {
    lane: ?Lane = null,
    asked: u64 = 0,
    ticket: ?Lane.Ticket = null,
    got: ?Comparing.Result = null,
    /// What `got` is of.
    key: u64 = 0,
    colours: []const [4]u8 = &.{},
    colour_key: u64 = 0,
};
var kept: [docviews.max_views]Kept = @splat(.{});

pub fn deinit() void {
    for (&kept) |*k| {
        if (k.lane) |*l| l.deinit();
        if (k.got) |*g| Comparing.drop(g);
        gpa.free(k.colours);
        k.* = .{};
    }
}

/// Program `p`, at `at`, against the triangles `runs` of `ms`, for view `v`:
/// worked out when either has changed, what was found before staying until
/// then.
pub fn ask(v: u8, program_key: u64, p: gcode.Program, at: [3]f64, ms: occt3d.Mesh, runs: []const [2]usize) void {
    const k = &kept[v];
    var h = std.hash.Wyhash.init(program_key);
    h.update(std.mem.asBytes(&doc.doc_generation));
    h.update(std.mem.asBytes(&at));
    h.update(std.mem.asBytes(&ms.pos.ptr));
    h.update(std.mem.asBytes(&ms.tris.len));
    h.update(std.mem.sliceAsBytes(runs));
    const key = h.final();
    if (k.lane) |*l| while (l.take()) |d| {
        var r = d.result catch continue;
        if (d.ticket != k.ticket) {
            Comparing.drop(&r);
            continue;
        }
        if (k.got) |*g| Comparing.drop(g);
        k.got = r;
        k.key = k.asked;
        k.colour_key = 0;
    };
    if (k.asked == key) return;
    k.asked = key;
    post(k, p, at, ms, runs) catch |err| std.log.warn("print not compared: {s}", .{@errorName(err)});
}

fn post(k: *Kept, p: gcode.Program, at: [3]f64, ms: occt3d.Mesh, runs: []const [2]usize) !void {
    if (k.lane == null) k.lane = .init(off_thread.host());
    var arena: std.heap.ArenaAllocator = .init(gpa);
    const work = make: {
        errdefer arena.deinit();
        const a = arena.allocator();
        const pos = try a.alloc([3]f32, ms.pos.len);
        for (pos, ms.pos) |*q, x| for (0..3) |c| {
            q[c] = @floatCast(x[c] - at[c]);
        };
        var tris: std.ArrayList([3]u32) = .empty;
        for (runs) |r| for (ms.tris[r[0]..@min(r[1], ms.tris.len)]) |t| try tris.append(a, .{ @intCast(t[0]), @intCast(t[1]), @intCast(t[2]) });
        const print = try print_compare.Print.of(p).dupe(a);
        break :make Comparing{ .arena = arena, .print = print, .design = .{ .pos = pos, .tris = tris.items } };
    };
    k.ticket = try k.lane.?.post(work);
}

/// What was found for view `v`; null while it is being worked out.
pub fn report(v: u8) ?*const print_compare.Report {
    const k = &kept[v];
    if (k.key != k.asked) return null;
    return if (k.got) |*g| &g.report else null;
}

/// Where they differ in view `v`, up to and with layer `layer` (only on it
/// when `one`), for the view to draw.
pub fn shown(v: u8, layer: u32, one: bool, at: [3]f64) ?beads3d.Shown {
    const k = &kept[v];
    const g = if (k.got) |*g| g else return null;
    if (report(v) == null or layer >= g.upto.len) return null;
    const from = if (one and layer > 0) g.upto[layer - 1] else 0;
    const to = g.upto[layer];
    if (to == from) return null;
    var h = std.hash.Wyhash.init(k.key);
    h.update(std.mem.asBytes(&display.get()));
    if (display.profileInUse()) |x| h.update(x.name);
    const colour_key = h.final() | 1;
    if (k.colour_key != colour_key) {
        const out = gpa.alloc([4]u8, g.extra.len) catch return null;
        const e = bytes(extra_colour);
        const m = bytes(missing_colour);
        for (out, g.extra) |*c, is_extra| c.* = if (is_extra) e else m;
        gpa.free(k.colours);
        k.colours = out;
        k.colour_key = colour_key;
    }
    return .{
        .id = std.hash.Wyhash.hash(k.key, &.{ 'd', v }),
        .beads = &g.beads,
        .colours = k.colours,
        .colour_key = colour_key,
        .from = from,
        .last = to - 1,
        .along = 1,
        .at = at,
    };
}

fn bytes(c: dvui.Color) [4]u8 {
    const f = display.fix(c);
    return .{ f.r, f.g, f.b, 255 };
}
