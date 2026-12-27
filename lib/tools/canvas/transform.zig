//! The chosen object turned, skewed or scaled about its pivot by a drag; a
//! click chooses the pivot. The arithmetic is the sketch's Transform too
//! (`../transform.zig`).

const std = @import("std");
const layout = @import("graven_layout");
const canvas = @import("root.zig");
const Transform = layout.geom.Transform;
const Affine = layout.geom.Affine;

/// What a drag changes.
pub const Mode = enum { rotate, skew, scale };

/// An object's transform, its pivot (canvas mm), its own axes, and what
/// takes a move on the canvas back to the frame it is set in (its groups'
/// and its face's transforms undone).
pub const Held = struct { xf: Transform, pivot: canvas.Point, axes: Affine, back: Affine = .identity };

pub const tool: canvas.Tool = .{
    .name = "transform",
    .next = canvas.asks(&.{
        .{ .kind = .free, .ask = "Drag to transform it; click to choose the point it turns about. " },
        .{ .kind = .free, .ask = "Let go when it is right. " },
    }),
    .make = make,
    .after = .stay,
    .drags = true,
    .click = .both,
    .example = &.{ .{ .at = .{ .x = 30, .y = 10 } }, .{ .at = .{ .x = 25, .y = 30 } } },
};

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    const id = m.options.target;
    const h = of(m.doc, id) orelse return m.refuse("Transform: choose an object first (a shape, panel, track, figure, image or group). ");
    if (c[1].click) return choosePivot(m, id, c[1].at);
    const xf = dragged(m.options.turns, h, c[0].at, c[1].at, m.options.steps) orelse return m.refuse("It cannot be transformed that way from there. ");
    _ = try m.do(.setTransform, .{ id, m.doc.turnable(id).?.own.with(xf) });
}

fn choosePivot(m: *canvas.Maker, id: canvas.ObjectId, at: canvas.Point) canvas.Maker.Error!void {
    const inv = m.doc.shownMap(id).?.inverse() orelse return m.refuse("It cannot turn about that point. ");
    _ = try m.do(.setPivot, .{ id, inv.apply(at) });
    m.note = "Turns about the point clicked (Pivot at center in Properties goes back). ";
}

/// The transform of object `id`, if it is there and has one.
pub fn of(m: *const canvas.Model, id: canvas.ObjectId) ?Held {
    const t = m.turnable(id) orelse return null;
    const map = m.shownMap(id) orelse return null;
    var back = (m.carriedBy(id) orelse return null).inverse() orelse return null;
    back.e = 0;
    back.f = 0;
    const own = t.own.xf();
    // A track may be laid out turned already: its axes are too.
    return .{ .xf = own, .pivot = map.apply(t.own.pivot orelse t.middle), .axes = axesOf(own.rotate + std.math.atan2(t.base.b, t.base.a)), .back = back };
}

/// An object's own axes, turned by `rotate`: what it is skewed and scaled
/// along.
pub fn axesOf(rotate: f64) Affine {
    return (Transform{ .rotate = rotate }).linear();
}

/// A drag from `from` to `to`: a turn by the angle swept about the pivot, a
/// skew along the object's own x by how far the pointer went across, or a
/// scale by how far out it went along each of its axes; in `steps`, a turn
/// to 15°, a skew to 5°, a scale of both alike. Null: it means nothing
/// there.
pub fn dragged(mode: Mode, h: Held, from: canvas.Point, to: canvas.Point, steps: bool) ?Transform {
    var xf = h.xf;
    const v0 = h.back.apply(.{ .x = from.x - h.pivot.x, .y = from.y - h.pivot.y });
    const v1 = h.back.apply(.{ .x = to.x - h.pivot.x, .y = to.y - h.pivot.y });
    // Into the object's own axes (its rotation undone).
    const inv = h.axes.inverse() orelse return null;
    const l0 = inv.apply(v0);
    const l1 = inv.apply(v1);
    const step = 15.0 * std.math.pi / 180.0;
    switch (mode) {
        .rotate => {
            if (std.math.hypot(v0.x, v0.y) < 1e-6 or std.math.hypot(v1.x, v1.y) < 1e-6) return null;
            xf.rotate = h.xf.rotate + std.math.atan2(v1.y, v1.x) - std.math.atan2(v0.y, v0.x);
            if (steps) xf.rotate = @round(xf.rotate / step) * step;
            // Kept within a turn either way.
            xf.rotate = std.math.atan2(@sin(xf.rotate), @cos(xf.rotate));
        },
        .skew => {
            if (@abs(l0.y) < 1e-3) return null;
            xf.skew_x = std.math.atan(@tan(h.xf.skew_x) + (l1.x - l0.x) / l0.y);
            if (steps) xf.skew_x = @round(xf.skew_x / (step / 3.0)) * (step / 3.0);
        },
        .scale => {
            if (steps) {
                const r0 = std.math.hypot(l0.x, l0.y);
                if (r0 < 1e-3) return null;
                const k = std.math.hypot(l1.x, l1.y) / r0;
                xf.scale_x = h.xf.scale_x * k;
                xf.scale_y = h.xf.scale_y * k;
            } else {
                if (@abs(l0.x) > 1e-3) xf.scale_x = h.xf.scale_x * l1.x / l0.x;
                if (@abs(l0.y) > 1e-3) xf.scale_y = h.xf.scale_y * l1.y / l0.y;
            }
            if (@abs(xf.scale_x) < 1e-3 or @abs(xf.scale_y) < 1e-3) return null;
        },
    }
    return if (xf.valid()) xf else null;
}
