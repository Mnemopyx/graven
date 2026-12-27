//! The piece of a curve clicked, between what crosses it, taken away; with
//! `orphans` (Shift held; Mnemopyx, 2026-12-27), what is joined to it that
//! would be left on no closed path goes too.

const tools = @import("root.zig");
const skl = tools.skl;

pub const tool: tools.Tool = .{
    .name = "trim",
    .next = tools.asks(&.{.{ .kind = .piece, .ask = "Click the piece of a curve to take away; with Shift, also what it leaves enclosing nothing. " }}),
    .stand = tools.standHere,
    .make = make,
    .after = .stay,
    .unchoose = true,
    .example = &.{.{ .at = .{ .x = 20, .y = 25 }, .on = .{ .curve = 4 } }},
};

fn make(m: *tools.Maker, c: tools.Answers) tools.Maker.Error!void {
    const g = c[0].on.curve;
    const at = c[0].at;
    const piece = skl.trim.target(m.sketch, m.a, g, at) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.Locked => m.refuse("That curve is not this sketch's to cut: an axis, external geometry, or an array's or dial's own lines. "),
        error.NotACurve, error.Unbounded => m.refuse("Trim works on lines, arcs, circles, ellipses and curves with ends. "),
        else => m.refuse("That curve could not be changed. "),
    };
    var n: usize = 1;
    const all = if (m.options.orphans) skl.trim.orphans(m.sketch, m.a, g, at) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => m.refuse("That curve could not be changed. "),
    } else &.{};
    if (all.len > 0) {
        for (all) |t| try m.gone.append(m.a, t.f);
        n = all.len;
    } else try m.gone.append(m.a, piece);
    const object = skl.composite.objectOf(m.sketch, skl.symmetry.originalAt(m.sketch, g, at).g) != null;
    _ = try m.do(.{ .trim = .{ .g = g, .at = at, .orphans = m.options.orphans } });
    m.note = if (object) "The object is now ordinary lines and arcs, its constraints kept; Ctrl+Z takes it back. " else if (n > 1) "Trimmed, with what it left enclosing nothing. " else "Trimmed. ";
}
