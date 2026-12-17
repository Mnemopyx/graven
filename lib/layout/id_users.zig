//! What in a model refers to an object by its ID, found by walking the
//! model's types (as the native format writes them): every `ObjectId`
//! field, list item, optional and union payload. IDs are unique across a
//! model, so an ID's matches are its users, whatever kind of thing it is.
//!
//! Used to show what depends on a style and, when it is removed, to move
//! those users onto another (Mnemopyx, 2026-12-15: deleting a style moves
//! its users to the document's default).

const std = @import("std");
const ObjectId = @import("graven_core").ObjectId;

/// A user found: the model's list it is in (`regions`, `flows` …) and the
/// name of the nearest named thing around it (empty if none).
pub const Hit = struct { list: []const u8, name: []const u8 };

pub const Visit = struct {
    id: ObjectId,
    /// Each match set to this, when given.
    to: ?ObjectId = null,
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
const skipped = [_][]const u8{ "arena", "revision", "linked", "workbooks", "workbooks_hash", "linked_hash", "linked_rev", "sheet_calc", "sheet_hold", "upgraded" };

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

fn walk(comptime T: type, p: *T, v: *Visit) void {
    if (T == ObjectId) {
        if (p.* == v.id) {
            v.found();
            if (v.to) |t| p.* = t;
        }
        return;
    }
    switch (@typeInfo(T)) {
        .optional => |o| if (p.*) |*x| walk(o.child, x, v),
        .array => |arr| for (p) |*x| walk(arr.child, x, v),
        .pointer => |ptr| {
            if (ptr.size != .slice or ptr.child == u8) return;
            if (comptime !mayHold(ptr.child)) return;
            const items = @constCast(p.*);
            for (items) |*x| walk(ptr.child, x, v);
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
                if (comptime !mayHold(Item)) return;
                for (p.items) |*x| walk(Item, x, v);
                return;
            }
            if (comptime @hasDecl(T, "File")) return;
            if (comptime !mayHold(T)) return;
            if (v.skip) |sk| if (@as(*const anyopaque, @ptrCast(p)) == sk) return;
            const saved = v.name;
            defer v.name = saved;
            if (comptime @hasField(T, "name") and @FieldType(T, "name") == []const u8) {
                if (p.name.len > 0) v.name = p.name;
            } else if (comptime @hasField(T, "uid") and @FieldType(T, "uid") == @import("graven_core").Id) {
                if (v.names) |ns| if (ns.get(p.uid)) |n| if (n.len > 0) {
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
    if (T == ObjectId) return true;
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
            if (isList(T)) break :blk holds(@typeInfo(@FieldType(T, "items")).pointer.child, depth + 1);
            if (@hasDecl(T, "File")) break :blk false;
            for (s.field_types) |ft| if (holds(ft, depth + 1)) break :blk true;
            break :blk false;
        },
        else => false,
    };
}

/// Every `ObjectId` in model `m` replaced by a fresh one, the same old
/// ID always by the same new one (`map`, old to new): references follow
/// what they name, as IDs are unique across a model. Walks every field
/// the native format writes, tables written by a hook of their own too.
pub fn remapAll(comptime M: type, m: *M, gpa: std.mem.Allocator, map: *std.AutoHashMapUnmanaged(ObjectId, ObjectId)) std.mem.Allocator.Error!void {
    @setEvalBranchQuota(1_000_000);
    var r: Remap = .{ .gpa = gpa, .map = map };
    const s = @typeInfo(M).@"struct";
    inline for (s.field_names, s.field_types) |fname, ftype| {
        const skip = comptime blk: {
            for (skipped) |n| if (std.mem.eql(u8, n, fname)) break :blk true;
            break :blk false;
        };
        if (!skip) try remap(ftype, &@field(m, fname), &r);
    }
}

const Remap = struct {
    gpa: std.mem.Allocator,
    map: *std.AutoHashMapUnmanaged(ObjectId, ObjectId),
    /// An ID the map lacks kept (else made fresh).
    keep: bool = false,
};

/// Files of model version 3 (2026-12-17): an object with both an `id`
/// and a core `uid` takes the uid as its ID, every reference to it
/// following (one ID per object from version 4).
pub fn mergeUids(comptime M: type, m: *M, gpa: std.mem.Allocator) std.mem.Allocator.Error!void {
    @setEvalBranchQuota(1_000_000);
    var map: std.AutoHashMapUnmanaged(ObjectId, ObjectId) = .empty;
    defer map.deinit(gpa);
    var r: Remap = .{ .gpa = gpa, .map = &map, .keep = true };
    const s = @typeInfo(M).@"struct";
    inline for (.{ false, true }) |apply| {
        inline for (s.field_names, s.field_types) |fname, ftype| {
            const skip = comptime blk: {
                for (skipped) |n| if (std.mem.eql(u8, n, fname)) break :blk true;
                break :blk false;
            };
            if (!skip) {
                if (apply) try remap(ftype, &@field(m, fname), &r) else try pairs(ftype, &@field(m, fname), &r);
            }
        }
    }
}

fn pairs(comptime T: type, p: *T, r: *Remap) std.mem.Allocator.Error!void {
    if (T == ObjectId) return;
    if (comptime !remapHolds(T, 0)) return;
    switch (@typeInfo(T)) {
        .optional => |o| if (p.*) |*x| try pairs(o.child, x, r),
        .array => |arr| for (p) |*x| try pairs(arr.child, x, r),
        .pointer => |ptr| {
            if (ptr.size != .slice or ptr.child == u8) return;
            const items = @constCast(p.*);
            for (items) |*x| try pairs(ptr.child, x, r);
        },
        .@"union" => |u| {
            if (u.tag_type == null) return;
            switch (p.*) {
                inline else => |*payload| try pairs(@TypeOf(payload.*), payload, r),
            }
        },
        .@"struct" => |s| {
            if (comptime isList(T)) {
                const Item = @typeInfo(@FieldType(T, "items")).pointer.child;
                for (p.items) |*x| try pairs(Item, x, r);
                return;
            }
            if (comptime isMap(T)) {
                var it = p.valueIterator();
                while (it.next()) |v| try pairs(@TypeOf(v.*), v, r);
                return;
            }
            if (comptime @hasField(T, "id") and @hasField(T, "uid") and @FieldType(T, "id") == ObjectId and @FieldType(T, "uid") == ObjectId) {
                if (p.uid != .none) {
                    if (p.id == .none) {
                        p.id = p.uid;
                    } else if (p.id != p.uid) try r.map.put(r.gpa, p.id, p.uid);
                }
            }
            inline for (s.field_names, s.field_types) |fname, ftype| try pairs(ftype, &@field(p, fname), r);
        },
        else => {},
    }
}

fn remap(comptime T: type, p: *T, r: *Remap) std.mem.Allocator.Error!void {
    if (T == ObjectId) {
        if (p.* == .none) return;
        if (r.keep) {
            if (r.map.get(p.*)) |v| p.* = v;
            return;
        }
        const got = try r.map.getOrPut(r.gpa, p.*);
        if (!got.found_existing) got.value_ptr.* = .fresh();
        p.* = got.value_ptr.*;
        return;
    }
    if (comptime !remapHolds(T, 0)) return;
    switch (@typeInfo(T)) {
        .optional => |o| if (p.*) |*x| try remap(o.child, x, r),
        .array => |arr| for (p) |*x| try remap(arr.child, x, r),
        .pointer => |ptr| {
            if (ptr.size != .slice or ptr.child == u8) return;
            const items = @constCast(p.*);
            for (items) |*x| try remap(ptr.child, x, r);
        },
        .@"union" => |u| {
            if (u.tag_type == null) return;
            switch (p.*) {
                inline else => |*payload| try remap(@TypeOf(payload.*), payload, r),
            }
        },
        .@"struct" => |s| {
            if (comptime isList(T)) {
                const Item = @typeInfo(@FieldType(T, "items")).pointer.child;
                for (p.items) |*x| try remap(Item, x, r);
                return;
            }
            if (comptime isMap(T)) {
                var it = p.valueIterator();
                while (it.next()) |v| try remap(@TypeOf(v.*), v, r);
                return;
            }
            inline for (s.field_names, s.field_types) |fname, ftype| try remap(ftype, &@field(p, fname), r);
        },
        else => {},
    }
}

fn isMap(comptime T: type) bool {
    return @typeInfo(T) == .@"struct" and @hasDecl(T, "KV") and @hasDecl(T, "valueIterator");
}

fn remapHolds(comptime T: type, comptime depth: usize) bool {
    if (T == ObjectId) return true;
    if (depth > 24) return true;
    return switch (@typeInfo(T)) {
        .optional => |o| remapHolds(o.child, depth + 1),
        .array => |arr| remapHolds(arr.child, depth + 1),
        .pointer => |ptr| ptr.size == .slice and ptr.child != u8 and remapHolds(ptr.child, depth + 1),
        .@"union" => |u| blk: {
            if (u.tag_type == null) break :blk false;
            for (u.field_types) |ft| if (remapHolds(ft, depth + 1)) break :blk true;
            break :blk false;
        },
        .@"struct" => |s| blk: {
            if (isList(T)) break :blk remapHolds(@typeInfo(@FieldType(T, "items")).pointer.child, depth + 1);
            if (isMap(T)) break :blk remapHolds(@FieldType(T.KV, "value"), depth + 1);
            for (s.field_types) |ft| if (remapHolds(ft, depth + 1)) break :blk true;
            break :blk false;
        },
        else => false,
    };
}
