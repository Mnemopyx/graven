//! Edits to one sheet (Mnemopyx, 2026-12-11: edit logic lives with the
//! model, as Blender's kernel and Zed's model crates keep theirs; see
//! docs/source-layout.md): what a block's edits (`block.zig`) do to the
//! sheet itself. What a sheet drives elsewhere in a document (keys'
//! slots, captions, parameters, a renamed row's object) is the
//! document's propagation, not here: the document applies the edits it
//! must see itself (a row's name, a column made from slots) and passes
//! the rest to `apply`.

const std = @import("std");
const model = @import("model.zig");
const block_ = @import("block.zig");
const style_ = @import("style.zig");

const Allocator = std.mem.Allocator;
const Sheet = model.LegendSheet;
const CellMerge = model.CellMerge;
const SheetRow = model.SheetRow;

pub const Error = Allocator.Error || error{ Sealed, NoSuchItem, BadValue };

/// Whether edit `e` is the sheet's alone (`apply` does it whole), or
/// something in a document must see it too (a row's name renames its
/// object; a new column takes its slots' text).
pub fn sheetOnly(e: block_.Edit) bool {
    return switch (e) {
        .cell => |c| c.col > 0 or c.row == 0,
        .insert_column => false,
        else => true,
    };
}

/// Applies `e` (`sheetOnly`) to `sh`, its text and keys copied into `al`
/// (the sheet's). Returns whether the sheet changed. With `inverse`,
/// appends the edit that undoes it (made in `al`): what a cell held, the
/// style's properties, or for an edit that adds, removes or moves rows,
/// columns or cells the sheet as it was (`LegendSheet.snapshot`).
/// Refused: nothing changed, nothing appended.
pub fn apply(sh: *Sheet, al: Allocator, e: block_.Edit, inverse: ?*std.ArrayList(block_.Edit)) Error!bool {
    if (sh.readOnly()) return error.Sealed;
    const undo: ?block_.Edit = if (inverse != null) try inverseOf(sh, al, e) else null;
    const changed = try applyOne(sh, al, e);
    if (changed) if (inverse) |list| try list.append(al, undo.?);
    return changed;
}

/// The edit undoing `e` on `sh` as it is now.
fn inverseOf(sh: *const Sheet, al: Allocator, e: block_.Edit) Allocator.Error!block_.Edit {
    switch (e) {
        .cell => |c| if (c.row < sh.grid.items.len and c.col <= sh.columnCount() and sh.formats.items.len > 0) return putBack(sh, c.row, c.col),
        .put => |c| if (c.row < sh.cells.table.rows.len() and c.col < sh.cells.table.cols.len()) return putBack(sh, c.row, c.col),
        .style, .style_props => return .{ .style_props = try al.dupe(style_.Prop, sh.style.props.items) },
        else => {},
    }
    return .{ .restore = try sh.snapshot(al) };
}

fn putBack(sh: *const Sheet, row: u32, col: u32) block_.Edit {
    const t = &sh.cells.table;
    const id = t.contentAt(t.cellAt(.{ .row = row, .col = col })) orelse return .{ .put = .{ .row = row, .col = col } };
    return .{ .put = .{ .row = row, .col = col, .id = id, .cell = sh.cells.content.get(id).? } };
}

fn applyOne(sh: *Sheet, al: Allocator, e: block_.Edit) Error!bool {
    switch (e) {
        .put => |p| {
            sh.clearCell(p.row, p.col);
            if (p.cell) |c| try sh.putContent(al, p.row, p.col, p.id, c);
            return true;
        },
        .style_props => |props| {
            sh.style.props = .empty;
            try sh.style.props.appendSlice(al, props);
            return true;
        },
        .restore => |x| {
            try sh.restore(al, x);
            return true;
        },
        .cell => |c| {
            if (std.mem.eql(u8, sh.gridCell(c.row, c.col), c.text)) return false;
            try grow(sh, al, c.row, c.col);
            try sh.setGridCell(al, c.row, c.col, try al.dupe(u8, c.text));
            return true;
        },
        .style => |s| {
            if (!style_.accepts(s.key, s.value)) return error.BadValue;
            try sh.style.set(al, s.target, try al.dupe(u8, s.key), try al.dupe(u8, s.value));
            return true;
        },
        .merge => |g| return merge(sh, al, g.row, g.col, g.rows, g.cols, g.across),
        .unmerge => |g| return unmerge(sh, g.row, g.col, g.rows, g.cols),
        .insert_row => |r| {
            const k = @min(r.at, sh.dataRows().len);
            try sh.insertRow(al, k, .{}, &.{try al.dupe(u8, r.name)});
            return true;
        },
        .remove_row => |r| {
            if (r.row >= sh.dataRows().len) return error.NoSuchItem;
            try sh.removeRow(al, r.row);
            return true;
        },
        .remove_column => |c| {
            if (c.col >= sh.columnCount()) return error.NoSuchItem;
            try sh.removeColumn(al, c.col);
            return true;
        },
        .move => |v| {
            try sh.moveCells(al, v.row, v.col, v.rows, v.cols, v.to_row, v.to_col);
            return true;
        },
        .insert_column => |c| {
            const k = @min(c.at, sh.columnCount());
            try sh.insertColumn(al, k, try al.dupe(u8, c.title), .{ .kind = .general });
            return true;
        },
    }
}

/// The grid grown to hold cell `row`, `col` (A1 = 0, 0): rows added
/// below, empty; columns added at the right, general (a spreadsheet's
/// cells, as Mnemopyx asked 2026-12-11).
pub fn grow(sh: *Sheet, al: Allocator, row: usize, col: usize) Allocator.Error!void {
    try sh.growTo(al, row, col);
}


/// Merges the block from grid `row`, `col` (A1 = 0, 0), `rows` by `cols`
/// into one cell (`across`: each row on its own), the grid grown to hold
/// it; merges it meets join it. A single cell merges nothing.
pub fn merge(sh: *Sheet, al: Allocator, row: usize, col: usize, rows: usize, cols: usize, across: bool) Error!bool {
    const nr: u32 = @intCast(@max(1, rows));
    const nc: u32 = @intCast(@max(1, cols));
    if (nc < 2 and (across or nr < 2)) return false;
    try grow(sh, al, row + nr - 1, col + nc - 1);
    for (0..if (across) nr else 1) |k| {
        var g: CellMerge = .{ .row = @intCast(row + k), .col = @intCast(col), .rows = if (across) 1 else nr, .cols = nc };
        var i: usize = 0;
        while (i < sh.merges.items.len) {
            if (sh.merges.items[i].meets(g)) {
                g = g.join(sh.merges.orderedRemove(i));
                i = 0;
            } else i += 1;
        }
        try sh.merges.append(al, g);
        // Excel's merge: the covered cells' content is deleted (Mnemopyx,
        // 2026-12-12: "Go with the Excel delete behavior of underlying
        // cells"); undo brings it back. References to them read empty.
        for (g.row..g.row + g.rows) |r| for (g.col..g.col + g.cols) |c| {
            if (r == g.row and c == g.col) continue;
            sh.clearCell(r, c);
        };
    }
    return true;
}

/// Splits every merge meeting the block from grid `row`, `col`, `rows` by
/// `cols`: its cells shown again (empty: merging deleted their content).
pub fn unmerge(sh: *Sheet, row: usize, col: usize, rows: usize, cols: usize) bool {
    const b: CellMerge = .{ .row = @intCast(row), .col = @intCast(col), .rows = @intCast(@max(rows, 1)), .cols = @intCast(@max(cols, 1)) };
    var i: usize = 0;
    var any = false;
    while (i < sh.merges.items.len) {
        if (sh.merges.items[i].meets(b)) {
            _ = sh.merges.orderedRemove(i);
            any = true;
        } else i += 1;
    }
    return any;
}

test "sheet edits: random edits undone by their inverses, back through each state" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const al = arena_state.allocator();
    var sh: Sheet = .{ .id = @enumFromInt(1), .name = "Data", .scope = .none, .data = true };
    try sh.growTo(al, 4, 3);
    var prng = std.Random.DefaultPrng.init(42);
    const rnd = prng.random();
    const texts = [_][]const u8{ "", "7", "=A1*2", "=SUM(B2:C4)", "x", "=B3+Z9" };
    const Step = struct { before: model.Snapshot, undo: []const block_.Edit };
    var steps: std.ArrayList(Step) = .empty;
    var kinds: [12]u32 = @splat(0);
    for (0..600) |_| {
        const rows: u32 = @intCast(sh.gridRows());
        const cols: u32 = @intCast(sh.gridCols());
        const e: block_.Edit = switch (rnd.uintLessThan(u8, 10)) {
            0, 1, 2 => .{ .cell = .{ .row = rnd.uintLessThan(u32, rows + 2), .col = rnd.uintLessThan(u32, cols + 2), .text = texts[rnd.uintLessThan(usize, texts.len)] } },
            3 => .{ .style = .{ .target = .cell(rnd.uintLessThan(u32, rows), rnd.uintLessThan(u32, cols)), .key = "weight", .value = if (rnd.boolean()) "bold" else "" } },
            4 => .{ .merge = .{ .row = rnd.uintLessThan(u32, rows), .col = rnd.uintLessThan(u32, cols), .rows = 2, .cols = 2 } },
            5 => .{ .unmerge = .{ .row = 0, .col = 0, .rows = rows, .cols = cols } },
            6 => .{ .insert_row = .{ .at = rnd.uintLessThan(u32, rows), .name = "" } },
            7 => .{ .remove_row = .{ .row = rnd.uintLessThan(u32, rows) } },
            8 => if (rnd.boolean()) .{ .remove_column = .{ .col = rnd.uintLessThan(u32, cols) } } else .{ .insert_column = .{ .at = rnd.uintLessThan(u32, cols), .title = "" } },
            else => .{ .move = .{ .row = rnd.uintLessThan(u32, rows), .col = rnd.uintLessThan(u32, cols), .rows = 2, .cols = 1, .to_row = rnd.uintLessThan(u32, rows), .to_col = rnd.uintLessThan(u32, cols) } },
        };
        const before = try sh.snapshot(al);
        var inv: std.ArrayList(block_.Edit) = .empty;
        const did = apply(&sh, al, e, &inv) catch |err| switch (err) {
            error.NoSuchItem => {
                try std.testing.expectEqual(@as(usize, 0), inv.items.len);
                try std.testing.expect(try sh.matches(al, before));
                continue;
            },
            else => return err,
        };
        if (!did) {
            try std.testing.expectEqual(@as(usize, 0), inv.items.len);
            continue;
        }
        kinds[@intFromEnum(std.meta.activeTag(e))] += 1;
        try std.testing.expectEqual(@as(usize, 1), inv.items.len);
        try steps.append(al, .{ .before = before, .undo = inv.items });
    }
    try std.testing.expect(steps.items.len > 300);
    for (kinds[0..9]) |k| try std.testing.expect(k > 0);
    // Undone, edit by edit: each state seen again exactly (IDs too).
    while (steps.pop()) |st| {
        for (st.undo) |u| _ = try apply(&sh, al, u, null);
        try std.testing.expect(try sh.matches(al, st.before));
    }
}
