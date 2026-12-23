//! Tracks laid out over the box dragged out: rows, columns, or one track,
//! as many as fit it and as long, in steps of what they are sized to.

const std = @import("std");
const layout = @import("graven_layout");
const canvas = @import("root.zig");

pub const tool: canvas.Tool = .{
    .name = "add_tracks",
    .next = canvas.asks(&.{
        .{ .kind = .place, .ask = "Drag out the tracks' area, or click two opposite corners. " },
        .{ .kind = .place, .ask = "Its opposite corner. " },
    }),
    .make = make,
    .after = .leave,
    .drags = true,
    .example = &.{ .{ .at = .{ .x = 20, .y = 150 } }, .{ .at = .{ .x = 80, .y = 120 } } },
};

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    const t = m.options.tracks;
    const plan = planned(m, c[0].at, c[1].at) orelse return m.refuse("There is nothing to size the tracks to: choose a style or a tile. ");
    const o = layout.constrain.frameOffset(m.doc, plan.parent);
    // Generated names are identifiers, numbered within the panel or space.
    var buf: [32]u8 = undefined;
    const name = m.doc.freshName(&buf, m.doc.containerOf(plan.parent), if (t.kind == .track) "Track" else if (plan.major == .row) "Column" else "Row");
    const style: ?layout.model.StyleId = if (t.prototype != null) null else t.style orelse blk: {
        const s = try m.do(.addStyle, .{ "Label", .{ .cap_height = 3 } });
        m.label_style = s;
        break :blk s;
    };
    // They may run past the panel: flagged, to be fitted or the panel
    // resized once their tiles show what is needed.
    const r = try m.doOr(.addTracks, .{ plan.parent, .{
        .name = name,
        .origin = .{ .x = plan.box.x0 - o.x, .y = plan.box.y1 - o.y },
        .major = plan.major,
        .kind = t.kind,
        .prototype = t.prototype,
        .style = style,
        .count = plan.count,
        .length = plan.length,
        .pitch = plan.pitch,
    } }, "The tracks were not added. ");
    m.plan = plan;
    m.choose = .{ .track = .{ .parent = plan.parent, .region = r } };
}

fn planned(m: *canvas.Maker, from: canvas.Point, at: canvas.Point) ?@import("job.zig").Plan {
    const t = m.options.tracks;
    // The unit (mm per u), and in it: the thickness of one track, the
    // shortest length and the step along.
    var pitch = t.pitch;
    var least = t.step / t.pitch;
    var step = least;
    var across: f64 = 1;
    if (t.prototype) |id| {
        if (m.doc.protoIndex(id) == null) return null;
        const p = m.doc.proto(id).*;
        // Its own unit: a 1 u key is 19.05 mm in any track.
        pitch = p.unit orelse if (p.art) |art| art.pitch else 19.05;
        least = p.smallest(t.major, .along);
        step = p.step(t.major, .along);
        across = p.smallest(t.major, .across);
    }
    if (!(pitch > 0 and step > 0 and across > 0)) return null;
    const dx = at.x - from.x;
    const dy = at.y - from.y;
    const d_along = @abs(if (t.major == .row) dx else dy) / pitch;
    const d_across = @abs(if (t.major == .row) dy else dx) / pitch;
    const length = @max(least, @round(d_along / step) * step);
    const n: usize = if (t.kind == .track) 1 else @max(1, @as(usize, @intFromFloat(@round(d_across / across))));
    const thick = @as(f64, @floatFromInt(n)) * across;
    const w = (if (t.major == .row) length else thick) * pitch;
    const h = (if (t.major == .row) thick else length) * pitch;
    const x0 = if (dx >= 0) from.x else from.x - w;
    const y0 = if (dy >= 0) from.y else from.y - h;
    return .{ .parent = m.options.parent(m.doc), .count = n, .length = length, .pitch = pitch, .major = t.major, .box = .{ .x0 = x0, .y0 = y0, .x1 = x0 + w, .y1 = y0 + h } };
}
