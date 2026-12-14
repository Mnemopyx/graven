//! Excel workbooks (.xlsx, Office Open XML SpreadsheetML), their cells
//! only: values, formulas, sheet names and order (Mnemopyx, 2026-12-12:
//! "No formatting specific stuff yet"). Read into and written from a
//! plain `Book`; Graven's sheets are made from it elsewhere
//! (`apps/gui/sheet/files.zig`). Formulas stay in the file's dialect here
//! (`formula.zig` turns them into Graven's). Shared formulas are expanded
//! cell by cell; array formulas keep their values. Styles are not read, so
//! a date is the serial number Excel keeps (blueprint, xlsx plan Q1).

const std = @import("std");
const core = @import("graven_core");
const zip = @import("graven_format_zip");
pub const xml = @import("xml.zig");
pub const formula = @import("formula.zig");
pub const styles = @import("styles.zig");
pub const kept = @import("kept.zig");
pub const Style = styles.Style;
const Allocator = std.mem.Allocator;

pub const info: core.FormatInfo = .{
    .id = "xlsx",
    .name = "Excel workbook",
    .description = "Office Open XML workbooks (Excel, LibreOffice, Numbers): sheets, their values and formulas, read into and written from Graven's sheets.",
    .extensions = &.{".xlsx"},
    .media_type = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    .reads = true,
    .writes = true,
};

pub const Value = union(enum) {
    empty,
    number: f64,
    text: []const u8,
    boolean: bool,
    /// An error's label (`#DIV/0!`).
    err: []const u8,
};

pub const Cell = struct {
    /// 0-based (A1 = 0, 0).
    row: u32,
    col: u32,
    value: Value = .empty,
    /// The file's dialect, without `=`; empty when it holds none.
    formula: []const u8 = "",
    /// Its index in `Book.styles` (0: the default).
    style: u32 = 0,
};

/// A column's width or a row's height, in points.
pub const Size = struct { index: u32, points: f32 };

/// Cells shown as one, from the top-left cell (0-based), its text the
/// block's.
pub const Merge = struct { row: u32, col: u32, rows: u32, cols: u32 };

pub const Sheet = struct {
    name: []const u8,
    hidden: bool = false,
    /// In reading order (row by row).
    cells: []const Cell = &.{},
    merges: []const Merge = &.{},
    /// Columns' widths and rows' heights set (not the default).
    widths: []const Size = &.{},
    heights: []const Size = &.{},
    /// The first cell that scrolls, rows above and columns left of it
    /// frozen.
    freeze: ?struct { row: u32, col: u32 } = null,
    /// Read and written for Graven's sheets to keep (Mnemopyx,
    /// 2026-12-14): its state as the file writes it (`hidden`,
    /// `veryHidden`; empty: by `hidden`), its tab's colour (`FF0070C0`),
    /// the rows and columns hidden.
    state: []const u8 = "",
    tab: ?[]const u8 = null,
    hidden_rows: []const u32 = &.{},
    hidden_cols: []const u32 = &.{},
    /// What it holds that Graven does not handle (`kept.zig`), written
    /// back as read.
    kept: []const kept.Node = &.{},
};

/// A workbook's defined name: `text` what it stands for as the file
/// writes it (`Costs!$B$2:$B$9`), `sheet` the sheet it is local to (by
/// name), if any.
pub const DefinedName = struct { name: []const u8, text: []const u8, sheet: ?[]const u8 = null, hidden: bool = false };

pub const Book = struct {
    sheets: []const Sheet,
    /// Defined names (Excel's own `_xlnm.` ones too: print areas, print
    /// titles, filters).
    names: []const DefinedName = &.{},
    /// The cells' styles, by `Cell.style`; empty: every cell default.
    styles: []const Style = &.{},
    /// What was read but could not be kept: array formulas (values kept),
    /// sheets that are not worksheets (charts, macros), skipped.
    array_formulas: usize = 0,
    other_sheets: usize = 0,
};

pub const ReadError = error{ OutOfMemory, NotXlsx, Corrupt, Unsupported };

/// The workbook in `bytes`, everything in `a` (an arena: nothing is freed
/// piecemeal).
pub fn read(a: Allocator, bytes: []const u8) ReadError!Book {
    if (!zip.isZip(bytes)) return error.NotXlsx;
    const wb_path = officeDocument(a, bytes) catch |e| return e;
    const wb = try part(a, bytes, wb_path) orelse return error.NotXlsx;
    const base = if (std.mem.lastIndexOfScalar(u8, wb_path, '/')) |s| wb_path[0 .. s + 1] else "";
    const rels_path = try std.fmt.allocPrint(a, "{s}_rels/{s}.rels", .{ base, wb_path[base.len..] });
    const rels = try part(a, bytes, rels_path) orelse "";
    // Relationships: id → target, and the shared strings part.
    var targets: std.StringHashMapUnmanaged([]const u8) = .empty;
    var sst_path: ?[]const u8 = null;
    var styles_path: ?[]const u8 = null;
    var theme_path: ?[]const u8 = null;
    {
        var r: xml.Reader = .init(rels);
        while (r.next()) |t| switch (t) {
            .start => |st| if (std.mem.eql(u8, xml.local(st.name), "Relationship")) {
                const id = xml.attr(st.attrs, "Id") orelse continue;
                const tgt = try xml.decode(a, xml.attr(st.attrs, "Target") orelse continue);
                const full = try resolve(a, base, tgt);
                try targets.put(a, id, full);
                const ty = xml.attr(st.attrs, "Type") orelse "";
                if (std.mem.endsWith(u8, ty, "/sharedStrings")) sst_path = full;
                if (std.mem.endsWith(u8, ty, "/styles")) styles_path = full;
                if (std.mem.endsWith(u8, ty, "/theme")) theme_path = full;
            },
            else => {},
        };
    }
    const strings: []const []const u8 = if (sst_path) |p| (if (try part(a, bytes, p)) |sst| try sharedStrings(a, sst) else &.{}) else &.{};
    var sheets: std.ArrayList(Sheet) = .empty;
    var book: Book = .{ .sheets = &.{} };
    var dxfs: []const []const kept.Node = &.{};
    if (styles_path) |sp| if (try part(a, bytes, sp)) |sx| {
        const theme = styles.themeColours(if (theme_path) |tp| (try part(a, bytes, tp)) orelse "" else "");
        book.styles = try styles.read(a, sx, &theme);
        dxfs = try kept.dxfs(a, sx);
    };
    var r: xml.Reader = .init(wb);
    // Every sheet's name in the workbook's order (charts too): what a
    // local name's `localSheetId` counts.
    var order: std.ArrayList([]const u8) = .empty;
    var names: std.ArrayList(DefinedName) = .empty;
    var pending: ?DefinedName = null;
    while (r.next()) |t| switch (t) {
        .start => |st| if (std.mem.eql(u8, xml.local(st.name), "definedName")) {
            const name = try xml.decode(a, xml.attr(st.attrs, "name") orelse continue);
            var dn: DefinedName = .{ .name = name, .text = "", .hidden = isTrue(xml.attr(st.attrs, "hidden")) };
            if (xml.attr(st.attrs, "localSheetId")) |l| {
                const k = std.fmt.parseInt(usize, l, 10) catch continue;
                if (k < order.items.len) dn.sheet = order.items[k];
            }
            pending = dn;
        } else if (std.mem.eql(u8, xml.local(st.name), "sheet")) {
            const name = try xml.decode(a, xml.attr(st.attrs, "name") orelse continue);
            try order.append(a, name);
            const rid = relId(st.attrs) orelse continue;
            const path = targets.get(rid) orelse continue;
            const state = xml.attr(st.attrs, "state") orelse "visible";
            const data = try part(a, bytes, path) orelse continue;
            if (std.mem.indexOf(u8, data, "<worksheet") == null and std.mem.indexOf(u8, data, ":worksheet") == null) {
                book.other_sheets += 1;
                continue;
            }
            const cells = try sheetCells(a, data, strings, &book.array_formulas);
            var sh: Sheet = .{ .name = name, .hidden = !std.mem.eql(u8, state, "visible"), .state = if (std.mem.eql(u8, state, "visible")) "" else state, .cells = cells, .merges = try sheetMerges(a, data) };
            try sheetLayout(a, data, &sh);
            {
                const dir = if (std.mem.lastIndexOfScalar(u8, path, '/')) |sl| path[0 .. sl + 1] else "";
                const rp = try std.fmt.allocPrint(a, "{s}_rels/{s}.rels", .{ dir, path[dir.len..] });
                const srels = if (try part(a, bytes, rp)) |rd| try kept.readRels(a, rd, dir, resolve) else &.{};
                const Parts = struct {
                    a: Allocator,
                    bytes: []const u8,
                    dxfs: []const []const kept.Node,
                    pub fn part(c: @This(), entry: []const u8) Allocator.Error!?[]const u8 {
                        return root_part(c.a, c.bytes, entry) catch |e| switch (e) {
                            error.OutOfMemory => error.OutOfMemory,
                            else => null,
                        };
                    }
                };
                sh.kept = try kept.read(a, data, srels, Parts{ .a = a, .bytes = bytes, .dxfs = dxfs });
            }
            try sheets.append(a, sh);
        },
        .text => |tx| if (pending) |*dn| {
            dn.text = try xml.decode(a, tx);
            try names.append(a, dn.*);
            pending = null;
        },
        .end => pending = null,
    };
    book.sheets = sheets.items;
    book.names = names.items;
    return book;
}

fn relId(attrs: []const u8) ?[]const u8 {
    // `r:id`, whatever the prefix is called.
    var i: usize = 0;
    while (std.mem.indexOfPos(u8, attrs, i, ":id=")) |at| {
        var s = at;
        while (s > 0 and attrs[s - 1] != ' ' and attrs[s - 1] != '\t' and attrs[s - 1] != '\n' and attrs[s - 1] != '\r') s -= 1;
        if (xml.attr(attrs, attrs[s .. at + 3])) |v| return v;
        i = at + 1;
    }
    return null;
}

fn officeDocument(a: Allocator, bytes: []const u8) ReadError![]const u8 {
    const rels = try part(a, bytes, "_rels/.rels") orelse return "xl/workbook.xml";
    var r: xml.Reader = .init(rels);
    while (r.next()) |t| switch (t) {
        .start => |st| if (std.mem.eql(u8, xml.local(st.name), "Relationship")) {
            const ty = xml.attr(st.attrs, "Type") orelse continue;
            if (!std.mem.endsWith(u8, ty, "/officeDocument")) continue;
            const tgt = try xml.decode(a, xml.attr(st.attrs, "Target") orelse continue);
            return resolve(a, "", tgt);
        },
        else => {},
    };
    return "xl/workbook.xml";
}

/// Target `t` of a relationship in folder `base` as a path in the zip.
fn resolve(a: Allocator, base: []const u8, t: []const u8) Allocator.Error![]const u8 {
    if (t.len > 0 and t[0] == '/') return t[1..];
    var parts: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, base, '/');
    while (it.next()) |p| if (p.len > 0) try parts.append(a, p);
    var jt = std.mem.splitScalar(u8, t, '/');
    while (jt.next()) |p| {
        if (p.len == 0 or std.mem.eql(u8, p, ".")) continue;
        if (std.mem.eql(u8, p, "..")) {
            _ = parts.pop();
        } else try parts.append(a, p);
    }
    return std.mem.join(a, "/", parts.items);
}

/// Zip entry `name`'s contents (names compared ignoring case, as Office
/// does), or null.
const root_part = part;

fn part(a: Allocator, bytes: []const u8, name: []const u8) ReadError!?[]const u8 {
    var it = zip.Entries.init(bytes) orelse return error.Corrupt;
    while (it.next()) |e| if (std.ascii.eqlIgnoreCase(e.name, name)) {
        return zip.read(a, e) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.Unsupported => error.Unsupported,
            error.Corrupt => error.Corrupt,
        };
    };
    return null;
}

/// The text of every `<si>` (rich text runs joined; phonetic runs left
/// out).
fn sharedStrings(a: Allocator, sst: []const u8) Allocator.Error![]const []const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    var r: xml.Reader = .init(sst);
    while (r.next()) |t| switch (t) {
        .start => |st| if (std.mem.eql(u8, xml.local(st.name), "si")) {
            if (st.empty) {
                try list.append(a, "");
                continue;
            }
            try list.append(a, try itemText(a, &r, "si"));
        },
        else => {},
    };
    return list.items;
}

/// The text of the `<t>`s inside the element `end` opened, up to its end
/// (skipping `<rPh>` phonetic runs).
fn itemText(a: Allocator, r: *xml.Reader, end: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var in_t = false;
    while (r.next()) |t| switch (t) {
        .start => |st| {
            const n = xml.local(st.name);
            if (std.mem.eql(u8, n, "rPh")) {
                if (!st.empty) r.skipElement();
            } else if (std.mem.eql(u8, n, "t") and !st.empty) in_t = true;
        },
        .end => |e| {
            const n = xml.local(e);
            if (std.mem.eql(u8, n, "t")) in_t = false;
            if (std.mem.eql(u8, n, end)) break;
        },
        .text => |x| if (in_t) try out.appendSlice(a, try xml.decode(a, x)),
    };
    return out.items;
}

/// The `<mergeCell ref="A1:B2">`s of a worksheet.
fn sheetMerges(a: Allocator, data: []const u8) Allocator.Error![]const Merge {
    var list: std.ArrayList(Merge) = .empty;
    var r: xml.Reader = .init(data);
    while (r.next()) |t| switch (t) {
        .start => |st| if (std.mem.eql(u8, xml.local(st.name), "mergeCell")) {
            const ref = xml.attr(st.attrs, "ref") orelse continue;
            const colon = std.mem.indexOfScalar(u8, ref, ':') orelse continue;
            const p = formula.parseRef(ref[0..colon]) orelse continue;
            const q = formula.parseRef(ref[colon + 1 ..]) orelse continue;
            const r0 = @min(p.row, q.row);
            const c0 = @min(p.col, q.col);
            try list.append(a, .{ .row = r0, .col = c0, .rows = @max(p.row, q.row) - r0 + 1, .cols = @max(p.col, q.col) - c0 + 1 });
        },
        else => {},
    };
    return list.items;
}

/// Excel's column width unit (the width of a digit in the default font,
/// 7 px at 96 dpi, padding included) in points.
const points_per_char: f32 = 7 * 0.75;

/// Widths, heights and frozen panes of a worksheet.
fn sheetLayout(a: Allocator, data: []const u8, sh: *Sheet) Allocator.Error!void {
    var widths: std.ArrayList(Size) = .empty;
    var heights: std.ArrayList(Size) = .empty;
    var hidden_rows: std.ArrayList(u32) = .empty;
    var hidden_cols: std.ArrayList(u32) = .empty;
    var r: xml.Reader = .init(data);
    var next_row: u32 = 0;
    while (r.next()) |t| switch (t) {
        .start => |st| {
            const n = xml.local(st.name);
            if (std.mem.eql(u8, n, "col")) {
                const lo = std.fmt.parseInt(u32, xml.attr(st.attrs, "min") orelse continue, 10) catch continue;
                const hi = std.fmt.parseInt(u32, xml.attr(st.attrs, "max") orelse continue, 10) catch continue;
                // A range to the sheet's end (Calc writes 1025:16384) is the
                // default for columns past the cells: left out.
                if (lo == 0 or hi < lo or hi - lo > 1000) continue;
                if (isTrue(xml.attr(st.attrs, "hidden"))) for (lo..hi + 1) |c| try hidden_cols.append(a, @intCast(c - 1));
                const w = std.fmt.parseFloat(f32, xml.attr(st.attrs, "width") orelse continue) catch continue;
                for (lo..hi + 1) |c| try widths.append(a, .{ .index = @intCast(c - 1), .points = w * points_per_char });
            } else if (std.mem.eql(u8, n, "tabColor")) {
                if (xml.attr(st.attrs, "rgb")) |v| sh.tab = try a.dupe(u8, v);
            } else if (std.mem.eql(u8, n, "row")) {
                const row = if (xml.attr(st.attrs, "r")) |v| (std.fmt.parseInt(u32, v, 10) catch next_row + 1) - 1 else next_row;
                next_row = row + 1;
                if (isTrue(xml.attr(st.attrs, "hidden"))) try hidden_rows.append(a, row);
                const custom = xml.attr(st.attrs, "customHeight") orelse "0";
                if (!(std.mem.eql(u8, custom, "1") or std.mem.eql(u8, custom, "true"))) continue;
                const h = std.fmt.parseFloat(f32, xml.attr(st.attrs, "ht") orelse continue) catch continue;
                try heights.append(a, .{ .index = row, .points = h });
            } else if (std.mem.eql(u8, n, "pane")) {
                const state = xml.attr(st.attrs, "state") orelse "split";
                if (!std.mem.startsWith(u8, state, "frozen")) continue;
                const xs = std.fmt.parseFloat(f64, xml.attr(st.attrs, "xSplit") orelse "0") catch 0;
                const ys = std.fmt.parseFloat(f64, xml.attr(st.attrs, "ySplit") orelse "0") catch 0;
                if (xs > 0 or ys > 0) sh.freeze = .{ .row = @intFromFloat(ys), .col = @intFromFloat(xs) };
            }
        },
        else => {},
    };
    sh.widths = widths.items;
    sh.heights = heights.items;
    sh.hidden_rows = hidden_rows.items;
    sh.hidden_cols = hidden_cols.items;
}

fn isTrue(v: ?[]const u8) bool {
    const s = v orelse return false;
    return std.mem.eql(u8, s, "1") or std.mem.eql(u8, s, "true");
}

/// A row's or column's attributes as written: its size, if set, and
/// whether it is hidden; sorted by index.
const Line = struct { index: u32, size: ?f32 = null, hidden: bool = false };

fn lines(a: Allocator, sizes: []const Size, hidden: []const u32) Allocator.Error![]Line {
    var out: std.ArrayList(Line) = .empty;
    for (sizes) |z| try out.append(a, .{ .index = z.index, .size = z.points });
    for (hidden) |h| {
        const found = for (out.items) |*l| {
            if (l.index == h) break l;
        } else null;
        if (found) |l| l.hidden = true else try out.append(a, .{ .index = h, .hidden = true });
    }
    std.mem.sort(Line, out.items, {}, struct {
        fn lt(_: void, x: Line, y: Line) bool {
            return x.index < y.index;
        }
    }.lt);
    return out.toOwnedSlice(a);
}

fn rowOpen(a: Allocator, sx: *std.ArrayList(u8), l: Line, empty: bool) Allocator.Error!void {
    try sx.print(a, "<row r=\"{d}\"", .{l.index + 1});
    if (l.size) |h| try sx.print(a, " ht=\"{d}\" customHeight=\"1\"", .{h});
    if (l.hidden) try sx.appendSlice(a, " hidden=\"1\"");
    try sx.appendSlice(a, if (empty) "/>" else ">");
}

const Master = struct { row: u32, col: u32, f: []const u8 };

fn sheetCells(a: Allocator, data: []const u8, strings: []const []const u8, arrays: *usize) Allocator.Error![]const Cell {
    var cells: std.ArrayList(Cell) = .empty;
    var masters: std.AutoHashMapUnmanaged(u32, Master) = .empty;
    var r: xml.Reader = .init(data);
    var row: u32 = 0;
    var next_row: u32 = 0;
    var next_col: u32 = 0;
    while (r.next()) |t| switch (t) {
        .start => |st| {
            const n = xml.local(st.name);
            if (std.mem.eql(u8, n, "row")) {
                row = if (xml.attr(st.attrs, "r")) |v| (std.fmt.parseInt(u32, v, 10) catch next_row + 1) - 1 else next_row;
                next_row = row + 1;
                next_col = 0;
            } else if (std.mem.eql(u8, n, "c")) {
                var c: Cell = .{ .row = row, .col = next_col };
                c.style = std.fmt.parseInt(u32, xml.attr(st.attrs, "s") orelse "0", 10) catch 0;
                if (xml.attr(st.attrs, "r")) |ref| if (formula.parseRef(ref)) |p| {
                    c.row = p.row;
                    c.col = p.col;
                };
                next_col = c.col + 1;
                const ty = xml.attr(st.attrs, "t") orelse "n";
                if (st.empty) {
                    if (c.style != 0) try cells.append(a, c);
                    continue;
                }
                var v_text: ?[]const u8 = null;
                var f_text: ?[]const u8 = null;
                var f_attrs: []const u8 = "";
                var inline_text: ?[]const u8 = null;
                var cur: enum { none, v, f } = .none;
                while (r.next()) |u| switch (u) {
                    .start => |s2| {
                        const n2 = xml.local(s2.name);
                        if (std.mem.eql(u8, n2, "v")) {
                            cur = .v;
                            if (s2.empty) v_text = "";
                        } else if (std.mem.eql(u8, n2, "f")) {
                            cur = .f;
                            f_attrs = s2.attrs;
                            if (s2.empty) f_text = "";
                        } else if (std.mem.eql(u8, n2, "is")) {
                            if (!s2.empty) inline_text = try itemText(a, &r, "is");
                        } else if (!s2.empty) r.skipElement();
                    },
                    .text => |x| switch (cur) {
                        .v => v_text = try xml.decode(a, x),
                        .f => f_text = try xml.decode(a, x),
                        .none => {},
                    },
                    .end => |e| {
                        const n2 = xml.local(e);
                        if (std.mem.eql(u8, n2, "c")) break;
                        cur = .none;
                    },
                };
                // A formula: shared ones given out from their first cell.
                if (f_text) |ftx| {
                    const fty = xml.attr(f_attrs, "t") orelse "normal";
                    if (std.mem.eql(u8, fty, "shared")) {
                        const si = std.fmt.parseInt(u32, xml.attr(f_attrs, "si") orelse "", 10) catch null;
                        if (ftx.len > 0) {
                            c.formula = ftx;
                            if (si) |k| try masters.put(a, k, .{ .row = c.row, .col = c.col, .f = ftx });
                        } else if (si) |k| if (masters.get(k)) |m|
                            {
                                c.formula = try formula.shift(a, m.f, @as(i64, c.row) - m.row, @as(i64, c.col) - m.col);
                            };
                    } else if (std.mem.eql(u8, fty, "array") or std.mem.eql(u8, fty, "dataTable")) {
                        arrays.* += 1;
                    } else c.formula = ftx;
                }
                const vt = v_text orelse "";
                c.value = if (std.mem.eql(u8, ty, "s"))
                    (if (std.fmt.parseInt(usize, vt, 10) catch null) |k| (if (k < strings.len) Value{ .text = strings[k] } else .empty) else .empty)
                else if (std.mem.eql(u8, ty, "inlineStr"))
                    (if (inline_text) |x| Value{ .text = x } else .empty)
                else if (std.mem.eql(u8, ty, "str") or std.mem.eql(u8, ty, "d"))
                    (if (v_text) |x| Value{ .text = x } else .empty)
                else if (std.mem.eql(u8, ty, "b"))
                    (if (v_text) |x| Value{ .boolean = std.mem.eql(u8, x, "1") } else .empty)
                else if (std.mem.eql(u8, ty, "e"))
                    (if (v_text) |x| Value{ .err = x } else .empty)
                else if (v_text) |x| (if (std.fmt.parseFloat(f64, std.mem.trim(u8, x, " ")) catch null) |num| Value{ .number = num } else Value{ .text = x }) else .empty;
                if (c.value == .empty and c.formula.len == 0 and c.style == 0) continue;
                try cells.append(a, c);
            }
        },
        else => {},
    };
    return cells.items;
}

const KeptCounts = struct {
    tables: usize = 0,
    comments: usize = 0,
    /// Differential styles folded into kept elements, as written: their
    /// order the `dxfId`s given.
    dxfs: std.ArrayList([]const u8) = .empty,
};

const Group = struct { from: usize, to: usize, rank: usize };

/// Kept nodes' top-level elements, in the format's order.
fn keptGroups(a: Allocator, nodes: []const kept.Node) Allocator.Error![]const Group {
    var out: std.ArrayList(Group) = .empty;
    var i: usize = 0;
    while (i < nodes.len) {
        const j = kept.end(nodes, i);
        if (nodes[i].depth == 0) if (kept.rank(nodes[i].name)) |r| try out.append(a, .{ .from = i, .to = j, .rank = r });
        i = j;
    }
    std.mem.sort(Group, out.items, {}, struct {
        fn lt(_: void, x: Group, y: Group) bool {
            return x.rank < y.rank;
        }
    }.lt);
    return out.items;
}

/// One kept element (`nodes`, its subtree) into worksheet `sx`, the
/// parts it points to made (`files`, `ct`) and its relationships added
/// to `srels`. `ka` an arena alive until the zip is made; `a` what `sx`
/// and `files` are kept in.
fn keptGroup(ka: Allocator, sx: *std.ArrayList(u8), a: Allocator, nodes: []const kept.Node, srels: *std.ArrayList(u8), files: *std.ArrayList(zip.File), ct: *std.ArrayList(u8), counts: *KeptCounts) Allocator.Error!void {
    const rel_ns = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
    if (std.mem.eql(u8, nodes[0].name, "comments")) {
        counts.comments += 1;
        const n = counts.comments;
        var body: std.ArrayList(u8) = .empty;
        try body.appendSlice(ka, "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n");
        try kept.write(ka, &body, nodes, true, NoRids{});
        var refs: std.ArrayList([2]u32) = .empty;
        for (nodes) |c| if (std.mem.eql(u8, c.name, "comment")) if (c.get("ref")) |r| if (formula.parseRef(r)) |p| try refs.append(ka, .{ p.row, p.col });
        var vml: std.ArrayList(u8) = .empty;
        try kept.commentsVml(ka, &vml, refs.items);
        try files.append(a, .{ .name = try std.fmt.allocPrint(ka, "xl/comments{d}.xml", .{n}), .data = body.items });
        try files.append(a, .{ .name = try std.fmt.allocPrint(ka, "xl/drawings/vmlDrawing{d}.vml", .{n}), .data = vml.items });
        try ct.print(a, "<Override PartName=\"/xl/comments{d}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.comments+xml\"/>", .{n});
        const rc = srelNext(srels);
        try srels.print(ka, "<Relationship Id=\"rIdk{d}\" Type=\"{s}/comments\" Target=\"../comments{d}.xml\"/>", .{ rc, rel_ns, n });
        const rv = srelNext(srels);
        try srels.print(ka, "<Relationship Id=\"rIdk{d}\" Type=\"{s}/vmlDrawing\" Target=\"../drawings/vmlDrawing{d}.vml\"/>", .{ rv, rel_ns, n });
        try sx.print(a, "<legacyDrawing r:id=\"rIdk{d}\"/>", .{rv});
        return;
    }
    // Hyperlinks' addresses and table parts as relationships; a table
    // part's table its own part.
    var emit: std.ArrayList(kept.Node) = .empty;
    var rids: std.ArrayList(?[]const u8) = .empty;
    var i: usize = 0;
    while (i < nodes.len) {
        const nd = nodes[i];
        var rid: ?[]const u8 = null;
        var next = i + 1;
        if (std.mem.eql(u8, nd.name, "hyperlink")) {
            if (nd.get("target")) |t| {
                const r = srelNext(srels);
                try srels.print(ka, "<Relationship Id=\"rIdk{d}\" Type=\"{s}/hyperlink\" Target=\"", .{ r, rel_ns });
                try xml.escape(ka, srels, t);
                try srels.appendSlice(ka, "\" TargetMode=\"External\"/>");
                rid = try std.fmt.allocPrint(ka, "rIdk{d}", .{r});
            }
        } else if (std.mem.eql(u8, nd.name, "dxf") and emit.items.len > 0) {
            // Back into the styles part; its parent given its index.
            next = kept.end(nodes, i);
            var body: std.ArrayList(u8) = .empty;
            try kept.write(ka, &body, nodes[i..next], false, NoRids{});
            const k = for (counts.dxfs.items, 0..) |d, x| {
                if (std.mem.eql(u8, d, body.items)) break x;
            } else blk: {
                try counts.dxfs.append(ka, body.items);
                break :blk counts.dxfs.items.len - 1;
            };
            var p = emit.items.len;
            while (p > 0) {
                p -= 1;
                if (emit.items[p].depth + 1 == nd.depth) break;
            }
            const more = try ka.alloc(kept.Attr, emit.items[p].attrs.len + 1);
            @memcpy(more[0..emit.items[p].attrs.len], emit.items[p].attrs);
            more[more.len - 1] = .{ .name = "dxfId", .value = try std.fmt.allocPrint(ka, "{d}", .{k}) };
            emit.items[p].attrs = more;
            i = next;
            continue;
        } else if (std.mem.eql(u8, nd.name, "tablePart")) {
            next = kept.end(nodes, i);
            if (next > i + 1) {
                counts.tables += 1;
                const n = counts.tables;
                var body: std.ArrayList(u8) = .empty;
                try body.appendSlice(ka, "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n");
                try kept.write(ka, &body, nodes[i + 1 .. next], true, NoRids{});
                try files.append(a, .{ .name = try std.fmt.allocPrint(ka, "xl/tables/table{d}.xml", .{n}), .data = body.items });
                try ct.print(a, "<Override PartName=\"/xl/tables/table{d}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.table+xml\"/>", .{n});
                const r = srelNext(srels);
                try srels.print(ka, "<Relationship Id=\"rIdk{d}\" Type=\"{s}/table\" Target=\"../tables/table{d}.xml\"/>", .{ r, rel_ns, n });
                rid = try std.fmt.allocPrint(ka, "rIdk{d}", .{r});
            }
        }
        try emit.append(ka, nd);
        try rids.append(ka, rid);
        i = next;
    }
    const Rids = struct {
        list: []const ?[]const u8,
        pub fn of(r: @This(), k: usize) Allocator.Error!?[]const u8 {
            return r.list[k];
        }
    };
    var body: std.ArrayList(u8) = .empty;
    try kept.write(ka, &body, emit.items, false, Rids{ .list = rids.items });
    try sx.appendSlice(a, body.items);
}

const NoRids = struct {
    pub fn of(_: @This(), _: usize) Allocator.Error!?[]const u8 {
        return null;
    }
};

/// The next relationship number in a sheet's `srels`.
fn srelNext(srels: *const std.ArrayList(u8)) usize {
    return std.mem.count(u8, srels.items, "<Relationship ") + 1;
}

/// `book` as an .xlsx file, in `a`. Values are written as they are, each
/// formula with its value cached beside it (a reader that does not
/// calculate shows that) and the workbook marked to calculate when opened.
pub fn write(a: Allocator, book: Book) Allocator.Error![]u8 {
    var files: std.ArrayList(zip.File) = .empty;
    defer files.deinit(a);
    var strings: std.ArrayList([]const u8) = .empty;
    defer strings.deinit(a);
    var index: std.StringHashMapUnmanaged(u32) = .empty;
    defer index.deinit(a);
    var owned: std.ArrayList([]u8) = .empty;
    defer {
        for (owned.items) |o| a.free(o);
        owned.deinit(a);
    }

    // The parts kept sheets' facets need (tables, comments, sheets'
    // relationships), alive until the zip is made.
    var kept_arena: std.heap.ArenaAllocator = .init(a);
    defer kept_arena.deinit();
    const ka = kept_arena.allocator();
    var counts: KeptCounts = .{};
    var ct: std.ArrayList(u8) = .empty;
    try ct.appendSlice(a,
        \\<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        \\<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/><Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/>
    );
    var wbx: std.ArrayList(u8) = .empty;
    try wbx.appendSlice(a,
        \\<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        \\<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>
    );
    var rels: std.ArrayList(u8) = .empty;
    try rels.appendSlice(a,
        \\<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        \\<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
    );
    const sheet_data = try a.alloc([]u8, book.sheets.len);
    defer a.free(sheet_data);
    const sheet_names = try a.alloc([]u8, book.sheets.len);
    defer a.free(sheet_names);
    var made: usize = 0;
    defer for (sheet_data[0..made], sheet_names[0..made]) |d, n| {
        a.free(d);
        a.free(n);
    };
    for (book.sheets, 0..) |sh, k| {
        try ct.print(a, "<Override PartName=\"/xl/worksheets/sheet{d}.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>", .{k + 1});
        try wbx.appendSlice(a, "<sheet name=\"");
        try xml.escape(a, &wbx, sh.name);
        try wbx.print(a, "\" sheetId=\"{d}\"{s} r:id=\"rId{d}\"/>", .{ k + 1, if (sh.state.len > 0) "" else if (sh.hidden) " state=\"hidden\"" else "", k + 1 });
        if (sh.state.len > 0) {
            // Put back before the `r:id` written above.
            const at = std.mem.lastIndexOf(u8, wbx.items, " r:id=").?;
            const st_attr = try std.fmt.allocPrint(a, " state=\"{s}\"", .{sh.state});
            defer a.free(st_attr);
            try wbx.insertSlice(a, at, st_attr);
        }
        try rels.print(a, "<Relationship Id=\"rId{d}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet{d}.xml\"/>", .{ k + 1, k + 1 });
        var sx: std.ArrayList(u8) = .empty;
        errdefer sx.deinit(a);
        try sx.appendSlice(a,
            \\<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            \\<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        );
        if (sh.tab) |tc| {
            try sx.appendSlice(a, "<sheetPr><tabColor rgb=\"");
            try xml.escape(a, &sx, tc);
            try sx.appendSlice(a, "\"/></sheetPr>");
        }
        if (sh.freeze) |fz| if (fz.row > 0 or fz.col > 0) {
            try sx.appendSlice(a, "<sheetViews><sheetView workbookViewId=\"0\"><pane");
            if (fz.col > 0) try sx.print(a, " xSplit=\"{d}\"", .{fz.col});
            if (fz.row > 0) try sx.print(a, " ySplit=\"{d}\"", .{fz.row});
            try sx.appendSlice(a, " topLeftCell=\"");
            try formula.printRef(a, &sx, .{ .row = fz.row, .col = fz.col });
            try sx.print(a, "\" activePane=\"{s}\" state=\"frozen\"/></sheetView></sheetViews>", .{if (fz.row > 0 and fz.col > 0) "bottomRight" else if (fz.row > 0) "bottomLeft" else "topRight"});
        };
        const cl = try lines(a, sh.widths, sh.hidden_cols);
        defer a.free(cl);
        if (cl.len > 0) {
            try sx.appendSlice(a, "<cols>");
            for (cl) |l| {
                try sx.print(a, "<col min=\"{d}\" max=\"{d}\"", .{ l.index + 1, l.index + 1 });
                if (l.size) |w| try sx.print(a, " width=\"{d:.4}\" customWidth=\"1\"", .{w / points_per_char});
                if (l.hidden) try sx.appendSlice(a, " hidden=\"1\"");
                try sx.appendSlice(a, "/>");
            }
            try sx.appendSlice(a, "</cols>");
        }
        try sx.appendSlice(a, "<sheetData>");
        // Cells sorted by row, then column, as the format requires.
        const sorted = try a.dupe(Cell, sh.cells);
        defer a.free(sorted);
        std.mem.sort(Cell, sorted, {}, struct {
            fn lt(_: void, x: Cell, y: Cell) bool {
                return if (x.row != y.row) x.row < y.row else x.col < y.col;
            }
        }.lt);
        var open_row: ?u32 = null;
        // Rows whose height is set or that are hidden, each opened even
        // with no cells.
        const hs = try lines(a, sh.heights, sh.hidden_rows);
        defer a.free(hs);
        var hi: usize = 0;
        for (sorted) |c| {
            if (c.value == .empty and c.formula.len == 0 and c.style == 0) continue;
            if (open_row != c.row) {
                if (open_row != null) try sx.appendSlice(a, "</row>");
                while (hi < hs.len and hs[hi].index < c.row) : (hi += 1) try rowOpen(a, &sx, hs[hi], true);
                if (hi < hs.len and hs[hi].index == c.row) {
                    try rowOpen(a, &sx, hs[hi], false);
                    hi += 1;
                } else try rowOpen(a, &sx, .{ .index = c.row }, false);
                open_row = c.row;
            }
            try sx.appendSlice(a, "<c r=\"");
            try formula.printRef(a, &sx, .{ .row = c.row, .col = c.col });
            try sx.append(a, '"');
            if (c.style != 0) try sx.print(a, " s=\"{d}\"", .{c.style});
            switch (c.value) {
                .text => try sx.appendSlice(a, if (c.formula.len > 0) " t=\"str\"" else " t=\"s\""),
                .boolean => try sx.appendSlice(a, " t=\"b\""),
                .err => try sx.appendSlice(a, " t=\"e\""),
                else => {},
            }
            try sx.append(a, '>');
            if (c.formula.len > 0) {
                try sx.appendSlice(a, "<f>");
                try xml.escape(a, &sx, c.formula);
                try sx.appendSlice(a, "</f>");
            }
            switch (c.value) {
                .empty => {},
                .number => |x| try sx.print(a, "<v>{d}</v>", .{x}),
                .boolean => |b| try sx.appendSlice(a, if (b) "<v>1</v>" else "<v>0</v>"),
                .err => |e| {
                    try sx.appendSlice(a, "<v>");
                    try xml.escape(a, &sx, e);
                    try sx.appendSlice(a, "</v>");
                },
                .text => |s| if (c.formula.len > 0) {
                    try sx.appendSlice(a, "<v>");
                    try xml.escape(a, &sx, s);
                    try sx.appendSlice(a, "</v>");
                } else {
                    const gop = try index.getOrPut(a, s);
                    if (!gop.found_existing) {
                        gop.value_ptr.* = @intCast(strings.items.len);
                        try strings.append(a, s);
                    }
                    try sx.print(a, "<v>{d}</v>", .{gop.value_ptr.*});
                },
            }
            try sx.appendSlice(a, "</c>");
        }
        if (open_row != null) try sx.appendSlice(a, "</row>");
        while (hi < hs.len) : (hi += 1) try rowOpen(a, &sx, hs[hi], true);
        try sx.appendSlice(a, "</sheetData>");
        var srels: std.ArrayList(u8) = .empty;
        const groups = try keptGroups(ka, sh.kept);
        for (groups) |g| if (g.rank < kept.merge_rank) try keptGroup(ka, &sx, a, sh.kept[g.from..g.to], &srels, &files, &ct, &counts);
        if (sh.merges.len > 0) {
            try sx.print(a, "<mergeCells count=\"{d}\">", .{sh.merges.len});
            for (sh.merges) |g| {
                try sx.appendSlice(a, "<mergeCell ref=\"");
                try formula.printRef(a, &sx, .{ .row = g.row, .col = g.col });
                try sx.append(a, ':');
                try formula.printRef(a, &sx, .{ .row = g.row + g.rows - 1, .col = g.col + g.cols - 1 });
                try sx.appendSlice(a, "\"/>");
            }
            try sx.appendSlice(a, "</mergeCells>");
        }
        for (groups) |g| if (g.rank > kept.merge_rank) try keptGroup(ka, &sx, a, sh.kept[g.from..g.to], &srels, &files, &ct, &counts);
        if (srels.items.len > 0) try files.append(a, .{
            .name = try std.fmt.allocPrint(ka, "xl/worksheets/_rels/sheet{d}.xml.rels", .{k + 1}),
            .data = try std.fmt.allocPrint(ka, "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">{s}</Relationships>", .{srels.items}),
        });
        try sx.appendSlice(a, "</worksheet>");
        sheet_data[k] = try sx.toOwnedSlice(a);
        sheet_names[k] = try std.fmt.allocPrint(a, "xl/worksheets/sheet{d}.xml", .{k + 1});
        made += 1;
    }
    if (counts.comments > 0) try ct.appendSlice(a, "<Default Extension=\"vml\" ContentType=\"application/vnd.openxmlformats-officedocument.vmlDrawing\"/>");
    try ct.appendSlice(a, "</Types>");
    try wbx.appendSlice(a, "</sheets>");
    if (book.names.len > 0) {
        try wbx.appendSlice(a, "<definedNames>");
        for (book.names) |dn| {
            try wbx.appendSlice(a, "<definedName name=\"");
            try xml.escape(a, &wbx, dn.name);
            try wbx.append(a, '"');
            if (dn.sheet) |ls| for (book.sheets, 0..) |sh, k| {
                if (std.mem.eql(u8, sh.name, ls)) {
                    try wbx.print(a, " localSheetId=\"{d}\"", .{k});
                    break;
                }
            };
            if (dn.hidden) try wbx.appendSlice(a, " hidden=\"1\"");
            try wbx.append(a, '>');
            try xml.escape(a, &wbx, dn.text);
            try wbx.appendSlice(a, "</definedName>");
        }
        try wbx.appendSlice(a, "</definedNames>");
    }
    try wbx.appendSlice(a, "<calcPr calcId=\"191029\" fullCalcOnLoad=\"1\"/></workbook>");
    const n = book.sheets.len;
    try rels.print(a, "<Relationship Id=\"rId{d}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/><Relationship Id=\"rId{d}\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings\" Target=\"sharedStrings.xml\"/></Relationships>", .{ n + 1, n + 2 });
    var sst: std.ArrayList(u8) = .empty;
    try sst.print(a,
        \\<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        \\<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" count="{d}" uniqueCount="{d}">
    , .{ strings.items.len, strings.items.len });
    for (strings.items) |s| {
        const keep = s.len > 0 and (s[0] == ' ' or s[s.len - 1] == ' ' or std.mem.indexOfScalar(u8, s, '\n') != null);
        try sst.appendSlice(a, if (keep) "<si><t xml:space=\"preserve\">" else "<si><t>");
        try xml.escape(a, &sst, s);
        try sst.appendSlice(a, "</t></si>");
    }
    try sst.appendSlice(a, "</sst>");
    const root_rels =
        \\<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        \\<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>
    ;
    const styles_xml = try styles.write(a, if (book.styles.len > 0) book.styles else &.{.{}}, counts.dxfs.items);
    defer a.free(styles_xml);
    try files.append(a, .{ .name = "[Content_Types].xml", .data = ct.items });
    try files.append(a, .{ .name = "_rels/.rels", .data = root_rels });
    try files.append(a, .{ .name = "xl/workbook.xml", .data = wbx.items });
    try files.append(a, .{ .name = "xl/_rels/workbook.xml.rels", .data = rels.items });
    try files.append(a, .{ .name = "xl/styles.xml", .data = styles_xml });
    try files.append(a, .{ .name = "xl/sharedStrings.xml", .data = sst.items });
    for (sheet_data[0..made], sheet_names[0..made]) |d, nm| try files.append(a, .{ .name = nm, .data = d });
    const out = try zip.write(a, files.items);
    ct.deinit(a);
    wbx.deinit(a);
    rels.deinit(a);
    sst.deinit(a);
    return out;
}

test "xlsx: written and read back" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cells = [_]Cell{
        .{ .row = 0, .col = 0, .value = .{ .text = "Size" } },
        .{ .row = 0, .col = 1, .value = .{ .text = "Pitch <mm> & co" } },
        .{ .row = 1, .col = 0, .value = .{ .text = "M3" } },
        .{ .row = 1, .col = 1, .value = .{ .number = 0.5 } },
        .{ .row = 2, .col = 1, .value = .{ .number = 1.5 }, .formula = "B2*3" },
        .{ .row = 3, .col = 1, .value = .{ .boolean = true }, .formula = "B3>1" },
        .{ .row = 4, .col = 1, .value = .{ .err = "#DIV/0!" }, .formula = "1/0" },
        .{ .row = 5, .col = 2, .value = .{ .text = "x" }, .formula = "Other!A1&\"\"" },
    };
    const bytes = try write(std.testing.allocator, .{ .sheets = &.{ .{ .name = "Data", .cells = &cells, .merges = &.{.{ .row = 6, .col = 0, .rows = 2, .cols = 3 }}, .widths = &.{.{ .index = 1, .points = 84 }}, .heights = &.{ .{ .index = 2, .points = 30 }, .{ .index = 9, .points = 20 } }, .freeze = .{ .row = 1, .col = 1 } }, .{ .name = "Other", .hidden = true, .cells = &.{.{ .row = 0, .col = 0, .value = .{ .text = "x" } }} } } });
    defer std.testing.allocator.free(bytes);
    const back = try read(a, bytes);
    try std.testing.expectEqual(@as(usize, 2), back.sheets.len);
    try std.testing.expectEqualStrings("Data", back.sheets[0].name);
    try std.testing.expect(back.sheets[1].hidden);
    const got = back.sheets[0].cells;
    try std.testing.expectEqual(cells.len, got.len);
    for (cells, got) |want, c| {
        try std.testing.expectEqual(want.row, c.row);
        try std.testing.expectEqual(want.col, c.col);
        try std.testing.expectEqualStrings(want.formula, c.formula);
        try std.testing.expectEqual(std.meta.activeTag(want.value), std.meta.activeTag(c.value));
    }
    try std.testing.expectEqualStrings("Pitch <mm> & co", got[1].value.text);
    try std.testing.expectEqual(@as(f64, 1.5), got[4].value.number);
    try std.testing.expectEqual(Merge{ .row = 6, .col = 0, .rows = 2, .cols = 3 }, back.sheets[0].merges[0]);
    try std.testing.expectApproxEqAbs(@as(f32, 84), back.sheets[0].widths[0].points, 0.01);
    try std.testing.expectEqual(@as(usize, 2), back.sheets[0].heights.len);
    try std.testing.expectEqual(@as(u32, 9), back.sheets[0].heights[1].index);
    try std.testing.expectEqual(@as(u32, 1), back.sheets[0].freeze.?.col);
}

test "xlsx: shared formulas given out to their cells" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const sheet =
        \\<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>
        \\<row r="1"><c r="A1"><v>1</v></c><c r="B1"><f t="shared" ref="B1:B3" si="0">A1*2</f><v>2</v></c></row>
        \\<row r="2"><c r="B2"><f t="shared" si="0"/><v>4</v></c></row>
        \\<row r="3"><c r="B3" t="inlineStr"><is><r><t>ri</t></r><r><t>ch</t></r></is></c></row>
        \\</sheetData></worksheet>
    ;
    var arrays: usize = 0;
    const cells = try sheetCells(a, sheet, &.{}, &arrays);
    try std.testing.expectEqual(@as(usize, 4), cells.len);
    try std.testing.expectEqualStrings("A2*2", cells[2].formula);
    try std.testing.expectEqualStrings("rich", cells[3].value.text);
}

test {
    _ = xml;
    _ = formula;
    _ = styles;
    _ = kept;
}
