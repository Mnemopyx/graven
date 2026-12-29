//! Parallels of a line, an arc or a circle and what it joins (of what is
//! chosen only, when it is), linked: the curve, then the side and how far.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;

const what = "Click a line, an arc or a circle: what it joins is offset with it. ";

pub const tool: tools.Tool = .{
    .name = "offset",
    .next = tools.asks(&.{
        .{ .kind = .piece, .ask = what },
        .{ .kind = .side, .size = .made, .ask = "Click where the parallel goes, or Tab to type its distance. " },
    }),
    .check = check,
    .early = true,
    .stand = tools.standHere,
    .make = make,
    .count = tools.counts("Copies", .{.parallels}, 1, skl.offset.max_copies),
    .after = .leave,
    .example = &.{
        .{ .at = .{ .x = 30, .y = 10 }, .on = .{ .curve = 3 } },
        .{ .at = .{ .x = 30, .y = 14 } },
    },
};

fn check(s: *const skl.Sketch, given: []tools.Answer) ?[]const u8 {
    if (skl.offset.canOffset(s, given[0].on.curve)) return null;
    return "Offset works on lines, arcs and circles: ellipses and Bézier curves have no parallel of their own kind. ";
}

fn make(m: *tools.Maker, c: tools.Answers) tools.Maker.Error!void {
    const g = c[0].on.curve;
    const only = std.mem.indexOfScalar(skl.GeomId, m.chosen, g) != null;
    const path = skl.offset.run(m.sketch, m.a, g, if (only) m.chosen else null) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => m.refuse(what),
    };
    for (path) |x| try m.lit.append(m.a, x.g);
    if (m.n == 1) return;
    const there = skl.offset.reach(m.sketch, path, c[1].at);
    const d = if (c[1].typed) |t| std.math.copysign(@abs(t), there) else there;
    m.size = @abs(d);
    if (@abs(d) < 1e-6) return m.refuse("Click to one side of it. ");
    const wanted = m.options.parallels;
    const made = try m.doOr(.{ .offset = .{ .path = path, .distance = d, .copies = wanted } }, "Too far: a line or arc of the parallel would vanish. ");
    m.choose = made;
    const n = if (skl.composite.objectOf(m.sketch, made)) |o| skl.offset.copiesOf(m.sketch, o) else wanted;
    m.note = if (n < wanted) try fell(m.a, n, wanted) else "Offset: it follows its outline. Drag it, or set its distance in Properties; D holds it. ";
}

/// What is said when only `n` parallels of the `wanted` fit.
pub fn fell(a: std.mem.Allocator, n: u32, wanted: u32) error{OutOfMemory}![]const u8 {
    return std.fmt.allocPrint(a, "Only {d} of {d} fit: in the next a line or arc would vanish. ", .{ n, wanted });
}
