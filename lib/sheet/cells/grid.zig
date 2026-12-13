//! A grid: two axes of tracks (`axis.zig`), cells as places named by
//! their tracks, and content placed at cells (Mnemopyx, 2026-12-12; the
//! blueprint's "Cells and tiles on one grid" and "References: decisions").
//!
//! - A **cell** (`CellId`) is a place: one row track and one column
//!   track. It keeps its ID while rows and columns are inserted, removed
//!   or moved around it, and is gone when either track is removed.
//!   References name cells; positions only exist while looking one up.
//!   Cells are made when first needed (written, referred to) and are
//!   cheap: a sparse sheet holds only those.
//! - **Content** is placed at a cell: the client's own handle (a sheet's
//!   cell wrapper, a tile), and a span when it covers more than one place
//!   (merged cells, a tile spanning grid points). The span belongs to the
//!   content and moves with it. It is held as its last row and column
//!   tracks, so inserting inside it grows it and removing tracks inside
//!   shrinks it, as Excel's merged cells do.
//! - **Ranges** are interned: two corner cells, or two tracks for whole
//!   rows or columns (`3:5`, `B:D`). Their corners follow their cells; a
//!   corner removed moves to the nearest track left inside the range (the
//!   range shrinks); a range with nothing left is gone (`#REF!`).
//! - **Moving content** (cut and paste, drag) moves it to other cells and
//!   says which cell went where, so references can be retargeted; a range
//!   moved whole moves with it, one moved in part stays (Excel's rules).
//!
//! Depends on nothing of Graven: what content means is the client's.

const std = @import("std");
const axis_ = @import("axis.zig");

const Allocator = std.mem.Allocator;
pub const Axis = axis_.Axis;
pub const TrackId = axis_.TrackId;

/// A cell: a place on the grid, named by its row and column tracks.
pub const CellId = enum(u32) { none = 0, _ };

/// A range's ID (interned).
pub const RangeId = enum(u32) { _ };

/// Which axis.
pub const Dir = enum { rows, cols };

/// Content placed at a cell: the client's handle, and the last row and
/// column tracks it covers when it spans more than one place.
pub const Placement = struct {
    content: u32,
    span: ?struct { row: TrackId, col: TrackId } = null,
};

/// A range: two corner cells, or two tracks of one axis (whole rows or
/// columns), as written (corners not ordered).
pub const Range = union(enum) {
    cells: [2]CellId,
    rows: [2]TrackId,
    cols: [2]TrackId,
};

/// A range as a client saves it: which kind, and its two corner cells'
/// IDs or two tracks.
pub const SavedRange = struct {
    kind: enum(u8) { cells, rows, cols },
    a: u32,
    b: u32,

    pub fn range(s: SavedRange) Range {
        return switch (s.kind) {
            .cells => .{ .cells = .{ @enumFromInt(s.a), @enumFromInt(s.b) } },
            .rows => .{ .rows = .{ @enumFromInt(s.a), @enumFromInt(s.b) } },
            .cols => .{ .cols = .{ @enumFromInt(s.a), @enumFromInt(s.b) } },
        };
    }

    pub fn of(r: Range) SavedRange {
        return switch (r) {
            .cells => |c| .{ .kind = .cells, .a = @intFromEnum(c[0]), .b = @intFromEnum(c[1]) },
            .rows => |t| .{ .kind = .rows, .a = @intFromEnum(t[0]), .b = @intFromEnum(t[1]) },
            .cols => |t| .{ .kind = .cols, .a = @intFromEnum(t[0]), .b = @intFromEnum(t[1]) },
        };
    }
};

/// A block of positions now: first and last row, first and last column.
pub const Box = struct {
    r0: u32,
    c0: u32,
    r1: u32,
    c1: u32,

    pub fn has(b: Box, r: u32, c: u32) bool {
        return r >= b.r0 and r <= b.r1 and c >= b.c0 and c <= b.c1;
    }
    pub fn rows(b: Box) u32 {
        return b.r1 - b.r0 + 1;
    }
    pub fn cols(b: Box) u32 {
        return b.c1 - b.c0 + 1;
    }
};

/// A move of content from one cell to another (`moveBlock`).
pub const Moved = struct { from: CellId, to: CellId };

pub const Grid = struct {
    gpa: Allocator,
    rows: Axis,
    cols: Axis,
    /// Per cell, its row and column tracks (index 0: `none`).
    tracks: std.ArrayList([2]TrackId) = .empty,
    /// The cell at each pair of tracks.
    cell_of: std.AutoHashMapUnmanaged([2]TrackId, CellId) = .empty,
    /// Content placed at cells.
    placed: std.AutoHashMapUnmanaged(CellId, Placement) = .empty,
    ranges: std.ArrayList(Range) = .empty,
    /// Per range, whether it is gone (nothing of it left).
    gone: std.ArrayList(bool) = .empty,
    range_of: std.AutoHashMapUnmanaged(Range, RangeId) = .empty,
    /// Bumped by every structural edit (positions changed).
    generation: u64 = 0,

    pub fn init(gpa: Allocator, n_rows: u32, n_cols: u32) Allocator.Error!Grid {
        var g: Grid = .{ .gpa = gpa, .rows = try .init(gpa), .cols = undefined };
        errdefer g.rows.deinit();
        g.cols = try .init(gpa);
        errdefer g.cols.deinit();
        try g.tracks.append(gpa, .{ .none, .none });
        _ = try g.rows.insert(0, n_rows);
        _ = try g.cols.insert(0, n_cols);
        return g;
    }

    /// A grid whose rows and columns are the tracks a client kept (a
    /// sheet's, saved with it), in order; `next` above every ID.
    /// `cells`: the cells made so far, by their tracks, in order of their
    /// IDs (from 1), so references saved by cell ID find them again;
    /// `ranges` the same for ranges (IDs from 0).
    pub fn initTracks(gpa: Allocator, rows: []const u32, cols: []const u32, next: u32, cells: []const [2]u32, ranges: []const SavedRange) Allocator.Error!Grid {
        var g: Grid = .{ .gpa = gpa, .rows = try .initIds(gpa, rows, next), .cols = undefined };
        errdefer g.rows.deinit();
        g.cols = try .initIds(gpa, cols, next);
        errdefer g.deinit();
        try g.tracks.append(gpa, .{ .none, .none });
        for (cells) |c| {
            const r: TrackId = @enumFromInt(c[0]);
            const k: TrackId = @enumFromInt(c[1]);
            const gop = try g.cell_of.getOrPut(gpa, .{ r, k });
            const id: CellId = @enumFromInt(g.tracks.items.len);
            if (!gop.found_existing) gop.value_ptr.* = id;
            try g.tracks.append(gpa, .{ r, k });
        }
        for (ranges) |sr| {
            const r = sr.range();
            const gop = try g.range_of.getOrPut(gpa, r);
            if (!gop.found_existing) gop.value_ptr.* = @enumFromInt(g.ranges.items.len);
            try g.ranges.append(gpa, r);
            try g.gone.append(gpa, false);
        }
        return g;
    }

    /// Range `id` as a client keeps it (`SavedRange`).
    pub fn saved(g: *const Grid, id: RangeId) SavedRange {
        return .of(g.rangeOf(id));
    }

    pub fn deinit(g: *Grid) void {
        g.rows.deinit();
        g.cols.deinit();
        g.tracks.deinit(g.gpa);
        g.cell_of.deinit(g.gpa);
        g.placed.deinit(g.gpa);
        g.ranges.deinit(g.gpa);
        g.gone.deinit(g.gpa);
        g.range_of.deinit(g.gpa);
    }

    pub fn axis(g: *Grid, d: Dir) *Axis {
        return if (d == .rows) &g.rows else &g.cols;
    }
    fn axisC(g: *const Grid, d: Dir) *const Axis {
        return if (d == .rows) &g.rows else &g.cols;
    }

    // ------------------------------------------------------------ cells

    /// The cell at row and column tracks `r`, `c` (made if need be).
    pub fn cellOn(g: *Grid, r: TrackId, c: TrackId) Allocator.Error!CellId {
        const gop = try g.cell_of.getOrPut(g.gpa, .{ r, c });
        if (gop.found_existing) return gop.value_ptr.*;
        errdefer _ = g.cell_of.remove(.{ r, c });
        const id: CellId = @enumFromInt(g.tracks.items.len);
        try g.tracks.append(g.gpa, .{ r, c });
        gop.value_ptr.* = id;
        return id;
    }

    /// The cell at position `row`, `col` now (made if need be).
    pub fn cellAt(g: *Grid, row: u32, col: u32) Allocator.Error!CellId {
        return g.cellOn(g.rows.at(row), g.cols.at(col));
    }

    /// The cell at a position, if it was ever made.
    pub fn peek(g: *const Grid, row: u32, col: u32) ?CellId {
        return g.cell_of.get(.{ g.rows.at(row), g.cols.at(col) });
    }

    /// A cell's row and column tracks.
    pub fn tracksOf(g: *const Grid, id: CellId) [2]TrackId {
        return g.tracks.items[@intFromEnum(id)];
    }

    /// A cell's position now; null: a track of it was removed.
    pub fn pos(g: *const Grid, id: CellId) ?[2]u32 {
        const i = @intFromEnum(id);
        if (i == 0 or i >= g.tracks.items.len) return null;
        const t = g.tracks.items[i];
        return .{ g.rows.rank(t[0]) orelse return null, g.cols.rank(t[1]) orelse return null };
    }

    /// Whether a cell is still on the grid.
    pub fn alive(g: *const Grid, id: CellId) bool {
        return g.pos(id) != null;
    }

    /// The cell `dr` rows down and `dc` columns across from `id`, by
    /// position now (made if need be); null: off the grid, or `id` gone.
    pub fn step(g: *Grid, id: CellId, dr: i64, dc: i64) Allocator.Error!?CellId {
        const p = g.pos(id) orelse return null;
        const r = @as(i64, p[0]) + dr;
        const c = @as(i64, p[1]) + dc;
        if (r < 0 or c < 0 or r >= g.rows.len() or c >= g.cols.len()) return null;
        return try g.cellAt(@intCast(r), @intCast(c));
    }

    /// The Ctrl+arrow step from `id` towards `toward` (`.rows`: down or
    /// up by `forward`; `.cols`: right or left): from content, the last
    /// content before an empty cell; from an empty cell or the edge of a
    /// block, the next content; else the grid's edge. By position now.
    pub fn edge(g: *Grid, id: CellId, toward: Dir, forward: bool) Allocator.Error!?CellId {
        const p = g.pos(id) orelse return null;
        const along = if (toward == .rows) p[0] else p[1];
        const across = if (toward == .rows) p[1] else p[0];
        const n = g.axisC(toward).len();
        // The content's positions along this line, in order.
        var filled: std.ArrayList(u32) = .empty;
        defer filled.deinit(g.gpa);
        var it = g.placed.keyIterator();
        while (it.next()) |c| {
            const q = g.pos(c.*) orelse continue;
            const qa = if (toward == .rows) q[0] else q[1];
            const qx = if (toward == .rows) q[1] else q[0];
            if (qx == across) try filled.append(g.gpa, qa);
        }
        std.mem.sort(u32, filled.items, {}, std.sort.asc(u32));
        const isFilled = struct {
            fn f(l: []const u32, v: i64) bool {
                if (v < 0) return false;
                return std.sort.binarySearch(u32, l, @as(u32, @intCast(v)), struct {
                    fn o(a: u32, b: u32) std.math.Order {
                        return std.math.order(a, b);
                    }
                }.o) != null;
            }
        }.f;
        const d: i64 = if (forward) 1 else -1;
        var at: i64 = along;
        const last: i64 = if (forward) n - 1 else 0;
        if (at == last) return id;
        const here = isFilled(filled.items, at);
        const next = isFilled(filled.items, at + d);
        if (here and next) {
            // To the block's end.
            while (at != last and isFilled(filled.items, at + d)) at += d;
        } else {
            // To the next content, or the grid's edge.
            at += d;
            while (at != last and !isFilled(filled.items, at)) at += d;
        }
        const r: u32 = @intCast(if (toward == .rows) at else across);
        const c: u32 = @intCast(if (toward == .rows) across else at);
        return try g.cellAt(r, c);
    }

    /// The first cell along track `t` of axis `on` (a row: across its
    /// columns; a column: down its rows) whose content `match` accepts,
    /// by position now. A scan of the content (an index per track when a
    /// profile asks).
    pub fn find(g: *const Grid, on: Dir, t: TrackId, ctx: anytype, match: fn (@TypeOf(ctx), u32) bool) ?CellId {
        var best: ?CellId = null;
        var best_at: u32 = std.math.maxInt(u32);
        var it = g.placed.iterator();
        while (it.next()) |e| {
            const tr = g.tracksOf(e.key_ptr.*);
            if (tr[if (on == .rows) 0 else 1] != t) continue;
            const q = g.pos(e.key_ptr.*) orelse continue;
            const along = if (on == .rows) q[1] else q[0];
            if (along < best_at and match(ctx, e.value_ptr.content)) {
                best = e.key_ptr.*;
                best_at = along;
            }
        }
        return best;
    }

    // ---------------------------------------------------------- content

    pub fn placement(g: *const Grid, id: CellId) ?Placement {
        return g.placed.get(id);
    }

    /// Places content at cell `id` (replacing what was there).
    pub fn place(g: *Grid, id: CellId, p: Placement) Allocator.Error!void {
        try g.placed.put(g.gpa, id, p);
    }

    /// Takes content off cell `id` (what was there, if anything).
    pub fn take(g: *Grid, id: CellId) ?Placement {
        const kv = g.placed.fetchRemove(id) orelse return null;
        return kv.value;
    }

    /// The block a cell's content covers now (1 × 1 without a span).
    pub fn spanBox(g: *const Grid, id: CellId) ?Box {
        const p = g.pos(id) orelse return null;
        var b: Box = .{ .r0 = p[0], .c0 = p[1], .r1 = p[0], .c1 = p[1] };
        if (g.placed.get(id)) |pl| if (pl.span) |s| {
            b.r1 = g.rows.rank(s.row) orelse b.r1;
            b.c1 = g.cols.rank(s.col) orelse b.c1;
        };
        return b;
    }

    /// Merges block `b`: the content at its first cell spans it, and the
    /// content of the cells it covers is taken off (Mnemopyx, 2026-12-12:
    /// Excel's behaviour; undo brings it back), appended to `cleared`.
    /// A first cell with no content gets `empty` as its content.
    pub fn merge(g: *Grid, b: Box, empty: u32, cleared: *std.ArrayList(Placement)) Allocator.Error!void {
        const first = try g.cellAt(b.r0, b.c0);
        for (b.r0..b.r1 + 1) |r| for (b.c0..b.c1 + 1) |c| {
            if (r == b.r0 and c == b.c0) continue;
            const id = g.peek(@intCast(r), @intCast(c)) orelse continue;
            if (g.take(id)) |p| try cleared.append(g.gpa, p);
        };
        var p = g.placed.get(first) orelse Placement{ .content = empty };
        p.span = if (b.r1 == b.r0 and b.c1 == b.c0) null else .{ .row = g.rows.at(b.r1), .col = g.cols.at(b.c1) };
        try g.place(first, p);
    }

    /// The content whose span covers position `row`, `col` (its first
    /// cell), if any other than the cell there.
    pub fn coveredBy(g: *const Grid, row: u32, col: u32) ?CellId {
        var it = g.placed.iterator();
        while (it.next()) |e| {
            if (e.value_ptr.span == null) continue;
            const b = g.spanBox(e.key_ptr.*) orelse continue;
            if (b.has(row, col) and !(b.r0 == row and b.c0 == col)) return e.key_ptr.*;
        }
        return null;
    }

    // ------------------------------------------------------ structure

    /// Inserts `n` tracks of axis `d` before position `at`. Cells, content,
    /// spans and ranges follow their tracks: a span or range the new
    /// tracks fall inside grows.
    pub fn insert(g: *Grid, d: Dir, at: u32, n: u32) Allocator.Error!void {
        _ = try g.axis(d).insert(at, n);
        g.generation += 1;
    }

    /// Removes `n` tracks of axis `d` from position `at`. The cells on
    /// them are gone (references to them read `#REF!`), with their
    /// content (appended to `removed`, with its cell); spans and ranges
    /// with an end removed shrink to what is left, a range with nothing
    /// left is gone.
    pub fn remove(g: *Grid, d: Dir, at: u32, n: u32, removed: *std.ArrayList(struct { CellId, Placement })) Allocator.Error!void {
        const ax = g.axis(d);
        std.debug.assert(at + n <= ax.len());
        // Ranges' and spans' new ends, found while positions are old.
        const Fix = struct { k: u32, a: ?TrackId, b: ?TrackId };
        var fixes: std.ArrayList(Fix) = .empty;
        defer fixes.deinit(g.gpa);
        for (g.ranges.items, 0..) |r, k| {
            if (g.gone.items[k]) continue;
            const ends = g.rangeEnds(r, d) orelse continue;
            try fixes.append(g.gpa, .{ .k = @intCast(k), .a = g.survivor(d, ends, at, n, true), .b = g.survivor(d, ends, at, n, false) });
        }
        var span_fixes: std.ArrayList(struct { CellId, ?TrackId }) = .empty;
        defer span_fixes.deinit(g.gpa);
        var it = g.placed.iterator();
        while (it.next()) |e| {
            const s = e.value_ptr.span orelse continue;
            const b = g.spanBox(e.key_ptr.*) orelse continue;
            const lo = if (d == .rows) b.r0 else b.c0;
            const hi = if (d == .rows) b.r1 else b.c1;
            const end = if (d == .rows) s.row else s.col;
            if (hi >= at and hi < at + n) try span_fixes.append(g.gpa, .{ e.key_ptr.*, g.survivor(d, .{ lo, hi }, at, n, false) });
            _ = end;
        }
        var gone_tracks: std.AutoHashMapUnmanaged(TrackId, void) = .empty;
        defer gone_tracks.deinit(g.gpa);
        for (0..n) |_| try gone_tracks.put(g.gpa, ax.remove(at), {});
        g.generation += 1;
        // Content on removed tracks goes with them.
        var dead: std.ArrayList(CellId) = .empty;
        defer dead.deinit(g.gpa);
        var it2 = g.placed.iterator();
        while (it2.next()) |e| {
            const t = g.tracksOf(e.key_ptr.*)[if (d == .rows) 0 else 1];
            if (gone_tracks.contains(t)) try dead.append(g.gpa, e.key_ptr.*);
        }
        for (dead.items) |id| try removed.append(g.gpa, .{ id, g.take(id).? });
        for (span_fixes.items) |sf| {
            const p = g.placed.getPtr(sf[0]) orelse continue;
            const s = &(p.span orelse continue);
            if (sf[1]) |t| {
                if (d == .rows) s.row = t else s.col = t;
            }
            const b = g.spanBox(sf[0]).?;
            if (b.r0 == b.r1 and b.c0 == b.c1) p.span = null;
        }
        for (fixes.items) |f| try g.refit(f.k, d, f.a, f.b);
    }

    /// A range's two ends on axis `d` as positions (first, last), or null
    /// when it does not lie along `d` (whole columns, when removing rows).
    fn rangeEnds(g: *const Grid, r: Range, d: Dir) ?[2]u32 {
        switch (r) {
            .cells => |c| {
                const a = g.pos(c[0]) orelse return null;
                const b = g.pos(c[1]) orelse return null;
                const i: usize = if (d == .rows) 0 else 1;
                return .{ @min(a[i], b[i]), @max(a[i], b[i]) };
            },
            .rows => |t| {
                if (d != .rows) return null;
                const a = g.rows.rank(t[0]) orelse return null;
                const b = g.rows.rank(t[1]) orelse return null;
                return .{ @min(a, b), @max(a, b) };
            },
            .cols => |t| {
                if (d != .cols) return null;
                const a = g.cols.rank(t[0]) orelse return null;
                const b = g.cols.rank(t[1]) orelse return null;
                return .{ @min(a, b), @max(a, b) };
            },
        }
    }

    /// The track a range's first (`low`) or last end lands on when tracks
    /// `at .. at+n` go: itself if it stays, else the nearest left inside
    /// the range; null: nothing of the range is left.
    fn survivor(g: *const Grid, d: Dir, ends: [2]u32, at: u32, n: u32, low: bool) ?TrackId {
        const ax = g.axisC(d);
        const e = if (low) ends[0] else ends[1];
        if (e < at or e >= at + n) return ax.at(e);
        if (low) {
            if (at + n <= ends[1]) return ax.at(at + n);
        } else {
            if (at > ends[0]) return ax.at(at - 1);
        }
        return null;
    }

    /// Range `k`'s ends on axis `d` set to tracks `a` (first), `b` (last),
    /// or the range gone when nothing is left.
    fn refit(g: *Grid, k: u32, d: Dir, a: ?TrackId, b: ?TrackId) Allocator.Error!void {
        const old = g.ranges.items[k];
        if (a == null or b == null) {
            g.gone.items[k] = true;
            _ = g.range_of.remove(old);
            return;
        }
        var r = old;
        switch (r) {
            .rows, .cols => |*t| t.* = .{ a.?, b.? },
            .cells => |*c| {
                // The corners as written: which one is first along `d`.
                const i: usize = if (d == .rows) 0 else 1;
                const t0 = g.tracksOf(c[0]);
                const t1 = g.tracksOf(c[1]);
                const first_is_0 = (g.axisC(d).rank(t0[i]) orelse 0) <= (g.axisC(d).rank(t1[i]) orelse std.math.maxInt(u32));
                const new_lo = a.?;
                const new_hi = b.?;
                var n0 = t0;
                var n1 = t1;
                n0[i] = if (first_is_0) new_lo else new_hi;
                n1[i] = if (first_is_0) new_hi else new_lo;
                c.* = .{ try g.cellOn(n0[0], n0[1]), try g.cellOn(n1[0], n1[1]) };
            },
        }
        if (std.meta.eql(r, old)) return;
        _ = g.range_of.remove(old);
        g.ranges.items[k] = r;
        try g.range_of.put(g.gpa, r, @enumFromInt(k));
    }

    /// Moves the content of block `src` to the block of its size whose
    /// first cell is `dst_row`, `dst_col` (cut and paste, drag), replacing
    /// what was there (appended to `replaced`). Appends to `moved` which
    /// cell's content went where, for references to follow (Excel: every
    /// reference to a moved cell follows it, `$` or not); a range lying
    /// wholly inside `src` moves with it, others stay.
    pub fn moveBlock(g: *Grid, src: Box, dst_row: u32, dst_col: u32, moved: *std.ArrayList(Moved), replaced: *std.ArrayList(Placement)) Allocator.Error!void {
        const dr = @as(i64, dst_row) - src.r0;
        const dc = @as(i64, dst_col) - src.c0;
        // The pairs, positions now.
        var pairs: std.ArrayList(Moved) = .empty;
        defer pairs.deinit(g.gpa);
        for (src.r0..src.r1 + 1) |r| for (src.c0..src.c1 + 1) |c| {
            const from = try g.cellAt(@intCast(r), @intCast(c));
            const to = try g.cellAt(@intCast(@as(i64, @intCast(r)) + dr), @intCast(@as(i64, @intCast(c)) + dc));
            try pairs.append(g.gpa, .{ .from = from, .to = to });
        };
        // Ranges wholly inside the source move with it.
        for (g.ranges.items, 0..) |*r, k| {
            if (g.gone.items[k]) continue;
            const c = switch (r.*) {
                .cells => |c| c,
                else => continue,
            };
            const a = g.pos(c[0]) orelse continue;
            const b = g.pos(c[1]) orelse continue;
            if (!src.has(a[0], a[1]) or !src.has(b[0], b[1])) continue;
            const old = r.*;
            r.* = .{ .cells = .{
                try g.cellAt(@intCast(@as(i64, a[0]) + dr), @intCast(@as(i64, a[1]) + dc)),
                try g.cellAt(@intCast(@as(i64, b[0]) + dr), @intCast(@as(i64, b[1]) + dc)),
            } };
            _ = g.range_of.remove(old);
            try g.range_of.put(g.gpa, r.*, @enumFromInt(k));
        }
        // Content lifted, then put down (source and destination may overlap).
        var lifted: std.ArrayList(?Placement) = .empty;
        defer lifted.deinit(g.gpa);
        for (pairs.items) |p| try lifted.append(g.gpa, g.take(p.from));
        for (pairs.items, lifted.items) |p, l| {
            if (g.take(p.to)) |old| try replaced.append(g.gpa, old);
            if (l) |pl| {
                var np = pl;
                if (pl.span) |s| {
                    // The span keeps its size at the destination.
                    const er = (g.rows.rank(s.row) orelse 0);
                    const ec = (g.cols.rank(s.col) orelse 0);
                    np.span = .{
                        .row = g.rows.at(@intCast(@as(i64, er) + dr)),
                        .col = g.cols.at(@intCast(@as(i64, ec) + dc)),
                    };
                }
                try g.place(p.to, np);
            }
        }
        try moved.appendSlice(g.gpa, pairs.items);
    }

    // --------------------------------------------------------- ranges

    /// The range's ID (the same for the same range).
    pub fn range(g: *Grid, r: Range) Allocator.Error!RangeId {
        if (g.range_of.get(r)) |id| return id;
        try g.ranges.append(g.gpa, r);
        errdefer _ = g.ranges.pop();
        try g.gone.append(g.gpa, false);
        errdefer _ = g.gone.pop();
        const id: RangeId = @enumFromInt(g.ranges.items.len - 1);
        try g.range_of.put(g.gpa, r, id);
        return id;
    }

    pub fn rangeOf(g: *const Grid, id: RangeId) Range {
        return g.ranges.items[@intFromEnum(id)];
    }

    /// A range's block now (whole rows or columns: the grid's extent
    /// across); null: gone.
    pub fn box(g: *const Grid, id: RangeId) ?Box {
        const k = @intFromEnum(id);
        if (g.gone.items[k]) return null;
        switch (g.ranges.items[k]) {
            .cells => |c| {
                const a = g.pos(c[0]) orelse return null;
                const b = g.pos(c[1]) orelse return null;
                return .{ .r0 = @min(a[0], b[0]), .c0 = @min(a[1], b[1]), .r1 = @max(a[0], b[0]), .c1 = @max(a[1], b[1]) };
            },
            .rows => |t| {
                const a = g.rows.rank(t[0]) orelse return null;
                const b = g.rows.rank(t[1]) orelse return null;
                if (g.cols.len() == 0) return null;
                return .{ .r0 = @min(a, b), .r1 = @max(a, b), .c0 = 0, .c1 = g.cols.len() - 1 };
            },
            .cols => |t| {
                const a = g.cols.rank(t[0]) orelse return null;
                const b = g.cols.rank(t[1]) orelse return null;
                if (g.rows.len() == 0) return null;
                return .{ .c0 = @min(a, b), .c1 = @max(a, b), .r0 = 0, .r1 = g.rows.len() - 1 };
            },
        }
    }

    /// The cells holding content in block `b`, row by row (by position).
    pub fn contentIn(g: *Grid, b: Box, out: *std.ArrayList(CellId)) Allocator.Error!void {
        const area = @as(u64, b.rows()) * b.cols();
        if (area <= g.placed.count()) {
            for (b.r0..b.r1 + 1) |r| for (b.c0..b.c1 + 1) |c| {
                const id = g.peek(@intCast(r), @intCast(c)) orelse continue;
                if (g.placed.contains(id)) try out.append(g.gpa, id);
            };
            return;
        }
        // A big block over sparse content: the content, filtered, sorted.
        const start = out.items.len;
        var it = g.placed.keyIterator();
        while (it.next()) |id| {
            const p = g.pos(id.*) orelse continue;
            if (b.has(p[0], p[1])) try out.append(g.gpa, id.*);
        }
        const Ctx = struct {
            g: *const Grid,
            fn lt(cx: @This(), x: CellId, y: CellId) bool {
                const a = cx.g.pos(x).?;
                const q = cx.g.pos(y).?;
                return a[0] < q[0] or (a[0] == q[0] and a[1] < q[1]);
            }
        };
        std.mem.sort(CellId, out.items[start..], Ctx{ .g = g }, Ctx.lt);
    }
};

test "grid: cells follow their tracks; spans and ranges grow and shrink" {
    const ga = std.testing.allocator;
    var g = try Grid.init(ga, 10, 5);
    defer g.deinit();
    const b3 = try g.cellAt(2, 1);
    try g.place(b3, .{ .content = 7 });
    const rng = try g.range(.{ .cells = .{ try g.cellAt(1, 1), try g.cellAt(4, 1) } }); // B2:B5
    const cols = try g.range(.{ .cols = .{ g.cols.at(1), g.cols.at(3) } }); // B:D
    // A merged C2:D3.
    var cleared: std.ArrayList(Placement) = .empty;
    defer cleared.deinit(ga);
    try g.place(try g.cellAt(2, 3), .{ .content = 9 });
    try g.merge(.{ .r0 = 1, .c0 = 2, .r1 = 2, .c1 = 3 }, 0, &cleared);
    try std.testing.expectEqual(@as(usize, 1), cleared.items.len); // D3's content cleared
    const c2 = try g.cellAt(1, 2);

    // A row inserted above row 3: B3 is now B4, B2:B5 is B2:B6, the merge
    // (rows 2..3) grows to rows 2..4.
    try g.insert(.rows, 2, 1);
    try std.testing.expectEqual([2]u32{ 3, 1 }, g.pos(b3).?);
    try std.testing.expectEqual(Box{ .r0 = 1, .c0 = 1, .r1 = 5, .c1 = 1 }, g.box(rng).?);
    try std.testing.expectEqual(Box{ .r0 = 1, .c0 = 2, .r1 = 3, .c1 = 3 }, g.spanBox(c2).?);
    // A column inserted inside B:D: B:E.
    try g.insert(.cols, 2, 1);
    try std.testing.expectEqual(Box{ .r0 = 0, .c0 = 1, .r1 = 9 + 1, .c1 = 4 }, g.box(cols).?);

    // The range's last row removed: it shrinks to B2:B5.
    var removed: std.ArrayList(struct { CellId, Placement }) = .empty;
    defer removed.deinit(ga);
    try g.remove(.rows, 5, 1, &removed);
    try std.testing.expectEqual(Box{ .r0 = 1, .c0 = 1, .r1 = 4, .c1 = 1 }, g.box(rng).?);
    // B4 (was B3) removed with its row: the cell is gone, its content listed.
    try g.remove(.rows, 3, 1, &removed);
    try std.testing.expect(!g.alive(b3));
    try std.testing.expectEqual(@as(u32, 7), removed.items[0][1].content);
    try std.testing.expectEqual(Box{ .r0 = 1, .c0 = 1, .r1 = 3, .c1 = 1 }, g.box(rng).?);
    // The whole range removed: gone.
    try g.remove(.rows, 1, 3, &removed);
    try std.testing.expect(g.box(rng) == null);
    // Column B removed from B:E: C:E, now B:D.
    try g.remove(.cols, 1, 1, &removed);
    try std.testing.expectEqual(@as(u32, 1), g.box(cols).?.c0);
    try std.testing.expectEqual(@as(u32, 3), g.box(cols).?.c1);
}

test "grid: moving content, step, edge, find" {
    const ga = std.testing.allocator;
    var g = try Grid.init(ga, 20, 4);
    defer g.deinit();
    for ([_]u32{ 0, 1, 2, 6, 7 }) |r| try g.place(try g.cellAt(r, 0), .{ .content = r + 100 });
    const a1 = try g.cellAt(0, 0);
    // Ctrl+down from A1: the block's end (A3); from there, the next
    // content (A7); from A8, the grid's edge.
    const a3 = (try g.edge(a1, .rows, true)).?;
    try std.testing.expectEqual([2]u32{ 2, 0 }, g.pos(a3).?);
    const a7 = (try g.edge(a3, .rows, true)).?;
    try std.testing.expectEqual([2]u32{ 6, 0 }, g.pos(a7).?);
    const a8 = (try g.edge(a7, .rows, true)).?;
    try std.testing.expectEqual([2]u32{ 19, 0 }, g.pos((try g.edge(a8, .rows, true)).?).?);
    try std.testing.expectEqual([2]u32{ 2, 2 }, g.pos((try g.step(a1, 2, 2)).?).?);
    try std.testing.expect((try g.step(a1, -1, 0)) == null);

    const Want = struct {
        v: u32,
        fn m(w: @This(), c: u32) bool {
            return c == w.v;
        }
    };
    try std.testing.expectEqual([2]u32{ 6, 0 }, g.pos(g.find(.cols, g.cols.at(0), Want{ .v = 106 }, Want.m).?).?);

    // A1:A3 moved to C11: content and a range inside it move; a range
    // over A1:A8 (only partly moved) stays.
    const inside = try g.range(.{ .cells = .{ a1, try g.cellAt(1, 0) } });
    const over = try g.range(.{ .cells = .{ a1, a8 } });
    var moved: std.ArrayList(Moved) = .empty;
    defer moved.deinit(ga);
    var replaced: std.ArrayList(Placement) = .empty;
    defer replaced.deinit(ga);
    try g.moveBlock(.{ .r0 = 0, .c0 = 0, .r1 = 2, .c1 = 0 }, 10, 2, &moved, &replaced);
    try std.testing.expectEqual(@as(usize, 3), moved.items.len);
    try std.testing.expect(g.placement(a1) == null);
    try std.testing.expectEqual(@as(u32, 100), g.placement(moved.items[0].to).?.content);
    try std.testing.expectEqual(Box{ .r0 = 10, .c0 = 2, .r1 = 11, .c1 = 2 }, g.box(inside).?);
    try std.testing.expectEqual(Box{ .r0 = 0, .c0 = 0, .r1 = 7, .c1 = 0 }, g.box(over).?);

    var cells: std.ArrayList(CellId) = .empty;
    defer cells.deinit(ga);
    try g.contentIn(g.box(over).?, &cells);
    try std.testing.expectEqual(@as(usize, 2), cells.items.len); // A7, A8
}
