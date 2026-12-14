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
    var out: std.ArrayList(u8) = .empty;
    try out.append(a, '=');
    var x: Lexer = .{ .s = f };
    while (true) {
        const from = x.i;
        const t = x.next() orelse break;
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
/// with. Null when it names what Excel cannot (a row or column by name:
/// `M3.Pitch`): the file then holds its value alone.
pub fn fromGraven(a: Allocator, text: []const u8, sheets: []const []const u8) Allocator.Error!?[]u8 {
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
                    const is_sheet = for (sheets) |s| {
                        if (std.mem.eql(u8, s, head)) break true;
                    } else false;
                    if (!is_sheet or parseRef(w[d + 1 ..]) == null) {
                        out.deinit(a);
                        return null;
                    }
                    try sheetName(a, &out, head);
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
    const back = (try fromGraven(a, "= XLOOKUP(A1, Data.A1:A9, B1:B9) * 1.5", &.{"Data"})).?;
    defer a.free(back);
    try std.testing.expectEqualStrings("_xlfn.XLOOKUP(A1, Data!A1:A9, B1:B9) * 1.5", back);
    try std.testing.expect(try fromGraven(a, "=Mine.M3.Pitch * 2", &.{"Mine"}) == null);
    var q: std.ArrayList(u8) = .empty;
    defer q.deinit(a);
    try sheetName(a, &q, "AB1");
    try std.testing.expectEqualStrings("'AB1'", q.items);
}
