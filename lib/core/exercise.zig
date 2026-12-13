//! The check every core model passes (tests only): random actions applied
//! through its action layer, each change verified; refused actions change
//! nothing; the record of actions, written as bytes and replayed into a
//! new model, makes the same model; so does its program; and undoing every
//! action by its recorded inverse goes back through each state seen, to
//! the empty model.
//!
//! A model `M` has `init(gpa)`, `deinit(gpa)`, `eql`, `verify` and a
//! `generation`, and keeps no allocator (each change is given the one it
//! was made with); its action layer `A` has `Action`, `apply(m, gpa, act,
//! a, inverse)` (inverse null: not kept; made in `a`) and `program(m, a,
//! out)`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const codec = @import("codec.zig");
const testing = std.testing;

/// `gen.next(m, a)` gives the next action to try (null: skip a step);
/// slices in it may be made in `a`, an arena kept for the whole check.
pub fn exercise(comptime M: type, comptime A: type, gen: anytype, steps: usize) !void {
    const ga = testing.allocator;
    var arena_state: std.heap.ArenaAllocator = .init(ga);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var m = try M.init(ga);
    defer m.deinit(ga);
    var log: std.ArrayList(u8) = .empty;
    defer log.deinit(ga);
    // Each applied action's inverse, and copies of the model as it was at
    // some points (made from its program), to meet again on the way back.
    var undo: std.ArrayList([]const A.Action) = .empty;
    defer undo.deinit(ga);
    const Mark = struct { at: usize, copy: M };
    var marks: std.ArrayList(Mark) = .empty;
    defer {
        for (marks.items) |*k| k.copy.deinit(ga);
        marks.deinit(ga);
    }
    var applied: usize = 0;
    var refused: usize = 0;

    for (0..steps) |step| {
        const act = (try gen.next(&m, arena)) orelse continue;
        var inv: std.ArrayList(A.Action) = .empty;
        const before = m.generation;
        A.apply(&m, ga, act, arena, &inv) catch |e| {
            if (e == error.OutOfMemory) return e;
            // Refused: nothing changed.
            try testing.expectEqual(before, m.generation);
            try testing.expectEqual(@as(usize, 0), inv.items.len);
            try m.verify();
            refused += 1;
            continue;
        };
        applied += 1;
        try m.verify();
        try codec.encode(A.Action, act, ga, &log);
        try undo.append(ga, inv.items);
        if (step % 41 == 0) try marks.append(ga, .{ .at = undo.items.len, .copy = try copyOf(M, A, &m, arena) });
    }
    try testing.expect(applied > steps / 4);

    // Replayed from the record.
    {
        var r: codec.Reader = .{ .s = log.items };
        var n = try M.init(ga);
        defer n.deinit(ga);
        while (!r.done()) try A.apply(&n, ga, try codec.decode(A.Action, arena, &r), arena, null);
        try n.verify();
        try testing.expect(m.eql(&n));
    }
    // Made again from its program, through bytes.
    {
        var prog: std.ArrayList(A.Action) = .empty;
        try A.program(&m, arena, &prog);
        var bytes: std.ArrayList(u8) = .empty;
        defer bytes.deinit(ga);
        for (prog.items) |a| try codec.encode(A.Action, a, ga, &bytes);
        var r: codec.Reader = .{ .s = bytes.items };
        var n = try M.init(ga);
        defer n.deinit(ga);
        while (!r.done()) try A.apply(&n, ga, try codec.decode(A.Action, arena, &r), arena, null);
        try n.verify();
        try testing.expect(m.eql(&n));
    }
    // Undone, action by action, by the inverses.
    var k = marks.items.len;
    while (undo.pop()) |inv| {
        for (inv) |a| try A.apply(&m, ga, a, arena, null);
        try m.verify();
        while (k > 0 and marks.items[k - 1].at > undo.items.len) k -= 1;
        if (k > 0 and marks.items[k - 1].at == undo.items.len) try testing.expect(m.eql(&marks.items[k - 1].copy));
    }
    var empty = try M.init(ga);
    defer empty.deinit(ga);
    try testing.expect(m.eql(&empty));
}

fn copyOf(comptime M: type, comptime A: type, m: *const M, arena: Allocator) !M {
    var prog: std.ArrayList(A.Action) = .empty;
    try A.program(m, arena, &prog);
    var n = try M.init(testing.allocator);
    errdefer n.deinit(testing.allocator);
    for (prog.items) |a| try A.apply(&n, testing.allocator, a, arena, null);
    return n;
}
