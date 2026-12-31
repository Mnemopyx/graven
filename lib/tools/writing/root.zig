//! Text written in a document, made with the same kit as every other tool
//! (`../root.zig`, docs/tools.md; Mnemopyx, 2026-12-26: "Being within a
//! live cursor/caret context would seem quite similar to being within a
//! tool that remains selected after each action."). There is one tool,
//! `write`. Its first answer is where the caret goes; each answer after it
//! is one thing done there (`Act`): a character typed, a motion, a
//! selection made bold. What is typed is the document's at once
//! ("'committed' one completed character at a time"), and the tool goes on
//! from the caret as that left it (`Maker.next`).
//!
//! So the caret is the tool's one standing answer, and nobody else's:
//! `Hand` holds it. There is none unless the tool is in use.
//!
//! What acts do is in a file for each kind of text a caret can be in: a
//! track's flow (`flow.zig`), a cell of a table in one (`cell.zig`), an
//! expression, an equation or a run's or a tile's text edited as its
//! source (`expression.zig`). They read the document and give the edits to
//! make to it (`Edit`), each an action of the history; `Hand` makes them,
//! one undo step an act, typing since the caret last moved one together.

const std = @import("std");
const layout = @import("graven_layout");
const kit = @import("../kit.zig");
const Allocator = std.mem.Allocator;
const model = layout.model;
const Parent = model.Parent;

pub const FlowPos = model.FlowPos;
pub const Motion = layout.caret.Motion;
pub const Stop = layout.caret.Stop;

pub const flow = @import("flow.zig");
pub const cell = @import("cell.zig");
pub const expression = @import("expression.zig");
pub const regions = @import("regions.zig");
pub const Hand = @import("hand.zig").Hand;

pub const Session = @import("../session.zig").Session(World);

const of_writing = kit.Kit(World);
pub const Answers = of_writing.Answers;
pub const Tool = of_writing.Tool;

/// Writing, from where the caret is put until it is taken away.
pub const write: Tool = .{
    .name = "write",
    .next = of_writing.asks(&.{
        .{ .kind = .caret, .ask = "Click in text to write there. " },
        .{ .kind = .act, .ask = "Type, or move the caret. " },
    }),
    .make = make,
    .after = .stay,
    .example = &.{ .put(.{}), .act(.{ .type = "a" }) },
};

fn make(m: *Maker, c: Answers) Maker.Error!void {
    m.caret = c[0].do.caret;
    const act = c[1].do.act;
    if (m.caret.expression != null) return expression.make(m, act);
    if (m.caret.cell != null) return cell.make(m, act);
    if (m.caret.flow != null) return flow.make(m, act);
}

/// Where the caret is, and what is selected to it.
pub const Caret = struct {
    /// In a flow: before item `index` of the flow of track `region` of
    /// `parent` (the first of its thread), or `offset` bytes into the run
    /// there. (In a table's cell: just after the table. In an expression
    /// of a flow: where it was in the flow; of a tile: none.)
    flow: ?InFlow = null,
    /// In a table's cell, in that flow.
    cell: ?InCell = null,
    /// In an expression edited as its source.
    expression: ?InExpression = null,
};

pub const InFlow = struct {
    parent: Parent,
    region: usize,
    index: usize,
    offset: u32 = 0,
    /// The selection's other end, while there is one.
    anchor: ?FlowPos = null,
    /// Where up and down keep it, along the line: where the first of them
    /// found it.
    column: ?f64 = null,

    pub fn pos(c: InFlow) FlowPos {
        return .{ .index = c.index, .offset = c.offset };
    }

    pub fn at(c: InFlow, p: FlowPos) InFlow {
        return .{ .parent = c.parent, .region = c.region, .index = p.index, .offset = p.offset };
    }

    pub fn sameFlow(c: InFlow, parent: Parent, region: usize) bool {
        return c.parent.eql(parent) and c.region == region;
    }

    /// What is selected, in flow order.
    pub fn selection(c: InFlow) ?[2]FlowPos {
        const a = c.anchor orelse return null;
        const p = c.pos();
        if (std.meta.eql(a, p)) return null;
        return if (p.index < a.index or (p.index == a.index and p.offset < a.offset)) .{ p, a } else .{ a, p };
    }

    /// What is selected; with nothing selected, the caret's place alone.
    pub fn range(c: InFlow) [2]FlowPos {
        return c.selection() orelse .{ c.pos(), c.pos() };
    }
};

/// The table (item `index` of the caret's flow), its cell, row by row, and
/// the byte in the cell's markup.
pub const InCell = struct {
    index: usize,
    cell: u32,
    offset: u32 = 0,
    /// The selection's other end, in the same cell.
    anchor: ?u32 = null,
    /// Where Up and Down keep it, along the line.
    column: ?f64 = null,

    /// What is selected, in order.
    pub fn selection(c: InCell) ?[2]u32 {
        const a = c.anchor orelse return null;
        return if (a == c.offset) null else .{ @min(a, c.offset), @max(a, c.offset) };
    }
};

/// What is edited as an expression.
pub const Target = union(enum) {
    /// A tile's content in one of its prototype's tracks, as text (a
    /// newline for each hard break).
    tile_track: struct { tile: layout.TileId, track: model.ObjectId },
    /// A run of markup (text, an equation) in a track's flow.
    run: struct { parent: Parent, region: usize, item: usize },

    /// Its source, while it is there.
    pub fn source(t: Target, a: Allocator, m: *const model.Model) ?[]const u8 {
        switch (t) {
            .tile_track => |tt| {
                if (m.tileIndex(tt.tile) == null or m.tileTrackIndex(tt.tile, tt.track) == null) return null;
                return m.tileTrackText(a, tt.tile, tt.track) catch null;
            },
            .run => |r| {
                if (!m.hasParent(r.parent) or r.region >= m.regionsIn(r.parent).len) return null;
                const items = m.flowItems(r.parent, r.region);
                if (r.item >= items.len or items[r.item].what != .run) return null;
                return items[r.item].what.run.content;
            },
        }
    }

    /// Tells it from others.
    pub fn key(t: Target) u64 {
        var h: std.hash.Wyhash = .init(7);
        std.hash.autoHash(&h, t);
        return h.final();
    }

    /// Whether it is all math (an equation), not text with math in it.
    pub fn isMath(t: Target, m: *const model.Model) bool {
        return switch (t) {
            .tile_track => false,
            .run => |r| m.flowItems(r.parent, r.region)[r.item].what.run.equation,
        };
    }
};

pub const InExpression = struct {
    target: Target,
    /// Its source is all math (an equation); else a legend (text, math
    /// between dollars).
    math: bool,
    /// A byte offset in the source.
    offset: u32,
    /// At the end of a field written without braces, and in it
    /// (`regions.Place`).
    inside: bool = false,
    /// Where Up and Down keep it, along the line.
    column: ?f64 = null,
    /// An object chosen (a head reached by Tab, or any object chosen by a
    /// click, Up or Tab among objects): its source start (the caret's
    /// offset), and its end when known (a structure and its base can start
    /// at the same byte: d² and d).
    head: ?u32 = null,
    head_end: ?u32 = null,
    /// The selection's other end, while there is one.
    anchor: ?u32 = null,

    /// What is selected, in order.
    pub fn selection(q: InExpression) ?[2]u32 {
        const an = q.anchor orelse return null;
        if (q.head != null or an == q.offset) return null;
        return .{ @min(an, q.offset), @max(an, q.offset) };
    }

    /// Its source, while it is there and still what it was.
    pub fn source(q: InExpression, a: Allocator, m: *const model.Model) ?[]const u8 {
        const s = q.target.source(a, m) orelse return null;
        return if (q.target.isMath(m) == q.math) s else null;
    }
};

/// Something done at the caret.
pub const Act = union(enum) {
    /// Typed: over what is selected.
    type: []const u8,
    /// Put in from elsewhere, over what is selected; as markup, its
    /// emphasis kept, or as it reads.
    paste: struct { text: []const u8, markup: bool = false },
    /// The caret moved, or (`select`) the selection's end.
    go: struct { by: Motion, select: bool = false },
    select_all,
    /// Nothing selected; the caret stays.
    unselect,
    /// Taken out: what is selected, else as far as a motion goes.
    erase: Erase,
    /// The two characters at the caret changed over.
    transpose,
    /// A line ended there, or a paragraph.
    end: enum { line, paragraph },

    // In a flow.

    /// To a place in it, selecting on the way or not.
    to: struct { pos: FlowPos, select: bool },
    /// A tile or a blank put in.
    sort: Sort,
    restyle: flow.Restyle,
    table: model.FlowTable,
    /// An empty equation put in, over what is selected, the caret in it.
    equation,

    // In a table's cell.

    /// To another cell; past the last, a row is added.
    cell: cell.To,
    /// A row or a column added after the caret's, or its own taken out.
    reshape: struct { add: bool, column: bool },
    /// Out of the table, after it.
    leave_table,

    // In a cell or an expression.

    /// To a byte of its source, selecting on the way or not; `inside` a
    /// field without braces that ends there.
    byte: struct { at: u32, select: bool = false, inside: bool = false },
    /// The object from one byte to another chosen; its end may not be
    /// known.
    object: struct { from: u32, to: ?u32 },
    /// Its source made `text`, the caret where `then` puts it.
    source: struct { text: []const u8, then: union(enum) { byte: u32, object: [2]u32 } },
};

pub const Erase = union(enum) { by: Motion, line, line_end };

/// A tile or a blank, as long as it is to be along the track.
pub const Sort = union(enum) { tile: struct { prototype: model.PrototypeId, size: f64 }, blank: f64 };

/// A change to the document, an action of the history. One in a flow is
/// at the caret, and leaves it after itself.
pub const Edit = union(enum) {
    /// The caret to where this was.
    remove: [2]FlowPos,
    insert: []const u8,
    markup: []const u8,
    end_line,
    end_paragraph,
    sort: Sort,
    table: model.FlowTable,
    /// (The caret goes into it.)
    equation,
    restyle: flow.Restyle,
    set_cell: struct { index: usize, cell: usize, text: []const u8 },
    set_table: struct { index: usize, table: model.FlowTable },
    set_source: struct { target: Target, text: []const u8 },
};

/// The document's text, as a tool reads it.
pub const Text = struct {
    m: *model.Model,
    /// Every place a caret can stop in the flow of a track, in order, from
    /// the last layout. (Worked out when asked for: a long flow's take
    /// time.)
    stops: *const fn (Parent, usize) []const Stop,
    /// Places the stops of a cell's text, each on its line there and how
    /// far along (from the table's edge, so columns agree from cell to
    /// cell). Left as they are, when it does not show.
    lines: *const fn (InFlow, InCell, []Stop) void,
    /// Where each place in an expression (its source and its regions
    /// given) shows, from the last layout. What does not show is left.
    seen: *const fn (Allocator, Target, []const u8, regions.Rows, []const regions.Place, []regions.Seen) void,
};

pub const Options = struct {
    /// What text put in a track with no style of its own is set in.
    style: ?model.StyleId = null,
};

pub const Kind = enum { caret, act };

pub const Answer = struct {
    /// (Text is nowhere on a plane.)
    at: layout.geom.Point = .{ .x = 0, .y = 0 },
    /// Only until the event it is given in is over.
    do: union(enum) { caret: Caret, act: Act },
    click: bool = false,

    pub fn put(c: Caret) Answer {
        return .{ .do = .{ .caret = c } };
    }

    pub fn act(a: Act) Answer {
        return .{ .do = .{ .act = a } };
    }
};

pub const Conditions = struct { options: Options = .{} };

pub const Maker = struct {
    text: Text,
    options: Options,
    /// Holds what is made, as long as it is wanted.
    a: Allocator,
    edits: std.ArrayList(Edit) = .empty,
    /// Where the caret is; after, but for what the edits do to it.
    caret: Caret = .{},
    /// Joins what was typed just before, as one undo step.
    joins: bool = false,
    /// What is typed next is a step of its own.
    moved: bool = false,
    why: []const u8 = "",

    pub const Error = error{ Refused, OutOfMemory };

    pub fn refuse(m: *Maker, why: []const u8) error{Refused} {
        m.why = why;
        return error.Refused;
    }

    pub fn edit(m: *Maker, e: Edit) Error!void {
        try m.edits.append(m.a, e);
    }
};

/// What came of it.
pub const Made = struct {
    tool: *const Tool,
    final: bool,
    rev: u64,
    refused: ?[]const u8 = null,
    arena: std.heap.ArenaAllocator,
    edits: []const Edit = &.{},
    caret: Caret = .{},
    joins: bool = false,
    moved: bool = false,
    /// (`Hand` sets it, once the edits are made.)
    next: ?Answer = null,

    pub fn drop(m: *Made) void {
        m.arena.deinit();
    }
};

const World = struct {
    pub const Subject = Text;
    pub const Kind = @import("root.zig").Kind;
    pub const Answer = @import("root.zig").Answer;
    pub const Id = void;
    pub const Options = @import("root.zig").Options;
    pub const Conditions = @import("root.zig").Conditions;
    pub const Maker = @import("root.zig").Maker;
    pub const Made = @import("root.zig").Made;
    pub const Lane = @import("../here.zig").Here(Job);
    pub const Key = void;

    /// The document itself, read only while a job is posted: what is typed
    /// is never tried in a copy.
    pub const Base = struct {
        gpa: Allocator,
        of: Text,
        rev: u64,

        pub fn make(gpa: Allocator, of: *const Text, rev: u64) !*Base {
            const b = try gpa.create(Base);
            b.* = .{ .gpa = gpa, .of = of.*, .rev = rev };
            return b;
        }

        pub fn letGo(b: *Base) void {
            b.gpa.destroy(b);
        }
    };

    pub const Job = struct {
        base: *const Base,
        tool: *const Tool,
        given: Answers,
        final: bool,
        options: World.Options,

        pub const Result = World.Made;

        pub fn init(base: *const Base, tool: *const Tool, given: Answers, _: usize, final: bool, c: World.Conditions) error{}!Job {
            return .{ .base = base, .tool = tool, .given = given, .final = final, .options = c.options };
        }

        pub fn deinit(_: *Job) void {}

        pub fn drop(m: *World.Made) void {
            m.drop();
        }

        pub fn run(j: *Job) !World.Made {
            var out: World.Made = .{ .tool = j.tool, .final = j.final, .rev = j.base.rev, .arena = .init(j.base.gpa) };
            errdefer out.drop();
            var m: World.Maker = .{ .text = j.base.of, .options = j.options, .a = undefined };
            m.a = out.arena.allocator();
            j.tool.make(&m, j.given) catch |err| switch (err) {
                error.Refused => out.refused = m.why,
                error.OutOfMemory => |e| return e,
            };
            out.edits = m.edits.items;
            out.caret = m.caret;
            out.joins = m.joins;
            out.moved = m.moved;
            return out;
        }
    };

    pub fn key(_: *const World.Conditions) Key {}

    pub fn admits(k: World.Kind, _: *const Text, _: *const World.Conditions, a: World.Answer) bool {
        return switch (k) {
            .caret => a.do == .caret,
            .act => a.do == .act,
        };
    }

    pub const Offers = struct {};
    pub const Taken = struct {};

    pub fn take(_: *Taken, a: World.Answer) World.Answer {
        return a;
    }

    pub const Way = ?void;

    pub fn follow(_: *Way, _: World.Kind, _: []const World.Answer, _: *const World.Options, a: World.Answer) World.Answer {
        return a;
    }
};
