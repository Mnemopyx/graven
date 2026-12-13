//! A table of values attached by ID (Mnemopyx, 2026-12-13: properties are
//! separate models, spatial, styling and later behavioural, "attached by
//! ID" to logical objects). Core knows nothing of what the values mean:
//! a spatial model is a `Table(Placement)`, a styling model a
//! `Table(Style)`, each defined above core; this is only the storage and
//! its actions.
//!
//! A value is plain data with no pointers (checked when the table is
//! made), so the table owns it outright, an action carries it whole, and
//! `codec.zig` writes it. Text or lists a model needs are interned
//! elsewhere and named here by ID or index.
//!
//! This file is the model; Graven changes it through `action.zig`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Id = @import("../id.zig").Id;

pub fn Table(comptime T: type) type {
    comptime plain(T);
    return struct {
        const Tb = @This();
        pub const Value = T;

        gpa: Allocator,
        values: std.AutoHashMapUnmanaged(Id, T) = .empty,
        /// Bumped by every change.
        generation: u64 = 0,

        pub const Error = Allocator.Error || error{ NoSuchEntry, Duplicate };

        pub fn init(gpa: Allocator) Allocator.Error!Tb {
            return .{ .gpa = gpa };
        }

        pub fn deinit(t: *Tb) void {
            t.values.deinit(t.gpa);
        }

        pub fn get(t: *const Tb, id: Id) ?T {
            return t.values.get(id);
        }

        pub fn count(t: *const Tb) u32 {
            return t.values.count();
        }

        pub fn iterator(t: *const Tb) std.AutoHashMapUnmanaged(Id, T).Iterator {
            return t.values.iterator();
        }

        /// Gives `id` the value `v` (its first, or a new one).
        pub fn set(t: *Tb, id: Id, v: T) Error!void {
            if (id == .none) return error.Duplicate;
            try t.values.put(t.gpa, id, v);
            t.generation += 1;
        }

        /// Takes `id`'s value away.
        pub fn clear(t: *Tb, id: Id) Error!void {
            if (!t.values.remove(id)) return error.NoSuchEntry;
            t.generation += 1;
        }

        pub fn eql(t: *const Tb, o: *const Tb) bool {
            if (t.values.count() != o.values.count()) return false;
            var it = t.values.iterator();
            while (it.next()) |e| {
                const v = o.values.get(e.key_ptr.*) orelse return false;
                if (!std.meta.eql(v, e.value_ptr.*)) return false;
            }
            return true;
        }

        pub const Invalid = error{Invalid};

        pub fn verify(t: *const Tb) Invalid!void {
            if (t.values.contains(.none)) return error.Invalid;
        }
    };
}

/// Fails to compile when `T` holds a pointer (a slice among them).
fn plain(comptime T: type) void {
    switch (@typeInfo(T)) {
        .int, .float, .bool, .@"enum", .void => {},
        .@"struct" => |s| for (s.field_types) |F| plain(F),
        .@"union" => |u| for (u.field_types) |F| plain(F),
        .optional => |o| plain(o.child),
        .array => |a| plain(a.child),
        else => @compileError("an attached value must be plain data: " ++ @typeName(T)),
    }
}
