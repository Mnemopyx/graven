//! What a tool makes with: sub-actions done in a copy of the sketch and
//! written down, so that the document can be given the same ones.

const std = @import("std");
const layout = @import("graven_layout");
const tools = @import("root.zig");
const copies = @import("copies.zig");
const skl = tools.skl;
const Point = tools.Point;
const SketchEdit = tools.SketchEdit;

pub const Maker = struct {
    /// The copy, with everything made so far.
    sketch: *skl.Sketch,
    /// Holds what is made, as long as it is wanted.
    a: std.mem.Allocator,
    /// New geometry is construction geometry.
    construction: bool = false,
    options: tools.Options = .{},
    /// What was chosen when the tool was used: curves, and points that are
    /// geometry of their own.
    chosen: []const skl.GeomId = &.{},
    points: []const skl.GeomId = &.{},
    /// What is pasted, and whether it was copied from this sketch.
    clip: ?*const skl.clips.Clip = null,
    own: bool = false,
    /// How many answers there are; the rest are stood in for.
    n: usize = tools.most,
    /// This is the result, not a preview.
    final: bool = false,
    /// Geometry from here on is new.
    first_new: usize = 0,
    edits: std.ArrayList(SketchEdit) = .empty,
    cuts: std.ArrayList(layout.model.SketchCut) = .empty,
    /// Geometry the tool drew, which linked copies are made of.
    drawn: std.ArrayList(skl.GeomId) = .empty,
    /// Copies only of what is drawn that joins something with copies.
    joining: bool = false,
    /// The guide it is drawn in, if any (`guides.zig`).
    about: ?tools.guides.Use = null,
    /// For the preview: pieces of the sketch as it was that go; what a
    /// curve gains; and geometry worked on, lit.
    gone: std.ArrayList(skl.pieces.Found) = .empty,
    gained: std.ArrayList(layout.geom.Segment) = .empty,
    lit: std.ArrayList(skl.GeomId) = .empty,
    /// Places it cuts curves at, marked: the first by the pointer.
    marks: std.ArrayList(layout.geom.Point) = .empty,
    /// Places where what is made meets what was there, or itself: marked, and
    /// offered to be joined (`Offers.meets`).
    meets: std.ArrayList(layout.geom.Point) = .empty,
    /// All that is to be chosen after, where that is more than one thing.
    picks: []const skl.GeomId = &.{},
    /// What `size` is of, for the preview: from here to there.
    guide: ?[2]layout.geom.Point = null,
    /// Geometry of what is to be chosen after.
    choose: ?skl.GeomId = null,
    /// What is chosen now (added to what was, with `options.add`): all
    /// that a tool of `only_chooses` makes.
    chooses: ?[]const tools.On = null,
    /// The next run's first answer: the tool goes on from it.
    next: ?tools.Answer = null,
    /// What is being set, for the pointer's readout, mm.
    size: ?f64 = null,
    /// Which way it lies, degrees, where the question says that counts.
    way: ?f64 = null,
    /// How many sizes that were typed are kept as dimensions, the last
    /// constraints made.
    kept: usize = 0,
    /// What the last sub-action returned.
    out: u32 = 0,
    /// What solving found, over all the sub-actions.
    found: @FieldType(skl.Sketch, "last") = .{},
    /// Why it was refused; what is said when it is done. Each constant, or
    /// from `a`.
    why: []const u8 = "",
    note: []const u8 = "",

    pub const Error = error{ Refused, Canceled, OutOfMemory };

    /// Does sub-action `e`: what it made (geometry's or a constraint's
    /// ID). One that can't be done refuses the whole run.
    pub fn do(m: *Maker, e: SketchEdit) Error!u32 {
        m.out = layout.model.Model.applySketchStep(m.sketch, m.a, m.a, e, &m.cuts) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            error.OutOfMemory => return error.OutOfMemory,
            else => return m.refuse(reason(err)),
        };
        const l = m.sketch.last;
        if (l.whatGave().len > 0 or l.turned_over or l.no_room) m.found = l;
        try m.edits.append(m.a, e);
        return m.out;
    }

    /// `do`, refused for the reason `why`.
    pub fn doOr(m: *Maker, e: SketchEdit, why: []const u8) Error!u32 {
        return m.do(e) catch |err| if (err == error.Refused) m.refuse(why) else err;
    }

    /// `do`, for the geometry that the tool is for: what is drawn.
    pub fn draw(m: *Maker, e: SketchEdit) Error!skl.GeomId {
        const g = try m.do(e);
        try m.drawn.append(m.a, g);
        return g;
    }

    /// The guide the shape is about, and held to.
    pub fn heldTo(m: *const Maker) ?*const skl.guide.Frame {
        return if (m.about) |*u| (if (u.centred) &u.frame else null) else null;
    }

    /// `draw`, for an object: it is chosen after, and `note` said.
    pub fn object(m: *Maker, e: SketchEdit, note: []const u8) Error!skl.GeomId {
        const g = try m.draw(e);
        m.choose = g;
        m.note = note;
        return g;
    }

    /// Curve `g` that was drawn made to pass through the point that answer
    /// `c` landed on, if it landed on one and that was accepted.
    pub fn through(m: *Maker, g: skl.GeomId, c: tools.Answer) Error!void {
        if (c.kept.on and c.on == .point and c.on.point.geom != g) _ = try m.do(.{ .constrain = .{ .kind = .{ .point_on = .{ .p = c.on.point, .on = g } } } });
    }

    /// Line `g`, drawn from answer `from` to answer `c`, held the way `c`
    /// has it lie, if that was accepted.
    pub fn lie(m: *Maker, g: skl.GeomId, from: tools.Answer, c: tools.Answer) Error!void {
        if (!c.kept.lie) return;
        if (c.lie) |l| if (l == .parallel) return m.alike(.parallel, l.parallel, g);
        _ = try m.do(.{
            .constrain = .{
                .kind = switch (c.lie orelse return) {
                    .across => .{ .horizontal = .{ .geom = g } },
                    .upright => .{ .vertical = .{ .geom = g } },
                    .parallel => unreachable,
                    .square => |h| .{ .perpendicular = .{ .a = h, .b = g } },
                    // Held on the curve where it touches, square to its radius
                    // there (a tangency would have a double root).
                    .tangent => |h| for ([_]tools.Answer{ from, c }, [_]@FieldType(skl.PointRef, "role"){ .start, .end }) |x, role| {
                        if (x.kept.on and tools.relate.isOn(m.sketch, x, h)) break .{ .normal = .{ .from = .{ .geom = h, .role = .centre }, .to = .{ .geom = g, .role = role }, .line = g } };
                    } else .{ .tangent = .{ .a = h, .b = g } },
                },
            },
        });
    }

    /// Line or circle `g` of one size with what answer `c` says, if that
    /// was accepted.
    pub fn like(m: *Maker, g: skl.GeomId, c: tools.Answer) Error!void {
        if (!c.kept.like) return;
        return m.alike(.equal, c.like orelse return, g);
    }

    /// `g` put in the set of what is `rel` with `h`.
    fn alike(m: *Maker, rel: skl.sets.Relation, h: skl.GeomId, g: skl.GeomId) Error!void {
        const whos = try m.a.dupe(skl.sets.Who, &.{ .{ .geom = h }, .{ .geom = g } });
        _ = try m.do(.{ .relate = .{ .rel = rel, .whos = whos } });
    }

    /// Nothing is made, for this reason; the tool goes on waiting for the
    /// same answer.
    pub fn refuse(m: *Maker, why: []const u8) error{Refused} {
        m.why = why;
        return error.Refused;
    }

    /// What was made meets at `places`: `ks` would hold it so, and do, each
    /// that takes some freedom away, when that is accepted (`kept`).
    pub fn joinAll(m: *Maker, ks: []const skl.Constraint, places: []const Point, kept: bool) Error!void {
        for (places) |p| {
            for (m.meets.items) |q| {
                if (tools.dist(p, q) < 1e-6) break;
            } else try m.meets.append(m.a, p);
        }
        if (!kept or ks.len == 0) return;
        var arena: std.heap.ArenaAllocator = .init(m.a);
        defer arena.deinit();
        const t = arena.allocator();
        var free = (m.sketch.analyse(t, t) catch return m.refuse("That could not be joined. ")).dof;
        for (ks) |k| {
            // (Tried first: one that another already says would only be in
            // the way of later changes.)
            var s = try m.sketch.clone(t);
            var cuts: std.ArrayList(layout.model.SketchCut) = .empty;
            const e: SketchEdit = .{ .constrain = k };
            _ = layout.model.Model.applySketchStep(&s, t, t, e, &cuts) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Canceled => return error.Canceled,
                else => continue,
            };
            const now = (s.analyse(t, t) catch continue).dof;
            if (now >= free) continue;
            free = now;
            _ = try m.do(e);
        }
    }

    /// Point `own` of what was drawn held on what answer `c` landed on, if
    /// that was accepted.
    pub fn join(m: *Maker, own: skl.PointRef, c: tools.Answer) Error!void {
        if (c.kept.on) switch (c.on) {
            .nothing, .constraint => {},
            .point => |q| if (q.geom != own.geom) {
                _ = try m.do(.{ .constrain = .{ .kind = .{ .coincident = .{ own, q } } } });
            },
            .curve => |g| if (g != own.geom) {
                _ = try m.do(.{ .constrain = .{ .kind = .{ .point_on = .{ .p = own, .on = g } } } });
            },
            .crossing => |x| {
                const p = try m.do(.{ .crossing = x });
                _ = try m.do(.{ .constrain = .{ .kind = .{ .coincident = .{ own, .{ .geom = p, .role = .point } } } } });
            },
        };
    }
};

/// Why a sub-action could not be done.
pub fn reason(err: anyerror) []const u8 {
    return switch (err) {
        error.NotConstruction => "Infinite lines and rays are construction only. ",
        error.WrongKind, error.NoSuchPoint => "That constraint does not fit what is selected. ",
        error.Sealed => "Part of an object: change it in its properties, or constrain it to geometry outside it. ",
        else => "That change could not be made. ",
    };
}
