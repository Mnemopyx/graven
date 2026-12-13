//! A table's actions: the layer through which Graven changes a table (as
//! `sequence/action.zig` for sequences). Plain data, every new ID among
//! the arguments; tags numbered, only appended to. `apply` calls the
//! model's function and gives the actions that undo it, read from the table
//! before the change: putting back removed tracks with their content and
//! spans, content a move covered, spans it dropped. `program` gives the
//! fewest actions that make the table as it is.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Id = @import("../id.zig").Id;
const model = @import("model.zig");
const Cell = model.Cell;
const Pos = model.Pos;
const Box = model.Box;
const Axis = model.Axis;

pub fn Actions(comptime G: type) type {
    return struct {
        pub const Tag = enum(u16) {
            insert_tracks = 1,
            remove_tracks = 2,
            move_tracks = 3,
            place = 4,
            take = 5,
            span = 6,
            move_block = 7,
            range = 8,
        };

        pub const Action = union(Tag) {
            /// `G.insertTracks`.
            insert_tracks: struct { axis: Axis, at: u32, ids: []const Id },
            /// `G.removeTracks`.
            remove_tracks: struct { axis: Axis, at: u32, n: u32 },
            /// `G.moveTracks`.
            move_tracks: struct { axis: Axis, from: u32, n: u32, to: u32 },
            /// `G.place`.
            place: struct { cell: Cell, content: Id },
            /// `G.take`.
            take: struct { cell: Cell },
            /// `G.setSpan`.
            span: struct { cell: Cell, end: ?Cell },
            /// `G.moveBlock`.
            move_block: struct { from: Box, to: Pos },
            /// `G.setRange`: range `id` kept as `value`, or dropped.
            range: struct { id: Id, value: ?model.Range },
        };

        pub const Error = G.Error;

        /// Carries out `act` on `g`, whose memory is `gpa`'s. With
        /// `inverse`, appends the actions that undo it (applied in
        /// order), made in `a`. Refused whole: nothing changed, nothing appended.
        pub fn apply(g: *G, gpa: Allocator, act: Action, a: Allocator, inverse: ?*std.ArrayList(Action)) Error!void {
            var undo: std.ArrayList(Action) = .empty;
            if (inverse != null) try undoOf(g, act, a, &undo);
            switch (act) {
                .insert_tracks => |x| try g.insertTracks(gpa, x.axis, x.at, x.ids),
                .remove_tracks => |x| try g.removeTracks(gpa, x.axis, x.at, x.n),
                .move_tracks => |x| try g.moveTracks(gpa, x.axis, x.from, x.n, x.to),
                .place => |x| try g.place(gpa, x.cell, x.content),
                .take => |x| try g.take(x.cell),
                .span => |x| try g.setSpan(gpa, x.cell, x.end),
                .move_block => |x| try g.moveBlock(gpa, x.from, x.to),
                .range => |x| try g.setRange(gpa, x.id, x.value),
            }
            if (inverse) |list| try list.appendSlice(a, undo.items);
        }

        fn undoOf(g: *const G, act: Action, a: Allocator, out: *std.ArrayList(Action)) Error!void {
            switch (act) {
                .insert_tracks => |x| try out.append(a, .{ .remove_tracks = .{ .axis = x.axis, .at = x.at, .n = @intCast(x.ids.len) } }),
                .remove_tracks => |x| {
                    const seq = g.axis(x.axis);
                    if (@as(u64, x.at) + x.n > seq.len()) return error.OutOfRange;
                    const ids = try a.alloc(Id, x.n);
                    seq.slice(x.at, ids);
                    try out.append(a, .{ .insert_tracks = .{ .axis = x.axis, .at = x.at, .ids = ids } });
                    var it = g.content.iterator();
                    while (it.next()) |e| {
                        const i = seq.indexOf(G.trackOf(e.key_ptr.*, x.axis)).?;
                        if (i >= x.at and i < x.at + x.n) try out.append(a, .{ .place = .{ .cell = e.key_ptr.*, .content = e.value_ptr.* } });
                    }
                    var si = g.spans.iterator();
                    while (si.next()) |e| {
                        const lo = seq.indexOf(G.trackOf(e.key_ptr.*, x.axis)).?;
                        const hi = seq.indexOf(G.trackOf(e.value_ptr.*, x.axis)).?;
                        if (hi >= x.at and lo < x.at + x.n) try out.append(a, .{ .span = .{ .cell = e.key_ptr.*, .end = e.value_ptr.* } });
                    }
                    var ri = g.ranges.iterator();
                    while (ri.next()) |e| {
                        const r2 = g.shrunk(e.value_ptr.*, x.axis, x.at, x.n);
                        if (r2 == null or !std.meta.eql(r2.?, e.value_ptr.*)) try out.append(a, .{ .range = .{ .id = e.key_ptr.*, .value = e.value_ptr.* } });
                    }
                },
                .move_tracks => |x| try out.append(a, .{ .move_tracks = .{ .axis = x.axis, .from = x.to, .n = x.n, .to = x.from } }),
                .place => |x| try out.append(a, .{ .take = .{ .cell = x.cell } }),
                .take => |x| try out.append(a, .{ .place = .{ .cell = x.cell, .content = g.contentAt(x.cell) orelse return error.NoSuchCell } }),
                .span => |x| try out.append(a, .{ .span = .{ .cell = x.cell, .end = g.spans.get(x.cell) } }),
                .range => |x| try out.append(a, .{ .range = .{ .id = x.id, .value = g.rangeOf(x.id) } }),
                .move_block => |x| {
                    const from = x.from;
                    if (from.rows == 0 or from.cols == 0 or (from.row == x.to.row and from.col == x.to.col)) return;
                    if (@as(u64, from.row) + from.rows > g.rows.len() or @as(u64, from.col) + from.cols > g.cols.len()) return error.OutOfRange;
                    if (@as(u64, x.to.row) + from.rows > g.rows.len() or @as(u64, x.to.col) + from.cols > g.cols.len()) return error.OutOfRange;
                    const dst: Box = .{ .row = x.to.row, .col = x.to.col, .rows = from.rows, .cols = from.cols };
                    try out.append(a, .{ .move_block = .{ .from = dst, .to = .{ .row = from.row, .col = from.col } } });
                    // Content the move covers, and spans it drops.
                    for (0..dst.rows) |r| for (0..dst.cols) |c| {
                        const p: Pos = .{ .row = dst.row + @as(u32, @intCast(r)), .col = dst.col + @as(u32, @intCast(c)) };
                        if (from.has(p)) continue;
                        const cell = g.cellAt(p);
                        if (g.contentAt(cell)) |id| try out.append(a, .{ .place = .{ .cell = cell, .content = id } });
                    };
                    var it = g.spans.iterator();
                    while (it.next()) |e| {
                        const b = g.spanOf(e.key_ptr.*).?;
                        if (b.overlaps(dst) and !b.overlaps(from)) try out.append(a, .{ .span = .{ .cell = e.key_ptr.*, .end = e.value_ptr.* } });
                    }
                    // Ranges inside either block: the move back would
                    // shift those inside `dst`, so all are put back as
                    // they were.
                    var ri = g.ranges.iterator();
                    while (ri.next()) |e| {
                        if (g.rangeInside(e.value_ptr.*, from) or g.rangeInside(e.value_ptr.*, dst))
                            try out.append(a, .{ .range = .{ .id = e.key_ptr.*, .value = e.value_ptr.* } });
                    }
                },
            }
        }

        /// The fewest actions that make `g` from an empty table: its rows,
        /// its columns, its content in reading order, its spans, its kept
        /// ranges.
        pub fn program(g: *const G, a: Allocator, out: *std.ArrayList(Action)) Allocator.Error!void {
            inline for (.{ Axis.rows, Axis.cols }) |which| {
                const seq = g.axis(which);
                if (seq.len() > 0) {
                    const ids = try a.alloc(Id, seq.len());
                    seq.slice(0, ids);
                    try out.append(a, .{ .insert_tracks = .{ .axis = which, .at = 0, .ids = ids } });
                }
            }
            const Placed = struct { p: Pos, cell: Cell, id: Id };
            const byPlace = struct {
                fn lt(_: void, x: Placed, y: Placed) bool {
                    return x.p.row < y.p.row or (x.p.row == y.p.row and x.p.col < y.p.col);
                }
            }.lt;
            var placed: std.ArrayList(Placed) = .empty;
            var it = g.content.iterator();
            while (it.next()) |e| try placed.append(a, .{ .p = g.posOf(e.key_ptr.*).?, .cell = e.key_ptr.*, .id = e.value_ptr.* });
            std.mem.sort(Placed, placed.items, {}, byPlace);
            for (placed.items) |p| try out.append(a, .{ .place = .{ .cell = p.cell, .content = p.id } });
            var spans: std.ArrayList(Placed) = .empty;
            var si = g.spans.iterator();
            while (si.next()) |e| try spans.append(a, .{ .p = g.posOf(e.key_ptr.*).?, .cell = e.key_ptr.*, .id = .none });
            std.mem.sort(Placed, spans.items, {}, byPlace);
            for (spans.items) |s| try out.append(a, .{ .span = .{ .cell = s.cell, .end = g.spans.get(s.cell).? } });
            const start = out.items.len;
            var ri = g.ranges.iterator();
            while (ri.next()) |e| try out.append(a, .{ .range = .{ .id = e.key_ptr.*, .value = e.value_ptr.* } });
            std.mem.sort(Action, out.items[start..], {}, struct {
                fn lt(_: void, x: Action, y: Action) bool {
                    return @intFromEnum(x.range.id) < @intFromEnum(y.range.id);
                }
            }.lt);
        }
    };
}

const testing = std.testing;

fn firstRange(g: anytype) Id {
    var it = g.ranges.keyIterator();
    return it.next().?.*;
}

fn newIds(n: usize) ![]Id {
    const ids = try testing.allocator.alloc(Id, n);
    Id.generateInto(testing.io, ids);
    return ids;
}

test "table: cells are their tracks; content follows them through inserts, goes with removed tracks; spans shrink" {
    const G = model.Table(void);
    const gpa = testing.allocator;
    var g = try G.init(gpa);
    defer g.deinit(gpa);
    const rows = try newIds(5);
    defer testing.allocator.free(rows);
    const cols = try newIds(4);
    defer testing.allocator.free(cols);
    try g.insertTracks(gpa, .rows, 0, rows);
    try g.insertTracks(gpa, .cols, 0, cols);
    // Content in B3 (1, 2 from 0) and C5; a span B2:C4.
    const b3 = g.cellAt(.{ .row = 2, .col = 1 });
    const x = Id.generate(testing.io);
    try g.place(gpa, b3, x);
    const c5 = g.cellAt(.{ .row = 4, .col = 2 });
    const y = Id.generate(testing.io);
    try g.place(gpa, c5, y);
    try g.setSpan(gpa, g.cellAt(.{ .row = 1, .col = 1 }), g.cellAt(.{ .row = 3, .col = 2 }));
    try g.verify();
    // Two rows inserted at the top: B3's content is in B5 now, the same cell.
    const more = try newIds(2);
    defer testing.allocator.free(more);
    try g.insertTracks(gpa, .rows, 0, more);
    try testing.expectEqual(Pos{ .row = 4, .col = 1 }, g.posOf(g.cellOf(x).?).?);
    try testing.expectEqual(x, g.contentAt(b3).?);
    // The span's last row (now index 5) removed: it shrinks to two rows.
    try g.removeTracks(gpa, .rows, 5, 1);
    try testing.expectEqual(Box{ .row = 3, .col = 1, .rows = 2, .cols = 2 }, g.spanOf(g.cellAt(.{ .row = 3, .col = 1 })).?);
    try g.verify();
    // C5's row removed: its content is gone, and the cell can't be found.
    try g.removeTracks(gpa, .rows, 5, 1);
    try testing.expectEqual(@as(?Cell, null), g.cellOf(y));
    try testing.expectEqual(@as(?Pos, null), g.posOf(c5));
    try g.verify();
    // A row moved out of the span, or into it, is refused.
    try testing.expectError(error.SplitsSpan, g.moveTracks(gpa, .rows, 3, 1, 0));
    try testing.expectError(error.SplitsSpan, g.moveTracks(gpa, .rows, 0, 1, 3));
    // A move onto content takes it out; content moved keeps its ID.
    const z = Id.generate(testing.io);
    try g.place(gpa, g.cellAt(.{ .row = 0, .col = 3 }), z);
    // The span (B4:C5 now, x in its B5) moved whole to C1.
    try g.moveBlock(gpa, .{ .row = 3, .col = 1, .rows = 2, .cols = 2 }, .{ .row = 0, .col = 2 });
    try testing.expectEqual(Pos{ .row = 1, .col = 2 }, g.posOf(g.cellOf(x).?).?);
    try testing.expectEqual(@as(?Cell, null), g.cellOf(z));
    try testing.expectEqual(Box{ .row = 0, .col = 2, .rows = 2, .cols = 2 }, g.spanOf(g.cellAt(.{ .row = 0, .col = 2 })).?);
    // A move cutting through the span is refused.
    try testing.expectError(error.SplitsSpan, g.moveBlock(gpa, .{ .row = 1, .col = 2 }, .{ .row = 4, .col = 0 }));
    try g.verify();
}

test "table: random actions, refused ones, record, replay, program and undo" {
    const G = model.Table(void);
    const A = Actions(G);
    const Gen = struct {
        prng: std.Random.DefaultPrng,
        pub fn next(s: *@This(), g: *const G, a: Allocator) !?A.Action {
            const rnd = s.prng.random();
            const nr = g.rows.len();
            const nc = g.cols.len();
            const which: Axis = if (rnd.boolean()) .rows else .cols;
            const len = g.axis(which).len();
            return switch (rnd.uintLessThan(u8, 17)) {
                0, 1, 2 => blk: {
                    const ids = try a.alloc(Id, rnd.uintLessThan(usize, 3) + 1);
                    Id.generateInto(testing.io, ids);
                    break :blk .{ .insert_tracks = .{ .axis = which, .at = rnd.uintLessThan(u32, len + 1), .ids = ids } };
                },
                3 => if (len > 4) .{ .remove_tracks = .{ .axis = which, .at = rnd.uintLessThan(u32, len), .n = rnd.uintLessThan(u32, 2) + 1 } } else null,
                4 => if (len > 2) .{ .move_tracks = .{ .axis = which, .from = rnd.uintLessThan(u32, len - 1), .n = 2, .to = rnd.uintLessThan(u32, len - 1) } } else null,
                5, 6, 7 => if (nr > 0 and nc > 0) .{ .place = .{
                    .cell = g.cellAt(.{ .row = rnd.uintLessThan(u32, nr), .col = rnd.uintLessThan(u32, nc) }),
                    .content = Id.generate(testing.io),
                } } else null,
                8 => if (nr > 0 and nc > 0) .{ .take = .{ .cell = g.cellAt(.{ .row = rnd.uintLessThan(u32, nr), .col = rnd.uintLessThan(u32, nc) }) } } else null,
                9 => if (nr > 2 and nc > 2) blk: {
                    const r = rnd.uintLessThan(u32, nr - 1);
                    const c = rnd.uintLessThan(u32, nc - 1);
                    const end: ?Cell = if (rnd.uintLessThan(u8, 4) == 0) null else g.cellAt(.{ .row = r + 1, .col = c + 1 });
                    break :blk .{ .span = .{ .cell = g.cellAt(.{ .row = r, .col = c }), .end = end } };
                } else null,
                12, 13 => if (nr > 1 and nc > 1) .{ .range = .{
                    .id = if (rnd.boolean() and g.ranges.count() > 0) firstRange(g) else Id.generate(testing.io),
                    .value = switch (rnd.uintLessThan(u8, 4)) {
                        0 => .{ .rows = .{ .a = g.rows.at(rnd.uintLessThan(u32, nr)), .b = g.rows.at(rnd.uintLessThan(u32, nr)) } },
                        1 => .{ .cols = .{ .a = g.cols.at(rnd.uintLessThan(u32, nc)), .b = g.cols.at(rnd.uintLessThan(u32, nc)) } },
                        else => .{ .cells = .{
                            .a = g.cellAt(.{ .row = rnd.uintLessThan(u32, nr), .col = rnd.uintLessThan(u32, nc) }),
                            .b = g.cellAt(.{ .row = rnd.uintLessThan(u32, nr), .col = rnd.uintLessThan(u32, nc) }),
                        } },
                    },
                } } else null,
                14 => if (g.ranges.count() > 0) .{ .range = .{ .id = firstRange(g), .value = null } } else null,
                else => if (nr > 2 and nc > 2) .{ .move_block = .{
                    .from = .{ .row = rnd.uintLessThan(u32, nr - 1), .col = rnd.uintLessThan(u32, nc - 1), .rows = 2, .cols = 2 },
                    .to = .{ .row = rnd.uintLessThan(u32, nr - 1), .col = rnd.uintLessThan(u32, nc - 1) },
                } } else null,
            };
        }
    };
    var gen: Gen = .{ .prng = .init(3) };
    _ = &gen;
    try @import("../exercise.zig").exercise(G, A, &gen, 2000);
}

test "table: kept ranges follow tracks, shrink as Excel's, move whole with a block" {
    const G = model.Table(void);
    const gpa = testing.allocator;
    var g = try G.init(gpa);
    defer g.deinit(gpa);
    const rows = try newIds(6);
    defer testing.allocator.free(rows);
    const cols = try newIds(4);
    defer testing.allocator.free(cols);
    try g.insertTracks(gpa, .rows, 0, rows);
    try g.insertTracks(gpa, .cols, 0, cols);
    // B2:C5 (rows 1..4, cols 1..2) and the whole rows 3:4 (2..3).
    const r = Id.generate(testing.io);
    try g.setRange(gpa, r, .{ .cells = .{ .a = g.cellAt(.{ .row = 1, .col = 1 }), .b = g.cellAt(.{ .row = 4, .col = 2 }) } });
    const w = Id.generate(testing.io);
    try g.setRange(gpa, w, .{ .rows = .{ .a = rows[2], .b = rows[3] } });
    // Its last row removed: B2:C4.
    try g.removeTracks(gpa, .rows, 4, 1);
    try testing.expectEqual(Box{ .row = 1, .col = 1, .rows = 3, .cols = 2 }, g.boxOf(g.rangeOf(r).?).?);
    // Its first column removed: B2:B4 (what was column C).
    try g.removeTracks(gpa, .cols, 1, 1);
    try testing.expectEqual(Box{ .row = 1, .col = 1, .rows = 3, .cols = 1 }, g.boxOf(g.rangeOf(r).?).?);
    // Rows 3:4 both removed: the whole-rows range is gone.
    try g.removeTracks(gpa, .rows, 2, 2);
    try testing.expectEqual(@as(?model.Range, null), g.rangeOf(w));
    try testing.expectEqual(Box{ .row = 1, .col = 1, .rows = 1, .cols = 1 }, g.boxOf(g.rangeOf(r).?).?);
    // A block holding it moved: it moves with the block.
    try g.moveBlock(gpa, .{ .row = 0, .col = 0, .rows = 2, .cols = 2 }, .{ .row = 1, .col = 1 });
    try testing.expectEqual(Box{ .row = 2, .col = 2, .rows = 1, .cols = 1 }, g.boxOf(g.rangeOf(r).?).?);
    try g.verify();
}

test "table: step, edge (Ctrl+arrow), find" {
    const G = model.Table(void);
    const gpa = testing.allocator;
    var g = try G.init(gpa);
    defer g.deinit(gpa);
    const rows = try newIds(8);
    defer testing.allocator.free(rows);
    const cols = try newIds(2);
    defer testing.allocator.free(cols);
    try g.insertTracks(gpa, .rows, 0, rows);
    try g.insertTracks(gpa, .cols, 0, cols);
    // Column A: content in rows 1, 2, 3 and 6.
    var ids: [4]Id = undefined;
    Id.generateInto(testing.io, &ids);
    for ([_]u32{ 1, 2, 3, 6 }, ids) |r, id| try g.place(gpa, g.cellAt(.{ .row = r, .col = 0 }), id);
    const at = struct {
        fn f(t: *const G, r: u32) Cell {
            return t.cellAt(.{ .row = r, .col = 0 });
        }
    }.f;
    try testing.expectEqual(at(&g, 3), g.step(at(&g, 1), 2, 0).?);
    try testing.expectEqual(@as(?Cell, null), g.step(at(&g, 1), 0, -1));
    // From empty row 0: the next with content (1); from 1: the end of its run (3); from 3: next (6); from 6: the edge (7).
    try testing.expectEqual(at(&g, 1), g.edge(at(&g, 0), .rows, true));
    try testing.expectEqual(at(&g, 3), g.edge(at(&g, 1), .rows, true));
    try testing.expectEqual(at(&g, 6), g.edge(at(&g, 3), .rows, true));
    try testing.expectEqual(at(&g, 7), g.edge(at(&g, 6), .rows, true));
    try testing.expectEqual(at(&g, 3), g.edge(at(&g, 6), .rows, false));
    const want = ids[3];
    const found = g.find(.cols, cols[0], want, struct {
        fn m(w: Id, id: Id) bool {
            return w == id;
        }
    }.m).?;
    try testing.expectEqual(at(&g, 6), found);
}
