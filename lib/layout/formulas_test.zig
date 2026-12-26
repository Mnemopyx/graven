//! Formulas and the values they are known to have (`formulas_known.tsv`):
//! 700 generated ones, worked out by zliveval on 2026-12-23, the last day
//! Graven had it and after 60,000 such values had come out the same from
//! Castle, to the bit. A line: the formula, its value (kind, number or
//! text), its array's size if it stands alone.

const std = @import("std");
const Model = @import("model.zig").Model;
const values = @import("graven_sheet").values;

/// Cells the formulas read, sheet In's columns B and C from row 2: typed
/// values, then formulas giving lengths, angles, truths and errors.
pub const typed = [_][]const u8{ "0", "1", "-1", "2", "3.5", "-0.25", "-0", "1e200", "-1e200", "1e-200", "7", "100", "", "hello", "3", "0.1", "1e308", "12.75", "-8", "0.5" };
pub const made = [_][]const u8{ "=5 mm", "=2in", "=-3 mm", "=0 mm", "=30°", "=-90°", "=0°", "=TRUE", "=FALSE", "=1/0", "=(-8)^0.5", "=5 mm + 30°", "=\"text\"", "=1=1", "=1e200*1e200", "=0.5in", "=45°", "=2^10", "=-0", "=1 mm / 2 mm", "=\"12\"", "=\" -3.5 \"", "=\"Hello\"", "=\"inf\"", "=\"nan\"", "=\"0x10\"", "=IF(1, \"\", 1)" };

const known = @embedFile("formulas_known.tsv");

test "a formula read before its sheets are synced is worked out by itself" {
    const gpa = std.testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const id = try m.addWorksheet("In", 5, 12);
    const s = m.sheetIndex(id).?;
    const a = m.arena.allocator();
    const cases = [_]struct { []const u8, []const u8 }{
        .{ "4", "4" },
        .{ "=B2 * 2", "8" },
        .{ "=SUM(B2:B3) + $B$2", "16" },
        .{ "=SUM(In.B2:B4) + COUNT(B2:B4)", "31" },
        .{ "=INDIRECT(\"B5\") + OFFSET(B2, 2, 0)", "47" },
        .{ "=B8", "#CYCLE!" },
        .{ "=B7 + 1", "#CYCLE!" },
        .{ "=INDIRECT(\"B9\")", "#CYCLE!" },
        .{ "=1/0", "#DIV/0!" },
        .{ "=B10 + 1", "#DIV/0!" },
        .{ "=nothing", "#NAME?" },
        .{ "=IF(B2 = 4, \"four\", 0)", "four" },
    };
    for (cases, 0..) |c, i| try m.sheets.items[s].setGridCell(a, i + 1, 1, c[0]);
    var buf: [64]u8 = undefined;
    for (cases[1..], 2..) |c, row| try std.testing.expectEqualStrings(c[1], m.sheetFormulaShown(s, row, 1, &buf).?);
    // Synced, the same: but what INDIRECT finds (B6 and B9) the model
    // reads as it is when the formula runs, worked out or not.
    try m.syncSheets();
    for (cases[1..], 2..) |c, row| if (row != 5 and row != 8) try std.testing.expectEqualStrings(c[1], m.sheetFormulaShown(s, row, 1, &buf).?);
}

test "formulas have their known values" {
    const gpa = std.testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const n = std.mem.count(u8, known, "\n");
    const in = m.sheetIndex(try m.addWorksheet("In", 5, 30)).?;
    const out = m.sheetIndex(try m.addWorksheet("F", 3, n)).?;
    const a = m.arena.allocator();
    for (typed, 0..) |t, i| try m.sheets.items[in].setGridCell(a, i + 1, 1, t);
    for (made, 0..) |t, i| try m.sheets.items[in].setGridCell(a, i + 1, 2, t);
    var lines = std.mem.splitScalar(u8, known, '\n');
    for (0..n) |i| {
        const line = lines.next().?;
        try m.sheets.items[out].setGridCell(a, i + 1, 1, line[0..std.mem.indexOfScalar(u8, line, '\t').?]);
    }
    try m.syncSheets();
    lines.reset();
    var wrong: usize = 0;
    for (0..n) |i| {
        const f = m.sheets.items[out].cellAt(i + 1, 1).?.formula().?;
        var it = std.mem.splitScalar(u8, lines.next().?, '\t');
        _ = it.next();
        const want = it.next().?;
        const size = it.next();
        var buf: [32]u8 = undefined;
        const have: ?[]const u8 = if (f.spill) |s| try std.fmt.bufPrint(&buf, "{d}x{d}", .{ s.rows, s.cols }) else null;
        const sized = if (size) |s| have != null and std.mem.eql(u8, s, have.?) else have == null;
        if (sized and is(f.value, want)) continue;
        wrong += 1;
        std.debug.print("{s}\n  known {s} {s}\n  now {any} {s}\n", .{ f.source, want, size orelse "", f.value, have orelse "" });
    }
    try std.testing.expectEqual(0, wrong);
}

fn is(value: ?values.Value, want: []const u8) bool {
    const v = value orelse return std.mem.eql(u8, want, "none");
    const at = std.mem.indexOfScalar(u8, want, ' ') orelse return false;
    if (!std.mem.eql(u8, want[0..at], @tagName(v))) return false;
    const rest = want[at + 1 ..];
    return switch (v) {
        .text => |t| std.mem.eql(u8, t, rest),
        .bool => |b| (rest[0] == '1') == b,
        .err => |e| std.mem.eql(u8, e.label(), rest),
        // Sines and powers may differ in the last place elsewhere.
        .num, .len, .ang => |x| blk: {
            const y = std.fmt.parseFloat(f64, rest) catch break :blk false;
            break :blk x == y or @abs(x - y) <= 1e-12 * @abs(y);
        },
    };
}
