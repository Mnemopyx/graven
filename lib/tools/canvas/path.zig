//! A track's path in its own terms: `along` the track and `across` it, in
//! units of its pitch, from its origin.

const layout = @import("graven_layout");
const canvas = @import("root.zig");

pub const At = struct { along: f64, across: f64 };

/// A path point on the canvas, mm: at the start of a row, half a row in
/// (the middle of its thickness).
pub fn toCanvas(m: *const canvas.Model, parent: canvas.Parent, region: usize, p: At) canvas.Point {
    const o = layout.constrain.frameOffset(m, parent);
    const r = m.regionsIn(parent)[region];
    const pos = m.posOf(r);
    var q: canvas.Point = if (r.major() == .row)
        .{ .x = pos.x + p.along * r.pitchMm(), .y = pos.y - (p.across + 0.5) * r.pitchMm() }
    else
        .{ .x = pos.x + (p.across + 0.5) * r.pitchMm(), .y = pos.y - p.along * r.pitchMm() };
    // A turned track's: mapped as its content is.
    if (r.matrix(pos)) |mx| q = mx.apply(q);
    return .{ .x = o.x + q.x, .y = o.y + q.y };
}

pub fn fromCanvas(m: *const canvas.Model, parent: canvas.Parent, region: usize, p: canvas.Point) At {
    const o = layout.constrain.frameOffset(m, parent);
    const r = m.regionsIn(parent)[region];
    const pos = m.posOf(r);
    var q: canvas.Point = .{ .x = p.x - o.x, .y = p.y - o.y };
    if (r.matrix(pos)) |mx| if (mx.inverse()) |inv| {
        q = inv.apply(q);
    };
    return if (r.major() == .row)
        .{ .along = (q.x - pos.x) / r.pitchMm(), .across = (pos.y - q.y) / r.pitchMm() - 0.5 }
    else
        .{ .along = (pos.y - q.y) / r.pitchMm(), .across = (q.x - pos.x) / r.pitchMm() - 0.5 };
}
