//! The object inspector: a developer tool (Tools › Inspector, F12; shown
//! in developer mode only), the Browser's inspector mode, onto Graven's
//! objects as a web browser's element inspector is onto a page's (the
//! owner, 2026-12-05: it belongs in the Browser).
//!
//! In the Browser, the document as a tree of what holds what: the model's
//! lists and every object in them, each object's own lists and parts
//! under it, and the objects that point at their holder by ID shown under
//! it too (a canvas's panels, a sketch's drawings). Each row says its type
//! and the heap memory it holds (its lists' capacity and its strings, all
//! the way down). On the right, the chosen object: every field with its
//! value and type, IDs as links to what they name, and every other object
//! that names it ("Referenced by").
//!
//! Nothing here knows the model's types: the tree, the fields, the IDs and
//! the sizes are all read from the types themselves (Zig's reflection at
//! compile time), so a field added to the model shows here with no code.
//! Paths name objects as code does (`panels[2].regions[0].style`); the
//! tree follows the editor's context while "Follow" is on.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const icons = @import("icons.zig");
const labels = @import("labels.zig");

const model = layout.model;
const Model = layout.Model;
const ObjectId = model.ObjectId;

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
    /// The accent, for the chosen row.
    accent: dvui.Color,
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

// The indexes, made again when the document changes ----------------------------

var index_arena: ?std.heap.ArenaAllocator = null;
var indexed_model: ?*const Model = null;
var indexed_rev: u64 = std.math.maxInt(u64);
/// Every object with an ID: where it is, and its name.
const Found = struct { path: []const u8, name: []const u8 };
var ids: std.AutoHashMapUnmanaged(u32, Found) = .empty;
/// Every field holding an ID (other than an object's own), by the ID.
var refs: std.AutoHashMapUnmanaged(u32, std.ArrayList([]const u8)) = .empty;
/// Heap bytes per display key, for this revision.
var sizes: std.AutoHashMapUnmanaged(u64, usize) = .empty;

fn reindex(m: *const Model) void {
    if (indexed_model == m and indexed_rev == m.revision) return;
    indexed_model = m;
    indexed_rev = m.revision;
    if (index_arena) |*a| a.deinit();
    index_arena = .init(gpa);
    ids = .empty;
    refs = .empty;
    sizes.clearRetainingCapacity();
    var p: Path = .{};
    walkIndex(Model, m, &p, "");
}

/// The path of the object with ID `id`, if there is one.
pub fn pathOfId(id: ObjectId) ?[]const u8 {
    if (id == .none) return null;
    return if (ids.get(@intFromEnum(id))) |f| f.path else null;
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

// What a type is, read from the type -------------------------------------------

/// A list's item type (`std.ArrayList(T)`, unmanaged): items and capacity.
fn listItem(comptime T: type) ?type {
    if (@typeInfo(T) != .@"struct") return null;
    if (!@hasField(T, "items") or !@hasField(T, "capacity")) return null;
    const info = @typeInfo(@FieldType(T, "items"));
    if (info != .pointer or info.pointer.size != .slice) return null;
    return info.pointer.child;
}

fn isString(comptime T: type) bool {
    const info = @typeInfo(T);
    return info == .pointer and info.pointer.size == .slice and info.pointer.child == u8;
}

/// A slice's item type (not a string's).
fn sliceItem(comptime T: type) ?type {
    const info = @typeInfo(T);
    if (info != .pointer or info.pointer.size != .slice or info.pointer.child == u8) return null;
    return info.pointer.child;
}

/// Types not looked into: an allocator is the editor's, not the document's.
fn skipped(comptime T: type) bool {
    return T == std.mem.Allocator or T == std.heap.ArenaAllocator;
}

/// A value shown on one line: a number, a name, a string, an ID, a pointer,
/// or a small struct of those (a point, a box, margins).
fn isScalar(comptime T: type) bool {
    @setEvalBranchQuota(1_000_000);
    if (T == ObjectId or isString(T)) return true;
    if (listItem(T) != null or sliceItem(T) != null) return false;
    return switch (@typeInfo(T)) {
        .bool, .int, .float, .comptime_int, .comptime_float, .@"enum", .void, .null, .pointer, .@"fn", .enum_literal, .error_set, .vector => true,
        .optional => |o| isScalar(o.child),
        .array => |a| a.len <= 4 and isScalar(a.child) or a.child == u8,
        .@"struct" => |s| blk: {
            if (s.field_names.len > 6) break :blk false;
            for (s.field_types) |ft| if (!isScalar(ft)) break :blk false;
            break :blk true;
        },
        .@"union" => |u| blk: {
            if (u.tag_type == null) break :blk true;
            for (u.field_types) |ft| if (!isScalar(ft)) break :blk false;
            break :blk true;
        },
        else => true,
    };
}

/// A row in the tree: something that holds other things.
fn isNode(comptime T: type) bool {
    return !skipped(T) and !isScalar(T);
}

/// The type's own name, without where it was declared.
fn shortName(comptime T: type) []const u8 {
    return comptime shortNameOf(T);
}

fn shortNameOf(comptime T: type) []const u8 {
    @setEvalBranchQuota(100_000);
    const full = @typeName(T);
    // A list: "list of Item".
    if (listItem(T)) |I| return "[]" ++ shortName(I);
    if (sliceItem(T)) |I| return "[]" ++ shortName(I);
    if (isString(T)) return "string";
    if (@typeInfo(T) == .optional) return "?" ++ shortName(@typeInfo(T).optional.child);
    // The last part of a dotted name, outside any parentheses.
    var depth: usize = 0;
    var start: usize = 0;
    for (full, 0..) |c, i| switch (c) {
        '(' => depth += 1,
        ')' => depth -|= 1,
        '.' => if (depth == 0) {
            start = i + 1;
        },
        else => {},
    };
    return full[start..];
}

/// An object's name, if it has one.
fn nameOf(comptime T: type, ptr: *const T) ?[]const u8 {
    if (@typeInfo(T) != .@"struct") return null;
    inline for (.{ "name", "designator" }) |n| {
        if (@hasField(T, n) and comptime isString(@FieldType(T, n))) {
            const s = @field(ptr.*, n);
            if (s.len > 0) return s;
        }
    }
    return null;
}

fn idOf(comptime T: type, ptr: *const T) ObjectId {
    if (@typeInfo(T) != .@"struct") return .none;
    if (@hasField(T, "id") and @FieldType(T, "id") == ObjectId) return ptr.id;
    return .none;
}

// Walking ----------------------------------------------------------------------

/// Notes every object's ID and every reference to one, below `ptr`.
fn walkIndex(comptime T: type, ptr: *const T, p: *Path, field: []const u8) void {
    @setEvalBranchQuota(1_000_000);
    const a = index_arena.?.allocator();
    if (comptime skipped(T)) return;
    if (T == ObjectId) {
        const v = @intFromEnum(ptr.*);
        if (v == 0 or std.mem.eql(u8, field, "id")) return;
        const e = refs.getOrPut(a, v) catch return;
        if (!e.found_existing) e.value_ptr.* = .empty;
        e.value_ptr.append(a, a.dupe(u8, bare(p.get())) catch return) catch {};
        return;
    }
    if (comptime listItem(T)) |I| {
        for (ptr.items, 0..) |*it, i| {
            const was = p.push("[{d}]", .{i});
            defer p.pop(was);
            walkIndex(I, it, p, "");
        }
        return;
    }
    if (comptime sliceItem(T)) |I| {
        if (comptime !mayHold(I)) return;
        for (ptr.*, 0..) |*it, i| {
            const was = p.push("[{d}]", .{i});
            defer p.pop(was);
            walkIndex(I, it, p, "");
        }
        return;
    }
    switch (@typeInfo(T)) {
        .@"struct" => |s| {
            const id = idOf(T, ptr);
            if (id != .none) ids.put(a, @intFromEnum(id), .{
                .path = a.dupe(u8, bare(p.get())) catch return,
                .name = nameOf(T, ptr) orelse "",
            }) catch {};
            inline for (s.field_names, s.field_types, s.field_attrs) |f_name, f_type, f_attr| {
                if (f_attr.@"comptime") continue;
                if (comptime !mayHold(f_type)) continue;
                const was = p.push("." ++ f_name, .{});
                defer p.pop(was);
                walkIndex(f_type, &@field(ptr.*, f_name), p, f_name);
            }
        },
        .optional => |o| if (ptr.*) |*v| walkIndex(o.child, v, p, field),
        .@"union" => |u| if (u.tag_type != null) switch (ptr.*) {
            inline else => |*v, tag| {
                const was = p.push("." ++ @tagName(tag), .{});
                defer p.pop(was);
                walkIndex(@TypeOf(v.*), v, p, @tagName(tag));
            },
        },
        .array => |ar| if (comptime mayHold(ar.child)) for (ptr, 0..) |*it, i| {
            const was = p.push("[{d}]", .{i});
            defer p.pop(was);
            walkIndex(ar.child, it, p, "");
        },
        else => {},
    }
}

/// Whether a value of type T might hold an object ID (or be worth walking):
/// numbers and strings never do. Shallow, so recursive types end.
fn mayHold(comptime T: type) bool {
    if (T == ObjectId) return true;
    if (isString(T) or skipped(T)) return false;
    return switch (@typeInfo(T)) {
        .bool, .int, .float, .@"enum", .void, .pointer, .@"fn" => listItem(T) != null or sliceItem(T) != null,
        else => true,
    };
}

/// The heap memory below `ptr`: its lists' capacity and its slices, and
/// what their items hold, all the way down. Single pointers are not
/// followed (not owned, or shared).
fn heapBytes(comptime T: type, ptr: *const T) usize {
    @setEvalBranchQuota(1_000_000);
    if (comptime skipped(T)) return 0;
    if (comptime listItem(T)) |I| {
        var n: usize = ptr.capacity * @sizeOf(I);
        if (comptime mayHoldHeap(I)) for (ptr.items) |*it| {
            n += heapBytes(I, it);
        };
        return n;
    }
    if (comptime isString(T)) return ptr.len;
    if (comptime sliceItem(T)) |I| {
        var n: usize = ptr.len * @sizeOf(I);
        if (comptime mayHoldHeap(I)) for (ptr.*) |*it| {
            n += heapBytes(I, it);
        };
        return n;
    }
    return switch (@typeInfo(T)) {
        .@"struct" => |s| blk: {
            var n: usize = 0;
            inline for (s.field_names, s.field_types, s.field_attrs) |f_name, f_type, f_attr| {
                if (f_attr.@"comptime") continue;
                if (comptime mayHoldHeap(f_type)) n += heapBytes(f_type, &@field(ptr.*, f_name));
            }
            break :blk n;
        },
        .optional => |o| if (ptr.*) |*v| heapBytes(o.child, v) else 0,
        .@"union" => |u| if (u.tag_type == null) 0 else switch (ptr.*) {
            inline else => |*v| heapBytes(@TypeOf(v.*), v),
        },
        .array => |ar| blk: {
            var n: usize = 0;
            if (comptime mayHoldHeap(ar.child)) for (ptr) |*it| {
                n += heapBytes(ar.child, it);
            };
            break :blk n;
        },
        else => 0,
    };
}

fn mayHoldHeap(comptime T: type) bool {
    if (skipped(T)) return false;
    if (isString(T) or listItem(T) != null or sliceItem(T) != null) return true;
    return switch (@typeInfo(T)) {
        .bool, .int, .float, .@"enum", .void, .pointer, .@"fn" => false,
        else => true,
    };
}

fn sizeCached(comptime T: type, ptr: *const T, key: u64) usize {
    if (sizes.get(key)) |n| return n;
    const n = heapBytes(T, ptr);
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
/// the holder's ID, under the holder (of type `holder`, in `holder_list`).
const Rel = struct {
    holder: type,
    holder_list: []const u8,
    list: []const u8,
    field: []const u8,
    label: []const u8,
};

const rels = .{
    Rel{ .holder = model.Space, .holder_list = "spaces", .list = "panels", .field = "space", .label = "panels in it" },
    Rel{ .holder = model.SketchItem, .holder_list = "sketches", .list = "figures", .field = "sketch", .label = "its drawings" },
};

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
        dvui.label(@src(), "{d} objects, {s}", .{ ids.count(), fmtBytes(&total, sizeCached(Model, m, 0)) }, .{ .gravity_y = 0.5, .color_text = .{ .color = ink.opacity(0.6) } });
        _ = dvui.checkbox(@src(), &follow, labels.get("inspector.follow"), .{ .gravity_x = 1, .gravity_y = 0.5, .tag = "inspector.follow" });
    }
    var scroll = dvui.scrollArea(@src(), .{ .vertical_bar = .hide, .horizontal_bar = .hide }, .{ .expand = .both, .background = false });
    defer scroll.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal });
    defer body.deinit();
    var p: Path = .{};
    if (row(host, "Document", "Model", sizeCached(Model, m, 0), true, 0, 0, "")) children(host, Model, m, &p, 0, 1);
}

/// The chosen object, in the Properties pane: its fields, what names it.
pub fn details(host: Host, allocator: std.mem.Allocator) void {
    prepare(host, allocator);
    var scroll = dvui.scrollArea(@src(), .{ .vertical_bar = .hide, .horizontal_bar = .hide }, .{ .expand = .both, .background = false });
    defer scroll.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .padding = .all(8) });
    defer body.deinit();
    var p: Path = .{};
    showAt(host, Model, host.model, chosen(), &p);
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
    inline for (rels) |r| {
        const lead = r.list ++ "[";
        if (std.mem.startsWith(u8, path, lead)) if (parseIndex(path[r.list.len..])) |ix| {
            const list = @field(m.*, r.list).items;
            if (ix.i < list.len) {
                const hid = @field(list[ix.i], r.field);
                for (@field(m.*, r.holder_list).items, 0..) |h, hi| if (h.id == hid) {
                    var buf: [64]u8 = undefined;
                    key = keyOf(key, "." ++ r.holder_list);
                    opened.put(gpa, key, {}) catch {};
                    key = keyOf(key, std.fmt.bufPrint(&buf, "[{d}]", .{hi}) catch "");
                    opened.put(gpa, key, {}) catch {};
                    key = keyOf(key, "@" ++ r.list);
                    opened.put(gpa, key, {}) catch {};
                    const own = path[0 .. r.list.len + ix.len];
                    key = keyOf(key, own);
                    opened.put(gpa, key, {}) catch {};
                    rest = path[own.len..];
                    break;
                };
            }
        };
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
    var r = dvui.box(@src(), .{ .dir = .horizontal }, .{
        .expand = .horizontal,
        .id_extra = @truncate(key),
        .margin = .{ .x = @floatFromInt(depth * 14) },
        .background = selected,
        .color_fill = if (selected) .{ .color = host.accent.opacity(0.18) } else null,
    });
    defer r.deinit();
    if (selected and scroll_due) {
        scroll_due = false;
        dvui.scrollTo(.{ .screen_rect = r.data().borderRectScale().r });
    }
    if (has_children) {
        if (dvui.buttonIcon(@src(), if (is_open) "close" else "open", if (is_open) dvui.entypo.chevron_small_down else dvui.entypo.chevron_small_right, .{}, .{}, .{
            .min_size_content = .{ .w = 12, .h = 12 },
            .padding = .all(1),
            .margin = .all(1),
            .gravity_y = 0.5,
            .background = false,
            .border = .all(0),
        })) {
            if (is_open) _ = opened.remove(key) else opened.put(gpa, key, {}) catch {};
        }
    } else _ = dvui.spacer(@src(), .{ .min_size_content = .{ .w = 16 } });
    const ink = dvui.themeGet().color(.control, .text);
    if (dvui.labelClick(@src(), "{s}", .{text}, .{}, .{ .padding = .{ .x = 4, .w = 6, .y = 1, .h = 1 }, .gravity_y = 0.5 })) {
        choose(bare(path));
        if (has_children and !is_open) opened.put(gpa, key, {}) catch {};
    }
    dvui.labelNoFmt(@src(), type_name, .{}, .{ .gravity_y = 0.5, .font = dvui.Font.theme(.mono), .color_text = .{ .color = ink.opacity(0.5) } });
    var buf: [32]u8 = undefined;
    dvui.labelNoFmt(@src(), fmtBytes(&buf, bytes), .{}, .{ .gravity_x = 1, .gravity_y = 0.5, .font = dvui.Font.theme(.mono), .color_text = .{ .color = ink.opacity(0.45) } });
    return is_open;
}

/// Whether a value has anything below it to list in the tree.
fn hasChildren(comptime T: type, ptr: *const T) bool {
    if (comptime listItem(T) != null) return ptr.items.len > 0;
    if (comptime sliceItem(T) != null) return ptr.len > 0;
    return switch (@typeInfo(T)) {
        .optional => |o| if (ptr.*) |*v| hasChildren(o.child, v) else false,
        .@"union" => |u| if (u.tag_type == null) false else switch (ptr.*) {
            inline else => |*v| comptime isNode(@TypeOf(v.*)),
        },
        .@"struct" => |s| blk: {
            inline for (s.field_names, s.field_types, s.field_attrs) |f_name, f_type, f_attr| {
                if (!f_attr.@"comptime" and comptime isNode(f_type)) {
                    if (present(f_type, &@field(ptr.*, f_name))) break :blk true;
                }
            }
            inline for (rels) |r| if (T == r.holder) {
                const m = indexed_model orelse break :blk false;
                for (@field(m.*, r.list).items) |it| if (@field(it, r.field) == ptr.id) break :blk true;
            };
            break :blk false;
        },
        else => false,
    };
}

/// Whether a field is worth a row of its own in the tree: an empty list or
/// a missing part is shown only on the right.
fn present(comptime T: type, ptr: *const T) bool {
    if (comptime listItem(T) != null) return ptr.items.len > 0;
    if (comptime sliceItem(T) != null) return ptr.len > 0;
    return switch (@typeInfo(T)) {
        .optional => |o| if (ptr.*) |*v| present(o.child, v) else false,
        else => true,
    };
}

/// Most items listed under one row; the rest are counted.
const max_items = 400;

/// The rows below `ptr`.
fn children(host: Host, comptime T: type, ptr: *const T, p: *Path, key: u64, depth: usize) void {
    @setEvalBranchQuota(1_000_000);
    if (comptime listItem(T)) |I| return items(host, I, ptr.items, p, key, depth);
    if (comptime sliceItem(T)) |I| return items(host, I, ptr.*, p, key, depth);
    switch (@typeInfo(T)) {
        .optional => |o| if (ptr.*) |*v| children(host, o.child, v, p, key, depth),
        .@"union" => |u| if (u.tag_type != null) switch (ptr.*) {
            inline else => |*v, tag| {
                const V = @TypeOf(v.*);
                if (comptime isNode(V)) child(host, V, v, p, "." ++ @tagName(tag), @tagName(tag), key, depth);
            },
        },
        .@"struct" => |s| {
            inline for (s.field_names, s.field_types, s.field_attrs) |f_name, f_type, f_attr| {
                if (f_attr.@"comptime") continue;
                if (comptime !isNode(f_type)) continue;
                const v = &@field(ptr.*, f_name);
                if (present(f_type, v)) child(host, f_type, v, p, "." ++ f_name, f_name, key, depth);
            }
            // What names this object as its holder.
            inline for (rels) |r| if (T == r.holder) related(host, r, ptr, key, depth);
        },
        else => {},
    }
}

fn items(host: Host, comptime I: type, list: []const I, p: *Path, key: u64, depth: usize) void {
    for (list[0..@min(list.len, max_items)], 0..) |*it, i| {
        var sb: [32]u8 = undefined;
        const step = std.fmt.bufPrint(&sb, "[{d}]", .{i}) catch "";
        var lb: [200]u8 = undefined;
        const id = idOf(I, it);
        const name = nameOf(I, it);
        const text = if (name) |n|
            (if (id != .none) std.fmt.bufPrint(&lb, "{s}  {s}  #{d}", .{ step, n, @intFromEnum(id) }) else std.fmt.bufPrint(&lb, "{s}  {s}", .{ step, n })) catch step
        else if (id != .none) std.fmt.bufPrint(&lb, "{s}  #{d}", .{ step, @intFromEnum(id) }) catch step else step;
        if (comptime isNode(I)) {
            child(host, I, it, p, step, text, key, depth);
        } else {
            // A list of values: each a row of its own, its value as its text.
            const was = p.push("{s}", .{step});
            defer p.pop(was);
            var vb: [160]u8 = undefined;
            var w: std.Io.Writer = .fixed(&vb);
            w.print("{s}  ", .{step}) catch {};
            value(I, it, &w);
            _ = row(host, w.buffered(), shortName(I), heapBytes(I, it), false, keyOf(key, step), depth, p.get());
        }
    }
    if (list.len > max_items) dvui.label(@src(), "… {d} more", .{list.len - max_items}, .{ .margin = .{ .x = @floatFromInt(depth * 14 + 20) } });
}

fn child(host: Host, comptime T: type, ptr: *const T, p: *Path, step: []const u8, text: []const u8, key: u64, depth: usize) void {
    const was = p.push("{s}", .{step});
    defer p.pop(was);
    const k = keyOf(key, step);
    var label_buf: [220]u8 = undefined;
    const shown = if (comptime listItem(T) != null)
        std.fmt.bufPrint(&label_buf, "{s} ({d})", .{ text, ptr.items.len }) catch text
    else if (comptime sliceItem(T) != null)
        std.fmt.bufPrint(&label_buf, "{s} ({d})", .{ text, ptr.len }) catch text
    else
        text;
    if (row(host, shown, shortName(T), sizeCached(T, ptr, k), hasChildren(T, ptr), k, depth, p.get())) children(host, T, ptr, p, k, depth + 1);
}

/// The objects naming `holder` as theirs, under it.
fn related(host: Host, comptime r: Rel, holder: *const r.holder, key: u64, depth: usize) void {
    const m = indexed_model orelse return;
    const list = @field(m.*, r.list).items;
    var n: usize = 0;
    for (list) |it| {
        if (@field(it, r.field) == holder.id) n += 1;
    }
    if (n == 0) return;
    const gk = keyOf(key, "@" ++ r.list);
    var lb: [64]u8 = undefined;
    const I = @TypeOf(list[0]);
    if (!row(host, std.fmt.bufPrint(&lb, "{s} ({d})", .{ r.label, n }) catch r.label, "by reference", 0, true, gk, depth, "@")) return;
    for (list, 0..) |*it, i| {
        if (@field(it.*, r.field) != holder.id) continue;
        var p: Path = .{};
        _ = p.push("{s}[{d}]", .{ r.list, i });
        var tb: [200]u8 = undefined;
        const text = std.fmt.bufPrint(&tb, "{s}  {s}  #{d}", .{ p.get(), nameOf(I, it) orelse "", @intFromEnum(it.id) }) catch p.get();
        const k = keyOf(gk, p.get());
        if (row(host, text, shortName(I), sizeCached(I, it, k), true, k, depth + 1, p.get())) children(host, I, it, &p, k, depth + 2);
    }
}

// Values -----------------------------------------------------------------------

/// A value on one line.
fn value(comptime T: type, ptr: *const T, w: *std.Io.Writer) void {
    @setEvalBranchQuota(1_000_000);
    if (T == ObjectId) {
        const v = @intFromEnum(ptr.*);
        if (v == 0) return w.writeAll("none") catch {};
        w.print("#{d}", .{v}) catch {};
        if (ids.get(v)) |fd| w.print(" {s}", .{if (fd.name.len > 0) fd.name else fd.path}) catch {} else w.writeAll(" (missing)") catch {};
        return;
    }
    if (comptime isString(T)) {
        const s = ptr.*;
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
    if (comptime listItem(T) != null) return w.print("{d} items (capacity {d})", .{ ptr.items.len, ptr.capacity }) catch {};
    if (comptime sliceItem(T) != null) return w.print("{d} items", .{ptr.len}) catch {};
    switch (@typeInfo(T)) {
        .bool => w.writeAll(if (ptr.*) "true" else "false") catch {},
        .int, .comptime_int => w.print("{d}", .{ptr.*}) catch {},
        .float => {
            const f: f64 = @floatCast(ptr.*);
            if (f == @trunc(f) and @abs(f) < 1e15) w.print("{d}", .{f}) catch {} else w.print("{d:.6}", .{f}) catch {};
        },
        .@"enum" => |e| {
            if (e.mode == .exhaustive) {
                w.writeAll(@tagName(ptr.*)) catch {};
            } else if (std.enums.tagName(T, ptr.*)) |n| {
                w.writeAll(n) catch {};
            } else w.print("{d}", .{@intFromEnum(ptr.*)}) catch {};
        },
        .void => w.writeAll("—") catch {},
        .optional => |o| if (ptr.*) |*v| value(o.child, v, w) else w.writeAll("null") catch {},
        .pointer => |pt| w.writeAll(if (pt.size == .one and @typeInfo(pt.child) == .@"fn") "fn" else "pointer") catch {},
        .array => |a| {
            if (a.child == u8) {
                const s: []const u8 = &ptr.*;
                const end = std.mem.indexOfScalar(u8, s, 0) orelse s.len;
                w.print("\"{s}\"", .{s[0..@min(end, 80)]}) catch {};
            } else if (comptime isScalar(T)) {
                w.writeByte('[') catch {};
                for (ptr, 0..) |*it, i| {
                    if (i > 0) w.writeAll(", ") catch {};
                    value(a.child, it, w);
                }
                w.writeByte(']') catch {};
            } else w.print("{d} items", .{a.len}) catch {};
        },
        .@"struct" => |s| {
            if (comptime !isScalar(T)) return w.print("{{{d} fields}}", .{s.field_names.len}) catch {};
            inline for (s.field_names, s.field_types, s.field_attrs, 0..) |f_name, f_type, f_attr, i| {
                if (f_attr.@"comptime") continue;
                if (i > 0) w.writeAll(", ") catch {};
                w.print("{s} ", .{f_name}) catch {};
                value(f_type, &@field(ptr.*, f_name), w);
            }
            if (s.field_names.len == 0) w.writeAll("{}") catch {};
        },
        .@"union" => |u| {
            if (u.tag_type == null) return w.writeAll("(untagged)") catch {};
            switch (ptr.*) {
                inline else => |*v, tag| {
                    w.print(".{s}", .{@tagName(tag)}) catch {};
                    const V = @TypeOf(v.*);
                    if (V != void) {
                        w.writeByte(' ') catch {};
                        if (comptime isScalar(V)) value(V, v, w) else w.writeAll("{…}") catch {};
                    }
                },
            }
        },
        else => w.writeAll("…") catch {},
    }
}

// The chosen object ----------------------------------------------------------------

/// Walks `rest` of the chosen path down from `ptr` and shows what it ends at.
fn showAt(host: Host, comptime T: type, ptr: *const T, rest: []const u8, p: *Path) void {
    @setEvalBranchQuota(1_000_000);
    if (rest.len == 0) return props(host, T, ptr, p);
    // A step: "[i]" or ".name" (the first, at the root, has no dot).
    if (rest[0] == '[') {
        const ix = parseIndex(rest) orelse return missing(rest);
        if (comptime listItem(T)) |I| {
            if (ix.i >= ptr.items.len) return missing(rest);
            const was = p.push("{s}", .{rest[0..ix.len]});
            defer p.pop(was);
            return showAt(host, I, &ptr.items[ix.i], rest[ix.len..], p);
        }
        if (comptime sliceItem(T)) |I| {
            if (ix.i >= ptr.len) return missing(rest);
            const was = p.push("{s}", .{rest[0..ix.len]});
            defer p.pop(was);
            return showAt(host, I, &ptr.*[ix.i], rest[ix.len..], p);
        }
        if (@typeInfo(T) == .array) {
            if (ix.i >= ptr.len) return missing(rest);
            const was = p.push("{s}", .{rest[0..ix.len]});
            defer p.pop(was);
            return showAt(host, @typeInfo(T).array.child, &ptr[ix.i], rest[ix.len..], p);
        }
        return missing(rest);
    }
    const from: usize = if (rest[0] == '.') 1 else 0;
    var end = from;
    while (end < rest.len and rest[end] != '.' and rest[end] != '[') end += 1;
    const name = rest[from..end];
    switch (@typeInfo(T)) {
        .optional => |o| return if (ptr.*) |*v| showAt(host, o.child, v, rest, p) else missing(rest),
        .@"struct" => |s| {
            if (comptime skipped(T)) return missing(rest);
            inline for (s.field_names, s.field_types, s.field_attrs) |f_name, f_type, f_attr| {
                if (!f_attr.@"comptime" and std.mem.eql(u8, f_name, name)) {
                    const was = p.push("{s}{s}", .{ if (p.len > 0) "." else "", f_name });
                    defer p.pop(was);
                    return showAt(host, f_type, &@field(ptr.*, f_name), rest[end..], p);
                }
            }
        },
        .@"union" => |u| if (u.tag_type != null) switch (ptr.*) {
            inline else => |*v, tag| if (std.mem.eql(u8, @tagName(tag), name)) {
                const was = p.push(".{s}", .{@tagName(tag)});
                defer p.pop(was);
                return showAt(host, @TypeOf(v.*), v, rest[end..], p);
            },
        },
        else => {},
    }
    missing(rest);
}

fn missing(rest: []const u8) void {
    dvui.label(@src(), "Not in the document now: {s}", .{rest}, .{});
}

/// The chosen object: where it is, what it is, its fields, what names it.
fn props(host: Host, comptime T: type, ptr: *const T, p: *Path) void {
    @setEvalBranchQuota(1_000_000);
    const ink = dvui.themeGet().color(.window, .text);
    breadcrumbs(p.get());
    {
        // Its name, else the step it is reached by (its field or index).
        const path = p.get();
        var k = path.len;
        while (k > 0 and path[k - 1] != '.' and path[k - 1] != '[') k -= 1;
        const last = if (k > 0 and path[k - 1] == '[') path[k - 1 ..] else path[k..];
        const title = nameOf(T, ptr) orelse (if (p.len == 0) "Document" else last);
        dvui.labelNoFmt(@src(), title, .{}, .{ .font = dvui.Font.theme(.heading), .margin = .{ .y = 4 } });
        var b: [32]u8 = undefined;
        var b2: [32]u8 = undefined;
        dvui.labelNoFmt(@src(), shortName(T), .{}, .{ .font = dvui.Font.theme(.mono), .color_text = .{ .color = ink.opacity(0.55) } });
        dvui.label(@src(), "{s} inline, {s} on the heap", .{ fmtBytes(&b, @sizeOf(T)), fmtBytes(&b2, heapBytes(T, ptr)) }, .{ .font = dvui.Font.theme(.mono), .color_text = .{ .color = ink.opacity(0.55) }, .margin = .{ .h = 6 } });
    }
    if (comptime listItem(T)) |I| return listProps(host, I, ptr.items, p);
    if (comptime sliceItem(T)) |I| return listProps(host, I, ptr.*, p);
    switch (@typeInfo(T)) {
        .@"struct" => |s| {
            heading("Fields");
            inline for (s.field_names, s.field_types, s.field_attrs, 0..) |f_name, f_type, f_attr, i| {
                if (!f_attr.@"comptime") fieldRow(host, f_type, &@field(ptr.*, f_name), f_name, p, i);
            }
            const id = idOf(T, ptr);
            if (id != .none) referencedBy(id);
        },
        .@"union" => |u| {
            if (u.tag_type == null) return dvui.labelNoFmt(@src(), "(untagged union)", .{}, .{});
            heading("Variant");
            switch (ptr.*) {
                inline else => |*v, tag| fieldRow(host, @TypeOf(v.*), v, @tagName(tag), p, 0),
            }
        },
        .optional => |o| if (ptr.*) |*v| props(host, o.child, v, p) else dvui.labelNoFmt(@src(), "null", .{}, .{}),
        else => {
            heading("Value");
            fieldRow(host, T, ptr, "value", p, 0);
        },
    }
}

fn heading(text: []const u8) void {
    dvui.labelNoFmt(@src(), text, .{}, .{ .id_extra = std.hash.Wyhash.hash(0, text), .font = dvui.Font.theme(.heading), .margin = .{ .y = 8, .h = 2 } });
}

fn listProps(host: Host, comptime I: type, list: []const I, p: *Path) void {
    var hb: [48]u8 = undefined;
    heading(std.fmt.bufPrint(&hb, "Items ({d})", .{list.len}) catch "Items");
    for (list[0..@min(list.len, max_items)], 0..) |*it, i| {
        var nb: [32]u8 = undefined;
        fieldRow(host, I, it, std.fmt.bufPrint(&nb, "[{d}]", .{i}) catch "", p, i);
    }
    if (list.len > max_items) dvui.label(@src(), "… {d} more", .{list.len - max_items}, .{});
}

/// One field: its name, its value (a link when it leads somewhere), its type.
fn fieldRow(host: Host, comptime F: type, ptr: *const F, name: []const u8, p: *Path, i: usize) void {
    _ = host;
    const ink = dvui.themeGet().color(.window, .text);
    var r = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = i });
    defer r.deinit();
    dvui.labelNoFmt(@src(), name, .{}, .{ .min_size_content = .{ .w = 120 }, .font = dvui.Font.theme(.mono), .color_text = .{ .color = ink.opacity(0.7) }, .gravity_y = 0.5 });
    var vb: [400]u8 = undefined;
    var w: std.Io.Writer = .fixed(&vb);
    const leads = (comptime isNode(F)) and present(F, ptr);
    if (leads) {
        if (nameOf(F, ptr)) |n| w.print("{s}  ", .{n}) catch {};
        const id = idOf(F, ptr);
        if (id != .none) w.print("#{d}  ", .{@intFromEnum(id)}) catch {};
    }
    value(F, ptr, &w);
    // Where a click goes: inside it, or the object an ID names.
    var target_buf: [512]u8 = undefined;
    const target: ?[]const u8 = if (leads)
        (if (name.len > 0 and name[0] == '[')
            std.fmt.bufPrint(&target_buf, "{s}{s}", .{ p.get(), name }) catch null
        else
            std.fmt.bufPrint(&target_buf, "{s}{s}{s}", .{ p.get(), if (p.len > 0) "." else "", name }) catch null)
    else
        idTarget(F, ptr);
    const link = dvui.themeGet().focus;
    if (target) |t| {
        if (dvui.labelClick(@src(), "{s}", .{w.buffered()}, .{}, .{ .font = dvui.Font.theme(.mono), .color_text = .{ .color = link }, .gravity_y = 0.5, .expand = .horizontal })) {
            const path = indexed_model orelse return;
            reveal(path, t);
        }
    } else dvui.labelNoFmt(@src(), w.buffered(), .{}, .{ .font = dvui.Font.theme(.mono), .gravity_y = 0.5, .expand = .horizontal });
}

/// Where an ID (or an optional one) leads.
fn idTarget(comptime F: type, ptr: *const F) ?[]const u8 {
    if (F == ObjectId) return pathOfId(ptr.*);
    if (F == ?ObjectId) return if (ptr.*) |v| pathOfId(v) else null;
    return null;
}

fn referencedBy(id: ObjectId) void {
    const list = refs.get(@intFromEnum(id)) orelse return;
    var hb: [48]u8 = undefined;
    heading(std.fmt.bufPrint(&hb, "Referenced by ({d})", .{list.items.len}) catch "Referenced by");
    const link = dvui.themeGet().focus;
    for (list.items, 0..) |path, i| {
        // The object holding the reference: the path up to its last object.
        const holder = holderOf(path);
        var lb: [600]u8 = undefined;
        const name = blk: {
            const m = indexed_model orelse break :blk "";
            _ = m;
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
}
