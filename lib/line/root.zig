//! A line typed at a terminal, edited as it is typed, and the lines before
//! it. Imports nothing.
//!
//! The keys are linenoise's, which Graven's text has too
//! (`apps/gui/keymap.zig`, mode `canvas.flow`), and what they do is named as
//! there: a motion, moved or deleted by. The code is not that of flows:
//! theirs moves over a document's laid out text and is undone in its
//! history.
//!
//! `Editor.read` asks for one line, from any reader and to any writer;
//! `Terminal` readies the system's (`terminal.zig`).

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Terminal = @import("terminal.zig").Terminal;

pub const Motion = enum { char_prev, char_next, word_prev, word_next, line_start, line_end };

/// The line, and where the cursor is in it.
pub const Line = struct {
    text: std.ArrayList(u8) = .empty,
    at: usize = 0,

    pub fn deinit(l: *Line, gpa: Allocator) void {
        l.text.deinit(gpa);
    }

    pub fn set(l: *Line, gpa: Allocator, text: []const u8) Allocator.Error!void {
        l.text.clearRetainingCapacity();
        try l.text.appendSlice(gpa, text);
        l.at = text.len;
    }

    pub fn insert(l: *Line, gpa: Allocator, text: []const u8) Allocator.Error!void {
        try l.text.insertSlice(gpa, l.at, text);
        l.at += text.len;
    }

    /// Where `m` goes from the cursor.
    pub fn stop(l: *const Line, m: Motion) usize {
        const s = l.text.items;
        var i = l.at;
        switch (m) {
            .line_start => return 0,
            .line_end => return s.len,
            .char_prev => return before(s, i),
            .char_next => return after(s, i),
            // To where a word starts.
            .word_prev => {
                while (i > 0 and !isWord(s[i - 1])) i -= 1;
                while (i > 0 and isWord(s[i - 1])) i -= 1;
            },
            .word_next => {
                while (i < s.len and isWord(s[i])) i += 1;
                while (i < s.len and !isWord(s[i])) i += 1;
            },
        }
        return i;
    }

    pub fn move(l: *Line, m: Motion) void {
        l.at = l.stop(m);
    }

    pub fn delete(l: *Line, m: Motion) void {
        const to = l.stop(m);
        const from = @min(l.at, to);
        l.text.replaceRangeAssumeCapacity(from, @max(l.at, to) - from, "");
        l.at = from;
    }

    /// Swaps the characters before and at the cursor; at the end, the last
    /// two.
    pub fn transpose(l: *Line) void {
        const s = l.text.items;
        const middle = if (l.at == s.len) before(s, l.at) else l.at;
        if (middle == 0) return;
        const from = before(s, middle);
        const to = after(s, middle);
        std.mem.rotate(u8, s[from..to], middle - from);
        l.at = to;
    }
};

/// Graven's words, and `_`, as names have it.
fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c >= 0x80 or c == '_' or c == '$';
}

/// The character at `i` with its code point's length; what is not UTF-8 is
/// a byte at a time.
fn decode(s: []const u8, i: usize) struct { c: u21, len: usize } {
    const len = std.unicode.utf8ByteSequenceLength(s[i]) catch return .{ .c = 0xfffd, .len = 1 };
    if (i + len > s.len) return .{ .c = 0xfffd, .len = 1 };
    return .{ .c = std.unicode.utf8Decode(s[i..][0..len]) catch return .{ .c = 0xfffd, .len = 1 }, .len = len };
}

/// The end of the character at `i`, with the accents on it.
fn after(s: []const u8, i: usize) usize {
    if (i >= s.len) return s.len;
    var j = i + decode(s, i).len;
    while (j < s.len) {
        const d = decode(s, j);
        if (columnsOf(d.c) != 0) break;
        j += d.len;
    }
    return j;
}

fn before(s: []const u8, i: usize) usize {
    var j = i;
    while (j > 0) {
        j -= 1;
        while (j > 0 and i - j < 4 and s[j] & 0xc0 == 0x80) j -= 1;
        if (columnsOf(decode(s, j).c) != 0) break;
    }
    return j;
}

/// How many columns a terminal gives it.
fn columnsOf(c: u21) usize {
    return switch (c) {
        0x300...0x36f, 0x483...0x489, 0x591...0x5bd, 0x610...0x61a, 0x64b...0x65f, 0x200b...0x200f, 0x20d0...0x20f0, 0xfe00...0xfe0f, 0xfe20...0xfe2f => 0,
        0x1100...0x115f, 0x2e80...0x303e, 0x3041...0xa4cf, 0xac00...0xd7a3, 0xf900...0xfaff, 0xfe30...0xfe6f, 0xff00...0xff60, 0xffe0...0xffe6, 0x1f300...0x1f64f, 0x1f900...0x1f9ff, 0x20000...0x3fffd => 2,
        else => 1,
    };
}

fn columns(s: []const u8) usize {
    var n: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        const d = decode(s, i);
        n += columnsOf(d.c);
        i += d.len;
    }
    return n;
}

/// The lines entered before, the last at the end.
pub const History = struct {
    lines: std.ArrayList([]const u8) = .empty,

    /// No more than this are kept.
    pub const most = 1000;

    pub fn deinit(h: *History, gpa: Allocator) void {
        for (h.lines.items) |l| gpa.free(l);
        h.lines.deinit(gpa);
    }

    /// Whether it was taken: not one that is empty, or the same as the last.
    pub fn add(h: *History, gpa: Allocator, line: []const u8) Allocator.Error!bool {
        if (std.mem.trim(u8, line, " \t").len == 0) return false;
        if (h.lines.getLastOrNull()) |last| if (std.mem.eql(u8, last, line)) return false;
        const own = try gpa.dupe(u8, line);
        errdefer gpa.free(own);
        try h.lines.append(gpa, own);
        if (h.lines.items.len > most) gpa.free(h.lines.orderedRemove(0));
        return true;
    }

    /// Those of a file with one to a line.
    pub fn addAll(h: *History, gpa: Allocator, text: []const u8) Allocator.Error!void {
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |l| _ = try h.add(gpa, std.mem.trimEnd(u8, l, "\r"));
    }
};

const Key = union(enum) {
    /// One character, as UTF-8.
    text: struct { bytes: [4]u8, len: u3 },
    move: Motion,
    delete: Motion,
    delete_line,
    transpose,
    older,
    newer,
    enter,
    clear_screen,
    /// Ctrl+D: the character at the cursor, or with none in the line the end.
    delete_or_end,
    interrupt,
    /// One that does nothing.
    none,

    fn read(in: *std.Io.Reader) std.Io.Reader.Error!Key {
        const b = try in.takeByte();
        return switch (b) {
            '\r', '\n' => .enter,
            0x01 => .{ .move = .line_start },
            0x02 => .{ .move = .char_prev },
            0x03 => .interrupt,
            0x04 => .delete_or_end,
            0x05 => .{ .move = .line_end },
            0x06 => .{ .move = .char_next },
            0x08, 0x7f => .{ .delete = .char_prev },
            0x0b => .{ .delete = .line_end },
            0x0c => .clear_screen,
            0x0e => .newer,
            0x10 => .older,
            0x14 => .transpose,
            0x15 => .delete_line,
            0x17 => .{ .delete = .word_prev },
            0x1b => escape(in),
            '\t', 0x20...0x7e, 0x80...0xff => character(in, b),
            else => .none,
        };
    }

    fn character(in: *std.Io.Reader, first: u8) std.Io.Reader.Error!Key {
        var k: Key = .{ .text = .{ .bytes = .{ first, 0, 0, 0 }, .len = 1 } };
        const len = std.unicode.utf8ByteSequenceLength(first) catch return .none;
        for (k.text.bytes[1..len]) |*b| b.* = try in.takeByte();
        k.text.len = len;
        return if (std.unicode.utf8ValidateSlice(k.text.bytes[0..len])) k else .none;
    }

    /// What terminals send for keys that are no character: `ESC [` or
    /// `ESC O`, numbers with `;` between, and what ends them. The second
    /// number is 1 and Shift 1, Alt 2, Ctrl 4. Alt with a character is `ESC`
    /// and it.
    fn escape(in: *std.Io.Reader) std.Io.Reader.Error!Key {
        switch (try in.takeByte()) {
            '[', 'O' => {},
            'b' => return .{ .move = .word_prev },
            'f' => return .{ .move = .word_next },
            'd' => return .{ .delete = .word_next },
            0x08, 0x7f => return .{ .delete = .word_prev },
            else => return .none,
        }
        var numbers: [2]u16 = .{ 0, 0 };
        var n: usize = 0;
        const last = while (true) {
            const b = try in.takeByte();
            switch (b) {
                '0'...'9' => if (n < 2) {
                    numbers[n] = numbers[n] *| 10 +| (b - '0');
                },
                ';' => n += 1,
                0x40...0x7e => break b,
                else => {},
            }
        };
        const far = numbers[1] > 0 and (numbers[1] - 1) & 6 != 0;
        return switch (last) {
            'A' => .older,
            'B' => .newer,
            'C' => .{ .move = if (far) .word_next else .char_next },
            'D' => .{ .move = if (far) .word_prev else .char_prev },
            'H' => .{ .move = .line_start },
            'F' => .{ .move = .line_end },
            '~' => switch (numbers[0]) {
                1, 7 => .{ .move = .line_start },
                4, 8 => .{ .move = .line_end },
                3 => .{ .delete = if (far) .word_next else .char_next },
                else => .none,
            },
            else => .none,
        };
    }
};

pub const Editor = struct {
    gpa: Allocator,
    in: *std.Io.Reader,
    out: *std.Io.Writer,
    history: History = .{},
    line: Line = .{},

    /// `line`: until the next is read. `interrupt`: Ctrl+C, what was typed
    /// given up.
    pub const Read = union(enum) { line: []const u8, interrupt, end };
    pub const Error = Allocator.Error || std.Io.Writer.Error || error{ReadFailed};

    pub fn deinit(e: *Editor) void {
        e.line.deinit(e.gpa);
        e.history.deinit(e.gpa);
    }

    /// One line, on a terminal that gives each key as it is pressed and
    /// shows none itself. `width`: how many columns it has; a longer line
    /// moves sideways under the cursor.
    pub fn read(e: *Editor, prompt: []const u8, width: usize) Error!Read {
        const l = &e.line;
        try l.set(e.gpa, "");
        // Which of the history is shown; past the last, what is being typed.
        var shown = e.history.lines.items.len;
        var typed: std.ArrayList(u8) = .empty;
        defer typed.deinit(e.gpa);
        while (true) {
            // What is pasted is drawn once.
            if (e.in.bufferedLen() == 0) {
                try e.draw(prompt, width);
                try e.out.flush();
            }
            const key = Key.read(e.in) catch |err| switch (err) {
                error.EndOfStream => return .end,
                error.ReadFailed => return error.ReadFailed,
            };
            switch (key) {
                .text => |t| try l.insert(e.gpa, t.bytes[0..t.len]),
                .move => |m| l.move(m),
                .delete => |m| l.delete(m),
                .delete_line => try l.set(e.gpa, ""),
                .transpose => l.transpose(),
                .older, .newer => {
                    const lines = e.history.lines.items;
                    if (if (key == .older) shown == 0 else shown == lines.len) continue;
                    if (shown == lines.len) {
                        typed.clearRetainingCapacity();
                        try typed.appendSlice(e.gpa, l.text.items);
                    }
                    shown = if (key == .older) shown - 1 else shown + 1;
                    try l.set(e.gpa, if (shown == lines.len) typed.items else lines[shown]);
                },
                .clear_screen => try e.out.writeAll("\x1b[H\x1b[2J"),
                .delete_or_end => if (l.text.items.len == 0) {
                    try e.leave(prompt, width, "");
                    return .end;
                } else l.delete(.char_next),
                .interrupt => {
                    try e.leave(prompt, width, "^C");
                    return .interrupt;
                },
                .enter => {
                    try e.leave(prompt, width, "");
                    return .{ .line = l.text.items };
                },
                .none => {},
            }
        }
    }

    /// The line stays as it is, and the next begins.
    fn leave(e: *Editor, prompt: []const u8, width: usize, mark: []const u8) Error!void {
        e.line.at = e.line.text.items.len;
        try e.draw(prompt, width);
        try e.out.print("{s}\r\n", .{mark});
        try e.out.flush();
    }

    fn draw(e: *Editor, prompt: []const u8, width: usize) Error!void {
        const s = e.line.text.items;
        const at = e.line.at;
        const room = @max(width, columns(prompt) + 8) - columns(prompt) - 1;
        var from: usize = 0;
        while (columns(s[from..at]) > room) from = after(s, from);
        var to = at;
        while (to < s.len and columns(s[from..after(s, to)]) <= room) to = after(s, to);
        const o = e.out;
        try o.print("\r{s}", .{prompt});
        // Tabs and the like, one column each as they are counted.
        for (s[from..to]) |b| try o.writeByte(if (b < 0x20 or b == 0x7f) ' ' else b);
        try o.print("\x1b[K\r\x1b[{d}C", .{columns(prompt) + columns(s[from..at])});
    }
};

const testing = std.testing;

/// What is read when `keys` are pressed, with `before_it` entered already.
fn expectRead(before_it: []const []const u8, keys: []const u8, expected: []const u8) !void {
    var in: std.Io.Reader = .fixed(keys);
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    var e: Editor = .{ .gpa = testing.allocator, .in = &in, .out = &out.writer };
    defer e.deinit();
    for (before_it) |l| _ = try e.history.add(testing.allocator, l);
    try testing.expectEqualStrings(expected, (try e.read("> ", 80)).line);
}

test "linenoise's keys" {
    try expectRead(&.{}, "abc\r", "abc");
    try expectRead(&.{}, "bc\x01a\x05d\r", "abcd");
    try expectRead(&.{}, "abc\x02\x02\x04x\x06y\r", "axcy");
    try expectRead(&.{}, "abc\x02\x08\r", "ac");
    try expectRead(&.{}, "let a_1 = foo(2);\x17\x17b\r", "let a_1 = b");
    try expectRead(&.{}, "abc\x02\x0b\x02\x02\x02x\r", "xab");
    try expectRead(&.{}, "abc\x15d\r", "d");
    try expectRead(&.{}, "abc\x14\x01\x06\x14\r", "cab");
}

test "arrows, words, and keys that do nothing" {
    try expectRead(&.{}, "bc\x1b[Ha\x1b[Fd\x1b[D\x1b[3~e\r", "abce");
    try expectRead(&.{}, "one two three\x1b[1;5D\x1b[1;5Dx\x1b[1;5C\x1b[3;5~\r", "one xtwo ");
    try expectRead(&.{}, "one two\x1bbx\x1b\x7f\x1bd\r", "one ");
    try expectRead(&.{}, "a\x1b[15~\x1b[200~b\x00\r", "ab");
}

test "characters of several bytes, accents and all" {
    try expectRead(&.{}, "a€e\u{301}\x7f\x7fb\r", "ab");
    try expectRead(&.{}, "né\x14\r", "én");
}

test "the lines before" {
    const lines = [_][]const u8{ "one", "two" };
    try expectRead(&lines, "\x1b[A\r", "two");
    try expectRead(&lines, "\x10\x10\x10!\r", "one!");
    try expectRead(&lines, "mine\x10\x10\x0e\x0e\x0e\r", "mine");
    var h: History = .{};
    defer h.deinit(testing.allocator);
    try h.addAll(testing.allocator, "a\r\n\n  \nb\nb\na\n");
    try testing.expectEqual(3, h.lines.items.len);
    for (0..History.most) |i| {
        var buf: [8]u8 = undefined;
        _ = try h.add(testing.allocator, try std.fmt.bufPrint(&buf, "{d}", .{i}));
    }
    try testing.expectEqual(History.most, h.lines.items.len);
    try testing.expectEqualStrings("0", h.lines.items[0]);
}

test "Ctrl+C and Ctrl+D" {
    var in: std.Io.Reader = .fixed("ab\x03\x04");
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    var e: Editor = .{ .gpa = testing.allocator, .in = &in, .out = &out.writer };
    defer e.deinit();
    try testing.expectEqual(.interrupt, std.meta.activeTag(try e.read("> ", 80)));
    try testing.expectEqual(.end, std.meta.activeTag(try e.read("> ", 80)));
}

test "a line wider than the terminal moves under the cursor" {
    var in: std.Io.Reader = .fixed("0123456789\x01\r");
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    var e: Editor = .{ .gpa = testing.allocator, .in = &in, .out = &out.writer };
    defer e.deinit();
    try e.line.set(testing.allocator, "0123456789漢");
    try e.draw("> ", 10);
    try testing.expectEqualStrings("\r> 56789漢\x1b[K\r\x1b[9C", out.written());
    out.clearRetainingCapacity();
    e.line.at = 0;
    try e.draw("> ", 10);
    try testing.expectEqualStrings("\r> 0123456\x1b[K\r\x1b[2C", out.written());
}
