//! Rectangles, by two corners or about a centre; and round-rects, whose
//! corners a third answer pulls in (Mnemopyx, 2026-11-29): it is where a
//! corner's arc has its centre.

const std = @import("std");
const layout = @import("graven_layout");
const tools = @import("root.zig");
const skl = tools.skl;
const Maker = tools.Maker;
const Answers = tools.Answers;
const Box = layout.geom.Box;
const Variant = skl.library.RoundRectVariant;

const by_corners = [_]tools.Question{ .{ .kind = .place, .ask = "Click one corner. " }, .{ .kind = .place, .ask = "Click the opposite corner. ", .size = .box } };
const by_centre = [_]tools.Question{ .{ .kind = .place, .ask = "Click the center. ", .offers = .{ .on = .held } }, .{ .kind = .place, .ask = "Click a corner. ", .size = .box } };
const rounded = [_]tools.Question{.{ .kind = .place, .ask = "Click how far in the corners are rounded. ", .size = .made, .radius = true }};

const two = [_]tools.Answer{ .{ .at = .{ .x = 40, .y = 10 }, .on = .{ .point = .{ .geom = 3, .role = .end } } }, .{ .at = .{ .x = 60, .y = 25 } } };
const three = two ++ [_]tools.Answer{.{ .at = .{ .x = 57, .y = 22 } }};

pub const corners: tools.Tool = .{ .name = "rect_corners", .next = tools.asks(&by_corners), .stand = tools.standHere, .make = square(.corners), .after = .stay, .example = &two };
pub const centre: tools.Tool = .{ .name = "rect_centre", .next = tools.asks(&by_centre), .stand = tools.standHere, .make = square(.centre), .centred = tools.guides.square, .after = .stay, .example = &two };
pub const round_corners: tools.Tool = .{ .name = "round_rect_corners", .next = tools.asks(&(by_corners ++ rounded)), .stand = started(.corners), .make = round(.corners), .after = .stay, .example = &three };
pub const round_centre: tools.Tool = .{ .name = "round_rect_centre", .next = tools.asks(&(by_centre ++ rounded)), .stand = started(.centre), .make = round(.centre), .centred = tools.guides.square, .after = .stay, .example = &three };

fn box(m: *Maker, v: Variant, c: Answers) error{Refused}!Box {
    const b = skl.library.roundRectBox(v, c[0].at, c[1].at);
    return if (b.width() > 1e-9 and b.height() > 1e-9) b else m.refuse("A rectangle needs a width and a height. ");
}

/// The corner it is drawn from: its origin.
fn from(v: Variant, c: Answers) ?skl.group.Corner {
    return if (v == .corners) .at(c[0].at, c[1].at) else null;
}

fn square(comptime v: Variant) @FieldType(tools.Tool, "make") {
    return struct {
        fn f(m: *Maker, c: Answers) Maker.Error!void {
            const g = try m.object(.{ .rect = .{ .variant = v, .b = try box(m, v, c), .construction = m.construction, .corner = from(v, c) } }, "Rectangle made: drag it to resize; its width and height are in Properties. ");
            if (v == .centre) try m.join(.{ .geom = g + skl.library.Rect.centre, .role = .point }, c[0]);
            try held(m, g + skl.library.Rect.bottom, g + skl.library.Rect.right);
        }
    }.f;
}

fn round(comptime v: Variant) @FieldType(tools.Tool, "make") {
    return struct {
        fn f(m: *Maker, c: Answers) Maker.Error!void {
            const b = try box(m, v, c);
            const r = radius(b, c[2]);
            m.size = r;
            const g = try m.object(.{ .round_rect = .{ .variant = v, .b = b, .r = r, .construction = m.construction, .corner = from(v, c) } }, "Round-rect made: drag it to resize; its width, height and corner radius are in Properties. ");
            if (v == .centre) try m.join(.{ .geom = g + skl.library.RoundRect.centre, .role = .point }, c[0]);
            try held(m, g + skl.library.RoundRect.bottom, g + skl.library.RoundRect.right);
        }
    }.f;
}

/// About a guide's centre that only a square fits, its sides are kept
/// alike.
fn held(m: *Maker, a: skl.GeomId, b: skl.GeomId) Maker.Error!void {
    const f = m.heldTo() orelse return;
    if (!tools.guides.oblongs(f)) _ = try m.do(.{ .constrain = .{ .kind = .{ .equal = .{ .a = a, .b = b } } } });
}

/// Its corners not given yet: a starting radius.
fn started(comptime v: Variant) @FieldType(tools.Tool, "stand") {
    return struct {
        fn f(c: *Answers, n: usize) void {
            if (n != 1) return;
            const b = skl.library.roundRectBox(v, c[0].at, c[1].at);
            const r = skl.library.startRadius(b);
            c[2] = .{ .at = .{ .x = b.x1 - r, .y = b.y1 - r } };
        }
    }.f;
}

/// The radius typed, or with a corner's arc centred at the answer: how far in from the
/// nearest corner it is (the mean of across and down), from a hundredth of
/// the shorter side to just under half of it.
fn radius(b: Box, a: tools.Answer) f64 {
    const p = a.at;
    const dx = @min(@abs(p.x - b.x0), @abs(p.x - b.x1));
    const dy = @min(@abs(p.y - b.y0), @abs(p.y - b.y1));
    const short = @min(b.width(), b.height());
    return std.math.clamp(if (a.typed) |t| @abs(t) else (dx + dy) / 2, short * 0.01, short * 0.499);
}
