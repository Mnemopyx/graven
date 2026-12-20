//! A sheet's style (the owner, 2026-12-11): one per sheet, held with its
//! data. Not a fixed struct of typed fields but a free-form list of
//! properties, each a key and a value as text on a target (the whole
//! sheet, columns, rows or a block of cells), recognised by contract:
//! `known` lists the keys Graven reads and how it reads their values
//! (`colour`, `weight`, `alignment`, `count`); a key it does not know is
//! kept, saved and copied like any other, and simply not read (an
//! extension's own, say). Where several properties of a key hold a cell,
//! the most specific level wins: a cell (or block) over a row, a row over
//! a column, a column over the sheet, the sheet over its workbook's style
//! (Mnemopyx, 2026-12-14: facets inherited, each level overriding the
//! one before; live, so a column's change reaches every cell in it
//! without its own). Within a level the last in the list wins.
//!
//! Targets count rows and columns of the whole grid, from 0: row 0 is
//! row 1 (the titles), column 0 is column A (the names), neither special
//! unless styled (the owner, 2026-12-11). They are kept in step as rows
//! and columns are added and removed (`shift`, in the grid's counting).

const std = @import("std");
const colour_ = @import("graven_colour");
const formats = @import("formats.zig");

const Allocator = std.mem.Allocator;

/// The cells a property is on: the block from row `row`, column `col`,
/// `rows` by `cols`; a count of 0 reaches the sheet's end (a whole
/// column is `.{ .col = c, .cols = 1 }`, the whole sheet `.{}`).
pub const Target = struct {
    row: u32 = 0,
    col: u32 = 0,
    rows: u32 = 0,
    cols: u32 = 0,

    pub const sheet: Target = .{};

    pub fn cell(row: usize, col: usize) Target {
        return .{ .row = @intCast(row), .col = @intCast(col), .rows = 1, .cols = 1 };
    }

    fn within(at: u32, start: u32, len: u32) bool {
        return at >= start and (len == 0 or at < start + len);
    }

    pub fn holds(t: Target, row: usize, col: usize) bool {
        return within(@intCast(row), t.row, t.rows) and within(@intCast(col), t.col, t.cols);
    }

    /// Whether every cell `o` reaches, `t` does too.
    pub fn covers(t: Target, o: Target) bool {
        const span = struct {
            fn in(s: u32, l: u32, os: u32, ol: u32) bool {
                if (os < s) return false;
                if (l == 0) return true;
                return ol != 0 and os + ol <= s + l;
            }
        };
        return span.in(t.row, t.rows, o.row, o.rows) and span.in(t.col, t.cols, o.col, o.cols);
    }

    /// `t` after a row (`col` false) or column inserted at `at` (`by` 1)
    /// or removed there (`by` -1); null once it holds no cell.
    /// How specific it is: 4 a cell or block, 3 a whole row (or rows), 2
    /// a whole column, 1 the sheet.
    pub fn level(t: Target) u3 {
        if (t.rows > 0 and t.cols > 0) return 4;
        if (t.rows > 0) return 3;
        if (t.cols > 0) return 2;
        return 1;
    }

    pub fn shifted(t: Target, col: bool, at: usize, by: i2) ?Target {
        var n = t;
        const start = if (col) &n.col else &n.row;
        const len = if (col) &n.cols else &n.rows;
        const a: u32 = @intCast(at);
        if (by > 0) {
            if (a < start.*) start.* += 1 else if (len.* != 0 and a < start.* + len.*) len.* += 1;
        } else {
            if (a < start.*) start.* -= 1 else if (len.* != 0 and a < start.* + len.*) {
                len.* -= 1;
                if (len.* == 0) return null;
            }
        }
        return n;
    }
};

/// One property: `key: value` on `target`.
pub const Prop = struct {
    target: Target = .{},
    key: []const u8,
    value: []const u8,
};

/// How Graven reads a known key's value.
pub const Kind = enum {
    /// A CSS Color 4 colour or a named one (`colour.zig`).
    colour,
    /// `normal` or `bold`.
    weight,
    /// `left`, `centre` (or `center`) or `right`.
    alignment,
    /// A whole number, 0 to 12.
    count,
    /// How a value shows: `general`, `number`, `currency`, `percent` or
    /// `date` (`Format`).
    format,
    /// A size in points (1/72 in), `pt` optional: `72` or `72pt`, more
    /// than 0, at most 2000.
    size,
    /// `yes` or `no`.
    flag,
    /// A format's setting, as its declaration reads it.
    setting,
    /// An outline's line: `none`, `thin`, `medium`, `thick`, `dashed`,
    /// `dotted` or `double` (`Line`).
    line,
};

pub const Known = struct { key: []const u8, kind: Kind, about: []const u8 };

/// The keys Graven reads (the contract). Others are kept, not read.
pub const known = [_]Known{
    .{ .key = "fill", .kind = .colour, .about = "the cell's background" },
    .{ .key = "ink", .kind = .colour, .about = "the cell's text" },
    .{ .key = "weight", .kind = .weight, .about = "the text's weight" },
    .{ .key = "align", .kind = .alignment, .about = "the text's place across the cell" },
    .{ .key = "format", .kind = .format, .about = "how a value shows: general, number, currency, percent, scientific, date, text or colour (formats.json); its settings are keys of their own, format.decimals …" },
    .{ .key = "width", .kind = .size, .about = "a column's width, in points" },
    .{ .key = "height", .kind = .size, .about = "a row's height, in points" },
    .{ .key = "outline.h", .kind = .line, .about = "the horizontal lines between cells: on row n, the line above grid row n (each line once, shared by the cells either side); on a column, every such line across it" },
    .{ .key = "outline.v", .kind = .line, .about = "the vertical lines between cells: on column n, the line left of grid column n; on a row, every such line along it" },
    .{ .key = "freeze", .kind = .flag, .about = "on the first cell that scrolls: the rows above it and the columns left of it stay put (Calc's Freeze Cells)" },
};

/// A format's setting (`format.decimals`): read by the format declared.
const format_setting: Known = .{ .key = "format.*", .kind = .setting, .about = "a setting of the cell's format (formats.json)" };

pub fn knownKey(key: []const u8) ?Known {
    for (known) |k| if (std.mem.eql(u8, k.key, key)) return k;
    if (std.mem.startsWith(u8, key, "format.")) return format_setting;
    return null;
}

pub const Alignment = enum { left, centre, right };

/// Whether `value` reads as key `key`'s contract says (an unknown key's:
/// anything; an empty one, clearing it: any key's).
pub fn accepts(key: []const u8, value: []const u8) bool {
    const k = knownKey(key) orelse return true;
    const v = std.mem.trim(u8, value, " ");
    // Empty: the key cleared, which any key takes.
    if (v.len == 0) return true;
    return switch (k.kind) {
        .colour => colour_.parseNamed(v) != null,
        .weight => readWeight(v) != null,
        .alignment => readAlignment(v) != null,
        .count => readCount(v) != null,
        .format => readFormat(v) != null,
        .size => readSize(v) != null,
        .flag => readFlag(v) != null,
        .setting => true,
        .line => std.meta.stringToEnum(Line, v) != null,
    };
}

/// An outline's line style, in the order the ribbon cycles them.
pub const Line = enum { none, thin, medium, thick, dashed, dotted, double };

fn readFlag(v: []const u8) ?bool {
    if (std.ascii.eqlIgnoreCase(v, "yes") or std.ascii.eqlIgnoreCase(v, "true")) return true;
    if (std.ascii.eqlIgnoreCase(v, "no") or std.ascii.eqlIgnoreCase(v, "false")) return false;
    return null;
}

fn readSize(v: []const u8) ?f32 {
    const t = std.mem.trim(u8, if (std.mem.endsWith(u8, v, "pt")) v[0 .. v.len - 2] else v, " ");
    const x = std.fmt.parseFloat(f32, t) catch return null;
    return if (x > 0 and x <= 2000) x else null;
}

fn readWeight(v: []const u8) ?bool {
    if (std.ascii.eqlIgnoreCase(v, "bold")) return true;
    if (std.ascii.eqlIgnoreCase(v, "normal")) return false;
    return null;
}

fn readAlignment(v: []const u8) ?Alignment {
    if (std.ascii.eqlIgnoreCase(v, "left")) return .left;
    if (std.ascii.eqlIgnoreCase(v, "right")) return .right;
    if (std.ascii.eqlIgnoreCase(v, "centre") or std.ascii.eqlIgnoreCase(v, "center")) return .centre;
    return null;
}

/// How a value shows (the `format` key): the formats `formats.json`
/// declares.
pub const Format = formats.Format;

fn readFormat(v: []const u8) ?Format {
    return formats.byName(v);
}

fn readCount(v: []const u8) ?u8 {
    const n = std.fmt.parseInt(u8, v, 10) catch return null;
    return if (n <= 12) n else null;
}

/// Where a cell's value of a key comes from.
pub const Source = union(enum) {
    /// A property of the sheet's (its target: the cell or block, row,
    /// column or sheet).
    sheet: Target,
    /// The workbook's style.
    workbook,
};

pub const Style = struct {
    props: std.ArrayList(Prop) = .empty,
    /// The workbook's style's properties, under the sheet's own (set at
    /// each sync; not saved with the sheet).
    inherited: []const Prop = &.{},

    pub const _fields = .{ .inherited = .unsaved };

    /// Key `key`'s value on the cell at `row`, `col`: the most specific
    /// property of that key holding it (the last of a level), else the
    /// workbook's; or null.
    pub fn get(s: *const Style, row: usize, col: usize, key: []const u8) ?[]const u8 {
        const k = s.find(row, col, key) orelse return null;
        return k.value;
    }

    /// Where key `key`'s value on the cell at `row`, `col` comes from.
    pub fn source(s: *const Style, row: usize, col: usize, key: []const u8) ?Source {
        const k = s.find(row, col, key) orelse return null;
        return k.from;
    }

    fn find(s: *const Style, row: usize, col: usize, key: []const u8) ?struct { value: []const u8, from: Source } {
        var best: ?Prop = null;
        var best_level: u3 = 0;
        for (s.props.items) |p| {
            if (!std.mem.eql(u8, p.key, key) or !p.target.holds(row, col)) continue;
            const l = p.target.level();
            if (l >= best_level) {
                best = p;
                best_level = l;
            }
        }
        if (best) |p| return .{ .value = p.value, .from = .{ .sheet = p.target } };
        var i = s.inherited.len;
        while (i > 0) {
            i -= 1;
            if (std.mem.eql(u8, s.inherited[i].key, key)) return .{ .value = s.inherited[i].value, .from = .workbook };
        }
        return null;
    }

    /// Sets `key: value` on `target`, last (so it wins); properties of
    /// that key it covers whole are dropped, as nothing shows them any
    /// more. An empty `value` sets nothing: the key is cleared from the
    /// cells `target` covers. `key` and `value` are kept as given.
    pub fn set(s: *Style, al: Allocator, target: Target, key: []const u8, value: []const u8) Allocator.Error!void {
        var i: usize = 0;
        while (i < s.props.items.len) {
            const p = s.props.items[i];
            if (std.mem.eql(u8, p.key, key) and target.covers(p.target)) {
                _ = s.props.orderedRemove(i);
            } else i += 1;
        }
        if (std.mem.trim(u8, value, " ").len > 0) try s.props.append(al, .{ .target = target, .key = key, .value = value });
    }

    /// Targets kept in step with a row (`col` false) or column inserted
    /// at `at` (`by` 1) or removed there (`by` -1).
    pub fn shift(s: *Style, col: bool, at: usize, by: i2) void {
        var i: usize = 0;
        while (i < s.props.items.len) {
            if (s.props.items[i].target.shifted(col, at, by)) |t| {
                s.props.items[i].target = t;
                i += 1;
            } else _ = s.props.orderedRemove(i);
        }
    }

    // Typed reads, by contract: null when unset or not as the contract
    // reads it.

    pub fn colour(s: *const Style, row: usize, col: usize, key: []const u8) ?colour_.Value {
        return colour_.parseNamed(std.mem.trim(u8, s.get(row, col, key) orelse return null, " "));
    }

    pub fn bold(s: *const Style, row: usize, col: usize) bool {
        return readWeight(std.mem.trim(u8, s.get(row, col, "weight") orelse return false, " ")) orelse false;
    }

    pub fn alignment(s: *const Style, row: usize, col: usize) ?Alignment {
        return readAlignment(std.mem.trim(u8, s.get(row, col, "align") orelse return null, " "));
    }

    pub fn format(s: *const Style, row: usize, col: usize) ?Format {
        return readFormat(std.mem.trim(u8, s.get(row, col, "format") orelse return null, " "));
    }

    /// The cell's format with each setting resolved on its own (its
    /// `format.<setting>` key inherited like any other, else the
    /// format's declared default).
    pub fn resolved(s: *const Style, row: usize, col: usize) formats.Resolved {
        const At = struct { s: *const Style, row: usize, col: usize };
        const get_ = struct {
            fn f(at: At, key: []const u8) ?[]const u8 {
                var kb: [64]u8 = undefined;
                const k = std.fmt.bufPrint(&kb, "format.{s}", .{key}) catch return null;
                return at.s.get(at.row, at.col, k);
            }
        }.f;
        return formats.resolve(s.format(row, col) orelse .general, At{ .s = s, .row = row, .col = col }, get_);
    }

    /// Whether the cell's format or any of its settings is set (on it or
    /// inherited).
    pub fn formatted(s: *const Style, row: usize, col: usize) bool {
        if (s.get(row, col, "format") != null) return true;
        for (s.props.items) |p| if (std.mem.startsWith(u8, p.key, "format.") and p.target.holds(row, col)) return true;
        for (s.inherited) |p| if (std.mem.startsWith(u8, p.key, "format")) return true;
        return false;
    }

    /// Column `col`'s width in points, if styled (a `width` property on
    /// the column, or on the sheet).
    pub fn width(s: *const Style, col: usize) ?f32 {
        return readSize(std.mem.trim(u8, s.get(0, col, "width") orelse return null, " "));
    }

    /// The rows and columns frozen (Calc's Freeze Cells): those above
    /// and left of the cell the last `freeze: yes` is on; null if none.
    pub fn freeze(s: *const Style) ?[2]usize {
        var i = s.props.items.len;
        while (i > 0) {
            i -= 1;
            const p = s.props.items[i];
            if (!std.mem.eql(u8, p.key, "freeze")) continue;
            if (!(readFlag(std.mem.trim(u8, p.value, " ")) orelse false)) return null;
            if (p.target.row == 0 and p.target.col == 0) return null;
            return .{ p.target.row, p.target.col };
        }
        return null;
    }

    /// The line between cells (Mnemopyx, 2026-12-14: outlines, each line
    /// stored once): horizontal line `line` (above grid row `line`) under
    /// column `col`, or (`horizontal` false) vertical line `line` (left of
    /// grid column `line`) beside row `row`. Inherited by level like any
    /// key.
    pub fn outline(s: *const Style, horizontal: bool, line: usize, along: usize) Line {
        const v = if (horizontal) s.get(line, along, "outline.h") else s.get(along, line, "outline.v");
        return std.meta.stringToEnum(Line, std.mem.trim(u8, v orelse return .none, " ")) orelse .none;
    }

    /// Whether any outline is set (a quick test before drawing them).
    pub fn hasOutlines(s: *const Style) bool {
        for (s.props.items) |p| if (std.mem.startsWith(u8, p.key, "outline.")) return true;
        for (s.inherited) |p| if (std.mem.startsWith(u8, p.key, "outline.")) return true;
        return false;
    }

    /// Row `row`'s height in points, if styled.
    pub fn height(s: *const Style, row: usize) ?f32 {
        return readSize(std.mem.trim(u8, s.get(row, 0, "height") orelse return null, " "));
    }
};

test "the most specific level wins; the last within a level; the workbook under all" {
    const a = std.testing.allocator;
    var s: Style = .{};
    defer s.props.deinit(a);
    try s.set(a, .{ .row = 2, .rows = 1 }, "fill", "green");
    try s.set(a, .cell(2, 1), "fill", "red");
    try s.set(a, .{ .col = 1, .cols = 1 }, "fill", "blue");
    // Setting the column replaced the cell's own fill (as Excel); set
    // again, the cell wins over both the column and the row, whatever
    // order they came in.
    try s.set(a, .cell(2, 1), "fill", "red");
    try std.testing.expectEqualStrings("blue", s.get(1, 1, "fill").?);
    try std.testing.expectEqualStrings("red", s.get(2, 1, "fill").?);
    try std.testing.expectEqualStrings("green", s.get(2, 3, "fill").?);
    try std.testing.expectEqualStrings("blue", s.get(5, 1, "fill").?);
    const wb = [_]Prop{.{ .key = "format", .value = "currency" }};
    s.inherited = &wb;
    try std.testing.expectEqual(Format.currency, s.format(7, 7).?);
    try std.testing.expectEqual(Source.workbook, s.source(7, 7, "format").?);
    try s.set(a, .{ .col = 1, .cols = 1 }, "format.decimals", "0");
    const r = s.resolved(4, 1);
    try std.testing.expectEqual(Format.currency, r.format);
    try std.testing.expectEqual(@as(u8, 0), r.decimals);
    try std.testing.expectEqual(@as(u8, 2), s.resolved(4, 2).decimals);
}

test "setting a column replaces what its cells held (as Excel), and a cell then overrides it" {
    const a = std.testing.allocator;
    var s: Style = .{};
    defer s.props.deinit(a);
    try s.set(a, .cell(1, 1), "fill", "red");
    try s.set(a, .{ .col = 1, .cols = 1 }, "fill", "blue");
    try std.testing.expectEqualStrings("blue", s.get(1, 1, "fill").?);
    try s.set(a, .cell(1, 1), "fill", "green");
    try std.testing.expectEqualStrings("green", s.get(1, 1, "fill").?);
    try std.testing.expectEqualStrings("blue", s.get(5, 1, "fill").?);
    try s.set(a, .{ .col = 1, .cols = 1 }, "fill", "");
    try std.testing.expect(s.get(1, 1, "fill") == null);
    try s.set(a, .sheet, "x-mine.flag", "on");
    try std.testing.expectEqualStrings("on", s.get(9, 9, "x-mine.flag").?);
    s.shift(false, 0, 1);
    try std.testing.expectEqualStrings("on", s.get(0, 0, "x-mine.flag").?);
}
