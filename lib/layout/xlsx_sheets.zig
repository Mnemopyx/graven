//! Sheets to and from Excel workbooks (.xlsx): the file's cells as
//! worksheets' grids (`addWorksheetGrid`), and a part's or workbook's
//! sheets as a file, each formula in Excel's dialect with its value
//! cached. The file itself: `graven_format_xlsx`. Cells only; no styling
//! yet (Mnemopyx, 2026-12-14).

const std = @import("std");
const xlsx = @import("graven_format_xlsx");
const model = @import("model.zig");
const calc = @import("graven_sheet").calc;
const Allocator = std.mem.Allocator;
const Model = model.Model;

/// A worksheet to make: its name (one formulas can say), width and cells
/// row by row from A1.
pub const Grid = struct { name: []const u8, cols: usize, texts: []const []const u8 };

pub const Imported = struct {
    grids: []const Grid,
    /// Sheets renamed so a formula can name them ("My sheet" → My_sheet).
    renamed: usize = 0,
    hidden: usize = 0,
    /// Array formulas (values kept), charts and macro sheets (skipped).
    array_formulas: usize = 0,
    other_sheets: usize = 0,
};

/// The worksheets in .xlsx `bytes`, their names made unique against
/// `m`'s sheets; everything in `a` (an arena).
pub fn read(a: Allocator, m: *const Model, bytes: []const u8) xlsx.ReadError!Imported {
    const book = try xlsx.read(a, bytes);
    var out: Imported = .{ .grids = &.{}, .array_formulas = book.array_formulas, .other_sheets = book.other_sheets };
    const names = try a.alloc(xlsx.formula.SheetName, book.sheets.len);
    for (book.sheets, names, 0..) |sh, *nm, k| {
        var w: std.ArrayList(u8) = .empty;
        for (sh.name) |c| try w.append(a, if (std.ascii.isAlphanumeric(c) or c == '_' or c >= 0x80) c else '_');
        if (w.items.len == 0 or std.ascii.isDigit(w.items[0])) try w.insert(a, 0, 'S');
        var name = w.items;
        var n: usize = 2;
        while (taken(m, names[0..k], name)) : (n += 1) name = try std.fmt.allocPrint(a, "{s}_{d}", .{ w.items, n });
        if (!std.mem.eql(u8, name, sh.name)) out.renamed += 1;
        if (sh.hidden) out.hidden += 1;
        nm.* = .{ .file = sh.name, .graven = name };
    }
    const grids = try a.alloc(Grid, book.sheets.len);
    for (book.sheets, names, grids) |sh, nm, *g| {
        var rows: usize = 1;
        var cols: usize = 1;
        for (sh.cells) |c| {
            rows = @max(rows, c.row + 1);
            cols = @max(cols, c.col + 1);
        }
        const texts = try a.alloc([]const u8, rows * cols);
        @memset(texts, "");
        for (sh.cells) |c| texts[c.row * cols + c.col] = if (c.formula.len > 0)
            try xlsx.formula.toGraven(a, c.formula, names)
        else switch (c.value) {
            .empty => "",
            .number => |x| try std.fmt.allocPrint(a, "{d}", .{x}),
            .boolean => |b| if (b) "TRUE" else "FALSE",
            .err => |e| e,
            // Text that would read as a formula or a number kept as text.
            .text => |t| if (t.len > 0 and (t[0] == '=' or isNumber(t))) try std.fmt.allocPrint(a, "'{s}", .{t}) else t,
        };
        g.* = .{ .name = nm.graven, .cols = cols, .texts = texts };
    }
    out.grids = grids;
    return out;
}

fn isNumber(t: []const u8) bool {
    _ = std.fmt.parseFloat(f64, std.mem.trim(u8, t, " ")) catch return false;
    return true;
}

fn taken(m: *const Model, made: []const xlsx.formula.SheetName, name: []const u8) bool {
    for (m.sheets.items) |sh| if (std.mem.eql(u8, sh.name, name)) return true;
    for (made) |nm| if (std.mem.eql(u8, nm.graven, name)) return true;
    return false;
}

pub const Written = struct {
    bytes: []u8,
    sheets: usize,
    /// Formulas Excel cannot read (rows or columns by name): their values
    /// alone written.
    values_only: usize = 0,
};

/// `m`'s sheets (all of them, in order; built-in copies too) as an .xlsx
/// file, in `a` (an arena).
pub fn write(a: Allocator, m: *const Model) Allocator.Error!Written {
    const names = try a.alloc([]const u8, m.sheets.items.len);
    for (m.sheets.items, names) |sh, *n| n.* = sh.name;
    const sheets = try a.alloc(xlsx.Sheet, m.sheets.items.len);
    var values_only: usize = 0;
    for (m.sheets.items, sheets, 0..) |*sh, *out, si| {
        var cells: std.ArrayList(xlsx.Cell) = .empty;
        for (0..sh.gridRows()) |r| for (0..sh.gridCols()) |c| {
            const t = sh.gridCell(r, c);
            if (std.mem.trim(u8, t, " ").len == 0) continue;
            var cell: xlsx.Cell = .{ .row = @intCast(r), .col = @intCast(c) };
            if (sh.valueCell(r, c) and calc.isFormula(t)) {
                if (try xlsx.formula.fromGraven(a, t, names)) |f| cell.formula = f else values_only += 1;
                var buf: [256]u8 = undefined;
                cell.value = switch (calc.resultOf(m.sheets.items, m.sheet_calc, si, r, c, &buf)) {
                    .fault => |f| .{ .err = f },
                    .value => |v| switch (v) {
                        .err => |e| .{ .err = e.label() },
                        .bool => |b| .{ .boolean = b },
                        .text => |s| .{ .text = try a.dupe(u8, s) },
                        .num => |x| .{ .number = x },
                        .len, .ang => |x| .{ .number = x },
                    },
                };
            } else cell.value = plain(t);
            try cells.append(a, cell);
        };
        out.* = .{ .name = sh.name, .cells = cells.items };
    }
    return .{ .bytes = try xlsx.write(a, .{ .sheets = sheets }), .sheets = sheets.len, .values_only = values_only };
}

/// A cell's text as a value: a number, TRUE/FALSE, or text (a leading `'`
/// dropped, as a spreadsheet keeps text that would read as a number).
fn plain(t: []const u8) xlsx.Value {
    const s = std.mem.trim(u8, t, " ");
    if (s.len > 0 and s[0] == '\'') return .{ .text = s[1..] };
    if (std.fmt.parseFloat(f64, s)) |x| {
        if (std.math.isFinite(x)) return .{ .number = x };
    } else |_| {}
    if (std.ascii.eqlIgnoreCase(s, "TRUE")) return .{ .boolean = true };
    if (std.ascii.eqlIgnoreCase(s, "FALSE")) return .{ .boolean = false };
    return .{ .text = t };
}

test "xlsx sheets: a worksheet out to a file and back in" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var m = Model.init(std.testing.allocator);
    defer m.deinit();
    _ = try m.addWorksheetGrid("Costs", 3, &.{ "Item", "Each", "Total", "Bolt", "0.25", "=B2*4", "Nut", "0.1", "=SUM(C2,B3)" });
    _ = try m.addWorksheetGrid("Sum up", 1, &.{"=Costs.C3*2"});
    const w = try write(a, &m);
    try std.testing.expectEqual(@as(usize, 0), w.values_only);
    const book = try xlsx.read(a, w.bytes);
    try std.testing.expectEqualStrings("B2*4", book.sheets[0].cells[5].formula);
    try std.testing.expectEqual(@as(f64, 1), book.sheets[0].cells[5].value.number);
    try std.testing.expectApproxEqAbs(@as(f64, 1.1), book.sheets[0].cells[8].value.number, 1e-12);
    try std.testing.expectEqualStrings("Costs!C3*2", book.sheets[1].cells[0].formula);

    var m2 = Model.init(std.testing.allocator);
    defer m2.deinit();
    const in = try read(a, &m2, w.bytes);
    try std.testing.expectEqual(@as(usize, 2), in.grids.len);
    try std.testing.expectEqualStrings("Sum_up", in.grids[1].name);
    try std.testing.expectEqualStrings("=B2*4", in.grids[0].texts[5]);
    for (in.grids) |g| _ = try m2.addWorksheetGrid(g.name, g.cols, g.texts);
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("2.2", m2.sheetFormulaShown(1, 0, 0, &buf) orelse "?");
}
