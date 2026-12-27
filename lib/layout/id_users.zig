//! What in a model refers to an object by its ID, found by walking the
//! model's types (as the native format writes them): every `ObjectId` and
//! every reference to an object, in fields, list items, optionals and
//! union payloads. IDs are unique across a
//! model, so an ID's matches are its users, whatever kind of thing it is.
//!
//! Used to show what depends on a style and, when it is removed, to move
//! those users onto another (Mnemopyx, 2026-12-15: deleting a style moves
//! its users to the document's default).

const std = @import("std");
const ObjectId = @import("graven_core").ObjectId;
const space_list = @import("space_list.zig");
const Geometry = @import("model.zig").Geometry;

/// A user found: the model's list it is in (`regions`, `flows` …) and the
/// name of the nearest named thing around it (empty if none).
pub const Hit = struct { list: []const u8, name: []const u8 };

pub const Visit = struct {
    id: ObjectId,
    /// Each match set to this, when given.
    to: ?ObjectId = null,
    /// With `to`: that object, for the references among the matches.
    to_obj: ?space_list.Obj = null,
    /// References among the matches made none (the object is gone); IDs
    /// are left, as they name nothing then.
    drop: bool = false,
    /// A record not walked (the style itself, whose own ID matches).
    skip: ?*const anyopaque = null,
    count: usize = 0,
    hits: [12]Hit = undefined,
    n_hits: usize = 0,
    list: []const u8 = "",
    name: []const u8 = "",
    /// The model's names by core ID (objects named on core only).
    names: ?*const @import("graven_core").Texts = null,

    fn found(v: *Visit) void {
        v.count += 1;
        if (v.n_hits < v.hits.len) {
            // One entry per named thing: several fields of one track
            // naming the style are one user shown.
            for (v.hits[0..v.n_hits]) |h| if (std.mem.eql(u8, h.list, v.list) and std.mem.eql(u8, h.name, v.name)) return;
            v.hits[v.n_hits] = .{ .list = v.list, .name = v.name };
            v.n_hits += 1;
        }
    }
};

/// Fields of the model that are not its content (memory, caches, what is
/// made again on reading): not walked.
const skipped = [_][]const u8{ "arena", "revision", "sheet_context", "sheet_hold", "upgraded" };

/// Walks model `m` (a `*Model`), field by field.
pub fn walkModel(comptime M: type, m: *M, v: *Visit) void {
    @setEvalBranchQuota(1_000_000);
    if (comptime @hasField(M, "logic")) v.names = &m.logic.names;
    const s = @typeInfo(M).@"struct";
    inline for (s.field_names, s.field_types) |fname, ftype| {
        const skip = comptime blk: {
            for (skipped) |n| if (std.mem.eql(u8, n, fname)) break :blk true;
            break :blk false;
        };
        if (!skip) {
            v.list = fname;
            v.name = "";
            walk(ftype, &@field(m, fname), v);
        }
    }
}

fn isList(comptime T: type) bool {
    return @typeInfo(T) == .@"struct" and @hasField(T, "items") and @hasField(T, "capacity") and @hasDecl(T, "Slice");
}

/// Whether `T` is a reference to an object (gom4z's `Ref`).
fn isRef(comptime T: type) bool {
    return comptime @typeInfo(T) == .@"struct" and @hasDecl(T, "Target") and @hasDecl(T, "obj");
}

/// Whether what a `T` refers to has an ID.
fn refersToNamed(comptime T: type) bool {
    const Item = comptime space_list.ItemOfRef(T) orelse return false;
    return comptime @hasField(Item, "id") and @FieldType(Item, "id") == ObjectId;
}

fn walk(comptime T: type, p: *T, v: *Visit) void {
    if (T == ObjectId) {
        if (p.* == v.id) {
            v.found();
            if (v.to) |t| p.* = t;
        }
        return;
    }
    // An object of any kind: one gone is named by its ID (a constraint
    // then says it has lost it).
    if (T == Geometry) {
        if (v.id == .none or !p.is(v.id)) return;
        v.found();
        if (v.drop) p.* = p.byId();
        return;
    }
    if (comptime isRef(T)) {
        if (comptime !refersToNamed(T)) return;
        const d = space_list.deref(space_list.DataOfRef(T), p.*) orelse return;
        if (d.id != v.id) return;
        v.found();
        if (v.to_obj) |o| p.* = .of(o) else if (v.drop) p.* = .{};
        return;
    }
    switch (@typeInfo(T)) {
        .optional => |o| if (p.*) |*x| walk(o.child, x, v),
        .array => |arr| for (p) |*x| walk(arr.child, x, v),
        .pointer => |ptr| {
            if (ptr.size != .slice or ptr.child == u8) return;
            if (comptime !mayHold(ptr.child)) return;
            const items = @constCast(p.*);
            var w: usize = 0;
            for (items) |*x| {
                const before = v.count;
                walk(ptr.child, x, v);
                // As a list of references below.
                if (comptime isRef(ptr.child)) if (v.drop and v.count != before) continue;
                if (&items[w] != x) items[w] = x.*;
                w += 1;
            }
            if (w != items.len) p.* = items[0..w];
        },
        .@"union" => |u| {
            if (u.tag_type == null) return;
            switch (p.*) {
                inline else => |*payload| walk(@TypeOf(payload.*), payload, v),
            }
        },
        .@"struct" => |s| {
            if (comptime isList(T)) {
                const Item = @typeInfo(@FieldType(T, "items")).pointer.child;
                // A list of objects (`Children`): the objects' values.
                if (comptime @typeInfo(Item) == .pointer and @typeInfo(Item).pointer.size == .one) {
                    const E = @typeInfo(Item).pointer.child;
                    if (comptime !mayHold(E)) return;
                    for (p.items) |x| walk(E, x, v);
                    return;
                }
                if (comptime !mayHold(Item)) return;
                var i: usize = 0;
                while (i < p.items.len) {
                    const before = v.count;
                    walk(Item, &p.items[i], v);
                    // A list of references: one to an object gone is out.
                    if (comptime isRef(Item)) if (v.drop and v.count != before) {
                        _ = p.orderedRemove(i);
                        continue;
                    };
                    i += 1;
                }
                return;
            }
            if (comptime @hasDecl(T, "File")) return;
            if (comptime !mayHold(T)) return;
            if (v.skip) |sk| if (@as(*const anyopaque, @ptrCast(p)) == sk) return;
            const saved = v.name;
            defer v.name = saved;
            if (comptime @hasField(T, "name") and @FieldType(T, "name") == []const u8) {
                if (p.name.len > 0) v.name = p.name;
            } else if (comptime @hasField(T, "id") and @FieldType(T, "id") == @import("graven_core").Id) {
                if (v.names) |ns| if (ns.get(p.id)) |n| if (n.len > 0) {
                    v.name = n;
                };
            }
            inline for (s.field_names, s.field_types) |fname, ftype| walk(ftype, &@field(p, fname), v);
        },
        else => {},
    }
}

/// Whether a value of type T can hold an ObjectId (decided when built, so
/// the walk skips geometry, text and numbers).
fn mayHold(comptime T: type) bool {
    return comptime holds(T, 0);
}

fn holds(comptime T: type, comptime depth: usize) bool {
    if (T == ObjectId or T == Geometry or isRef(T)) return true;
    if (depth > 24) return true;
    return switch (@typeInfo(T)) {
        .optional => |o| holds(o.child, depth + 1),
        .array => |arr| holds(arr.child, depth + 1),
        .pointer => |ptr| ptr.size == .slice and ptr.child != u8 and holds(ptr.child, depth + 1),
        .@"union" => |u| blk: {
            if (u.tag_type == null) break :blk false;
            for (u.field_types) |ft| if (holds(ft, depth + 1)) break :blk true;
            break :blk false;
        },
        .@"struct" => |s| blk: {
            if (isList(T)) {
                const Item = @typeInfo(@FieldType(T, "items")).pointer.child;
                const E = if (@typeInfo(Item) == .pointer and @typeInfo(Item).pointer.size == .one) @typeInfo(Item).pointer.child else Item;
                break :blk holds(E, depth + 1);
            }
            if (@hasDecl(T, "File")) break :blk false;
            for (s.field_types) |ft| if (holds(ft, depth + 1)) break :blk true;
            break :blk false;
        },
        else => false,
    };
}
