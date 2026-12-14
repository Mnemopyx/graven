//! Sheets out of parts (Mnemopyx, 2026-12-13: sheets live in projects;
//! one move, after bindings): a part's sheets written as a workbook of
//! the project, the part then linked to them there.

const std = @import("std");
const model = @import("graven_layout").model;
const archive = @import("archive.zig");
const Allocator = std.mem.Allocator;

/// Part `m`'s movable sheets (`Model.movableSheet`) made ready to leave
/// (`Model.sheetsReadyToMove`: legend and text sheets as bindings, build
/// sheets as generators) and written as a workbook archive, its sheets by
/// the same IDs; null when it has none. The part still holds them: once
/// the archive is kept as the project's workbook numbered `number`,
/// `Model.sheetsMoved(number)` links the part to them there.
pub fn sheetsToWorkbook(gpa: Allocator, m: *model.Model, meta: archive.Meta) (Allocator.Error || model.Model.Error)!?[]u8 {
    if (!m.hasSheetsToMove()) return null;
    try m.sheetsReadyToMove();
    var wb: model.Model = .init(gpa);
    defer wb.deinit();
    wb.workbook = true;
    wb.units = m.units;
    wb.next_id = m.next_id;
    // The sheets themselves, not copies: written, never changed here.
    for (m.sheets.items) |*sh| if (m.movableSheet(sh)) try wb.sheets.append(wb.arena.allocator(), sh.*);
    return try archive.write(gpa, &wb, meta, "");
}

test "move: a part's sheets become a workbook's, the part reading them there" {
    const gpa = std.testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    // Keys with a legend sheet, and a worksheet a parameter-free
    // expression reads.
    const plate = try m.addPanel("Plate", 60, 30);
    const p = try m.addPrototype(.{ .name = "cap", .tracks = &.{.{ .name = "top" }} });
    const g = try m.addGrid(.{ .panel = plate }, .{ .x = 10, .y = 10 }, .{ .cols = 2, .rows = 1, .pitch_x = 12, .pitch_y = 12 });
    const st = try m.addStamp(.{ .panel = plate }, g, .{ .name = "Caps", .prototype = p, .w = 8, .h = 8 });
    const a = try m.addInstance(.{ .panel = plate }, g, st, 0, 0);
    const b = try m.addInstance(.{ .panel = plate }, g, st, 1, 0);
    try m.renameTile(a, "K1");
    try m.renameTile(b, "K2");
    try m.setTileTrackText(a, m.tileTrackNamed(a, "top").?, "x");
    try m.setTileTrackText(b, m.tileTrackNamed(b, "top").?, "y");
    _ = try m.makeSheet("Legends", m.panels.items[plate].grids.items[g].id);
    try std.testing.expect(m.hasSheetsToMove());
    const bytes = (try sheetsToWorkbook(gpa, &m, .{ .title = "Book" })).?;
    defer gpa.free(bytes);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var r = try archive.read(gpa, arena.allocator(), bytes);
    defer r.model.deinit();
    try std.testing.expect(r.model.workbook);
    try std.testing.expectEqual(@as(usize, 1), r.model.sheets.items.len);
    const books = [_]model.Workbook{.{ .model = &r.model, .number = 4, .name = "book" }};
    m.workbooks = &books;
    try std.testing.expectEqual(@as(usize, 1), try m.sheetsMoved(4));
    try std.testing.expectEqual(@as(usize, 0), m.sheets.items.len);
    try std.testing.expect(!m.hasSheetsToMove());
    // The keys still read their cells, now the workbook's.
    const t = try m.tileTrackText(gpa, b, m.tileTrackNamed(b, "top").?);
    defer gpa.free(t);
    try std.testing.expectEqualStrings("y", t);
    try r.model.applySheetBlock(r.model.sheets.items[0].id, &.{.{ .cell = .{ .row = 2, .col = 1, .text = "why" } }});
    try r.model.syncSheets();
    try m.syncSheets();
    const t2 = try m.tileTrackText(gpa, b, m.tileTrackNamed(b, "top").?);
    defer gpa.free(t2);
    try std.testing.expectEqualStrings("why", t2);
    // Typed on a key: the workbook's cell, edited there.
    try std.testing.expectError(error.InWorkbook, m.setTileTrackText(a, m.tileTrackNamed(a, "top").?, "ex"));
}
