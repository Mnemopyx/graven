//! A space store's actions (as `sequence/action.zig`): plain data, tags
//! numbered and only appended to; `apply` gives each change's inverse,
//! `program` the fewest actions that make the store as it is.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Id = @import("../id.zig").Id;

pub fn Actions(comptime S: type) type {
    return struct {
        const K = @FieldType(S.Object, "kind");

        pub const Tag = enum(u16) {
            create_space = 1,
            destroy_space = 2,
            add_layer = 3,
            remove_layer = 4,
            move_layer = 5,
            add = 6,
            remove = 7,
            move = 8,
        };

        pub const Action = union(Tag) {
            /// `S.createSpace`, its admitted kinds listed.
            create_space: struct { id: Id, admits: []const K },
            /// `S.destroySpace`.
            destroy_space: struct { id: Id },
            /// `S.addLayer`.
            add_layer: struct { space: Id, at: u32, layer: Id },
            /// `S.removeLayer`.
            remove_layer: struct { layer: Id },
            /// `S.moveLayer`.
            move_layer: struct { layer: Id, to: u32 },
            /// `S.add`.
            add: struct { layer: Id, at: u32, object: Id, kind: K },
            /// `S.remove`.
            remove: struct { object: Id },
            /// `S.move`.
            move: struct { object: Id, layer: Id, at: u32 },
        };

        pub const Error = S.Error;

        /// Carries out `act` on `s`. With `inverse`, appends the action
        /// that undoes it; slices in it are made in `a`. Refused whole.
        pub fn apply(s: *S, gpa: Allocator, act: Action, a: Allocator, inverse: ?*std.ArrayList(Action)) Error!void {
            const undo: ?Action = if (inverse != null) try undoOf(s, act, a) else null;
            switch (act) {
                .create_space => |x| try s.createSpace(gpa, x.id, .initMany(x.admits)),
                .destroy_space => |x| try s.destroySpace(gpa, x.id),
                .add_layer => |x| try s.addLayer(gpa, x.space, x.at, x.layer),
                .remove_layer => |x| try s.removeLayer(gpa, x.layer),
                .move_layer => |x| try s.moveLayer(gpa, x.layer, x.to),
                .add => |x| try s.add(gpa, x.layer, x.at, x.object, x.kind),
                .remove => |x| try s.remove(gpa, x.object),
                .move => |x| try s.move(gpa, x.object, x.layer, x.at),
            }
            if (inverse) |list| try list.append(a, undo.?);
        }

        fn undoOf(s: *const S, act: Action, a: Allocator) Error!Action {
            return switch (act) {
                .create_space => |x| .{ .destroy_space = .{ .id = x.id } },
                .destroy_space => |x| .{ .create_space = .{
                    .id = x.id,
                    .admits = try kindsList(a, (s.spaces.get(x.id) orelse return error.NoSuchSpace).admits),
                } },
                .add_layer => |x| .{ .remove_layer = .{ .layer = x.layer } },
                .remove_layer => |x| blk: {
                    const space = s.spaceOfLayer(x.layer) orelse return error.NoSuchLayer;
                    break :blk .{ .add_layer = .{ .space = space, .at = s.layersOf(space).?.indexOf(x.layer).?, .layer = x.layer } };
                },
                .move_layer => |x| blk: {
                    const space = s.spaceOfLayer(x.layer) orelse return error.NoSuchLayer;
                    break :blk .{ .move_layer = .{ .layer = x.layer, .to = s.layersOf(space).?.indexOf(x.layer).? } };
                },
                .add => |x| .{ .remove = .{ .object = x.object } },
                .remove => |x| blk: {
                    const o = s.objects.get(x.object) orelse return error.NoSuchObject;
                    break :blk .{ .add = .{ .layer = o.layer, .at = s.membersOf(o.layer).?.indexOf(x.object).?, .object = x.object, .kind = o.kind } };
                },
                .move => |x| blk: {
                    const o = s.objects.get(x.object) orelse return error.NoSuchObject;
                    break :blk .{ .move = .{ .object = x.object, .layer = o.layer, .at = s.membersOf(o.layer).?.indexOf(x.object).? } };
                },
            };
        }

        fn kindsList(a: Allocator, set: S.Kinds) Allocator.Error![]const K {
            const out = try a.alloc(K, set.count());
            var it = set.iterator();
            var i: usize = 0;
            while (it.next()) |k| : (i += 1) out[i] = k;
            return out;
        }

        /// The fewest actions that make `s` from an empty store: every
        /// space made (in ID order), then each space's layers in order,
        /// then each layer's objects in order.
        pub fn program(s: *const S, a: Allocator, out: *std.ArrayList(Action)) Allocator.Error!void {
            const ids = try a.alloc(Id, s.spaces.count());
            var it = s.spaces.keyIterator();
            var i: usize = 0;
            while (it.next()) |k| : (i += 1) ids[i] = k.*;
            std.mem.sort(Id, ids, {}, struct {
                fn lt(_: void, x: Id, y: Id) bool {
                    return @intFromEnum(x) < @intFromEnum(y);
                }
            }.lt);
            for (ids) |id| try out.append(a, .{ .create_space = .{ .id = id, .admits = try kindsList(a, s.spaces.get(id).?.admits) } });
            for (ids) |id| {
                const layers = s.layersOf(id).?;
                for (0..layers.len()) |li| {
                    const layer = layers.at(@intCast(li));
                    try out.append(a, .{ .add_layer = .{ .space = id, .at = @intCast(li), .layer = layer } });
                }
            }
            for (ids) |id| {
                const layers = s.layersOf(id).?;
                for (0..layers.len()) |li| {
                    const layer = layers.at(@intCast(li));
                    const members = s.membersOf(layer).?;
                    for (0..members.len()) |mi| {
                        const object = members.at(@intCast(mi));
                        try out.append(a, .{ .add = .{ .layer = layer, .at = @intCast(mi), .object = object, .kind = s.kindOf(object).? } });
                    }
                }
            }
        }
    };
}

const testing = std.testing;

const TestKind = enum(u8) { panel, text, grid, sketch };

test "spaces: layers, nesting, admission" {
    const S = @import("model.zig").Spaces(TestKind);
    const gpa = testing.allocator;
    var s = try S.init(gpa);
    defer s.deinit(gpa);
    var ids: [6]Id = undefined;
    Id.generateInto(testing.io, &ids);
    const canvas, const panel, const base, const top, const label, const inner = ids;
    try s.createSpace(gpa, canvas, .initMany(&.{ .panel, .text, .grid }));
    try s.createSpace(gpa, panel, .initMany(&.{ .text, .panel }));
    try s.addLayer(gpa, canvas, 0, base);
    try s.addLayer(gpa, canvas, 1, top);
    try s.add(gpa, base, 0, panel, .panel);
    try s.add(gpa, top, 0, label, .text);
    try testing.expectEqual(canvas, s.spaceOf(panel).?);
    try testing.expect(s.within(panel, canvas));
    // Not admitted; a space inside itself.
    try testing.expectError(error.NotAdmitted, s.add(gpa, top, 0, Id.generate(testing.io), .sketch));
    try s.addLayer(gpa, panel, 0, inner);
    try testing.expectError(error.NotAdmitted, s.add(gpa, inner, 0, canvas, .grid));
    try testing.expectError(error.Cycle, s.add(gpa, inner, 0, canvas, .panel));
    try testing.expectError(error.Cycle, s.move(gpa, panel, inner, 0));
    // The label moved into the panel; layers reordered.
    try s.move(gpa, label, inner, 0);
    try testing.expectEqual(panel, s.spaceOf(label).?);
    try testing.expect(s.within(label, canvas));
    try s.moveLayer(gpa, top, 0);
    try testing.expectEqual(top, s.layersOf(canvas).?.at(0));
    try testing.expectError(error.NotEmpty, s.removeLayer(gpa, base));
    try testing.expectError(error.Contained, s.destroySpace(gpa, panel));
    try s.verify();
}

test "spaces: random actions, refused ones, record, replay, program and undo" {
    const S = @import("model.zig").Spaces(TestKind);
    const A = Actions(S);
    const Gen = struct {
        prng: std.Random.DefaultPrng,
        made: std.ArrayList(Id) = .empty,
        fn pick(g: *@This(), a: Allocator, map: anytype) !?Id {
            if (map.count() == 0) return null;
            var it = map.keyIterator();
            var n = g.prng.random().uintLessThan(usize, map.count());
            while (it.next()) |k| {
                if (n == 0) return k.*;
                n -= 1;
            }
            _ = a;
            return null;
        }
        pub fn next(g: *@This(), s: *const S, a: Allocator) !?A.Action {
            const rnd = g.prng.random();
            return switch (rnd.uintLessThan(u8, 14)) {
                0 => blk: {
                    var kinds: std.ArrayList(TestKind) = .empty;
                    for (std.enums.values(TestKind)) |k| if (rnd.boolean()) try kinds.append(a, k);
                    try kinds.append(a, .panel);
                    break :blk .{ .create_space = .{ .id = Id.generate(testing.io), .admits = kinds.items } };
                },
                1 => .{ .destroy_space = .{ .id = (try g.pick(a, s.spaces)) orelse return null } },
                2, 3 => blk: {
                    const space = (try g.pick(a, s.spaces)) orelse return null;
                    break :blk .{ .add_layer = .{ .space = space, .at = rnd.uintLessThan(u32, s.layersOf(space).?.len() + 1), .layer = Id.generate(testing.io) } };
                },
                4 => .{ .remove_layer = .{ .layer = (try g.pick(a, s.layers)) orelse return null } },
                5 => .{ .move_layer = .{ .layer = (try g.pick(a, s.layers)) orelse return null, .to = rnd.uintLessThan(u32, 3) } },
                6, 7, 8 => blk: {
                    const layer = (try g.pick(a, s.layers)) orelse return null;
                    // Sometimes a space of the store, so nesting (and cycles) come up.
                    const object = if (rnd.boolean()) (try g.pick(a, s.spaces)) orelse Id.generate(testing.io) else Id.generate(testing.io);
                    const kind = std.enums.values(TestKind)[rnd.uintLessThan(usize, 4)];
                    break :blk .{ .add = .{ .layer = layer, .at = rnd.uintLessThan(u32, s.membersOf(layer).?.len() + 1), .object = object, .kind = kind } };
                },
                9 => .{ .remove = .{ .object = (try g.pick(a, s.objects)) orelse return null } },
                else => .{ .move = .{
                    .object = (try g.pick(a, s.objects)) orelse return null,
                    .layer = (try g.pick(a, s.layers)) orelse return null,
                    .at = rnd.uintLessThan(u32, 3),
                } },
            };
        }
    };
    var gen: Gen = .{ .prng = .init(11) };
    try @import("../exercise.zig").exercise(S, A, &gen, 1500);
}
