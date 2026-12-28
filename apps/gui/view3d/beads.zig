//! What a machine program makes, drawn solid: each move that lays or burns
//! something a bead (`gpu.Bead`) as wide and high as it is laid, with its
//! travels among them (Mnemopyx, 2026-12-28: "solid beads"). Its beads are
//! made where it is read, off the drawing thread; here they are given their
//! colours and drawn, on the GPU with the parts (`scene`), else on the CPU
//! back to front (`draw`).

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const platform = @import("graven_platform");
const app = @import("../main.zig");
const display = @import("../display.zig");
const gpu = @import("../gpu.zig");
const camera3d = @import("camera3d.zig");
const v3 = layout.geom.v3;
const gcode = layout.gcode;

/// Beads in a run, each run with its box, so those out of view are not drawn.
const run_len = 512;

pub const Beads = struct {
    beads: []const gpu.Bead = &.{},
    /// The move each is of.
    move: []const u32 = &.{},
    /// How many beads come before each move (`moves + 1` of them).
    before: []const u32 = &.{},
    /// The box of each `run_len` of them.
    boxes: []const [2][3]f32 = &.{},

    pub fn of(a: std.mem.Allocator, p: gcode.Program, stop: ?gcode.Stop) !Beads {
        var beads: std.ArrayList(gpu.Bead) = .empty;
        var move: std.ArrayList(u32) = .empty;
        const before = try a.alloc(u32, p.count() + 1);
        for (0..p.count()) |k| {
            try gcode.Stop.check(stop, k);
            before[k] = @intCast(beads.items.len);
            const p0 = p.pos[k];
            const p1 = p.pos[k + 1];
            if (std.mem.eql(f32, &p0, &p1)) continue;
            const size: [2]f32 = switch (p.kind[k]) {
                .extrude => .{ @max(p.width[k], 0.05), gcode.measures.beadHeight(p, k) },
                .burn => .{ 0.15, 0.02 },
                .travel => .{ 0.08, 0.08 },
                else => continue,
            };
            try beads.append(a, .{ .p0 = p0, .p1 = p1, .size = size });
            try move.append(a, @intCast(k));
        }
        before[p.count()] = @intCast(beads.items.len);
        return .{ .beads = beads.items, .move = move.items, .before = before, .boxes = try boxesOf(a, beads.items) };
    }
};

/// The box of each run of `beads`.
pub fn boxesOf(a: std.mem.Allocator, beads: []const gpu.Bead) std.mem.Allocator.Error![]const [2][3]f32 {
    const boxes = try a.alloc([2][3]f32, (beads.len + run_len - 1) / run_len);
    for (boxes, 0..) |*b, r| {
        b.* = .{ @splat(std.math.inf(f32)), @splat(-std.math.inf(f32)) };
        for (beads[r * run_len .. @min((r + 1) * run_len, beads.len)]) |x| for ([_][3]f32{ x.p0, x.p1 }) |q| for (0..3) |c| {
            b[0][c] = @min(b[0][c], q[c] - x.size[0]);
            b[1][c] = @max(b[1][c], q[c] + x.size[0]);
        };
    }
    return boxes;
}

/// What of them a view shows.
pub const Shown = struct {
    /// Which program, and each bead's colour with the key they go by.
    id: u64,
    beads: *const Beads,
    colours: []const [4]u8,
    colour_key: u64,
    /// From this one, up to and with `last`, that as far as `along`.
    from: u32,
    last: u32,
    along: f32,
    at: [3]f64,

    /// How many there are up to the playhead, the one under it counted.
    fn end(s: Shown) u32 {
        return @intCast(@min(s.beads.beads.len, @as(u64, s.last) + 1));
    }
};

/// The programs whose beads the GPU holds, and when each was last drawn.
var sets: [gpu.max_beads]struct { id: u64 = 0, used: u64 = 0 } = @splat(.{});
var tick: u64 = 0;

fn setOf(id: u64) usize {
    tick += 1;
    var oldest: usize = 0;
    const k = for (sets, 0..) |x, i| {
        if (x.id == id) break i;
        if (x.used < sets[oldest].used) oldest = i;
    } else oldest;
    sets[k] = .{ .id = id, .used = tick };
    return k;
}

/// `s` made ready on the GPU, as a view of `area` seen by `c` draws it;
/// null where the GPU does not draw 3D.
pub fn scene(s: Shown, area: dvui.Rect.Physical, c: camera3d.Cam3d) ?gpu.BeadDraw {
    if (!gpu.meshesOnGpu()) return null;
    const set = setOf(s.id);
    if (!gpu.beadsHeld(set, s.id) and !gpu.uploadBeads(set, s.id, s.beads.beads)) return null;
    const colours = std.hash.Wyhash.hash(s.id, std.mem.asBytes(&s.colour_key));
    if (!gpu.beadColoursHeld(set, colours) and !gpu.uploadBeadColours(set, colours, s.colours)) return null;
    const ar = dvui.currentWindow().arena();
    var runs: std.ArrayList([2]u32) = .empty;
    const ax = camera3d.camAxes(c);
    const half: [2]f64 = .{ area.w / 2 / c.ppm, area.h / 2 / c.ppm };
    const to_end = s.end();
    var r = s.from / run_len;
    while (r * run_len < to_end) : (r += 1) {
        const b = s.beads.boxes[r];
        // Its box as the camera sees it: within the view?
        const seen = for (0..2) |i| {
            var mid: f64 = -v3.dot(ax[i], c.target);
            var reach: f64 = 0;
            for (0..3) |k| {
                mid += ax[i][k] * ((@as(f64, b[0][k]) + b[1][k]) / 2 + s.at[k]);
                reach += @abs(ax[i][k]) * (@as(f64, b[1][k]) - b[0][k]) / 2;
            }
            if (@abs(mid) > half[i] + reach) break false;
        } else true;
        if (!seen) continue;
        const from = @max(s.from, r * run_len);
        const to = @min(to_end, (r + 1) * run_len);
        if (runs.items.len > 0 and runs.items[runs.items.len - 1][1] == from) {
            runs.items[runs.items.len - 1][1] = to;
        } else runs.append(ar, .{ from, to }) catch return null;
    }
    const px = dvui.windowNaturalScale();
    return .{
        .set = set,
        .runs = runs.items,
        .last = s.last,
        .along = s.along,
        .at = .{ @floatCast(s.at[0]), @floatCast(s.at[1]), @floatCast(s.at[2]) },
        .least = @floatCast(1.2 * px / c.ppm),
        // Round ends once a line is a few pixels wide.
        .near = c.ppm * 0.42 > 3 * px,
    };
}

/// Where point `q` of a view's space is drawn, seen by `c` in `area`.
pub fn screen(q: [3]f64, area: dvui.Rect.Physical, c: camera3d.Cam3d, ax: [3][3]f64) dvui.Point.Physical {
    const d = v3.sub(q, c.target);
    return .{ .x = @floatCast(area.x + area.w / 2 + v3.dot(d, ax[0]) * c.ppm), .y = @floatCast(area.y + area.h / 2 - v3.dot(d, ax[1]) * c.ppm) };
}

/// `s` drawn on the CPU over what is there: flat strips in the order they
/// were laid (from underneath, the other way), each layer hiding the last.
pub fn draw(s: Shown, area: dvui.Rect.Physical, c: camera3d.Cam3d) void {
    const ar = dvui.currentWindow().arena();
    const ax = camera3d.camAxes(c);
    const px = dvui.windowNaturalScale();
    const under = c.pitch > std.math.pi / 2.0;
    const batch = 8000;
    var bld = dvui.Triangles.Builder.init(ar, 4 * batch, 6 * batch) catch return;
    var quads: usize = 0;
    const from = s.from;
    const to = s.end();
    var n: u32 = 0;
    // Beads under a pixel long are joined to the next of the same look.
    var start: ?dvui.Point.Physical = null;
    while (from + n < to) : (n += 1) {
        const k = if (under) to - 1 - n else from + n;
        const b = s.beads.beads[k];
        const colour = s.colours[k];
        if (colour[3] == 0) {
            start = null;
            continue;
        }
        var ends: [2][3]f64 = undefined;
        for (0..3) |i| {
            ends[0][i] = b.p0[i] + s.at[i];
            ends[1][i] = (if (k == s.last) b.p0[i] + (b.p1[i] - b.p0[i]) * s.along else b.p1[i]) + s.at[i];
        }
        if (under) std.mem.swap([3]f64, &ends[0], &ends[1]);
        const s0 = start orelse screen(ends[0], area, c, ax);
        const s1 = screen(ends[1], area, c, ax);
        const dx = s1.x - s0.x;
        const dy = s1.y - s0.y;
        const len = @sqrt(dx * dx + dy * dy);
        const next = if (from + n + 1 >= to) null else if (under) k - 1 else k + 1;
        if (len < px) if (next) |j| {
            const x = s.beads.beads[j];
            const joined = if (under) std.mem.eql(f32, &x.p1, &b.p0) else std.mem.eql(f32, &x.p0, &b.p1);
            if (joined and std.mem.eql(u8, &s.colours[j], &colour)) {
                start = s0;
                continue;
            }
        };
        start = null;
        if (len == 0) continue;
        // Wholly to one side of the view: not seen.
        if (@max(s0.x, s1.x) < area.x or @min(s0.x, s1.x) > area.x + area.w or
            @max(s0.y, s1.y) < area.y or @min(s0.y, s1.y) > area.y + area.h) continue;
        const hw: f32 = @max(0.6 * px, b.size[0] * @as(f32, @floatCast(c.ppm)) / 2);
        const nx = -dy / len * hw;
        const ny = dx / len * hw;
        const pc: dvui.Color.PMA = .fromColor(.{ .r = colour[0], .g = colour[1], .b = colour[2], .a = colour[3] });
        const v0: dvui.Vertex.Index = @intCast(4 * quads);
        bld.appendVertex(.{ .pos = .{ .x = s0.x + nx, .y = s0.y + ny }, .col = pc });
        bld.appendVertex(.{ .pos = .{ .x = s1.x + nx, .y = s1.y + ny }, .col = pc });
        bld.appendVertex(.{ .pos = .{ .x = s1.x - nx, .y = s1.y - ny }, .col = pc });
        bld.appendVertex(.{ .pos = .{ .x = s0.x - nx, .y = s0.y - ny }, .col = pc });
        bld.appendTriangles(&.{ v0, v0 + 1, v0 + 2, v0, v0 + 2, v0 + 3 });
        quads += 1;
        if (quads == batch) {
            dvui.renderTriangles(bld.build_unowned(), null) catch {};
            bld = dvui.Triangles.Builder.init(ar, 4 * batch, 6 * batch) catch return;
            quads = 0;
        }
    }
    if (quads > 0) dvui.renderTriangles(bld.build_unowned(), null) catch {};
}
