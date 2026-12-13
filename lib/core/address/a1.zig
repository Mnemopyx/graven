//! A1 addressing (Mnemopyx, 2026-12-13: "column-letter, row-number
//! addressing is just one way to address position. Native grid addressing
//! should be 0-based indices."): the text form of a place, as spreadsheets
//! write it, read into and printed from 0-based (row, column) indices.
//! `$` marks a part kept when a formula is copied. Nothing here knows of
//! grids, IDs or sheets: a caller resolves the indices.
//!
//!     A1  $A$1  A$1         a cell (row 0, column 0)
//!     B:D  $B:$D            columns 1 to 3
//!     3:5                   rows 2 to 4

const std = @import("std");
const Allocator = std.mem.Allocator;

/// Rows or columns.
pub const Dir = enum { rows, cols };

pub const Addr = struct { row: u32, col: u32, abs_col: bool, abs_row: bool, end: usize };

/// `$A$1`-style at `s[i..]`, not followed by more of a name.
pub fn address(s: []const u8, i_in: usize) ?Addr {
    var i = i_in;
    const abs_col = i < s.len and s[i] == '$';
    if (abs_col) i += 1;
    const c0 = i;
    var col: u64 = 0;
    while (i < s.len and std.ascii.isUpper(s[i]) and i - c0 < 4) : (i += 1) col = col * 26 + (s[i] - 'A' + 1);
    if (i == c0) return null;
    const abs_row = i < s.len and s[i] == '$';
    if (abs_row) i += 1;
    const r0 = i;
    var row: u64 = 0;
    while (i < s.len and std.ascii.isDigit(s[i]) and i - r0 < 9) : (i += 1) row = row * 10 + (s[i] - '0');
    if (i == r0 or row == 0) return null;
    if (i < s.len and (std.ascii.isAlphanumeric(s[i]) or s[i] == '_' or s[i] == '.' or s[i] == '(')) return null;
    return .{ .row = @intCast(row - 1), .col = @intCast(col - 1), .abs_col = abs_col, .abs_row = abs_row, .end = i };
}

pub const Tracks = struct { a: u32, z: u32, abs_a: bool, abs_z: bool, end: usize };

/// `B:D` (columns) or `3:5` (rows), `$` allowed before each end; 1-based.
pub fn tracks(s: []const u8, i_in: usize, which: Dir) ?Tracks {
    var i = i_in;
    var ends: [2]u32 = undefined;
    var abs: [2]bool = undefined;
    for (0..2) |k| {
        if (k == 1) {
            if (i >= s.len or s[i] != ':') return null;
            i += 1;
        }
        abs[k] = i < s.len and s[i] == '$';
        if (abs[k]) i += 1;
        const st = i;
        var v: u64 = 0;
        if (which == .cols) {
            while (i < s.len and std.ascii.isUpper(s[i]) and i - st < 4) : (i += 1) v = v * 26 + (s[i] - 'A' + 1);
        } else {
            while (i < s.len and std.ascii.isDigit(s[i]) and i - st < 9) : (i += 1) v = v * 10 + (s[i] - '0');
        }
        if (i == st or v == 0) return null;
        ends[k] = @intCast(v);
    }
    if (i < s.len and (std.ascii.isAlphanumeric(s[i]) or s[i] == '_' or s[i] == '.')) return null;
    return .{ .a = ends[0], .z = ends[1], .abs_a = abs[0], .abs_z = abs[1], .end = i };
}

pub fn letters(col: u32, out: *std.ArrayList(u8), gpa: Allocator) Allocator.Error!void {
    var buf: [8]u8 = undefined;
    var n: usize = 0;
    var c = col + 1;
    while (c > 0) : (c = (c - 1) / 26) {
        buf[n] = @intCast('A' + (c - 1) % 26);
        n += 1;
    }
    while (n > 0) {
        n -= 1;
        try out.append(gpa, buf[n]);
    }
}

pub fn printCell(p: [2]u32, abs_col: bool, abs_row: bool, out: *std.ArrayList(u8), gpa: Allocator) Allocator.Error!void {
    if (abs_col) try out.append(gpa, '$');
    try letters(p[1], out, gpa);
    if (abs_row) try out.append(gpa, '$');
    try out.print(gpa, "{d}", .{p[0] + 1});
}


test "a1: addresses read and printed" {
    const ga = std.testing.allocator;
    const a = address("$C$12+1", 0).?;
    try std.testing.expectEqual(@as(u32, 11), a.row);
    try std.testing.expectEqual(@as(u32, 2), a.col);
    try std.testing.expect(a.abs_col and a.abs_row);
    try std.testing.expectEqual(@as(usize, 5), a.end);
    try std.testing.expectEqual(@as(?Addr, null), address("A1B", 0));
    const t = tracks("B:$AA", 0, .cols).?;
    try std.testing.expectEqual(@as(u32, 2), t.a);
    try std.testing.expectEqual(@as(u32, 27), t.z);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(ga);
    try printCell(.{ 11, 27 }, true, false, &out, ga);
    try std.testing.expectEqualStrings("$AB12", out.items);
}
