//! A tool's `make`, run on a lane: for the preview, and for the result.

const std = @import("std");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const tools = @import("root.zig");
const copies = @import("copies.zig");
const sizes = @import("sizes.zig");
const skl = tools.skl;
const Allocator = std.mem.Allocator;

pub const Lane = jobs.Lane(Job);

/// What tools are set to, on the ribbon and in Properties, until changed.
pub const Options = struct {
    /// A polygon's sides.
    sides: u32 = 6,
    /// Radial symmetry's copies in a full turn, and whether each is
    /// reflected too.
    around: u32 = 6,
    reflected: bool = false,
    /// A new guide's sections, and what is done in them.
    guide: skl.guide.Spec = .{},
    /// An offset's parallels.
    parallels: u32 = 1,
    /// An array's cells; a polar grid's.
    cols: u32 = 4,
    rows: u32 = 3,
    sectors: u32 = 8,
    rings: u32 = 1,
    /// A dial's divisions.
    large: u32 = 12,
    small: u32 = 4,
    /// A tessellation's tile, whether whole tiles only, how far out the
    /// area is, and the one an area is to join.
    tile: u32 = 6,
    whole: bool = false,
    area: u32 = 0,
    joins: ?skl.GeomId = null,
    /// Within this of a centre, a radius is 0. mm.
    zero: f64 = 0,
    /// How far a dimension's value may be from what it measures, and how
    /// far a length's stands off it until it is placed. mm.
    reach: f64 = 12,
    stand_off: f64 = 0,
    /// What is chosen is added to what was.
    add: bool = false,
    /// Transform: the object (null: the one the first curve chosen is of),
    /// what a drag changes, and whether in steps.
    object: ?skl.GroupId = null,
    turns: tools.canvas.transform.Mode = .rotate,
    steps: bool = false,
    /// Trim: what the piece leaves on no closed path goes with it.
    orphans: bool = false,
};

/// What a tool is used under, besides its answers.
pub const Conditions = struct {
    /// New geometry is construction geometry.
    construction: bool = false,
    copies: copies.Copies = .{},
    options: Options = .{},
    /// The curves chosen, and the points that are geometry of their own.
    chosen: []const skl.GeomId = &.{},
    points: []const skl.GeomId = &.{},
    /// What is pasted, and whether it was copied from this sketch.
    clip: ?*Clipped = null,
    own: bool = false,
};

/// What was cut or copied, kept until something else is, and while a job
/// works from it. Only read.
pub const Clipped = struct {
    gpa: Allocator,
    arena: std.heap.ArenaAllocator,
    clip: skl.clips.Clip,
    uses: std.atomic.Value(u32) = .init(1),

    /// Geometry `gs` of `s`, to be pasted by `base`.
    pub fn make(gpa: Allocator, s: *const skl.Sketch, gs: []const skl.GeomId, base: tools.Point) skl.clips.Error!*Clipped {
        const c = try gpa.create(Clipped);
        errdefer gpa.destroy(c);
        c.* = .{ .gpa = gpa, .arena = .init(gpa), .clip = undefined };
        errdefer c.arena.deinit();
        var scratch: std.heap.ArenaAllocator = .init(gpa);
        defer scratch.deinit();
        c.clip = try skl.clips.take(c.arena.allocator(), scratch.allocator(), s, gs, base);
        return c;
    }

    pub fn use(c: *Clipped) *Clipped {
        _ = c.uses.fetchAdd(1, .monotonic);
        return c;
    }

    pub fn letGo(c: *Clipped) void {
        if (c.uses.fetchSub(1, .acq_rel) != 1) return;
        c.arena.deinit();
        c.gpa.destroy(c);
    }
};

/// The sketch as it was at a revision of the document, copied once and
/// only read after: every job from then on starts from it, so frames
/// skipped never change what comes of a drag.
pub const Base = struct {
    gpa: Allocator,
    arena: std.heap.ArenaAllocator,
    sketch: skl.Sketch,
    rev: u64,
    uses: std.atomic.Value(u32) = .init(1),

    pub fn make(gpa: Allocator, s: *const skl.Sketch, rev: u64) Allocator.Error!*Base {
        const b = try gpa.create(Base);
        errdefer gpa.destroy(b);
        b.* = .{ .gpa = gpa, .arena = .init(gpa), .sketch = undefined, .rev = rev };
        errdefer b.arena.deinit();
        b.sketch = try s.clone(b.arena.allocator());
        return b;
    }

    pub fn use(b: *Base) *Base {
        _ = b.uses.fetchAdd(1, .monotonic);
        return b;
    }

    pub fn letGo(b: *Base) void {
        if (b.uses.fetchSub(1, .acq_rel) != 1) return;
        b.arena.deinit();
        b.gpa.destroy(b);
    }
};

/// What came of it: a sketch and the sub-actions that made it, or why not.
pub const Made = struct {
    arena: std.heap.ArenaAllocator,
    tool: *const tools.Tool,
    /// Of the last answer, not a preview.
    final: bool,
    rev: u64,
    /// Geometry from here on is new.
    first_new: usize,
    refused: ?[]const u8 = null,
    sketch: *skl.Sketch,
    edits: []const tools.SketchEdit = &.{},
    cuts: []const layout.model.SketchCut = &.{},
    gone: []const skl.pieces.Found = &.{},
    gained: []const layout.geom.Segment = &.{},
    marks: []const layout.geom.Point = &.{},
    lit: []const skl.GeomId = &.{},
    /// Where what was made meets what was there, or itself: offered to be
    /// joined.
    meets: []const layout.geom.Point = &.{},
    /// All that is to be chosen now, where that is more than one thing.
    picks: []const skl.GeomId = &.{},
    /// What `size` is of: from here to there.
    guide: ?[2]layout.geom.Point = null,
    /// Geometry of what is to be chosen now.
    choose: ?skl.GeomId = null,
    /// What is chosen now, if the tool chooses.
    chooses: ?[]const tools.On = null,
    /// It is added to what was.
    adds: bool = false,
    /// The next run's first answer.
    next: ?tools.Answer = null,
    /// What is being set, for the pointer's readout, mm.
    size: ?f64 = null,
    /// Which way it lies, degrees.
    way: ?f64 = null,
    /// How many dimensions it keeps of sizes typed: its last constraints.
    kept: usize = 0,
    out: u32 = 0,
    note: []const u8 = "",
    /// A preview's: what its constraints leave free, for Properties.
    analysis: ?skl.solver.Analysis = null,

    pub fn drop(m: *Made) void {
        m.arena.deinit();
    }

    /// For `Model.editSketchRun`, so that it does not solve again.
    pub fn handOver(m: *const Made) layout.model.SketchMade {
        return .{ .sketch = m.sketch, .cuts = m.cuts, .out = m.out };
    }
};

pub const Job = struct {
    base: *Base,
    tool: *const tools.Tool,
    given: tools.Answers,
    /// How many are given, the pointer's among them.
    n: usize,
    final: bool,
    conditions: Conditions,

    pub const name = "sketch tool";
    pub const order: jobs.Order = .newest;
    pub const Result = Made;

    /// `base` and what `conditions` holds are the job's own from here on.
    pub fn init(base: *Base, tool: *const tools.Tool, given: tools.Answers, n: usize, final: bool, conditions: Conditions) Allocator.Error!Job {
        var c = conditions;
        c.chosen = try base.gpa.dupe(skl.GeomId, conditions.chosen);
        errdefer base.gpa.free(c.chosen);
        c.points = try base.gpa.dupe(skl.GeomId, conditions.points);
        c.clip = if (conditions.clip) |x| x.use() else null;
        return .{ .base = base.use(), .tool = tool, .given = given, .n = n, .final = final, .conditions = c };
    }

    pub fn deinit(j: *Job) void {
        j.base.gpa.free(j.conditions.chosen);
        j.base.gpa.free(j.conditions.points);
        if (j.conditions.clip) |x| x.letGo();
        j.base.letGo();
    }

    pub fn drop(m: *Made) void {
        m.drop();
    }

    pub fn run(j: *Job, t: *jobs.Task) !Made {
        try t.at("making it in a copy of the sketch");
        return make(j, .{ .ctx = t, .asked = jobs.Task.hook });
    }
};

/// Makes it now, on this thread.
pub fn make(j: *const Job, stop: @FieldType(skl.Sketch, "stop")) error{ OutOfMemory, Canceled }!Made {
    var out: Made = .{ .arena = .init(j.base.gpa), .tool = j.tool, .final = j.final, .rev = j.base.rev, .first_new = j.base.sketch.geometry.items.len, .sketch = undefined };
    errdefer out.arena.deinit();
    const a = out.arena.allocator();
    out.sketch = try a.create(skl.Sketch);
    out.sketch.* = try j.base.sketch.clone(a);
    out.sketch.stop = stop;
    var m: tools.Maker = .{ .sketch = out.sketch, .a = a, .n = j.n, .final = j.final, .first_new = out.first_new, .construction = j.conditions.construction, .options = j.conditions.options, .chosen = try a.dupe(skl.GeomId, j.conditions.chosen), .points = try a.dupe(skl.GeomId, j.conditions.points), .clip = if (j.conditions.clip) |c| &c.clip else null, .own = j.conditions.own };
    var given = j.given;
    m.about = if (j.n > 0 and !j.tool.held and !j.tool.only_chooses) tools.guides.of(m.sketch, j.tool, given[0]) else null;
    const done = made: {
        if (m.about) |u| if (u.centred) {
            given[0].at = u.frame.c;
            given[0].on = .{ .point = .{ .geom = u.line, .role = .start } };
            given[0].kept.on = true;
            if (j.tool.centred.?(&u.frame, &given, &m.options)) |why| break :made m.refuse(why);
            if (j.n < tools.most) j.tool.stand(&given, j.n - 1);
        };
        break :made if (j.tool.make(&m, given)) (if (copies.after(&m, j.conditions.copies)) sizes.keep(&m, j.tool, &given) else |err| err) else |err| err;
    };
    done catch |err| switch (err) {
        error.Refused => out.refused = m.why,
        else => |e| return e,
    };
    out.sketch.stop = null;
    out.sketch.last = m.found;
    out.edits = m.edits.items;
    out.cuts = m.cuts.items;
    out.gone = m.gone.items;
    out.gained = m.gained.items;
    out.marks = m.marks.items;
    out.lit = m.lit.items;
    out.meets = m.meets.items;
    out.picks = m.picks;
    out.guide = m.guide;
    out.choose = m.choose;
    out.chooses = m.chooses;
    out.adds = m.options.add;
    out.next = m.next;
    out.size = m.size;
    out.way = m.way;
    out.kept = m.kept;
    out.out = m.out;
    out.note = m.note;
    if (!j.final and j.n > 0 and out.refused == null and !j.tool.only_chooses) out.analysis = out.sketch.analyse(j.base.gpa, a) catch null;
    return out;
}
