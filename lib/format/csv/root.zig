//! Tables read from CSV (and tab- or semicolon-separated text).
//! (lib/format, docs/source-layout.md.)

const core = @import("graven_core");

pub const info: core.FormatInfo = .{
    .id = "csv",
    .name = "CSV table",
    .description = "Rows of fields separated by commas (or tabs or semicolons): tables read into sheets.",
    .extensions = &.{ ".csv", ".tsv", ".txt" },
    .media_type = "text/csv",
    .reads = true,
    .writes = true,
};


const std = @import("std");
const Allocator = std.mem.Allocator;

/// A table read from CSV: its rows, each its fields, in `a`.
pub const Table = struct {
    rows: []const []const []const u8,
};

/// The table in `bytes`: comma-separated (RFC 4180: a field in double
/// quotes may hold the separator, line breaks and doubled quotes), or
/// tab- or semicolon-separated when the first line holds more of those
/// than commas outside quotes. A byte-order mark is dropped; text that is
/// not UTF-8 is read as Latin-1. Blank lines are skipped. In `a`.
pub fn parseTable(a: Allocator, bytes: []const u8) Allocator.Error!Table {
    var text = bytes;
    if (std.mem.startsWith(u8, text, "\xEF\xBB\xBF")) text = text[3..];
    if (!std.unicode.utf8ValidateSlice(text)) {
        var out: std.ArrayList(u8) = .empty;
        for (text) |c| {
            var b: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(c, &b) catch unreachable;
            try out.appendSlice(a, b[0..n]);
        }
        text = out.items;
    }
    // The separator: the first line's commonest outside quotes.
    var counts: [3]usize = .{ 0, 0, 0 };
    {
        var quoted = false;
        for (text) |c| {
            if (c == '"') quoted = !quoted;
            if (quoted) continue;
            if (c == '\n' or c == '\r') break;
            switch (c) {
                ',' => counts[0] += 1,
                '\t' => counts[1] += 1,
                ';' => counts[2] += 1,
                else => {},
            }
        }
    }
    const sep: u8 = if (counts[1] > counts[0] and counts[1] >= counts[2]) '\t' else if (counts[2] > counts[0]) ';' else ',';
    var rows: std.ArrayList([]const []const u8) = .empty;
    var fields: std.ArrayList([]const u8) = .empty;
    var field: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    var quoted = false;
    var was_quoted = false;
    while (i < text.len) : (i += 1) {
        const c = text[i];
        if (quoted) {
            if (c == '"') {
                if (i + 1 < text.len and text[i + 1] == '"') {
                    try field.append(a, '"');
                    i += 1;
                } else quoted = false;
            } else try field.append(a, c);
            continue;
        }
        if (c == '"' and field.items.len == 0 and !was_quoted) {
            quoted = true;
            was_quoted = true;
        } else if (c == sep) {
            try fields.append(a, try field.toOwnedSlice(a));
            was_quoted = false;
        } else if (c == '\n' or c == '\r') {
            if (c == '\r' and i + 1 < text.len and text[i + 1] == '\n') i += 1;
            try fields.append(a, try field.toOwnedSlice(a));
            was_quoted = false;
            if (!blank(fields.items)) try rows.append(a, try fields.toOwnedSlice(a)) else fields.clearRetainingCapacity();
        } else try field.append(a, c);
    }
    if (field.items.len > 0 or fields.items.len > 0) {
        try fields.append(a, try field.toOwnedSlice(a));
        if (!blank(fields.items)) try rows.append(a, try fields.toOwnedSlice(a));
    }
    return .{ .rows = rows.items };
}

fn blank(fields: []const []const u8) bool {
    for (fields) |f| if (std.mem.trim(u8, f, " ").len > 0) return false;
    return true;
}
