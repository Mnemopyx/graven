//! The logical grid (Mnemopyx, 2026-12-13): "The base grid is a logical
//! construct." Two sequences, its rows and its columns (`sequence.zig`),
//! and what exists where they cross. Nothing here has a size, a position in
//! space or a style: controllers and views give those, as models attached
//! by ID.
//!
//! - A **cell** has no ID of its own: it is the pair (row ID, column ID),
//!   so it stays itself when rows or columns are inserted or removed
//!   elsewhere, and an empty cell can be named.
//! - **Content** placed in a cell has an ID (made by whoever places it),
//!   which models attach to. The grid stores it and moves it, and never
//!   reads it.
//! - A **span** joins a block of cells into one, kept on its top-left cell
//!   as the cell at its far corner.
//! - A **range** names cells by their tracks (two corner cells, or two
//!   rows, or two columns), so it grows and shrinks as tracks come and go.
//!
//! Positions are 0-based indices (`Pos`); A1 and other text addresses are
//! layers above (`address/a1.zig`). The grid changes only through its
//! `Action`s, plain data with every new ID among their arguments, so a
//! record of them replays to the same grid, and `program` gives the fewest
//! that make it as it is.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Id = @import("id.zig").Id;
const sequence = @import("sequence.zig");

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
pub const Range = union(enum) {
    cells: struct { a: Cell, b: Cell },
    rows: struct { a: Id, b: Id },
    cols: struct { a: Id, b: Id },
};

/// A grid whose tracks carry `Summary` (`void` for none; a controller's
/// sizes otherwise).
pub fn Grid(comptime Summary: type) type {
    return struct {
        const G = @This();
        pub const Seq = sequence.Sequence(Summary);

        gpa: Allocator,
        rows: Seq,
        cols: Seq,
        /// The content placed in each cell that has some.
        content: std.AutoHashMapUnmanaged(Cell, Id) = .empty,
        /// Where each content is.
        cell_of: std.AutoHashMapUnmanaged(Id, Cell) = .empty,
        /// Spans: top-left cell to far-corner cell.
        spans: std.AutoHashMapUnmanaged(Cell, Cell) = .empty,

        pub const Action = union(enum) {
            /// The rows or the columns changed (new tracks' IDs given).
            rows: Seq.Action,
            cols: Seq.Action,
            /// Content `content` (new to the grid) placed in empty cell
            /// `cell`.
            place: struct { cell: Cell, content: Id },
            /// The content in `cell` taken out (gone from the grid).
            take: struct { cell: Cell },
            /// `cell` made the top-left of a span to `end`, or its span
            /// ended (null). A span may not overlap another.
            span: struct { cell: Cell, end: ?Cell },
            /// The content and spans of block `from` moved, whole, to the
            /// block of the same size at `to`. Content already in the
            /// destination (and not itself moved) is taken out. A span
            /// only partly in `from` refuses the move.
            move: struct { from: Box, to: Pos },
        };

        pub const ApplyError = Seq.ApplyError || error{ NoSuchCell, Occupied, SplitsSpan, Overlaps };

        pub fn init(gpa: Allocator) Allocator.Error!G {
            var rows = try Seq.init(gpa);
            errdefer rows.deinit();
            return .{ .gpa = gpa, .rows = rows, .cols = try Seq.init(gpa) };
        }

        pub fn deinit(g: *G) void {
            g.rows.deinit();
            g.cols.deinit();
            g.content.deinit(g.gpa);
            g.cell_of.deinit(g.gpa);
            g.spans.deinit(g.gpa);
        }

        // ------------------------------------------------------ reading

        /// The cell at `p` (inside the grid).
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

        // ------------------------------------------------------ changing

        /// Carries out `act`; refused whole (nothing changed) when it does
        /// not fit the grid as it is.
        pub fn apply(g: *G, act: Action) ApplyError!void {
            switch (act) {
                .rows => |a| try g.tracks(.rows, a),
                .cols => |a| try g.tracks(.cols, a),
                .place => |pl| {
                    if (g.posOf(pl.cell) == null) return error.NoSuchCell;
                    if (pl.content == .none or g.cell_of.contains(pl.content)) return error.Duplicate;
                    if (g.content.contains(pl.cell)) return error.Occupied;
                    try g.content.put(g.gpa, pl.cell, pl.content);
                    try g.cell_of.put(g.gpa, pl.content, pl.cell);
                },
                .take => |t| {
                    const id = g.content.get(t.cell) orelse return error.NoSuchCell;
                    _ = g.content.remove(t.cell);
                    _ = g.cell_of.remove(id);
                },
                .span => |sp| {
                    const a = g.posOf(sp.cell) orelse return error.NoSuchCell;
                    const end = sp.end orelse {
                        _ = g.spans.remove(sp.cell);
                        return;
                    };
                    const z = g.posOf(end) orelse return error.NoSuchCell;
                    if (z.row < a.row or z.col < a.col) return error.OutOfRange;
                    const b: Box = .{ .row = a.row, .col = a.col, .rows = z.row - a.row + 1, .cols = z.col - a.col + 1 };
                    var it = g.spans.keyIterator();
                    while (it.next()) |c| {
                        if (std.meta.eql(c.*, sp.cell)) continue;
                        if (g.spanOf(c.*).?.overlaps(b)) return error.Overlaps;
                    }
                    if (b.rows == 1 and b.cols == 1) {
                        _ = g.spans.remove(sp.cell);
                    } else try g.spans.put(g.gpa, sp.cell, end);
                },
                .move => |mv| try g.moveBlock(mv.from, mv.to),
            }
        }

        const Which = enum { rows, cols };

        fn tracks(g: *G, which: Which, a: Seq.Action) ApplyError!void {
            const seq = if (which == .rows) &g.rows else &g.cols;
            if (a != .remove) return seq.apply(a);
            const rm = a.remove;
            if (@as(u64, rm.at) + rm.n > seq.len()) return error.OutOfRange;
            // Spans ending on a removed track end on the last track before
            // it that stays (Excel shrinks a merge); one whose top-left
            // goes is dropped; one left a single cell ends.
            var fixes: std.ArrayList(struct { Cell, ?Cell }) = .empty;
            defer fixes.deinit(g.gpa);
            var it = g.spans.iterator();
            while (it.next()) |e| {
                const tl = e.key_ptr.*;
                var end = e.value_ptr.*;
                const tl_i = seq.indexOf(if (which == .rows) tl.row else tl.col).?;
                const end_i = seq.indexOf(if (which == .rows) end.row else end.col).?;
                if (tl_i >= rm.at and tl_i < rm.at + rm.n) {
                    try fixes.append(g.gpa, .{ tl, null });
                    continue;
                }
                if (end_i < rm.at) continue;
                // Removed tracks inside the span: its far end comes back to
                // the last one that stays.
                var k = end_i;
                while (k >= rm.at and k < rm.at + rm.n) k -= 1;
                if (k == end_i) continue;
                if (which == .rows) end.row = seq.at(k) else end.col = seq.at(k);
                const one = end.row == tl.row and end.col == tl.col;
                try fixes.append(g.gpa, .{ tl, if (one) null else end });
            }
            // Content on removed tracks: gone.
            var gone: std.ArrayList(Cell) = .empty;
            defer gone.deinit(g.gpa);
            var ci = g.content.keyIterator();
            while (ci.next()) |c| {
                const i = seq.indexOf(if (which == .rows) c.row else c.col).?;
                if (i >= rm.at and i < rm.at + rm.n) try gone.append(g.gpa, c.*);
            }
            try seq.apply(a);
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
        }

        fn moveBlock(g: *G, from: Box, to: Pos) ApplyError!void {
            if (from.rows == 0 or from.cols == 0) return;
            if (@as(u64, from.row) + from.rows > g.rows.len() or @as(u64, from.col) + from.cols > g.cols.len()) return error.OutOfRange;
            if (@as(u64, to.row) + from.rows > g.rows.len() or @as(u64, to.col) + from.cols > g.cols.len()) return error.OutOfRange;
            if (from.row == to.row and from.col == to.col) return;
            const dst: Box = .{ .row = to.row, .col = to.col, .rows = from.rows, .cols = from.cols };
            // Spans: wholly inside `from` move; partly inside refuses.
            var moved_spans: std.ArrayList(struct { Pos, Pos }) = .empty;
            defer moved_spans.deinit(g.gpa);
            var dropped_spans: std.ArrayList(Cell) = .empty;
            defer dropped_spans.deinit(g.gpa);
            var it = g.spans.keyIterator();
            while (it.next()) |c| {
                const b = g.spanOf(c.*).?;
                const inside = b.row >= from.row and b.col >= from.col and b.row + b.rows <= from.row + from.rows and b.col + b.cols <= from.col + from.cols;
                if (inside) {
                    try moved_spans.append(g.gpa, .{ .{ .row = b.row, .col = b.col }, .{ .row = b.row + b.rows - 1, .col = b.col + b.cols - 1 } });
                } else if (b.overlaps(from)) {
                    return error.SplitsSpan;
                } else if (b.overlaps(dst)) {
                    try dropped_spans.append(g.gpa, c.*);
                }
            }
            // Content taken out of `from`, then out of the destination,
            // then put down.
            const Taken = struct { at: Pos, id: Id };
            var taken: std.ArrayList(Taken) = .empty;
            defer taken.deinit(g.gpa);
            for (0..from.rows) |r| for (0..from.cols) |c| {
                const p: Pos = .{ .row = from.row + @as(u32, @intCast(r)), .col = from.col + @as(u32, @intCast(c)) };
                const cell = g.cellAt(p);
                if (g.content.fetchRemove(cell)) |kv| {
                    _ = g.cell_of.remove(kv.value);
                    try taken.append(g.gpa, .{ .at = p, .id = kv.value });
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
                try g.content.put(g.gpa, cell, t.id);
                try g.cell_of.put(g.gpa, t.id, cell);
            }
            for (dropped_spans.items) |c| _ = g.spans.remove(c);
            for (moved_spans.items) |sp| _ = g.spans.remove(g.cellAt(sp[0]));
            for (moved_spans.items) |sp| try g.spans.put(g.gpa, g.cellAt(shift(sp[0], dr, dc)), g.cellAt(shift(sp[1], dr, dc)));
        }

        // ------------------------------------------------------ saving

        /// The fewest actions that make this grid from an empty one: its
        /// rows, its columns, its content in reading order, its spans.
        pub fn program(g: *const G, a: Allocator, out: *std.ArrayList(Action)) Allocator.Error!void {
            var rows: std.ArrayList(Seq.Action) = .empty;
            try g.rows.program(a, &rows);
            for (rows.items) |x| try out.append(a, .{ .rows = x });
            var cols: std.ArrayList(Seq.Action) = .empty;
            try g.cols.program(a, &cols);
            for (cols.items) |x| try out.append(a, .{ .cols = x });
            const Placed = struct { p: Pos, cell: Cell, id: Id };
            var placed: std.ArrayList(Placed) = .empty;
            var it = g.content.iterator();
            while (it.next()) |e| try placed.append(a, .{ .p = g.posOf(e.key_ptr.*).?, .cell = e.key_ptr.*, .id = e.value_ptr.* });
            const byPlace = struct {
                fn lt(_: void, x: Placed, y: Placed) bool {
                    return x.p.row < y.p.row or (x.p.row == y.p.row and x.p.col < y.p.col);
                }
            }.lt;
            std.mem.sort(Placed, placed.items, {}, byPlace);
            for (placed.items) |p| try out.append(a, .{ .place = .{ .cell = p.cell, .content = p.id } });
            var spans: std.ArrayList(Placed) = .empty;
            var si = g.spans.iterator();
            while (si.next()) |e| try spans.append(a, .{ .p = g.posOf(e.key_ptr.*).?, .cell = e.key_ptr.*, .id = .none });
            std.mem.sort(Placed, spans.items, {}, byPlace);
            for (spans.items) |s| try out.append(a, .{ .span = .{ .cell = s.cell, .end = g.spans.get(s.cell).? } });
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
            return true;
        }

        pub const Invalid = error{Invalid};

        /// Both sequences' invariants; content and its places agreeing,
        /// every cell named on tracks that exist; spans inside the grid,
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
        }
    };
}

const testing = std.testing;

fn newIds(n: usize) ![]Id {
    const ids = try testing.allocator.alloc(Id, n);
    Id.generateInto(testing.io, ids);
    return ids;
}

test "grid: cells are their tracks; content follows them through inserts, goes with removed tracks; spans shrink" {
    const G = Grid(void);
    var g = try G.init(testing.allocator);
    defer g.deinit();
    const rows = try newIds(5);
    defer testing.allocator.free(rows);
    const cols = try newIds(4);
    defer testing.allocator.free(cols);
    try g.apply(.{ .rows = .{ .insert = .{ .at = 0, .ids = rows } } });
    try g.apply(.{ .cols = .{ .insert = .{ .at = 0, .ids = cols } } });
    // Content in B3 (1, 2 from 0) and C5; a span B2:C4.
    const b3 = g.cellAt(.{ .row = 2, .col = 1 });
    const x = Id.generate(testing.io);
    try g.apply(.{ .place = .{ .cell = b3, .content = x } });
    const c5 = g.cellAt(.{ .row = 4, .col = 2 });
    const y = Id.generate(testing.io);
    try g.apply(.{ .place = .{ .cell = c5, .content = y } });
    try g.apply(.{ .span = .{ .cell = g.cellAt(.{ .row = 1, .col = 1 }), .end = g.cellAt(.{ .row = 3, .col = 2 }) } });
    try g.verify();
    // Two rows inserted at the top: B3's content is in B5 now, the same cell.
    const more = try newIds(2);
    defer testing.allocator.free(more);
    try g.apply(.{ .rows = .{ .insert = .{ .at = 0, .ids = more } } });
    try testing.expectEqual(Pos{ .row = 4, .col = 1 }, g.posOf(g.cellOf(x).?).?);
    try testing.expectEqual(x, g.contentAt(b3).?);
    // The span's last row (now index 5) removed: it shrinks to two rows.
    try g.apply(.{ .rows = .{ .remove = .{ .at = 5, .n = 1 } } });
    try testing.expectEqual(Box{ .row = 3, .col = 1, .rows = 2, .cols = 2 }, g.spanOf(g.cellAt(.{ .row = 3, .col = 1 })).?);
    try g.verify();
    // C5's row removed: its content is gone, and the cell can't be found.
    try g.apply(.{ .rows = .{ .remove = .{ .at = 5, .n = 1 } } });
    try testing.expectEqual(@as(?Cell, null), g.cellOf(y));
    try testing.expectEqual(@as(?Pos, null), g.posOf(c5));
    try g.verify();
    // A move onto content takes it out; content moved keeps its ID.
    const z = Id.generate(testing.io);
    try g.apply(.{ .place = .{ .cell = g.cellAt(.{ .row = 0, .col = 3 }), .content = z } });
    // The span (B4:C5 now, x in its B5) moved whole to C1.
    try g.apply(.{ .move = .{ .from = .{ .row = 3, .col = 1, .rows = 2, .cols = 2 }, .to = .{ .row = 0, .col = 2 } } });
    try testing.expectEqual(Pos{ .row = 1, .col = 2 }, g.posOf(g.cellOf(x).?).?);
    try testing.expectEqual(@as(?Cell, null), g.cellOf(z));
    try testing.expectEqual(Box{ .row = 0, .col = 2, .rows = 2, .cols = 2 }, g.spanOf(g.cellAt(.{ .row = 0, .col = 2 })).?);
    // A move cutting through the span is refused.
    try testing.expectError(error.SplitsSpan, g.apply(.{ .move = .{ .from = .{ .row = 1, .col = 2 }, .to = .{ .row = 4, .col = 0 } } }));
    try g.verify();
}

test "grid: random actions recorded, replayed, and the grid's program, make the same grid" {
    const codec = @import("codec.zig");
    const ga = testing.allocator;
    const G = Grid(void);
    var g = try G.init(ga);
    defer g.deinit();
    var log: std.ArrayList(u8) = .empty;
    defer log.deinit(ga);
    var prng = std.Random.DefaultPrng.init(3);
    const rnd = prng.random();
    var ids: [3]Id = undefined;
    for (0..800) |_| {
        const nr = g.rows.len();
        const nc = g.cols.len();
        const act: G.Action = switch (rnd.uintLessThan(u8, 10)) {
            0, 1 => blk: {
                Id.generateInto(testing.io, &ids);
                break :blk .{ .rows = .{ .insert = .{ .at = rnd.uintLessThan(u32, nr + 1), .ids = &ids } } };
            },
            2, 3 => blk: {
                Id.generateInto(testing.io, &ids);
                break :blk .{ .cols = .{ .insert = .{ .at = rnd.uintLessThan(u32, nc + 1), .ids = &ids } } };
            },
            4 => if (nr > 4) .{ .rows = .{ .remove = .{ .at = rnd.uintLessThan(u32, nr), .n = 1 } } } else continue,
            5 => if (nc > 4) .{ .cols = .{ .remove = .{ .at = rnd.uintLessThan(u32, nc), .n = 1 } } } else continue,
            6, 7 => if (nr > 0 and nc > 0) .{ .place = .{
                .cell = g.cellAt(.{ .row = rnd.uintLessThan(u32, nr), .col = rnd.uintLessThan(u32, nc) }),
                .content = Id.generate(testing.io),
            } } else continue,
            8 => if (nr > 2 and nc > 2) blk: {
                const r = rnd.uintLessThan(u32, nr - 1);
                const c = rnd.uintLessThan(u32, nc - 1);
                break :blk .{ .span = .{ .cell = g.cellAt(.{ .row = r, .col = c }), .end = g.cellAt(.{ .row = r + 1, .col = c + 1 }) } };
            } else continue,
            else => if (nr > 2 and nc > 2) .{ .move = .{
                .from = .{ .row = rnd.uintLessThan(u32, nr - 1), .col = rnd.uintLessThan(u32, nc - 1), .rows = 2, .cols = 2 },
                .to = .{ .row = rnd.uintLessThan(u32, nr - 1), .col = rnd.uintLessThan(u32, nc - 1) },
            } } else continue,
        };
        // Refused actions change nothing and are not recorded.
        g.apply(act) catch |e| switch (e) {
            error.Occupied, error.Overlaps, error.SplitsSpan => continue,
            else => return e,
        };
        try g.verify();
        try codec.encode(G.Action, act, ga, &log);
    }
    var arena: std.heap.ArenaAllocator = .init(ga);
    defer arena.deinit();
    var h = try G.init(ga);
    defer h.deinit();
    var r: codec.Reader = .{ .s = log.items };
    while (!r.done()) try h.apply(try codec.decode(G.Action, arena.allocator(), &r));
    try h.verify();
    try testing.expect(g.eql(&h));
    var prog: std.ArrayList(G.Action) = .empty;
    try g.program(arena.allocator(), &prog);
    var bytes: std.ArrayList(u8) = .empty;
    defer bytes.deinit(ga);
    for (prog.items) |a| try codec.encode(G.Action, a, ga, &bytes);
    var k = try G.init(ga);
    defer k.deinit();
    var pr: codec.Reader = .{ .s = bytes.items };
    while (!pr.done()) try k.apply(try codec.decode(G.Action, arena.allocator(), &pr));
    try k.verify();
    try testing.expect(g.eql(&k));
    // The program is short: two track inserts, the content, the spans.
    try testing.expectEqual(2 + g.content.count() + g.spans.count(), @as(u32, @intCast(prog.items.len)));
}
