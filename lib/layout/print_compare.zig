//! A print against its design (Mnemopyx, 2026-12-28, "print against design:
//! overlay the two and mark where they differ"): layer by layer, what a
//! printer's program lays over the design's own section there. Found on a
//! grid: material laid outside the design is extra; design no bead reaches
//! is missing, looked for along its outline and wherever it is open to the
//! air (sparse infill leaves gaps inside, which are meant).

const std = @import("std");
const geom = @import("graven_geom");
const gcode = @import("graven_format_gcode");
const Allocator = std.mem.Allocator;

/// How far apart they may be and still agree, mm: about what a printer
/// holds, with a slicer's allowance for the first layer's spread.
pub const tolerance = 0.25;
/// How far in from the outline what is missing is looked for: under one
/// line's width, which any slicer lays there.
const skin = 0.4;
/// The most places kept; past them only their volume is counted.
const most_marks = 300_000;

/// A place they differ: a run along x of a layer, its top at z.
pub const Mark = struct { x0: f32, x1: f32, y: f32, z: f32, high: f32 };

pub const Side = struct {
    marks: []const Mark = &.{},
    /// How many of `marks` there are up to the end of each layer.
    upto: []const u32 = &.{},
    /// mm³.
    volume: f64 = 0,
    /// The furthest any of it is from the design's outline, mm.
    most: f64 = 0,
};

pub const Report = struct {
    extra: Side = .{},
    missing: Side = .{},
    /// The grid's step, mm.
    step: f64 = 0,
    /// How much higher the print is than the design (less than 0: lower), mm.
    higher: f64 = 0,

    pub fn agrees(r: Report) bool {
        return r.extra.volume + r.missing.volume < 0.01;
    }
};

/// What the program lays, as much of it as this looks at.
pub const Print = struct {
    pos: []const [3]f32,
    kind: []const gcode.Kind,
    feature: []const gcode.Feature,
    width: []const f32,
    layer: []const u32,
    layers: []const f32,

    pub fn of(p: gcode.Program) Print {
        return .{ .pos = p.pos, .kind = p.kind, .feature = p.feature, .width = p.width, .layer = p.layer, .layers = p.layers };
    }

    pub fn dupe(p: Print, a: Allocator) Allocator.Error!Print {
        var o = p;
        inline for (@typeInfo(Print).@"struct".field_names) |f| @field(o, f) = try a.dupe(std.meta.Child(@TypeOf(@field(p, f))), @field(p, f));
        return o;
    }

    /// Whether move `k` makes some of the part itself.
    fn makes(p: Print, k: usize) bool {
        return p.kind[k] == .extrude and p.feature[k] != .skirt and p.feature[k] != .support and p.feature[k] != .purge;
    }
};

const Grid = struct {
    x0: f64,
    y0: f64,
    step: f64,
    w: usize,
    h: usize,

    fn col(g: Grid, x: f64) i64 {
        return @intFromFloat(@floor((x - g.x0) / g.step));
    }
    fn xOf(g: Grid, i: usize) f64 {
        return g.x0 + (@as(f64, @floatFromInt(i)) + 0.5) * g.step;
    }
    fn yOf(g: Grid, j: usize) f64 {
        return g.y0 + (@as(f64, @floatFromInt(j)) + 0.5) * g.step;
    }
};

/// `print` against the closed mesh `design`, both in the same coordinates;
/// the report's memory `a`'s, the work's `gpa`'s.
pub fn compare(gpa: Allocator, a: Allocator, design: geom.TriMesh, print: Print, stop: ?gcode.Stop) (Allocator.Error || error{Canceled})!Report {
    var lo: [3]f64 = @splat(std.math.inf(f64));
    var hi: [3]f64 = @splat(-std.math.inf(f64));
    for (design.tris) |t| for (t) |v| for (0..3) |c| {
        lo[c] = @min(lo[c], design.pos[v][c]);
        hi[c] = @max(hi[c], design.pos[v][c]);
    };
    if (!(hi[0] > lo[0]) or print.layers.len == 0) return .{};
    const design_top = hi[2];
    var top: f64 = 0;
    for (0..print.kind.len) |k| if (print.makes(k)) {
        for ([_][3]f32{ print.pos[k], print.pos[k + 1] }) |q| {
            for (0..2) |c| {
                lo[c] = @min(lo[c], q[c] - print.width[k]);
                hi[c] = @max(hi[c], q[c] + print.width[k]);
            }
            top = @max(top, q[2]);
        }
    };
    // Fine enough to tell a tolerance, coarser for something large.
    const across = hi[0] - lo[0] + 2;
    const deep = hi[1] - lo[1] + 2;
    const step = @max(0.1, @sqrt(across * deep / 2e6));
    const g: Grid = .{ .x0 = lo[0] - 1, .y0 = lo[1] - 1, .step = step, .w = @intFromFloat(@ceil(across / step)), .h = @intFromFloat(@ceil(deep / step)) };
    const n = g.w * g.h;
    const inside = try gpa.alloc(bool, n);
    defer gpa.free(inside);
    const laid = try gpa.alloc(bool, n);
    defer gpa.free(laid);
    const open = try gpa.alloc(bool, n);
    defer gpa.free(open);
    // From each cell to the design's outline, in thirds of a step.
    const far = try gpa.alloc(u16, n);
    defer gpa.free(far);
    var queue: std.ArrayList(u32) = .empty;
    defer queue.deinit(gpa);
    var crossings: std.ArrayList(Crossing) = .empty;
    defer crossings.deinit(gpa);

    const by_layer = try movesByLayer(gpa, print);
    defer gpa.free(by_layer.moves);
    defer gpa.free(by_layer.start);

    const thirds: f64 = 3 / step;
    const slack: u16 = @intFromFloat(@ceil(@max(tolerance, 1.5 * step) * thirds));
    const depth: u16 = @intFromFloat(@floor(@max(skin, 2.5 * step) * thirds));
    var extra: Gathered = .{};
    var missing: Gathered = .{};
    for (print.layers, 0..) |z, l| {
        try gcode.Stop.check(stop, 0);
        const below: f64 = if (l > 0) print.layers[l - 1] else 0;
        const high = if (z - below > 0.01 and z - below < 2) z - below else 0.2;
        try section(gpa, design, z - high / 2, g, inside, &crossings);
        @memset(laid, false);
        for (by_layer.moves[by_layer.start[l]..by_layer.start[l + 1]]) |k| lay(g, laid, print.pos[k], print.pos[k + 1], print.width[k]);
        try gcode.Stop.check(stop, 0);
        distances(g, inside, far);
        try openCells(gpa, g, laid, open, &queue);
        try gcode.Stop.check(stop, 0);
        for (0..g.h) |j| {
            var run_extra: ?usize = null;
            var run_missing: ?usize = null;
            for (0..g.w + 1) |i| {
                const c = j * g.w + i;
                const edge = i == g.w;
                const over = !edge and laid[c] and !inside[c] and far[c] > slack;
                const gone = !edge and !laid[c] and inside[c] and far[c] > slack and (open[c] or far[c] <= depth);
                if (over) extra.most = @max(extra.most, far[c]);
                if (gone) missing.most = @max(missing.most, far[c]);
                try extra.step(a, g, over, &run_extra, i, j, z, high);
                try missing.step(a, g, gone, &run_missing, i, j, z, high);
            }
        }
        try extra.upto.append(a, @intCast(extra.marks.items.len));
        try missing.upto.append(a, @intCast(missing.marks.items.len));
    }
    return .{ .extra = extra.side(thirds), .missing = missing.side(thirds), .step = step, .higher = top - design_top };
}

const Gathered = struct {
    marks: std.ArrayList(Mark) = .empty,
    upto: std.ArrayList(u32) = .empty,
    volume: f64 = 0,
    most: u16 = 0,

    /// Cell (`i`, `j`), `on` or not, after those before it in its row. (A
    /// lone cell is the grid's, not the print's.)
    fn step(s: *Gathered, a: Allocator, g: Grid, on: bool, run: *?usize, i: usize, j: usize, z: f64, high: f64) !void {
        if (on) {
            if (run.* == null) run.* = i;
            return;
        }
        const from = run.* orelse return;
        run.* = null;
        if (i - from < 2) return;
        s.volume += @as(f64, @floatFromInt(i - from)) * g.step * g.step * high;
        if (s.marks.items.len < most_marks) try s.marks.append(a, .{ .x0 = @floatCast(g.xOf(from)), .x1 = @floatCast(g.xOf(i - 1)), .y = @floatCast(g.yOf(j)), .z = @floatCast(z), .high = @floatCast(high) });
    }

    fn side(s: Gathered, thirds: f64) Side {
        return .{ .marks = s.marks.items, .upto = s.upto.items, .volume = s.volume, .most = @as(f64, @floatFromInt(s.most)) / thirds };
    }
};

fn movesByLayer(gpa: Allocator, p: Print) Allocator.Error!struct { moves: []u32, start: []u32 } {
    const start = try gpa.alloc(u32, p.layers.len + 1);
    errdefer gpa.free(start);
    @memset(start, 0);
    for (0..p.kind.len) |k| if (p.makes(k) and p.layer[k] < p.layers.len) {
        start[p.layer[k] + 1] += 1;
    };
    for (1..start.len) |i| start[i] += start[i - 1];
    const moves = try gpa.alloc(u32, start[p.layers.len]);
    errdefer gpa.free(moves);
    const at = try gpa.dupe(u32, start);
    defer gpa.free(at);
    for (0..p.kind.len) |k| if (p.makes(k) and p.layer[k] < p.layers.len) {
        moves[at[p.layer[k]]] = @intCast(k);
        at[p.layer[k]] += 1;
    };
    return .{ .moves = moves, .start = start };
}

const Crossing = struct { row: u32, x: f32, way: i8 };

/// The cells of `g` inside mesh `d` at height `z`: along each row, in where
/// more faces have been entered than left (solids may touch and overlap).
fn section(gpa: Allocator, d: geom.TriMesh, z: f64, g: Grid, out: []bool, crossings: *std.ArrayList(Crossing)) Allocator.Error!void {
    crossings.clearRetainingCapacity();
    for (d.tris) |t| {
        var p: [3][3]f64 = undefined;
        for (t, &p) |v, *o| o.* = .{ d.pos[v][0], d.pos[v][1], d.pos[v][2] };
        const up = [3]bool{ p[0][2] >= z, p[1][2] >= z, p[2][2] >= z };
        if (up[0] == up[1] and up[1] == up[2]) continue;
        // Where its plane at `z` cuts two of its edges.
        var ends: [2][2]f64 = undefined;
        var n: usize = 0;
        for (0..3) |i| {
            const j = (i + 1) % 3;
            if (up[i] == up[j]) continue;
            const f = (z - p[i][2]) / (p[j][2] - p[i][2]);
            ends[n] = .{ p[i][0] + (p[j][0] - p[i][0]) * f, p[i][1] + (p[j][1] - p[i][1]) * f };
            n += 1;
        }
        const nx = (p[1][1] - p[0][1]) * (p[2][2] - p[0][2]) - (p[1][2] - p[0][2]) * (p[2][1] - p[0][1]);
        if (nx == 0) continue;
        const a = if (ends[0][1] <= ends[1][1]) ends[0] else ends[1];
        const b = if (ends[0][1] <= ends[1][1]) ends[1] else ends[0];
        // Rows whose middles are from a's y up to, not at, b's.
        const from: i64 = @intFromFloat(@ceil((a[1] - g.y0) / g.step - 0.5));
        const to: i64 = @intFromFloat(@ceil((b[1] - g.y0) / g.step - 0.5));
        var j = @max(0, from);
        while (j < @min(to, @as(i64, @intCast(g.h)))) : (j += 1) {
            const y = g.yOf(@intCast(j));
            try crossings.append(gpa, .{ .row = @intCast(j), .x = @floatCast(a[0] + (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1])), .way = if (nx < 0) 1 else -1 });
        }
    }
    std.mem.sort(Crossing, crossings.items, {}, struct {
        fn lt(_: void, x: Crossing, y: Crossing) bool {
            return if (x.row != y.row) x.row < y.row else x.x < y.x;
        }
    }.lt);
    @memset(out, false);
    var in: i32 = 0;
    for (crossings.items, 0..) |c, k| {
        if (k > 0 and crossings.items[k - 1].row != c.row) in = 0;
        in += c.way;
        if (in <= 0 or k + 1 == crossings.items.len or crossings.items[k + 1].row != c.row) continue;
        const from = std.math.clamp(g.col(c.x + g.step / 2), 0, @as(i64, @intCast(g.w)));
        const to = std.math.clamp(g.col(crossings.items[k + 1].x + g.step / 2), 0, @as(i64, @intCast(g.w)));
        if (to > from) @memset(out[c.row * g.w + @as(usize, @intCast(from)) ..][0..@intCast(to - from)], true);
    }
}

/// The cells under a line `width` wide from `p` to `q`, its ends round.
fn lay(g: Grid, out: []bool, p: [3]f32, q: [3]f32, width: f32) void {
    const r: f64 = width / 2;
    const j0 = @max(0, @as(i64, @intFromFloat(@floor((@min(p[1], q[1]) - r - g.y0) / g.step))));
    const j1 = @min(@as(i64, @intCast(g.h)) - 1, @as(i64, @intFromFloat(@floor((@max(p[1], q[1]) + r - g.y0) / g.step))));
    const dx: f64 = q[0] - p[0];
    const dy: f64 = q[1] - p[1];
    const l2 = dx * dx + dy * dy;
    const len = @sqrt(l2);
    var j = j0;
    while (j <= j1) : (j += 1) {
        const y = g.yOf(@intCast(j));
        // Along the row, what the line's straight part and its ends cover.
        var from = std.math.inf(f64);
        var to = -std.math.inf(f64);
        for ([_][3]f32{ p, q }) |e| {
            const h = y - e[1];
            if (@abs(h) > r) continue;
            const w = @sqrt(r * r - h * h);
            from = @min(from, e[0] - w);
            to = @max(to, e[0] + w);
        }
        if (len > 0) {
            // Its two long sides, and its two ends' chords, at this height.
            const ox = -dy / len * r;
            const oy = dx / len * r;
            const c = [4][2]f64{ .{ p[0] + ox, p[1] + oy }, .{ q[0] + ox, q[1] + oy }, .{ q[0] - ox, q[1] - oy }, .{ p[0] - ox, p[1] - oy } };
            for (0..4) |i| {
                const a = c[i];
                const b = c[(i + 1) % 4];
                if ((a[1] <= y) == (b[1] <= y)) continue;
                const x = a[0] + (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1]);
                from = @min(from, x);
                to = @max(to, x);
            }
        }
        if (!(to > from)) continue;
        const x0 = std.math.clamp(g.col(from + g.step / 2), 0, @as(i64, @intCast(g.w)));
        const x1 = std.math.clamp(g.col(to + g.step / 2), 0, @as(i64, @intCast(g.w)));
        if (x1 > x0) @memset(out[@as(usize, @intCast(j)) * g.w + @as(usize, @intCast(x0)) ..][0..@intCast(x1 - x0)], true);
    }
}

/// How far each cell is from the nearest on the other side of the design's
/// outline, in thirds of a step (3 straight, 4 across a corner).
fn distances(g: Grid, inside: []const bool, far: []u16) void {
    const none: u16 = 60000;
    for (0..g.h) |j| for (0..g.w) |i| {
        const c = j * g.w + i;
        var d: u16 = none;
        if (i > 0) d = @min(d, if (inside[c - 1] != inside[c]) 2 else far[c - 1] +| 3);
        if (j > 0) {
            const u = c - g.w;
            d = @min(d, if (inside[u] != inside[c]) 2 else far[u] +| 3);
            if (i > 0 and inside[u - 1] == inside[c]) d = @min(d, far[u - 1] +| 4);
            if (i + 1 < g.w and inside[u + 1] == inside[c]) d = @min(d, far[u + 1] +| 4);
        }
        far[c] = @min(d, none);
    };
    var j = g.h;
    while (j > 0) {
        j -= 1;
        var i = g.w;
        while (i > 0) {
            i -= 1;
            const c = j * g.w + i;
            var d = far[c];
            if (i + 1 < g.w) d = @min(d, if (inside[c + 1] != inside[c]) 2 else far[c + 1] +| 3);
            if (j + 1 < g.h) {
                const u = c + g.w;
                d = @min(d, if (inside[u] != inside[c]) 2 else far[u] +| 3);
                if (i > 0 and inside[u - 1] == inside[c]) d = @min(d, far[u - 1] +| 4);
                if (i + 1 < g.w and inside[u + 1] == inside[c]) d = @min(d, far[u + 1] +| 4);
            }
            far[c] = d;
        }
    }
}

/// The cells reached from the grid's corner without crossing what is laid.
fn openCells(gpa: Allocator, g: Grid, laid: []const bool, open: []bool, queue: *std.ArrayList(u32)) Allocator.Error!void {
    @memset(open, false);
    queue.clearRetainingCapacity();
    try queue.append(gpa, 0);
    open[0] = true;
    while (queue.pop()) |c| {
        const i = c % g.w;
        const near = [4]?usize{ if (i > 0) c - 1 else null, if (i + 1 < g.w) c + 1 else null, if (c >= g.w) c - g.w else null, if (c + g.w < laid.len) c + g.w else null };
        for (near) |x| if (x) |q| if (!open[q] and !laid[q]) {
            open[q] = true;
            try queue.append(gpa, @intCast(q));
        };
    }
}

// Tests -------------------------------------------------------------------------

const testing = std.testing;

/// A box as a closed mesh.
fn testBox(a: Allocator, lo: [3]f32, hi: [3]f32) !geom.TriMesh {
    const pos = try a.alloc([3]f32, 8);
    for (pos, 0..) |*p, i| p.* = .{ if (i & 1 != 0) hi[0] else lo[0], if (i & 2 != 0) hi[1] else lo[1], if (i & 4 != 0) hi[2] else lo[2] };
    return .{ .pos = pos, .tris = try a.dupe([3]u32, &.{ .{ 0, 2, 1 }, .{ 1, 2, 3 }, .{ 4, 5, 6 }, .{ 5, 7, 6 }, .{ 0, 1, 4 }, .{ 1, 5, 4 }, .{ 2, 6, 3 }, .{ 3, 6, 7 }, .{ 0, 4, 2 }, .{ 2, 4, 6 }, .{ 1, 3, 5 }, .{ 3, 7, 5 } }) };
}

/// A program printing `count` layers of the square 0 to `size`, one wall
/// with nothing inside.
fn testPrint(a: Allocator, size: f32, count: u32) !gcode.Program {
    var text: std.Io.Writer.Allocating = .init(a);
    try text.writer.writeAll("M83\n");
    const e = size - 0.225;
    for (0..count) |l| {
        try text.writer.print("G1 Z{d:.2} F600\nG0 X0.225 Y0.225\n;TYPE:External perimeter\n;WIDTH:0.45\n", .{0.2 * @as(f32, @floatFromInt(l + 1))});
        for ([_][2]f32{ .{ e, 0.225 }, .{ e, e }, .{ 0.225, e }, .{ 0.225, 0.225 } }) |q| try text.writer.print("G1 X{d} Y{d} E1 F1800\n", .{ q[0], q[1] });
    }
    var d: gcode.Diag = .{};
    return gcode.read(a, text.written(), .{}, &d);
}

test "a print against its design: the same, too large, a hole filled, a layer short" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cube = try testBox(a, .{ 0, 0, 0 }, .{ 10, 10, 1 });
    // Its walls on the outline, hollow inside: as sparse infill, it agrees.
    const same = try compare(testing.allocator, a, cube, .of(try testPrint(a, 10, 5)), null);
    try testing.expectApproxEqAbs(0, same.extra.volume, 0.01);
    try testing.expectApproxEqAbs(0, same.missing.volume, 0.01);
    try testing.expectApproxEqAbs(0, same.higher, 1e-6);
    // Half a millimetre too large on two sides.
    const large = try compare(testing.allocator, a, cube, .of(try testPrint(a, 10.5, 5)), null);
    try testing.expect(large.extra.volume > 1 and large.extra.most > 0.3 and large.extra.most < 0.8);
    try testing.expectEqual(5, large.extra.upto.len);
    // Too small: missing round two sides.
    const small = try compare(testing.allocator, a, cube, .of(try testPrint(a, 9, 5)), null);
    try testing.expect(small.missing.volume > 2 and small.extra.volume == 0);
    // Printed two layers short.
    const short = try compare(testing.allocator, a, cube, .of(try testPrint(a, 10, 3)), null);
    try testing.expectApproxEqAbs(-0.4, short.higher, 1e-5);
}
