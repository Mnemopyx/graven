//! The project's spaces as one list of typed objects (Mnemopyx,
//! 2026-12-19: the first use of the Graven Object Model, `graven_core`'s
//! `typed`). Space is the base class; canvas (and its frames), sketch,
//! sheet, flow and manufacturing plan extend it. The list is in the
//! project's order (`Model.space_order`, saved); the Browser lists it so,
//! grouping by type only when asked.
//!
//! Stage 1: each instance holds the base part (the space's ID) and an empty
//! part of its class (each a tagged Zig struct); the spaces' own data is still in the model's lists
//! of each kind, found by that ID. Later stages move each kind's data into
//! its part.

const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("graven_core");
const typed = core.typed;
pub const Header = typed.Header;
pub const TypeId = typed.TypeId;
pub const ObjectId = core.ObjectId;

/// The classes extending Space, in the order the Browser groups them.
pub const Kind = enum { canvas, sketch, sheet, flow, plan };

/// The base class: what every space has (tagged: a class of the Graven
/// Object Model).
pub const Space = struct {
    pub const object = .{};
    id: ObjectId,
};

/// Each kind's own part (empty until its data moves in).
pub const Canvas = struct {
    pub const object = .{ .extends = Space };
};
pub const Sketch = struct {
    pub const object = .{ .extends = Space };
};
pub const Sheet = struct {
    pub const object = .{ .extends = Space };
};
pub const Flow = struct {
    pub const object = .{ .extends = Space };
};
pub const Plan = struct {
    pub const object = .{ .name = "ManufacturingPlan", .extends = Space };
};

const kind_classes = .{ Canvas, Sketch, Sheet, Flow, Plan };
const kind_names = @typeInfo(Kind).@"enum".field_names;

pub const SpaceList = struct {
    types: typed.Registry = .{},
    space: TypeId = .none,
    kinds: [kind_names.len]TypeId = @splat(.none),
    /// In the project's order.
    items: std.ArrayList(*Header) = .empty,

    fn ensureTypes(l: *SpaceList, al: Allocator) Allocator.Error!void {
        if (l.space != .none) return;
        l.space = l.types.class(al, Space) catch |e| return switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            else => unreachable,
        };
        inline for (kind_classes, 0..) |C, i| {
            l.kinds[i] = l.types.class(al, C) catch |e| return switch (e) {
                error.OutOfMemory => error.OutOfMemory,
                else => unreachable,
            };
        }
    }

    pub fn typeOf(l: *const SpaceList, k: Kind) TypeId {
        return l.kinds[@intFromEnum(k)];
    }

    /// What class a space is.
    pub fn kindOf(l: *const SpaceList, h: *Header) Kind {
        inline for (kind_names, 0..) |name, i| {
            if (l.types.isA(h.type, l.kinds[i])) return @field(Kind, name);
        }
        unreachable;
    }

    pub fn idOf(l: *const SpaceList, h: *Header) ObjectId {
        return l.types.partAs(Space, h).?.id;
    }

    /// A new space of class `k` (the arena's: never freed on its own).
    fn make(l: *SpaceList, al: Allocator, k: Kind, id: ObjectId) Allocator.Error!*Header {
        const h = l.types.create(al, l.typeOf(k)) catch |e| return switch (e) {
            error.OutOfMemory => error.OutOfMemory,
            else => unreachable,
        };
        l.types.partAs(Space, h).?.* = .{ .id = id };
        return h;
    }

    /// Makes the list hold exactly `present` (each space's ID and class,
    /// grouped by class), in `order` first, the rest after in the order
    /// given; then `order` is the list's. Spaces kept are the same
    /// objects.
    pub fn sync(l: *SpaceList, al: Allocator, present: []const Entry, order: *core.Sequence(void)) !void {
        try l.ensureTypes(al);
        var by_id: std.AutoHashMapUnmanaged(ObjectId, Kind) = .empty;
        defer by_id.deinit(al);
        for (present) |e| try by_id.put(al, e.id, e.kind);
        var old: std.AutoHashMapUnmanaged(ObjectId, *Header) = .empty;
        defer old.deinit(al);
        for (l.items.items) |h| try old.put(al, l.idOf(h), h);
        var next: std.ArrayList(*Header) = .empty;
        var placed: std.AutoHashMapUnmanaged(ObjectId, void) = .empty;
        defer placed.deinit(al);
        var it = order.iterator();
        while (it.next()) |id| {
            const k = by_id.get(id) orelse continue;
            if ((try placed.getOrPut(al, id)).found_existing) continue;
            try next.append(al, try l.keepOrMake(al, &old, k, id));
        }
        for (present) |e| {
            if ((try placed.getOrPut(al, e.id)).found_existing) continue;
            try next.append(al, try l.keepOrMake(al, &old, e.kind, e.id));
        }
        l.items = next;
        // The order is the list's: what has gone dropped, what is new added.
        var same = order.len() == next.items.len;
        if (same) for (next.items, 0..) |h, i| {
            if (order.at(@intCast(i)) != l.idOf(h)) {
                same = false;
                break;
            }
        };
        if (!same) {
            order.deinit(al);
            order.* = .empty;
            for (next.items) |h| try order.insert(al, order.len(), &.{l.idOf(h)});
        }
    }

    fn keepOrMake(l: *SpaceList, al: Allocator, old: *std.AutoHashMapUnmanaged(ObjectId, *Header), k: Kind, id: ObjectId) Allocator.Error!*Header {
        if (old.get(id)) |h| if (l.types.isA(h.type, l.typeOf(k))) return h;
        return l.make(al, k, id);
    }

    /// Moves the space at `from` to `to` (both list places).
    pub fn move(l: *SpaceList, al: Allocator, from: usize, to: usize, order: *core.Sequence(void)) !void {
        const h = l.items.orderedRemove(from);
        try l.items.insert(al, to, h);
        order.deinit(al);
        order.* = .empty;
        for (l.items.items) |x| try order.insert(al, order.len(), &.{l.idOf(x)});
    }
};

pub const Entry = struct { id: ObjectId, kind: Kind };

test "kept in order, new ones after, each its class" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const al = arena.allocator();
    var l: SpaceList = .{};
    var order: core.Sequence(void) = .empty;
    const a: ObjectId = @enumFromInt(1);
    const b: ObjectId = @enumFromInt(2);
    const c: ObjectId = @enumFromInt(3);
    try l.sync(al, &.{ .{ .id = a, .kind = .canvas }, .{ .id = b, .kind = .sketch } }, &order);
    try std.testing.expectEqual(@as(usize, 2), order.len());
    const kept = l.items.items[1];
    try l.move(al, 1, 0, &order);
    try l.sync(al, &.{ .{ .id = a, .kind = .canvas }, .{ .id = b, .kind = .sketch }, .{ .id = c, .kind = .plan } }, &order);
    try std.testing.expectEqual(kept, l.items.items[0]);
    try std.testing.expectEqual(b, order.at(0));
    try std.testing.expectEqual(a, order.at(1));
    try std.testing.expectEqual(c, order.at(2));
    try std.testing.expectEqual(Kind.plan, l.kindOf(l.items.items[2]));
    try std.testing.expectEqual(Kind.sketch, l.kindOf(l.items.items[0]));
}
