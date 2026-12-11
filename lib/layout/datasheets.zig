//! Graven's built-in data sheets and the CSV form every sheet table takes.
//! Built in since 2026-12-11 (the owner: embedded resources belong in
//! extensions; CSS colours stay built in, read-only): the CSS named
//! colours alone. Fastener sizes live in the `fasteners` extension and 3D
//! printing filaments in `filaments`, as `sheets/*.csv` their code imports
//! (`Model.addSheetCsv`). A table's first row is the
//! header: the name column, then each column's name with its unit in
//! brackets ("Clearance medium [mm]", "Threads per inch [#]"); a column
//! without one holds markup (a drill's name). A document takes a read-only
//! copy of the ones it uses (`Model.addBuiltinSheet`), so a file is whole
//! on its own; a built-in's version says which edition it copied.
//!
//! The values are the standards' (cited per sheet), checked against two
//! published tables each; the standards themselves are not reproduced.

const std = @import("std");
const model = @import("model.zig");
const import = @import("import.zig");
const colour = @import("colour.zig");
const Allocator = std.mem.Allocator;

pub const Builtin = struct {
    /// Stable id, held by the copies.
    id: []const u8,
    /// The copy's name in a document.
    name: []const u8,
    /// Raised when the values change.
    version: u32,
    /// Where the values come from.
    standards: []const u8,
    csv: []const u8,
    /// A colour catalogue: names and a colour column, nothing to link a
    /// parameter to.
    colours: bool = false,
};

pub const builtins = [_]Builtin{
    .{
        .id = "css-named-colours",
        .name = "CSS named colours",
        .version = 1,
        .standards = "CSS Color Module Level 4, \u{00a7}6.1 Named Colors (W3C): the 148 names and their sRGB values",
        .csv = @embedFile("sheets/css-named-colours.csv"),
        .colours = true,
    },
};

/// Ids of built-ins since moved into extensions (the owner, 2026-12-11):
/// a document's copy of one is an ordinary, editable sheet now.
pub const moved = [_][]const u8{ "iso-metric-coarse", "unified-inch", "fdm-filaments" };

/// The built-in with id `id`, or null.
pub fn builtin(id: []const u8) ?Builtin {
    for (builtins) |b| if (std.mem.eql(u8, b.id, id)) return b;
    return null;
}

pub const Column = struct {
    name: []const u8,
    measure: model.ColumnMeasure,
};

/// A sheet's table read: its columns (after the name column) and rows
/// (each its name, then a cell per column, padded).
pub const Parsed = struct {
    arena: std.heap.ArenaAllocator,
    /// The name column's header ("Size", "Name").
    name_title: []const u8 = "name",
    columns: []const Column,
    rows: []const []const []const u8,

    pub fn deinit(p: *Parsed, _: Allocator) void {
        p.arena.deinit();
    }
};

/// A column header: its name and the unit in brackets at its end
/// ("Pitch [mm]"), markup without one.
pub fn header(text: []const u8) Column {
    const t = std.mem.trim(u8, text, " ");
    if (std.mem.endsWith(u8, t, "]")) if (std.mem.lastIndexOfScalar(u8, t, '[')) |open| {
        if (model.ColumnMeasure.ofSymbol(std.mem.trim(u8, t[open + 1 .. t.len - 1], " "))) |m|
            return .{ .name = std.mem.trim(u8, t[0..open], " "), .measure = m };
    };
    return .{ .name = t, .measure = .{} };
}

/// Reads a table in the built-ins' form (CSV, a header with units).
pub fn parse(gpa: Allocator, csv: []const u8) !Parsed {
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();
    const t = try import.parseTable(a, csv);
    if (t.rows.len == 0) return error.EmptyTable;
    const head = t.rows[0];
    var cols = try a.alloc(Column, head.len -| 1);
    for (head[1..], 0..) |h, i| cols[i] = header(h);
    var rows: std.ArrayList([]const []const u8) = .empty;
    for (t.rows[1..]) |r| {
        if (r.len == 0 or std.mem.trim(u8, r[0], " ").len == 0) continue;
        const cells = try a.alloc([]const u8, cols.len + 1);
        for (cells, 0..) |*c, i| c.* = if (i < r.len) std.mem.trim(u8, r[i], " ") else "";
        try rows.append(a, cells);
    }
    return .{ .arena = arena, .name_title = std.mem.trim(u8, head[0], " "), .columns = cols, .rows = rows.items };
}

const testing = std.testing;

const testdata = @import("graven_testdata");
const extension_sheets = [_][2][]const u8{
    .{ "iso-metric-coarse", testdata.iso_metric_coarse_csv },
    .{ "unified-inch", testdata.unified_inch_csv },
    .{ "fdm-filaments", testdata.fdm_filaments_csv },
};

test "every built-in and extension sheet reads: named rows, every measurement cell a value" {
    var all: [builtins.len + extension_sheets.len][2][]const u8 = undefined;
    for (builtins, 0..) |b, i| all[i] = .{ b.id, b.csv };
    for (extension_sheets, builtins.len..) |e, i| all[i] = e;
    for (all) |entry| {
        const b = struct { id: []const u8, csv: []const u8 }{ .id = entry[0], .csv = entry[1] };
        var p = try parse(testing.allocator, b.csv);
        defer p.deinit(testing.allocator);
        try testing.expect(p.rows.len >= 10);
        for (p.rows) |r| for (p.columns, 0..) |c, i| {
            if (c.measure.kind == .markup or r[i + 1].len == 0) continue;
            testing.expect(c.measure.accepts(r[i + 1]) and r[i + 1].len > 0) catch |err| {
                std.debug.print("{s} {s} {s}: \"{s}\"\n", .{ b.id, r[0], c.name, r[i + 1] });
                return err;
            };
        };
    }
}

test "clearance holes grow with the fit and clear the screw" {
    for (extension_sheets[0..2]) |e| {
        var p = try parse(testing.allocator, e[1]);
        defer p.deinit(testing.allocator);
        var idx: [4]usize = undefined;
        const names = [_][]const u8{ "Diameter", "Clearance close", "Clearance normal", "Clearance loose" };
        for (names, 0..) |n, k| idx[k] = for (p.columns, 0..) |c, i| {
            if (std.mem.eql(u8, c.name, n)) break i;
        } else return error.NoColumn;
        for (p.rows) |r| {
            var last: f64 = 0;
            for (idx) |i| {
                const v = p.columns[i].measure.value(r[i + 1]).?;
                try testing.expect(v > last);
                last = v;
            }
        }
    }
}

/// The colour named `name` in colour catalogue `p` (its first colour
/// column), names matched loosely (`colour.sameName`); null when no row
/// names it.
pub fn colourNamed(p: Parsed, name: []const u8) ?colour.Value {
    const col = for (p.columns, 0..) |c, i| {
        if (c.measure.kind == .colour) break i;
    } else return null;
    for (p.rows) |r| if (colour.sameName(r[0], name)) return colour.parse(r[col + 1]);
    return null;
}

test "the CSS named colours: all 148, each an sRGB colour, found by loose names" {
    var p = try parse(testing.allocator, builtin("css-named-colours").?.csv);
    defer p.deinit(testing.allocator);
    try testing.expectEqual(@as(usize, 148), p.rows.len);
    for (p.rows) |r| try testing.expect(colour.parse(r[1]).?.additive());
    const sb = colourNamed(p, "Steel Blue").?.srgb;
    try testing.expectEqual(@as(u8, 0x46), sb.r);
    try testing.expectEqual(@as(u8, 0xb4), sb.b);
    try testing.expectEqual(colourNamed(p, "grey").?.srgb, colourNamed(p, "Gray").?.srgb);
    try testing.expectEqual(@as(u8, 0x66), colourNamed(p, "rebecca-purple").?.srgb.r);
    try testing.expect(colourNamed(p, "steel") == null);
}

test "the filament sheet reads: a colour, a finish and numbers for each" {
    var p = try parse(testing.allocator, testdata.fdm_filaments_csv);
    defer p.deinit(testing.allocator);
    try testing.expectEqual(@as(usize, 5), p.columns.len);
    try testing.expect(p.columns[1].measure.kind == .colour);
    try testing.expect(p.columns[3].measure.kind == .number);
    for (p.rows) |r| {
        const g = p.columns[3].measure.value(r[4]).?;
        try testing.expect(g >= 0 and g <= 1);
    }
}
