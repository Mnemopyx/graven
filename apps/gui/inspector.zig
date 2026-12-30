//! The object inspector: a developer tool (Tools › Inspector, F12; shown
//! in developer mode only), the Browser's inspector mode, onto Graven's
//! objects as a web browser's element inspector is onto a page's (the
//! owner, 2026-12-05: it belongs in the Browser).
//!
//! It reads the document through the Graven Object Model (gom4z; Mnemopyx,
//! 2026-12-19: developer mode inspects through the GOM): the model's type
//! is in the space types' registry (`space_list.modelType`), and the tree,
//! the fields, the values, the IDs and the sizes are all read at run time
//! from that type table (field names, types and offsets; lists, slices,
//! optionals, tagged unions through its access functions). Nothing here
//! knows the model's types, and nothing is reflected at compile time: what
//! the registry knows is what is shown, as a script or an extension would
//! see it. The spaces are GOM objects: each shows its class chain (Space ›
//! Canvas …), type ID, size and segment, its parts (the space list's
//! objects open part by part), its identity (a gom4z `Identity` table of
//! the spaces' IDs), and "Referenced by" both by ID and through the gom4z
//! reverse index (`Uses`) of the objects' references.
//!
//! In the Browser, the document as a tree of what holds what: the model's
//! lists and every object in them, each object's own lists and parts under
//! it, and the objects that point at their holder by ID shown under it too
//! (a canvas's panels, a sketch's drawings). Each row says its type and the
//! heap memory it holds. On the right, the chosen object: every field with
//! its value and type, IDs as links to what they name, and every other
//! object that names it. Paths name objects as code does
//! (`panels[2].regions[0].style`); the tree follows the editor's context
//! while "Follow" is on.

const title_bar = @import("title_bar.zig");
const std = @import("std");
const dvui = @import("dvui");
const chrome = @import("chrome.zig");
const layout = @import("graven_layout");
const labels = @import("labels.zig");
const treerow = @import("treerow.zig");

const model = layout.model;
const Model = layout.Model;
const ObjectId = model.ObjectId;
const space_list = layout.space_list;
const gom = space_list.gom;
const TypeId = gom.TypeId;
const Obj = gom.Obj;
const Registry = gom.Registry;

/// The Browser shows the inspector (and Properties the chosen object's
/// fields), not the document's tree.
pub var open = false;
/// The tree follows the editor's context.
pub var follow = true;

/// What the inspector needs from the editor.
pub const Host = struct {
    model: *const Model,
    /// The editor's context as a path in the model, when it is one object.
    context: ?[]const u8,
    /// The accent and its tint, for the chosen row.
    accent: dvui.Color,
    accent_tint: dvui.Color,
};

// State -----------------------------------------------------------------------

var gpa: std.mem.Allocator = undefined;
/// The chosen object's path ("" is the document).
var chosen_buf: [512]u8 = undefined;
var chosen_len: usize = 0;
/// The editor's context last seen, to follow it when it changes.
var seen_buf: [512]u8 = undefined;
var seen_len: usize = std.math.maxInt(usize);
/// Rows opened, by display key (a hash of the steps down to them).
var opened: std.AutoHashMapUnmanaged(u64, void) = .empty;
/// The chosen row is scrolled into view when next drawn.
var scroll_due = false;

fn chosen() []const u8 {
    return chosen_buf[0..chosen_len];
}

fn choose(path: []const u8) void {
    const n = @min(path.len, chosen_buf.len);
    std.mem.copyForwards(u8, chosen_buf[0..n], path[0..n]);
    chosen_len = n;
}

// The type table ---------------------------------------------------------------

/// A value as the registry sees it: its type and where it is.
const Val = struct {
    t: TypeId,
    p: *anyopaque,

    fn at(v: Val, t: TypeId, offset: usize) Val {
        const b: [*]u8 = @ptrCast(v.p);
        return .{ .t = t, .p = @ptrCast(b + offset) };
    }
};

var reg: *const Registry = undefined;
/// Types the inspector treats specially, found in the table by their Zig
/// type once (the only compile-time knowledge here: which table entries
/// they are).
var t_model: TypeId = .none;
var t_id: TypeId = .none;
var t_obj: TypeId = .none;
var t_alloc: TypeId = .none;
var t_arena: TypeId = .none;
/// The space kinds' data types: a pointer to one is its object's part.
var t_data: [5]TypeId = @splat(.none);
var types_ready = false;

fn initTypes() void {
    if (types_ready) return;
    reg = space_list.registry();
    t_model = space_list.modelType();
    t_id = reg.idOf(ObjectId) orelse .none;
    t_obj = reg.idOf(Obj) orelse .none;
    t_alloc = reg.idOf(std.mem.Allocator) orelse .none;
    t_arena = reg.idOf(std.heap.ArenaAllocator) orelse .none;
    inline for (.{ model.Space, model.SketchItem, model.LegendSheet, model.Flow, model.manufacture.Plan }, 0..) |T, i| t_data[i] = reg.idOf(T) orelse .none;
    types_ready = true;
}

fn info(t: TypeId) *const gom.Info {
    return reg.get(t).?;
}

fn structOf(t: TypeId) ?[]const gom.Field {
    return switch (info(t).type) {
        .@"struct" => |s| s.fields,
        else => null,
    };
}

fn fieldNamed(t: TypeId, name: []const u8) ?gom.Field {
    for (structOf(t) orelse return null) |f| if (std.mem.eql(u8, f.name, name)) return f;
    return null;
}

/// A list's item type (`std.ArrayList(T)`, unmanaged: items and capacity,
/// and in safe builds its pointer-stability lock).
fn listItem(t: TypeId) ?TypeId {
    _ = structOf(t) orelse return null;
    const items_f = fieldNamed(t, "items") orelse return null;
    _ = fieldNamed(t, "capacity") orelse return null;
    return switch (info(items_f.type).type) {
        .pointer => |p| if (p.size == .slice and p.child != .none) p.child else null,
        else => null,
    };
}

fn isByte(t: TypeId) bool {
    return switch (info(t).type) {
        .int => |i| i.bits == 8 and i.signedness == .unsigned,
        else => false,
    };
}

fn isString(t: TypeId) bool {
    return switch (info(t).type) {
        .pointer => |p| p.size == .slice and p.child != .none and isByte(p.child),
        else => false,
    };
}

/// A slice's item type (not a string's).
fn sliceItem(t: TypeId) ?TypeId {
    return switch (info(t).type) {
        .pointer => |p| if (p.size == .slice and p.child != .none and !isByte(p.child)) p.child else null,
        else => null,
    };
}

/// Types not looked into: an allocator is the editor's, not the document's.
fn skipped(t: TypeId) bool {
    return t == t_alloc or t == t_arena;
}

const Deref = enum { none, data, object };

/// A single pointer worth following: to a space kind's data (its object's
/// part) or to a GOM object.
fn derefKind(t: TypeId) Deref {
    // An object as the model holds it (address and type), or a reference.
    if (t == t_obj) return .object;
    return switch (info(t).type) {
        .ref => .object,
        .pointer => |p| if (p.size != .one or p.child == .none) .none else for (t_data) |d| {
            if (d == p.child) break .data;
        } else .none,
        else => .none,
    };
}

/// The object `v` (an `Obj` or a reference) names; null for none.
fn objOf(v: Val) ?Obj {
    if (v.t == t_obj) return @as(*const Obj, @ptrCast(@alignCast(v.p))).*;
    return @as(*const gom.RefSlot, @ptrCast(@alignCast(v.p))).get();
}

fn pointee(v: Val) *anyopaque {
    return @as(*const *anyopaque, @ptrCast(@alignCast(v.p))).*;
}

/// `v`, through a pointer to a space's data.
fn deref(v: Val) Val {
    if (derefKind(v.t) != .data) return v;
    return .{ .t = info(v.t).type.pointer.child, .p = pointee(v) };
}

fn objectAt(v: Val) ?Obj {
    return switch (derefKind(v.t)) {
        .object => objOf(v),
        .data => objects.get(@intFromPtr(pointee(v))),
        .none => objects.get(@intFromPtr(v.p)),
    };
}

/// A list's or slice's items: where they start and how many.
const Items = struct { item: TypeId, base: [*]u8, len: usize, capacity: ?usize = null };

fn itemsOf(v: Val) ?Items {
    if (listItem(v.t)) |it| {
        const f = fieldNamed(v.t, "items").?;
        const sl: *const []u8 = @ptrCast(@alignCast(v.at(f.type, f.offset).p));
        const c = fieldNamed(v.t, "capacity").?;
        const cap: *const usize = @ptrCast(@alignCast(v.at(c.type, c.offset).p));
        return .{ .item = it, .base = sl.ptr, .len = sl.len, .capacity = cap.* };
    }
    if (sliceItem(v.t)) |it| {
        const sl: *const []u8 = @ptrCast(@alignCast(v.p));
        return .{ .item = it, .base = sl.ptr, .len = sl.len };
    }
    return null;
}

fn itemAt(its: Items, i: usize) Val {
    return .{ .t = its.item, .p = @ptrCast(its.base + i * info(its.item).size) };
}

fn optionalPayload(v: Val) ?Val {
    const o = info(v.t).type.optional;
    const some = o.some orelse return null;
    return .{ .t = o.child, .p = some(v.p) orelse return null };
}

/// A tagged union's active field: its name and payload.
fn activeField(v: Val) ?struct { name: []const u8, v: Val } {
    const u = info(v.t).type.@"union";
    const acc = u.access orelse return null;
    const f = u.fields[acc.active(v.p)];
    return .{ .name = f.name, .v = .{ .t = f.type, .p = acc.payload(v.p) } };
}

var scalar_memo: std.AutoHashMapUnmanaged(TypeId, bool) = .empty;

/// A value shown on one line: a number, a name, a string, an ID, a
/// pointer, or a small struct of those (a point, a box, margins).
fn isScalar(t: TypeId) bool {
    if (scalar_memo.get(t)) |b| return b;
    scalar_memo.put(gpa, t, true) catch {};
    const b = scalarOf(t);
    scalar_memo.put(gpa, t, b) catch {};
    return b;
}

fn scalarOf(t: TypeId) bool {
    if (t == t_id or isString(t)) return true;
    if (listItem(t) != null or sliceItem(t) != null or derefKind(t) != .none) return false;
    return switch (info(t).type) {
        .void, .bool, .int, .float, .@"enum", .pointer, .@"opaque", .ref, .namespace, .interface, .@"fn", .function => true,
        .optional => |o| isScalar(o.child),
        .array => |a| a.len <= 4 and isScalar(a.child) or isByte(a.child),
        .@"struct" => |s| blk: {
            if (s.fields.len > 6) break :blk false;
            for (s.fields) |f| if (!isScalar(f.type)) break :blk false;
            break :blk true;
        },
        .@"union" => |u| blk: {
            if (u.tag_type == .none) break :blk true;
            for (u.fields) |f| if (!isScalar(f.type)) break :blk false;
            break :blk true;
        },
        .class => false,
    };
}

/// A row in the tree: something that holds other things.
fn isNode(t: TypeId) bool {
    return !skipped(t) and !isScalar(t);
}

/// The type's name as shown.
fn typeName(t: TypeId, buf: []u8) []const u8 {
    if (isString(t)) return "string";
    if (listItem(t) orelse sliceItem(t)) |it| return std.fmt.bufPrint(buf, "[]{s}", .{info(it).name}) catch "[]";
    return switch (info(t).type) {
        .optional => |o| std.fmt.bufPrint(buf, "?{s}", .{info(o.child).name}) catch "?",
        .pointer => |p| switch (derefKind(t)) {
            .object => "object",
            .data => info(p.child).name,
            .none => "pointer",
        },
        else => info(t).name,
    };
}

fn readId(v: Val) u128 {
    return @as(*align(1) const u128, @ptrCast(v.p)).*;
}

fn stringOf(v: Val) []const u8 {
    return @as(*const []const u8, @ptrCast(@alignCast(v.p))).*;
}

/// An object's name, if it has one.
fn nameOf(v_: Val) ?[]const u8 {
    const v = deref(v_);
    inline for (.{ "name", "designator" }) |n| if (fieldNamed(v.t, n)) |f| if (isString(f.type)) {
        const s = stringOf(v.at(f.type, f.offset));
        if (s.len > 0) return s;
    };
    return null;
}

fn idOf(v_: Val) u128 {
    const v = deref(v_);
    const f = fieldNamed(v.t, "id") orelse return 0;
    if (f.type != t_id) return 0;
    return readId(v.at(f.type, f.offset));
}

// The indexes, made again when the document changes ----------------------------

var index_arena: ?std.heap.ArenaAllocator = null;
var indexed_model: ?*const Model = null;
var indexed_rev: u64 = std.math.maxInt(u64);
/// Every object with an ID: where it is, and its name.
const Found = struct { path: []const u8, name: []const u8 };
var ids: std.AutoHashMapUnmanaged(u128, Found) = .empty;
/// Every field holding an ID (other than an object's own), by the ID.
var refs: std.AutoHashMapUnmanaged(u128, std.ArrayList([]const u8)) = .empty;
/// Heap bytes per display key, for this revision.
var sizes: std.AutoHashMapUnmanaged(u64, usize) = .empty;
/// The GOM objects, by the address of their data part (a space's data, as
/// the model's lists point at it) and by their own.
var objects: std.AutoHashMapUnmanaged(usize, Obj) = .empty;
/// Each object's identity (its space's ID), as a gom4z identity table.
var identity: gom.Identity = .{};
/// The objects' references to each other (gom4z's reverse index).
var uses: gom.Uses = .{};

fn reindex(m: *const Model) void {
    initTypes();
    if (indexed_model == m and indexed_rev == m.revision) return;
    indexed_model = m;
    indexed_rev = m.revision;
    if (index_arena) |*a| a.deinit();
    index_arena = .init(gpa);
    const a = index_arena.?.allocator();
    ids = .empty;
    refs = .empty;
    objects = .empty;
    identity = .{};
    uses = .{};
    sizes.clearRetainingCapacity();
    var all: std.ArrayList(Obj) = .empty;
    inline for (.{ .{ "spaces", .canvas }, .{ "sketches", .sketch }, .{ "sheets", .sheet }, .{ "flows", .flow }, .{ "plans", .plan } }) |e| {
        for (@field(m.*, e[0]).items) |d| {
            const h = space_list.objectOf(e[1], d);
            objects.put(a, @intFromPtr(d), h) catch {};
            objects.put(a, h.addr(), h) catch {};
            all.append(a, h) catch {};
            if (d.id != .none) identity.assign(a, h, @fromBackingInt(@intCast(@backingInt(d.id)))) catch {};
        }
    }
    uses.rebuild(reg, a, all.items) catch {};
    var p: Path = .{};
    walkIndex(root(m), &p, "");
}

fn root(m: *const Model) Val {
    return .{ .t = t_model, .p = @constCast(m) };
}

/// The path of the object with ID `id`, if there is one.
pub fn pathOfId(id: ObjectId) ?[]const u8 {
    if (id == .none) return null;
    return if (ids.get(@backingInt(id))) |f| f.path else null;
}

// Paths ------------------------------------------------------------------------

const Path = struct {
    buf: [512]u8 = undefined,
    len: usize = 0,

    fn get(p: *const Path) []const u8 {
        return p.buf[0..p.len];
    }

    /// Appends a step; returns the length to go back to.
    fn push(p: *Path, comptime fmt: []const u8, args: anytype) usize {
        const was = p.len;
        const s = std.fmt.bufPrint(p.buf[p.len..], fmt, args) catch return was;
        p.len += s.len;
        return was;
    }

    fn pop(p: *Path, was: usize) void {
        p.len = was;
    }
};

fn keyOf(parent: u64, step: []const u8) u64 {
    return std.hash.Wyhash.hash(parent, step);
}

// Walking ----------------------------------------------------------------------

/// Whether a value of type `t` might hold an object ID (or be worth
/// walking): numbers and strings never do. Shallow, so recursive types end.
fn mayHold(t: TypeId) bool {
    if (t == t_id) return true;
    if (isString(t) or skipped(t)) return false;
    if (listItem(t) != null or sliceItem(t) != null or derefKind(t) == .data) return true;
    return switch (info(t).type) {
        .void, .bool, .int, .float, .@"enum", .pointer, .@"opaque", .ref, .namespace, .interface => false,
        else => true,
    };
}

/// Notes every object's ID and every reference to one, below `v`.
fn walkIndex(v_: Val, p: *Path, field: []const u8) void {
    const a = index_arena.?.allocator();
    if (skipped(v_.t)) return;
    if (v_.t == t_id) {
        const id = readId(v_);
        if (id == 0 or std.mem.eql(u8, field, "id")) return;
        const e = refs.getOrPut(a, id) catch return;
        if (!e.found_existing) e.value_ptr.* = .empty;
        e.value_ptr.append(a, a.dupe(u8, bare(p.get())) catch return) catch {};
        return;
    }
    const v = deref(v_);
    if (itemsOf(v)) |its| {
        if (!mayHold(its.item)) return;
        for (0..its.len) |i| {
            const was = p.push("[{d}]", .{i});
            defer p.pop(was);
            walkIndex(itemAt(its, i), p, "");
        }
        return;
    }
    switch (info(v.t).type) {
        .@"struct" => |s| {
            const id = idOf(v);
            if (id != 0) ids.put(a, id, .{
                .path = a.dupe(u8, bare(p.get())) catch return,
                .name = nameOf(v) orelse "",
            }) catch {};
            for (s.fields) |f| {
                if (!mayHold(f.type)) continue;
                const was = p.push(".{s}", .{f.name});
                defer p.pop(was);
                walkIndex(v.at(f.type, f.offset), p, f.name);
            }
        },
        .optional => if (optionalPayload(v)) |x| walkIndex(x, p, field),
        .@"union" => if (activeField(v)) |af| {
            const was = p.push(".{s}", .{af.name});
            defer p.pop(was);
            walkIndex(af.v, p, af.name);
        },
        .array => |ar| if (mayHold(ar.child)) for (0..ar.len) |i| {
            const was = p.push("[{d}]", .{i});
            defer p.pop(was);
            walkIndex(v.at(ar.child, i * info(ar.child).size), p, "");
        },
        else => {},
    }
}

fn mayHoldHeap(t: TypeId) bool {
    if (skipped(t)) return false;
    if (isString(t) or listItem(t) != null or sliceItem(t) != null or derefKind(t) == .data) return true;
    return switch (info(t).type) {
        .void, .bool, .int, .float, .@"enum", .pointer, .@"opaque", .ref, .namespace, .interface => false,
        else => true,
    };
}

/// The heap memory below `v`: its lists' capacity and its slices, and what
/// their items hold, all the way down; a space's data, its whole object.
/// Other single pointers are not followed (not owned, or shared).
fn heapBytes(v: Val) usize {
    if (skipped(v.t)) return 0;
    if (derefKind(v.t) == .data) {
        const obj = objectAt(v);
        return (if (obj) |h| @as(usize, info(h.type).size) else 0) + heapBytes(deref(v));
    }
    if (isString(v.t)) return stringOf(v).len;
    if (itemsOf(v)) |its| {
        var n: usize = (its.capacity orelse its.len) * info(its.item).size;
        if (mayHoldHeap(its.item)) for (0..its.len) |i| {
            n += heapBytes(itemAt(its, i));
        };
        return n;
    }
    return switch (info(v.t).type) {
        .@"struct" => |s| blk: {
            var n: usize = 0;
            for (s.fields) |f| if (mayHoldHeap(f.type)) {
                n += heapBytes(v.at(f.type, f.offset));
            };
            break :blk n;
        },
        .optional => if (optionalPayload(v)) |x| heapBytes(x) else 0,
        .@"union" => if (activeField(v)) |af| heapBytes(af.v) else 0,
        .array => |ar| blk: {
            var n: usize = 0;
            if (mayHoldHeap(ar.child)) for (0..ar.len) |i| {
                n += heapBytes(v.at(ar.child, i * info(ar.child).size));
            };
            break :blk n;
        },
        else => 0,
    };
}

fn sizeCached(v: Val, key: u64) usize {
    if (sizes.get(key)) |n| return n;
    const n = heapBytes(v);
    sizes.put(gpa, key, n) catch {};
    return n;
}

fn fmtBytes(buf: []u8, n: usize) []const u8 {
    const f: f64 = @floatFromInt(n);
    return (if (n < 1024)
        std.fmt.bufPrint(buf, "{d} B", .{n})
    else if (n < 1024 * 1024)
        std.fmt.bufPrint(buf, "{d:.1} KB", .{f / 1024})
    else
        std.fmt.bufPrint(buf, "{d:.2} MB", .{f / (1024 * 1024)})) catch "";
}

// Containment by reference -------------------------------------------------------

/// Objects that name their holder by ID, listed under it in the tree as a
/// browser lists an element's children: `list`'s items whose `field` is
/// the holder's ID, under the holder (an item of `holder_list`). By name,
/// looked up in the type table.
const Rel = struct {
    holder_list: []const u8,
    list: []const u8,
    field: []const u8,
    label: []const u8,
};

const rels = [_]Rel{
    .{ .holder_list = "spaces", .list = "panels", .field = "space", .label = "panels in it" },
    .{ .holder_list = "sketches", .list = "figures", .field = "sketch", .label = "its drawings" },
};

/// The model's list `name`.
fn modelList(m: *const Model, name: []const u8) ?Items {
    const f = fieldNamed(t_model, name) orelse return null;
    return itemsOf(root(m).at(f.type, f.offset));
}

/// The ID item `it` names in its field `name` (0 for none).
fn idField(it_: Val, name: []const u8) u128 {
    const it = deref(it_);
    const f = fieldNamed(it.t, name) orelse return 0;
    if (f.type != t_id) return 0;
    return readId(it.at(f.type, f.offset));
}

/// The item type of the model's list `name`, through pointers.
fn holderType(name: []const u8) TypeId {
    const its = listItem((fieldNamed(t_model, name) orelse return .none).type) orelse return .none;
    return if (derefKind(its) == .data) info(its).type.pointer.child else its;
}

// The Browser's inspector mode ------------------------------------------------------

/// Notes the editor's context, following it when it changes; indexes the
/// document again when it has changed. Called by both halves each frame.
fn prepare(host: Host, allocator: std.mem.Allocator) void {
    gpa = allocator;
    const m = host.model;
    reindex(m);
    if (host.context) |c| {
        if (follow and (seen_len != c.len or !std.mem.eql(u8, seen_buf[0..seen_len], c))) {
            reveal(m, c);
        }
        const n = @min(c.len, seen_buf.len);
        @memcpy(seen_buf[0..n], c[0..n]);
        seen_len = n;
    }
}

/// The tree, in the Browser pane: the document as what holds what.
pub fn tree(host: Host, allocator: std.mem.Allocator) void {
    prepare(host, allocator);
    const m = host.model;
    {
        var top = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .padding = .{ .x = 6, .w = 4, .y = 2, .h = 4 } });
        defer top.deinit();
        var total: [32]u8 = undefined;
        const ink = dvui.themeGet().color(.window, .text);
        dvui.label(@src(), "{d} objects, {d} GOM objects, {s}", .{ ids.count(), identity.count(), fmtBytes(&total, sizeCached(root(m), 0)) }, .{ .gravity_y = 0.5, .color_text = .{ .color = ink.opacity(chrome.quiet()) } });
        _ = dvui.checkbox(@src(), &follow, labels.get("inspector.follow"), .{ .gravity_x = 1, .gravity_y = 0.5, .tag = "inspector.follow" });
    }
    var scroll = dvui.scrollArea(@src(), .{ .vertical_bar = .hide, .horizontal_bar = .hide }, .{ .expand = .both, .background = false });
    defer scroll.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal });
    defer body.deinit();
    var p: Path = .{};
    if (row(host, "Document", info(t_model).name, sizeCached(root(m), 0), true, 0, 0, "")) children(host, root(m), &p, 0, 1);
}

/// The chosen object, in the Properties pane: its fields, what names it.
pub fn details(host: Host, allocator: std.mem.Allocator) void {
    prepare(host, allocator);
    var scroll = dvui.scrollArea(@src(), .{ .vertical_bar = .hide, .horizontal_bar = .hide }, .{ .expand = .both, .background = false });
    defer scroll.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .padding = .all(8) });
    defer body.deinit();
    var p: Path = .{};
    showAt(host, root(host.model), chosen(), &p);
}

/// Chooses `path` and opens every row down to it.
fn reveal(m: *const Model, path: []const u8) void {
    choose(path);
    scroll_due = true;
    opened.put(gpa, 0, {}) catch {};
    // The steps down to it, as the tree shows them: an object listed under
    // its holder by reference starts there.
    var key: u64 = 0;
    var rest = path;
    for (rels) |r| {
        if (path.len <= r.list.len or !std.mem.startsWith(u8, path, r.list) or path[r.list.len] != '[') continue;
        const ix = parseIndex(path[r.list.len..]) orelse continue;
        const list = modelList(m, r.list) orelse continue;
        if (ix.i >= list.len) continue;
        const hid = idField(itemAt(list, ix.i), r.field);
        const holders = modelList(m, r.holder_list) orelse continue;
        for (0..holders.len) |hi| if (idOf(itemAt(holders, hi)) == hid) {
            var buf: [64]u8 = undefined;
            var sb: [64]u8 = undefined;
            key = keyOf(key, std.fmt.bufPrint(&sb, ".{s}", .{r.holder_list}) catch "");
            opened.put(gpa, key, {}) catch {};
            key = keyOf(key, std.fmt.bufPrint(&buf, "[{d}]", .{hi}) catch "");
            opened.put(gpa, key, {}) catch {};
            key = keyOf(key, std.fmt.bufPrint(&sb, "@{s}", .{r.list}) catch "");
            opened.put(gpa, key, {}) catch {};
            const own = path[0 .. r.list.len + ix.len];
            key = keyOf(key, own);
            opened.put(gpa, key, {}) catch {};
            rest = path[own.len..];
            break;
        };
        break;
    }
    var i: usize = 0;
    while (i < rest.len) {
        var j = i + 1;
        while (j < rest.len and rest[j] != '.' and rest[j] != '[') j += 1;
        // The first step of a path at the root has no dot.
        const step = rest[i..j];
        key = keyOf(key, if (key == 0 and step[0] != '.' and step[0] != '[') dotted(step) else step);
        // Only the rows above it open; the chosen row keeps its own state.
        if (j < rest.len) opened.put(gpa, key, {}) catch {};
        i = j;
    }
}

var dotted_buf: [128]u8 = undefined;
fn dotted(step: []const u8) []const u8 {
    return std.fmt.bufPrint(&dotted_buf, ".{s}", .{step}) catch step;
}

/// "[12]…" → 12 and the length of "[12]".
fn parseIndex(s: []const u8) ?struct { i: usize, len: usize } {
    if (s.len < 3 or s[0] != '[') return null;
    const close = std.mem.indexOfScalar(u8, s, ']') orelse return null;
    const i = std.fmt.parseInt(usize, s[1..close], 10) catch return null;
    return .{ .i = i, .len = close + 1 };
}

/// A path as shown and chosen: the leading dot dropped.
fn bare(path: []const u8) []const u8 {
    return if (path.len > 0 and path[0] == '.') path[1..] else path;
}

// The tree ---------------------------------------------------------------------

/// One row; whether it is open.
fn row(host: Host, text: []const u8, type_name: []const u8, bytes: usize, has_children: bool, key: u64, depth: usize, path: []const u8) bool {
    const is_open = has_children and opened.contains(key);
    const selected = std.mem.eql(u8, bare(path), chosen());
    var r = dvui.box(@src(), .{ .dir = .horizontal }, treerow.rowOptions(depth, @truncate(key), if (selected) host.accent_tint else null));
    defer r.deinit();
    if (selected and scroll_due) {
        scroll_due = false;
        dvui.scrollTo(.{ .screen_rect = r.data().borderRectScale().r });
    }
    if (has_children) {
        if (dvui.buttonIcon(@src(), if (is_open) "close" else "open", if (is_open) dvui.entypo.chevron_small_down else dvui.entypo.chevron_small_right, .{}, .{}, treerow.chevron)) {
            if (is_open) _ = opened.remove(key) else opened.put(gpa, key, {}) catch {};
        }
    } else treerow.noChevron();
    var name_wd: dvui.WidgetData = undefined;
    if (dvui.labelClick(@src(), "{s}", .{text}, .{}, .{ .data_out = &name_wd, .padding = treerow.name_padding, .gravity_y = 0.5 })) {
        choose(bare(path));
        if (has_children and !is_open) opened.put(gpa, key, {}) catch {};
    }
    if (selected) treerow.chosenBar(&name_wd, host.accent);
    treerow.kind(type_name);
    var buf: [32]u8 = undefined;
    treerow.figure(fmtBytes(&buf, bytes));
    return is_open;
}

/// Whether a value has anything below it to list in the tree.
fn hasChildren(v_: Val) bool {
    if (derefKind(v_.t) == .object) return true;
    const v = deref(v_);
    if (itemsOf(v)) |its| return its.len > 0;
    return switch (info(v.t).type) {
        .optional => if (optionalPayload(v)) |x| hasChildren(x) else false,
        .@"union" => if (activeField(v)) |af| isNode(af.v.t) else false,
        .@"struct" => |s| blk: {
            for (s.fields) |f| if (isNode(f.type) and present(v.at(f.type, f.offset))) break :blk true;
            for (rels) |r| if (v.t == holderType(r.holder_list)) {
                const m = indexed_model orelse break :blk false;
                const list = modelList(m, r.list) orelse continue;
                const id = idOf(v);
                for (0..list.len) |i| if (idField(itemAt(list, i), r.field) == id) break :blk true;
            };
            break :blk false;
        },
        else => false,
    };
}

/// Whether a field is worth a row of its own in the tree: an empty list or
/// a missing part is shown only on the right.
fn present(v: Val) bool {
    if (itemsOf(v)) |its| return its.len > 0;
    return switch (info(v.t).type) {
        .optional => if (optionalPayload(v)) |x| present(x) else false,
        else => true,
    };
}

/// Most items listed under one row; the rest are counted.
const max_items = 400;

/// The rows below `v`.
fn children(host: Host, v_: Val, p: *Path, key: u64, depth: usize) void {
    if (derefKind(v_.t) == .object) return if (objOf(v_)) |o| parts(host, o, p, key, depth);
    const v = deref(v_);
    if (itemsOf(v)) |its| return items(host, its, p, key, depth);
    switch (info(v.t).type) {
        .optional => if (optionalPayload(v)) |x| children(host, x, p, key, depth),
        .@"union" => if (activeField(v)) |af| if (isNode(af.v.t)) {
            var sb: [64]u8 = undefined;
            child(host, af.v, p, std.fmt.bufPrint(&sb, ".{s}", .{af.name}) catch "", af.name, key, depth);
        },
        .@"struct" => |s| {
            for (s.fields) |f| {
                if (!isNode(f.type)) continue;
                const x = v.at(f.type, f.offset);
                if (!present(x)) continue;
                var sb: [96]u8 = undefined;
                child(host, x, p, std.fmt.bufPrint(&sb, ".{s}", .{f.name}) catch "", f.name, key, depth);
            }
            // What names this object as its holder.
            for (rels) |r| if (v.t == holderType(r.holder_list)) related(host, r, v, key, depth);
        },
        else => {},
    }
}

/// A GOM object's parts, root class first, each by its class's name.
fn parts(host: Host, h: Obj, p: *Path, key: u64, depth: usize) void {
    var buf: [16]TypeId = undefined;
    for (reg.chain(h.type, &buf)) |lv| {
        const c = info(lv).type.class;
        const pv: Val = .{ .t = c.part, .p = @ptrCast(h.bytes() + c.part_offset) };
        var sb: [96]u8 = undefined;
        child(host, pv, p, std.fmt.bufPrint(&sb, ".{s}", .{info(lv).name}) catch "", info(lv).name, key, depth);
    }
}

fn items(host: Host, its: Items, p: *Path, key: u64, depth: usize) void {
    for (0..@min(its.len, max_items)) |i| {
        const it = itemAt(its, i);
        var sb: [32]u8 = undefined;
        const step = std.fmt.bufPrint(&sb, "[{d}]", .{i}) catch "";
        var lb: [200]u8 = undefined;
        const id = idOf(it);
        const name = nameOf(it);
        const obj = objectAt(it);
        var cb: [64]u8 = undefined;
        const cls: []const u8 = if (obj) |h| (std.fmt.bufPrint(&cb, "  {s}", .{info(h.type).name}) catch "") else "";
        const text = if (name) |n|
            (if (id != 0) std.fmt.bufPrint(&lb, "{s}  {s}  #{d}{s}", .{ step, n, id, cls }) else std.fmt.bufPrint(&lb, "{s}  {s}{s}", .{ step, n, cls })) catch step
        else if (id != 0) std.fmt.bufPrint(&lb, "{s}  #{d}{s}", .{ step, id, cls }) catch step else std.fmt.bufPrint(&lb, "{s}{s}", .{ step, cls }) catch step;
        if (isNode(its.item)) {
            child(host, it, p, step, text, key, depth);
        } else {
            // A list of values: each a row of its own, its value as its text.
            const was = p.push("{s}", .{step});
            defer p.pop(was);
            var vb: [160]u8 = undefined;
            var w: std.Io.Writer = .fixed(&vb);
            w.print("{s}  ", .{step}) catch {};
            value(it, &w);
            var tb: [96]u8 = undefined;
            _ = row(host, w.buffered(), typeName(its.item, &tb), heapBytes(it), false, keyOf(key, step), depth, p.get());
        }
    }
    if (its.len > max_items) dvui.label(@src(), "… {d} more", .{its.len - max_items}, .{ .margin = .{ .x = @floatFromInt(depth * 14 + 20) } });
}

fn child(host: Host, v: Val, p: *Path, step: []const u8, text: []const u8, key: u64, depth: usize) void {
    const was = p.push("{s}", .{step});
    defer p.pop(was);
    const k = keyOf(key, step);
    var label_buf: [220]u8 = undefined;
    const shown = if (itemsOf(v)) |its| std.fmt.bufPrint(&label_buf, "{s} ({d})", .{ text, its.len }) catch text else text;
    var tb: [96]u8 = undefined;
    if (row(host, shown, typeName(v.t, &tb), sizeCached(v, k), hasChildren(v), k, depth, p.get())) children(host, v, p, k, depth + 1);
}

/// The objects naming `holder` as theirs, under it.
fn related(host: Host, r: Rel, holder: Val, key: u64, depth: usize) void {
    const m = indexed_model orelse return;
    const list = modelList(m, r.list) orelse return;
    const hid = idOf(holder);
    var n: usize = 0;
    for (0..list.len) |i| {
        if (idField(itemAt(list, i), r.field) == hid) n += 1;
    }
    if (n == 0) return;
    var gb: [64]u8 = undefined;
    const gk = keyOf(key, std.fmt.bufPrint(&gb, "@{s}", .{r.list}) catch "");
    var lb: [64]u8 = undefined;
    if (!row(host, std.fmt.bufPrint(&lb, "{s} ({d})", .{ r.label, n }) catch r.label, "by reference", 0, true, gk, depth, "@")) return;
    for (0..list.len) |i| {
        const it = itemAt(list, i);
        if (idField(it, r.field) != hid) continue;
        var p: Path = .{};
        _ = p.push("{s}[{d}]", .{ r.list, i });
        var tb: [200]u8 = undefined;
        const text = std.fmt.bufPrint(&tb, "{s}  {s}  #{d}", .{ p.get(), nameOf(it) orelse "", idOf(it) }) catch p.get();
        const k = keyOf(gk, p.get());
        var nb: [96]u8 = undefined;
        if (row(host, text, typeName(list.item, &nb), sizeCached(it, k), true, k, depth + 1, p.get())) children(host, it, &p, k, depth + 2);
    }
}

// Values -----------------------------------------------------------------------

/// A value on one line, read through the type table.
fn value(v: Val, w: *std.Io.Writer) void {
    if (v.t == t_id) {
        const id = readId(v);
        if (id == 0) return w.writeAll("none") catch {};
        w.print("#{d}", .{id}) catch {};
        if (ids.get(id)) |fd| w.print(" {s}", .{if (fd.name.len > 0) fd.name else fd.path}) catch {} else w.writeAll(" (missing)") catch {};
        return;
    }
    if (isString(v.t)) {
        const s = stringOf(v);
        w.writeByte('"') catch {};
        for (s[0..@min(s.len, 120)]) |c| switch (c) {
            '\n' => w.writeAll("\\n") catch {},
            '"' => w.writeAll("\\\"") catch {},
            else => w.writeByte(if (c < 0x20) '?' else c) catch {},
        };
        w.writeByte('"') catch {};
        if (s.len > 120) w.print("… ({d} bytes)", .{s.len}) catch {};
        return;
    }
    if (itemsOf(v)) |its| return (if (its.capacity) |c| w.print("{d} items (capacity {d})", .{ its.len, c }) else w.print("{d} items", .{its.len})) catch {};
    switch (derefKind(v.t)) {
        .object => {
            const h = objOf(v) orelse return w.writeAll("null") catch {};
            var b: [128]u8 = undefined;
            w.print("-> {s}", .{reg.qualifiedName(h.type, &b)}) catch {};
            if (identity.idOf(h)) |id| w.print(" #{d}", .{@backingInt(id)}) catch {};
            return;
        },
        .data => {
            const d = deref(v);
            w.print("{s} {s} #{d}", .{ info(d.t).name, nameOf(d) orelse "", idOf(d) }) catch {};
            return;
        },
        .none => {},
    }
    switch (info(v.t).type) {
        .float => |fl| {
            const f: f64 = if (fl.bits == 32) @as(*const f32, @ptrCast(@alignCast(v.p))).* else if (fl.bits == 64) @as(*const f64, @ptrCast(@alignCast(v.p))).* else std.math.nan(f64);
            if (f == @trunc(f) and @abs(f) < 1e15) w.print("{d}", .{f}) catch {} else w.print("{d:.6}", .{f}) catch {};
        },
        .@"enum" => {
            const before = w.end;
            _ = reg.format(.{ .name = "", .type = v.t, .ptr = v.p, .depth = 0 }, w) catch {};
            // Its name without the leading dot, as code writes a tag.
            if (w.end > before and w.buffer[before] == '.') {
                std.mem.copyForwards(u8, w.buffer[before .. w.end - 1], w.buffer[before + 1 .. w.end]);
                w.end -= 1;
            }
        },
        .void => w.writeAll("—") catch {},
        .optional => if (optionalPayload(v)) |x| value(x, w) else w.writeAll("null") catch {},
        .pointer => w.writeAll("pointer") catch {},
        .array => |a| {
            if (isByte(a.child)) {
                const s: [*]const u8 = @ptrCast(v.p);
                const end = std.mem.indexOfScalar(u8, s[0..a.len], 0) orelse a.len;
                w.print("\"{s}\"", .{s[0..@min(end, 80)]}) catch {};
            } else if (isScalar(v.t)) {
                w.writeByte('[') catch {};
                for (0..a.len) |i| {
                    if (i > 0) w.writeAll(", ") catch {};
                    value(v.at(a.child, i * info(a.child).size), w);
                }
                w.writeByte(']') catch {};
            } else w.print("{d} items", .{a.len}) catch {};
        },
        .@"struct" => |s| {
            if (!isScalar(v.t)) return w.print("{{{d} fields}}", .{s.fields.len}) catch {};
            for (s.fields, 0..) |f, i| {
                if (i > 0) w.writeAll(", ") catch {};
                w.print("{s} ", .{f.name}) catch {};
                value(v.at(f.type, f.offset), w);
            }
            if (s.fields.len == 0) w.writeAll("{}") catch {};
        },
        .@"union" => |u| {
            if (u.tag_type == .none) return w.writeAll("(untagged)") catch {};
            const af = activeField(v) orelse return;
            w.print(".{s}", .{af.name}) catch {};
            if (info(af.v.t).type != .void) {
                w.writeByte(' ') catch {};
                if (isScalar(af.v.t)) value(af.v, w) else w.writeAll("{…}") catch {};
            }
        },
        .@"opaque" => w.writeAll("(opaque)") catch {},
        else => _ = reg.format(.{ .name = "", .type = v.t, .ptr = v.p, .depth = 0 }, w) catch {},
    }
}

// The chosen object ----------------------------------------------------------------

/// Walks `rest` of the chosen path down from `v` and shows what it ends at.
fn showAt(host: Host, v_: Val, rest: []const u8, p: *Path) void {
    if (rest.len == 0) return props(host, v_, p);
    const v = deref(v_);
    // A step: "[i]" or ".name" (the first, at the root, has no dot).
    if (rest[0] == '[') {
        const ix = parseIndex(rest) orelse return missing(rest);
        const next: Val = if (itemsOf(v)) |its| blk: {
            if (ix.i >= its.len) return missing(rest);
            break :blk itemAt(its, ix.i);
        } else switch (info(v.t).type) {
            .array => |a| blk: {
                if (ix.i >= a.len) return missing(rest);
                break :blk v.at(a.child, ix.i * info(a.child).size);
            },
            else => return missing(rest),
        };
        const was = p.push("{s}", .{rest[0..ix.len]});
        defer p.pop(was);
        return showAt(host, next, rest[ix.len..], p);
    }
    const from: usize = if (rest[0] == '.') 1 else 0;
    var end = from;
    while (end < rest.len and rest[end] != '.' and rest[end] != '[') end += 1;
    const name = rest[from..end];
    if (derefKind(v.t) == .object) {
        const h = objOf(v) orelse return missing(rest);
        var buf: [16]TypeId = undefined;
        for (reg.chain(h.type, &buf)) |lv| if (std.mem.eql(u8, info(lv).name, name)) {
            const c = info(lv).type.class;
            const was = p.push(".{s}", .{name});
            defer p.pop(was);
            return showAt(host, .{ .t = c.part, .p = @ptrCast(h.bytes() + c.part_offset) }, rest[end..], p);
        };
        return missing(rest);
    }
    switch (info(v.t).type) {
        .optional => return if (optionalPayload(v)) |x| showAt(host, x, rest, p) else missing(rest),
        .@"struct" => if (!skipped(v.t)) if (fieldNamed(v.t, name)) |f| {
            const was = p.push("{s}{s}", .{ if (p.len > 0) "." else "", f.name });
            defer p.pop(was);
            return showAt(host, v.at(f.type, f.offset), rest[end..], p);
        },
        .@"union" => if (activeField(v)) |af| if (std.mem.eql(u8, af.name, name)) {
            const was = p.push(".{s}", .{af.name});
            defer p.pop(was);
            return showAt(host, af.v, rest[end..], p);
        },
        else => {},
    }
    missing(rest);
}

fn missing(rest: []const u8) void {
    dvui.label(@src(), "Not in the document now: {s}", .{rest}, .{});
}

/// The chosen object: where it is, what it is, its fields, what names it.
fn props(host: Host, v_: Val, p: *Path) void {
    const ink = dvui.themeGet().color(.window, .text);
    const obj = objectAt(v_);
    const v = if (derefKind(v_.t) == .object) v_ else deref(v_);
    breadcrumbs(p.get());
    {
        // Its name, else the step it is reached by (its field or index).
        const path = p.get();
        var k = path.len;
        while (k > 0 and path[k - 1] != '.' and path[k - 1] != '[') k -= 1;
        const last = if (k > 0 and path[k - 1] == '[') path[k - 1 ..] else path[k..];
        const title = nameOf(v) orelse (if (p.len == 0) "Document" else last);
        dvui.labelNoFmt(@src(), title, .{}, .{ .font = dvui.Font.theme(.heading), .margin = .{ .y = 4 } });
        var b: [32]u8 = undefined;
        var b2: [32]u8 = undefined;
        var tb: [96]u8 = undefined;
        dvui.label(@src(), "{s}  (type #{d} in the GOM type table)", .{ typeName(v.t, &tb), @backingInt(v.t) }, .{ .font = dvui.Font.theme(.mono), .color_text = .{ .color = ink.opacity(chrome.quiet()) } });
        dvui.label(@src(), "{s} inline, {s} on the heap", .{ fmtBytes(&b, info(v.t).size), fmtBytes(&b2, heapBytes(v)) }, .{ .font = dvui.Font.theme(.mono), .color_text = .{ .color = ink.opacity(chrome.quiet()) }, .margin = .{ .h = 6 } });
    }
    if (obj) |h| objectProps(host, h);
    if (derefKind(v.t) == .object) return;
    if (itemsOf(v)) |its| return listProps(host, its, p);
    switch (info(v.t).type) {
        .@"struct" => |s| {
            heading("Fields");
            for (s.fields, 0..) |f, i| fieldRow(host, v.at(f.type, f.offset), f.name, p, i);
            const id = idOf(v);
            if (id != 0) referencedBy(id);
        },
        .@"union" => |u| {
            if (u.tag_type == .none) return dvui.labelNoFmt(@src(), "(untagged union)", .{}, .{});
            heading("Variant");
            if (activeField(v)) |af| fieldRow(host, af.v, af.name, p, 0);
        },
        .optional => if (optionalPayload(v)) |x| props(host, x, p) else dvui.labelNoFmt(@src(), "null", .{}, .{}),
        else => {
            heading("Value");
            fieldRow(host, v, "value", p, 0);
        },
    }
}

/// What the GOM says of an object: its class chain, type, size, segment,
/// identity, and the objects referring to it (the reverse index).
fn objectProps(host: Host, h: Obj) void {
    _ = host;
    heading("Object");
    const ink = dvui.themeGet().color(.window, .text);
    const mono = dvui.Font.theme(.mono);
    var buf: [16]TypeId = undefined;
    const chain = reg.chain(h.type, &buf);
    var cb: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&cb);
    for (chain, 0..) |lv, i| w.print("{s}{s}", .{ if (i > 0) " › " else "", info(lv).name }) catch {};
    const lines = [_]struct { []const u8, []const u8 }{
        .{ "class", w.buffered() },
    };
    for (lines, 0..) |l, i| {
        var r = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = i });
        defer r.deinit();
        dvui.labelNoFmt(@src(), l[0], .{}, .{ .min_size_content = .{ .w = 120 }, .font = mono, .color_text = .{ .color = ink.opacity(chrome.quiet()) } });
        dvui.labelNoFmt(@src(), l[1], .{}, .{ .font = mono });
    }
    var b1: [32]u8 = undefined;
    dvui.label(@src(), "type #{d}, {s}, segment {s}", .{ @backingInt(h.type), fmtBytes(&b1, info(h.type).size), @tagName(reg.segmentOf(h)) }, .{ .font = mono, .color_text = .{ .color = ink.opacity(chrome.quiet()) } });
    for (chain, 0..) |lv, i| {
        const c = info(lv).type.class;
        var b2: [32]u8 = undefined;
        dvui.label(@src(), "part {s} at +{d}, {s}", .{ info(lv).name, c.part_offset, fmtBytes(&b2, info(c.part).size) }, .{ .id_extra = i, .font = mono, .color_text = .{ .color = ink.opacity(chrome.quiet()) } });
    }
    if (identity.idOf(h)) |id| {
        dvui.label(@src(), "identity #{d} (found again: {s})", .{ @backingInt(id), if (if (identity.find(id)) |f| f.eql(h) else false) "yes" else "no" }, .{ .font = mono, .color_text = .{ .color = ink.opacity(chrome.quiet()) } });
    } else dvui.labelNoFmt(@src(), "no identity", .{}, .{ .font = mono, .color_text = .{ .color = ink.opacity(chrome.quiet()) } });
    const users = uses.usersOf(h);
    var hb: [64]u8 = undefined;
    dvui.labelNoFmt(@src(), std.fmt.bufPrint(&hb, "GOM references to it: {d}", .{users.len}) catch "", .{}, .{ .font = mono, .color_text = .{ .color = ink.opacity(chrome.quiet()) } });
    for (users, 0..) |u, i| {
        var nb: [128]u8 = undefined;
        const id = if (identity.idOf(u.from)) |x| @backingInt(x) else 0;
        dvui.label(@src(), "  from {s} #{d}", .{ reg.qualifiedName(u.from.type, &nb), id }, .{ .id_extra = i, .font = mono });
    }
}

fn heading(text: []const u8) void {
    dvui.labelNoFmt(@src(), text, .{}, .{ .id_extra = std.hash.Wyhash.hash(0, text), .font = dvui.Font.theme(.heading), .margin = .{ .y = 8, .h = 2 } });
}

fn listProps(host: Host, its: Items, p: *Path) void {
    var hb: [48]u8 = undefined;
    heading(std.fmt.bufPrint(&hb, "Items ({d})", .{its.len}) catch "Items");
    for (0..@min(its.len, max_items)) |i| {
        var nb: [32]u8 = undefined;
        fieldRow(host, itemAt(its, i), std.fmt.bufPrint(&nb, "[{d}]", .{i}) catch "", p, i);
    }
    if (its.len > max_items) dvui.label(@src(), "… {d} more", .{its.len - max_items}, .{});
}

/// One field: its name, its value (a link when it leads somewhere), its type.
fn fieldRow(host: Host, v: Val, name: []const u8, p: *Path, i: usize) void {
    _ = host;
    const ink = dvui.themeGet().color(.window, .text);
    var r = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(i)) });
    defer r.deinit();
    dvui.labelNoFmt(@src(), name, .{}, .{ .min_size_content = .{ .w = 120 }, .font = dvui.Font.theme(.mono), .color_text = .{ .color = ink.opacity(chrome.quiet()) }, .gravity_y = 0.5 });
    var vb: [400]u8 = undefined;
    var w: std.Io.Writer = .fixed(&vb);
    const leads = isNode(v.t) and present(v);
    if (leads and derefKind(v.t) == .none) {
        if (nameOf(v)) |n| w.print("{s}  ", .{n}) catch {};
        const id = idOf(v);
        if (id != 0) w.print("#{d}  ", .{id}) catch {};
    }
    value(v, &w);
    // Where a click goes: inside it, or the object an ID names.
    var target_buf: [512]u8 = undefined;
    const target: ?[]const u8 = if (leads)
        (if (name.len > 0 and name[0] == '[')
            std.fmt.bufPrint(&target_buf, "{s}{s}", .{ p.get(), name }) catch null
        else
            std.fmt.bufPrint(&target_buf, "{s}{s}{s}", .{ p.get(), if (p.len > 0) "." else "", name }) catch null)
    else
        idTarget(v);
    const link = dvui.themeGet().focus;
    if (target) |t| {
        if (dvui.labelClick(@src(), "{s}", .{w.buffered()}, .{}, .{ .font = dvui.Font.theme(.mono), .color_text = .{ .color = link }, .gravity_y = 0.5, .expand = .horizontal })) {
            const m = indexed_model orelse return;
            reveal(m, t);
        }
    } else dvui.labelNoFmt(@src(), w.buffered(), .{}, .{ .font = dvui.Font.theme(.mono), .gravity_y = 0.5, .expand = .horizontal });
}

/// Where an ID (or an optional one) leads.
fn idTarget(v: Val) ?[]const u8 {
    if (v.t == t_id) return pathOfId(@fromBackingInt(@intCast(readId(v))));
    if (info(v.t).type == .optional) if (optionalPayload(v)) |x| if (x.t == t_id) return pathOfId(@fromBackingInt(@intCast(readId(x))));
    return null;
}

fn referencedBy(id: u128) void {
    const list = refs.get(id) orelse return;
    var hb: [48]u8 = undefined;
    heading(std.fmt.bufPrint(&hb, "Referenced by ({d})", .{list.items.len}) catch "Referenced by");
    const link = dvui.themeGet().focus;
    for (list.items, 0..) |path, i| {
        // The object holding the reference: the path up to its last object.
        const holder = holderOf(path);
        var lb: [600]u8 = undefined;
        const name = blk: {
            var it = ids.iterator();
            while (it.next()) |e| if (std.mem.eql(u8, e.value_ptr.path, holder)) break :blk e.value_ptr.name;
            break :blk "";
        };
        const text = std.fmt.bufPrint(&lb, "{s}  {s}", .{ path, name }) catch path;
        if (dvui.labelClick(@src(), "{s}", .{text}, .{}, .{ .id_extra = i, .font = dvui.Font.theme(.mono), .color_text = .{ .color = link } })) {
            if (indexed_model) |m| reveal(m, holder);
        }
    }
}

/// The path of the object a field's path is in: up to its last "[i]".
fn holderOf(path: []const u8) []const u8 {
    const close = std.mem.lastIndexOfScalar(u8, path, ']') orelse return path;
    return path[0 .. close + 1];
}

fn breadcrumbs(path: []const u8) void {
    var r = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer r.deinit();
    const link = dvui.themeGet().focus;
    if (dvui.labelClick(@src(), "Document", .{}, .{}, .{ .color_text = .{ .color = link }, .font = dvui.Font.theme(.mono) })) choose("");
    var i: usize = 0;
    var n: usize = 0;
    while (i < path.len) : (n += 1) {
        var j = i + 1;
        while (j < path.len and path[j] != '.' and path[j] != '[') j += 1;
        const step = path[i..j];
        const shown = if (step[0] == '.') step[1..] else step;
        dvui.labelNoFmt(@src(), if (step[0] == '[') "" else " › ", .{}, .{ .id_extra = n * 2 });
        if (dvui.labelClick(@src(), "{s}", .{shown}, .{}, .{ .id_extra = n * 2 + 1, .color_text = .{ .color = link }, .font = dvui.Font.theme(.mono), .padding = .{} })) {
            if (indexed_model) |m| reveal(m, path[0..j]);
        }
        i = j;
    }
}

pub fn deinit() void {
    if (index_arena) |*a| a.deinit();
    index_arena = null;
    opened.deinit(gpa);
    sizes.deinit(gpa);
    scalar_memo.deinit(gpa);
}
