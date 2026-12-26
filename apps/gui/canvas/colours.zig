//! The canvas's colours, by what each means, as `sketch/colours.zig` names
//! the sketch editor's (Mnemopyx, 2026-12-25: "same theme support for
//! canvas").
//!
//! `Use` names every meaning. A canvas theme's file (`themes/*.zon`, under
//! `.canvas`) gives each a colour, `#rrggbb` or `#rrggbbaa`: one that
//! misses a name, or has one that is not here, does not compile. What
//! draws on a canvas (or in a flow, a plan or a 3D view) takes its colour
//! from `now` (`scripts/check-sketch-colours.py`); the document's own
//! colours go through the theme's light instead (`app.areaColor`,
//! `app.lineColor`). Strengths are of how a thing is drawn, and stay with
//! the drawing.

const std = @import("std");
const dvui = @import("dvui");
const canvas_theme = @import("theme.zig");

pub const Use = enum {
    /// What panels lie on; its edge, where it has one; its grid and axes.
    page,
    page_edge,
    grid,
    axis,

    /// Text and lines whose own colour nobody chose.
    ink,
    /// A panel's edge; a hole through one, or a cutout.
    panel_edge,
    cutout,
    /// A container's boundary (a shape not made a panel); a frame's, which
    /// works must stay in.
    boundary,
    work_area,

    /// What the layout is made of, which is never output: margins, folds,
    /// a panel's grid, tracks and their slots, the marks of text running on
    /// (breaks, threads), a view of another space.
    margin,
    fold,
    panel_grid,
    track,
    flow_mark,
    inset,
    /// The names of things, and notes on a view.
    name,

    /// Construction lines; what helps a tool aim (snap guides, its clicks).
    construction,
    assist,

    /// What is chosen; what a click would choose, or a tool works on.
    selected,
    hover,
    /// The inside of a grip that resizes.
    handle,
    /// What is pointed at in Properties' list of constraints.
    listed,
    /// What a tool would make.
    preview,
    /// What just changed (`signals.zig`).
    signal,

    /// Where typing goes: a track's cursor, the speckled caret in text; and
    /// a box still to be filled in an expression.
    text_cursor,
    caret,
    placeholder,

    /// A dimension or constraint that holds; one that only says what is.
    constraint,
    dimension_informational,
    /// A shaped track's path and its points.
    path_mark,

    /// What fails a check; the ground of a tile missing a glyph.
    problem,
    missing,

    /// The pointer drawn on the canvas, and the line round it.
    pointer,
    pointer_halo,
    /// The pointer's place on the rulers.
    ruler_mark,
    /// The note beside the pointer: its ground, text and edge.
    readout,
    readout_text,
    readout_edge,

    /// View › Show text construction: a face's heights, and the ink's box.
    measure_ascender,
    measure_cap,
    measure_x_height,
    measure_baseline,
    measure_descender,
    measure_box,
};

/// A colour of each use, by name.
pub const Set = std.enums.EnumFieldStruct(Use, dvui.Color, null);

/// The canvas theme's, as shown (through the display correction): set by
/// `app.setPalette`.
pub var now: Set = of(.light_table);

pub fn of(t: canvas_theme.Theme) Set {
    return switch (t) {
        inline else => |x| comptime canvas_theme.parsed(Set, canvas_theme.palette(x).canvas),
    };
}

/// Whether `c` is a pen's colour here, so that a line of it glows under a
/// lamp that makes pens glow: what is drawn by hand or asks for the eye,
/// not the surface, the layout's pencil lines or the pointer.
pub fn isPen(c: dvui.Color) bool {
    inline for (.{ "work_area", "construction", "assist", "selected", "hover", "listed", "preview", "text_cursor", "constraint", "path_mark", "problem" }) |n| {
        const p = @field(now, n);
        if (p.r == c.r and p.g == c.g and p.b == c.b) return true;
    }
    return false;
}
