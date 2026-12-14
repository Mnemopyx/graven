//! Formulas as an .xlsx file holds them (no leading `=`, other sheets as
//! `Sheet1!A1` or `'My sheet'!A1`, newer functions as `_xlfn.XLOOKUP`) and
//! as Graven writes them (`=Sheet1.A1`, `=XLOOKUP(…)`): moved for shared
//! formulas, and turned from one into the other. A text dialect only: what
//! a formula means is the calculator's (lib/sheet).

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Ref = struct {
    col: u32,
    row: u32,
    abs_col: bool = false,
    abs_row: bool = false,
};

const Tok = union(enum) {
    /// A sheet's name before `!` (decoded: quotes and doubled quotes gone).
    sheet: []const u8,
    func: []const u8,
    ref: Ref,
    /// Anything else, as written: strings, operators, numbers, names,
    /// error literals, structured references.
    raw: []const u8,
};

const Lexer = struct {
    s: []const u8,
    i: usize = 0,
    /// The decoded name of a quoted sheet (doubled quotes undone).
    buf: [256]u8 = undefined,

    fn word(c: u8) bool {
        return std.ascii.isAlphanumeric(c) or c == '_' or c == '.' or c == '$' or c == '\\' or c >= 0x80;
    }

    fn next(x: *Lexer) ?Tok {
        const s = x.s;
        if (x.i >= s.len) return null;
        const from = x.i;
        const c = s[from];
        if (c == '"') {
            var j = from + 1;
            while (j < s.len) : (j += 1) if (s[j] == '"') {
                if (j + 1 < s.len and s[j + 1] == '"') {
                    j += 1;
                } else break;
            };
            x.i = @min(j + 1, s.len);
            return .{ .raw = s[from..x.i] };
        }
        if (c == '\'') {
            var n: usize = 0;
            var j = from + 1;
            while (j < s.len) : (j += 1) {
                if (s[j] == '\'') {
                    if (j + 1 < s.len and s[j + 1] == '\'') {
                        j += 1;
                    } else break;
                }
                if (n < x.buf.len) {
                    x.buf[n] = s[j];
                    n += 1;
                }
            }
            if (j + 1 < s.len and s[j + 1] == '!') {
                x.i = j + 2;
                return .{ .sheet = x.buf[0..n] };
            }
            x.i = @min(j + 1, s.len);
            return .{ .raw = s[from..x.i] };
        }
        if (c == '[') {
            var depth: usize = 0;
            var j = from;
            while (j < s.len) : (j += 1) {
                if (s[j] == '[') depth += 1;
                if (s[j] == ']') {
                    depth -= 1;
                    if (depth == 0) break;
                }
            }
            x.i = @min(j + 1, s.len);
            return .{ .raw = s[from..x.i] };
        }
        if (c == '#') {
            var j = from + 1;
            while (j < s.len and (std.ascii.isAlphanumeric(s[j]) or s[j] == '/' or s[j] == '!' or s[j] == '?' or s[j] == '_')) : (j += 1) {
                if (s[j] == '!' or s[j] == '?') {
                    j += 1;
                    break;
                }
            }
            x.i = j;
            return .{ .raw = s[from..j] };
        }
        if (!word(c)) {
            x.i = from + 1;
            return .{ .raw = s[from..x.i] };
        }
        var j = from;
        while (j < s.len and word(s[j])) j += 1;
        const w = s[from..j];
        x.i = j;
        if (j < s.len and s[j] == '!') {
            x.i = j + 1;
            return .{ .sheet = w };
        }
        if (j < s.len and s[j] == '(') return .{ .func = w };
        if (parseRef(w)) |r| return .{ .ref = r };
        return .{ .raw = w };
    }
};

/// `A1`, `$B$7`: a cell's address (column letters up to XFD), or null.
pub fn parseRef(w: []const u8) ?Ref {
    var r: Ref = .{ .col = 0, .row = 0 };
    var i: usize = 0;
    if (i < w.len and w[i] == '$') {
        r.abs_col = true;
        i += 1;
    }
    const l0 = i;
    var col: u32 = 0;
    while (i < w.len and std.ascii.isAlphabetic(w[i])) : (i += 1) {
        col = col * 26 + (std.ascii.toUpper(w[i]) - 'A' + 1);
        if (col > 16384) return null;
    }
    if (i == l0) return null;
    if (i < w.len and w[i] == '$') {
        r.abs_row = true;
        i += 1;
    }
    const d0 = i;
    var row: u32 = 0;
    while (i < w.len and std.ascii.isDigit(w[i])) : (i += 1) {
        row = row *| 10 +| (w[i] - '0');
    }
    if (i == d0 or i != w.len or row == 0 or row > 1048576) return null;
    r.col = col - 1;
    r.row = row - 1;
    return r;
}

/// A cell's address as A1 text, `$` where absolute.
pub fn printRef(a: Allocator, out: *std.ArrayList(u8), r: Ref) Allocator.Error!void {
    if (r.abs_col) try out.append(a, '$');
    try letters(a, out, r.col);
    if (r.abs_row) try out.append(a, '$');
    try out.print(a, "{d}", .{r.row + 1});
}

pub fn letters(a: Allocator, out: *std.ArrayList(u8), col: u32) Allocator.Error!void {
    var buf: [8]u8 = undefined;
    var i: usize = buf.len;
    var n: u32 = col + 1;
    while (n > 0) {
        n -= 1;
        i -= 1;
        buf[i] = 'A' + @as(u8, @intCast(n % 26));
        n /= 26;
    }
    try out.appendSlice(a, buf[i..]);
}

/// Formula `f` (the file's dialect) as it reads `dr` rows and `dc`
/// columns away: a shared formula's text for a cell other than the one
/// holding it. Absolute parts stay; one moved off the sheet is `#REF!`.
pub fn shift(a: Allocator, f: []const u8, dr: i64, dc: i64) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    var x: Lexer = .{ .s = f };
    while (true) {
        const from = x.i;
        const t = x.next() orelse break;
        switch (t) {
            .ref => |r| {
                const row = if (r.abs_row) @as(i64, r.row) else @as(i64, r.row) + dr;
                const col = if (r.abs_col) @as(i64, r.col) else @as(i64, r.col) + dc;
                if (row < 0 or col < 0) {
                    try out.appendSlice(a, "#REF!");
                } else try printRef(a, &out, .{ .row = @intCast(row), .col = @intCast(col), .abs_row = r.abs_row, .abs_col = r.abs_col });
            },
            else => try out.appendSlice(a, f[from..x.i]),
        }
    }
    return out.toOwnedSlice(a);
}

/// Excel's prefixes for functions newer than its 2007 file format, which
/// an .xlsx file must carry before them.
const new_functions = [_][]const u8{
    "XLOOKUP",   "XMATCH",  "IFS",     "SWITCH",   "MAXIFS",    "MINIFS",   "CONCAT",  "TEXTJOIN", "IFNA",     "FILTER",
    "SORT",      "SORTBY",  "UNIQUE",  "SEQUENCE", "RANDARRAY", "LET",      "LAMBDA",  "XOR",      "DAYS",     "ISOWEEKNUM",
    "STDEV.S",   "STDEV.P", "VAR.S",   "VAR.P",    "MODE.SNGL", "CEILING.MATH", "FLOOR.MATH", "NORM.DIST", "NORM.INV", "PERCENTILE.INC",
    "PERCENTILE.EXC", "QUARTILE.INC", "QUARTILE.EXC", "RANK.EQ", "RANK.AVG", "AGGREGATE", "TEXTBEFORE", "TEXTAFTER", "TEXTSPLIT", "VSTACK",
    "HSTACK",    "TAKE",    "DROP",    "CHOOSECOLS", "CHOOSEROWS", "TOCOL",  "TOROW",   "WRAPROWS", "WRAPCOLS", "EXPAND",
};

/// Sheet names as the file has them, and as Graven names them.
pub const SheetName = struct { file: []const u8, graven: []const u8 };

/// File formula `f` as Graven writes it: `=` before it, another sheet's
/// name (by `names`; unknown ones as they are) followed by `.` instead of
/// `!`, functions without Excel's `_xlfn.` / `_xlws.` prefixes.
pub fn toGraven(a: Allocator, f: []const u8, names: []const SheetName) Allocator.Error![]u8 {
    return toGravenNamed(a, f, names, null);
}

/// What a file's defined names stand for in Graven's formulas: `alone` a
/// name by itself (a cell or a range), `meet` two names a space joins
/// (Excel's intersection: a named row and a named column give
/// `Sheet.Row.Column`). Null: the name stays as written.
pub const Defined = struct {
    ctx: *const anyopaque,
    alone: *const fn (ctx: *const anyopaque, name: []const u8) ?[]const u8,
    meet: *const fn (ctx: *const anyopaque, x: []const u8, y: []const u8) ?[]const u8,
};

fn isName(w: []const u8) bool {
    if (w.len == 0) return false;
    const c = w[0];
    if (!(std.ascii.isAlphabetic(c) or c == '_' or c == '\\' or c >= 0x80)) return false;
    return !std.ascii.eqlIgnoreCase(w, "TRUE") and !std.ascii.eqlIgnoreCase(w, "FALSE");
}

/// `toGraven`, the file's defined names read through `defined`.
pub fn toGravenNamed(a: Allocator, f: []const u8, names: []const SheetName, defined: ?Defined) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.append(a, '=');
    var x: Lexer = .{ .s = f };
    while (true) {
        const from = x.i;
        const t = x.next() orelse break;
        if (defined) |d| if (t == .raw and isName(t.raw)) {
            // Two names a space joins: their intersection.
            var y = x;
            var spaced = false;
            while (y.i < f.len and f[y.i] == ' ') {
                y.i += 1;
                spaced = true;
            }
            if (spaced) if (y.next()) |u| if (u == .raw and isName(u.raw)) if (d.meet(d.ctx, t.raw, u.raw)) |g| {
                try out.appendSlice(a, g);
                x = y;
                continue;
            };
            if (d.alone(d.ctx, t.raw)) |g| {
                try out.appendSlice(a, g);
                continue;
            }
        };
        switch (t) {
            .sheet => |n| {
                const g = for (names) |nm| {
                    if (std.ascii.eqlIgnoreCase(nm.file, n)) break nm.graven;
                } else n;
                try out.appendSlice(a, g);
                try out.append(a, '.');
            },
            .func => |n| {
                var name = n;
                inline for (.{ "_xlfn.", "_xlws." }) |p| {
                    if (std.ascii.startsWithIgnoreCase(name, p)) name = name[p.len..];
                }
                try out.appendSlice(a, name);
            },
            else => try out.appendSlice(a, f[from..x.i]),
        }
    }
    return out.toOwnedSlice(a);
}

/// Graven formula `text` as an .xlsx file holds it (no `=`, `Sheet!A1`,
/// newer functions prefixed), `sheets` the names a `Name.A1` may start
/// with (`graven`) and the file's names for them (`file`). Null when it names what Excel cannot (a row or column by name:
/// `M3.Pitch`): the file then holds its value alone.
pub fn fromGraven(a: Allocator, text: []const u8, sheets: []const SheetName) Allocator.Error!?[]u8 {
    return fromGravenNamed(a, text, sheets, null);
}

/// How a cell Graven names by row and column (`Mine.M3.Pitch`, `M3.Pitch`)
/// is written in the file (`Mine_M3 Mine_Pitch`, or an address); null:
/// it cannot be, and the formula goes as its value.
pub const Named = struct {
    ctx: *anyopaque,
    f: *const fn (ctx: *anyopaque, word: []const u8) Allocator.Error!?[]const u8,
};

/// `fromGraven`, cells named by row and column written through `named`.
pub fn fromGravenNamed(a: Allocator, text: []const u8, sheets: []const SheetName, named: ?Named) Allocator.Error!?[]u8 {
    var f = std.mem.trim(u8, text, " ");
    if (f.len > 0 and f[0] == '=') f = std.mem.trim(u8, f[1..], " ");
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(a);
    var x: Lexer = .{ .s = f };
    while (true) {
        const from = x.i;
        const t = x.next() orelse break;
        switch (t) {
            .func => |n| {
                for (new_functions) |nf| if (std.ascii.eqlIgnoreCase(nf, n)) {
                    try out.appendSlice(a, "_xlfn.");
                    break;
                };
                try out.appendSlice(a, n);
            },
            .raw => |w| {
                if (w.len > 0 and std.mem.indexOfScalar(u8, w, '.') != null and !std.ascii.isDigit(w[0]) and w[0] != '"' and w[0] != '.') {
                    // `Sheet.B3`: another sheet's cell.
                    const d = std.mem.lastIndexOfScalar(u8, w, '.').?;
                    const head = w[0..d];
                    const file: ?[]const u8 = for (sheets) |s| {
                        if (std.mem.eql(u8, s.graven, head)) break s.file;
                    } else null;
                    if (file == null or parseRef(w[d + 1 ..]) == null) {
                        const g = if (named) |nm| try nm.f(nm.ctx, w) else null;
                        if (g) |gt| {
                            try out.appendSlice(a, gt);
                            continue;
                        }
                        out.deinit(a);
                        return null;
                    }
                    try sheetName(a, &out, file.?);
                    try out.append(a, '!');
                    try out.appendSlice(a, w[d + 1 ..]);
                } else try out.appendSlice(a, w);
            },
            else => try out.appendSlice(a, f[from..x.i]),
        }
    }
    return try out.toOwnedSlice(a);
}

/// A sheet's name as a formula writes it: quoted when it is not a plain
/// word or could be read as an address.
pub fn sheetName(a: Allocator, out: *std.ArrayList(u8), n: []const u8) Allocator.Error!void {
    var plain = n.len > 0 and !std.ascii.isDigit(n[0]) and parseRef(n) == null;
    for (n) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_' or c >= 0x80)) {
        plain = false;
    };
    if (plain) return out.appendSlice(a, n);
    try out.append(a, '\'');
    for (n) |c| {
        if (c == '\'') try out.append(a, '\'');
        try out.append(a, c);
    }
    try out.append(a, '\'');
}

test "xlsx formulas: shifted, to Graven and back" {
    const a = std.testing.allocator;
    const s = try shift(a, "SUM(A1:$B2)+C$3*\"A1\"+'My sheet'!D4", 2, 1);
    defer a.free(s);
    try std.testing.expectEqualStrings("SUM(B3:$B4)+D$3*\"A1\"+'My sheet'!E6", s);
    const up = try shift(a, "A1+B2", -1, 0);
    defer a.free(up);
    try std.testing.expectEqualStrings("#REF!+B1", up);
    const names = [_]SheetName{.{ .file = "My sheet", .graven = "My_sheet" }};
    const g = try toGraven(a, "_xlfn.XLOOKUP(A1,'My sheet'!A1:A9,Data!B1:B9)+IF(#N/A,1,2)", &names);
    defer a.free(g);
    try std.testing.expectEqualStrings("=XLOOKUP(A1,My_sheet.A1:A9,Data.B1:B9)+IF(#N/A,1,2)", g);
    const back = (try fromGraven(a, "= XLOOKUP(A1, Data.A1:A9, My_sheet.B1:B9) * 1.5", &.{ .{ .file = "Data", .graven = "Data" }, names[0] })).?;
    defer a.free(back);
    try std.testing.expectEqualStrings("_xlfn.XLOOKUP(A1, Data!A1:A9, 'My sheet'!B1:B9) * 1.5", back);
    try std.testing.expect(try fromGraven(a, "=Mine.M3.Pitch * 2", &.{.{ .file = "Mine", .graven = "Mine" }}) == null);
    var q: std.ArrayList(u8) = .empty;
    defer q.deinit(a);
    try sheetName(a, &q, "AB1");
    try std.testing.expectEqualStrings("'AB1'", q.items);
}

/// A defined name's text as one area of one sheet: `Costs!$B$2:$B$9`,
/// `'My sheet'!$C$4` (the sheet's name decoded, in `a`).
pub const Area = struct { sheet: []const u8, row: u32, col: u32, rows: u32, cols: u32 };

pub fn parseArea(a: Allocator, text: []const u8) Allocator.Error!?Area {
    var x: Lexer = .{ .s = std.mem.trim(u8, text, " ") };
    const sh = switch (x.next() orelse return null) {
        .sheet => |n| try a.dupe(u8, n),
        else => return null,
    };
    const r0 = switch (x.next() orelse return null) {
        .ref => |r| r,
        else => return null,
    };
    var r1 = r0;
    if (x.next()) |t| {
        if (t != .raw or !std.mem.eql(u8, t.raw, ":")) return null;
        r1 = switch (x.next() orelse return null) {
            .ref => |r| r,
            else => return null,
        };
        if (x.next() != null) return null;
    }
    const top = @min(r0.row, r1.row);
    const left = @min(r0.col, r1.col);
    return .{ .sheet = sh, .row = top, .col = left, .rows = @max(r0.row, r1.row) - top + 1, .cols = @max(r0.col, r1.col) - left + 1 };
}

test "xlsx formulas: defined names, an intersection, an area" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const D = struct {
        fn alone(_: *const anyopaque, n: []const u8) ?[]const u8 {
            return if (std.mem.eql(u8, n, "Rate")) "Costs.B1" else null;
        }
        fn meet(_: *const anyopaque, p: []const u8, q: []const u8) ?[]const u8 {
            return if (std.mem.eql(u8, p, "Costs_M3") and std.mem.eql(u8, q, "Costs_Pitch")) "Costs.M3.Pitch" else null;
        }
    };
    const g = try toGravenNamed(a, "Costs_M3 Costs_Pitch*Rate+SUM(A1 B2)", &.{}, .{ .ctx = undefined, .alone = D.alone, .meet = D.meet });
    try std.testing.expectEqualStrings("=Costs.M3.Pitch*Costs.B1+SUM(A1 B2)", g);
    const ar = (try parseArea(a, "'My sheet'!$C$4:$C$9")).?;
    try std.testing.expectEqualStrings("My sheet", ar.sheet);
    try std.testing.expectEqual(Area{ .sheet = ar.sheet, .row = 3, .col = 2, .rows = 6, .cols = 1 }, ar);
    try std.testing.expect(try parseArea(a, "Costs!$A$1+1") == null);
}
