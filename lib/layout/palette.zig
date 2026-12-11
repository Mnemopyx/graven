//! Colour palettes read from other programs' files, to become colour
//! catalogues (blueprint "Named colours for ink and fills", stage 5: the
//! user's own catalogues; a RAL or Pantone file the user owns, a filament
//! maker's colours, a house palette).
//!
//! Read: Adobe Swatch Exchange (`.ase`: RGB, Lab and Gray swatches; CMYK
//! ones are left out and counted, since turning ink percentages into a
//! colour needs the press's profile), GIMP and Inkscape palettes (`.gpl`),
//! and tables (CSV, tab- or semicolon-separated): a name column, then a
//! column whose cells are colours in CSS notation (`#rrggbb`, `rgb()`,
//! `lab()`), or three columns of red, green and blue 0–255.
//!
//! What is read becomes CSV in Graven's catalogue form (`toCsv`: "Name,
//! Colour [colour]"), which `Model.addColourSheet` takes, so the document
//! holds the catalogue whole and its log replays without the file.

const std = @import("std");
const colour = @import("graven_colour");
const art = @import("art.zig");
const import = @import("import.zig");
const Allocator = std.mem.Allocator;

pub const Entry = struct { name: []const u8, value: colour.Value };

pub const Palette = struct {
    /// The palette's own name, when the file gives one.
    name: []const u8 = "",
    entries: []const Entry,
    /// Swatches left out: CMYK, spot colours with no colour value, rows
    /// with no colour.
    skipped: usize = 0,
};

pub const Error = error{ NotAPalette, OutOfMemory };

/// Reads `bytes` as whichever palette format they are. Names and values
/// live in `a`.
pub fn read(a: Allocator, bytes: []const u8) Error!Palette {
    if (std.mem.startsWith(u8, bytes, "ASEF")) return readAse(a, bytes);
    if (std.mem.startsWith(u8, std.mem.trimStart(u8, bytes, "\xef\xbb\xbf \t\r\n"), "GIMP Palette")) return readGpl(a, bytes);
    return readTable(a, bytes);
}

fn readAse(a: Allocator, d: []const u8) Error!Palette {
    var r = Reader{ .d = d, .i = 4 };
    _ = r.int(u16) orelse return error.NotAPalette;
    _ = r.int(u16) orelse return error.NotAPalette;
    const blocks = r.int(u32) orelse return error.NotAPalette;
    var out: std.ArrayList(Entry) = .empty;
    var skipped: usize = 0;
    var group: []const u8 = "";
    var k: u32 = 0;
    while (k < blocks) : (k += 1) {
        const kind = r.int(u16) orelse break;
        const len = r.int(u32) orelse break;
        if (r.i + len > d.len) break;
        var b = Reader{ .d = d[0 .. r.i + len], .i = r.i };
        r.i += len;
        switch (kind) {
            0xc001 => group = (try b.utf16(a)) orelse "",
            0xc002 => group = "",
            0x0001 => {
                const name = (try b.utf16(a)) orelse "";
                const model = b.bytes(4) orelse continue;
                const v: ?colour.Value = if (std.mem.eql(u8, model, "RGB ")) rgb: {
                    var c: [3]u8 = undefined;
                    for (&c) |*x| x.* = unit(b.float() orelse break :rgb null);
                    break :rgb .{ .srgb = .{ .r = c[0], .g = c[1], .b = c[2] } };
                } else if (std.mem.eql(u8, model, "LAB ")) lab: {
                    const l = b.float() orelse break :lab null;
                    const aa = b.float() orelse break :lab null;
                    const bb = b.float() orelse break :lab null;
                    break :lab .{ .lab = .{ .l = l * 100, .a = aa, .b = bb } };
                } else if (std.mem.eql(u8, model, "Gray")) gray: {
                    const g = unit(b.float() orelse break :gray null);
                    break :gray .{ .srgb = .{ .r = g, .g = g, .b = g } };
                } else null;
                if (v) |value| {
                    const full = if (group.len > 0 and name.len == 0) group else name;
                    try out.append(a, .{ .name = if (full.len > 0) full else try std.fmt.allocPrint(a, "Swatch {d}", .{out.items.len + 1}), .value = value });
                } else skipped += 1;
            },
            else => {},
        }
    }
    if (out.items.len == 0 and skipped == 0) return error.NotAPalette;
    return .{ .entries = out.items, .skipped = skipped };
}

fn unit(x: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(x, 0, 1) * 255));
}

const Reader = struct {
    d: []const u8,
    i: usize,

    fn bytes(r: *Reader, n: usize) ?[]const u8 {
        if (r.i + n > r.d.len) return null;
        defer r.i += n;
        return r.d[r.i .. r.i + n];
    }

    fn int(r: *Reader, comptime T: type) ?T {
        const b = r.bytes(@sizeOf(T)) orelse return null;
        return std.mem.readInt(T, b[0..@sizeOf(T)], .big);
    }

    fn float(r: *Reader) ?f32 {
        return @bitCast(r.int(u32) orelse return null);
    }

    /// A length (in UTF-16 units, its terminating zero counted) and the
    /// text, as UTF-8.
    fn utf16(r: *Reader, a: Allocator) Allocator.Error!?[]const u8 {
        const n = r.int(u16) orelse return null;
        var out: std.ArrayList(u8) = .empty;
        var k: u16 = 0;
        while (k < n) : (k += 1) {
            const u = r.int(u16) orelse return null;
            if (u == 0) continue;
            var buf: [4]u8 = undefined;
            const cp: u21 = if (u >= 0xd800 and u < 0xe000) 0xfffd else u;
            const len = std.unicode.utf8Encode(cp, &buf) catch continue;
            try out.appendSlice(a, buf[0..len]);
        }
        return std.mem.trim(u8, out.items, " ");
    }
};

fn readGpl(a: Allocator, bytes: []const u8) Error!Palette {
    var out: std.ArrayList(Entry) = .empty;
    var name: []const u8 = "";
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    _ = lines.next(); // "GIMP Palette"
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        if (std.mem.startsWith(u8, line, "Name:")) {
            name = try a.dupe(u8, std.mem.trim(u8, line[5..], " \t"));
            continue;
        }
        if (std.mem.startsWith(u8, line, "Columns:")) continue;
        var it = std.mem.tokenizeAny(u8, line, " \t");
        var c: [3]u8 = undefined;
        var ok = true;
        for (&c) |*x| x.* = std.fmt.parseInt(u8, it.next() orelse "", 10) catch blk: {
            ok = false;
            break :blk 0;
        };
        if (!ok) continue;
        const rest = std.mem.trim(u8, it.rest(), " \t");
        const v: colour.Value = .{ .srgb = .{ .r = c[0], .g = c[1], .b = c[2] } };
        var hb: [8]u8 = undefined;
        try out.append(a, .{ .name = try a.dupe(u8, if (rest.len > 0) rest else v.format(&hb)), .value = v });
    }
    if (out.items.len == 0) return error.NotAPalette;
    return .{ .name = name, .entries = out.items };
}

fn readTable(a: Allocator, bytes: []const u8) Error!Palette {
    const t = import.parseTable(a, bytes) catch return error.NotAPalette;
    if (t.rows.len == 0) return error.NotAPalette;
    // Which column holds colours: the first (after the name) whose cells,
    // in most rows, read as one; else three columns of 0–255.
    const width = blk: {
        var w: usize = 0;
        for (t.rows) |r| w = @max(w, r.len);
        break :blk w;
    };
    const Pick = union(enum) { text: usize, rgb: usize };
    var pick: ?Pick = null;
    for (1..width) |c| {
        var good: usize = 0;
        for (t.rows) |r| if (c < r.len and colour.parse(r[c]) != null) {
            good += 1;
        };
        if (good * 2 >= t.rows.len and good > 0) {
            pick = .{ .text = c };
            break;
        }
    }
    if (pick == null and width >= 4) for (1..width - 2) |c| {
        var good: usize = 0;
        for (t.rows) |r| if (rgbAt(r, c) != null) {
            good += 1;
        };
        if (good * 2 >= t.rows.len and good > 0) {
            pick = .{ .rgb = c };
            break;
        }
    };
    const p = pick orelse return error.NotAPalette;
    var out: std.ArrayList(Entry) = .empty;
    var skipped: usize = 0;
    for (t.rows) |r| {
        const v: ?colour.Value = switch (p) {
            .text => |c| if (c < r.len) colour.parse(r[c]) else null,
            .rgb => |c| if (rgbAt(r, c)) |rgb| .{ .srgb = rgb } else null,
        };
        const name = std.mem.trim(u8, if (r.len > 0) r[0] else "", " ");
        // A header row (its colour cell a title) is not a colour.
        if (v == null or name.len == 0) {
            if (out.items.len > 0 or v != null) skipped += 1;
            continue;
        }
        try out.append(a, .{ .name = try a.dupe(u8, name), .value = v.? });
    }
    if (out.items.len == 0) return error.NotAPalette;
    return .{ .entries = out.items, .skipped = skipped };
}

fn rgbAt(r: []const []const u8, c: usize) ?art.Color {
    if (c + 2 >= r.len) return null;
    var v: [3]u8 = undefined;
    for (0..3) |k| v[k] = std.fmt.parseInt(u8, std.mem.trim(u8, r[c + k], " "), 10) catch return null;
    return .{ .r = v[0], .g = v[1], .b = v[2] };
}

/// The palette as a catalogue's CSV: "Name,Colour [colour]", then a row
/// per entry; a name taken twice keeps its first colour.
pub fn toCsv(a: Allocator, p: Palette) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "Name,Colour [colour]\n");
    for (p.entries, 0..) |e, i| {
        const dup = for (p.entries[0..i]) |o| {
            if (colour.sameName(o.name, e.name)) break true;
        } else false;
        if (dup) continue;
        try out.append(a, '"');
        for (e.name) |ch| {
            if (ch == '"') try out.append(a, '"');
            if (ch == '\n' or ch == '\r') continue;
            try out.append(a, ch);
        }
        try out.append(a, '"');
        try out.append(a, ',');
        var buf: [48]u8 = undefined;
        try out.appendSlice(a, e.value.format(&buf));
        try out.append(a, '\n');
    }
    return out.items;
}

const testing = std.testing;

test "a GIMP palette: its name, colours and their names" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const p = try read(arena.allocator(), "GIMP Palette\nName: Filaments\nColumns: 4\n# comment\n255 128   0\tGalaxy Orange\n  0   0   0\n");
    try testing.expectEqualStrings("Filaments", p.name);
    try testing.expectEqual(@as(usize, 2), p.entries.len);
    try testing.expectEqualStrings("Galaxy Orange", p.entries[0].name);
    try testing.expectEqual(@as(u8, 128), p.entries[0].value.srgb.g);
    try testing.expectEqualStrings("#000000", p.entries[1].name);
}

test "tables: a colour column in CSS notation, or red, green and blue columns" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const p = try read(a, "Name,Code,Value\nSignal yellow,1003,lab(70.2 9.1 77.6)\nJet black,9005,#0e0e10\n");
    try testing.expectEqual(@as(usize, 2), p.entries.len);
    try testing.expect(!p.entries[0].value.additive());
    const q = try read(a, "name;r;g;b\nSky;135;206;235\n");
    try testing.expectEqual(@as(u8, 206), q.entries[0].value.srgb.g);
    try testing.expectError(error.NotAPalette, read(a, "a,b\nc,d\n"));
}

test "an Adobe swatch exchange file: RGB, Lab and Gray kept, CMYK counted out" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: std.ArrayList(u8) = .empty;
    const w = struct {
        fn be(l: *std.ArrayList(u8), al: Allocator, comptime T: type, v: T) !void {
            var b: [@sizeOf(T)]u8 = undefined;
            std.mem.writeInt(T, &b, v, .big);
            try l.appendSlice(al, &b);
        }
        fn swatch(l: *std.ArrayList(u8), al: Allocator, name: []const u8, model: []const u8, vals: []const f32) !void {
            const len: u32 = @intCast(2 + (name.len + 1) * 2 + 4 + vals.len * 4 + 2);
            try be(l, al, u16, 1);
            try be(l, al, u32, len);
            try be(l, al, u16, @intCast(name.len + 1));
            for (name) |ch| try be(l, al, u16, ch);
            try be(l, al, u16, 0);
            try l.appendSlice(al, model);
            for (vals) |v| try be(l, al, u32, @bitCast(v));
            try be(l, al, u16, 2);
        }
    };
    try f.appendSlice(a, "ASEF");
    try w.be(&f, a, u16, 1);
    try w.be(&f, a, u16, 0);
    try w.be(&f, a, u32, 4);
    try w.swatch(&f, a, "Red", "RGB ", &.{ 1, 0, 0 });
    try w.swatch(&f, a, "Ink", "LAB ", &.{ 0.25, 1.5, -3 });
    try w.swatch(&f, a, "Mid", "Gray", &.{0.5});
    try w.swatch(&f, a, "Process", "CMYK", &.{ 0, 1, 1, 0 });
    const p = try read(a, f.items);
    try testing.expectEqual(@as(usize, 3), p.entries.len);
    try testing.expectEqual(@as(usize, 1), p.skipped);
    try testing.expectEqualStrings("Red", p.entries[0].name);
    try testing.expectEqual(@as(u8, 255), p.entries[0].value.srgb.r);
    try testing.expectApproxEqAbs(@as(f64, 25), p.entries[1].value.lab.l, 1e-4);
    try testing.expectEqual(@as(u8, 128), p.entries[2].value.srgb.g);
    // As a catalogue's CSV, read back as Graven's built-ins are.
    const csv = try toCsv(a, p);
    try testing.expect(std.mem.startsWith(u8, csv, "Name,Colour [colour]\n\"Red\",#ff0000\n\"Ink\",lab(25 1.5 -3)\n"));
}
