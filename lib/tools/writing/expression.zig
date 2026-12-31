//! What is done with the caret in an expression edited as its source: an
//! equation, a run's text with math between dollars, a tile's text.

const std = @import("std");
const layout = @import("graven_layout");
const glyphic = @import("graven_glyphic");
const w = @import("root.zig");
const regions = @import("regions.zig");
const Maker = w.Maker;
const Allocator = std.mem.Allocator;

pub fn make(m: *Maker, act: w.Act) Maker.Error!void {
    const q = &m.caret.expression.?;
    const src = q.source(m.a, m.text.m) orelse {
        // It has gone, or is something else now.
        m.caret.expression = null;
        return;
    };
    q.offset = @min(q.offset, @as(u32, @intCast(src.len)));
    switch (act) {
        .type => |t| try typeIn(m, src, t),
        .paste => |p| {
            // One line: a break in what is pasted ends it.
            const line = p.text[0 .. std.mem.indexOfAny(u8, p.text, "\r\n") orelse p.text.len];
            if (line.len > 0) try typeIn(m, src, line);
            m.moved = true;
        },
        .erase => |e| try erase(m, src, e),
        .go => |g| go(m, src, g.by, g.select),
        .select_all => {
            to(q, @intCast(src.len));
            if (src.len > 0) q.anchor = 0;
        },
        .unselect => q.anchor = null,
        .byte => |b| {
            if (b.select) return extend(q, b.at);
            to(q, b.at);
            const rows = try regions.Rows.of(m.a, src, q.math);
            q.inside = rows.ends(b.at, false) or (b.inside and rows.ends(b.at, true));
        },
        .object => |o| choose(q, o.from, o.to),
        .source => |s| {
            try m.edit(.{ .set_source = .{ .target = q.target, .text = s.text } });
            m.joins = true;
            switch (s.then) {
                .byte => |at| to(q, at),
                .object => |o| choose(q, o[0], o[1]),
            }
        },
        .transpose, .end, .to, .sort, .restyle, .table, .equation, .cell, .reshape, .leave_table => {},
    }
}

/// The caret at byte `at`, nothing chosen or selected.
fn to(q: *w.InExpression, at: u32) void {
    q.* = .{ .target = q.target, .math = q.math, .offset = at };
}

fn choose(q: *w.InExpression, from: u32, end: ?u32) void {
    to(q, from);
    q.head = from;
    q.head_end = end;
}

fn extend(q: *w.InExpression, at: u32) void {
    const anchor = q.anchor orelse q.offset;
    to(q, at);
    if (anchor != at) q.anchor = anchor;
}

fn typeIn(m: *Maker, was: []const u8, t: []const u8) Maker.Error!void {
    const q = &m.caret.expression.?;
    m.joins = true;
    var src = was;
    var at = q.offset;
    if (q.selection()) |sel| {
        src = try without(m.a, src, sel, q.math);
        at = sel[0];
    } else if (try regions.braced(m.a, src, q.math, .{ .at = at, .inside = q.inside }, t)) |b| {
        try m.edit(.{ .set_source = .{ .target = q.target, .text = b.text } });
        return to(q, b.at);
    }
    const eql = std.mem.eql;
    const in_math = !q.math and layout.edit.mathAt(src, at) != null;
    // } over a } already there, or in a legend's math $ over its closing
    // $: past it.
    const over = at < src.len and t.len == 1 and src[at] == t[0] and (t[0] == '}' or (t[0] == '$' and in_math));
    // { with its }, and in a legend's text $ with its $: the caret between.
    const pair: ?[]const u8 = if (eql(u8, t, "{")) "{}" else if (!q.math and eql(u8, t, "$") and !in_math) "$$" else null;
    const put: []const u8 = if (over) "" else pair orelse t;
    const next = try std.mem.concat(m.a, u8, &.{ src[0..at], put, src[at..] });
    if (!eql(u8, next, was)) try m.edit(.{ .set_source = .{ .target = q.target, .text = next } });
    to(q, at + if (over or pair != null) 1 else @as(u32, @intCast(t.len)));
}

fn erase(m: *Maker, src: []const u8, e: w.Erase) Maker.Error!void {
    const q = &m.caret.expression.?;
    m.joins = true;
    // An object chosen: back to typing first.
    if (q.head != null) return to(q, q.offset);
    const next, const at = if (q.selection()) |sel|
        .{ try without(m.a, src, sel, q.math), sel[0] }
    else blk: {
        const back = switch (e) {
            .by => |by| switch (by) {
                .char_prev => true,
                .char_next => false,
                else => return,
            },
            else => return,
        };
        var hit: ?layout.edit.Char = null;
        for (try layout.edit.chars(m.a, src, q.math)) |c| {
            if (back) {
                if (c.end <= q.offset) hit = c;
            } else if (c.start >= q.offset) {
                hit = c;
                break;
            }
        }
        const c = hit orelse return;
        break :blk .{ try layout.edit.deleteChars(m.a, src, c.start, c.start + 1, q.math), if (back) c.start else q.offset };
    };
    try m.edit(.{ .set_source = .{ .target = q.target, .text = next } });
    to(q, at);
}

fn go(m: *Maker, src: []const u8, by: w.Motion, select: bool) void {
    const q = &m.caret.expression.?;
    // Left or Right with a selection: the caret to its edge.
    if (!select) if (q.selection()) |sel| switch (by) {
        .char_prev => return to(q, sel[0]),
        .char_next => return to(q, sel[1]),
        else => {},
    };
    const rows = regions.Rows.of(m.a, src, q.math) catch return;
    const all = rows.places(m.a, src, q.math) catch return;
    if (all.len == 0) return;
    const seen = m.a.alloc(regions.Seen, all.len) catch return;
    @memset(seen, .{});
    // (Left and Right go by what is written alone.)
    if (by != .char_prev and by != .char_next) m.text.seen(m.a, q.target, src, rows, all, seen);
    const s: regions.Shown = .{ .rows = rows, .places = all, .seen = seen };
    const i = s.find(.{ .at = q.offset, .inside = q.inside });
    var column: ?f64 = null;
    const j = switch (by) {
        .char_prev, .char_next => blk: {
            var k = i;
            // (A selection ends at a byte, not at one of the places there.)
            while (if (by == .char_prev) k > 0 else k + 1 < all.len) {
                if (by == .char_prev) k -= 1 else k += 1;
                if (!select or all[k].at != q.offset) break;
            }
            break :blk k;
        },
        // The region's ends; there already, the whole expression's.
        .line_start, .line_end => blk: {
            const k = s.end(i, by == .line_end);
            if (k != i) break :blk k;
            break :blk if (by == .line_end) all.len - 1 else 0;
        },
        .line_up, .line_down => blk: {
            column = q.column orelse seen[i].along;
            break :blk s.vertical(i, by == .line_up, column.?) orelse i;
        },
        .flow_start => 0,
        .flow_end => all.len - 1,
        else => return,
    };
    if (select) return extend(q, all[j].at);
    to(q, all[j].at);
    q.inside = all[j].inside;
    q.column = column;
}

// What its source says ------------------------------------------------------

pub const Parse = struct { e: glyphic.Expr, spans: glyphic.entry.Spans };

pub fn parse(a: Allocator, src: []const u8, math: bool) ?Parse {
    var p: Parse = .{ .e = glyphic.Expr.init(a) catch return null, .spans = .{} };
    glyphic.latex.parse(&p.e, &p.spans, src, if (math) .math else .legend) catch return null;
    return p;
}

/// An object of an expression, by its source; `field`: an empty place to
/// type.
pub const Object = struct { start: u32, end: u32, field: bool };

/// The objects of parse `p` in source order, what holds others before
/// them (d² before d), and empty fields: Tab's order among objects.
pub fn objects(a: Allocator, p: *const Parse) Allocator.Error![]Object {
    var out: std.ArrayList(Object) = .empty;
    for (p.e.nodes.items, 0..) |n, k| {
        const id: glyphic.Id = @fromBackingInt(@intCast(k));
        if (!n.live or id == p.e.root or n.kind == .soft_hyphen) continue;
        const field = n.kind == .row;
        if (field and n.items.items.len > 0) continue;
        const sp = p.spans.get(id);
        if (sp.start == glyphic.entry.Span.none.start) continue;
        try out.append(a, .{ .start = @intCast(sp.start), .end = @intCast(sp.end), .field = field });
    }
    std.mem.sort(Object, out.items, {}, struct {
        fn lt(_: void, x: Object, y: Object) bool {
            return if (x.start != y.start) x.start < y.start else x.end > y.end;
        }
    }.lt);
    return out.items;
}

/// `src` without `sel` of it: the objects wholly inside it go with their
/// source (a fraction, its braces and all), and of what is left in it, the
/// characters (a structure partly selected keeps its command and braces,
/// as Backspace leaves them).
pub fn without(a: Allocator, src: []const u8, sel: [2]u32, math: bool) Allocator.Error![]u8 {
    var cut: std.ArrayList([2]u32) = .empty;
    const inCut = struct {
        fn f(cuts: []const [2]u32, from: u32, end: u32) bool {
            for (cuts) |c| if (from >= c[0] and end <= c[1]) return true;
            return false;
        }
    }.f;
    // Outermost first, as `objects` has them.
    if (parse(a, src, math)) |p| for (try objects(a, &p)) |x| {
        if (x.field or x.start < sel[0] or x.end > sel[1] or x.start == x.end) continue;
        if (!inCut(cut.items, x.start, x.end)) try cut.append(a, .{ x.start, x.end });
    };
    for (try layout.edit.chars(a, src, math)) |c| {
        if (c.start < sel[0] or c.start >= sel[1]) continue;
        if (!inCut(cut.items, c.start, c.start + 1)) try cut.append(a, .{ c.start, c.end });
    }
    std.mem.sort([2]u32, cut.items, {}, struct {
        fn lt(_: void, x: [2]u32, y: [2]u32) bool {
            return x[0] < y[0];
        }
    }.lt);
    var out: std.ArrayList(u8) = .empty;
    var at: u32 = 0;
    for (cut.items) |c| {
        if (c[0] >= at) try out.appendSlice(a, src[at..c[0]]);
        at = @max(at, c[1]);
    }
    try out.appendSlice(a, src[@min(at, src.len)..]);
    return out.items;
}

/// Every place in `src` the caret can stop, in order: its ends, each
/// character's ends, each field's ends; in a legend, inside each pair of
/// dollars too.
pub fn places(a: Allocator, src: []const u8, math: bool) []const u32 {
    return placesOf(a, src, math) catch &.{};
}

fn placesOf(a: Allocator, src: []const u8, math: bool) Allocator.Error![]const u32 {
    var out: std.ArrayList(u32) = .empty;
    try out.appendSlice(a, &.{ 0, @intCast(src.len) });
    if (!math) for (src, 0..) |ch, i| if (ch == '$' and (i == 0 or src[i - 1] != '\\')) {
        try out.appendSlice(a, &.{ @intCast(i), @intCast(i + 1) });
    };
    for (try layout.edit.chars(a, src, math)) |c| try out.appendSlice(a, &.{ c.start, c.end });
    if (parse(a, src, math)) |p| for (p.e.nodes.items, 0..) |n, k| {
        if (!n.live or k == @backingInt(p.e.root)) continue;
        const sp = p.spans.get(@fromBackingInt(@intCast(k)));
        if (sp.start == glyphic.entry.Span.none.start) continue;
        if (n.kind != .row) {
            // A word in a command's braces (`\mathrm{SIN}`): between its
            // letters.
            if (n.kind.isStructure() or n.text.len == 0) continue;
            const i = std.mem.indexOf(u8, src[sp.start..sp.end], n.text) orelse continue;
            if (i == 0 or src[sp.start + i - 1] != '{') continue;
            for (0..n.text.len + 1) |j| {
                if (j < n.text.len and n.text[j] & 0xC0 == 0x80) continue;
                try out.append(a, @intCast(sp.start + i + j));
            }
            continue;
        }
        try out.appendSlice(a, &.{ @intCast(sp.start), @intCast(sp.end) });
    };
    std.mem.sort(u32, out.items, {}, std.sort.asc(u32));
    return out.items;
}
