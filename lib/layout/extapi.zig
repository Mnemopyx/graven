//! The document as extensions reach it (plan "Tutorials as extensions",
//! stage 1; the owner, 2026-12-07: generic calls by name now, typed
//! wrappers generated from the same registries on top).
//!
//! Nothing here is written per feature. An extension changes the
//! document through the op log's own actions (`history.actions`), named
//! and given their arguments as a JSON array, which is parsed into the
//! action's argument tuple by reflection: an action added to the op log is
//! reachable the moment it is listed there. Each call is an ordinary
//! history step (undoable, saved, replayed), merged with the other ops of
//! the same extension call under the caller's key.
//!
//! Reads are as general: a name path (`Model.resolve`, as the GUI tests
//! name objects) gives the object as JSON, written from its type by
//! reflection, with its kind, ID and box beside it.
//!
//! An action whose arguments JSON cannot express (a pointer, a hash map,
//! an untagged union somewhere inside) is listed by `unreachable` rather
//! than failing the build; the coverage test (stage 5) keeps that list
//! short.

const std = @import("std");
const gom = @import("gom4z");
const model = @import("model.zig");
const history = @import("history.zig");
const constrain = @import("constrain.zig");
const Model = model.Model;
const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

/// What a call came to. The numbers are the ABI's (`graven_app`).
pub const Status = enum(i32) {
    ok = 0,
    /// No action, object or element has that name.
    unknown = 1,
    /// The arguments did not parse into the action's.
    bad_args = 2,
    /// The action refused (its error is the reply).
    failed = 3,
    /// The action's arguments cannot be given as JSON yet.
    not_reachable = 4,
};

/// Whether JSON can carry a `T`, both ways (std.json's rules): scalars,
/// enums, optionals, arrays, slices, structs and tagged unions of such.
/// Not: single and many pointers, untagged unions, functions, opaques. A
/// type nested deeper than the limit counts as not (recursive types).
pub fn jsonable(comptime T: type) bool {
    return comptime jsonableAt(T, 0);
}

fn jsonableAt(comptime T: type, comptime d: u32) bool {
    @setEvalBranchQuota(10_000_000);
    if (d > 20) return false;
    return switch (@typeInfo(T)) {
        .bool, .int, .float, .void, .@"enum" => true,
        .optional => |o| jsonableAt(o.child, d + 1),
        .array => |ar| jsonableAt(ar.child, d + 1),
        .pointer => |p| p.size == .slice and jsonableAt(p.child, d + 1),
        // A type saying how it is read from JSON (a sheet cell).
        .@"struct" => |s| if (@hasDecl(T, "jsonParse")) true else blk: {
            for (s.field_types, s.field_attrs) |ft, at| {
                if (at.@"comptime") continue;
                if (!jsonableAt(ft, d + 1)) break :blk false;
            }
            break :blk true;
        },
        .@"union" => |u| blk: {
            if (u.tag_type == null) break :blk false;
            for (u.field_types) |ft| if (!jsonableAt(ft, d + 1)) break :blk false;
            break :blk true;
        },
        else => false,
    };
}

/// Calls action `name` on `m` through history `h`, its arguments the JSON
/// array `args_json` (one element per argument after the model), merged
/// with the step before when that had the same `key`. Its result (or the
/// reason it failed) is written to `out` as JSON. Scratch from `a`.
pub fn op(h: *history.History, m: *Model, key: u64, name: []const u8, args_json: []const u8, a: Allocator, out: *Writer) Status {
    return opIn(h, m, .{ .merge = key }, name, args_json, a, out);
}

/// `op`, in the history step `mode` says.
pub fn opIn(h: *history.History, m: *Model, mode: history.History.Mode, name: []const u8, args_json: []const u8, a: Allocator, out: *Writer) Status {
    @setEvalBranchQuota(1_000_000);
    // References in the arguments and the result: by ID.
    const before = gom.model.json_refs;
    gom.model.json_refs = m.jsonRefs();
    defer gom.model.json_refs = before;
    inline for (history.actions) |an| {
        if (std.mem.eql(u8, an, name)) return opNamed(an, h, m, mode, args_json, a, out);
    }
    return .unknown;
}

fn opNamed(comptime an: [:0]const u8, h: *history.History, m: *Model, mode: history.History.Mode, args_json: []const u8, a: Allocator, out: *Writer) Status {
    const A = history.Args(an);
    if (comptime !jsonable(A)) return .not_reachable;
    const args = std.json.parseFromSliceLeaky(A, a, args_json, .{ .allocate = .alloc_always }) catch |e| {
        std.json.Stringify.value(@errorName(e), .{}, out) catch {};
        return .bad_args;
    };
    const r = h.doIn(m, @field(history.Tag, an), args, mode) catch |e| {
        std.json.Stringify.value(@errorName(e), .{}, out) catch {};
        return .failed;
    };
    const R = @TypeOf(r);
    if (comptime R == void or !jsonable(R)) {
        out.writeAll("null") catch {};
    } else {
        std.json.Stringify.value(r, .{}, out) catch {};
    }
    return .ok;
}

/// What the model answers of the object with an ID, by name.
pub const queries = [_][:0]const u8{ "panelIndex", "sketchIndex", "sketchId", "holePlaces", "holeLayer" };

/// The answer to query `name` of what `of` names in JSON, an object's ID
/// (`sketchId`: the index an action returned), as JSON (`null`: none).
pub fn query(m: *const Model, name: []const u8, of: []const u8, a: Allocator, out: *Writer) Status {
    inline for (queries) |q| if (std.mem.eql(u8, q, name)) {
        const f = @field(Model, q);
        const P = @typeInfo(@TypeOf(f)).@"fn".param_types;
        const x = std.json.parseFromSliceLeaky(P[P.len - 1].?, a, of, .{}) catch return .bad_args;
        const r = if (P.len == 3) f(m, a, x) catch return .failed else f(m, x);
        std.json.Stringify.value(r, .{}, out) catch return .failed;
        return .ok;
    };
    return .unknown;
}

/// The actions an extension cannot call yet (their arguments are not
/// `jsonable`).
pub fn unreachableActions() []const []const u8 {
    const out = comptime blk: {
        @setEvalBranchQuota(10_000_000);
        var list: []const []const u8 = &.{};
        for (history.actions) |an| {
            if (!jsonable(history.Args(an))) list = list ++ [_][]const u8{an};
        }
        break :blk list;
    };
    return out;
}

/// The action list as JSON: `[{"name": …, "args": n, "reachable": b}]`.
pub fn listActions(out: *Writer) Writer.Error!void {
    @setEvalBranchQuota(1_000_000);
    var s: std.json.Stringify = .{ .writer = out };
    try s.beginArray();
    inline for (history.actions) |an| {
        const A = history.Args(an);
        try s.beginObject();
        try s.objectField("name");
        try s.write(an);
        try s.objectField("args");
        try s.write(@typeInfo(A).@"struct".field_types.len);
        try s.objectField("reachable");
        try s.write(comptime jsonable(A));
        try s.endObject();
    }
    try s.endArray();
}

// Reads ----------------------------------------------------------------------

/// How much of a value a read writes: lists past this many members are
/// cut (`"…"` closes them), nesting past this depth is `null`.
const max_items = 256;
const max_depth = 8;

/// Writes what name path `path` names in `m` as JSON:
/// `{"kind", "path", "id"?, "box"?, "object"}`. The empty path is the
/// document's outline: its spaces, panels, collections and revision.
pub fn read(m: *const Model, path: []const u8, out: *Writer) Status {
    const before = gom.model.json_refs;
    gom.model.json_refs = m.jsonRefs();
    defer gom.model.json_refs = before;
    var s: std.json.Stringify = .{ .writer = out };
    if (path.len == 0) {
        outline(m, &s) catch {};
        return .ok;
    }
    const ref = m.resolve(path) orelse return .unknown;
    readRef(m, ref, path, &s) catch {};
    return .ok;
}

fn outline(m: *const Model, s: *std.json.Stringify) Writer.Error!void {
    try s.beginObject();
    try s.objectField("revision");
    try s.write(m.revision);
    try s.objectField("spaces");
    try names(m, s, m.spaces.items);
    try s.objectField("panels");
    try names(m, s, m.panels.items);
    try s.objectField("collections");
    try s.beginArray();
    for (Model.collection_names) |cn| try s.write(cn[0]);
    try s.endArray();
    try s.endObject();
}

fn names(m: *const Model, s: *std.json.Stringify, items: anytype) Writer.Error!void {
    try s.beginArray();
    for (items) |item| {
        // A list of pointers (plans: their data in their space objects).
        const it = if (@typeInfo(@TypeOf(item)) == .pointer) item.* else item;
        const T = @TypeOf(it);
        if (@hasField(T, "id") and @hasDecl(T, "named_on_core")) {
            try s.write(m.nameOf(it));
        } else if (@hasField(T, "name")) {
            try s.write(it.name);
        } else if (@hasField(T, "id")) {
            try s.write(it.id);
        } else try s.write(null);
    }
    try s.endArray();
}

fn ByIdPtr(comptime Items: type) type {
    const C = @typeInfo(Items).pointer.child;
    return if (@typeInfo(C) == .pointer) C else @TypeOf(&@as(Items, undefined)[0]);
}

/// Item `id` of a model list (a list of pointers into space objects, too).
fn byId(items: anytype, id: model.ObjectId) ?ByIdPtr(@TypeOf(items)) {
    for (items) |*it| {
        const p = if (comptime @typeInfo(@TypeOf(it.*)) == .pointer) it.* else it;
        if (p.id == id) return p;
    }
    return null;
}

fn readRef(m: *const Model, ref: Model.Ref, path: []const u8, s: *std.json.Stringify) Writer.Error!void {
    try s.beginObject();
    try s.objectField("kind");
    try s.write(@tagName(ref));
    try s.objectField("path");
    try s.write(path);
    const id: model.ObjectId = switch (ref) {
        .panel => |pi| m.panels.items[pi].id,
        .region => |r| m.idAt(.{ .region = .{ .parent = r.parent, .index = r.region } }),
        .art => |x| m.idAt(.{ .art = .{ .panel = x.panel, .index = x.index } }),
        .tile, .style, .paragraph_style, .prototype, .flow, .sheet, .process, .material, .plan => |x| x,
        .space => |si| m.spaces.items[si].id,
        else => .none,
    };
    if (id != .none) {
        try s.objectField("id");
        try s.write(id);
        if (constrain.boxOf(m, id)) |b| {
            try s.objectField("box");
            try s.write([4]f64{ b.x0, b.y0, b.x1, b.y1 });
        }
    }
    try s.objectField("object");
    switch (ref) {
        .space => |si| try reflect(s, m.spaces.items[si], 0),
        .panel => |pi| try reflect(s, m.panels.items[pi], 0),
        .region => |r| try reflect(s, m.regionsIn(r.parent)[r.region], 0),
        .grid => |g| try reflect(s, m.gridsIn(g.parent)[g.index], 0),
        .art => |x| try reflect(s, m.panels.items[x.panel].content.art.items[x.index], 0),
        .tile => |t| if (m.tileIndex(t)) |ti| try reflect(s, m.tiles.items[ti], 0) else try s.write(null),
        .collection => |c| switch (c) {
            inline else => |tag| try names(m, s, @field(m, @tagName(tag)).items),
        },
        .style => |x| try reflectOpt(s, byId(m.styles.items, x)),
        .paragraph_style => |x| try reflectOpt(s, byId(m.paragraph_styles.items, x)),
        .prototype => |x| try reflectOpt(s, byId(m.prototypes.items, x)),
        .flow => |x| try reflectOpt(s, byId(m.flows.items, x)),
        .sheet => |x| try reflectOpt(s, byId(m.sheets.items, x)),
        .process => |x| try reflectOpt(s, byId(m.processes.items, x)),
        .material => |x| try reflectOpt(s, byId(m.materials.items, x)),
        .plan => |x| try reflectOpt(s, if (m.planIndex(x)) |k| m.plans.items[k] else null),
        .sketch => |k| try reflect(s, m.sketches.items[k], 0),
        .figure => |k| try reflect(s, m.figures.items[k], 0),
        .reference3d => |k| try reflect(s, m.references3d.items[k], 0),
    }
    try s.endObject();
}

fn reflectOpt(s: *std.json.Stringify, p: anytype) Writer.Error!void {
    if (p) |v| try reflect(s, v.*, 0) else try s.write(null);
}

/// Whether `T` is a std.ArrayList (unmanaged): its items are the value.
fn isList(comptime T: type) bool {
    const info = @typeInfo(T);
    if (info != .@"struct") return false;
    const f = info.@"struct".field_names;
    return f.len == 2 and std.mem.eql(u8, f[0], "items") and std.mem.eql(u8, f[1], "capacity");
}

/// Writes `v` as JSON from its type: structs as objects (lists as their
/// items), tagged unions as `{tag: value}`, enums by name (an unnamed
/// value of a non-exhaustive one, such as an ID, as its number). What JSON
/// cannot hold (pointers to one thing, hash maps' insides, untagged
/// unions) is `null`.
pub fn reflect(s: *std.json.Stringify, v: anytype, depth: u32) Writer.Error!void {
    const T = @TypeOf(v);
    if (depth > max_depth) return s.write(null);
    switch (@typeInfo(T)) {
        .bool, .int, .float, .@"enum" => try s.write(v),
        .void => try s.write(null),
        .optional => if (v) |x| try reflect(s, x, depth + 1) else try s.write(null),
        .array => try slice(s, &v, depth),
        .pointer => |p| switch (p.size) {
            .slice => if (p.child == u8) try s.write(v) else try slice(s, v, depth),
            // A model list's item, held in its GOM object: the item, by value.
            .one => if (comptime @import("space_list.zig").isObjectData(p.child)) try reflect(s, v.*, depth) else try s.write(null),
            else => try s.write(null),
        },
        .@"struct" => |st| {
            if (comptime isList(T)) return slice(s, v.items, depth);
            // A reference to an object of the Graven Object Model: a list's
            // item or a space by its ID (as an op's arguments name it),
            // another object by value.
            if (comptime @hasDecl(T, "gom_ref_target")) {
                const obj = v.obj() orelse return s.write(null);
                if (gom.model.json_refs) |h| if (h.idOf(h.ctx, obj)) |id| return s.write(id);
                const p = v.get(@import("space_list.zig").registry()) orelse return s.write(null);
                return reflect(s, p.*, depth + 1);
            }
            // A type that says how it is written (a measure: `{v, unit}`).
            if (comptime @hasDecl(T, "jsonStringify")) return s.write(v);
            if (comptime !jsonable(T) and st.field_names.len > 0 and std.mem.indexOf(u8, @typeName(T), "HashMap") != null) return s.write(null);
            try s.beginObject();
            inline for (st.field_names, st.field_types, st.field_attrs) |fname, _, at| {
                if (at.@"comptime") continue;
                try s.objectField(fname);
                try reflect(s, @field(v, fname), depth + 1);
            }
            try s.endObject();
        },
        .@"union" => |u| {
            if (u.tag_type == null) return s.write(null);
            try s.beginObject();
            switch (v) {
                inline else => |x, tag| {
                    try s.objectField(@tagName(tag));
                    try reflect(s, x, depth + 1);
                },
            }
            try s.endObject();
        },
        else => try s.write(null),
    }
}

fn slice(s: *std.json.Stringify, items: anytype, depth: u32) Writer.Error!void {
    try s.beginArray();
    for (items, 0..) |x, k| {
        if (k == max_items) {
            try s.write("…");
            break;
        }
        try reflect(s, x, depth + 1);
    }
    try s.endArray();
}

// Tests ----------------------------------------------------------------------

test "extapi: an op by name, its arguments from JSON, read back by path" {
    const gpa = std.testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    var h: history.History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    var buf: Writer.Allocating = .init(gpa);
    defer buf.deinit();

    try std.testing.expectEqual(Status.ok, op(&h, &m, 1, "startCanvas", "[\"mm\"]", arena.allocator(), &buf.writer));
    buf.clearRetainingCapacity();
    try std.testing.expectEqual(Status.ok, op(&h, &m, 1, "placePanel", "[\"Probe\", {\"w\": 80, \"h\": 40}, {\"x\": 10, \"y\": 10}]", arena.allocator(), &buf.writer));
    try std.testing.expectEqualStrings("0", buf.written());
    buf.clearRetainingCapacity();
    try std.testing.expectEqual(Status.unknown, op(&h, &m, 1, "noSuchAction", "[]", arena.allocator(), &buf.writer));
    try std.testing.expectEqual(Status.bad_args, op(&h, &m, 1, "placePanel", "[1]", arena.allocator(), &buf.writer));
    buf.clearRetainingCapacity();
    // Both ops were one step (one key).
    try std.testing.expectEqual(@as(usize, 1), h.stepCount());

    try std.testing.expectEqual(Status.ok, read(&m, "Probe", &buf.writer));
    const v = try std.json.parseFromSlice(std.json.Value, gpa, buf.written(), .{});
    defer v.deinit();
    try std.testing.expectEqualStrings("panel", v.value.object.get("kind").?.string);
    const w = v.value.object.get("object").?.object.get("w").?.object;
    try std.testing.expectEqual(@as(i64, 80), w.get("v").?.integer);
    try std.testing.expectEqualStrings("mm", w.get("unit").?.string);
    buf.clearRetainingCapacity();
    try std.testing.expectEqual(Status.unknown, read(&m, "Nothing here", &buf.writer));
}

/// Why JSON cannot carry a `T`: the path down to the first type it
/// cannot (`Panel.edge.shapes[]: *const X`), or null when it can.
pub fn blocker(comptime T: type) ?[]const u8 {
    return comptime blockerAt(T, 0);
}

fn blockerAt(comptime T: type, comptime d: u32) ?[]const u8 {
    @setEvalBranchQuota(10_000_000);
    if (d > 20) return "(nested too deep: " ++ @typeName(T) ++ ")";
    return switch (@typeInfo(T)) {
        .bool, .int, .float, .void, .@"enum" => null,
        .optional => |o| blockerAt(o.child, d + 1),
        .array => |ar| if (blockerAt(ar.child, d + 1)) |b| "[]" ++ b else null,
        .pointer => |p| if (p.size != .slice) ": " ++ @typeName(T) else if (blockerAt(p.child, d + 1)) |b| "[]" ++ b else null,
        .@"struct" => |s| if (@hasDecl(T, "jsonParse")) null else blk: {
            for (s.field_names, s.field_types, s.field_attrs) |fname, ft, at| {
                if (at.@"comptime") continue;
                if (blockerAt(ft, d + 1)) |b| break :blk "." ++ fname ++ b;
            }
            break :blk null;
        },
        .@"union" => |u| blk: {
            if (u.tag_type == null) break :blk ": untagged " ++ @typeName(T);
            for (u.field_names, u.field_types) |fname, ft| if (blockerAt(ft, d + 1)) |b| break :blk "." ++ fname ++ b;
            break :blk null;
        },
        else => ": " ++ @typeName(T),
    };
}

test "extapi: every op-log action is reachable by name" {
    @setEvalBranchQuota(10_000_000);
    var n: usize = 0;
    inline for (history.actions) |an| {
        if (comptime blocker(history.Args(an))) |b| {
            n += 1;
            std.debug.print("unreachable {s}: {s}\n", .{ an, b });
        }
    }
    try std.testing.expectEqual(@as(usize, 0), n);
}
