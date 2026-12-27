//! Text typed in a cell (Mnemopyx, 2026-12-26: "Incomplete text isn't
//! wrong, it's incomplete. Incomplete sheet cells are wrong."): a trial of
//! its own (`Draft`) until it is accepted, by Enter, by another cell being
//! chosen or by its sheet being left; escape drops it. What is accepted is
//! one step: the cell's text, or, typed as a spreadsheet reads it (12%,
//! 2026-12-12), its value and its format.

const std = @import("std");
const layout = @import("graven_layout");
const sheet = @import("root.zig");
const Allocator = std.mem.Allocator;
const calc = layout.sheet.calc;
const numfmt = layout.sheet.numfmt;

pub const tool: sheet.Tool = .{
    .name = "enter",
    .next = sheet.asks(&.{.{ .kind = .text, .ask = "This sheet cannot be written to. " }}),
    .make = make,
    .after = .leave,
    .example = &.{.of(.{ 1, 1 }, "12%")},
};

fn make(m: *sheet.Maker, c: sheet.Answers) sheet.Maker.Error!void {
    const row, const col = c[0].cell;
    const t = c[0].text;
    m.outline = .{ .row = @intCast(row), .col = @intCast(col) };
    if (!m.final or std.mem.eql(u8, m.sheet.gridCell(row, col), t)) return;
    if (m.sheet.valueCol(col) and m.sheet.gridFormat(col).kind == .general) if (numfmt.recognise(t)) |got| {
        try m.edits.setCell(row, col, try std.fmt.allocPrint(m.a, "{d}", .{got.value}));
        if (m.sheet.style.format(row, col) != got.format) try m.edits.setStyle(.cell(@intCast(row), @intCast(col)), "format", @tagName(got.format));
        return;
    };
    try m.edits.setCell(row, col, try m.a.dupe(u8, t));
}

/// What is typed so far, and nothing of it the sheet's.
pub const Draft = struct {
    gpa: Allocator,
    cell: sheet.Cell,
    /// Begun by typing over the cell (Left and Right then end it and move:
    /// a spreadsheet's enter mode), or by F2, a click or the input line
    /// (they move the caret: edit mode).
    typed: bool,
    typing: std.ArrayList(u8) = .empty,
    /// Where the address pointed at last begins: the next takes its place.
    /// Null once typed past.
    pointed: ?usize = null,

    pub fn deinit(d: *Draft) void {
        d.typing.deinit(d.gpa);
    }

    pub fn text(d: *const Draft) []const u8 {
        return d.typing.items;
    }

    /// The text as it is typed now.
    pub fn set(d: *Draft, t: []const u8) Allocator.Error!void {
        try d.replace(0, t);
        d.pointed = null;
    }

    fn replace(d: *Draft, from: usize, t: []const u8) Allocator.Error!void {
        try d.typing.replaceRange(d.gpa, from, d.typing.items.len - from, t);
    }

    /// The answer it stands for.
    pub fn answer(d: *const Draft) sheet.Answer {
        return .of(d.cell, d.text());
    }

    /// Where a cell pointed at now would put its address: after `=`, an
    /// operator, `(` or `,`, or over the address pointed at last. Null: it
    /// would not; a click there is a click.
    pub fn pointAt(d: *const Draft) ?usize {
        const t = d.text();
        if (t.len == 0 or t[0] != '=') return null;
        if (d.pointed) |p| if (p <= t.len) return p;
        const e = std.mem.trimEnd(u8, t, " ");
        return if (std.mem.indexOfScalar(u8, "=+-*/^(,;:<>&", e[e.len - 1]) != null) t.len else null;
    }

    /// The address of the block between two cells put there; whether it was.
    pub fn point(d: *Draft, p: sheet.Cell, q: sheet.Cell) Allocator.Error!bool {
        const at = d.pointAt() orelse return false;
        var arena: std.heap.ArenaAllocator = .init(d.gpa);
        defer arena.deinit();
        const a = arena.allocator();
        const letters = layout.model.Model.columnLetters;
        const first = try std.fmt.allocPrint(a, "{s}{d}", .{ try letters(a, @min(p[1], q[1])), @min(p[0], q[0]) + 1 });
        const last = try std.fmt.allocPrint(a, "{s}{d}", .{ try letters(a, @max(p[1], q[1])), @max(p[0], q[0]) + 1 });
        try d.replace(at, if (std.mem.eql(u8, first, last)) first else try std.fmt.allocPrint(a, "{s}:{s}", .{ first, last }));
        d.pointed = at;
        return true;
    }

    /// A function the formula's last word begins (`=SU`: SUM).
    pub fn completion(d: *const Draft) ?Completion {
        const t = d.text();
        if (t.len < 2 or t[0] != '=') return null;
        var i = t.len;
        while (i > 1 and std.ascii.isAlphabetic(t[i - 1])) i -= 1;
        if (i == t.len) return null;
        if (i > 1 and (std.ascii.isAlphanumeric(t[i - 1]) or t[i - 1] == '.' or t[i - 1] == '_')) return null;
        for (calc.functions) |f| {
            if (f.len > t.len - i and std.ascii.startsWithIgnoreCase(f, t[i..])) return .{ .name = f, .from = i };
        }
        return null;
    }

    pub const Completion = struct { name: []const u8, from: usize };

    /// That function's name and `(` put in, in place of what was typed of
    /// it; whether there was one.
    pub fn complete(d: *Draft) Allocator.Error!bool {
        const c = d.completion() orelse return false;
        try d.replace(c.from, c.name);
        for (d.typing.items[c.from..]) |*x| x.* = std.ascii.toUpper(x.*);
        try d.typing.append(d.gpa, '(');
        d.pointed = null;
        return true;
    }
};

test "pointing at cells while a formula is typed, and its functions completed" {
    const eql = std.testing.expectEqualStrings;
    var d: Draft = .{ .gpa = std.testing.allocator, .cell = .{ 0, 0 }, .typed = true };
    defer d.deinit();
    try d.set("12");
    try std.testing.expect(!try d.point(.{ 0, 0 }, .{ 0, 0 }));
    try d.set("=su");
    try std.testing.expect(d.pointAt() == null);
    try std.testing.expect(try d.complete());
    try eql("=SUM(", d.text());
    try std.testing.expect(try d.point(.{ 3, 2 }, .{ 3, 2 }));
    try eql("=SUM(C4", d.text());
    // Dragged on, upward too: the same address, longer.
    try std.testing.expect(try d.point(.{ 4, 2 }, .{ 3, 1 }));
    try eql("=SUM(B4:C5", d.text());
    try d.set("=SUM(B4:C5)");
    try std.testing.expect(d.pointAt() == null);
    try d.set("=B4_su");
    try std.testing.expect(d.completion() == null);
}
