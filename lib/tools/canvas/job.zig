//! A canvas tool's `make`, run on a lane in a copy of the document: for the
//! preview, and for the result.

const std = @import("std");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const canvas = @import("root.zig");
const history = layout.history;
const Allocator = std.mem.Allocator;
const ObjectId = canvas.ObjectId;
const Parent = canvas.Parent;

pub const Lane = jobs.Lane(Job);
pub const Task = jobs.Task;
pub const Stop = @FieldType(layout.model.sketch_.Sketch, "stop");

/// What tools are set to, on the ribbon and in Properties, and where on the
/// canvas they are used.
pub const Options = struct {
    /// The space shown; the panel chosen in it (`.none`: the space itself);
    /// the layer new objects go on.
    space: usize = 0,
    on: ObjectId = .none,
    layer: ObjectId = .none,
    /// Angles in steps (Shift).
    steps: bool = false,
    shape: canvas.Model.ShapeKind = .round_rect,
    /// A polygon's sides.
    sides: u32 = 6,
    /// An array's cells; round a centre, its cells round, its rings, and
    /// how far round it goes (degrees).
    polar: bool = false,
    cols: u32 = 4,
    rows: u32 = 3,
    around: u32 = 8,
    rings: u32 = 1,
    sweep: f64 = 360,
    tracks: Tracks = .{},
    /// The sketch whose points the holes being made are at (`.none`: the
    /// next begins a layer of its own).
    holes: ObjectId = .none,
    /// What an extension's tool kept from its last use (`Maker.memory`).
    memory: []const u8 = "",
    /// What an extension's tool is set to, as JSON.
    settings: []const u8 = "",
    /// What is pasted (`Conditions.chosen`): the point it was taken by,
    /// whether it was cut, and which it is of all that was copied.
    taken: canvas.Point = .{ .x = 0, .y = 0 },
    cut: bool = false,
    copied: u32 = 0,
    /// The figure to insert.
    figure: ObjectId = .none,
    /// The sketch Project plane onto surface puts there.
    sketch: ObjectId = .none,
    /// Transform: what is dragged, and what that changes.
    target: ObjectId = .none,
    turns: canvas.transform.Mode = .rotate,
    /// The stamp whose tiles are put on a grid (panel editing).
    stamp: ?struct { parent: Parent, grid: usize, stamp: usize } = null,
    /// The constraint is only to measure.
    measure: bool = false,
    /// How far a dimension may be from what it measures, mm.
    reach: f64 = 12,

    pub const Tracks = struct {
        major: layout.model.Major = .row,
        kind: layout.model.TileRegion.Kind = .region,
        /// Sized to a prototype's tiles, or (null) to a style's lines.
        prototype: ?layout.model.PrototypeId = null,
        /// Null: a Label style, made with the tracks.
        style: ?layout.model.StyleId = null,
        /// That style's line pitch, and the step of a track's length, mm.
        pitch: f64 = 5,
        step: f64 = 1,
    };

    /// Where new objects are put: the panel chosen, if it holds content,
    /// or the space.
    pub fn parent(o: *const Options, m: *const canvas.Model) Parent {
        if (o.on != .none) if (m.panelIndex(o.on)) |pi| if (m.panels.items[pi].content.holds) return .{ .panel = pi };
        return .{ .space = o.space };
    }
};

pub const Conditions = struct {
    options: Options = .{},
    chosen: []const ObjectId = &.{},
};

/// What is chosen after, as the document then has it.
pub const Choice = union(enum) {
    nothing,
    panel: usize,
    /// Holes in a panel, at a sketch's points.
    holes: struct { panel: usize, sketch: ObjectId },
    grid: struct { parent: Parent, index: usize },
    track: struct { parent: Parent, region: usize },
    guide: struct { space: usize, index: usize },
    art: struct { panel: usize, index: usize },
    figure: struct { space: usize, index: usize },
    path_point: ObjectId,
    ref_plane: ObjectId,
    generated: ObjectId,
    tile: layout.model.TileId,
    /// What was pasted, and what each is of now (`Model.Pasted`): in the
    /// document's memory.
    pasted: struct { ids: []const ObjectId, of: []const ObjectId, at: canvas.Point },
    /// What lies in this box.
    area: canvas.Box,
};

/// A constraint between two features, its value to be asked for.
pub const Asked = struct {
    a: canvas.ConstraintEnd,
    b: canvas.ConstraintEnd,
    /// As measured, mm.
    value: f64,
};

/// What a tool offers to be set to instead, from what is where it is used:
/// never done unasked. Constants.
pub const Suggestion = struct {
    /// Why, and what: "Circle of 4.5 mm: M4, normal fit".
    text: []const u8 = "",
    /// The settings it would have, as JSON (`Options.settings`).
    set: []const u8 = "",
};

/// Tracks being laid out: their box on the canvas, how many, and how long
/// each is, in units of `pitch` mm.
pub const Plan = struct {
    parent: Parent,
    count: usize,
    length: f64,
    pitch: f64,
    major: layout.model.Major,
    box: canvas.Box,
};

/// The document as it was at a revision, copied once and only read
/// after: every job from then on starts from it, so frames skipped never
/// change what comes of a drag.
pub const Base = struct {
    gpa: Allocator,
    doc: layout.native.Copy,
    rev: u64,
    uses: std.atomic.Value(u32) = .init(1),

    pub fn make(gpa: Allocator, m: *const canvas.Model, rev: u64) !*Base {
        const b = try gpa.create(Base);
        errdefer gpa.destroy(b);
        b.* = .{ .gpa = gpa, .doc = try .take(gpa, m), .rev = rev };
        return b;
    }

    pub fn use(b: *Base) *Base {
        _ = b.uses.fetchAdd(1, .monotonic);
        return b;
    }

    pub fn letGo(b: *Base) void {
        if (b.uses.fetchSub(1, .acq_rel) != 1) return;
        b.doc.deinit();
        b.gpa.destroy(b);
    }
};

/// What came of it: a document and the actions that made it, or why not.
pub const Made = struct {
    tool: *const canvas.Tool,
    /// Of the last answer, not a preview.
    final: bool,
    rev: u64,
    refused: ?[]const u8 = null,
    /// The document with it made, until taken (`handOver`).
    doc: ?canvas.Model,
    done: history.History,
    choose: Choice = .nothing,
    memory: []const u8 = "",
    ask: ?Asked = null,
    plan: ?Plan = null,
    label_style: ?layout.model.StyleId = null,
    next: ?canvas.Answer = null,
    note: []const u8 = "",
    suggest: Suggestion = .{},

    pub fn drop(m: *Made) void {
        if (m.doc) |*d| d.deinit();
        m.doc = null;
        m.done.deinit();
    }

    /// The document with it made: the caller's.
    pub fn handOver(m: *Made) ?canvas.Model {
        defer m.doc = null;
        return m.doc;
    }

    /// Whether it changes the document at all.
    pub fn changes(m: *const Made) bool {
        return m.done.log.items.len > 0;
    }
};

pub const Job = struct {
    base: *Base,
    tool: *const canvas.Tool,
    given: canvas.Answers,
    /// How many are given, the pointer's among them.
    n: usize,
    final: bool,
    conditions: Conditions,

    pub const name = "canvas tool";
    pub const order: jobs.Order = .newest;
    pub const Result = Made;

    /// `base` and what `conditions` holds are the job's own from here on.
    pub fn init(base: *Base, tool: *const canvas.Tool, given: canvas.Answers, n: usize, final: bool, conditions: Conditions) Allocator.Error!Job {
        var c = conditions;
        c.chosen = try base.gpa.dupe(ObjectId, conditions.chosen);
        return .{ .base = base.use(), .tool = tool, .given = given, .n = n, .final = final, .conditions = c };
    }

    pub fn deinit(j: *Job) void {
        j.base.gpa.free(j.conditions.chosen);
        j.base.letGo();
    }

    pub fn drop(m: *Made) void {
        m.drop();
    }

    pub fn run(j: *Job, t: *jobs.Task) !Made {
        try t.at("making its copy of the document");
        var doc = try j.base.doc.again(j.base.gpa);
        var out: Made = .{ .tool = j.tool, .final = j.final, .rev = j.base.rev, .doc = try doc.open(), .done = .init(j.base.gpa) };
        errdefer out.drop();
        try t.at("making it in a copy of the document");
        try make(j, &out, t);
        return out;
    }
};

/// Makes it now, on this thread, in the copy `out` has.
fn make(j: *const Job, out: *Made, t: *Task) error{ OutOfMemory, Canceled }!void {
    var scratch: std.heap.ArenaAllocator = .init(j.base.gpa);
    defer scratch.deinit();
    var m: canvas.Maker = .{ .doc = &out.doc.?, .done = &out.done, .a = scratch.allocator(), .options = j.conditions.options, .chosen = j.conditions.chosen, .n = j.n, .final = j.final, .stop = .{ .ctx = t, .asked = Task.hook }, .tool = j.tool, .task = t };
    j.tool.make(&m, j.given) catch |err| switch (err) {
        error.Refused => out.refused = m.why,
        else => |e| return e,
    };
    out.choose = m.choose;
    out.memory = m.memory;
    out.ask = m.ask;
    out.plan = m.plan;
    out.label_style = m.label_style;
    out.note = m.note;
    out.suggest = m.suggest;
}
