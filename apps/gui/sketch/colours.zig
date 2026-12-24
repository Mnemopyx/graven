//! The sketch editor's colours, by what each means (Mnemopyx, 2026-12-24:
//! "Each semantic use of color in the sketch UI should have a name/id and
//! themes assign a color palette to these").
//!
//! `Use` names every meaning. A canvas theme's file (`canvas/themes/*.zon`,
//! under `.sketch`) gives each a colour, `#rrggbb` or `#rrggbbaa`: one that
//! misses a name, or has one that is not here, does not compile. What
//! draws a sketch takes its colour from `now` and nowhere else
//! (`scripts/check-sketch-colours.py`): a new meaning is a new name here
//! and a colour in each theme, never a colour borrowed from another.
//! Strengths (a halo's, a tint's) are of how a thing is drawn, and stay
//! with the drawing.

const std = @import("std");
const dvui = @import("dvui");
const canvas_theme = @import("../canvas/theme.zig");

pub const Use = enum {
    /// What is drawn on, its grid, and its two axes.
    page,
    grid,
    axis,

    /// A curve or point that can still move; one its constraints hold.
    geometry_free,
    geometry_held,
    /// The same of construction geometry.
    construction,
    construction_held,
    /// The tint of an area whose curves close round it for certain.
    area_closed,

    /// What is chosen; what a click would choose, or a tool works on; what
    /// shares a constraint with what is chosen.
    selected,
    hover,
    related,
    /// What is pointed at in Properties' list of constraints.
    listed,
    /// The box dragged round what is to be chosen.
    select_box,

    /// A constraint's sigil; a dimension that holds its value; one that
    /// only says what it is.
    constraint,
    dimension,
    dimension_informational,
    /// A constraint offered while drawing, or accepted for what is drawn.
    offer,
    /// A divided path's ticks.
    path_mark,

    /// What a tool would make; what it would take away, and where it cuts.
    preview,
    removed,
    /// A tool's clicks, its guides and where it snaps.
    assist,
    /// What "As you draw" reflects across or turns about.
    copy_source,

    /// What conflicts or cannot be; a constraint that only repeats others.
    problem,
    redundant,

    /// The values beside the pointer: their ground, their text, one typed
    /// or held, and the mark of the one being typed.
    readout,
    readout_text,
    readout_held,
    readout_typing,
};

/// A colour of each use, by name.
pub const Set = std.enums.EnumFieldStruct(Use, dvui.Color, null);

/// The canvas theme's, as shown (through the display correction): set by
/// `app.setPalette`.
pub var now: Set = of(.light_table);

pub fn of(t: canvas_theme.Theme) Set {
    return switch (t) {
        inline else => |x| comptime parsed(canvas_theme.palette(x).sketch),
    };
}

fn parsed(comptime names: canvas_theme.SketchNames) Set {
    @setEvalBranchQuota(20_000);
    var out: Set = undefined;
    for (std.enums.values(Use)) |u| {
        const c = canvas_theme.hex(@field(names, @tagName(u)));
        @field(out, @tagName(u)) = .{ .r = c[0], .g = c[1], .b = c[2], .a = c[3] };
    }
    return out;
}

/// Whether `c` is a pen's colour here, so that a line of it glows under a
/// lamp that makes pens glow: not the surface's, a pencil's (what only
/// informs) or the readout's.
pub fn isPen(c: dvui.Color) bool {
    inline for (comptime std.enums.values(Use)) |u| switch (u) {
        .page, .grid, .axis, .area_closed, .dimension_informational, .readout, .readout_text, .readout_held, .readout_typing => {},
        else => {
            const p = @field(now, @tagName(u));
            if (p.r == c.r and p.g == c.g and p.b == c.b) return true;
        },
    };
    return false;
}
