//! A block of edits to one sheet (the owner, 2026-12-11): recorded, not
//! applied. Recording changes nothing; a document commits a block whole
//! (`Model.applySheetBlock`, the sheet's own edits by `edit.zig`): its
//! edits applied in order, then the sheet's
//! formulas brought up to date once, what reads the sheet synced once,
//! and the block logged as one action, one undo step.
//!
//! Cells, merges and style count the whole grid, as a spreadsheet does
//! (the owner, 2026-12-11): A1 is row 0, column 0 (row 1 the titles,
//! column A the rows' names, ordinary cells). A cell past the grid grows
//! it. Rows and columns inserted or removed count from 0 after the
//! titles' row and the names' column (as `Model.addSheetRow` takes them).

const std = @import("std");
const style_ = @import("style.zig");
const model = @import("model.zig");
const Id = @import("graven_core").Id;

const Allocator = std.mem.Allocator;

pub const Edit = union(enum) {
    /// A grid cell's text (past the grid: the grid grown to it).
    cell: struct { row: u32, col: u32, text: []const u8 },
    /// A style property (`style.zig`); an empty value clears the key.
    style: struct { target: style_.Target, key: []const u8, value: []const u8 },
    /// Cells merged; `across`: each row of the block on its own.
    merge: struct { row: u32, col: u32, rows: u32, cols: u32, across: bool = false },
    /// The merges meeting the block split.
    unmerge: struct { row: u32, col: u32, rows: u32, cols: u32 },
    /// A row named `name` added at `at` (past the last: last).
    insert_row: struct { at: u32, name: []const u8 },
    remove_row: struct { row: u32 },
    /// A column titled `title` added at `at` (past the last: last).
    insert_column: struct { at: u32, title: []const u8 },
    remove_column: struct { col: u32 },
    /// The block from `row`, `col`, `rows` by `cols` moved to `to_row`,
    /// `to_col` (cut and paste, an edge dragged): references follow it
    /// (`LegendSheet.moveCells`).
    move: struct { row: u32, col: u32, rows: u32, cols: u32, to_row: u32, to_col: u32 },
    /// What a grid cell holds put back whole, its content's ID with it
    /// (null: nothing); an edit's inverse (`edit.apply`).
    put: struct { row: u32, col: u32, id: Id = .none, cell: ?model.Cell = null },
    /// The style's properties put back as they were; an inverse.
    style_props: []const style_.Prop,
    /// The sheet put back as it was (`LegendSheet.snapshot`): the inverse
    /// of an edit that adds, removes or moves rows, columns or cells.
    restore: model.Snapshot,
};

/// A block being recorded: edits held in `a` (the caller's; a frame's
/// arena will do) until it is committed.
pub const Block = struct {
    a: Allocator,
    edits: std.ArrayList(Edit) = .empty,

    pub fn init(a: Allocator) Block {
        return .{ .a = a };
    }

    pub fn deinit(b: *Block) void {
        b.edits.deinit(b.a);
    }

    pub fn empty(b: *const Block) bool {
        return b.edits.items.len == 0;
    }

    pub fn add(b: *Block, e: Edit) Allocator.Error!void {
        try b.edits.append(b.a, e);
    }

    pub fn setCell(b: *Block, row: usize, col: usize, text: []const u8) Allocator.Error!void {
        try b.add(.{ .cell = .{ .row = @intCast(row), .col = @intCast(col), .text = text } });
    }

    pub fn setStyle(b: *Block, target: style_.Target, key: []const u8, value: []const u8) Allocator.Error!void {
        try b.add(.{ .style = .{ .target = target, .key = key, .value = value } });
    }

    pub fn move(b: *Block, row: usize, col: usize, rows: usize, cols: usize, to_row: usize, to_col: usize) Allocator.Error!void {
        try b.add(.{ .move = .{ .row = @intCast(row), .col = @intCast(col), .rows = @intCast(rows), .cols = @intCast(cols), .to_row = @intCast(to_row), .to_col = @intCast(to_col) } });
    }

    /// Every cell of the block from grid `row`, `col`, `rows` by `cols`,
    /// emptied.
    pub fn clear(b: *Block, row: usize, col: usize, rows: usize, cols: usize) Allocator.Error!void {
        for (row..row + rows) |r| for (col..col + cols) |c| try b.setCell(r, c, "");
    }
};
