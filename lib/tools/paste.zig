//! What was copied, pasted (Mnemopyx, 2026-12-31): it follows the pointer by
//! the point it was taken by until it is clicked down, turned by < and >.
//! Elements are pasted by themselves, with the constraints among them; a
//! group pasted into its own sketch follows its original
//! (`skl.clips`). Where points of it meet what is there, joining them is
//! offered, by the same key and code as Mirror and Radial.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;
const Maker = tools.Maker;

pub const tool: tools.Tool = .{
    .name = "paste",
    .next = tools.asks(&.{.{ .kind = .place, .ask = "Click where it goes. < and > turn it. ", .turns = true, .offers = .{ .on = .held, .meets = true } }}),
    .stand = tools.standHere,
    .make = make,
    .after = .leave,
    .pastes = true,
    .example = &.{.{ .at = .{ .x = 60, .y = 45 } }},
    .example_chosen = &.{5},
};

fn make(m: *Maker, c: tools.Answers) Maker.Error!void {
    const clip = m.clip orelse return m.refuse("Nothing is copied yet: choose geometry and copy it first. ");
    const turn = c[0].typed_way orelse 0;
    m.way = turn;
    const one = try m.a.create(skl.clips.Clip);
    // (What the document is given outlives what was copied.)
    one.* = if (m.final) try clip.clone(m.a) else clip.*;
    _ = try m.doOr(.{ .paste = .{ .clip = one[0..1], .at = c[0].at, .turn = std.math.degreesToRadians(turn), .own = m.own } }, "That could not be pasted here. ");
    const s = m.sketch;
    var new: std.ArrayList(skl.GeomId) = .empty;
    for (s.geometry.items[m.first_new..], m.first_new..) |g, i| if (!g.removed) try new.append(m.a, @intCast(i));
    m.picks = new.items;
    try joins(m, new.items, c[0]);
    m.note = try told(m, clip, turn);
}

fn joins(m: *Maker, new: []const skl.GeomId, c: tools.Answer) Maker.Error!void {
    const s = m.sketch;
    const js = try skl.copying.joins(s, m.a, &.{new});
    const ks = try m.a.alloc(skl.Constraint, js.len);
    const at = try m.a.alloc(tools.Point, js.len);
    for (js, ks, at) |j, *k, *p| {
        k.* = .{ .kind = .{ .coincident = .{ j.a, j.b } } };
        p.* = s.point(j.a) catch c.at;
    }
    // On a curve, or where two cross: held there by the point it was
    // taken by, if that is one of its own.
    if (c.kept.on) switch (c.on) {
        .curve, .crossing => find: for (new) |g| {
            var buf: [3]skl.PointRef = undefined;
            for (skl.copying.pointsOf(s, g, &buf)) |r| {
                if (tools.dist(s.point(r) catch continue, c.at) > 1e-6) continue;
                try m.join(r, c);
                break :find;
            }
        },
        else => {},
    };
    try m.joinAll(ks, at, c.kept.meets or (c.kept.on and c.on == .point));
}

fn told(m: *Maker, clip: *const skl.clips.Clip, turn: f64) error{OutOfMemory}![]const u8 {
    const linked = m.own and clip.links.len > 0;
    const quarter = @abs(@rem(turn, 90)) < 1e-9;
    const outside = clip.outside;
    return std.mem.concat(m.a, u8, &.{
        if (linked) "Pasted, linked: change the group and its copies follow. Explode gives a copy its own geometry. " else "Pasted. ",
        if (outside == 0) "" else if (outside == 1) "One constraint to what was not copied stayed behind. " else try std.fmt.allocPrint(m.a, "{d} constraints to what was not copied stayed behind. ", .{outside}),
        if (!quarter and clip.directed()) "Turned, its level and upright sides are held square to each other, not to the sheet. " else "",
    });
}
