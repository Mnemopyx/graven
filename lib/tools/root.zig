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
/// How a sketch's marks are measured and placed.
pub const marks = layout.sketch_marks;
pub const Maker = @import("maker.zig").Maker;
pub const Session = @import("session.zig").Session;
pub const Made = @import("job.zig").Made;
pub const Conditions = @import("job.zig").Conditions;
pub const Options = @import("job.zig").Options;
pub const copies = @import("copies.zig");

/// Every tool made with the kit.
pub const all = [_]*const Tool{
    &@import("lines.zig").point,
    &@import("lines.zig").segment,
    &@import("lines.zig").polyline,
    &@import("lines.zig").line,
    &@import("lines.zig").ray,
    &@import("bezier.zig").tool,
    &@import("arcs.zig").centre,
    &@import("arcs.zig").three_points,
    &@import("tangent_arc.zig").tool,
    &@import("circles.zig").centre,
    &@import("circles.zig").two_points,
    &@import("circles.zig").three_points,
    &@import("circles.zig").tangent,
    &@import("ellipses.zig").centre,
    &@import("ellipses.zig").axis,
    &@import("ellipses.zig").arc,
    &@import("rects.zig").corners,
    &@import("rects.zig").centre,
    &@import("rects.zig").round_corners,
    &@import("rects.zig").round_centre,
    &@import("slots.zig").slot,
    &@import("slots.zig").arc_round,
    &@import("slots.zig").arc_flat,
    &@import("polygon.zig").tool,
    &@import("corners.zig").fillet,
    &@import("corners.zig").chamfer,
    &@import("trim.zig").tool,
    &@import("extend.zig").tool,
    &@import("symmetry.zig").mirror,
    &@import("symmetry.zig").radial,
    &@import("offset.zig").tool,
    &@import("grids.zig").polar,
    &@import("grids.zig").rect,
    &@import("grids.zig").dial,
    &@import("tessellate.zig").tool,
    &drag,
    &box,
};

/// What a tool made is said to be, and how it starts, for others that make
/// the same.
pub const dialRadii = @import("grids.zig").dialRadii;
pub const parallelsFell = @import("offset.zig").fell;

/// Moving what is there: begun by a press on it, not chosen.
pub const drag = @import("drag.zig").tool;
/// Choosing what is in a box: begun by a press on nothing that can move.
pub const box = @import("box.zig").tool;

/// The tool of that name, if it is one of the kit's.
pub fn byName(name: []const u8) ?*const Tool {
    if (@inComptime()) @setEvalBranchQuota(100_000);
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
    /// A dimension's value, or a sigil.
    constraint: skl.ConstraintId,
};

/// Which way a line drawn to an answer was made to lie.
pub const Level = enum { across, upright };

/// How far the pointer has gone round the first answer, counter-clockwise,
/// since the second: whole turns, and back, count. Radians.
pub const Turn = struct { from: f64, by: f64 };

/// A place, and what it is on.
pub const Answer = struct {
    at: Point,
    on: On = .nothing,
    /// The line to it from the answer before was close enough to level to
    /// be made so.
    level: ?Level = null,
    /// To a `turn` question: the kit's to fill in.
    turn: ?Turn = null,
    /// A distance typed for it, mm.
    typed: ?f64 = null,
    /// What the pointer is over, wherever the answer lands: for a tool
    /// that chooses what it works on (`Tool.gather`).
    over: On = .nothing,
};

pub const most = 4;
pub const Answers = [most]Answer;

pub const Kind = enum {
    /// Anywhere.
    place,
    /// The end of a line or an arc.
    curve_end,
    /// A curve, at the piece of it the answer is by.
    piece,
    /// A curve, wherever it is touched, by itself or by a point of it.
    touch,
    /// A line that can be reflected across.
    line,
    /// Anywhere; on a point under the pointer when there is one.
    centre,
    /// Anywhere; along a line under the pointer when there is one.
    axis,
    /// Anywhere: how far round it is.
    turn,
    /// To a side, as far as it is, or as was typed.
    side,
    /// Something that can be moved.
    grip,
    /// Where the pointer is, snapped to nothing (on the grid when that is
    /// asked for).
    free,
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
    next: *const fn (given: []const Answer, o: *const Options) ?Question,
    /// Why the last of `given` will not do, beyond its question's kind;
    /// null: it will. It may be changed to what is meant (an end, to its
    /// curve). Quick: asked on the event thread.
    check: ?*const fn (s: *const skl.Sketch, given: []Answer) ?[]const u8 = null,
    /// A tool that works on what is chosen: whether a click there answers,
    /// or chooses.
    gather: ?*const fn (s: *const skl.Sketch, c: *const Conditions, a: Answer) Gather = null,
    /// Shows something from before its first answer, though that is not
    /// its last (`Maker.n` says how many there are).
    early: bool = false,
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
    /// Changes only what is chosen (`Maker.chooses`), not the sketch: no
    /// undo step.
    only_chooses: bool = false,
    /// Answers that make something of the example sketch
    /// (`example.zig`), for the tests, and what is chosen for them.
    example: []const Answer,
    example_chosen: []const skl.GeomId = &.{},
};

pub const Gather = union(enum) {
    answers,
    /// This is chosen too.
    chooses: skl.GeomId,
    /// Neither, for this reason.
    neither: []const u8,
};

/// A tool half used: all there is to it.
pub const Run = struct {
    tool: ?*const Tool = null,
    given: Answers = undefined,
    n: usize = 0,
    /// A held tool's pointer has left where it was pressed.
    moved: bool = false,

    /// What is asked now.
    pub fn question(r: *const Run, o: *const Options) ?Question {
        return (r.tool orelse return null).next(r.given[0..r.n], o);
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
pub fn asks(comptime list: []const Question) *const fn ([]const Answer, *const Options) ?Question {
    comptime std.debug.assert(list.len <= most);
    return struct {
        fn f(given: []const Answer, _: *const Options) ?Question {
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
        .place, .centre, .axis, .turn, .side, .free => return true,
        .line => return a.on == .curve and skl.symmetry.canReflect(s, a.on.curve),
        .curve_end => {
            const r = if (a.on == .point) a.on.point else return false;
            if ((r.role != .start and r.role != .end) or r.geom >= s.geometry.items.len) return false;
            const g = s.geometry.items[r.geom];
            return !g.removed and (g.kind == .segment or g.kind == .arc);
        },
        .touch => return if (curveOf(a)) |g| g < s.geometry.items.len else false,
        .piece => return a.on == .curve and a.on.curve < s.geometry.items.len,
        .grip => return @import("drag.zig").grips(s, chosen, a.on),
    }
}

pub fn dist(p: Point, q: Point) f64 {
    return std.math.hypot(p.x - q.x, p.y - q.y);
}

/// What is on the curve `a` landed on, or on a point of.
pub fn curveOf(a: Answer) ?skl.GeomId {
    return switch (a.on) {
        .curve => |g| g,
        .point => |r| r.geom,
        else => null,
    };
}

pub fn angle(about: Point, p: Point) f64 {
    return std.math.atan2(p.y - about.y, p.x - about.x);
}

/// `p` turned `by` radians about `about`.
pub fn turned(about: Point, p: Point, by: f64) Point {
    const dx = p.x - about.x;
    const dy = p.y - about.y;
    return .{ .x = about.x + dx * @cos(by) - dy * @sin(by), .y = about.y + dx * @sin(by) + dy * @cos(by) };
}

/// An angle from 0 to a full turn.
pub fn positive(a: f64) f64 {
    return @mod(a, 2 * std.math.pi);
}

pub fn middle(p: Point, q: Point) Point {
    return .{ .x = (p.x + q.x) / 2, .y = (p.y + q.y) / 2 };
}

/// The centre of the circle through three points; null when they are in
/// line.
pub fn circleThrough(a: Point, b: Point, c: Point) ?Point {
    const d = 2 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y));
    if (@abs(d) < 1e-12) return null;
    const a2 = a.x * a.x + a.y * a.y;
    const b2 = b.x * b.x + b.y * b.y;
    const c2 = c.x * c.x + c.y * c.y;
    return .{
        .x = (a2 * (b.y - c.y) + b2 * (c.y - a.y) + c2 * (a.y - b.y)) / d,
        .y = (a2 * (c.x - b.x) + b2 * (a.x - c.x) + c2 * (b.x - a.x)) / d,
    };
}

test {
    _ = @import("session.zig");
    _ = @import("laws_test.zig");
}
