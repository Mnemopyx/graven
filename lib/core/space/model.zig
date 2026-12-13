//! The logical space (Mnemopyx, 2026-12-13: "A space probably has a
//! logical basis as well as spatial. This puts space as a type in core
//! that may encapsulate other objects."). A store of spaces, each holding
//! top-level objects by ID:
//!
//! - **Layers** group a space's objects (Mnemopyx: the grid lives within a
//!   layer, not a layer within a grid). A space's layers are a sequence,
//!   in priority order (index 0 first); each layer's objects are a
//!   sequence too, and each contained object is in exactly one layer.
//! - **Nesting**: an object may itself be a space of the store (a panel, a
//!   group), so containers and workspaces are one mechanism. A space never
//!   contains itself, directly or through others.
//! - **Admission** (Mnemopyx: "A particular type of space may contain any
//!   top-level object that meets the type and policy requirements of the
//!   space"): each space admits a set of object kinds, given when it is
//!   made. `Kind` is the client's enum of kinds; the store never reads
//!   anything else about an object. Further policy (what an object must
//!   meet beyond its kind) is the client's, checked before it asks.
//!
//! No positions, units or appearance: those are models attached by ID.
//! This file is the model; Graven changes it through `action.zig`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Id = @import("../id.zig").Id;
const Sequence = @import("../sequence/model.zig").Sequence(void);

pub fn Spaces(comptime Kind: type) type {
    return struct {
        const S = @This();
        pub const Kinds = std.EnumSet(Kind);

        pub const Space = struct {
            admits: Kinds,
            /// Its layers' IDs, in priority order.
            layers: Sequence,
        };
        pub const Layer = struct {
            space: Id,
            /// Its objects' IDs, in order.
            members: Sequence,
        };
        pub const Object = struct { layer: Id, kind: Kind };

        spaces: std.AutoHashMapUnmanaged(Id, Space) = .empty,
        layers: std.AutoHashMapUnmanaged(Id, Layer) = .empty,
        /// Every contained object: its layer and kind.
        objects: std.AutoHashMapUnmanaged(Id, Object) = .empty,
        /// Bumped by every change.
        generation: u64 = 0,

        pub const Error = Allocator.Error || error{
            OutOfRange,
            Duplicate,
            NoSuchSpace,
            NoSuchLayer,
            NoSuchObject,
            NotEmpty,
            Contained,
            NotAdmitted,
            Cycle,
        };

        pub fn init(gpa: Allocator) Allocator.Error!S {
            _ = gpa;
            return .{};
        }

        pub fn deinit(s: *S, gpa: Allocator) void {
            var it = s.spaces.valueIterator();
            while (it.next()) |sp| sp.layers.deinit(gpa);
            var li = s.layers.valueIterator();
            while (li.next()) |l| l.members.deinit(gpa);
            s.spaces.deinit(gpa);
            s.layers.deinit(gpa);
            s.objects.deinit(gpa);
        }

        // ------------------------------------------------------ reading

        pub fn isSpace(s: *const S, id: Id) bool {
            return s.spaces.contains(id);
        }

        pub fn admits(s: *const S, space: Id, kind: Kind) bool {
            const sp = s.spaces.getPtr(space) orelse return false;
            return sp.admits.contains(kind);
        }

        /// A space's layers, in priority order.
        pub fn layersOf(s: *const S, space: Id) ?*const Sequence {
            return &(s.spaces.getPtr(space) orelse return null).layers;
        }

        /// A layer's objects, in order.
        pub fn membersOf(s: *const S, layer: Id) ?*const Sequence {
            return &(s.layers.getPtr(layer) orelse return null).members;
        }

        /// The space a layer belongs to.
        pub fn spaceOfLayer(s: *const S, layer: Id) ?Id {
            return (s.layers.get(layer) orelse return null).space;
        }

        /// Where an object is: its layer, and the space that holds it.
        pub fn layerOf(s: *const S, object: Id) ?Id {
            return (s.objects.get(object) orelse return null).layer;
        }

        pub fn spaceOf(s: *const S, object: Id) ?Id {
            return s.spaceOfLayer(s.layerOf(object) orelse return null);
        }

        pub fn kindOf(s: *const S, object: Id) ?Kind {
            return (s.objects.get(object) orelse return null).kind;
        }

        /// Whether `inner` is `outer` or lies inside it, through nesting.
        pub fn within(s: *const S, inner: Id, outer: Id) bool {
            var at = inner;
            while (true) {
                if (at == outer) return true;
                at = s.spaceOf(at) orelse return false;
            }
        }

        // ------------------------------------------------------ changing

        /// Makes space `id`, empty, admitting `kinds`.
        pub fn createSpace(s: *S, gpa: Allocator, id: Id, kinds: Kinds) Error!void {
            if (id == .none or s.spaces.contains(id) or s.layers.contains(id) or s.objects.contains(id)) return error.Duplicate;
            try s.spaces.ensureUnusedCapacity(gpa, 1);
            s.spaces.putAssumeCapacity(id, .{ .admits = kinds, .layers = try .init(gpa) });
            s.generation += 1;
        }

        /// Ends space `id`: it must lie in no space and have no layers.
        pub fn destroySpace(s: *S, gpa: Allocator, id: Id) Error!void {
            const sp = s.spaces.getPtr(id) orelse return error.NoSuchSpace;
            if (s.objects.contains(id)) return error.Contained;
            if (sp.layers.len() > 0) return error.NotEmpty;
            sp.layers.deinit(gpa);
            _ = s.spaces.remove(id);
            s.generation += 1;
        }

        /// Adds layer `layer` to `space` before index `at` of its layers.
        pub fn addLayer(s: *S, gpa: Allocator, space: Id, at: u32, layer: Id) Error!void {
            const sp = s.spaces.getPtr(space) orelse return error.NoSuchSpace;
            if (layer == .none or s.layers.contains(layer) or s.spaces.contains(layer) or s.objects.contains(layer)) return error.Duplicate;
            if (at > sp.layers.len()) return error.OutOfRange;
            try s.layers.ensureUnusedCapacity(gpa, 1);
            var members: Sequence = try .init(gpa);
            errdefer members.deinit(gpa);
            try sp.layers.insert(gpa, at, &.{layer});
            s.layers.putAssumeCapacity(layer, .{ .space = space, .members = members });
            s.generation += 1;
        }

        /// Removes an empty layer.
        pub fn removeLayer(s: *S, gpa: Allocator, layer: Id) Error!void {
            const l = s.layers.getPtr(layer) orelse return error.NoSuchLayer;
            if (l.members.len() > 0) return error.NotEmpty;
            const sp = s.spaces.getPtr(l.space).?;
            try sp.layers.remove(gpa, sp.layers.indexOf(layer).?, 1);
            l.members.deinit(gpa);
            _ = s.layers.remove(layer);
            s.generation += 1;
        }

        /// Moves a layer to index `to` among its space's layers.
        pub fn moveLayer(s: *S, gpa: Allocator, layer: Id, to: u32) Error!void {
            const l = s.layers.get(layer) orelse return error.NoSuchLayer;
            const seq = &s.spaces.getPtr(l.space).?.layers;
            try seq.move(gpa, seq.indexOf(layer).?, 1, to);
            s.generation += 1;
        }

        /// Adds `object`, of `kind`, to `layer` before index `at`. Its
        /// space must admit the kind; a space added may not hold the
        /// space it is added to.
        pub fn add(s: *S, gpa: Allocator, layer: Id, at: u32, object: Id, kind: Kind) Error!void {
            const l = s.layers.getPtr(layer) orelse return error.NoSuchLayer;
            if (object == .none or s.objects.contains(object) or s.layers.contains(object)) return error.Duplicate;
            if (!s.admits(l.space, kind)) return error.NotAdmitted;
            if (s.within(l.space, object)) return error.Cycle;
            if (at > l.members.len()) return error.OutOfRange;
            try s.objects.ensureUnusedCapacity(gpa, 1);
            try l.members.insert(gpa, at, &.{object});
            s.objects.putAssumeCapacity(object, .{ .layer = layer, .kind = kind });
            s.generation += 1;
        }

        /// Takes `object` out of its layer (a space taken out keeps what
        /// it holds).
        pub fn remove(s: *S, gpa: Allocator, object: Id) Error!void {
            const o = s.objects.get(object) orelse return error.NoSuchObject;
            const members = &s.layers.getPtr(o.layer).?.members;
            try members.remove(gpa, members.indexOf(object).?, 1);
            _ = s.objects.remove(object);
            s.generation += 1;
        }

        /// Moves `object` to `layer` (of this space or another), before
        /// index `at` of that layer once the object is out of its own.
        pub fn move(s: *S, gpa: Allocator, object: Id, layer: Id, at: u32) Error!void {
            const o = s.objects.getPtr(object) orelse return error.NoSuchObject;
            const to = s.layers.getPtr(layer) orelse return error.NoSuchLayer;
            if (!s.admits(to.space, o.kind)) return error.NotAdmitted;
            if (s.within(to.space, object)) return error.Cycle;
            const from = &s.layers.getPtr(o.layer).?.members;
            const i = from.indexOf(object).?;
            if (o.layer == layer) {
                if (at > from.len() - 1) return error.OutOfRange;
                try from.move(gpa, i, 1, at);
            } else {
                if (at > to.members.len()) return error.OutOfRange;
                try to.members.insert(gpa, at, &.{object});
                try from.remove(gpa, i, 1);
                o.layer = layer;
            }
            s.generation += 1;
        }

        // ------------------------------------------------------ checking

        /// Whether `o` has the same spaces, admitting the same kinds, the
        /// same layers in the same order, the same objects in them.
        pub fn eql(s: *const S, o: *const S) bool {
            if (s.spaces.count() != o.spaces.count() or s.layers.count() != o.layers.count() or s.objects.count() != o.objects.count()) return false;
            var it = s.spaces.iterator();
            while (it.next()) |e| {
                const p = o.spaces.getPtr(e.key_ptr.*) orelse return false;
                if (!p.admits.eql(e.value_ptr.admits) or !p.layers.eql(&e.value_ptr.layers)) return false;
            }
            var li = s.layers.iterator();
            while (li.next()) |e| {
                const p = o.layers.getPtr(e.key_ptr.*) orelse return false;
                if (p.space != e.value_ptr.space or !p.members.eql(&e.value_ptr.members)) return false;
            }
            var oi = s.objects.iterator();
            while (oi.next()) |e| {
                const p = o.objects.get(e.key_ptr.*) orelse return false;
                if (p.layer != e.value_ptr.layer or p.kind != e.value_ptr.kind) return false;
            }
            return true;
        }

        pub const Invalid = error{Invalid};

        /// Every layer in its space's list and no other; every object in
        /// its layer's list and no other, its kind admitted; no space
        /// inside itself.
        pub fn verify(s: *const S) Invalid!void {
            var layer_refs: usize = 0;
            var it = s.spaces.iterator();
            while (it.next()) |e| {
                const seq = &e.value_ptr.layers;
                try seq.verify();
                for (0..seq.len()) |i| {
                    const l = s.layers.get(seq.at(@intCast(i))) orelse return error.Invalid;
                    if (l.space != e.key_ptr.*) return error.Invalid;
                }
                layer_refs += seq.len();
                // Not inside itself: walking out ends.
                var at = e.key_ptr.*;
                var steps: usize = 0;
                while (s.spaceOf(at)) |up| : (steps += 1) {
                    if (up == e.key_ptr.* or steps > s.spaces.count()) return error.Invalid;
                    at = up;
                }
            }
            if (layer_refs != s.layers.count()) return error.Invalid;
            var members: usize = 0;
            var li = s.layers.iterator();
            while (li.next()) |e| {
                const seq = &e.value_ptr.members;
                try seq.verify();
                for (0..seq.len()) |i| {
                    const o = s.objects.get(seq.at(@intCast(i))) orelse return error.Invalid;
                    if (o.layer != e.key_ptr.*) return error.Invalid;
                    if (!s.admits(e.value_ptr.space, o.kind)) return error.Invalid;
                }
                members += seq.len();
            }
            if (members != s.objects.count()) return error.Invalid;
        }
    };
}
