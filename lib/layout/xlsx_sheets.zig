//! Sheets to and from Excel workbooks (.xlsx): the file's cells as
//! worksheets' grids (`addWorksheetGrid`), and a part's or workbook's
//! sheets as a file, each formula in Excel's dialect with its value
//! cached. The file itself: `graven_format_xlsx`. Cells only; no styling
//! yet (Mnemopyx, 2026-12-14).

const std = @import("std");
const xlsx = @import("graven_format_xlsx");
const model = @import("model.zig");
const sheet_ = @import("graven_sheet");
const calc = sheet_.calc;
const Prop = sheet_.style.Prop;
const Target = sheet_.style.Target;
const Allocator = std.mem.Allocator;
const Model = model.Model;

/// A worksheet to make: its name (one formulas can say), width and cells
/// row by row from A1.
pub const Grid = struct {
    name: []const u8,
    cols: usize,
    texts: []const []const u8,
    merges: []const model.CellMerge = &.{},
    /// Its style: fills, ink, weight, alignment, number formats, widths,
    /// heights, frozen panes (`style.zig`'s keys).
    props: []const Prop = &.{},
};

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
        const merges = try a.alloc(model.CellMerge, sh.merges.len);
        for (sh.merges, merges) |mx, *mg| {
            rows = @max(rows, mx.row + mx.rows);
            cols = @max(cols, mx.col + mx.cols);
            mg.* = .{ .row = mx.row, .col = mx.col, .rows = mx.rows, .cols = mx.cols };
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
        g.* = .{ .name = nm.graven, .cols = cols, .texts = texts, .merges = merges, .props = try propsOf(a, book.styles, sh) };
    }
    out.grids = grids;
    return out;
}

/// A worksheet's style as Graven's properties: each cell's style a run of
/// cells along its row sharing it, then widths, heights and the freeze.
fn propsOf(a: Allocator, styles: []const xlsx.Style, sh: xlsx.Sheet) Allocator.Error![]const Prop {
    var props: std.ArrayList(Prop) = .empty;
    const cells = try a.dupe(xlsx.Cell, sh.cells);
    std.mem.sort(xlsx.Cell, cells, {}, struct {
        fn lt(_: void, x: xlsx.Cell, y: xlsx.Cell) bool {
            return if (x.row != y.row) x.row < y.row else x.col < y.col;
        }
    }.lt);
    // A column whose numbers (and formulas) all share one number format
    // takes it as the column's own facet, its cells then holding none
    // (Mnemopyx, 2026-12-14: formats inherited by level).
    var width: u32 = 0;
    for (cells) |c| width = @max(width, c.col + 1);
    const folded = try a.alloc(?[]const u8, width);
    @memset(folded, null);
    {
        const agree = try a.alloc(enum { none, one, mixed }, width);
        @memset(agree, .none);
        const count = try a.alloc(u32, width);
        @memset(count, 0);
        for (cells) |c| {
            if (c.value != .number and c.formula.len == 0) continue;
            const code = if (c.style < styles.len) styles[c.style].format else "General";
            count[c.col] += 1;
            switch (agree[c.col]) {
                .none => {
                    agree[c.col] = .one;
                    folded[c.col] = code;
                },
                .one => if (!std.mem.eql(u8, folded[c.col].?, code)) {
                    agree[c.col] = .mixed;
                },
                .mixed => {},
            }
        }
        for (folded, agree, count, 0..) |*f, g, n, col| {
            if (g != .one or n < 2 or formatOf(f.*.?) == null) {
                f.* = null;
                continue;
            }
            try formatProps(a, &props, .{ .col = @intCast(col), .cols = 1 }, formatOf(f.*.?).?);
        }
    }
    const Fold = struct {
        fn skips(fd: []const ?[]const u8, st: []const xlsx.Style, c: xlsx.Cell) bool {
            const f = fd[c.col] orelse return false;
            return c.style < st.len and std.mem.eql(u8, st[c.style].format, f);
        }
    };
    var i: usize = 0;
    while (i < cells.len) {
        const c = cells[i];
        const skip = Fold.skips(folded, styles, c);
        var j = i + 1;
        while (j < cells.len and cells[j].row == c.row and cells[j].col == cells[j - 1].col + 1 and cells[j].style == c.style and Fold.skips(folded, styles, cells[j]) == skip) j += 1;
        if (c.style != 0 and c.style < styles.len) {
            const t: Target = .{ .row = c.row, .col = c.col, .rows = 1, .cols = @intCast(j - i) };
            var st = styles[c.style];
            if (skip) st.format = "General";
            try styleProps(a, &props, t, st);
        }
        i = j;
    }
    for (sh.widths) |w| try props.append(a, .{ .target = .{ .col = w.index, .cols = 1 }, .key = "width", .value = try std.fmt.allocPrint(a, "{d}", .{@round(w.points * 100) / 100}) });
    for (sh.heights) |h| try props.append(a, .{ .target = .{ .row = h.index, .rows = 1 }, .key = "height", .value = try std.fmt.allocPrint(a, "{d}", .{@round(h.points * 100) / 100}) });
    if (sh.freeze) |fz| try props.append(a, .{ .target = .cell(fz.row, fz.col), .key = "freeze", .value = "yes" });
    return props.items;
}

fn styleProps(a: Allocator, props: *std.ArrayList(Prop), t: Target, st: xlsx.Style) Allocator.Error!void {
    if (st.fill) |c| try props.append(a, .{ .target = t, .key = "fill", .value = try std.fmt.allocPrint(a, "#{x:0>6}", .{c}) });
    if (st.ink) |c| if (c != 0) try props.append(a, .{ .target = t, .key = "ink", .value = try std.fmt.allocPrint(a, "#{x:0>6}", .{c}) });
    if (st.bold) try props.append(a, .{ .target = t, .key = "weight", .value = "bold" });
    if (st.alignment != .general) try props.append(a, .{ .target = t, .key = "align", .value = switch (st.alignment) {
        .left => "left",
        .centre => "centre",
        .right => "right",
        .general => unreachable,
    } });
    if (formatOf(st.format)) |r| try formatProps(a, props, t, r);
}

/// Format `r` as style properties on `t`: `format`, and each setting
/// that is not its declaration's default (`format.<setting>`).
fn formatProps(a: Allocator, props: *std.ArrayList(Prop), t: Target, r: formats.Resolved) Allocator.Error!void {
    if (r.format == .general) return;
    try props.append(a, .{ .target = t, .key = "format", .value = @tagName(r.format) });
    for (formats.def(r.format).settings) |set| {
        var b: [16]u8 = undefined;
        const v = formats.settingText(r, set.key, &b);
        if (std.mem.eql(u8, v, set.default)) continue;
        try props.append(a, .{ .target = t, .key = try std.fmt.allocPrint(a, "format.{s}", .{set.key}), .value = try a.dupe(u8, v) });
    }
}

const formats = sheet_.formats;

/// Excel number format `code` as Graven's, every setting read from it: a
/// date (its pattern), a percentage, a currency (its sign), scientific, a
/// number (decimals, thousands, negatives in parentheses), text (`@`);
/// null for General.
pub fn formatOf(code: []const u8) ?formats.Resolved {
    if (std.ascii.eqlIgnoreCase(code, "General")) return null;
    if (std.mem.eql(u8, code, "@")) return .{ .format = .text };
    // The positive section, quoted text and [..] parts set aside.
    var sec = code;
    var rest: []const u8 = "";
    if (std.mem.indexOfScalar(u8, sec, ';')) |k| {
        rest = sec[k + 1 ..];
        sec = sec[0..k];
    }
    var kept: [128]u8 = undefined;
    var n: usize = 0;
    var symbol: ?[]const u8 = null;
    var after = false;
    var i: usize = 0;
    while (i < sec.len) : (i += 1) {
        const c = sec[i];
        if (c == '"') {
            const e = std.mem.indexOfScalarPos(u8, sec, i + 1, '"') orelse sec.len;
            if (symbolIn(sec[i + 1 .. e])) |sy| {
                symbol = sy;
                after = std.mem.indexOfAny(u8, kept[0..n], "0#") != null;
            }
            i = e;
        } else if (c == '[') {
            const e = std.mem.indexOfScalarPos(u8, sec, i + 1, ']') orelse sec.len;
            if (i + 1 < sec.len and sec[i + 1] == '$') {
                symbol = symbolIn(sec[i + 2 .. e]) orelse "$";
                after = std.mem.indexOfAny(u8, kept[0..n], "0#") != null;
            }
            i = e;
        } else if (c == '\\' or c == '_' or c == '*') {
            // An escaped character is shown as it is: `\$` a currency's.
            if (c == '\\' and i + 1 < sec.len) if (symbolIn(sec[i + 1 ..])) |sy| {
                if (std.mem.startsWith(u8, sec[i + 1 ..], sy)) {
                    symbol = sy;
                    after = std.mem.indexOfAny(u8, kept[0..n], "0#") != null;
                }
            };
            i += 1;
        } else if (n < kept.len) {
            kept[n] = c;
            n += 1;
        }
    }
    const p = kept[0..n];
    if (symbolIn(p)) |sy| {
        symbol = sy;
        const at = std.mem.indexOf(u8, p, sy).?;
        after = std.mem.indexOfAny(u8, p[0..at], "0#") != null;
    }
    var date = false;
    for (p) |c| switch (std.ascii.toLower(c)) {
        'y', 'd', 'h', 's' => date = true,
        'm' => if (std.mem.indexOfAny(u8, p, "0#") == null) {
            date = true;
        },
        else => {},
    };
    if (date and std.mem.indexOfAny(u8, p, "0#?") == null) {
        var r: formats.Resolved = .{ .format = .date };
        if (hasIgnoreCase(p, "mmm")) {
            r.pattern = .long;
        } else if (std.mem.indexOfScalar(u8, p, '/') != null) {
            const dpos = std.mem.indexOfAny(u8, p, "dD") orelse 0;
            const mpos = std.mem.indexOfAny(u8, p, "mM") orelse 0;
            r.pattern = if (dpos < mpos) .eu else .us;
        }
        return r;
    }
    const decimals: u8 = if (std.mem.indexOfScalar(u8, p, '.')) |dot| blk: {
        var d: u8 = 0;
        for (p[dot + 1 ..]) |c| {
            if (c == '0' or c == '#' or c == '?') d += 1 else break;
        }
        break :blk @min(d, 12);
    } else 0;
    var r: formats.Resolved = .{ .decimals = decimals };
    r.thousands = std.mem.indexOfScalar(u8, p, ',') != null;
    if (std.mem.indexOfScalar(u8, rest, '(') != null) r.negatives = .parentheses;
    if (hasIgnoreCase(p, "E+") or hasIgnoreCase(p, "E-")) {
        r.format = .scientific;
    } else if (std.mem.indexOfScalar(u8, p, '%') != null) {
        r.format = .percent;
    } else if (symbol) |sy| {
        r.format = .currency;
        r.symbol = sy;
        r.symbol_after = after;
    } else if (std.mem.indexOfAny(u8, p, "0#") != null) {
        r.format = .number;
    } else return null;
    return r;
}

fn hasIgnoreCase(t: []const u8, needle: []const u8) bool {
    var i: usize = 0;
    while (i + needle.len <= t.len) : (i += 1) if (std.ascii.eqlIgnoreCase(t[i .. i + needle.len], needle)) return true;
    return false;
}

fn symbolIn(t: []const u8) ?[]const u8 {
    for ([_][]const u8{ "$", "€", "£", "¥" }) |sy| if (std.mem.indexOf(u8, t, sy) != null) return sy;
    return null;
}

/// Graven's number format as Excel's code.
pub fn codeOf(a: Allocator, r: formats.Resolved) Allocator.Error![]const u8 {
    const d = @min(r.decimals, 12);
    var tail: [16]u8 = undefined;
    const zeros = if (d == 0) "" else std.fmt.bufPrint(&tail, ".{s}", .{"000000000000"[0..d]}) catch "";
    const body = if (r.thousands) "#,##0" else "0";
    return switch (r.format) {
        .general => "General",
        .text => "@",
        .number => if (r.negatives == .parentheses)
            try std.fmt.allocPrint(a, "{s}{s};({s}{s})", .{ body, zeros, body, zeros })
        else
            try std.fmt.allocPrint(a, "{s}{s}", .{ body, zeros }),
        .currency => blk: {
            const sym = if (r.symbol.len == 0) "" else try std.fmt.allocPrint(a, "\"{s}\"", .{r.symbol});
            const pre = if (r.symbol_after) "" else sym;
            const post = if (r.symbol_after and sym.len > 0) try std.fmt.allocPrint(a, "\\ {s}", .{sym}) else "";
            break :blk if (r.negatives == .parentheses)
                try std.fmt.allocPrint(a, "{s}#,##0{s}{s};({s}#,##0{s}{s})", .{ pre, zeros, post, pre, zeros, post })
            else
                try std.fmt.allocPrint(a, "{s}#,##0{s}{s}", .{ pre, zeros, post });
        },
        .percent => try std.fmt.allocPrint(a, "0{s}%", .{zeros}),
        .scientific => try std.fmt.allocPrint(a, "0{s}E+00", .{zeros}),
        .date => switch (r.pattern) {
            .iso => "yyyy\\-mm\\-dd",
            .us => "m/d/yyyy",
            .eu => "d/m/yyyy",
            .long => "d mmm yyyy",
        },
    };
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
    var styles: std.ArrayList(xlsx.Style) = .empty;
    try styles.append(a, .{});
    for (m.sheets.items, sheets, 0..) |*sh, *out, si| {
        var cells: std.ArrayList(xlsx.Cell) = .empty;
        for (0..sh.gridRows()) |r| for (0..sh.gridCols()) |c| {
            const t = sh.gridCell(r, c);
            const st = try cellStyle(a, sh, r, c);
            const sx: u32 = if (st.eql(.{})) 0 else for (styles.items, 0..) |o, k| {
                if (o.eql(st)) break @intCast(k);
            } else blk: {
                try styles.append(a, st);
                break :blk @intCast(styles.items.len - 1);
            };
            var cell: xlsx.Cell = .{ .row = @intCast(r), .col = @intCast(c), .style = sx };
            if (std.mem.trim(u8, t, " ").len == 0) {
                if (sx != 0) try cells.append(a, cell);
                continue;
            }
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
        const merges = try a.alloc(xlsx.Merge, sh.merges.items.len);
        for (sh.merges.items, merges) |g, *mg| mg.* = .{ .row = g.row, .col = g.col, .rows = g.rows, .cols = g.cols };
        var widths: std.ArrayList(xlsx.Size) = .empty;
        for (0..sh.gridCols()) |c| if (sh.style.width(c)) |w| try widths.append(a, .{ .index = @intCast(c), .points = w });
        var heights: std.ArrayList(xlsx.Size) = .empty;
        for (0..sh.gridRows()) |r| if (sh.style.height(r)) |h| try heights.append(a, .{ .index = @intCast(r), .points = h });
        out.* = .{ .name = sh.name, .cells = cells.items, .merges = merges, .widths = widths.items, .heights = heights.items };
        if (sh.style.freeze()) |fz| out.freeze = .{ .row = @intCast(fz[0]), .col = @intCast(fz[1]) };
    }
    return .{ .bytes = try xlsx.write(a, .{ .sheets = sheets, .styles = styles.items }), .sheets = sheets.len, .values_only = values_only };
}

/// Grid cell `r`, `c`'s style as Excel's.
fn cellStyle(a: Allocator, sh: *const model.LegendSheet, r: usize, c: usize) Allocator.Error!xlsx.Style {
    const s = &sh.style;
    var st: xlsx.Style = .{};
    if (s.colour(r, c, "fill")) |v| st.fill = rgb(v);
    if (s.colour(r, c, "ink")) |v| st.ink = rgb(v);
    st.bold = s.bold(r, c);
    if (s.alignment(r, c)) |al| st.alignment = switch (al) {
        .left => .left,
        .centre => .centre,
        .right => .right,
    };
    st.format = try codeOf(a, s.resolved(r, c));
    return st;
}

fn rgb(v: @import("graven_colour").Value) u24 {
    const c = v.toSrgb();
    return @as(u24, c.r) << 16 | @as(u24, c.g) << 8 | c.b;
}

/// A cell's text as a value: a number (typed as a spreadsheet reads it:
/// `12%`, `$1,234.5`, `2026-12-12`), TRUE/FALSE, or text (a leading `'`
/// dropped, as a spreadsheet keeps text that would read as a number).
fn plain(t: []const u8) xlsx.Value {
    const s = std.mem.trim(u8, t, " ");
    if (s.len > 0 and s[0] == '\'') return .{ .text = s[1..] };
    if (sheet_.numfmt.recognise(s)) |v| return .{ .number = v.value };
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
    _ = try m.addWorksheetGrid("Costs", 3, &.{ "Item", "Each", "Total", "Bolt", "0.25", "=B2*4", "Nut", "0.1", "=SUM(C2,B3)", "Note", "", "" }, &.{.{ .row = 3, .col = 0, .cols = 3 }}, &.{
        .{ .target = .{ .row = 0, .rows = 1 }, .key = "weight", .value = "bold" },
        .{ .target = .{ .row = 0, .rows = 1, .col = 0, .cols = 3 }, .key = "fill", .value = "#ffff00" },
        .{ .target = .{ .col = 1, .cols = 1, .row = 1, .rows = 2 }, .key = "format", .value = "currency" },
        .{ .target = .{ .col = 2, .cols = 1 }, .key = "width", .value = "90" },
        .{ .target = .cell(1, 1), .key = "freeze", .value = "yes" },
    });
    _ = try m.addWorksheetGrid("Sum up", 1, &.{"=Costs.C3*2"}, &.{}, &.{});
    const w = try write(a, &m);
    try std.testing.expectEqual(@as(usize, 0), w.values_only);
    const book = try xlsx.read(a, w.bytes);
    try std.testing.expectEqualStrings("B2*4", book.sheets[0].cells[5].formula);
    try std.testing.expectEqual(@as(f64, 1), book.sheets[0].cells[5].value.number);
    try std.testing.expectApproxEqAbs(@as(f64, 1.1), book.sheets[0].cells[8].value.number, 1e-12);
    try std.testing.expectEqualStrings("Costs!C3*2", book.sheets[1].cells[0].formula);
    try std.testing.expectEqual(xlsx.Merge{ .row = 3, .col = 0, .rows = 1, .cols = 3 }, book.sheets[0].merges[0]);

    var m2 = Model.init(std.testing.allocator);
    defer m2.deinit();
    const in = try read(a, &m2, w.bytes);
    try std.testing.expectEqual(@as(usize, 2), in.grids.len);
    try std.testing.expectEqualStrings("Sum_up", in.grids[1].name);
    try std.testing.expectEqualStrings("=B2*4", in.grids[0].texts[5]);
    for (in.grids) |g| _ = try m2.addWorksheetGrid(g.name, g.cols, g.texts, g.merges, g.props);
    try std.testing.expectEqual(@as(usize, 1), m2.sheets.items[0].merges.items.len);
    const st = &m2.sheets.items[0].style;
    try std.testing.expect(st.bold(0, 2));
    try std.testing.expect(!st.bold(1, 2));
    try std.testing.expectEqual(sheet_.style.Format.currency, st.format(2, 1).?);
    try std.testing.expectEqual(@as(?f32, 90), st.width(2));
    try std.testing.expectEqual(@as(usize, 1), st.freeze().?[0]);
    try std.testing.expectEqual(@as(u24, 0xffff00), rgb(st.colour(0, 1, "fill").?));
    try std.testing.expect(st.colour(0, 3, "fill") == null);
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("2.2", m2.sheetFormulaShown(1, 0, 0, &buf) orelse "?");
}

test "xlsx number formats to Graven's and back" {
    const F = sheet_.style.Format;
    const n = formatOf("#,##0.00").?;
    try std.testing.expectEqual(F.number, n.format);
    try std.testing.expectEqual(@as(u8, 2), n.decimals);
    try std.testing.expect(n.thousands);
    try std.testing.expect(!formatOf("0.000").?.thousands);
    try std.testing.expectEqual(formats.Negatives.parentheses, formatOf("#,##0;(#,##0)").?.negatives);
    try std.testing.expectEqual(@as(u8, 1), formatOf("0.0%").?.decimals);
    try std.testing.expectEqual(F.percent, formatOf("0.0%").?.format);
    try std.testing.expectEqual(F.currency, formatOf("[$$-409]#,##0.00;[RED]-[$$-409]#,##0.00").?.format);
    try std.testing.expectEqualStrings("€", formatOf("#,##0.00\\ \"€\"").?.symbol);
    try std.testing.expect(formatOf("#,##0.00\\ \"€\"").?.symbol_after);
    try std.testing.expect(!formatOf("\"$\"#,##0").?.symbol_after);
    try std.testing.expect(formatOf("#,##0.00 [$€-407]").?.symbol_after);
    try std.testing.expectEqual(@as(u8, 0), formatOf("\"$\"#,##0").?.decimals);
    try std.testing.expectEqual(F.currency, formatOf("\\$#,##0.00").?.format);
    try std.testing.expectEqual(F.scientific, formatOf("0.00E+00").?.format);
    try std.testing.expectEqual(F.text, formatOf("@").?.format);
    try std.testing.expectEqual(formats.DatePattern.us, formatOf("m/d/yyyy").?.pattern);
    try std.testing.expectEqual(formats.DatePattern.eu, formatOf("dd/mm/yyyy").?.pattern);
    try std.testing.expectEqual(formats.DatePattern.long, formatOf("d mmm yyyy").?.pattern);
    try std.testing.expectEqual(formats.DatePattern.iso, formatOf("yyyy\\-mm\\-dd").?.pattern);
    try std.testing.expect(formatOf("General") == null);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    for ([_]F{ .number, .currency, .percent, .scientific, .date, .text }) |f| for ([_]u8{ 0, 3 }) |d| for ([_]bool{ false, true }) |paren| {
        var r: formats.Resolved = .{ .format = f, .decimals = d, .symbol = "£", .pattern = .long };
        if (paren) r.negatives = .parentheses;
        if (f == .percent or f == .scientific or f == .date or f == .text) r.negatives = .minus;
        if (f == .currency) r.thousands = true;
        const back = formatOf(try codeOf(arena.allocator(), r)).?;
        try std.testing.expectEqual(f, back.format);
        if (f == .date or f == .text) continue;
        try std.testing.expectEqual(r.decimals, back.decimals);
        try std.testing.expectEqual(r.negatives, back.negatives);
        if (f == .currency) try std.testing.expectEqualStrings("£", back.symbol);
        if (f == .currency) {
            r.symbol_after = true;
            try std.testing.expect(formatOf(try codeOf(arena.allocator(), r)).?.symbol_after);
        }
    };
}

test "xlsx: a column's numbers sharing a format give the column that format" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const styles = [_]xlsx.Style{ .{}, .{ .format = "0.0%" }, .{ .format = "0.0%", .bold = true } };
    const cells = [_]xlsx.Cell{
        .{ .row = 0, .col = 1, .value = .{ .text = "Share" } },
        .{ .row = 1, .col = 1, .value = .{ .number = 0.5 }, .style = 1 },
        .{ .row = 2, .col = 1, .value = .{ .number = 0.25 }, .style = 2 },
        .{ .row = 1, .col = 2, .value = .{ .number = 1 }, .style = 1 },
        .{ .row = 2, .col = 2, .value = .{ .number = 2 } },
    };
    const props = try propsOf(a, &styles, .{ .name = "S", .cells = &cells });
    var s: sheet_.style.Style = .{};
    try s.props.appendSlice(a, props);
    // Column B's format is the column's own; C's stays on its one cell.
    try std.testing.expectEqual(sheet_.style.Source{ .sheet = .{ .col = 1, .cols = 1 } }, s.source(1, 1, "format").?);
    try std.testing.expectEqual(sheet_.style.Format.percent, s.format(9, 1).?);
    try std.testing.expect(s.bold(2, 1));
    try std.testing.expectEqual(sheet_.style.Format.percent, s.format(1, 2).?);
    try std.testing.expect(s.format(2, 2) == null);
}
