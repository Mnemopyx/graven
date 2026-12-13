//! A model facet's actions (as `sequence/action.zig`): `set` and
//! `clear`, each undone by putting the old value back or clearing it.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Id = @import("../id.zig").Id;

pub fn Actions(comptime Tb: type) type {
    return struct {
        pub const Tag = enum(u16) { set = 1, clear = 2 };

        pub const Action = union(Tag) {
            /// `Tb.set`.
            set: struct { id: Id, value: Tb.Value },
            /// `Tb.clear`.
            clear: struct { id: Id },
        };

        pub const Error = Tb.Error;

        pub fn apply(t: *Tb, gpa: Allocator, act: Action, a: Allocator, inverse: ?*std.ArrayList(Action)) Error!void {
            const undo: ?Action = if (inverse != null) switch (act) {
                .set => |x| if (t.get(x.id)) |old| .{ .set = .{ .id = x.id, .value = old } } else .{ .clear = .{ .id = x.id } },
                .clear => |x| .{ .set = .{ .id = x.id, .value = t.get(x.id) orelse return error.NoSuchEntry } },
            } else null;
            switch (act) {
                .set => |x| try t.set(gpa, x.id, x.value),
                .clear => |x| try t.clear(x.id),
            }
            if (inverse) |list| try list.append(a, undo.?);
        }

        /// One `set` per entry, in ID order.
        pub fn program(t: *const Tb, a: Allocator, out: *std.ArrayList(Action)) Allocator.Error!void {
            const start = out.items.len;
            var it = t.iterator();
            while (it.next()) |e| try out.append(a, .{ .set = .{ .id = e.key_ptr.*, .value = e.value_ptr.* } });
            std.mem.sort(Action, out.items[start..], {}, struct {
                fn lt(_: void, x: Action, y: Action) bool {
                    return @intFromEnum(x.set.id) < @intFromEnum(y.set.id);
                }
            }.lt);
        }
    };
}

test "facet: random sets and clears, record, replay, program and undo" {
    // A spatial-like value: a placement with an optional turn.
    const Placement = struct { x: f64, y: f64, turn: ?f32 = null, layer_index: u16 = 0 };
    const Tb = @import("model.zig").Facet(Placement);
    const A = Actions(Tb);
    const Gen = struct {
        prng: std.Random.DefaultPrng,
        ids: [12]Id,
        pub fn next(g: *@This(), _: *const Tb, _: Allocator) !?A.Action {
            const rnd = g.prng.random();
            const id = g.ids[rnd.uintLessThan(usize, g.ids.len)];
            return if (rnd.uintLessThan(u8, 3) == 0)
                .{ .clear = .{ .id = id } }
            else
                .{ .set = .{ .id = id, .value = .{
                    .x = rnd.float(f64) * 100,
                    .y = rnd.float(f64) * 100,
                    .turn = if (rnd.boolean()) rnd.float(f32) else null,
                    .layer_index = rnd.int(u16),
                } } };
        }
    };
    var gen: Gen = .{ .prng = .init(5), .ids = undefined };
    Id.generateInto(std.testing.io, &gen.ids);
    try @import("../exercise.zig").exercise(Tb, A, &gen, 600);
}
