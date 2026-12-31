//! An expression's regions, and the caret's way between them: a numerator
//! and its denominator, scripts, a radical's index, what is in brackets,
//! each a row of its own, in the row that holds what it is part of. The
//! outermost (row 0) is the whole of what is edited.
//!
//! A place for the caret is a byte of the source. A field written without
//! braces (the 2 of `x^2`) ends at the byte its structure ends at: a place
//! there is after the structure, or, `inside`, at the end of the field. At
//! such a field's start, `inside` says the caret was brought into it: what
//! is typed joins what it holds, where just after a typed `^` it is the
//! field, as in TeX.

const std = @import("std");
const glyphic = @import("graven_glyphic");
const w = @import("root.zig");
const Allocator = std.mem.Allocator;

pub const Place = struct {
    at: u32,
    inside: bool = false,

    pub fn eql(a: Place, b: Place) bool {
        return a.at == b.at and a.inside == b.inside;
    }
};

pub const Row = struct {
    from: u32,
    to: u32,
    /// The row its structure is in, the structure's source and its kind.
    /// (Row 0 has none.)
    holder: usize = 0,
    structure: [2]u32 = .{ 0, 0 },
    kind: glyphic.Kind = .row,
    /// Written without braces.
    open: bool = false,

    fn holds(r: Row, p: Place) bool {
        if (p.at < r.from or p.at > r.to) return false;
        if (p.inside) return r.open and r.from < r.to and (p.at == r.from or p.at == r.to);
        return !r.open or p.at < r.to or r.from == r.to;
    }

    fn width(r: Row) u32 {
        return r.to - r.from;
    }
};

pub const Rows = struct {
    list: []const Row,

    /// The regions of `src`. (What does not read as an expression is one.)
    pub fn of(a: Allocator, src: []const u8, math: bool) Allocator.Error!Rows {
        var out: std.ArrayList(Row) = .empty;
        try out.append(a, .{ .from = 0, .to = @intCast(src.len) });
        const p = w.expression.parse(a, src, math) orelse return .{ .list = out.items };
        const none = glyphic.entry.Span.none.start;
        for (p.e.nodes.items, 0..) |n, k| {
            const id: glyphic.Id = @fromBackingInt(@intCast(k));
            if (!n.live or n.kind != .row or id == p.e.root) continue;
            const h = p.e.holder(id) orelse continue;
            const sp = p.spans.get(id);
            const st = p.spans.get(h.structure);
            if (sp.start == none or st.start == none) continue;
            // (Scripts' source may start at the script: what they are on is
            // part of them.)
            var start = st.start;
            const base = p.e.slot(h.structure, .base);
            if (base != .none) for (p.e.node(base).items.items) |b| {
                const x = p.spans.get(b);
                if (x.start != none) start = @min(start, x.start);
            };
            const before: u8 = if (sp.start > 0) src[sp.start - 1] else 0;
            const in_braces = before == '{' or before == '[';
            const kind = p.e.node(h.structure).kind;
            // What scripts are on, with no braces, is the text it stands in.
            if (h.slot == .base and !in_braces) continue;
            try out.append(a, .{
                .from = @intCast(sp.start),
                .to = @intCast(sp.end),
                .structure = .{ @intCast(start), @intCast(st.end) },
                .kind = kind,
                .open = !in_braces and kind != .fence and kind != .group,
            });
        }
        const r: Rows = .{ .list = out.items };
        for (out.items[1..], 1..) |*x, k| x.holder = r.narrowest(x.structure, k);
        return r;
    }

    /// The region source `span` is directly in.
    pub fn holding(r: Rows, span: [2]u32) usize {
        return r.narrowest(span, 0);
    }

    fn narrowest(r: Rows, span: [2]u32, but: usize) usize {
        var best: usize = 0;
        for (r.list[1..], 1..) |x, k| {
            if (k == but or x.from > span[0] or x.to < span[1]) continue;
            if (best == 0 or x.width() < r.list[best].width()) best = k;
        }
        return best;
    }

    /// The region the caret is in at `p`.
    pub fn at(r: Rows, p: Place) usize {
        var best: usize = 0;
        for (r.list[1..], 1..) |x, k| {
            if (x.holds(p) and (best == 0 or x.width() < r.list[best].width())) best = k;
        }
        return best;
    }

    /// Every place for the caret, in order.
    pub fn places(r: Rows, a: Allocator, src: []const u8, math: bool) Allocator.Error![]const Place {
        var out: std.ArrayList(Place) = .empty;
        for (w.expression.places(a, src, math)) |b| {
            if (out.items.len > 0 and out.items[out.items.len - 1].at == b) continue;
            const end = r.ends(b, true);
            const start = r.ends(b, false);
            if (end or start) try out.append(a, .{ .at = b, .inside = true });
            if (end or !start) try out.append(a, .{ .at = b });
        }
        return out.items;
    }

    /// Whether a field without braces ends (or starts) at byte `b`.
    pub fn ends(r: Rows, b: u32, last: bool) bool {
        for (r.list[1..]) |x| if (x.open and x.from < x.to and b == if (last) x.to else x.from) return true;
        return false;
    }
};

/// Where a place shows: along its line, how high its region's baseline is,
/// and which line it is on (any number, one a line).
pub const Seen = struct { along: f64 = 0, rise: f64 = 0, line: ?u64 = null };

/// Everything a motion goes by.
pub const Shown = struct {
    rows: Rows,
    places: []const Place,
    /// Of each of `places`.
    seen: []const Seen,

    /// The place `p` is, else the last before it.
    pub fn find(s: Shown, p: Place) usize {
        var best: usize = 0;
        for (s.places, 0..) |x, k| {
            if (x.eql(p)) return k;
            if (x.at <= p.at) best = k;
        }
        return best;
    }

    fn row(s: Shown, i: usize) usize {
        return s.rows.at(s.places[i]);
    }

    /// The first (or last) place of the region at `i`, on its line.
    pub fn end(s: Shown, i: usize, last: bool) usize {
        const r = s.row(i);
        var best = i;
        for (s.places, 0..) |_, k| {
            if (s.row(k) != r or !std.meta.eql(s.seen[k].line, s.seen[i].line)) continue;
            if (if (last) k > best else k < best) best = k;
        }
        return best;
    }

    /// The region above (or below) the one at `i`, else the line, at the
    /// place nearest `column`. Null when there is neither.
    pub fn vertical(s: Shown, i: usize, up: bool, column: f64) ?usize {
        if (s.seen[i].line == null) return null;
        const here = s.row(i);
        const list = s.rows.list;
        const p = s.places[i].at;
        // What is beside the caret: its scripts, its fraction.
        var near: ?usize = null;
        for (list[1..], 1..) |x, k| {
            if (x.holder == here and p >= x.structure[0] and p <= x.structure[1]) near = s.nearer(near, k, i, up);
        }
        // Then, going outwards, the other parts of what it is in. (A line
        // of text is between its scripts, and is not between a numerator
        // and its denominator.)
        var r = here;
        while (near == null and r != 0) : (r = list[r].holder) {
            const x = list[r];
            for (list[1..], 1..) |y, k| {
                if (k != r and std.meta.eql(y.structure, x.structure) and y.holder == x.holder) near = s.nearer(near, k, i, up);
            }
            if (near == null or x.kind == .scripts or x.kind == .large_op) near = s.nearer(near, x.holder, i, up);
        }
        if (near) |k| return s.nearest(k, s.seen[i].line, column);
        return s.lineBy(i, up, column);
    }

    /// Which of regions `a` and `b` is the nearer above (or below) place
    /// `i`; null for one that is not above it at all.
    fn nearer(s: Shown, a: ?usize, b: usize, i: usize, up: bool) ?usize {
        const db = s.above(b, i, up) orelse return a;
        const da = s.above(a orelse return b, i, up) orelse return b;
        return if (db < da) b else a;
    }

    fn above(s: Shown, r: usize, i: usize, up: bool) ?f64 {
        for (s.places, s.seen, 0..) |_, x, k| {
            if (s.row(k) != r or !std.meta.eql(x.line, s.seen[i].line)) continue;
            const d = if (up) x.rise - s.seen[i].rise else s.seen[i].rise - x.rise;
            return if (d > 1e-6) d else null;
        }
        return null;
    }

    fn nearest(s: Shown, r: ?usize, line: ?u64, column: f64) ?usize {
        var best: ?usize = null;
        for (s.seen, 0..) |x, k| {
            if (!std.meta.eql(x.line, line) or (r != null and s.row(k) != r.?)) continue;
            if (best == null or @abs(x.along - column) < @abs(s.seen[best.?].along - column)) best = k;
        }
        return best;
    }

    /// On the line before (or after), where it is broken over several.
    fn lineBy(s: Shown, i: usize, up: bool, column: f64) ?usize {
        const line = s.seen[i].line;
        var other: ?u64 = null;
        var past = false;
        for (s.seen) |x| {
            const l = x.line orelse continue;
            if (l == line.?) {
                if (up) break;
                past = true;
            } else if (up) other = l else if (past) {
                other = l;
                break;
            }
        }
        return s.nearest(null, other orelse return null, column);
    }
};

/// What `t` typed at `p` makes of a field without braces: it is put in
/// them, or what was typed would be all the field held. Null elsewhere.
pub fn braced(a: Allocator, src: []const u8, math: bool, p: Place, t: []const u8) Allocator.Error!?struct { text: []const u8, at: u32 } {
    if (t.len == 0 or std.mem.indexOfScalar(u8, "{}$", t[0]) != null) return null;
    const rows = try Rows.of(a, src, math);
    const r = rows.list[rows.at(p)];
    if (!r.open or r.width() == 0 or (p.at == r.from and !p.inside)) return null;
    return .{
        .text = try std.mem.concat(a, u8, &.{ src[0..r.from], "{", src[r.from..p.at], t, src[p.at..r.to], "}", src[r.to..] }),
        .at = p.at + 1 + @as(u32, @intCast(t.len)),
    };
}
