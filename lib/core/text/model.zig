//! Core text: strings attached by ID to logical objects (a name, a
//! caption, a label). A facet's values are plain data (`facet/model.zig`),
//! so text lives here, owned by the store, and is named by the object's
//! ID. Core knows nothing of what a text means; Graven's names are one
//! `Texts`.
//!
//! This file is the model; Graven changes it through `action.zig`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Id = @import("../id.zig").Id;

pub const Texts = struct {
    /// Each ID's text, owned (made with the allocator each change is
    /// given).
    values: std.AutoHashMapUnmanaged(Id, []u8) = .empty,
    /// Bumped by every change.
    generation: u64 = 0,

    pub const Error = Allocator.Error || error{ NoSuchEntry, Duplicate };

    pub fn init(gpa: Allocator) Allocator.Error!Texts {
        _ = gpa;
        return .{};
    }

    pub fn deinit(t: *Texts, gpa: Allocator) void {
        var it = t.values.valueIterator();
        while (it.next()) |v| gpa.free(v.*);
        t.values.deinit(gpa);
    }

    /// `id`'s text; valid until it is changed.
    pub fn get(t: *const Texts, id: Id) ?[]const u8 {
        return t.values.get(id);
    }

    pub fn count(t: *const Texts) u32 {
        return t.values.count();
    }

    pub fn iterator(t: *const Texts) std.AutoHashMapUnmanaged(Id, []u8).Iterator {
        return t.values.iterator();
    }

    /// Gives `id` the text `s` (a copy; its first, or a new one). The same
    /// text again changes nothing.
    pub fn set(t: *Texts, gpa: Allocator, id: Id, s: []const u8) Error!void {
        if (id == .none) return error.Duplicate;
        if (t.values.get(id)) |old| if (std.mem.eql(u8, old, s)) return;
        const copy = try gpa.dupe(u8, s);
        errdefer gpa.free(copy);
        const got = try t.values.getOrPut(gpa, id);
        if (got.found_existing) gpa.free(got.value_ptr.*);
        got.value_ptr.* = copy;
        t.generation += 1;
    }

    /// Takes `id`'s text away.
    pub fn clear(t: *Texts, gpa: Allocator, id: Id) Error!void {
        const kv = t.values.fetchRemove(id) orelse return error.NoSuchEntry;
        gpa.free(kv.value);
        t.generation += 1;
    }

    pub fn eql(t: *const Texts, o: *const Texts) bool {
        if (t.values.count() != o.values.count()) return false;
        var it = t.values.iterator();
        while (it.next()) |e| {
            const v = o.values.get(e.key_ptr.*) orelse return false;
            if (!std.mem.eql(u8, v, e.value_ptr.*)) return false;
        }
        return true;
    }

    pub const Invalid = error{Invalid};

    pub fn verify(t: *const Texts) Invalid!void {
        if (t.values.contains(.none)) return error.Invalid;
    }
};
