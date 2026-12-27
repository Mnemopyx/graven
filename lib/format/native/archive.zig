//! The native archive (Mnemopyx, 2026-12-13, blueprint "Saving"): a `.gnf`
//! file is a ZIP holding the model one entry per top-level object, and a
//! manifest naming each entry's kind, object ID and SHA-256.
//!
//!     manifest.toml          format, versions, the file's metadata
//!                            (read-only, title, description), then
//!                            [entry.N]: name, kind, id, sha256, in order
//!     model/types            every object's gom4z type descriptors, once
//!     model/document         the model's own fields, its `Document`
//!                            object (`root.encodeParts`)
//!     model/<list>/<nnnn>    each item of each of its lists: spaces,
//!                            panels, sketches, sheets, flows, styles …,
//!                            each its object as a gom4z binary tree
//!     views                  the app's views when saved (its encoding)
//!
//! The archive holds the model as saved, never its history: what was done
//! since opening is kept on this computer, in the recovery log, recorded
//! against the archive's SHA-256. Written only on Save; how it reaches its
//! place is the app's (staged in the work folder, then transferred).

const std = @import("std");
const zip = @import("graven_format_zip");
const toml = @import("graven_format_toml");
const native = @import("root.zig");
const model = @import("graven_layout").model;
const space_list = @import("graven_layout").space_list;
const Allocator = std.mem.Allocator;
const Sha256 = std.crypto.hash.sha2.Sha256;

pub const manifest_name = "manifest.toml";
pub const format_name = "Graven archive";
/// The archive's layout version (the manifest's `version`). 2 (2026-12-16):
/// model entries are action programs (`program.zig`); 3 (the same day): a
/// sheet's entry is its own program (`sheet.make`, its table's actions,
/// its cells).
pub const version: i64 = 3;
/// The oldest archive layout version a reader must have for this one's
/// files (see `read`).
pub const reads_from_version: i64 = 3;
pub const tool = "Graven 0.1.0";

/// What a file says about itself besides its document (`write`).
pub const Written = struct { read_only: bool = false };

/// What a file's manifest says: enough to list it by, the model unread.
/// The title and description are the document's (`Model.metadata`),
/// copied there on each write; nothing else sets them.
pub const Meta = struct {
    read_only: bool = false,
    title: []const u8 = "",
    description: []const u8 = "",
};

pub const Error = native.Error || zip.ReadError || error{ NotArchive, BadManifest };

/// Whether `bytes` are an archive (a ZIP: Graven's own if its manifest
/// says so).
pub fn isArchive(bytes: []const u8) bool {
    return zip.isZip(bytes);
}

fn hex(h: [32]u8) [64]u8 {
    return std.fmt.bytesToHex(h, .lower);
}

/// The SHA-256 of `bytes`.
pub fn hashOf(bytes: []const u8) [32]u8 {
    var h: [32]u8 = undefined;
    Sha256.hash(bytes, &h, .{});
    return h;
}

/// What a recovery log is recorded against: the SHA-256 of the
/// manifest's entries in order (each name and its SHA-256), so a log
/// applies only while every entry is as it was, whatever else in the
/// container (dates, order of bytes, metadata) changed. Null when
/// `bytes` is not Graven's archive.
pub fn entriesKey(gpa: Allocator, bytes: []const u8) ?[32]u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var doc = manifestOf(arena.allocator(), bytes) catch return null;
    var h = Sha256.init(.{});
    var key_buf: [64]u8 = undefined;
    var n: usize = 1;
    while (true) : (n += 1) {
        const name = str(&doc, std.fmt.bufPrint(&key_buf, "entry.{d}.name", .{n}) catch unreachable);
        if (name.len == 0) break;
        const sum = str(&doc, std.fmt.bufPrint(&key_buf, "entry.{d}.sha256", .{n}) catch unreachable);
        h.update(name);
        h.update("\x00");
        h.update(sum);
        h.update("\n");
    }
    if (n == 1) return null;
    return h.finalResult();
}

/// The archive of model `m`, whether it is read-only, and the app's views (may be
/// empty), allocated from `gpa`.
pub fn write(gpa: Allocator, m: *const model.Model, meta: Written, views: []const u8) Allocator.Error![]u8 {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    // Assets (Mnemopyx, 2026-12-15): images' and embedded STEP's bytes as
    // files of their own, `assets/<sha256>`, each once however often used;
    // the records keep the hash and leave the bytes out.
    var assets: std.StringArrayHashMapUnmanaged([]const u8) = .empty;
    // Before the copy below, which shares its arenas.
    try native.freshLogic(m);
    var mm = m.*;
    var aliases: std.ArrayList(native.Alias) = .empty;
    mm.image_files = try objectsWithoutBytes(model.ImageFile, a, m.image_files.items, &assets, &aliases);
    mm.references3d = try objectsWithoutBytes(model.Reference3d, a, m.references3d.items, &assets, &aliases);
    mm.machine_programs = try objectsWithoutBytes(model.MachineProgram, a, m.machine_programs.items, &assets, &aliases);
    // Copies, as objects of their own (the list points into the spaces'
    // objects, left as they are; each is written as its object).
    const spaces = try a.alloc(*model.Space, m.spaces.items.len);
    for (m.spaces.items, spaces) |src, *dst| {
        var c = src.*;
        c.images = try imagesWithoutBytes(a, src.images, &assets, &aliases);
        dst.* = space_list.dataOf(.canvas, try space_list.makeWith(.canvas, a, c));
        try aliases.append(a, .{ .original = space_list.objectOfData(model.Space, src), .copy = space_list.objectOfData(model.Space, dst.*) });
    }
    mm.spaces = .fromOwnedSlice(spaces);
    // References to the originals are written as to the copies.
    const parts = try native.encodePartsAliased(a, &mm, aliases.items);
    var man: toml.Doc = .init(a);
    try man.set("format", .{ .string = format_name });
    try man.set("version", .{ .integer = version });
    try man.set("model_version", .{ .integer = native.model_version });
    // The oldest Graven that can read this file (what it doesn't know it
    // keeps): raise only for a change older readers would get wrong.
    try man.set("reads_from.version", .{ .integer = reads_from_version });
    try man.set("reads_from.model_version", .{ .integer = native.reads_from_model_version });
    try man.set("tool", .{ .string = tool });
    try man.set("read_only", .{ .boolean = meta.read_only });
    try man.set("title", .{ .string = m.metadata.title });
    try man.set("description", .{ .string = m.metadata.description });
    var files: std.ArrayList(zip.File) = .empty;
    try files.append(a, .{ .name = manifest_name, .data = "", .deflate = false });
    for (parts, 1..) |p, n| {
        const name = try std.fmt.allocPrint(a, "model/{s}", .{p.name});
        try files.append(a, .{ .name = name, .data = p.bytes });
        try putEntry(a, &man, n, name, p.kind, p.id, p.bytes);
    }
    var n_entry = parts.len;
    for (assets.keys(), assets.values()) |h, bytes| {
        n_entry += 1;
        const name = try std.fmt.allocPrint(a, "assets/{s}", .{h});
        // PNG and JPEG are packed already; STEP (text) is not.
        const packed_ = std.mem.startsWith(u8, bytes, "\x89PNG") or std.mem.startsWith(u8, bytes, "\xff\xd8\xff");
        try files.append(a, .{ .name = name, .data = bytes, .deflate = !packed_ });
        try putEntry(a, &man, n_entry, name, "asset", null, bytes);
    }
    if (views.len > 0) {
        try files.append(a, .{ .name = "views", .data = views });
        try putEntry(a, &man, n_entry + 1, "views", "views", null, views);
    }
    var text: std.Io.Writer.Allocating = .init(a);
    man.write(&text.writer) catch return error.OutOfMemory;
    files.items[0].data = text.written();
    return zip.write(gpa, files.items);
}

/// `items` copied with their embedded bytes moved into `assets` (by
/// SHA-256, hex): each kept record names its asset by `sha256`. Linked
/// ones (a path, no bytes) stay as they are.
fn withoutBytes(comptime T: type, a: Allocator, items: []const T, assets: *std.StringArrayHashMapUnmanaged([]const u8)) Allocator.Error!std.ArrayList(T) {
    const out = try a.dupe(T, items);
    for (out) |*it| {
        if (it.data.len == 0) continue;
        const h = try a.dupe(u8, &hex(hashOf(it.data)));
        try assets.put(a, h, it.data);
        it.data = "";
        it.sha256 = h;
    }
    return .fromOwnedSlice(out);
}

/// The same for a list of objects: copies of them, as objects of their own.
fn objectsWithoutBytes(comptime T: type, a: Allocator, items: []const *T, assets: *std.StringArrayHashMapUnmanaged([]const u8), aliases: *std.ArrayList(native.Alias)) Allocator.Error!std.ArrayList(*T) {
    const vals = try a.alloc(T, items.len);
    for (items, vals) |src, *v| v.* = src.*;
    var plain = try withoutBytes(T, a, vals, assets);
    const out = try a.alloc(*T, items.len);
    for (plain.items, out, items) |v, *dst, src| {
        dst.* = try space_list.newObjectData(T, a, v);
        try aliases.append(a, .{ .original = space_list.objectOfData(T, src), .copy = space_list.objectOfData(T, dst.*) });
    }
    plain = .empty;
    return .fromOwnedSlice(out);
}

/// The same for a space's images.
fn imagesWithoutBytes(a: Allocator, images: space_list.Children(model.Image), assets: *std.StringArrayHashMapUnmanaged([]const u8), aliases: *std.ArrayList(native.Alias)) Allocator.Error!space_list.Children(model.Image) {
    const l = try objectsWithoutBytes(model.Image, a, images.items, assets, aliases);
    return .{ .items = l.items, .capacity = l.capacity };
}

/// Records naming an asset (`sha256`, no bytes) given its bytes from
/// `assets`, in `al`.
fn withBytes(comptime T: type, al: Allocator, items: anytype, assets: *const std.StringHashMapUnmanaged([]const u8)) Allocator.Error!void {
    for (items) |*slot| {
        const it = if (@TypeOf(slot.*) == *T) slot.* else slot;
        if (it.data.len > 0 or it.sha256.len == 0) continue;
        if (assets.get(it.sha256)) |b| it.data = try al.dupe(u8, b);
    }
}

fn putEntry(a: Allocator, man: *toml.Doc, n: usize, name: []const u8, kind: []const u8, id: ?u128, bytes: []const u8) Allocator.Error!void {
    var key_buf: [64]u8 = undefined;
    const k = struct {
        fn key(buf: []u8, i: usize, field: []const u8) []const u8 {
            return std.fmt.bufPrint(buf, "entry.{d}.{s}", .{ i, field }) catch unreachable;
        }
    }.key;
    try man.set(k(&key_buf, n, "name"), .{ .string = name });
    try man.set(k(&key_buf, n, "kind"), .{ .string = kind });
    if (id) |v| try man.set(k(&key_buf, n, "id"), .{ .string = try std.fmt.allocPrint(a, "{x:0>32}", .{v}) });
    const h = hex(hashOf(bytes));
    try man.set(k(&key_buf, n, "sha256"), .{ .string = try a.dupe(u8, &h) });
}

/// An archive read: its model, its metadata and views (in `arena`).
pub const Read = struct {
    model: model.Model,
    meta: Meta,
    views: []const u8,
};

fn manifestOf(a: Allocator, bytes: []const u8) Error!toml.Doc {
    const e = zip.entry(bytes, manifest_name) orelse return error.NotArchive;
    const text = try zip.read(a, e);
    var doc = toml.parse(a, text, null) catch return error.BadManifest;
    errdefer doc.deinit();
    const f = doc.get("format") orelse return error.NotArchive;
    if (f != .string or !std.mem.eql(u8, f.string, format_name)) return error.NotArchive;
    return doc;
}

fn str(doc: *const toml.Doc, key: []const u8) []const u8 {
    const v = doc.get(key) orelse return "";
    return if (v == .string) v.string else "";
}

fn metaOf(doc: *const toml.Doc) Meta {
    const ro = doc.get("read_only");
    return .{
        .read_only = ro != null and ro.? == .boolean and ro.?.boolean,
        .title = str(doc, "title"),
        .description = str(doc, "description"),
    };
}

/// The metadata of archive `bytes`, its strings from `a` (an arena: the
/// manifest is read into it); null when it is not Graven's.
pub fn readMeta(a: Allocator, bytes: []const u8) ?Meta {
    var doc = manifestOf(a, bytes) catch return null;
    return metaOf(&doc);
}

/// Reads archive `bytes`: every entry the manifest names must be there
/// and match its SHA-256. The model in its own arena; the metadata's
/// strings and the views from `a`.
pub fn read(gpa: Allocator, a: Allocator, bytes: []const u8) Error!Read {
    var scratch: std.heap.ArenaAllocator = .init(gpa);
    defer scratch.deinit();
    const s = scratch.allocator();
    var doc = try manifestOf(s, bytes);
    const v = doc.get("version") orelse return error.BadManifest;
    if (v != .integer) return error.BadManifest;
    if (v.integer < version) return error.TooOld;
    const mv = doc.get("model_version") orelse return error.BadManifest;
    if (mv != .integer) return error.BadManifest;
    if (mv.integer < native.oldest_model_version) return error.TooOld;
    // A newer Graven's file opens here unless it says this one can't
    // read it (`reads_from`, the oldest versions that can: raised only by
    // a change older readers would get wrong). What this one does not
    // know is kept and written back (docs/data-model.md, Compatibility).
    if (v.integer > version or mv.integer > native.model_version) {
        const rv = doc.get("reads_from.version") orelse return error.TooNew;
        const rm = doc.get("reads_from.model_version") orelse return error.TooNew;
        if (rv != .integer or rm != .integer) return error.BadManifest;
        if (rv.integer > version or rm.integer > native.model_version) return error.TooNew;
    }
    var parts: std.ArrayList(native.PartIn) = .empty;
    var assets: std.StringHashMapUnmanaged([]const u8) = .empty;
    var views: []const u8 = &.{};
    var n: usize = 1;
    var key_buf: [64]u8 = undefined;
    while (true) : (n += 1) {
        const name = str(&doc, std.fmt.bufPrint(&key_buf, "entry.{d}.name", .{n}) catch unreachable);
        if (name.len == 0) break;
        const kind = try s.dupe(u8, str(&doc, std.fmt.bufPrint(&key_buf, "entry.{d}.kind", .{n}) catch unreachable));
        const want = str(&doc, std.fmt.bufPrint(&key_buf, "entry.{d}.sha256", .{n}) catch unreachable);
        const e = zip.entry(bytes, name) orelse return error.Truncated;
        const data = try zip.read(s, e);
        const got = hex(hashOf(data));
        if (!std.mem.eql(u8, want, &got)) return error.BadChecksum;
        if (std.mem.eql(u8, kind, "views")) {
            views = try a.dupe(u8, data);
        } else if (std.mem.eql(u8, kind, "asset")) {
            try assets.put(s, try s.dupe(u8, got[0..]), data);
        } else {
            const idv = doc.get(std.fmt.bufPrint(&key_buf, "entry.{d}.id", .{n}) catch unreachable);
            const id: ?u128 = if (idv) |x| switch (x) {
                .integer => |iv| std.math.cast(u128, iv),
                .string => |t| std.fmt.parseInt(u128, t, 16) catch null,
                else => null,
            } else null;
            try parts.append(s, .{ .kind = kind, .id = id, .bytes = data });
        }
    }
    var m = try native.decodeParts(gpa, parts.items);
    {
        errdefer m.deinit();
        const ma = m.arena.allocator();
        try withBytes(model.ImageFile, ma, m.image_files.items, &assets);
        try withBytes(model.Reference3d, ma, m.references3d.items, &assets);
        try withBytes(model.MachineProgram, ma, m.machine_programs.items, &assets);
        for (m.spaces.items) |sp| try withBytes(model.Image, ma, sp.images.items, &assets);
    }
    const meta = metaOf(&doc);
    // A file from before 27 Dec 2026: its manifest's title and
    // description were its own, the document's perhaps empty.
    try m.titleFrom(meta.title, meta.description);
    return .{
        .model = m,
        .meta = .{ .read_only = meta.read_only, .title = try a.dupe(u8, meta.title), .description = try a.dupe(u8, meta.description) },
        .views = views,
    };
}

test "archive: a model written as an archive reads back the same" {
    const gpa = std.testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    _ = try m.addPanel("plate", 100, 60);
    _ = try m.addSketchSpace("Badge");
    _ = try m.giveIds(); // as history gives them after each action
    try m.setMetadata(.{ .title = "Plate" });
    const a1 = try write(gpa, &m, .{ .read_only = true }, "views!");
    defer gpa.free(a1);
    try std.testing.expect(isArchive(a1));
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var r = try read(gpa, arena.allocator(), a1);
    defer r.model.deinit();
    try std.testing.expectEqualStrings("Plate", r.meta.title);
    try std.testing.expect(r.meta.read_only);
    try std.testing.expectEqualStrings("views!", r.views);
    try std.testing.expectEqual(m.spaces.items.len, r.model.spaces.items.len);
    // The same model as the single block has it.
    const e1 = try native.encode(gpa, &m);
    defer gpa.free(e1);
    const e2 = try native.encode(gpa, &r.model);
    defer gpa.free(e2);
    try std.testing.expectEqualSlices(u8, e1, e2);
    // Written again, the same bytes.
    const a2 = try write(gpa, &r.model, .{ .read_only = true }, "views!");
    defer gpa.free(a2);
    try std.testing.expectEqualSlices(u8, a1, a2);
    try std.testing.expectEqualStrings("Plate", readMeta(arena.allocator(), a1).?.title);
}

test "archive: a sheet's merges and kept ranges read back from its table's program" {
    const gpa = std.testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const sheet = try m.addSheetCsv("Mine", "name,a,b\nx,1,2\ny,3,4\nz,5,6\n", "");
    try m.mergeSheetCells(sheet, 1, 1, 2, 2, false);
    const sh = m.sheets.items[m.sheetIndex(sheet).?];
    const al = m.arena.allocator();
    const kr: @import("graven_sheet").model.KeptRange = .{ .id = .fresh(), .kind = .cells, .a = .{ sh.trackAt(.rows, 1), sh.trackAt(.cols, 1) }, .b = .{ sh.trackAt(.rows, 3), sh.trackAt(.cols, 2) } };
    try sh.keepRange(al, kr);
    const a1 = try write(gpa, &m, .{}, "");
    defer gpa.free(a1);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var r = try read(gpa, arena.allocator(), a1);
    defer r.model.deinit();
    const back = r.model.sheets.items[r.model.sheetIndex(sheet).?];
    const merges = try back.mergeList(arena.allocator());
    try std.testing.expectEqual(1, merges.len);
    try std.testing.expectEqual(@import("graven_sheet").model.CellMerge{ .row = 1, .col = 1, .rows = 2, .cols = 2 }, merges[0]);
    const ranges = try back.keptRanges(arena.allocator());
    try std.testing.expectEqual(1, ranges.len);
    try std.testing.expectEqual(kr, ranges[0]);
}

test "archive: what a newer Graven wrote and this one does not know is kept, shown and moved, and written back" {
    // Mnemopyx, 2026-12-16: older versions present objects of kinds they
    // do not handle by bounding box or outline, marked unhandled; they
    // may move them, and move them between layers.
    const gpa = std.testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const pi = try m.addPanel("plate", 100, 60);
    _ = try m.giveIds();
    try m.syncLogic();
    const al = m.arena.allocator();
    const ci = m.canvasIndex().?;
    const sp = m.spaces.items[ci];
    // As a newer Graven would have written them: an object of an unknown
    // kind on the base layer, an entry of an unknown kind, and a pending
    // move on the panel. (A space's fields a newer Graven wrote: not kept
    // since spaces are gom4z trees, 20 Dec, until gom4z keeps them.)
    const holo: model.CoreId = .fresh();
    const base = sp.layers.items[sp.layerIndex(.none).?].id;
    try m.logic.s.add(al, base, @intCast(m.logic.s.membersOf(base).?.len()), holo, .unhandled);
    try m.logic.fallback.put(al, holo, .{ .name = "hologram", .extent = .of(.{ .x0 = 1, .y0 = 2, .x1 = 3, .y1 = 4 }), .outline = &.{ .{ .x = 1, .y = 2 }, .{ .x = 3, .y = 4 } } });
    const holo_entry = "holograms as a newer Graven writes them";
    m.kept_parts = &.{.{ .kind = "holograms", .id = 7, .bytes = holo_entry }};

    const a1 = try write(gpa, &m, .{}, "");
    defer gpa.free(a1);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var r = try read(gpa, arena.allocator(), a1);
    defer r.model.deinit();
    const back = &r.model;
    const bsp = back.spaces.items[back.canvasIndex().?];
    // The unknown object and the unknown entry kept.
    _ = bsp;
    try std.testing.expectEqual(.unhandled, back.logic.s.kindOf(holo).?);
    const fb = back.logic.fallback.get(holo).?;
    try std.testing.expectEqualStrings("hologram", fb.name);
    try std.testing.expectEqual(3, fb.extent.x1.at.mm);
    try std.testing.expectEqual(2, fb.outline.len);
    try std.testing.expectEqual(1, back.kept_parts.len);
    try std.testing.expectEqualStrings("holograms", back.kept_parts[0].kind);
    try std.testing.expectEqual(7, back.kept_parts[0].id.?);
    // Kept through an edit (the store reconciled) and written the same.
    try back.syncLogic();
    try std.testing.expectEqual(.unhandled, back.logic.s.kindOf(holo).?);
    const a2 = try write(gpa, back, .{}, "");
    defer gpa.free(a2);
    try std.testing.expectEqualSlices(u8, a1, a2);
    // Moved by this one (as an older Graven moves an unhandled object),
    // and a pending move on a panel applied on opening, then cleared.
    back.logic.fallback.getPtr(holo).?.moved = .{ .x = .{ .mm = 5, .value = 0.5, .unit = @import("graven_layout").units.cm } };
    const x0 = back.posOf(back.panels.items[pi]).x;
    // (Fallbacks are made again on writing: the panel's pending move set
    // after that, as a newer file would carry it.)
    const parts = blk: {
        try native.freshLogic(back);
        back.logic.fallback.getPtr(back.panels.items[pi].id).?.moved = .{ .x = .ofMm(10), .y = .ofMm(-2) };
        break :blk try native.encodeParts(arena.allocator(), back);
    };
    var ins: std.ArrayList(native.PartIn) = .empty;
    for (parts) |p| try ins.append(arena.allocator(), .{ .kind = p.kind, .id = p.id, .bytes = p.bytes });
    var again = try native.decodeParts(gpa, ins.items);
    defer again.deinit();
    try std.testing.expectEqual(x0 + 10, again.posOf(again.panels.items[pi]).x);
    try std.testing.expect(again.logic.fallback.get(again.panels.items[pi].id).?.moved.isZero());
    try std.testing.expectEqual(@import("graven_layout").units.cm, again.logic.fallback.get(holo).?.moved.x.unit);
    try std.testing.expectEqual(.unhandled, again.logic.s.kindOf(holo).?);
}

test "archive: sheets saved through the Graven Object Model read back the same" {
    const gpa = std.testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const csv = try m.addSheetCsv("Mine", "name,a,b\nx,1,2\ny,3,4\nz,5,6\n", "");
    const ws = try m.addWorksheet("Costs", 3, 4);
    try m.setSheetCell(ws, 1, 1, "2");
    try m.setSheetCell(ws, 2, 1, "3");
    try m.setSheetCell(ws, 4, 1, "=SUM(B2:B4) + Mine.B2");
    try m.setSheetCell(ws, 3, 2, "text");
    try m.mergeSheetCells(csv, 1, 1, 2, 2, false);
    const sh = m.sheets.items[m.sheetIndex(csv).?];
    const kr: @import("graven_sheet").model.KeptRange = .{ .id = .fresh(), .kind = .cells, .a = .{ sh.trackAt(.rows, 1), sh.trackAt(.cols, 1) }, .b = .{ sh.trackAt(.rows, 3), sh.trackAt(.cols, 2) } };
    try sh.keepRange(m.arena.allocator(), kr);
    _ = try m.giveIds();
    const a1 = try write(gpa, &m, .{}, "");
    defer gpa.free(a1);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var r = try read(gpa, arena.allocator(), a1);
    defer r.model.deinit();
    try std.testing.expectEqual(m.sheets.items.len, r.model.sheets.items.len);
    for (m.sheets.items, r.model.sheets.items) |x, y| {
        const ex = try native.encodeValue(gpa, @TypeOf(x.*), x.*);
        defer gpa.free(ex);
        const ey = try native.encodeValue(gpa, @TypeOf(y.*), y.*);
        defer gpa.free(ey);
        try std.testing.expectEqualSlices(u8, ex, ey);
    }
    var buf: [64]u8 = undefined;
    const sx = r.model.sheetIndex(ws).?;
    // Calculated as a document opened is (its first sync).
    try r.model.syncSheets();
    var buf0: [64]u8 = undefined;
    try std.testing.expectEqualStrings(m.sheetFormulaShown(m.sheetIndex(ws).?, 4, 1, &buf0).?, r.model.sheetFormulaShown(sx, 4, 1, &buf).?);
    try std.testing.expectEqualStrings("6", r.model.sheetFormulaShown(sx, 4, 1, &buf).?);
    // Written again, the same bytes.
    const a2 = try write(gpa, &r.model, .{}, "");
    defer gpa.free(a2);
    try std.testing.expectEqualSlices(u8, a1, a2);
}
