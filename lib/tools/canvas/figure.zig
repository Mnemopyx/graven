//! A figure placed: dragged out, as large as the drag reaches in its own
//! proportions; clicked, at its own size about there. Begun on a panel, it
//! is line art on it.

const layout = @import("graven_layout");
const canvas = @import("root.zig");

pub const tool: canvas.Tool = .{
    .name = "insert_figure",
    .next = canvas.asks(&.{
        .{ .kind = .place, .ask = "Click where the figure goes, or drag out its size. " },
        .{ .kind = .place, .ask = "How large it is. " },
    }),
    .make = make,
    .after = .leave,
    .drags = true,
    .click = .both,
    .example = &.{ .{ .at = .{ .x = 20, .y = 120 } }, .{ .at = .{ .x = 60, .y = 150 } } },
};

fn make(m: *canvas.Maker, c: canvas.Answers) canvas.Maker.Error!void {
    const fi = m.doc.figureIndex(m.options.figure) orelse return m.refuse("That figure is no longer in the document. ");
    const own = m.doc.figures.items[fi].bounds();
    if (own.isEmpty() or !(own.width() > 0) or !(own.height() > 0)) return m.refuse("That figure has no ink to place. ");
    const from = c[0].at;
    const b: canvas.Box = if (c[1].click) .{
        .x0 = from.x - own.width() / 2,
        .y0 = from.y - own.height() / 2,
        .x1 = from.x + own.width() / 2,
        .y1 = from.y + own.height() / 2,
    } else sized(from, c[1].at, own.width() / own.height());
    if (!(b.width() > 0)) return m.refuse("Too small to place. ");
    switch (c[0].on) {
        .panel => |id| if (m.doc.panelIndex(id)) |pi| {
            // As wide as dragged out; on a turned panel, its corner there.
            const at = m.doc.inFace(pi, .{ .x = b.x0, .y = b.y0 });
            const ai = try m.doOr(.placeFigureOnPanel, .{ pi, fi, at, b.width() }, "The figure was not placed. ");
            m.choose = .{ .art = .{ .panel = pi, .index = ai } };
            return;
        },
        else => {},
    }
    const k = try m.doOr(.placeFigure, .{ m.options.space, fi, .{ .x = b.x0, .y = b.y0 }, b.width(), m.options.layer }, "The figure was not placed. ");
    m.choose = .{ .figure = .{ .space = m.options.space, .index = k } };
}

/// The box from `from`, the way the drag went, in the proportion `aspect`.
fn sized(from: canvas.Point, at: canvas.Point, aspect: f64) canvas.Box {
    const dx = at.x - from.x;
    const dy = at.y - from.y;
    const w = @max(@abs(dx), @abs(dy) * aspect);
    const h = w / aspect;
    const x0 = if (dx < 0) from.x - w else from.x;
    const y0 = if (dy < 0) from.y - h else from.y;
    return .{ .x0 = x0, .y0 = y0, .x1 = x0 + w, .y1 = y0 + h };
}
