//! Values shown in a number format (`style.Format`) and typed ones read
//! back, as a spreadsheet does (the owner, 2026-12-12: Calc's gaps):
//! `1,234.50`, `$1,234.50`, `12%`, `2026-12-12` (a date is a day count
//! from 1899-12-30, Calc's and Excel's serial).

const std = @import("std");
const formats = @import("formats.zig");
const Format = formats.Format;
const Resolved = formats.Resolved;

/// `x` shown in format `r` (its settings resolved).
pub fn show(buf: []u8, x: f64, r: Resolved) []const u8 {
    return switch (r.format) {
        .general, .text, .colour => std.fmt.bufPrint(buf, "{d}", .{x}) catch "",
        .number => signed(buf, x, "", r.decimals, "", r.thousands, r.negatives),
        .currency => if (r.symbol_after and r.symbol.len > 0) blk: {
            var pb: [16]u8 = undefined;
            const post = std.fmt.bufPrint(&pb, "\u{a0}{s}", .{r.symbol}) catch "";
            break :blk signed(buf, x, "", r.decimals, post, true, r.negatives);
        } else signed(buf, x, r.symbol, r.decimals, "", true, r.negatives),
        .percent => signed(buf, x * 100, "", r.decimals, "%", false, .minus),
        .scientific => scientific(buf, x, r.decimals),
        .date => date(buf, x, r.pattern),
    };
}

/// The older call: a format with its own defaults, `decimals` over them.
pub fn showSimple(buf: []u8, x: f64, f: Format, decimals: ?u8) []const u8 {
    const none = struct {
        fn g(_: void, _: []const u8) ?[]const u8 {
            return null;
        }
    }.g;
    var r = formats.resolve(f, {}, none);
    if (decimals) |d| r.decimals = d;
    return show(buf, x, r);
}

fn signed(buf: []u8, x: f64, pre: []const u8, d: u8, post: []const u8, group: bool, neg: formats.Negatives) []const u8 {
    if (neg == .parentheses and x < 0) {
        var tmp: [80]u8 = undefined;
        const inner = grouped(&tmp, pre, -x, d, post, group);
        return std.fmt.bufPrint(buf, "({s})", .{inner}) catch "";
    }
    return grouped(buf, pre, x, d, post, group);
}

fn scientific(buf: []u8, x: f64, d: u8) []const u8 {
    if (x == 0 or !std.math.isFinite(x)) return std.fmt.bufPrint(buf, "{[x]d:.[n]}E+00", .{ .x = x, .n = d }) catch "";
    var e: i32 = @intFromFloat(@floor(std.math.log10(@abs(x))));
    var m = x / std.math.pow(f64, 10, @floatFromInt(e));
    // Rounding may carry the mantissa to 10.
    const scale = std.math.pow(f64, 10, @floatFromInt(d));
    if (@abs(@round(m * scale) / scale) >= 10) {
        m /= 10;
        e += 1;
    }
    return std.fmt.bufPrint(buf, "{[m]d:.[n]}E{[s]s}{[e]d:0>2}", .{ .m = m, .n = d, .s = if (e < 0) "-" else "+", .e = @abs(e) }) catch "";
}

/// `x` with `d` decimals, thousands grouped by commas (when `group`),
/// `pre` after the sign and `post` after the figures.
fn grouped(buf: []u8, pre: []const u8, x: f64, d: u8, post: []const u8, group: bool) []const u8 {
    var tmp: [64]u8 = undefined;
    const raw = std.fmt.bufPrint(&tmp, "{[x]d:.[n]}", .{ .x = @abs(x), .n = d }) catch return "";
    const dot = std.mem.indexOfScalar(u8, raw, '.') orelse raw.len;
    var w: std.Io.Writer = .fixed(buf);
    const neg = x < 0 and !std.mem.allEqual(u8, std.mem.trim(u8, raw, "0."), '0');
    if (neg) w.writeByte('-') catch return "";
    w.writeAll(pre) catch return "";
    for (raw[0..dot], 0..) |ch, i| {
        if (group and i > 0 and (dot - i) % 3 == 0) w.writeByte(',') catch return "";
        w.writeByte(ch) catch return "";
    }
    w.writeAll(raw[dot..]) catch return "";
    w.writeAll(post) catch return "";
    return w.buffered();
}

const months = [_][]const u8{ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" };

/// Serial day `x` (from 1899-12-30) as a date: ISO 8601 (`2026-12-12`),
/// US (`12/12/2026`), day first (`12/12/2026`) or long (`12 Dec 2026`).
fn date(buf: []u8, x: f64, pattern: formats.DatePattern) []const u8 {
    const days: i64 = @intFromFloat(@floor(x));
    // Days from 1970-01-01 (serial 25569), to a civil date.
    const z = days - 25569 + 719468;
    const era = @divFloor(z, 146097);
    const doe = z - era * 146097;
    const yoe = @divFloor(doe - @divFloor(doe, 1460) + @divFloor(doe, 36524) - @divFloor(doe, 146096), 365);
    const doy = doe - (365 * yoe + @divFloor(yoe, 4) - @divFloor(yoe, 100));
    const mp = @divFloor(5 * doy + 2, 153);
    const d = doy - @divFloor(153 * mp + 2, 5) + 1;
    const m = if (mp < 10) mp + 3 else mp - 9;
    const y = yoe + era * 400 + @as(i64, if (m <= 2) 1 else 0);
    const yy: u64 = @intCast(@max(0, y));
    const mm: u64 = @intCast(m);
    const dd: u64 = @intCast(d);
    return switch (pattern) {
        .iso => std.fmt.bufPrint(buf, "{d:0>4}-{d:0>2}-{d:0>2}", .{ yy, mm, dd }),
        .us => std.fmt.bufPrint(buf, "{d}/{d}/{d:0>4}", .{ mm, dd, yy }),
        .eu => std.fmt.bufPrint(buf, "{d}/{d}/{d:0>4}", .{ dd, mm, yy }),
        .long => std.fmt.bufPrint(buf, "{d} {s} {d:0>4}", .{ dd, months[mm - 1], yy }),
    } catch "";
}

/// Serial day of civil date `y`-`m`-`d`.
fn serial(y: i64, m: i64, d: i64) i64 {
    const yy = if (m <= 2) y - 1 else y;
    const era = @divFloor(yy, 400);
    const yoe = yy - era * 400;
    const mp = if (m > 2) m - 3 else m + 9;
    const doy = @divFloor(153 * mp + 2, 5) + d - 1;
    const doe = yoe * 365 + @divFloor(yoe, 4) - @divFloor(yoe, 100) + doy;
    return era * 146097 + doe - 719468 + 25569;
}

/// A value typed as a spreadsheet reads it: `12%` (0.12, percent),
/// `$1,234.5` (currency), `1,234.5` (number), `2026-12-12` (a date);
/// null for anything else (plain numbers too: they need no format).
pub fn recognise(text: []const u8) ?struct { value: f64, format: Format } {
    var t = std.mem.trim(u8, text, " ");
    if (t.len == 0) return null;
    // A date: yyyy-mm-dd.
    if (t.len == 10 and t[4] == '-' and t[7] == '-') {
        const y = std.fmt.parseInt(i64, t[0..4], 10) catch return null;
        const m = std.fmt.parseInt(i64, t[5..7], 10) catch return null;
        const d = std.fmt.parseInt(i64, t[8..10], 10) catch return null;
        if (m < 1 or m > 12 or d < 1 or d > 31) return null;
        return .{ .value = @floatFromInt(serial(y, m, d)), .format = .date };
    }
    var neg = false;
    if (t[0] == '-') {
        neg = true;
        t = t[1..];
    }
    var f: Format = .number;
    if (t.len > 0 and t[0] == '$') {
        f = .currency;
        t = t[1..];
    }
    if (t.len > 0 and t[t.len - 1] == '%' and f == .number) {
        f = .percent;
        t = t[0 .. t.len - 1];
    }
    var buf: [64]u8 = undefined;
    if (t.len == 0 or t.len > buf.len) return null;
    var n: usize = 0;
    var commas = false;
    for (t) |ch| if (ch == ',') {
        commas = true;
    } else {
        buf[n] = ch;
        n += 1;
    };
    if (f == .number and !commas) return null;
    var x = std.fmt.parseFloat(f64, buf[0..n]) catch return null;
    if (f == .percent) x /= 100;
    return .{ .value = if (neg) -x else x, .format = f };
}

test "values shown in formats" {
    var b: [64]u8 = undefined;
    try std.testing.expectEqualStrings("1,234,567.50", showSimple(&b, 1234567.5, .number, null));
    try std.testing.expectEqualStrings("-$1,234.50", showSimple(&b, -1234.5, .currency, null));
    try std.testing.expectEqualStrings("12%", showSimple(&b, 0.12, .percent, null));
    try std.testing.expectEqualStrings("12.5%", showSimple(&b, 0.125, .percent, 1));
    try std.testing.expectEqualStrings("2026-12-12", showSimple(&b, 46368, .date, null));
    try std.testing.expectEqualStrings("1899-12-30", showSimple(&b, 0, .date, null));
    try std.testing.expectEqualStrings("(€1,234.5)", show(&b, -1234.5, .{ .format = .currency, .symbol = "€", .decimals = 1, .negatives = .parentheses }));
    try std.testing.expectEqualStrings("1234.00", show(&b, 1234, .{ .format = .number, .thousands = false }));
    try std.testing.expectEqualStrings("1.23E+04", show(&b, 12345, .{ .format = .scientific }));
    try std.testing.expectEqualStrings("12 Dec 2026", show(&b, 46368, .{ .format = .date, .pattern = .long }));
    try std.testing.expectEqualStrings("12/14/2026", show(&b, 46370, .{ .format = .date, .pattern = .us }));
}

test "values typed recognised" {
    try std.testing.expectEqual(@as(f64, 0.12), recognise("12%").?.value);
    try std.testing.expectEqual(Format.currency, recognise("$1,234.5").?.format);
    try std.testing.expectEqual(@as(f64, 1234.5), recognise("$1,234.5").?.value);
    try std.testing.expectEqual(@as(f64, 46368), recognise("2026-12-12").?.value);
    try std.testing.expect(recognise("12") == null);
    try std.testing.expect(recognise("K12") == null);
}
