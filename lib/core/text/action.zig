//! Core text's actions (as `facet/action.zig`): `set` and `clear`, each
//! undone by putting the old text back or clearing it.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Id = @import("../id.zig").Id;
const Texts = @import("model.zig").Texts;

pub const Tag = enum(u16) { set = 1, clear = 2 };

pub const Action = union(Tag) {
    /// `Texts.set`.
    set: struct { id: Id, text: []const u8 },
    /// `Texts.clear`.
    clear: struct { id: Id },
};

pub const Error = Texts.Error;

/// Applies `act`; its inverse (old text copied into `a`) appended to
/// `inverse` when given.
pub fn apply(t: *Texts, gpa: Allocator, act: Action, a: Allocator, inverse: ?*std.ArrayList(Action)) Error!void {
    const undo: ?Action = if (inverse != null) switch (act) {
        .set => |x| if (t.get(x.id)) |old| .{ .set = .{ .id = x.id, .text = try a.dupe(u8, old) } } else .{ .clear = .{ .id = x.id } },
        .clear => |x| .{ .set = .{ .id = x.id, .text = try a.dupe(u8, t.get(x.id) orelse return error.NoSuchEntry) } },
    } else null;
    switch (act) {
        .set => |x| {
            if (x.id == .none) return error.Duplicate;
            // The same text again: nothing to undo either.
            if (t.get(x.id)) |old| if (std.mem.eql(u8, old, x.text)) return;
            try t.set(gpa, x.id, x.text);
        },
        .clear => |x| try t.clear(gpa, x.id),
    }
    if (inverse) |list| try list.append(a, undo.?);
}

/// One `set` per entry, in ID order (texts borrowed from `t`).
pub fn program(t: *const Texts, a: Allocator, out: *std.ArrayList(Action)) Allocator.Error!void {
    const start = out.items.len;
    var it = t.iterator();
    while (it.next()) |e| try out.append(a, .{ .set = .{ .id = e.key_ptr.*, .text = e.value_ptr.* } });
    std.mem.sort(Action, out.items[start..], {}, struct {
        fn lt(_: void, x: Action, y: Action) bool {
            return @intFromEnum(x.set.id) < @intFromEnum(y.set.id);
        }
    }.lt);
}

test "text: random sets and clears, record, replay, program and undo" {
    const words = [_][]const u8{ "", "Row1", "Panel", "Keys", "Ω label", "Row1" };
    const Gen = struct {
        prng: std.Random.DefaultPrng,
        ids: [10]Id,
        pub fn next(g: *@This(), _: *const Texts, _: Allocator) !?Action {
            const rnd = g.prng.random();
            const id = g.ids[rnd.uintLessThan(usize, g.ids.len)];
            return if (rnd.uintLessThan(u8, 3) == 0)
                .{ .clear = .{ .id = id } }
            else
                .{ .set = .{ .id = id, .text = words[rnd.uintLessThan(usize, words.len)] } };
        }
    };
    var gen: Gen = .{ .prng = .init(9), .ids = undefined };
    Id.generateInto(std.testing.io, &gen.ids);
    try @import("../exercise.zig").exercise(Texts, @This(), &gen, 600);
}
