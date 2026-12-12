//! Values shown in a number format (`style.Format`) and typed ones read
//! back, as a spreadsheet does (the owner, 2026-12-12: Calc's gaps):
//! `1,234.50`, `$1,234.50`, `12%`, `2026-12-12` (a date is a day count
//! from 1899-12-30, Calc's and Excel's serial).

const std = @import("std");
const Format = @import("style.zig").Format;

/// `x` shown in format `f` with `decimals` figures after the point (null:
/// the format's own: 2 for number and currency, 0 for percent).
pub fn show(buf: []u8, x: f64, f: Format, decimals: ?u8) []const u8 {
    return switch (f) {
        .general => std.fmt.bufPrint(buf, "{d}", .{x}) catch "",
        .number => grouped(buf, "", x, decimals orelse 2, ""),
        .currency => grouped(buf, "$", x, decimals orelse 2, ""),
        .percent => grouped(buf, "", x * 100, decimals orelse 0, "%"),
        .date => date(buf, x),
    };
}

/// `x` with `d` decimals, thousands grouped by commas, `pre` after the
/// sign and `post` after the figures.
fn grouped(buf: []u8, pre: []const u8, x: f64, d: u8, post: []const u8) []const u8 {
    var tmp: [64]u8 = undefined;
    const raw = std.fmt.bufPrint(&tmp, "{[x]d:.[n]}", .{ .x = @abs(x), .n = d }) catch return "";
    const dot = std.mem.indexOfScalar(u8, raw, '.') orelse raw.len;
    var w: std.Io.Writer = .fixed(buf);
    const neg = x < 0 and !std.mem.allEqual(u8, std.mem.trim(u8, raw, "0."), '0');
    if (neg) w.writeByte('-') catch return "";
    w.writeAll(pre) catch return "";
    for (raw[0..dot], 0..) |ch, i| {
        if (i > 0 and (dot - i) % 3 == 0) w.writeByte(',') catch return "";
        w.writeByte(ch) catch return "";
    }
    w.writeAll(raw[dot..]) catch return "";
    w.writeAll(post) catch return "";
    return w.buffered();
}

/// Serial day `x` (from 1899-12-30) as ISO 8601: `2026-12-12`.
fn date(buf: []u8, x: f64) []const u8 {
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
    return std.fmt.bufPrint(buf, "{d:0>4}-{d:0>2}-{d:0>2}", .{ @as(u64, @intCast(@max(0, y))), @as(u64, @intCast(m)), @as(u64, @intCast(d)) }) catch "";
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
    try std.testing.expectEqualStrings("1,234,567.50", show(&b, 1234567.5, .number, null));
    try std.testing.expectEqualStrings("-$1,234.50", show(&b, -1234.5, .currency, null));
    try std.testing.expectEqualStrings("12%", show(&b, 0.12, .percent, null));
    try std.testing.expectEqualStrings("12.5%", show(&b, 0.125, .percent, 1));
    try std.testing.expectEqualStrings("2026-12-12", show(&b, 46368, .date, null));
    try std.testing.expectEqualStrings("1899-12-30", show(&b, 0, .date, null));
}

test "values typed recognised" {
    try std.testing.expectEqual(@as(f64, 0.12), recognise("12%").?.value);
    try std.testing.expectEqual(Format.currency, recognise("$1,234.5").?.format);
    try std.testing.expectEqual(@as(f64, 1234.5), recognise("$1,234.5").?.value);
    try std.testing.expectEqual(@as(f64, 46368), recognise("2026-12-12").?.value);
    try std.testing.expect(recognise("12") == null);
    try std.testing.expect(recognise("K12") == null);
}
