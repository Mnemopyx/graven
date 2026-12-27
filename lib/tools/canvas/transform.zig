//! The chosen object turned, skewed or scaled about its pivot by a drag; a
//! click chooses the pivot. The arithmetic is the sketch's Transform too
//! (`../transform.zig`).

const std = @import("std");
const layout = @import("graven_layout");
const canvas = @import("root.zig");
const Transform = layout.geom.Transform;

/// What a drag changes.
pub const Mode = enum { rotate, skew, scale };

pub const Target = union(enum) {
    nothing,
    art: struct { panel: usize, index: usize },
    track: struct { parent: canvas.Parent, region: usize },
};

/// An object's transform, its pivot (canvas mm) and its own axes.
pub const Held = struct { xf: Transform, pivot: canvas.Point, axes: layout.geom.Affine };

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
    const h = of(m.doc, m.options.target) orelse return m.refuse("Transform: choose an object first (a track, line art or a placed figure). ");
    if (c[1].click) return choosePivot(m, c[1].at);
    const xf = dragged(m.options.turns, h, c[0].at, c[1].at, m.options.steps) orelse return m.refuse("It cannot be transformed that way from there. ");
    switch (m.options.target) {
        .nothing => unreachable,
        .art => |l| _ = try m.do(.setArtTransform, .{ l.panel, l.index, xf }),
        .track => |r| _ = try m.do(.setRegionTransform, .{ r.parent, r.region, xf }),
    }
}

fn choosePivot(m: *canvas.Maker, at: canvas.Point) canvas.Maker.Error!void {
    const why = "It cannot turn about that point. ";
    switch (m.options.target) {
        .nothing => unreachable,
        .art => |l| {
            const o = m.doc.posOf(m.doc.panels.items[l.panel]);
            const pa = m.doc.panels.items[l.panel].content.art.items[l.index];
            const inv = pa.matrix().inverse() orelse return m.refuse(why);
            _ = try m.do(.setArtPivot, .{ l.panel, l.index, inv.apply(.{ .x = at.x - o.x, .y = at.y - o.y }) });
        },
        .track => |r| {
            const reg = m.doc.regionsIn(r.parent)[r.region];
            const o = layout.constrain.frameOffset(m.doc, r.parent);
            const pos = m.doc.posOf(reg);
            var q: canvas.Point = .{ .x = at.x - o.x, .y = at.y - o.y };
            if (reg.matrix(pos)) |mx| q = (mx.inverse() orelse return m.refuse(why)).apply(q);
            _ = try m.do(.setRegionPivot, .{ r.parent, r.region, .{ .x = q.x - pos.x, .y = q.y - pos.y } });
        },
    }
    m.note = "Turns about the point clicked (Pivot at center in Properties goes back). ";
}

/// The transform of what `t` names, if it is there and has one.
pub fn of(m: *const canvas.Model, t: Target) ?Held {
    switch (t) {
        .nothing => return null,
        .art => |l| {
            if (l.panel >= m.panels.items.len) return null;
            const p = m.panels.items[l.panel];
            if (l.index >= p.content.art.items.len) return null;
            const pa = p.content.art.items[l.index];
            if (pa.localBox().isEmpty()) return null;
            const o = m.posOf(p);
            const q = pa.matrix().apply(pa.pivotLocal());
            return .{ .xf = pa.xf, .pivot = .{ .x = q.x + o.x, .y = q.y + o.y }, .axes = axesOf(pa.xf.rotate) };
        },
        .track => |r| {
            if (!m.hasParent(r.parent)) return null;
            const regs = m.regionsIn(r.parent);
            if (r.region >= regs.len) return null;
            const reg = regs[r.region];
            const pos = m.posOf(reg);
            const o = layout.constrain.frameOffset(m, r.parent);
            const pv = reg.pivotAt(pos);
            const q = if (reg.matrix(pos)) |mx| mx.apply(pv) else pv;
            return .{ .xf = reg.xf, .pivot = .{ .x = q.x + o.x, .y = q.y + o.y }, .axes = axesOf(reg.xf.rotate + std.math.degreesToRadians(layout.model.measure.degOf(reg.turn))) };
        },
    }
}

/// An object's own axes, turned by `rotate`: what it is skewed and scaled
/// along.
pub fn axesOf(rotate: f64) layout.geom.Affine {
    return (Transform{ .rotate = rotate }).linear();
}

/// A drag from `from` to `to`: a turn by the angle swept about the pivot, a
/// skew along the object's own x by how far the pointer went across, or a
/// scale by how far out it went along each of its axes; in `steps`, a turn
/// to 15°, a skew to 5°, a scale of both alike. Null: it means nothing
/// there.
pub fn dragged(mode: Mode, h: Held, from: canvas.Point, to: canvas.Point, steps: bool) ?Transform {
    var xf = h.xf;
    const v0: canvas.Point = .{ .x = from.x - h.pivot.x, .y = from.y - h.pivot.y };
    const v1: canvas.Point = .{ .x = to.x - h.pivot.x, .y = to.y - h.pivot.y };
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
