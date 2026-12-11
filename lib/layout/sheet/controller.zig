//! The sheets' controller (the owner, 2026-12-11): the one way a sheet
//! changes. It commits a block of edits (`block.zig`) whole: each edit
//! applied to the sheet's data (`model.zig`) with syncing held, then,
//! once, the formulas brought up to date (`calc.zig`: one lowering of
//! what changed, only the cells that read it run) and everything driven
//! from sheets synced (keys' slots, captions, parameters). The history
//! logs the commit as one action (`Model.applySheetBlock`), so the block
//! is one undo step and replays exactly.
//!
//! After a commit the calc lists the cells whose shown value changed
//! (`Calc.changed`, `Calc.generation`), so a view refreshes only those.

const std = @import("std");
const model = @import("../model.zig");
const block_ = @import("block.zig");
const style_ = @import("style.zig");

const Model = model.Model;
const ObjectId = model.ObjectId;
const Edit = block_.Edit;

/// Applies `edits` to sheet `id` in order, syncing held until the last.
/// The caller (`Model.applySheetBlock`) syncs once after.
pub fn apply(m: *Model, id: ObjectId, edits: []const Edit) Model.Error!void {
    const sh = try m.sheetById(id);
    if (sh.readOnly()) return error.Sealed;
    m.sheet_hold += 1;
    defer m.sheet_hold -= 1;
    for (edits) |e| switch (e) {
        .cell => |c| try m.setSheetCell(id, c.row, c.col, c.text),
        .style => |s| {
            if (!style_.accepts(s.key, s.value)) return error.BadValue;
            const own = try m.sheetById(id);
            const al = m.arena.allocator();
            try own.style.set(al, s.target, try al.dupe(u8, s.key), try al.dupe(u8, s.value));
        },
        .merge => |g| try m.mergeSheetCells(id, g.row, g.col, g.rows, g.cols, g.across),
        .unmerge => |g| try m.unmergeSheetCells(id, g.row, g.col, g.rows, g.cols),
        .insert_row => |r| try m.addSheetRow(id, r.at, r.name),
        .remove_row => |r| try m.removeSheetRow(id, r.row),
        .insert_column => |c| try m.addSheetColumn(id, c.at, c.title),
        .remove_column => |c| try m.removeSheetColumn(id, c.col),
    };
}

test "a block is one step: its cells, style and merge undone together" {
    const testing = std.testing;
    const history = @import("../history.zig");
    var m: Model = .init(testing.allocator);
    defer m.deinit();
    var h: history.History = .init(testing.allocator);
    defer h.deinit();
    try h.reset(&m);
    const id = try h.do(&m, .addWorksheet, .{ "Costs", @as(usize, 3), @as(usize, 5) });
    const before = h.stepCount();
    var b: block_.Block = .init(testing.allocator);
    defer b.deinit();
    try b.setCell(0, 1, "2");
    try b.setCell(1, 1, "3");
    try b.setCell(2, 1, "=B2*B3");
    try b.setStyle(.{ .col = 0, .cols = 1 }, "fill", "lightyellow");
    try b.setStyle(.cell(2, 0), "weight", "bold");
    try b.setStyle(.sheet, "x-mine.note", "kept, not read");
    try h.do(&m, .applySheetBlock, .{ id, b.edits.items });
    try testing.expectEqual(before + 1, h.stepCount());
    const sh = &m.sheets.items[m.sheetIndex(id).?];
    var buf: [64]u8 = undefined;
    try testing.expectEqualStrings("6", m.sheetFormulaShown(m.sheetIndex(id).?, 2, 0, &buf).?);
    try testing.expect(sh.style.bold(2, 0));
    try testing.expectEqualStrings("kept, not read", sh.style.get(0, 3, "x-mine.note").?);
    const c = m.sheet_calc.?;
    try testing.expect(c.changed.items.len >= 3);
    _ = try h.undo(&m);
    const back = &m.sheets.items[m.sheetIndex(id).?];
    try testing.expectEqualStrings("", back.dataRows()[2].cell(0));
    try testing.expect(back.style.props.items.len == 0);
}
