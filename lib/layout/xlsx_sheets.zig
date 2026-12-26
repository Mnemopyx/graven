//! Sheets to and from Excel workbooks (.xlsx): the file's cells as
//! worksheets' grids (`addWorksheetGrid`), and a part's or workbook's
//! sheets as a file, each formula in Excel's dialect with its value
//! cached. The file itself: `graven_format_xlsx`. Cells only; no styling
//! yet (Mnemopyx, 2026-12-14).

const std = @import("std");
const values = @import("graven_sheet").values;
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
    /// What the file holds that Graven does not handle, as structured
    /// facets (`core.facet.node`; cells by position until the sheet's
    /// rows and columns have IDs).
    facets: []const FacetNode = &.{},
};

const FacetNode = sheet_.model.FacetNode;
const node_ = @import("graven_core").facet.node;

pub const Imported = struct {
    grids: []const Grid,
    /// Sheets renamed so a formula can name them ("My sheet" → My_sheet).
    renamed: usize = 0,
    hidden: usize = 0,
    /// Array formulas (values kept), charts and macro sheets (skipped).
    array_formulas: usize = 0,
    other_sheets: usize = 0,
    /// The file's defined names (read in its formulas).
    names: usize = 0,
};

/// Sheet name `name` as an identifier a formula can name it by
/// ("Price list" → Price_list).
fn identifier(a: Allocator, name: []const u8) Allocator.Error![]const u8 {
    var w: std.ArrayList(u8) = .empty;
    for (name) |c| try w.append(a, if (std.ascii.isAlphanumeric(c) or c == '_' or c >= 0x80) c else '_');
    if (w.items.len == 0 or std.ascii.isDigit(w.items[0])) try w.insert(a, 0, 'S');
    return w.items;
}

/// The worksheets in .xlsx `bytes`, their names made unique against
/// `there`, the sheets there are; everything in `a` (an arena).
pub fn read(a: Allocator, there: []const []const u8, bytes: []const u8) xlsx.ReadError!Imported {
    const book = try xlsx.read(a, bytes);
    var out: Imported = .{ .grids = &.{}, .array_formulas = book.array_formulas, .other_sheets = book.other_sheets };
    const names = try a.alloc(xlsx.formula.SheetName, book.sheets.len);
    for (book.sheets, names, 0..) |sh, *nm, k| {
        const base = try identifier(a, sh.name);
        var name = base;
        var n: usize = 2;
        while (taken(there, names[0..k], name)) : (n += 1) name = try std.fmt.allocPrint(a, "{s}_{d}", .{ base, n });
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
            "" // after every sheet's values: names read them
        else switch (c.value) {
            .empty => "",
            .number => |x| try std.fmt.allocPrint(a, "{d}", .{x}),
            .boolean => |b| if (b) "TRUE" else "FALSE",
            .err => |e| e,
            // Text that would read as a formula or a number kept as text.
            .text => |t| if (t.len > 0 and (t[0] == '=' or isNumber(t))) try std.fmt.allocPrint(a, "'{s}", .{t}) else t,
        };
        g.* = .{ .name = nm.graven, .cols = cols, .texts = texts, .merges = merges, .props = try propsOf(a, book.styles, sh), .facets = try facetsOf(a, sh.kept) };
    }
    // Formulas, the file's defined names read: a named row meeting a
    // named column as `Sheet.Row.Column`, other names as what they stand
    // for (Mnemopyx, 2026-12-14).
    var reader: NameReader = .{ .a = a, .book = &book, .names = names, .grids = grids };
    for (book.sheets, grids) |sh, *g| {
        reader.sheet = sh.name;
        const texts: [][]const u8 = @constCast(g.texts);
        for (sh.cells) |c| if (c.formula.len > 0) {
            texts[c.row * g.cols + c.col] = try xlsx.formula.toGravenNamed(a, c.formula, names, .{ .ctx = &reader, .alone = NameReader.alone, .meet = NameReader.meet });
        };
    }
    out.names = book.names.len;
    try keepNames(a, &book, grids);
    // The theme, with the first sheet (a workbook's: written once).
    if (book.theme.len > 0 and grids.len > 0) grids[0].facets = try std.mem.concat(a, FacetNode, &.{ grids[0].facets, &.{.{ .name = "xlsx.theme", .attrs = try a.dupe(node_.Attr, &.{.{ .name = "data", .value = .{ .text = book.theme } }}) }} });
    out.grids = grids;
    return out;
}

/// A worksheet's kept elements as facet nodes (`xlsx.` before each
/// top-level name): `sqref` and `ref` as places, one attribute each.
fn facetsOf(a: Allocator, nodes: []const xlsx.kept.Node) Allocator.Error![]const FacetNode {
    const out = try a.alloc(FacetNode, nodes.len);
    for (nodes, out) |n, *f| {
        var attrs: std.ArrayList(node_.Attr) = .empty;
        for (n.attrs) |at| {
            if (std.mem.eql(u8, at.name, "sqref") or std.mem.eql(u8, at.name, "ref")) {
                var it = std.mem.tokenizeScalar(u8, at.value, ' ');
                var all = true;
                var places: std.ArrayList(node_.Attr) = .empty;
                while (it.next()) |tok| {
                    const p = placeOfText(tok) orelse {
                        all = false;
                        break;
                    };
                    try places.append(a, .{ .name = at.name, .value = .{ .place = p } });
                }
                if (all and places.items.len > 0) {
                    try attrs.appendSlice(a, places.items);
                    continue;
                }
            }
            try attrs.append(a, .{ .name = at.name, .value = .{ .text = at.value } });
        }
        f.* = .{ .depth = n.depth, .name = if (n.depth == 0) try std.fmt.allocPrint(a, "xlsx.{s}", .{n.name}) else n.name, .attrs = attrs.items, .text = n.text };
    }
    return out;
}

/// `A1`, `B2:C9`, `$A$1:$C$4`, whole columns `A:C`, whole rows `2:5`.
fn placeOfText(t: []const u8) ?node_.Place {
    const c = std.mem.indexOfScalar(u8, t, ':');
    const x = if (c) |k| t[0..k] else t;
    const y = if (c) |k| t[k + 1 ..] else t;
    if (xlsx.formula.parseRef(x)) |p| {
        const q = xlsx.formula.parseRef(y) orelse return null;
        return .{ .row = @min(p.row, q.row), .col = @min(p.col, q.col), .rows = @max(p.row, q.row) - @min(p.row, q.row) + 1, .cols = @max(p.col, q.col) - @min(p.col, q.col) + 1 };
    }
    if (c == null) return null;
    if (colOf(x)) |p| {
        const q = colOf(y) orelse return null;
        return .{ .col = @min(p, q), .cols = @max(p, q) - @min(p, q) + 1 };
    }
    const p = rowOf(x) orelse return null;
    const q = rowOf(y) orelse return null;
    return .{ .row = @min(p, q), .rows = @max(p, q) - @min(p, q) + 1 };
}

fn colOf(t: []const u8) ?u32 {
    const s = std.mem.trimStart(u8, t, "$");
    if (s.len == 0 or s.len > 3) return null;
    var n: u32 = 0;
    for (s) |ch| {
        if (!std.ascii.isAlphabetic(ch)) return null;
        n = n * 26 + (std.ascii.toUpper(ch) - 'A' + 1);
    }
    return n - 1;
}

fn rowOf(t: []const u8) ?u32 {
    const n = std.fmt.parseInt(u32, std.mem.trimStart(u8, t, "$"), 10) catch return null;
    return if (n == 0) null else n - 1;
}

/// Place `p` as the file writes it (`$` before each part when `abs`).
fn placeText(a: Allocator, out: *std.ArrayList(u8), p: node_.Place, abs: bool) Allocator.Error!void {
    const d: []const u8 = if (abs) "$" else "";
    if (p.rows == 0 and p.cols == 0) return;
    if (p.rows == 0) {
        var l: std.ArrayList(u8) = .empty;
        try xlsx.formula.printRef(a, &l, .{ .row = 0, .col = p.col });
        const c0 = std.mem.trimEnd(u8, l.items, "0123456789");
        l = .empty;
        try xlsx.formula.printRef(a, &l, .{ .row = 0, .col = p.col + p.cols - 1 });
        return out.print(a, "{s}{s}:{s}{s}", .{ d, c0, d, std.mem.trimEnd(u8, l.items, "0123456789") });
    }
    if (p.cols == 0) return out.print(a, "{s}{d}:{s}{d}", .{ d, p.row + 1, d, p.row + p.rows });
    try xlsx.formula.printRef(a, out, .{ .row = p.row, .col = p.col, .abs_row = abs, .abs_col = abs });
    if (p.rows == 1 and p.cols == 1) return;
    try out.append(a, ':');
    try xlsx.formula.printRef(a, out, .{ .row = p.row + p.rows - 1, .col = p.col + p.cols - 1, .abs_row = abs, .abs_col = abs });
}

/// The file's defined names, every one, as `xlsx.definedName` facets:
/// on the sheet their cells are on (`ref`, one per area), else on the
/// sheet they are local to (or the first) with their `formula`. Export
/// writes them back unless a name it makes itself is the same.
fn keepNames(a: Allocator, book: *const xlsx.Book, grids: []Grid) Allocator.Error!void {
    if (grids.len == 0) return;
    const extra = try a.alloc(std.ArrayList(FacetNode), grids.len);
    for (extra) |*e| e.* = .empty;
    for (book.names) |dn| {
        var attrs: std.ArrayList(node_.Attr) = .empty;
        try attrs.append(a, .{ .name = "name", .value = .{ .text = dn.name } });
        if (dn.sheet != null) try attrs.append(a, .{ .name = "local", .value = .{ .flag = true } });
        if (dn.hidden) try attrs.append(a, .{ .name = "hidden", .value = .{ .flag = true } });
        const local: usize = if (dn.sheet) |ls| sheetIndex(book, ls) orelse 0 else 0;
        var on: ?usize = null;
        var refs: std.ArrayList(node_.Attr) = .empty;
        var it = std.mem.splitScalar(u8, dn.text, ',');
        const ok = while (it.next()) |piece| {
            const t = std.mem.trim(u8, piece, " ");
            const bang = std.mem.lastIndexOfScalar(u8, t, '!') orelse break false;
            var sn = t[0..bang];
            if (sn.len >= 2 and sn[0] == '\'' and sn[sn.len - 1] == '\'') sn = try std.mem.replaceOwned(u8, a, sn[1 .. sn.len - 1], "''", "'");
            const k = sheetIndex(book, sn) orelse break false;
            if (on != null and on.? != k) break false;
            on = k;
            const p = placeOfText(t[bang + 1 ..]) orelse break false;
            try refs.append(a, .{ .name = "ref", .value = .{ .place = p } });
        } else refs.items.len > 0;
        if (ok) try attrs.appendSlice(a, refs.items) else try attrs.append(a, .{ .name = "formula", .value = .{ .text = dn.text } });
        const at = if (ok) on.? else local;
        if (ok and dn.sheet != null and on.? != local) {
            // Local to another sheet than its cells': kept as written.
            attrs.items.len -= refs.items.len;
            try attrs.append(a, .{ .name = "formula", .value = .{ .text = dn.text } });
            try extra[local].append(a, .{ .name = "xlsx.definedName", .attrs = attrs.items });
            continue;
        }
        try extra[at].append(a, .{ .name = "xlsx.definedName", .attrs = attrs.items });
    }
    for (grids, extra) |*g, e| if (e.items.len > 0) {
        g.facets = try std.mem.concat(a, FacetNode, &.{ g.facets, e.items });
    };
}

fn sheetIndex(book: *const xlsx.Book, name: []const u8) ?usize {
    for (book.sheets, 0..) |sh, k| if (std.mem.eql(u8, sh.name, name)) return k;
    return null;
}

/// Sheet `sh`'s facets kept from a file, as the file's elements (cells
/// where they are now; an element whose cells are all gone left out),
/// and its defined names onto `names` (`files`: the sheets' names in the
/// file, `si` its index).
fn keptOut(a: Allocator, sh: *const model.LegendSheet, si: usize, files: []const xlsx.formula.SheetName, names: *std.ArrayList(xlsx.DefinedName)) Allocator.Error![]const xlsx.kept.Node {
    var out: std.ArrayList(xlsx.kept.Node) = .empty;
    const nodes = sh.facets.items;
    var i: usize = 0;
    while (i < nodes.len) {
        const j = node_.end(nodes, i);
        defer i = j;
        if (nodes[i].depth != 0 or !std.mem.startsWith(u8, nodes[i].name, "xlsx.")) continue;
        if (std.mem.eql(u8, nodes[i].name, "xlsx.theme")) continue;
        if (std.mem.eql(u8, nodes[i].name, "xlsx.definedName")) {
            try nameOut(a, sh, nodes[i], si, files, names);
            continue;
        }
        const from = out.items.len;
        const keep = for (nodes[i..j]) |n| {
            var attrs: std.ArrayList(xlsx.kept.Attr) = .empty;
            var k: usize = 0;
            var had_cells = false;
            while (k < n.attrs.len) : (k += 1) {
                const at = n.attrs[k];
                switch (at.value) {
                    .area, .place => {
                        had_cells = true;
                        // Every cells attribute of this name joined by spaces.
                        var done = false;
                        for (n.attrs[0..k]) |o| if (std.mem.eql(u8, o.name, at.name) and (o.value == .area or o.value == .place)) {
                            done = true;
                        };
                        if (done) continue;
                        var text: std.ArrayList(u8) = .empty;
                        for (n.attrs[k..]) |o| if (std.mem.eql(u8, o.name, at.name)) {
                            const p = switch (o.value) {
                                .area => |ar| sh.placeOf(ar) orelse continue,
                                .place => |pl| pl,
                                else => continue,
                            };
                            if (text.items.len > 0) try text.append(a, ' ');
                            try placeText(a, &text, p, false);
                        };
                        if (text.items.len > 0) try attrs.append(a, .{ .name = at.name, .value = text.items });
                    },
                    .text => |t| try attrs.append(a, .{ .name = at.name, .value = t }),
                    .number => |x| try attrs.append(a, .{ .name = at.name, .value = try std.fmt.allocPrint(a, "{d}", .{x}) }),
                    .flag => |b| try attrs.append(a, .{ .name = at.name, .value = if (b) "1" else "0" }),
                }
            }
            const lost = had_cells and for (attrs.items) |x| {
                if (std.mem.eql(u8, x.name, "sqref") or std.mem.eql(u8, x.name, "ref")) break false;
            } else true;
            // Its cells all gone: the element goes (the whole one if it
            // is the top).
            if (lost and n.depth == 0) break false;
            if (lost) continue;
            try out.append(a, .{ .depth = n.depth, .name = if (n.depth == 0) n.name["xlsx.".len..] else n.name, .attrs = attrs.items, .text = n.text });
        } else true;
        if (!keep) out.items.len = from;
    }
    return out.items;
}

fn nameOut(a: Allocator, sh: *const model.LegendSheet, n: FacetNode, si: usize, files: []const xlsx.formula.SheetName, names: *std.ArrayList(xlsx.DefinedName)) Allocator.Error!void {
    const nm = (n.get("name") orelse return).text;
    for (names.items) |d| if (std.ascii.eqlIgnoreCase(d.name, nm)) return;
    var dn: xlsx.DefinedName = .{ .name = nm, .text = "" };
    if (n.get("local")) |l| if (l.flag) {
        dn.sheet = files[si].file;
    };
    if (n.get("hidden")) |h| dn.hidden = h.flag;
    if (n.get("formula")) |f| {
        dn.text = f.text;
    } else {
        var text: std.ArrayList(u8) = .empty;
        for (n.attrs) |at| if (std.mem.eql(u8, at.name, "ref")) {
            const p = switch (at.value) {
                .area => |ar| sh.placeOf(ar) orelse continue,
                .place => |pl| pl,
                else => continue,
            };
            if (text.items.len > 0) try text.append(a, ',');
            try xlsx.formula.sheetName(a, &text, files[si].file);
            try text.append(a, '!');
            try placeText(a, &text, p, true);
        };
        if (text.items.len == 0) return;
        dn.text = text.items;
    }
    try names.append(a, dn);
}

/// A file's defined names as Graven's formulas name what they stand for.
const NameReader = struct {
    a: Allocator,
    book: *const xlsx.Book,
    names: []const xlsx.formula.SheetName,
    grids: []const Grid,
    /// The sheet (file's name) whose formula is read: its local names
    /// first.
    sheet: []const u8 = "",

    const Found = struct { area: xlsx.formula.Area, grid: usize };

    fn find(r: *const NameReader, name: []const u8) ?Found {
        var best: ?xlsx.DefinedName = null;
        for (r.book.names) |d| {
            if (!std.ascii.eqlIgnoreCase(d.name, name)) continue;
            if (d.sheet) |ls| {
                if (std.mem.eql(u8, ls, r.sheet)) best = d;
            } else if (best == null) best = d;
        }
        const d = best orelse return null;
        const area = (xlsx.formula.parseArea(r.a, d.text) catch return null) orelse return null;
        for (r.names, 0..) |nm, k| if (std.ascii.eqlIgnoreCase(nm.file, area.sheet)) return .{ .area = area, .grid = k };
        return null;
    }

    fn alone(ctx: *const anyopaque, name: []const u8) ?[]const u8 {
        const r: *const NameReader = @ptrCast(@alignCast(ctx));
        const f = r.find(name) orelse return null;
        return r.address(f.grid, f.area.row, f.area.col, if (f.area.rows * f.area.cols > 1) f.area else null) catch null;
    }

    fn meet(ctx: *const anyopaque, x: []const u8, y: []const u8) ?[]const u8 {
        const r: *const NameReader = @ptrCast(@alignCast(ctx));
        const p = r.find(x) orelse return null;
        const q = r.find(y) orelse return null;
        if (p.grid != q.grid) return null;
        const row0 = @max(p.area.row, q.area.row);
        const col0 = @max(p.area.col, q.area.col);
        const row1 = @min(p.area.row + p.area.rows, q.area.row + q.area.rows);
        const col1 = @min(p.area.col + p.area.cols, q.area.col + q.area.cols);
        if (row1 != row0 + 1 or col1 != col0 + 1) return null;
        // `Sheet.Row.Column` where the row's name and the column's title
        // name it alone; else the cell's address.
        const g = r.grids[p.grid];
        if (row0 >= 1 and col0 >= 1) {
            const rn = partOf(r.a, cellText(g, row0, 0)) catch null;
            const cn = partOf(r.a, cellText(g, 0, col0)) catch null;
            if (rn != null and cn != null) {
                var once_r = true;
                var once_c = true;
                const rows = g.texts.len / g.cols;
                for (1..rows) |k| if (k != row0) if (partOf(r.a, cellText(g, k, 0)) catch null) |o| {
                    if (std.mem.eql(u8, o, rn.?)) once_r = false;
                };
                for (1..g.cols) |k| if (k != col0) if (partOf(r.a, cellText(g, 0, k)) catch null) |o| {
                    if (std.mem.eql(u8, o, cn.?)) once_c = false;
                };
                if (once_r and once_c) return std.fmt.allocPrint(r.a, "{s}.{s}.{s}", .{ g.name, rn.?, cn.? }) catch null;
            }
        }
        return r.address(p.grid, row0, col0, null) catch null;
    }

    fn address(r: *const NameReader, grid: usize, row: u32, col: u32, area: ?xlsx.formula.Area) Allocator.Error![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        try out.appendSlice(r.a, r.grids[grid].name);
        try out.append(r.a, '.');
        try xlsx.formula.printRef(r.a, &out, .{ .row = row, .col = col });
        if (area) |ar| {
            try out.append(r.a, ':');
            try xlsx.formula.printRef(r.a, &out, .{ .row = ar.row + ar.rows - 1, .col = ar.col + ar.cols - 1 });
        }
        return out.items;
    }
};

fn cellText(g: Grid, row: usize, col: usize) []const u8 {
    const k = row * g.cols + col;
    return if (col < g.cols and k < g.texts.len) g.texts[k] else "";
}

/// A row's name or a column's title as a formula names it (Graven's
/// `namePartIs`: other characters as `_`; a title's unit left off); null
/// when empty or starting with a digit.
fn partOf(a: Allocator, text: []const u8) Allocator.Error!?[]const u8 {
    const t = std.mem.trim(u8, sheet_.model.LegendSheet.stripUnit(std.mem.trim(u8, text, " ")), " ");
    if (t.len == 0 or std.ascii.isDigit(t[0])) return null;
    const out = try a.alloc(u8, t.len);
    for (t, out) |c, *o| o.* = if (std.ascii.isAlphanumeric(c) or c == '_') c else '_';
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
            try keepCode(a, &props, .{ .col = @intCast(col), .cols = 1 }, f.*.?);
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
    // What Graven's sheets do not show, kept for export (Mnemopyx,
    // 2026-12-14): the name it came in with, its state, its tab's colour,
    // rows and columns hidden.
    if (!std.mem.eql(u8, try identifier(a, sh.name), sh.name)) try props.append(a, .{ .target = .sheet, .key = "xlsx.sheet-name", .value = sh.name });
    if (sh.state.len > 0) try props.append(a, .{ .target = .sheet, .key = "xlsx.state", .value = sh.state });
    if (sh.tab) |tc| try props.append(a, .{ .target = .sheet, .key = "xlsx.tab", .value = tc });
    for (sh.hidden_rows) |r| try props.append(a, .{ .target = .{ .row = r, .rows = 1 }, .key = "xlsx.hidden-row", .value = "yes" });
    for (sh.hidden_cols) |c| try props.append(a, .{ .target = .{ .col = c, .cols = 1 }, .key = "xlsx.hidden-column", .value = "yes" });
    return props.items;
}

fn styleProps(a: Allocator, props: *std.ArrayList(Prop), t: Target, st: xlsx.Style) Allocator.Error!void {
    // Its sides as the lines between cells (`outline.h` / `outline.v`).
    const b = st.border;
    if (b.top != .none) try props.append(a, .{ .target = .{ .row = t.row, .rows = 1, .col = t.col, .cols = t.cols }, .key = "outline.h", .value = @tagName(b.top) });
    if (b.bottom != .none) try props.append(a, .{ .target = .{ .row = t.row + 1, .rows = 1, .col = t.col, .cols = t.cols }, .key = "outline.h", .value = @tagName(b.bottom) });
    if (b.left != .none) try props.append(a, .{ .target = .{ .row = t.row, .rows = 1, .col = t.col, .cols = t.cols }, .key = "outline.v", .value = @tagName(b.left) });
    if (b.right != .none) try props.append(a, .{ .target = .{ .row = t.row, .rows = 1, .col = t.col + 1, .cols = t.cols }, .key = "outline.v", .value = @tagName(b.right) });
    // Graven's Colour format (the named cell style "Colour"): its fill is
    // the value's colour, made again from the value; ";;;" hides the value.
    if (st.colour) {
        try props.append(a, .{ .target = t, .key = "format", .value = "colour" });
        if (std.mem.eql(u8, st.format, ";;;")) try props.append(a, .{ .target = t, .key = "format.label", .value = "no" });
    } else if (st.fill) |c| try props.append(a, .{ .target = t, .key = "fill", .value = try std.fmt.allocPrint(a, "#{x:0>6}", .{c}) });
    if (st.ink) |c| if (c != 0) try props.append(a, .{ .target = t, .key = "ink", .value = try std.fmt.allocPrint(a, "#{x:0>6}", .{c}) });
    if (st.bold) try props.append(a, .{ .target = t, .key = "weight", .value = "bold" });
    if (st.alignment != .general) try props.append(a, .{ .target = t, .key = "align", .value = switch (st.alignment) {
        .left => "left",
        .centre => "centre",
        .right => "right",
        .general => unreachable,
    } });
    if (!st.colour) {
        if (formatOf(st.format)) |r| try formatProps(a, props, t, r);
        try keepCode(a, props, t, st.format);
    }
    // What Graven does not show, kept as `xlsx.<key>` (Mnemopyx,
    // 2026-12-14: import then export gives back what came in).
    for (st.kept) |k| try props.append(a, .{ .target = t, .key = try std.fmt.allocPrint(a, "xlsx.{s}", .{k.key}), .value = k.value });
}

/// Number format `code` kept as `xlsx.numfmt` on `t` when Graven's own
/// would not write it back the same (`0.0%` vs `0.0 %`, or a format
/// Graven does not read: shown as General); export puts it back while
/// the cell's format is still what it was read as.
fn keepCode(a: Allocator, props: *std.ArrayList(Prop), t: Target, code: []const u8) Allocator.Error!void {
    if (std.ascii.eqlIgnoreCase(code, "General")) return;
    if (std.mem.eql(u8, try codeOf(a, formatOf(code) orelse .{}), code)) return;
    try props.append(a, .{ .target = t, .key = "xlsx.numfmt", .value = code });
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
        // A colour is written as typed; its fill and the named cell
        // style "Colour" carry the rest (`cellStyle`).
        .general => "General",
        .colour => if (r.label) "General" else ";;;",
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

fn taken(there: []const []const u8, made: []const xlsx.formula.SheetName, name: []const u8) bool {
    for (there) |n| if (std.mem.eql(u8, n, name)) return true;
    for (made) |nm| if (std.mem.eql(u8, nm.graven, name)) return true;
    return false;
}

/// Cells formulas name by row and column (`Mine.M3.Pitch`, `M3.Pitch` in
/// the formula's own sheet) as the file writes them (Mnemopyx, 2026-12-14:
/// defined names both ways): a defined name for the row (`Mine_M3`, its
/// cells from column B on) and one for the column (`Mine_Pitch`, its cells
/// under the row naming it), joined by Excel's intersection, a space. Where the
/// names would clash or could not be names, the cell's address.
const Namer = struct {
    a: Allocator,
    m: *const Model,
    /// The sheet whose formula is being written.
    si: usize = 0,
    names: std.ArrayList(xlsx.DefinedName) = .empty,
    /// Each sheet's name in the file.
    files: []const xlsx.formula.SheetName = &.{},

    fn name(ctx: *anyopaque, word: []const u8) Allocator.Error!?[]const u8 {
        const n: *Namer = @ptrCast(@alignCast(ctx));
        const sheets = n.m.sheets.items;
        var parts: [3][]const u8 = undefined;
        var k: usize = 0;
        var it = std.mem.splitScalar(u8, word, '.');
        while (it.next()) |p| : (k += 1) {
            if (k == 3) return null;
            parts[k] = p;
        }
        var si = n.si;
        var rp: []const u8 = undefined;
        var cp: []const u8 = undefined;
        if (k == 3) {
            const c = sheet_.model.cellNamed(sheets, word) orelse return null;
            si = c.index;
            rp = parts[1];
            cp = parts[2];
        } else if (k == 2) {
            rp = parts[0];
            cp = parts[1];
        } else return null;
        const sh = sheets[si];
        const named = sh.nameCell(rp, sheet_.model.namePartIs) orelse return null;
        const titled = sh.titleCell(cp, sheet_.model.titlePartIs) orelse return null;
        const gr: u32 = @intCast(named[0]);
        const gc: u32 = @intCast(titled[1]);
        const first_row: u32 = @intCast(titled[0] + 1);
        const a = n.a;
        const row_name = try std.fmt.allocPrint(a, "{s}_{s}", .{ sh.name, rp });
        const col_name = try std.fmt.allocPrint(a, "{s}_{s}", .{ sh.name, cp });
        var area: std.ArrayList(u8) = .empty;
        try xlsx.formula.sheetName(a, &area, n.files[si].file);
        try area.append(a, '!');
        const prefix = area.items.len;
        // The row: its first column to the sheet's last; the column: from
        // under its title down.
        const last_col: u32 = @intCast(@max(sh.gridCols(), 2) - 1);
        const last_row: u32 = @intCast(@max(sh.gridRows(), 2) - 1);
        try xlsx.formula.printRef(a, &area, .{ .row = gr, .col = 0, .abs_row = true, .abs_col = true });
        try area.append(a, ':');
        try xlsx.formula.printRef(a, &area, .{ .row = gr, .col = last_col, .abs_row = true, .abs_col = true });
        const row_text = try a.dupe(u8, area.items);
        area.shrinkRetainingCapacity(prefix);
        try xlsx.formula.printRef(a, &area, .{ .row = first_row, .col = gc, .abs_row = true, .abs_col = true });
        try area.append(a, ':');
        try xlsx.formula.printRef(a, &area, .{ .row = last_row, .col = gc, .abs_row = true, .abs_col = true });
        const col_text = try a.dupe(u8, area.items);
        if (gr >= first_row and !std.mem.eql(u8, row_name, col_name) and try n.claim(row_name, row_text) and try n.claim(col_name, col_text))
            return try std.fmt.allocPrint(a, "{s} {s}", .{ row_name, col_name });
        // Its address instead.
        area.shrinkRetainingCapacity(prefix);
        try xlsx.formula.printRef(a, &area, .{ .row = gr, .col = gc, .abs_row = true, .abs_col = true });
        return area.items;
    }

    /// Whether `nm` may stand for `text`: a valid name, not yet another's.
    fn claim(n: *Namer, nm: []const u8, text: []const u8) Allocator.Error!bool {
        if (!validName(nm)) return false;
        for (n.names.items) |d| if (std.ascii.eqlIgnoreCase(d.name, nm)) return std.mem.eql(u8, d.text, text);
        try n.names.append(n.a, .{ .name = nm, .text = text });
        return true;
    }
};

/// Whether Excel takes `nm` as a defined name: a letter, `_` or `\`
/// first, then letters, digits, `_` and `.`; not an address (A1 or R1C1).
fn validName(nm: []const u8) bool {
    if (nm.len == 0 or nm.len > 255) return false;
    if (!(std.ascii.isAlphabetic(nm[0]) or nm[0] == '_' or nm[0] == '\\' or nm[0] >= 0x80)) return false;
    for (nm) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_' or c == '.' or c >= 0x80)) return false;
    if (xlsx.formula.parseRef(nm) != null) return false;
    if (nm.len >= 2 and (nm[0] == 'R' or nm[0] == 'r' or nm[0] == 'C' or nm[0] == 'c')) {
        // R1C1-like: R, C, R12, C3, R1C2.
        var all = true;
        for (nm[1..]) |c| if (!(std.ascii.isDigit(c) or c == 'C' or c == 'c' or c == 'R' or c == 'r')) {
            all = false;
        };
        if (all) return false;
    }
    if (nm.len == 1 and (nm[0] == 'R' or nm[0] == 'r' or nm[0] == 'C' or nm[0] == 'c')) return false;
    return true;
}

pub const Written = struct {
    bytes: []u8,
    sheets: usize,
    /// Defined names written for rows and columns formulas name.
    names: usize = 0,
    /// Formulas Excel cannot read (rows or columns by name): their values
    /// alone written.
    values_only: usize = 0,
};

/// `m`'s sheets (all of them, in order; built-in copies too) as an .xlsx
/// file, in `a` (an arena).
pub fn write(a: Allocator, m: *const Model) Allocator.Error!Written {
    // Each sheet under the name it came in with (`xlsx.sheet-name`), if
    // Graven's is still that made an identifier.
    const names = try a.alloc(xlsx.formula.SheetName, m.sheets.items.len);
    for (m.sheets.items, names) |sh, *n| {
        n.* = .{ .file = sh.name, .graven = sh.name };
        if (sh.style.get(0, 0, "xlsx.sheet-name")) |was| if (std.mem.eql(u8, try identifier(a, was), sh.name)) {
            n.file = was;
        };
    }
    const sheets = try a.alloc(xlsx.Sheet, m.sheets.items.len);
    var values_only: usize = 0;
    var styles: std.ArrayList(xlsx.Style) = .empty;
    try styles.append(a, .{});
    var namer: Namer = .{ .a = a, .m = m, .files = names };
    for (m.sheets.items, sheets, 0..) |sh, *out, si| {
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
                // A value an array beside it spilled here: written as its
                // cached value (the array formula's `ref` covers it).
                if (m.sheetCalc()) |sc| if (sc.spilledAt(.{ .s = @intCast(si), .r = @intCast(r), .c = @intCast(c) })) |v| {
                    cell.value = switch (v) {
                        .err => |e| .{ .err = e.label() },
                        .bool => |b| .{ .boolean = b },
                        .text => |s| .{ .text = try a.dupe(u8, s) },
                        .num, .len, .ang => |x| .{ .number = x },
                    };
                    try cells.append(a, cell);
                    continue;
                };
                if (sx != 0) try cells.append(a, cell);
                continue;
            }
            if (sh.valueCol(c) and calc.isFormula(t)) {
                namer.si = si;
                if (try xlsx.formula.fromGravenNamed(a, t, names, .{ .ctx = &namer, .f = Namer.name })) |f| cell.formula = f else values_only += 1;
                // Ranges worked element by element: an array formula, so
                // Excel does not intersect them with the cell's row.
                if (sh.cellAt(r, c)) |gc| cell.array = if (gc.formula()) |f| (if (f.parsed) |x| x.hasArrays() else false) else false;
                if (m.sheetCalc()) |sc| if (sc.spillSize(.{ .s = @intCast(si), .r = @intCast(r), .c = @intCast(c) })) |sz| {
                    cell.array = true;
                    cell.array_rows = sz[0];
                    cell.array_cols = sz[1];
                };
                var buf: [256]u8 = undefined;
                cell.value = switch (calc.resultOf(m.sheets.items, m.sheetCalc(), si, r, c, &buf)) {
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
        const sheet_merges = try sh.mergeList(a);
        const merges = try a.alloc(xlsx.Merge, sheet_merges.len);
        for (sheet_merges, merges) |g, *mg| mg.* = .{ .row = g.row, .col = g.col, .rows = g.rows, .cols = g.cols };
        var widths: std.ArrayList(xlsx.Size) = .empty;
        for (0..sh.gridCols()) |c| if (sh.style.width(c)) |w| try widths.append(a, .{ .index = @intCast(c), .points = w });
        var heights: std.ArrayList(xlsx.Size) = .empty;
        for (0..sh.gridRows()) |r| if (sh.style.height(r)) |h| try heights.append(a, .{ .index = @intCast(r), .points = h });
        out.* = .{ .name = names[si].file, .cells = cells.items, .merges = merges, .widths = widths.items, .heights = heights.items };
        if (sh.style.freeze()) |fz| out.freeze = .{ .row = @intCast(fz[0]), .col = @intCast(fz[1]) };
        out.state = sh.style.get(0, 0, "xlsx.state") orelse "";
        out.tab = sh.style.get(0, 0, "xlsx.tab");
        var hidden_rows: std.ArrayList(u32) = .empty;
        for (0..sh.gridRows()) |r| if (sh.style.get(r, 0, "xlsx.hidden-row") != null) try hidden_rows.append(a, @intCast(r));
        var hidden_cols: std.ArrayList(u32) = .empty;
        for (0..sh.gridCols()) |c| if (sh.style.get(0, c, "xlsx.hidden-column") != null) try hidden_cols.append(a, @intCast(c));
        out.hidden_rows = hidden_rows.items;
        out.hidden_cols = hidden_cols.items;
    }
    // Kept elements and names, after the names formulas made claimed
    // theirs.
    for (m.sheets.items, sheets, 0..) |sh, *out, si| out.kept = try keptOut(a, sh, si, names, &namer.names);
    var theme: []const u8 = "";
    for (m.sheets.items) |sh| for (sh.facets.items) |f| if (f.depth == 0 and std.mem.eql(u8, f.name, "xlsx.theme")) if (f.get("data")) |d| if (d == .text and theme.len == 0) {
        theme = d.text;
    };
    return .{ .bytes = try xlsx.write(a, .{ .sheets = sheets, .styles = styles.items, .names = namer.names.items, .theme = theme }), .sheets = sheets.len, .values_only = values_only, .names = namer.names.items.len };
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
    if (s.resolved(r, c).format == .colour) {
        st.colour = true;
        // The colour the value names as the fill Excel shows (a formula's
        // result is not known here: no fill).
        st.fill = if (@import("graven_colour").parseNamed(sh.gridCell(r, c))) |v| rgb(v) else null;
    }
    if (s.get(r, c, "xlsx.numfmt")) |code| if (std.mem.eql(u8, try codeOf(a, formatOf(code) orelse .{}), st.format)) {
        st.format = code;
    };
    // Its four sides from the lines between cells (each line both
    // neighbours' side, as Excel writes them).
    if (s.hasOutlines()) st.border = .{
        .top = lineOut(s.outline(true, r, c)),
        .bottom = lineOut(s.outline(true, r + 1, c)),
        .left = lineOut(s.outline(false, c, r)),
        .right = lineOut(s.outline(false, c + 1, r)),
    };
    var kept: std.ArrayList(xlsx.styles.Kept) = .empty;
    inline for (xlsx.styles.kept_keys) |key| if (s.get(r, c, "xlsx." ++ key)) |v| try kept.append(a, .{ .key = key, .value = v });
    st.kept = kept.items;
    return st;
}

fn lineOut(l: sheet_.style.Line) xlsx.styles.Line {
    return std.meta.stringToEnum(xlsx.styles.Line, @tagName(l)) orelse .none;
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
    }, &.{});
    _ = try m.addWorksheetGrid("Sum up", 1, &.{"=Costs.C3*2"}, &.{}, &.{}, &.{});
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
    const in = try read(a, &.{}, w.bytes);
    try std.testing.expectEqual(@as(usize, 2), in.grids.len);
    try std.testing.expectEqualStrings("Sum_up", in.grids[1].name);
    try std.testing.expectEqualStrings("=B2*4", in.grids[0].texts[5]);
    for (in.grids) |g| _ = try m2.addWorksheetGrid(g.name, g.cols, g.texts, g.merges, g.props, g.facets);
    try std.testing.expectEqual(@as(usize, 1), (try m2.sheets.items[0].mergeList(m2.arena.allocator())).len);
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

test "xlsx sheets: cells named by row and column go as defined names and come back" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var m = Model.init(std.testing.allocator);
    defer m.deinit();
    _ = try m.addWorksheetGrid("Mine", 3, &.{ "Size", "Pitch (mm)", "Clearance close", "M3", "0.5", "3.2", "M4", "0.7", "=M4.Pitch*2+Mine.M3.Clearance_close" }, &.{}, &.{}, &.{});
    _ = try m.addWorksheetGrid("Use", 1, &.{"=Mine.M4.Pitch+1"}, &.{}, &.{}, &.{});
    const w = try write(a, &m);
    try std.testing.expectEqual(@as(usize, 0), w.values_only);
    const book = try xlsx.read(a, w.bytes);
    try std.testing.expectEqualStrings("Mine_M4 Mine_Pitch*2+Mine_M3 Mine_Clearance_close", book.sheets[0].cells[8].formula);
    try std.testing.expectEqualStrings("Mine_M4 Mine_Pitch+1", book.sheets[1].cells[0].formula);
    try std.testing.expectEqual(@as(usize, 4), book.names.len);
    for (book.names) |d| if (std.mem.eql(u8, d.name, "Mine_Pitch")) try std.testing.expectEqualStrings("Mine!$B$2:$B$3", d.text);
    try std.testing.expectApproxEqAbs(@as(f64, 4.6), book.sheets[0].cells[8].value.number, 1e-12);

    var m2 = Model.init(std.testing.allocator);
    defer m2.deinit();
    const in = try read(a, &.{}, w.bytes);
    try std.testing.expectEqualStrings("=Mine.M4.Pitch*2+Mine.M3.Clearance_close", in.grids[0].texts[8]);
    try std.testing.expectEqualStrings("=Mine.M4.Pitch+1", in.grids[1].texts[0]);
}

test "xlsx sheets: outlines out as cells' borders and back as lines" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var m = Model.init(std.testing.allocator);
    defer m.deinit();
    _ = try m.addWorksheetGrid("Box", 2, &.{ "a", "b", "c", "d" }, &.{}, &.{
        .{ .target = .{ .row = 0, .rows = 1, .col = 0, .cols = 2 }, .key = "outline.h", .value = "thin" },
        .{ .target = .{ .row = 2, .rows = 1, .col = 0, .cols = 2 }, .key = "outline.h", .value = "double" },
        .{ .target = .{ .col = 1, .cols = 1, .row = 0, .rows = 2 }, .key = "outline.v", .value = "dashed" },
    }, &.{});
    const w = try write(a, &m);
    const book = try xlsx.read(a, w.bytes);
    const cell_b2 = book.sheets[0].cells[3];
    try std.testing.expectEqual(xlsx.styles.Line.double, book.styles[cell_b2.style].border.bottom);
    try std.testing.expectEqual(xlsx.styles.Line.dashed, book.styles[cell_b2.style].border.left);
    var m2 = Model.init(std.testing.allocator);
    defer m2.deinit();
    const in = try read(a, &.{}, w.bytes);
    for (in.grids) |g| _ = try m2.addWorksheetGrid(g.name, g.cols, g.texts, g.merges, g.props, g.facets);
    const st = &m2.sheets.items[0].style;
    try std.testing.expectEqual(sheet_.style.Line.thin, st.outline(true, 0, 1));
    try std.testing.expectEqual(sheet_.style.Line.double, st.outline(true, 2, 0));
    try std.testing.expectEqual(sheet_.style.Line.none, st.outline(true, 1, 0));
    try std.testing.expectEqual(sheet_.style.Line.dashed, st.outline(false, 1, 1));
    try std.testing.expectEqual(sheet_.style.Line.none, st.outline(false, 2, 1));
}

test "xlsx sheets: kept elements follow rows inserted and removed" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cells = [_]xlsx.Cell{
        .{ .row = 0, .col = 0, .value = .{ .text = "Size" } },
        .{ .row = 1, .col = 1, .value = .{ .number = 1 } },
        .{ .row = 2, .col = 1, .value = .{ .number = 7 } },
        .{ .row = 3, .col = 1, .value = .{ .number = 9 } },
    };
    const bytes = try xlsx.write(a, .{ .sheets = &.{.{ .name = "Data", .cells = &cells, .kept = &.{
        .{ .name = "conditionalFormatting", .attrs = &.{.{ .name = "sqref", .value = "B2:B4 A1" }} },
        .{ .depth = 1, .name = "cfRule", .attrs = &.{ .{ .name = "type", .value = "cellIs" }, .{ .name = "priority", .value = "1" }, .{ .name = "operator", .value = "greaterThan" } } },
        .{ .depth = 2, .name = "formula", .text = "5" },
        .{ .name = "hyperlinks" },
        .{ .depth = 1, .name = "hyperlink", .attrs = &.{ .{ .name = "ref", .value = "B3" }, .{ .name = "target", .value = "https://example.com/" } } },
    } }} });
    var m = Model.init(std.testing.allocator);
    defer m.deinit();
    const in = try read(a, &.{}, bytes);
    for (in.grids) |g| _ = try m.addWorksheetGrid(g.name, g.cols, g.texts, g.merges, g.props, g.facets);
    const sh = m.sheets.items[0];
    try sh.insertRow(a, 1, .{}, &.{}); // above B2
    try sh.removeRow(a, 4); // grid row 5, B4 before: the range's last
    const w = try write(a, &m);
    const back = try xlsx.read(a, w.bytes);
    const k = back.sheets[0].kept;
    try std.testing.expectEqualStrings("B3:B4 A1", k[0].get("sqref").?);
    try std.testing.expectEqualStrings("5", k[2].text);
    try std.testing.expectEqualStrings("B4", k[4].get("ref").?);
    try std.testing.expectEqualStrings("https://example.com/", k[4].get("target").?);
    // Its row gone, the link goes with it.
    try sh.removeRow(a, 3);
    const w2 = try write(a, &m);
    const back2 = try xlsx.read(a, w2.bytes);
    try std.testing.expectEqual(@as(usize, 4), back2.sheets[0].kept.len);
}
