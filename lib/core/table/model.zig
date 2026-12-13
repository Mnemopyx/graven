//! The table (Mnemopyx, 2026-12-13: "The grid model goes beyond basic
//! grids. I think this is what becomes table."): a logical construct of
//! two sequences, its rows and its columns (`sequence/model.zig`), and
//! what exists where they cross. Nothing here has a size, a position in
//! space or a style: controller and view facets give those, from model
//! facets attached by ID.
//!
//! - A **cell** has no ID of its own: it is the pair (row ID, column ID),
//!   so it stays itself when rows or columns are inserted or removed
//!   elsewhere, and an empty cell can be named.
//! - **Content** placed in a cell has an ID (made by whoever places it),
//!   which model facets attach to. The table stores it and moves it, and never
//!   reads it.
//! - A **span** joins a block of cells into one, kept on its top-left cell
//!   as the cell at its far corner.
//! - A **range** names cells by their tracks (two corner cells, or two
//!   rows, or two columns), so it grows and shrinks as tracks come and go.
//!
//! Positions are 0-based indices (`Pos`); A1 and other text addresses are
//! layers above (`address/a1.zig`).
//!
//! This file is the model: the struct, its reads and its operations as
//! plain functions. Graven changes a table only through `action.zig`, which
//! calls them, gives each change's inverse and the program re-creating
//! the table. Each operation checks first and changes nothing when it
//! refuses; each change bumps `generation`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Id = @import("../id.zig").Id;
const sequence = @import("../sequence/model.zig");

/// A cell: its row and its column.
pub const Cell = struct { row: Id, col: Id };

/// A place by index: row, column, from 0.
pub const Pos = struct { row: u32, col: u32 };

/// A block by index: its top-left place and its size.
pub const Box = struct {
    row: u32,
    col: u32,
    rows: u32 = 1,
    cols: u32 = 1,

    pub fn has(b: Box, p: Pos) bool {
        return p.row >= b.row and p.row < b.row + b.rows and p.col >= b.col and p.col < b.col + b.cols;
    }

    pub fn overlaps(b: Box, o: Box) bool {
        return b.row < o.row + o.rows and o.row < b.row + b.rows and b.col < o.col + o.cols and o.col < b.col + b.cols;
    }
};

/// Cells named by tracks: a block between two corner cells, the rows
/// between two rows (every column), the columns between two columns.
pub const RangeKind = enum(u16) { cells = 1, rows = 2, cols = 3 };

pub const Range = union(RangeKind) {
    cells: struct { a: Cell, b: Cell },
    rows: struct { a: Id, b: Id },
    cols: struct { a: Id, b: Id },
};

/// Which of a table's two sequences.
pub const Axis = enum(u8) { rows = 0, cols = 1 };

/// A table whose tracks carry `Summary` (`void` for none; a controller's
/// sizes otherwise).
pub fn Table(comptime Summary: type) type {
    return struct {
        const G = @This();
        pub const Seq = sequence.Sequence(Summary);

        rows: Seq,
        cols: Seq,
        /// The content placed in each cell that has some.
        content: std.AutoHashMapUnmanaged(Cell, Id) = .empty,
        /// Where each content is.
        cell_of: std.AutoHashMapUnmanaged(Id, Cell) = .empty,
        /// Spans: top-left cell to far-corner cell.
        spans: std.AutoHashMapUnmanaged(Cell, Cell) = .empty,
        /// Ranges kept by the table (references hold their IDs): they
        /// follow their tracks, and shrink when tracks at their ends are
        /// removed, as Excel's do; one with nothing left is dropped.
        ranges: std.AutoHashMapUnmanaged(Id, Range) = .empty,
        /// Bumped by every change.
        generation: u64 = 0,

        pub const Error = Seq.Error || error{ NoSuchCell, Occupied, SplitsSpan, Overlaps };

        /// An empty table (nothing allocated), for a field's default.
        pub const empty: G = .{ .rows = .empty, .cols = .empty };

        pub fn init(gpa: Allocator) Allocator.Error!G {
            _ = gpa;
            return .empty;
        }

        pub fn deinit(g: *G, gpa: Allocator) void {
            g.rows.deinit(gpa);
            g.cols.deinit(gpa);
            g.content.deinit(gpa);
            g.cell_of.deinit(gpa);
            g.spans.deinit(gpa);
            g.ranges.deinit(gpa);
        }

        // ------------------------------------------------------ reading

        /// The rows or the columns.
        pub fn axis(g: *const G, which: Axis) *const Seq {
            return if (which == .rows) &g.rows else &g.cols;
        }

        fn axisMut(g: *G, which: Axis) *Seq {
            return if (which == .rows) &g.rows else &g.cols;
        }

        /// A cell's track on `which`.
        pub fn trackOf(c: Cell, which: Axis) Id {
            return if (which == .rows) c.row else c.col;
        }

        /// The first and last index on `which` of the span at `tl`.
        fn spanExtent(g: *const G, which: Axis, tl: Cell, end: Cell) struct { u32, u32 } {
            const seq = g.axis(which);
            return .{ seq.indexOf(trackOf(tl, which)).?, seq.indexOf(trackOf(end, which)).? };
        }

        /// The cell at `p` (inside the table).
        pub fn cellAt(g: *const G, p: Pos) Cell {
            return .{ .row = g.rows.at(p.row), .col = g.cols.at(p.col) };
        }

        /// Where cell `c` is now; null if a track of it is gone.
        pub fn posOf(g: *const G, c: Cell) ?Pos {
            return .{ .row = g.rows.indexOf(c.row) orelse return null, .col = g.cols.indexOf(c.col) orelse return null };
        }

        pub fn contentAt(g: *const G, c: Cell) ?Id {
            return g.content.get(c);
        }

        pub fn cellOf(g: *const G, content: Id) ?Cell {
            return g.cell_of.get(content);
        }

        /// The block cell `c`'s span covers (it is the span's top-left);
        /// null if it starts none.
        pub fn spanOf(g: *const G, c: Cell) ?Box {
            const end = g.spans.get(c) orelse return null;
            const a = g.posOf(c).?;
            const z = g.posOf(end).?;
            return .{ .row = a.row, .col = a.col, .rows = z.row - a.row + 1, .cols = z.col - a.col + 1 };
        }

        /// The top-left cell of the span covering `p`, if one does.
        pub fn coveredBy(g: *const G, p: Pos) ?Cell {
            var it = g.spans.keyIterator();
            while (it.next()) |c| if (g.spanOf(c.*).?.has(p)) return c.*;
            return null;
        }

        /// The block a range covers now (its corners in either order);
        /// null if a track naming it is gone.
        pub fn boxOf(g: *const G, r: Range) ?Box {
            const a: Pos, const z: Pos = switch (r) {
                .cells => |c| .{ g.posOf(c.a) orelse return null, g.posOf(c.b) orelse return null },
                .rows => |t| .{
                    .{ .row = g.rows.indexOf(t.a) orelse return null, .col = 0 },
                    .{ .row = g.rows.indexOf(t.b) orelse return null, .col = g.cols.len() -| 1 },
                },
                .cols => |t| .{
                    .{ .row = 0, .col = g.cols.indexOf(t.a) orelse return null },
                    .{ .row = g.rows.len() -| 1, .col = g.cols.indexOf(t.b) orelse return null },
                },
            };
            const r0 = @min(a.row, z.row);
            const c0 = @min(a.col, z.col);
            return .{ .row = r0, .col = c0, .rows = @max(a.row, z.row) - r0 + 1, .cols = @max(a.col, z.col) - c0 + 1 };
        }

        /// Kept range `id` as it is now; null if it is not kept (or was
        /// dropped: a reference to it reads `#REF!`).
        pub fn rangeOf(g: *const G, id: Id) ?Range {
            return g.ranges.get(id);
        }

        /// The cell `dr` rows and `dc` columns from `c`; null past the
        /// table's edge.
        pub fn step(g: *const G, c: Cell, dr: i64, dc: i64) ?Cell {
            const p = g.posOf(c) orelse return null;
            const r = @as(i64, p.row) + dr;
            const k = @as(i64, p.col) + dc;
            if (r < 0 or k < 0 or r >= g.rows.len() or k >= g.cols.len()) return null;
            return g.cellAt(.{ .row = @intCast(r), .col = @intCast(k) });
        }

        /// Where Ctrl+arrow goes from `c` along `which` (forward: down or
        /// right), as Excel does: from content into content, to the last
        /// of that run; otherwise to the next cell with content; with none,
        /// to the table's edge.
        pub fn edge(g: *const G, c: Cell, which: Axis, forward: bool) Cell {
            const p = g.posOf(c).?;
            const len = g.axis(which).len();
            var i: i64 = if (which == .rows) p.row else p.col;
            const d: i64 = if (forward) 1 else -1;
            const at = struct {
                fn f(t: *const G, q: Pos, w: Axis, k: i64) ?Id {
                    if (k < 0 or k >= t.axis(w).len()) return null;
                    var x = q;
                    if (w == .rows) x.row = @intCast(k) else x.col = @intCast(k);
                    return t.content.get(t.cellAt(x));
                }
                fn cell(t: *const G, q: Pos, w: Axis, k: i64) Cell {
                    var x = q;
                    if (w == .rows) x.row = @intCast(k) else x.col = @intCast(k);
                    return t.cellAt(x);
                }
            };
            if (len == 0) return c;
            const here = at.f(g, p, which, i) != null;
            const next = at.f(g, p, which, i + d) != null;
            if (here and next) {
                while (at.f(g, p, which, i + d) != null) i += d;
                return at.cell(g, p, which, i);
            }
            i += d;
            while (i >= 0 and i < len) : (i += d) {
                if (at.f(g, p, which, i) != null) return at.cell(g, p, which, i);
            }
            return at.cell(g, p, which, if (forward) len - 1 else 0);
        }

        /// The first cell along track `track` (a row when `which` is
        /// `.rows`: its cells left to right; a column: top to bottom)
        /// whose content `match` accepts.
        pub fn find(g: *const G, which: Axis, track: Id, ctx: anytype, comptime match: fn (@TypeOf(ctx), Id) bool) ?Cell {
            const other: Axis = if (which == .rows) .cols else .rows;
            if (!g.axis(which).contains(track)) return null;
            const seq = g.axis(other);
            for (0..seq.len()) |k| {
                const t = seq.at(@intCast(k));
                const c: Cell = if (which == .rows) .{ .row = track, .col = t } else .{ .row = t, .col = track };
                if (g.content.get(c)) |id| if (match(ctx, id)) return c;
            }
            return null;
        }

        // ------------------------------------------------------ changing

        /// Inserts tracks `ids` on `which` before index `at`. A span the
        /// new tracks fall inside grows over them (Excel).
        pub fn insertTracks(g: *G, gpa: Allocator, which: Axis, at: u32, ids: []const Id) Error!void {
            try g.axisMut(which).insert(gpa, at, ids);
            g.generation += 1;
        }

        /// Removes `n` tracks on `which` from index `at`, and the content
        /// on them. A span whose far end goes ends on the last track before
        /// it that stays (Excel shrinks a merge); one whose top-left goes
        /// is dropped; one left a single cell ends.
        pub fn removeTracks(g: *G, gpa: Allocator, which: Axis, at: u32, n: u32) Error!void {
            const seq = g.axisMut(which);
            if (@as(u64, at) + n > seq.len()) return error.OutOfRange;
            var fixes: std.ArrayList(struct { Cell, ?Cell }) = .empty;
            defer fixes.deinit(gpa);
            var it = g.spans.iterator();
            while (it.next()) |e| {
                const tl = e.key_ptr.*;
                var end = e.value_ptr.*;
                const tl_i, const end_i = g.spanExtent(which, tl, end);
                if (tl_i >= at and tl_i < at + n) {
                    try fixes.append(gpa, .{ tl, null });
                    continue;
                }
                if (end_i < at) continue;
                var k = end_i;
                while (k >= at and k < at + n) k -= 1;
                if (k == end_i) continue;
                if (which == .rows) end.row = seq.at(k) else end.col = seq.at(k);
                const one = end.row == tl.row and end.col == tl.col;
                try fixes.append(gpa, .{ tl, if (one) null else end });
            }
            var range_fixes: std.ArrayList(struct { Id, ?Range }) = .empty;
            defer range_fixes.deinit(gpa);
            var ri = g.ranges.iterator();
            while (ri.next()) |e| {
                const r2 = g.shrunk(e.value_ptr.*, which, at, n);
                if (r2 == null or !std.meta.eql(r2.?, e.value_ptr.*)) try range_fixes.append(gpa, .{ e.key_ptr.*, r2 });
            }
            var gone: std.ArrayList(Cell) = .empty;
            defer gone.deinit(gpa);
            var ci = g.content.keyIterator();
            while (ci.next()) |c| {
                const i = seq.indexOf(trackOf(c.*, which)).?;
                if (i >= at and i < at + n) try gone.append(gpa, c.*);
            }
            try seq.remove(gpa, at, n);
            for (gone.items) |c| {
                const id = g.content.get(c).?;
                _ = g.content.remove(c);
                _ = g.cell_of.remove(id);
            }
            for (fixes.items) |f| {
                if (f[1]) |end| {
                    g.spans.getPtr(f[0]).?.* = end;
                } else _ = g.spans.remove(f[0]);
            }
            for (range_fixes.items) |f| {
                if (f[1]) |r| {
                    g.ranges.getPtr(f[0]).?.* = r;
                } else _ = g.ranges.remove(f[0]);
            }
            g.generation += 1;
        }

        /// Range `r` once `n` tracks on `which` from `at` are removed
        /// (read before they are): an end on a removed track comes in to
        /// the nearest track left inside the range; null when nothing of
        /// it is left.
        pub fn shrunk(g: *const G, r: Range, which: Axis, at: u32, n: u32) ?Range {
            const seq = g.axis(which);
            switch (r) {
                .rows => |t| {
                    if (which != .rows) return r;
                    const e = survive(seq, t.a, t.b, at, n) orelse return null;
                    return .{ .rows = .{ .a = e[0], .b = e[1] } };
                },
                .cols => |t| {
                    if (which != .cols) return r;
                    const e = survive(seq, t.a, t.b, at, n) orelse return null;
                    return .{ .cols = .{ .a = e[0], .b = e[1] } };
                },
                .cells => |c| {
                    const e = survive(seq, trackOf(c.a, which), trackOf(c.b, which), at, n) orelse return null;
                    var a = c.a;
                    var b = c.b;
                    if (which == .rows) {
                        a.row = e[0];
                        b.row = e[1];
                    } else {
                        a.col = e[0];
                        b.col = e[1];
                    }
                    return .{ .cells = .{ .a = a, .b = b } };
                },
            }
        }

        /// New tracks for a range's two ends `ta`, `tb` (in that order)
        /// when tracks `at .. at+n` go; null if none of it is left.
        fn survive(seq: *const Seq, ta: Id, tb: Id, at: u32, n: u32) ?[2]Id {
            const ia = seq.indexOf(ta).?;
            const ib = seq.indexOf(tb).?;
            const lo = @min(ia, ib);
            const hi = @max(ia, ib);
            const gone = struct {
                fn f(i: u32, a: u32, k: u32) bool {
                    return i >= a and i < a + k;
                }
            }.f;
            const new_lo = if (!gone(lo, at, n)) seq.at(lo) else if (at + n <= hi) seq.at(at + n) else return null;
            const new_hi = if (!gone(hi, at, n)) seq.at(hi) else if (at > lo) seq.at(at - 1) else return null;
            return if (ia <= ib) .{ new_lo, new_hi } else .{ new_hi, new_lo };
        }

        /// Keeps range `value` as `id` (replacing what `id` was), or drops
        /// it (null). Its tracks must exist.
        pub fn setRange(g: *G, gpa: Allocator, id: Id, value: ?Range) Error!void {
            const r = value orelse {
                if (g.ranges.remove(id)) g.generation += 1;
                return;
            };
            if (id == .none) return error.Duplicate;
            const ok = switch (r) {
                .cells => |c| g.posOf(c.a) != null and g.posOf(c.b) != null,
                .rows => |t| g.rows.contains(t.a) and g.rows.contains(t.b),
                .cols => |t| g.cols.contains(t.a) and g.cols.contains(t.b),
            };
            if (!ok) return error.NoSuchCell;
            try g.ranges.put(gpa, id, r);
            g.generation += 1;
        }

        /// Whether kept range `r` lies wholly inside block `b` (only a
        /// block of cells can).
        pub fn rangeInside(g: *const G, r: Range, b: Box) bool {
            const c = switch (r) {
                .cells => |c| c,
                else => return false,
            };
            return b.has(g.posOf(c.a).?) and b.has(g.posOf(c.b).?);
        }

        /// Moves `n` tracks on `which` from `from` to before `to` of the
        /// rest (`Sequence.move`), their content with them. Refused when
        /// it would take part of a span away or land inside one (Excel
        /// will not move part of a merged cell).
        pub fn moveTracks(g: *G, gpa: Allocator, which: Axis, from: u32, n: u32, to: u32) Error!void {
            const seq = g.axisMut(which);
            if (@as(u64, from) + n > seq.len() or to > seq.len() - n) return error.OutOfRange;
            var it = g.spans.iterator();
            while (it.next()) |e| {
                const lo, const hi = g.spanExtent(which, e.key_ptr.*, e.value_ptr.*);
                const in_lo = lo >= from and lo < from + n;
                const in_hi = hi >= from and hi < from + n;
                const covers = from <= lo and hi < from + n;
                const touches = from <= hi and lo < from + n;
                if (touches and !covers) return error.SplitsSpan;
                if (in_lo and in_hi) continue;
                // The span stays: where it is once the moved tracks are out.
                const lo2 = if (lo >= from + n) lo - n else lo;
                const hi2 = if (hi >= from + n) hi - n else hi;
                if (to > lo2 and to <= hi2) return error.SplitsSpan;
            }
            try seq.move(gpa, from, n, to);
            g.generation += 1;
        }

        /// Places `content` (new to the table) in empty cell `cell`.
        pub fn place(g: *G, gpa: Allocator, cell: Cell, content: Id) Error!void {
            if (g.posOf(cell) == null) return error.NoSuchCell;
            if (content == .none or g.cell_of.contains(content)) return error.Duplicate;
            if (g.content.contains(cell)) return error.Occupied;
            try g.content.ensureUnusedCapacity(gpa, 1);
            try g.cell_of.ensureUnusedCapacity(gpa, 1);
            g.content.putAssumeCapacity(cell, content);
            g.cell_of.putAssumeCapacity(content, cell);
            g.generation += 1;
        }

        /// Takes the content in `cell` out of the table.
        pub fn take(g: *G, cell: Cell) Error!void {
            const kv = g.content.fetchRemove(cell) orelse return error.NoSuchCell;
            _ = g.cell_of.remove(kv.value);
            g.generation += 1;
        }

        /// Makes `cell` the top-left of a span to `end`, or ends its span
        /// (null, or `end` the cell itself). A span may not overlap
        /// another.
        pub fn setSpan(g: *G, gpa: Allocator, cell: Cell, end: ?Cell) Error!void {
            const a = g.posOf(cell) orelse return error.NoSuchCell;
            const e = end orelse {
                if (g.spans.remove(cell)) g.generation += 1;
                return;
            };
            const z = g.posOf(e) orelse return error.NoSuchCell;
            if (z.row < a.row or z.col < a.col) return error.OutOfRange;
            const b: Box = .{ .row = a.row, .col = a.col, .rows = z.row - a.row + 1, .cols = z.col - a.col + 1 };
            var it = g.spans.keyIterator();
            while (it.next()) |c| {
                if (std.meta.eql(c.*, cell)) continue;
                if (g.spanOf(c.*).?.overlaps(b)) return error.Overlaps;
            }
            if (b.rows == 1 and b.cols == 1) {
                _ = g.spans.remove(cell);
            } else try g.spans.put(gpa, cell, e);
            g.generation += 1;
        }

        /// Moves the content and spans of block `from`, whole, to the
        /// block of the same size at `to`. Content already in the
        /// destination (and not itself moved) is taken out, and so are
        /// spans there. A span only partly in `from` refuses the move.
        pub fn moveBlock(g: *G, gpa: Allocator, from: Box, to: Pos) Error!void {
            try g.moveBlockInner(gpa, from, to);
            g.generation += 1;
        }

        fn moveBlockInner(g: *G, gpa: Allocator, from: Box, to: Pos) Error!void {
            if (from.rows == 0 or from.cols == 0) return;
            if (@as(u64, from.row) + from.rows > g.rows.len() or @as(u64, from.col) + from.cols > g.cols.len()) return error.OutOfRange;
            if (@as(u64, to.row) + from.rows > g.rows.len() or @as(u64, to.col) + from.cols > g.cols.len()) return error.OutOfRange;
            if (from.row == to.row and from.col == to.col) return;
            const dst: Box = .{ .row = to.row, .col = to.col, .rows = from.rows, .cols = from.cols };
            // Spans: wholly inside `from` move; partly inside refuses.
            var moved_spans: std.ArrayList(struct { Pos, Pos }) = .empty;
            defer moved_spans.deinit(gpa);
            var dropped_spans: std.ArrayList(Cell) = .empty;
            defer dropped_spans.deinit(gpa);
            var it = g.spans.keyIterator();
            while (it.next()) |c| {
                const b = g.spanOf(c.*).?;
                const inside = b.row >= from.row and b.col >= from.col and b.row + b.rows <= from.row + from.rows and b.col + b.cols <= from.col + from.cols;
                if (inside) {
                    try moved_spans.append(gpa, .{ .{ .row = b.row, .col = b.col }, .{ .row = b.row + b.rows - 1, .col = b.col + b.cols - 1 } });
                } else if (b.overlaps(from)) {
                    return error.SplitsSpan;
                } else if (b.overlaps(dst)) {
                    try dropped_spans.append(gpa, c.*);
                }
            }
            // Ranges wholly inside `from` move with it (Excel); others stay.
            var moved_ranges: std.ArrayList(struct { Id, Pos, Pos }) = .empty;
            defer moved_ranges.deinit(gpa);
            var ri = g.ranges.iterator();
            while (ri.next()) |e| {
                if (!g.rangeInside(e.value_ptr.*, from)) continue;
                const c = e.value_ptr.cells;
                try moved_ranges.append(gpa, .{ e.key_ptr.*, g.posOf(c.a).?, g.posOf(c.b).? });
            }
            // Content taken out of `from`, then out of the destination,
            // then put down.
            const Taken = struct { at: Pos, id: Id };
            var taken: std.ArrayList(Taken) = .empty;
            defer taken.deinit(gpa);
            for (0..from.rows) |r| for (0..from.cols) |c| {
                const p: Pos = .{ .row = from.row + @as(u32, @intCast(r)), .col = from.col + @as(u32, @intCast(c)) };
                const cell = g.cellAt(p);
                if (g.content.fetchRemove(cell)) |kv| {
                    _ = g.cell_of.remove(kv.value);
                    try taken.append(gpa, .{ .at = p, .id = kv.value });
                }
            };
            for (0..dst.rows) |r| for (0..dst.cols) |c| {
                const cell = g.cellAt(.{ .row = dst.row + @as(u32, @intCast(r)), .col = dst.col + @as(u32, @intCast(c)) });
                if (g.content.fetchRemove(cell)) |kv| _ = g.cell_of.remove(kv.value);
            };
            const dr = @as(i64, to.row) - from.row;
            const dc = @as(i64, to.col) - from.col;
            const shift = struct {
                fn f(p: Pos, r: i64, c: i64) Pos {
                    return .{ .row = @intCast(@as(i64, p.row) + r), .col = @intCast(@as(i64, p.col) + c) };
                }
            }.f;
            for (taken.items) |t| {
                const cell = g.cellAt(shift(t.at, dr, dc));
                try g.content.put(gpa, cell, t.id);
                try g.cell_of.put(gpa, t.id, cell);
            }
            for (dropped_spans.items) |c| _ = g.spans.remove(c);
            for (moved_spans.items) |sp| _ = g.spans.remove(g.cellAt(sp[0]));
            for (moved_spans.items) |sp| try g.spans.put(gpa, g.cellAt(shift(sp[0], dr, dc)), g.cellAt(shift(sp[1], dr, dc)));
            for (moved_ranges.items) |m| g.ranges.getPtr(m[0]).?.* = .{ .cells = .{ .a = g.cellAt(shift(m[1], dr, dc)), .b = g.cellAt(shift(m[2], dr, dc)) } };
        }

        /// Whether `o` has the same tracks in the same order and the same
        /// content and spans in the same cells.
        pub fn eql(g: *const G, o: *const G) bool {
            if (!g.rows.eql(&o.rows) or !g.cols.eql(&o.cols)) return false;
            if (g.content.count() != o.content.count() or g.spans.count() != o.spans.count()) return false;
            var it = g.content.iterator();
            while (it.next()) |e| if (o.content.get(e.key_ptr.*) != e.value_ptr.*) return false;
            var si = g.spans.iterator();
            while (si.next()) |e| {
                const end = o.spans.get(e.key_ptr.*) orelse return false;
                if (!std.meta.eql(end, e.value_ptr.*)) return false;
            }
            if (g.ranges.count() != o.ranges.count()) return false;
            var ri = g.ranges.iterator();
            while (ri.next()) |e| {
                const r = o.ranges.get(e.key_ptr.*) orelse return false;
                if (!std.meta.eql(r, e.value_ptr.*)) return false;
            }
            return true;
        }

        pub const Invalid = error{Invalid};

        /// Both sequences' invariants; content and its places agreeing,
        /// every cell named on tracks that exist; kept ranges on tracks that
        /// exist; spans inside the table,
        /// not overlapping.
        pub fn verify(g: *const G) Invalid!void {
            try g.rows.verify();
            try g.cols.verify();
            if (g.content.count() != g.cell_of.count()) return error.Invalid;
            var it = g.content.iterator();
            while (it.next()) |e| {
                if (g.posOf(e.key_ptr.*) == null) return error.Invalid;
                const back = g.cell_of.get(e.value_ptr.*) orelse return error.Invalid;
                if (!std.meta.eql(back, e.key_ptr.*)) return error.Invalid;
            }
            var si = g.spans.iterator();
            while (si.next()) |e| {
                const a = g.posOf(e.key_ptr.*) orelse return error.Invalid;
                const z = g.posOf(e.value_ptr.*) orelse return error.Invalid;
                if (z.row < a.row or z.col < a.col or (z.row == a.row and z.col == a.col)) return error.Invalid;
                const b = g.spanOf(e.key_ptr.*).?;
                var sj = g.spans.keyIterator();
                while (sj.next()) |c| {
                    if (std.meta.eql(c.*, e.key_ptr.*)) continue;
                    if (g.spanOf(c.*).?.overlaps(b)) return error.Invalid;
                }
            }
            var ri = g.ranges.iterator();
            while (ri.next()) |e| if (g.boxOf(e.value_ptr.*) == null) return error.Invalid;
        }
    };
}
