//! Slots (Mnemopyx, 2026-12-04; FreeCAD's): straight, by the centres of
//! its ends and how far out its sides are; and along an arc, its ends
//! round or flat.

const std = @import("std");
const tools = @import("root.zig");
const skl = tools.skl;
const Maker = tools.Maker;
const Answers = tools.Answers;

pub const slot: tools.Tool = .{
    .name = "slot",
    .next = tools.asks(&.{
        .{ .kind = .place, .ask = "Click the center of one end. ", .offers = .{ .on = .held } },
        .{ .kind = .place, .ask = "Click the center of the other end. ", .size = .last, .radius = true, .offers = .{ .on = .held, .lie = .turned } },
        .{ .kind = .place, .ask = "Click how far out its sides are. ", .size = .made },
    }),
    .stand = stand,
    .make = make,
    .after = .stay,
    .example = &.{ .{ .at = .{ .x = 40, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .end } } }, .{ .at = .{ .x = 70, .y = 10 }, .lie = .across }, .{ .at = .{ .x = 55, .y = 16 } } },
};

/// Its radius not given yet: a quarter of its length.
fn stand(c: *Answers, n: usize) void {
    if (n != 1) return;
    const p = c[1].at;
    c[2] = .{ .at = .{ .x = p.x - (p.y - c[0].at.y) / 4, .y = p.y + (p.x - c[0].at.x) / 4 } };
}

fn make(m: *Maker, c: Answers) Maker.Error!void {
    if (!(tools.dist(c[0].at, c[1].at) > 1e-9)) return m.refuse("A slot needs its two ends' centers apart. ");
    const r = if (c[2].typed) |t| @abs(t) else skl.library.slotRadius(c[0].at, c[1].at, c[2].at);
    if (!(r > 1e-9)) return m.refuse("A slot needs a width. ");
    m.size = r;
    const g = try m.object(.{ .slot = .{ .c0 = c[0].at, .c1 = c[1].at, .r = r, .construction = m.construction } }, "Slot made: drag it to change it; its length, radius and angle are in Properties. ");
    // Its level is outside the object: taken off, it can turn.
    try m.lie(g + skl.library.Slot.side, c[0], c[1]);
    try m.join(.{ .geom = g, .role = .centre }, c[0]);
    try m.join(.{ .geom = g + skl.library.Slot.second, .role = .centre }, c[1]);
}

const around = tools.asks(&.{
    .{ .kind = .place, .ask = "Click the center it runs round. ", .offers = .{ .on = .held } },
    .{ .kind = .place, .ask = "Click the middle of its start. ", .size = .last, .radius = true },
    .{ .kind = .place, .ask = "Click where it ends, counter-clockwise. " },
    .{ .kind = .place, .ask = "Click how wide it is. ", .size = .made },
});
const example = [_]tools.Answer{ .{ .at = .{ .x = 40, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .end } } }, .{ .at = .{ .x = 60, .y = 10 } }, .{ .at = .{ .x = 40, .y = 30 } }, .{ .at = .{ .x = 40, .y = 33 } } };

pub const arc_round: tools.Tool = .{ .name = "arc_slot", .next = around, .stand = standAround, .make = makeAround(.round), .after = .stay, .example = &example };
pub const arc_flat: tools.Tool = .{ .name = "arc_slot_flat", .next = around, .stand = standAround, .make = makeAround(.flat), .after = .stay, .example = &example };

/// Not given yet: a quarter turn, a fifth of its radius wide.
fn standAround(c: *Answers, n: usize) void {
    const o = c[0].at;
    if (n == 1) c[2] = .{ .at = tools.turned(o, c[1].at, std.math.pi / 2.0) };
    if (n <= 2) c[3] = .{ .at = .{ .x = o.x + (c[1].at.x - o.x) * 1.1, .y = o.y + (c[1].at.y - o.y) * 1.1 } };
}

fn makeAround(comptime ends: skl.library.ArcSlotEnds) @FieldType(tools.Tool, "make") {
    return struct {
        fn f(m: *Maker, c: Answers) Maker.Error!void {
            const o = c[0].at;
            const r = tools.dist(o, c[1].at);
            if (!(r > 1e-9)) return m.refuse("An arc slot needs a radius. ");
            const from = tools.angle(o, c[1].at);
            const sweep = tools.positive(tools.angle(o, c[2].at) - from);
            if (!(sweep > 1e-6)) return m.refuse("An arc slot needs an angle between its ends. ");
            // Twice how far off its middle the answer is, within reason.
            const w = std.math.clamp(if (c[3].typed) |t| @abs(t) else 2 * @abs(tools.dist(o, c[3].at) - r), r * 0.01, r * 1.98);
            m.size = w;
            const g = try m.object(.{ .arc_slot = .{ .ends = ends, .c = o, .r = r, .t0 = from, .t1 = from + sweep, .w = w, .construction = m.construction } }, "Arc slot made: drag it to change it; its radius, width and ends' angles are in Properties. ");
            try m.join(.{ .geom = g, .role = .centre }, c[0]);
        }
    }.f;
}
