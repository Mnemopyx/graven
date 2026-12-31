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
pub const Segment = layout.geom.Segment;
pub const SketchEdit = layout.model.SketchEdit;
/// How a sketch's marks are measured and placed.
pub const marks = layout.sketch_marks;
pub const Maker = @import("maker.zig").Maker;
pub const Session = @import("session.zig").Session(World);
/// The tools that work on the canvas's document.
pub const canvas = @import("canvas/root.zig");
/// The tools that work on a sheet's grid.
pub const sheet = @import("sheet/root.zig");
/// The tools that work on the window's views and their tabs.
pub const views = @import("views/root.zig");
/// Text typed in a field.
pub const text = @import("text/root.zig");
/// Text written in a document: the caret.
pub const writing = @import("writing/root.zig");
pub const Made = @import("job.zig").Made;
pub const Conditions = @import("job.zig").Conditions;
pub const Clipped = @import("job.zig").Clipped;
pub const Options = @import("job.zig").Options;
pub const copies = @import("copies.zig");
/// Drawing in a guide for symmetry.
pub const guides = @import("guides.zig");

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
    &@import("split.zig").tool,
    &@import("symmetry.zig").mirror,
    &@import("symmetry.zig").radial,
    &@import("offset.zig").tool,
    &@import("paste.zig").tool,
    &@import("guide.zig").tool,
    &@import("grids.zig").polar,
    &@import("grids.zig").rect,
    &@import("grids.zig").dial,
    &@import("tessellate.zig").tool,
    &drag,
    &box,
    &transform,
};

/// What a tool made is said to be, and how it starts, for others that make
/// the same.
pub const dialRadii = @import("grids.zig").dialRadii;
pub const parallelsFell = @import("offset.zig").fell;

/// Moving what is there: begun by a press on it, not chosen.
pub const drag = @import("drag.zig").tool;
/// Choosing what is in a box: begun by a press on nothing that can move.
pub const box = @import("box.zig").tool;

/// Turning, skewing or scaling the object chosen.
pub const transform = @import("transform.zig").tool;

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

pub const relate = @import("relate.zig");
pub const Lie = relate.Lie;
pub const Hints = relate.Hints;

/// How far the pointer has gone round the first answer, counter-clockwise,
/// since the second: whole turns, and back, count. Radians.
pub const Turn = struct { from: f64, by: f64 };

/// A place, and what it is on.
pub const Answer = struct {
    at: Point,
    on: On = .nothing,
    /// How the line to it from the answer before lies.
    lie: ?Lie = null,
    /// The line it makes one as long as, or the circle it makes one as
    /// round as.
    like: ?skl.GeomId = null,
    /// To a `turn` question: the kit's to fill in.
    turn: ?Turn = null,
    /// Which of the constraints offered of it are made (`Offers`).
    kept: Kept = .{},
    /// A distance typed for it, mm; and which way, in degrees.
    typed: ?f64 = null,
    typed_way: ?f64 = null,
    /// What was typed for its size (mm) and its way or height (degrees,
    /// mm), to be kept as dimensions of what is made (`sizes.zig`).
    held: [2]?f64 = .{ null, null },
    /// Taken as it is, not brought to an angle (Alt held).
    free: bool = false,
    /// What the pointer is over, wherever the answer lands: for a tool
    /// that chooses what it works on (`Tool.gather`).
    over: On = .nothing,
    /// The press before it was let go where it was (`Tool.click`).
    click: bool = false,
};

/// The constraints an answer is given with: with what it is on; that the
/// line to it lies as `Answer.lie` says; that it is of one size with
/// `Answer.like`.
/// And that what is made is joined wherever a point of it meets one that
/// was there (`Offers.meets`).
pub const Kept = struct { on: bool = false, lie: bool = false, like: bool = false, meets: bool = false };

/// What a tool holds of an answer, if it is accepted (Mnemopyx: shown
/// while you draw, accepted by a key, nothing applied silently).
pub const Offers = struct {
    on: enum {
        nothing,
        /// What is drawn passes through a point it lands on
        /// (`Maker.through`).
        passes,
        /// A point of what is drawn is held on what it lands on
        /// (`Maker.join`).
        held,
    } = .nothing,
    /// The line to it from the answer before (`Maker.lie`).
    lie: enum {
        nothing,
        /// Level or upright, parallel or square to a line.
        turned,
        /// Those, and tangent to a circle or an arc.
        any,
    } = .nothing,
    /// Of one size with something there (`Maker.like`): a line's length,
    /// or a circle's radius.
    like: enum { nothing, length, radius } = .nothing,
    /// Every place where what is made meets what was there, or itself
    /// (`Maker.meets`), joined with one key (Mnemopyx, 2026-12-31: pasting
    /// and the copying transforms have options for this alike).
    meets: bool = false,
};

/// One constraint offered.
pub const Offer = enum { join, lie_on, across, upright, parallel, square, tangent, equal };

/// What answer `a`, by what it is on, is offered to a question offering
/// `o`; the rest is `relate.hints`'.
pub fn offered(o: Offers, a: Answer) ?Offer {
    return switch (o.on) {
        .nothing => null,
        .passes => if (a.on == .point) .lie_on else null,
        .held => switch (a.on) {
            .point, .crossing => .join,
            .curve => .lie_on,
            .nothing, .constraint => null,
        },
    };
}

/// What way to lie is called when it is offered.
pub fn offerOf(l: Lie) Offer {
    return switch (l) {
        inline else => |_, tag| @field(Offer, @tagName(tag)),
    };
}

/// What is accepted of the answer being placed: with what it is on (a
/// point is the answer at once, `settles`; a curve is kept to, wherever the
/// pointer goes), until it is on something else; and a way for the line to it to lie, and what
/// it is of one size with, until it is given, wherever the pointer goes.
pub const Taken = struct {
    on: On = .nothing,
    lie: ?Lie = null,
    like: ?skl.GeomId = null,
    /// All that meets there.
    meets: bool = false,

    /// Accepts `what` of answer `a` to a question offering `o`, near to
    /// what `h` says, or, it being accepted, no longer; whether it is to be
    /// had. Level and upright are, near or not.
    pub fn accept(t: *Taken, o: Offers, a: Answer, h: Hints, what: Offer) bool {
        switch (what) {
            .join, .lie_on => {
                if (offered(o, a) != what) {
                    if (what != .join or !o.meets) return false;
                    t.meets = !t.meets;
                    return true;
                }
                t.on = if (sameOn(t.on, a.on)) .nothing else a.on;
            },
            .equal => {
                if (t.like != null) t.like = null else t.like = h.like orelse return false;
            },
            .across, .upright, .parallel, .square, .tangent => {
                if (o.lie == .nothing) return false;
                if (t.lie) |l| if (offerOf(l) == what) {
                    t.lie = null;
                    return true;
                };
                t.lie = switch (what) {
                    .across => .across,
                    .upright => .upright,
                    else => for (h.lies()) |x| {
                        if (x) |l| if (offerOf(l) == what) break l;
                    } else return false,
                };
            },
        }
        return true;
    }

    /// Whether `what`, not of what the answer is on, would be accepted.
    pub fn acceptable(t: Taken, o: Offers, h: Hints, what: Offer) bool {
        var x = t;
        return x.accept(o, .{ .at = .{ .x = 0, .y = 0 } }, h, what);
    }

    /// Answer `a`, with what is accepted of it marked.
    fn take(t: *Taken, a: Answer) Answer {
        if (!sameOn(t.on, a.on)) t.on = .nothing;
        var out = a;
        if (t.on != .nothing) out.kept.on = true;
        if (t.lie != null and std.meta.eql(t.lie, a.lie)) out.kept.lie = true;
        if (t.like != null and t.like == a.like) out.kept.like = true;
        if (t.meets) out.kept.meets = true;
        return out;
    }
};

/// Whether being on `on` leaves nothing of a place open: accepting it is
/// then the answer, with no click to give after (Mnemopyx, 2026-12-25: a
/// circle's centre accepted on a point and moved away from was lost).
/// A place on a curve can still go along it.
pub fn settles(on: On) bool {
    return on == .point or on == .crossing;
}

fn sameOn(a: On, b: On) bool {
    if (a == .crossing and b == .crossing)
        return a.crossing.a == b.crossing.a and a.crossing.b == b.crossing.b and dist(a.crossing.at, b.crossing.at) < 1e-6;
    return std.meta.eql(a, b);
}

pub const Kind = enum {
    /// Anywhere.
    place,
    /// The end of a line or an arc.
    curve_end,
    /// A curve, at the piece of it the answer is by.
    piece,
    /// A curve, at the place on it nearest the answer (a point on it, or a
    /// crossing, under the pointer first).
    on_curve,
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

const kit = @import("kit.zig");
const of_sketch = kit.Kit(World);
pub const most = kit.most;
pub const Escape = kit.Escape;
pub const Answers = of_sketch.Answers;
pub const Question = of_sketch.Question;
pub const Tool = of_sketch.Tool;
pub const Gather = of_sketch.Gather;
pub const Run = of_sketch.Run;
pub const asks = of_sketch.asks;
pub const Counted = of_sketch.Counted;
pub const Size = of_sketch.Size;

pub const counts = of_sketch.counts;
/// Values typed or stepped for an answer.
pub const values = @import("values.zig");
pub const sizes = @import("sizes.zig");
pub const stepped = values.stepped;
pub const standHere = of_sketch.standHere;

/// Tools that work on a sketch.
const World = struct {
    const job = @import("job.zig");
    pub const Subject = skl.Sketch;
    pub const Kind = @import("root.zig").Kind;
    pub const Answer = @import("root.zig").Answer;
    pub const Id = skl.GeomId;
    pub const Options = job.Options;
    pub const Conditions = job.Conditions;
    pub const Maker = @import("maker.zig").Maker;
    pub const Base = job.Base;
    pub const Job = job.Job;
    pub const Made = job.Made;
    pub const Lane = job.Lane;
    /// What a centred shape is held to.
    pub const About = skl.guide.Frame;

    pub const Key = struct { construction: bool, copies: copies.Copies, options: job.Options, clip: ?*const job.Clipped, own: bool };

    /// (A held tool's `chosen` cannot change under it.)
    pub fn key(c: *const job.Conditions) Key {
        return .{ .construction = c.construction, .copies = c.copies, .options = c.options, .clip = c.clip, .own = c.own };
    }

    pub fn admits(k: @This().Kind, s: *const skl.Sketch, c: *const job.Conditions, a: @This().Answer) bool {
        return @import("root.zig").admits(k, s, c.chosen, a);
    }

    pub const Offers = @import("root.zig").Offers;
    pub const Taken = @import("root.zig").Taken;
    pub const take = @import("root.zig").Taken.take;

    /// The pointer's way round, while a turn is asked.
    pub const Way = ?Turn;

    /// Answer `a` with how far round it is, when that is asked.
    pub fn follow(way: *Way, k: @This().Kind, given: []const @This().Answer, o: *const job.Options, a: @This().Answer) @This().Answer {
        if (k != .turn) {
            way.* = null;
            var out = a;
            // An end that was asked for is what it is given for.
            if (k == .curve_end) out.kept.on = true;
            return out;
        }
        const about = given[0].at;
        const first = given[1].at;
        if (way.* == null and dist(first, about) > o.zero) way.* = .{ .from = angle(about, first), .by = 0 };
        // At the centre the angle means nothing: as it was.
        if (dist(a.at, about) > o.zero) {
            const now = angle(about, a.at);
            if (way.*) |*t| {
                const pi = std.math.pi;
                const step = @mod(now - t.from - t.by + pi, 2 * pi) - pi;
                t.by = std.math.clamp(t.by + step, -2 * pi, 2 * pi);
            } else way.* = .{ .from = now, .by = 0 };
        }
        var out = a;
        out.turn = way.*;
        return out;
    }
};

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
        .piece, .on_curve => return a.on == .curve and a.on.curve < s.geometry.items.len,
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
    _ = @import("canvas/laws_test.zig");
    _ = @import("sheet/laws_test.zig");
    _ = @import("views/laws_test.zig");
    _ = @import("text/laws_test.zig");
    _ = @import("writing/laws_test.zig");
}
