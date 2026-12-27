//! Tools that work on a sheet's grid, made with the same kit as the
//! sketch's and the canvas's (`../root.zig`, docs/tools.md): all that a
//! press on the grid takes hold of, and what is typed in a cell. **A new one is a file here and a line
//! in `all`.** `move.zig` is the example to copy.
//!
//! `make` gives edits to the sheet (`Maker.edits`), what is chosen after,
//! and what is shown until then: a block outlined, a column's width. The
//! sheet itself is not changed before the last answer; its edits are then
//! one action, one undo step.
//!
//! It is run there and then (`../here.zig`), on the event thread, and a
//! sheet is not copied for it: a sheet may be large, and a tool has only a
//! few cells to read. One that reads or writes many does so of the last
//! answer only (`Maker.final`).

const std = @import("std");
const layout = @import("graven_layout");
const kit = @import("../kit.zig");
const Allocator = std.mem.Allocator;

pub const Sheet = layout.sheet.data.LegendSheet;
pub const Block = layout.model.CellMerge;
pub const Edits = layout.sheet.block.Block;
pub const Point = layout.geom.Point;
/// Row, column (A1 = 0, 0).
pub const Cell = [2]usize;

pub const Session = @import("../session.zig").Session(World);
pub const Escape = kit.Escape;

const of_sheet = kit.Kit(World);
pub const Answers = of_sheet.Answers;
pub const Question = of_sheet.Question;
pub const Tool = of_sheet.Tool;
pub const asks = of_sheet.asks;

/// Every tool that works on a sheet's grid.
pub const all = [_]*const Tool{ &select, &point, &fill, &move, &size, &enter };

/// Choosing cells: from the one pressed.
pub const select = @import("select.zig").tool;
/// Pointing at cells while a formula is typed.
pub const point = @import("select.zig").point;
/// The fill handle: the block chosen carried on down or right.
pub const fill = @import("fill.zig").tool;
/// The block chosen moved by its edge.
pub const move = @import("move.zig").tool;
/// A column's width or a row's height, by its edge.
pub const size = @import("size.zig").tool;

/// Text typed in a cell.
pub const enter = @import("enter.zig").tool;
pub const Draft = @import("enter.zig").Draft;

/// What a press is on.
pub const On = union(enum) {
    nothing,
    /// The block chosen: its edge, or its fill handle.
    block,
    /// The edge of a column or a row, and what it measures now, in points.
    edge: struct { axis: Axis, index: usize, pt: f64 },
};

pub const Axis = enum { column, row };

pub const Answer = struct {
    /// Where on the screen, in points, y down.
    at: Point,
    cell: Cell = .{ 0, 0 },
    on: On = .nothing,
    /// The press before it was let go where it was (`Tool.click`).
    click: bool = false,
    /// What is typed in the cell; only until the event it is given in is
    /// over.
    text: []const u8 = "",
    /// Tells it from other text typed in the same place.
    mark: u64 = 0,

    pub fn of(cell: Cell, text: []const u8) Answer {
        return .{ .at = .{ .x = 0, .y = 0 }, .cell = cell, .text = text, .mark = std.hash.Wyhash.hash(0, text) };
    }
};

pub const Kind = enum {
    /// Any cell.
    cell,
    /// Something of a sheet that can be written to.
    grip,
    /// Where what is held is let go.
    goes,
    /// What is typed, in a sheet that can be written to.
    text,
};

/// The cell chosen, and the far corner of the block with it.
pub const Choice = struct { row: usize, col: usize, anchor: ?Cell = null };

pub const Options = struct {
    /// What is chosen, and the block it is (merges it meets taken in).
    chosen: Choice = .{ .row = 0, .col = 0 },
    block: Block = .{ .row = 0, .col = 0 },
};

pub const Conditions = struct { options: Options = .{} };

/// A column's width or a row's height, as it will be.
pub const Size = struct { axis: Axis, index: usize, pt: f64 };

/// What a sheet tool makes with.
pub const Maker = struct {
    sheet: *const Sheet,
    /// Holds what is made, as long as it is wanted.
    a: Allocator,
    options: Options,
    /// This is the result, not a preview.
    final: bool,

    /// The sheet's edits, one step.
    edits: Edits,
    /// What is chosen after; for a tool that only chooses, meanwhile too.
    choose: ?Choice = null,
    /// What is shown of it before it is made.
    outline: ?Block = null,
    size: ?Size = null,
    /// Why it was refused: constant.
    why: []const u8 = "",

    pub const Error = error{ Refused, OutOfMemory };

    pub fn refuse(m: *Maker, why: []const u8) error{Refused} {
        m.why = why;
        return error.Refused;
    }
};

/// What came of it.
pub const Made = struct {
    tool: *const Tool,
    /// Of the last answer, not a preview.
    final: bool,
    rev: u64,
    refused: ?[]const u8 = null,
    arena: std.heap.ArenaAllocator,
    edits: []const layout.sheet.block.Edit = &.{},
    choose: ?Choice = null,
    outline: ?Block = null,
    size: ?Size = null,
    next: ?Answer = null,

    pub fn drop(m: *Made) void {
        m.arena.deinit();
    }
};

const World = struct {
    pub const Subject = Sheet;
    pub const Kind = @import("root.zig").Kind;
    pub const Answer = @import("root.zig").Answer;
    pub const Id = void;
    pub const Options = @import("root.zig").Options;
    pub const Conditions = @import("root.zig").Conditions;
    pub const Maker = @import("root.zig").Maker;
    pub const Made = @import("root.zig").Made;
    pub const Lane = @import("../here.zig").Here(Job);
    pub const Key = @import("root.zig").Options;

    /// The sheet itself, read only while a job is posted. (The session is
    /// dropped when the sheet it is of is another.)
    pub const Base = struct {
        gpa: Allocator,
        of: *const Sheet,
        rev: u64,

        pub fn make(gpa: Allocator, of: *const Sheet, rev: u64) !*Base {
            const b = try gpa.create(Base);
            b.* = .{ .gpa = gpa, .of = of, .rev = rev };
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
            const a = out.arena.allocator();
            var m: World.Maker = .{ .sheet = j.base.of, .a = a, .options = j.options, .final = j.final, .edits = .init(a) };
            j.tool.make(&m, j.given) catch |err| switch (err) {
                error.Refused => out.refused = m.why,
                error.OutOfMemory => |e| return e,
            };
            out.edits = m.edits.edits.items;
            out.choose = m.choose;
            out.outline = m.outline;
            out.size = m.size;
            return out;
        }
    };

    pub fn key(c: *const World.Conditions) Key {
        return c.options;
    }

    pub fn admits(k: World.Kind, s: *const Sheet, _: *const World.Conditions, a: World.Answer) bool {
        return switch (k) {
            .cell, .goes => true,
            .grip => a.on != .nothing and !s.readOnly(),
            .text => !s.readOnly(),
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
