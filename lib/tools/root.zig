//! What tools are made with (Mnemopyx, 2026-12-23: toolkits that keep
//! development on consistent paths, not one-offs). **A new tool is a file
//! here and a line in `all`**; nothing about it is written in the GUI but
//! its button and icon.
//!
//! A tool is a short list of questions and a function that makes something
//! of the answers:
//!
//!     pub const tool: Tool = .{
//!         .name = "tangent_arc",
//!         .next = tools.asks(&.{ .{ .kind = .curve_end, .ask = "…" }, … }),
//!         .stand = tools.standHere,
//!         .make = make,
//!         .after = .stay,
//!         .example = &.{ … },
//!     };
//!
//! Its state is the answers so far (`Run`) and nothing else: the question,
//! the prompt and the preview are worked out from them. After each move of
//! the pointer `make` turns the answers, the pointer standing for the next,
//! into sub-actions (`SketchEdit`s) tried in a copy of the sketch; after
//! the last answer the same function makes what the document takes, as one
//! undo step. Both on a lane (`lib/jobs`), never on the event thread.
//!
//! What a tool can reach is its answers and a `Maker`: not the document,
//! the window, the pointer or a key. Previews, escape, undo, refusals and
//! linked copies are the kit's (`Session`), written once; when something
//! does not fit, the kit is extended, not passed by. The rules every tool
//! keeps are tests over `all` (`laws_test.zig`), which a tool is covered
//! by from its `example`.
//!
//! `tangent_arc.zig` is the example to copy. The design: docs/tools.md.

const std = @import("std");
const layout = @import("graven_layout");

pub const skl = layout.model.sketch_;
pub const Point = layout.geom.Point;
pub const SketchEdit = layout.model.SketchEdit;
pub const Maker = @import("maker.zig").Maker;
pub const Session = @import("session.zig").Session;
pub const Made = @import("job.zig").Made;
pub const Conditions = @import("job.zig").Conditions;
pub const copies = @import("copies.zig");

/// Every tool made with the kit.
pub const all = [_]*const Tool{
    &@import("bezier.zig").tool,
    &@import("tangent_arc.zig").tool,
    &@import("trim.zig").tool,
    &drag,
};

/// Moving what is there: begun by a press on it, not chosen.
pub const drag = @import("drag.zig").tool;

/// The tool of that name, if it is one of the kit's.
pub fn byName(name: []const u8) ?*const Tool {
    for (all) |t| if (std.mem.eql(u8, t.name, name)) return t;
    return null;
}

/// What an answer landed on.
pub const On = union(enum) {
    nothing,
    point: skl.PointRef,
    curve: skl.GeomId,
    /// Where two curves cross, no point there yet.
    crossing: skl.pieces.Crossing,
};

/// A place, and what it is on.
pub const Answer = struct { at: Point, on: On = .nothing };

pub const most = 4;
pub const Answers = [most]Answer;

pub const Kind = enum {
    /// Anywhere.
    place,
    /// The end of a line or an arc.
    curve_end,
    /// A curve, at the piece of it the answer is by.
    piece,
    /// Something that can be moved.
    grip,
};

pub const Question = struct {
    kind: Kind,
    /// What is asked: shown while it is, and when an answer will not do.
    ask: []const u8,
};

pub const Tool = struct {
    /// As its `sketch.tool.<name>` action and icon are called.
    name: []const u8,
    /// What is asked next, given the answers so far; null: nothing more.
    next: *const fn (given: []const Answer) ?Question,
    /// Fills in the answers after `c[n]` (the pointer), not given yet, for
    /// the preview.
    stand: *const fn (c: *Answers, n: usize) void,
    /// Makes it, of all the answers: sub-actions through `m`, or a refusal
    /// (`m.refuse`). Called for previews and for the result alike.
    make: *const fn (m: *Maker, c: Answers) Maker.Error!void,
    /// Once made: on for another, or let go.
    after: enum { stay, leave },
    /// Pressed and let go, not clicked: the press is the first answer, the
    /// release the last, and one that has not moved is a click.
    held: bool = false,
    /// What was chosen may not be there after.
    unchoose: bool = false,
    /// Answers that make something of the example sketch
    /// (`example.zig`), for the tests.
    example: []const Answer,
};

/// A tool half used: all there is to it.
pub const Run = struct {
    tool: ?*const Tool = null,
    given: Answers = undefined,
    n: usize = 0,
    /// A held tool's pointer has left where it was pressed.
    moved: bool = false,

    /// What is asked now.
    pub fn question(r: *const Run) ?Question {
        return (r.tool orelse return null).next(r.given[0..r.n]);
    }
};

/// What escape does part way through a tool (Mnemopyx, 2026-12-23: a
/// setting, for every tool alike). With nothing given yet each lets the
/// tool go; a held one has one level only.
pub const Escape = enum {
    /// The last answer is taken back.
    back,
    /// The answers are dropped; the tool stays chosen.
    cancel,
    /// The tool is let go.
    deselect,
};

/// Questions that do not depend on the answers.
pub fn asks(comptime list: []const Question) *const fn ([]const Answer) ?Question {
    comptime std.debug.assert(list.len <= most);
    return struct {
        fn f(given: []const Answer) ?Question {
            return if (given.len < list.len) list[given.len] else null;
        }
    }.f;
}

/// Answers not given yet are where the pointer is.
pub fn standHere(c: *Answers, n: usize) void {
    for (c[n + 1 ..]) |*x| x.* = c[n];
}

/// Whether answer `a` will do for a question of kind `k`.
pub fn admits(k: Kind, s: *const skl.Sketch, chosen: []const skl.GeomId, a: Answer) bool {
    switch (k) {
        .place => return true,
        .curve_end => {
            const r = if (a.on == .point) a.on.point else return false;
            if ((r.role != .start and r.role != .end) or r.geom >= s.geometry.items.len) return false;
            const g = s.geometry.items[r.geom];
            return !g.removed and (g.kind == .segment or g.kind == .arc);
        },
        .piece => return a.on == .curve and a.on.curve < s.geometry.items.len,
        .grip => return @import("drag.zig").grips(s, chosen, a.on),
    }
}

pub fn dist(p: Point, q: Point) f64 {
    return std.math.hypot(p.x - q.x, p.y - q.y);
}

test {
    _ = @import("session.zig");
    _ = @import("laws_test.zig");
}
