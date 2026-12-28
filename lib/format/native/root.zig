//! Graven's native file format: the model as machine-independent binary.
//!
//! A file is a magic header and a run of blocks. Each block is its type
//! (four bytes), its own version (u16), reserved flags (u16), its payload's
//! length (u64), the payload, and a CRC-32C of everything before it in the
//! block. A reader skips block types it does not know, and refuses a block
//! whose checksum fails.
//!
//! The model block ("MODL") holds the model written by reflection, so the
//! format keeps step with the model's types without a hand-kept list, and
//! tolerates their change:
//!
//! * A struct is its field count, then each field as the 32-bit FNV-1a
//!   hash of its name, the length of its value, and the value. A reader
//!   takes the fields it knows by name, skips the rest, and gives a field
//!   the file lacks its default (or zero, empty or null): a field added to
//!   a type does not break older files, nor a removed one newer files.
//! * An enum is its tag's name, so tags may be reordered or added; an
//!   enum with unnamed values (an ID) is its integer.
//! * A tagged union is its tag's name and its payload, length-prefixed.
//! * Integers are fixed-width little-endian (usize as u64); floats are
//!   their raw IEEE 754 bits, so values reload bit for bit; a bool is a
//!   byte; an optional is a presence byte and the value; a slice or list
//!   is its count (u32) and its items, bytes as they are.
//!
//! Nothing depends on the machine: no struct layout, padding or pointer is
//! written.
//! (lib/format, docs/source-layout.md.)

const core = @import("graven_core");

pub const info: core.FormatInfo = .{
    .id = "native",
    .name = "Graven native format",
    .description = "Graven's own file: a file's records (sheets, sketches, flows, spaces, styles, plans) and its action log, machine-independent binary. Holds no OCCT 3D geometry: zparades makes it again on opening.",
    .extensions = &.{".gnf"},
    .media_type = "application/x-graven-gnf",
    .reads = true,
    .writes = true,
};

pub const file = @import("file.zig");
pub const archive = @import("archive.zig");
/// The document copied in memory, as written and read (`copy.zig`).
pub const Copy = @import("copy.zig").Copy;

const std = @import("std");
const measure = @import("graven_layout").model.measure;
const model = @import("graven_layout").model;
const space_list = @import("graven_layout").space_list;
const gom_units = @import("graven_layout").gom_units;
const sheet_model_ = @import("graven_sheet").model;
const Allocator = std.mem.Allocator;

/// "GNF", then bytes a text-mode transfer would change (CR LF, ^Z, LF, as
/// PNG's), then the format's major version. `.gnf` files (magic
/// "GRAVEN\0\1") are not read: support for them was dropped before 1.0
/// (the owner, 2026-12-11).
pub const magic = "GNF\r\n\x1a\n\x01";

/// The model block's type and the version written.
pub const model_block = "MODL".*;
/// 2: text styles became glyphic contexts (2026-11-16); version 1 files
/// are not read (no migration was wanted).
/// 8: objects say their numbers in the document, and what an older Graven
/// kept of a newer one's file is in the entries (2026-12-26).
/// 9: what names another object of the document refers to it (fills' and
/// inks' styles, pictures' images, builders, bindings, plans' sheets and
/// panels), not by its ID; the title is the document's (2026-12-27).
/// 10: constraints, groups, projections and formulas' fields refer to
/// what they hold, whatever its kind (`model.Geometry`; 2026-12-27).
/// 11: a panel names the face of its sketch it is on. 12: a panel is a
/// face with jobs (`model.Face`: filled, holding content, a part), not a
/// kind of its own (2026-12-27). 13: tracks and placed figures may be in
/// outlines drawn by hand. 14: panels, shapes, tracks, line art, placed
/// copies, figures, images and groups each keep a transform (`model.Own`),
/// and a 3D placement is a gom4z `Transform3` (2026-12-27).
pub const model_version: u16 = 14;
/// The oldest version read.
pub const oldest_model_version: u16 = 7;
/// The oldest model version a reader must have for this one's files:
/// raised only by a change older readers would get wrong (they keep what
/// they do not know and write it back).
pub const reads_from_model_version: u16 = 14;

pub const Error = Allocator.Error || error{ BadFile, BadChecksum, Truncated, UnknownTag, NoModel, TooNew, TooOld, BadProgram, UnknownAction };



fn crc(bytes: []const u8) u32 {
    return std.hash.crc.@"CRC-32/ISCSI".hash(bytes);
}

fn nameHash(name: []const u8) u32 {
    @setEvalBranchQuota(10_000);
    return std.hash.Fnv1a_32.hash(name);
}

/// The logical spaces made fresh from the document's lists before they
/// are written: until those lists move onto `Model.logic` themselves
/// (Mnemopyx's move onto lib/core), the lists are what edits change, so a
/// model changed outside history is written right too.
pub fn freshLogic(m: *const model.Model) Allocator.Error!void {
    const mm: *model.Model = @constCast(m);
    _ = try mm.giveIds();
    try mm.syncLogic();
    try mm.makeFallbacks();
}

/// Fields that are not part of a document: the model's allocator, and its
/// revision counter (a session's change count).
/// A type may name fields of its own made again on reading (`unsaved`).
fn skipped(comptime T: type, comptime field: []const u8) bool {
    return skippedInFile(T, field);
}

fn skippedInFile(comptime T: type, comptime field: []const u8) bool {
    if (T == model.Model) {
        @setEvalBranchQuota(100_000);
        inline for (.{ "arena", "revision", "sheet_context", "sheet_hold", "upgraded", "kept_parts", "kept", "space_list" }) |n| if (std.mem.eql(u8, field, n)) return true;
        return false;
    }
    if (@typeInfo(T) == .@"struct" and @hasDecl(T, "unsaved")) {
        inline for (T.unsaved) |name| if (std.mem.eql(u8, name, field)) return true;
    }
    // A field the Graven Object Model's notes leave unsaved
    // (`_fields = .{ .x = .unsaved }`).
    if (@typeInfo(T) == .@"struct" and @hasDecl(T, "_fields") and @hasField(@TypeOf(T._fields), field)) {
        const n = @field(T._fields, field);
        if (@TypeOf(n) == @TypeOf(.enum_literal) and n == .unsaved) return true;
    }
    return false;
}

/// The name a field has in files: its own, or, for a field kept only to
/// read older documents, the name it had then (the type's `file_names`,
/// field name to file name). Such a field is read, never written.
fn fileName(comptime T: type, comptime field: []const u8) []const u8 {
    if (@hasDecl(T, "file_names") and @hasField(@TypeOf(T.file_names), field)) return @field(T.file_names, field);
    return field;
}

fn readOnly(comptime T: type, comptime field: []const u8) bool {
    return @hasDecl(T, "file_names") and @hasField(@TypeOf(T.file_names), field);
}

/// A type written as another (`T.File`): `toFile(v, a)` makes it,
/// `fromFile(f, a)` reads it back.
fn hasFile(comptime T: type) bool {
    return @typeInfo(T) == .@"struct" and @hasDecl(T, "File");
}

fn isList(comptime T: type) bool {
    return @typeInfo(T) == .@"struct" and @hasField(T, "items") and @hasField(T, "capacity") and @hasDecl(T, "Slice");
}


/// The model as a native file's bytes, allocated from `gpa`.
/// Since 20 Dec, its archive's entries (`encodeParts`: every object a
/// gom4z tree) in one block, `parts_block`; a model block from before
/// still reads.
pub fn encode(gpa: Allocator, m: *const model.Model) Allocator.Error![]u8 {
    try freshLogic(m);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const parts = try encodeParts(arena.allocator(), m);
    const a = arena.allocator();
    var body: std.ArrayList(u8) = .empty;
    try putInt(a, &body, u32, @intCast(parts.len));
    for (parts) |p| {
        try putBytes(a, &body, p.kind);
        if (p.id) |id| {
            try putInt(a, &body, u8, 1);
            try putInt(a, &body, u128, id);
        } else try putInt(a, &body, u8, 0);
        try putBytes(a, &body, p.bytes);
    }
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, magic);
    try appendBlock(gpa, &out, parts_block, model_version, body.items);
    return out.toOwnedSlice(gpa);
}

fn putInt(a: Allocator, out: *std.ArrayList(u8), comptime T: type, v: T) Allocator.Error!void {
    var b: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &b, v, .little);
    try out.appendSlice(a, &b);
}

fn putBytes(a: Allocator, out: *std.ArrayList(u8), b: []const u8) Allocator.Error!void {
    try putInt(a, out, u32, @intCast(b.len));
    try out.appendSlice(a, b);
}

/// Reads a block's framing: little-endian numbers and length-prefixed bytes.
const Take = struct {
    in: []const u8,
    i: usize = 0,

    fn bytes(t: *Take, n: usize) Error![]const u8 {
        if (t.in.len - t.i < n) return error.Truncated;
        defer t.i += n;
        return t.in[t.i..][0..n];
    }
    fn int(t: *Take, comptime T: type) Error!T {
        return std.mem.readInt(T, (try t.bytes(@sizeOf(T)))[0..@sizeOf(T)], .little);
    }
    fn slice(t: *Take) Error![]const u8 {
        return t.bytes(try t.int(u32));
    }
};

/// A block of a model's archive entries (`encode`).
pub const parts_block = "PRTS".*;

fn decodePartsBlock(gpa: Allocator, b: Block) Error!model.Model {
    if (b.version > model_version) return error.TooNew;
    if (b.version < oldest_model_version) return error.TooOld;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var t: Take = .{ .in = b.payload };
    const n = try t.int(u32);
    if (n > b.payload.len) return error.BadFile;
    const parts = try arena.allocator().alloc(PartIn, n);
    for (parts) |*p| {
        const kind = try t.slice();
        const id: ?u128 = if (try t.int(u8) != 0) try t.int(u128) else null;
        p.* = .{ .kind = kind, .id = id, .bytes = try t.slice() };
    }
    if (t.i != b.payload.len) return error.BadFile;
    return decodeParts(gpa, parts);
}

/// Whether `T` is a reference to a list's item, a space or a nested object
/// actions name (`Model.named_children`): written by ID.
fn isItemRef(comptime T: type) bool {
    if (!@hasDecl(T, "gom_ref_target")) return false;
    const C = T.gom_ref_target;
    if (@hasDecl(C, "Data")) return space_list.ItemClassOf(C.Data) != null or model.Model.isNamedChild(C.Data);
    return space_list.isKindClass(C);
}

/// Whether a value of `T` holds such a reference anywhere.
pub fn holdsItemRefs(comptime T: type) bool {
    return comptime holdsAt(T, 0);
}

fn holdsAt(comptime T: type, comptime d: u32) bool {
    @setEvalBranchQuota(10_000_000);
    if (d > 12) return false;
    return switch (@typeInfo(T)) {
        .optional => |o| holdsAt(o.child, d + 1),
        .array => |x| holdsAt(x.child, d + 1),
        .pointer => |p| p.size == .slice and holdsAt(p.child, d + 1),
        .@"struct" => |st| blk: {
            if (isItemRef(T)) break :blk true;
            if (@hasDecl(T, "gom_ref_target")) break :blk false;
            if (hasFile(T)) break :blk holdsAt(T.File, d + 1);
            for (st.field_types, st.field_attrs) |ft, at| {
                if (at.@"comptime") continue;
                if (holdsAt(ft, d + 1)) break :blk true;
            }
            break :blk false;
        },
        .@"union" => |u| blk: {
            for (u.field_types) |ft| if (holdsAt(ft, d + 1)) break :blk true;
            break :blk false;
        },
        else => false,
    };
}

/// Any value (an action's arguments, sheet edits, a log segment, the
/// app's views) as a gom4z value file (`binary.writeValueFile`, 21 Dec,
/// Mnemopyx: everything saved through the GOM): its type descriptors,
/// the objects it reaches (a cell's formula), then the value. References
/// to a list's items and spaces are written by ID (`Model.itemRefs`).
pub fn encodeValue(gpa: Allocator, comptime T: type, v: T) Allocator.Error![]u8 {
    const t = try valueType(T);
    const refs = model.Model.itemRefs(null);
    return space_list.gom.serial.binary.encodeValue(space_list.registry(), gpa, t, @ptrCast(&v), .{ .refs = &refs }) catch |e| switch (e) {
        error.OutOfMemory, error.WriteFailed => error.OutOfMemory,
    };
}

/// A value read from `encodeValue`'s bytes, its strings, lists and
/// objects allocated from `a` (an arena: they are not freed one by one).
/// References to items and spaces are none (`decodeValueIn`).
pub fn decodeValue(a: Allocator, comptime T: type, bytes: []const u8) Error!T {
    return decodeValueIn(a, T, bytes, null);
}

/// `decodeValue`, references to items and spaces found in `m` (none: read
/// as none, to be decoded again against the model it is applied to).
pub fn decodeValueIn(a: Allocator, comptime T: type, bytes: []const u8, m: ?*const model.Model) Error!T {
    _ = try valueType(T);
    const refs = model.Model.itemRefs(m);
    return space_list.gom.serial.binary.decodeValue(T, space_list.registry(), a, a, bytes, .{ .refs = &refs }) catch |e| switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.BadFile,
    };
}

var value_lock: std.Io.Mutex = .init;

/// `T`'s type in the space registry, defined from Zig's on first use.
pub fn valueType(comptime T: type) Allocator.Error!space_list.gom.TypeId {
    if (comptime space_list.S.find(T)) |t| return t;
    // One the table lacks (the app's own: its views' layout).
    const r = space_list.registry();
    if (r.idOf(T)) |t| return t;
    const io = std.Io.Threaded.global_single_threaded.io();
    value_lock.lockUncancelable(io);
    defer value_lock.unlock(io);
    if (r.idOf(T)) |t| return t;
    return r.zigType(std.heap.page_allocator, T) catch |e| switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        else => std.debug.panic("{s} has no gom4z type: {t}", .{ @typeName(T), e }),
    };
}

pub const Block = struct {
    kind: [4]u8,
    version: u16,
    payload: []const u8,
    /// Where the next block starts.
    end: usize,
};

pub const block_header = 4 + 2 + 2 + 8;

/// The block starting at `i`, its checksum verified.
pub fn readBlock(bytes: []const u8, i: usize) Error!Block {
    if (bytes.len < i or bytes.len - i < block_header + 4) return error.Truncated;
    const kind = bytes[i..][0..4].*;
    const version = std.mem.readInt(u16, bytes[i + 4 ..][0..2], .little);
    const len64 = std.mem.readInt(u64, bytes[i + 8 ..][0..8], .little);
    if (len64 > bytes.len - i - block_header - 4) return error.Truncated;
    const len: usize = @intCast(len64);
    const stored = std.mem.readInt(u32, bytes[i + block_header + len ..][0..4], .little);
    if (crc(bytes[i .. i + block_header + len]) != stored) return error.BadChecksum;
    return .{ .kind = kind, .version = version, .payload = bytes[i + block_header ..][0..len], .end = i + block_header + len + 4 };
}

/// Appends a block of type `kind` holding `payload` to `out`.
pub fn appendBlock(gpa: Allocator, out: *std.ArrayList(u8), kind: [4]u8, version: u16, payload: []const u8) Allocator.Error!void {
    const start = out.items.len;
    try out.appendSlice(gpa, &kind);
    try putInt(gpa, out, u16, version);
    try putInt(gpa, out, u16, 0);
    try putInt(gpa, out, u64, payload.len);
    try out.appendSlice(gpa, payload);
    try putInt(gpa, out, u32, crc(out.items[start..]));
}

/// The CRC-32C files use.
pub fn checksum(bytes: []const u8) u32 {
    return crc(bytes);
}


/// What a model read from a file needs before use: what files do not
/// hold made again, older files' tables brought up to date.
pub fn finishDecoded(m: *model.Model) Error!void {
    m.revision = 0;
    // What is not written (`_saved`) made again: sketches', arrays'
    // and panels' groups' member lists, from their members; sketch
    // panels' ink.
    for (m.sketches.items) |it| {
        try it.sketch.rebuildGroups(m.arena.allocator());
        if (it.accepted) |*acc| try acc.rebuildGroups(m.arena.allocator());
    }
    // Sketch panels named their faces from model version 11 on.
    m.nameOldFaces() catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.BadFile;
    // Flows' items in their core content order.
    try m.itemsInOrder();
    // Plans from their space objects (their data lives in them), and
    // sheets (saved with them since 19 Dec; a file from before has its
    // sheets as entries of their own, read already).
    if (m.old_space_list.items.items.len > 0) {
        m.space_list = m.old_space_list;
        m.old_space_list = .{};
        try m.plansFromSpaces();
        if (m.sheets.items.len == 0) try m.sheetsFromSpaces();
    }
    // A sheet that made pieces itself (before 20 Dec): a builder of the
    // part's reading it now.
    for (m.sheets.items) |sh| if (sh.legacy_build) |b| {
        sh.legacy_build = null;
        if (m.generatorOf(sh.id) != null) continue;
        _ = try m.adopt("generators", .{ .id = m.newId(), .sheet = m.refFor(model.LegendSheet, sh.id), .build = .{ .prototype = m.protoRef(b.prototype), .flow = m.refFor(model.Flow, b.flow), .quantity = b.quantity } });
        m.upgraded = true;
    };
    // Legend and text sheets (before 20 Dec): their rows' links made
    // bindings; a sheet drives nothing itself.
    m.upgradeSheetLinks() catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.BadFile;
    // Tracks sized in u (before 20 Dec): formulas keep them so.
    m.upgradeTracks() catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.BadFile;
    // Layer order and every object's layer from the file's logical
    // spaces.
    m.layersFromLogic();
    try m.syncLogic();
    // Flows' ObjectId lists from their core track orders.
    m.flowTracksFromOrder() catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.BadFile;
    // Moves an older Graven made to objects it did not handle.
    if (m.applyPendingMoves()) m.upgraded = true;
    // Tiles' own content in one form (`Model.normalTileFlows`).
    m.normalTileFlows();
    m.rebuildConstructionGroups() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {},
    };
    // What constraints, groups and projections hold, as references.
    try m.syncGeometry();
    m.restoreDerived() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {},
    };
}

// The model in parts ---------------------------------------------------------
//
// An archive (`archive.zig`) holds a model as one entry per top-level
// object: each item of each of the model's lists (spaces, panels, tiles,
// sketches, sheets, flows, styles, plans …) its own entry, and the rest
// of the model (its scalar fields) one entry, "document". Each is written
// by the same reflection as the model block, so each tolerates its type's
// changes in the same way.

/// Whether the model's field `fname` is a list of top-level objects.
pub fn topList(comptime fname: []const u8) bool {
    return comptime isList(@FieldType(model.Model, fname)) and !skipped(model.Model, fname) and !readOnly(model.Model, fname);
}

/// An object nested in a list item (a `space_list.Children` element, at
/// any depth) and the item's own object, the entry it is saved in.
pub const Nested = struct { obj: space_list.Obj, root: space_list.Obj };

/// Every list item's nested objects, item by item in the lists' order,
/// each depth first in field order: numbered after the items themselves,
/// the same way when written and read, so an entry refers to another's
/// nested object by number.
pub fn nestedObjects(a: Allocator, m: *const model.Model, out: *std.ArrayList(Nested)) Allocator.Error!void {
    const s = @typeInfo(model.Model).@"struct";
    inline for (s.field_names) |fname| {
        if (comptime !topList(fname) or !model.Model.adopted(fname)) continue;
        for (@field(m.*, fname).items) |item| {
            const root = space_list.objectOfData(ListItem(fname), item);
            try nestedIn(ListItem(fname), a, item, root, out);
        }
    }
}

fn nestedIn(comptime T: type, a: Allocator, v: *const T, root: space_list.Obj, out: *std.ArrayList(Nested)) Allocator.Error!void {
    if (comptime @typeInfo(T) != .@"struct") return;
    const st = @typeInfo(T).@"struct";
    inline for (st.field_names, st.field_types) |fname, F| {
        if (comptime @typeInfo(F) == .@"struct" and @hasDecl(F, "Elem") and F == space_list.Children(F.Elem)) {
            for (@field(v.*, fname).items) |p| {
                try out.append(a, .{ .obj = space_list.objectOfData(F.Elem, p), .root = root });
                try nestedIn(F.Elem, a, p, root, out);
            }
        } else if (comptime @typeInfo(F) == .@"struct" and @hasDecl(F, "holds_objects")) {
            try nestedIn(F, a, &@field(v.*, fname), root, out);
        }
    }
}

/// A list's item as written: a list of pointers into space objects
/// (`Model.adopt`) is written as what they point to.
fn ListItem(comptime fname: []const u8) type {
    const P = @typeInfo(@FieldType(@FieldType(model.Model, fname), "items")).pointer.child;
    return if (@typeInfo(P) == .pointer) @typeInfo(P).pointer.child else P;
}

fn itemValue(comptime fname: []const u8, item: anytype) ListItem(fname) {
    return if (comptime model.Model.adopted(fname)) item.* else item;
}

/// One part of a model: an entry's name ("document", or the list's field
/// name and the item's place, "sketches/0003"), its kind (the list's field
/// name), its object ID when it has one, and its bytes.
pub const Part = struct {
    name: []u8,
    kind: []const u8,
    id: ?u128 = null,
    bytes: []u8,
};

/// The model in parts, in order (the document first), allocated from `a`
/// (an arena suits).
/// The caller makes `m.logic` fresh first (`freshLogic`).
pub fn encodeParts(a: Allocator, m: *const model.Model) Allocator.Error![]Part {
    return encodePartsAliased(a, m, &.{});
}

/// An object written in another's place: `copy` (in `m`'s lists) stands
/// for `original`, which references may still name (the archive writes
/// copies of spaces and assets' records without their bytes).
pub const Alias = struct { original: space_list.Obj, copy: space_list.Obj };

/// `encodeParts`, references to each alias's original written as to its
/// copy.
pub fn encodePartsAliased(a: Allocator, m: *const model.Model, aliases: []const Alias) Allocator.Error![]Part {
    comptime std.debug.assert(!@hasDecl(model.Model, "_saved") and !hasFile(model.Model));
    var out: std.ArrayList(Part) = .empty;
    const s = @typeInfo(model.Model).@"struct";
    // Every object's type descriptors, one table for every entry (first,
    // so read before them; filled as they are written).
    var types: space_list.gom.serial.binary.TypeTable = .{};
    defer types.deinit(a);
    const document = try space_list.documentObject(a, m.rootFields());
    // What a newer Graven wrote and this one does not know, by the objects
    // written.
    var kept = try m.kept.view(a);
    try kept.give(a, document);
    for (aliases) |al| try kept.alias(a, al.original, al.copy);
    // Every list item's object numbered first, in entry order: an entry
    // refers to another's object by that number (20 Dec).
    var outside: space_list.Outside = .{};
    defer outside.deinit(a);
    {
        var n: u32 = 0;
        inline for (s.field_names) |fname| {
            if (comptime !topList(fname) or !model.Model.adopted(fname)) continue;
            for (@field(m.*, fname).items) |item_| {
                try outside.put(a, space_list.objectOfData(ListItem(fname), item_), n);
                n += 1;
            }
        }
        for (m.kept_parts) |k| if (k.obj) |o| {
            try outside.put(a, o, n);
            n += 1;
        };
        // Then their nested objects, each saved in its item's entry.
        var nested: std.ArrayList(Nested) = .empty;
        defer nested.deinit(a);
        try nestedObjects(a, m, &nested);
        for (nested.items) |x| {
            try outside.putWithin(a, x.obj, n, x.root);
            n += 1;
        }
        for (aliases) |al| if (outside.at.get(al.copy)) |k| try outside.put(a, al.original, k);
        // And those only what is kept reaches, each in the first entry
        // that does.
        if (!kept.isEmpty() or m.kept_parts.len > 0) {
            var roots: std.ArrayList(space_list.Obj) = .empty;
            inline for (s.field_names) |fname| {
                if (comptime !topList(fname) or !model.Model.adopted(fname)) continue;
                for (@field(m.*, fname).items) |item_| try roots.append(a, space_list.objectOfData(ListItem(fname), item_));
            }
            for (m.kept_parts) |k| if (k.obj) |o| try roots.append(a, o);
            try roots.append(a, document);
            for (roots.items) |root| {
                var order: std.ArrayList(space_list.Obj) = .empty;
                var index: std.AutoHashMapUnmanaged(space_list.Obj, u32) = .empty;
                try space_list.gom.serial.gatherKept(space_list.registry(), a, &.{root}, &order, &index, &outside, &kept);
                for (order.items) |o| if (!o.eql(document) and !outside.at.contains(o)) {
                    try outside.putWithin(a, o, n, root);
                    n += 1;
                };
            }
        }
    }
    inline for (s.field_names) |fname| {
        if (comptime !topList(fname)) continue;
        const Item = ListItem(fname);
        for (@field(m.*, fname).items, 0..) |item_, i| {
            const item = itemValue(fname, item_);
            const id: ?u128 = if (comptime @hasField(Item, "id") and @typeInfo(@FieldType(Item, "id")) == .@"enum") @as(u128, @intFromEnum(item.id)) else null;
            // A space: its object as a gom4z tree (20 Dec).
            if (comptime !model.Model.adopted(fname)) @compileError("a model list not of objects: " ++ fname);
            const bytes = try space_list.writeObject(a, space_list.objectOfData(ListItem(fname), item_), &types, &outside, &kept);
            try out.append(a, .{
                .name = try std.fmt.allocPrint(a, "{s}/{d:0>4}", .{ fname, i + 1 }),
                .kind = fname,
                .id = id,
                .bytes = bytes,
            });
        }
    }
    // Entries of kinds this Graven does not know (a newer one's).
    for (m.kept_parts, 0..) |k, i| try out.append(a, .{
        .name = try std.fmt.allocPrint(a, "kept/{d:0>4}", .{i + 1}),
        .kind = k.kind,
        .id = k.id,
        .bytes = if (k.obj) |o| try space_list.writeObject(a, o, &types, &outside, &kept) else try a.dupe(u8, k.bytes),
    });
    // The document's own fields as its object (20 Dec), then the table.
    try out.insert(a, 0, .{ .name = try a.dupe(u8, "document"), .kind = "document", .bytes = try space_list.writeObject(a, document, &types, &outside, &kept) });
    try out.insert(a, 0, .{ .name = try a.dupe(u8, "types"), .kind = "types", .bytes = try space_list.writeTypes(a, &types) });
    return out.toOwnedSlice(a);
}

/// A part to read back: its kind and its bytes.
pub const PartIn = struct { kind: []const u8, id: ?u128 = null, bytes: []const u8 };

/// A model from its parts (`encodeParts`'), in order, the document first;
/// in a new model's arena. What this reader does not know, parts of other
/// kinds and what is in those it has, is kept to be written back
/// (`Model.kept_parts`, `Model.kept`).
pub fn decodeParts(gpa: Allocator, parts: []const PartIn) Error!model.Model {
    // The document's entry first, after the type table (20 Dec on).
    const doc_part = for (parts) |p| {
        if (!std.mem.eql(u8, p.kind, "types")) break p;
    } else return error.NoModel;
    if (!std.mem.eql(u8, doc_part.kind, "document")) return error.NoModel;
    var m: model.Model = .init(gpa);
    errdefer m.deinit();
    var made_document = false;
    // Every entry in order: the document's first.
    var kept: std.ArrayList(model.KeptPart) = .empty;
    var types: ?space_list.Types = null;
    defer if (types) |*t| t.deinit();
    var held: ?*std.Io.Mutex = null;
    defer space_list.letGo(held);
    // References between entries, set once all are read; the entries'
    // objects in order, as numbered when written.
    var later: space_list.Later = .{};
    var numbered: std.ArrayList(?space_list.Obj) = .empty;
    defer numbered.deinit(gpa);
    var inner: std.ArrayList(space_list.Obj) = .empty;
    defer inner.deinit(gpa);
    // The document's own fields as read: its references to entries' objects
    // are set once all are read, then taken again.
    var document_root: ?*model.DocumentRoot = null;
    for (parts) |p| {
        // The spaces' type table (20 Dec on).
        if (std.mem.eql(u8, p.kind, "types")) {
            if (types != null) return error.BadFile;
            types = space_list.readTypes(gpa, p.bytes) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.BadFile;
            held = space_list.holdForNew(&types.?);
            continue;
        }
        // A space as a gom4z tree (20 Dec on).
        if (space_list.isObject(p.bytes)) {
            const tree = space_list.readObject(m.arena.allocator(), p.bytes, if (types) |*t| t else null, &later, &m.kept) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.BadFile;
            const h = tree.roots[0];
            // Its nested objects (stamps, tracks, layers …): found by ID
            // too, for an older file's IDs.
            for (tree.objects) |o| if (!o.eql(h)) try inner.append(gpa, o);
            // The document's own fields (20 Dec on).
            if (std.mem.eql(u8, p.kind, "document")) {
                if (made_document) return error.BadFile;
                const root_ = space_list.documentOf(h) orelse return error.BadFile;
                m.setRootFields(root_.*);
                document_root = root_;
                m.kept.hold(h);
                made_document = true;
                continue;
            }
            if (!made_document) return error.NoModel;
            try numbered.append(gpa, h);
            // Of a kind this Graven does not know (a newer one's): kept
            // and written back (docs/data-model.md, Compatibility).
            if (model.Model.adopts(h)) try m.adoptObject(h) else {
                const al = m.arena.allocator();
                try kept.append(al, .{ .kind = try al.dupe(u8, p.kind), .id = p.id, .obj = h });
            }
            continue;
        }
        // Such an entry that is not an object: its bytes.
        if (!made_document) return error.NoModel;
        try kept.append(m.arena.allocator(), .{ .kind = try m.arena.allocator().dupe(u8, p.kind), .id = p.id, .bytes = try m.arena.allocator().dupe(u8, p.bytes) });
    }
    m.kept_parts = kept.items;
    if (!made_document) return error.NoModel;
    // Then the items' nested objects, numbered as when written.
    {
        var nested: std.ArrayList(Nested) = .empty;
        defer nested.deinit(gpa);
        try nestedObjects(gpa, &m, &nested);
        for (nested.items) |x| try numbered.append(gpa, x.obj);
    }
    try later.resolve(numbered.items);
    if (!m.kept.isEmpty()) {
        var listed: std.AutoHashMapUnmanaged(space_list.Obj, void) = .empty;
        defer listed.deinit(gpa);
        for (numbered.items) |o| try listed.put(gpa, o.?, {});
        m.kept.markListed(&listed);
    }
    // Fields that held an ID in an older file and are references now: by
    // the class referred to and the ID, among the entries' objects.
    if (later.ids.items.len > 0) {
        // IDs are 128 random bits, unique in a project: by ID, then
        // checked to be of the class referred to.
        var by_id: std.AutoHashMapUnmanaged(u128, space_list.Obj) = .empty;
        defer by_id.deinit(gpa);
        for (numbered.items) |oh| if (oh) |h| if (model.Model.idOfObject(h)) |id| try by_id.put(gpa, @intFromEnum(id), h);
        for (inner.items) |h| if (model.Model.idOfObject(h)) |id| try by_id.put(gpa, @intFromEnum(id), h);
        later.resolveIds(&by_id, struct {
            fn find(map: *const std.AutoHashMapUnmanaged(u128, space_list.Obj), t: space_list.TypeId, id: u128) ?space_list.Obj {
                const h = map.get(id) orelse return null;
                return if (space_list.registry().isA(h.type, t)) h else null;
            }
        }.find);
    }
    if (document_root) |r| m.setRootFields(r.*);
    try finishDecoded(&m);
    return m;
}

/// Reads a native file into a new model, its strings and lists in the
/// model's own arena. Every block up to the model must be intact.
pub fn decode(gpa: Allocator, bytes: []const u8) Error!model.Model {
    if (bytes.len < magic.len or !std.mem.eql(u8, bytes[0..magic.len], magic)) return error.BadFile;
    var i: usize = magic.len;
    while (i < bytes.len) {
        const b = try readBlock(bytes, i);
        i = b.end;
        if (std.mem.eql(u8, &b.kind, &parts_block)) return decodePartsBlock(gpa, b);
    }
    return error.NoModel;
}

/// As `decode`, for a snapshot in an op log (`history`).
pub fn decodeSnapshot(gpa: Allocator, bytes: []const u8) Error!model.Model {
    return decode(gpa, bytes);
}

// Dump -------------------------------------------------------------------------

/// `v` as readable JSON: its gom4z value file (`encodeValue`) dumped by
/// its own type descriptors (`binary.dump`): for reading a document, and
/// for comparing two versions of one (graven dump, as git's text
/// converter). Not read back.
pub fn dump(gpa: Allocator, w: *std.Io.Writer, comptime T: type, v: T) (Error || std.Io.Writer.Error)!void {
    const bytes = try encodeValue(gpa, T, v);
    defer gpa.free(bytes);
    space_list.gom.serial.binary.dump(gpa, bytes, null, w) catch |e| switch (e) {
        error.OutOfMemory => return error.OutOfMemory,
        error.WriteFailed => return error.WriteFailed,
        else => return error.BadFile,
    };
    try w.writeByte('\n');
}

/// Model `m` as its archive's entries hold it (`encodeParts`), each
/// entry's gom4z tree as JSON (`binary.dump`), under its name: what
/// `graven dump` prints.
pub fn dumpModel(gpa: Allocator, w: *std.Io.Writer, m: *const model.Model) (Error || std.Io.Writer.Error)!void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    try freshLogic(m);
    const parts = try encodeParts(a, m);
    var types: ?space_list.Types = null;
    defer if (types) |*t| t.deinit();
    for (parts) |p| {
        if (std.mem.eql(u8, p.kind, "types")) {
            types = space_list.readTypes(gpa, p.bytes) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.BadFile;
            continue;
        }
        try w.print("== {s}\n", .{p.name});
        if (!space_list.isObject(p.bytes)) {
            try w.print("({d} bytes kept from a newer Graven)\n", .{p.bytes.len});
            continue;
        }
        space_list.gom.serial.binary.dump(gpa, p.bytes, if (types) |*t| t else null, w) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.WriteFailed => return error.WriteFailed,
            else => return error.BadFile,
        };
        try w.writeByte('\n');
    }
}

const testing = std.testing;

test "a model writes and reads back to the same bytes, with its content" {
    const gpa = testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    const c: model.Parent = .{ .space = try m.startCanvas(.inch) };
    const style = try m.addStyle("Label", .{ .cap_height = 3 });
    try m.setStyleFace(style, "math", .{ .family = "Libertinus Math" });
    try m.setStyleRule(style, .variable, .scale, .{ .number = 1.2 });
    const key = try m.addPrototype("key", .{ .unit = 19.05 });
    const r = try m.addTracks(c, .{ .name = "keys", .origin = .{ .x = 10, .y = 50 }, .prototype = key, .count = 2, .length = 4, .pitch = 19.05 });
    _ = try m.insertTile(c, r, 0, key, 1);
    try m.insertRun(c, r, 1, .{ .style = m.refFor(model.TextStyle, style), .content = "V = \\frac{1}{2}", .equation = true });
    const f = try m.addFrame("Front", .{ .x0 = 0, .y0 = 0, .x1 = 100, .y1 = 50 });
    _ = try m.addView(0, f, .{ .x = 200, .y = 0 }, 0.5);
    _ = try m.addLayer(0, "Background");
    _ = try m.addImage(0, "photo.png", "\x89PNG...", .png, 40, 20, .{ .x0 = 0, .y0 = 0, .x1 = 10, .y1 = 5 }, .none);
    const gi = try m.addGuide(0, .{ .x = 3, .y = 4 }, 30);
    try m.setGuide(0, gi, .{ .x = 3, .y = 4 }, 30, .angle);
    const p = try m.placePanel("Panel 1", .{ .w = model.measure.mm(60), .h = model.measure.mm(0.1 + 0.2) }, .{ .x = 5, .y = 5 });
    const fig_segs = [_]@import("graven_geom").Segment{
        .{ .line = .{ .{ .x = 0, .y = 0 }, .{ .x = 4, .y = 0 } } },
        .{ .conic = .{ .p = .{ .{ .x = 4, .y = 0 }, .{ .x = 4, .y = 4 }, .{ .x = 0, .y = 4 } }, .w = 0.7071067811865476 } },
    };
    const fi = try m.addFigure("Logo", &.{.{
        .subpaths = &.{.{ .segments = &fig_segs, .closed = false }},
        .fill = .{ .r = 10, .g = 20, .b = 30 },
        .stroke = .{ .color = .{ .r = 0, .g = 0, .b = 0 }, .width = measure.mm(0.3), .cap = .round, .join = .bevel },
    }}, "logo.svg");
    // A sketch dimension placed off its geometry (its placement is saved).
    const ski = try m.addShapeSketch(.rectangle);
    const dim_c: u32 = @intCast(m.sketches.items[ski].sketch.constraints.items.len - 1);
    _ = try m.editSketch(ski, .{ .place = .{ .c = dim_c, .place = .{ .offset = -12.5, .text = 3, .outside = true, .angle = 0.5 } } });
    // Its rectangle made an object: the group is saved by its members.
    const sk0 = &m.sketches.items[ski].sketch;
    var members: std.ArrayList(u32) = .empty;
    defer members.deinit(gpa);
    for (sk0.geometry.items, 0..) |g, gi_| if (!g.reference) try members.append(gpa, @intCast(gi_));
    const obj = try sk0.makeGroup(m.arena.allocator(), members.items, &.{}, .regular_polygon, true);
    try sk0.groups.setProp(m.arena.allocator(), obj, "sides", 4);
    const inside = sk0.groups.list.items[obj].constraints.items.len;
    try testing.expect(inside > 0 and inside < sk0.constraints.items.len);
    _ = try m.giveIds(); // as history gives them after each action
    try m.syncGeometry();

    const bytes = try encode(gpa, &m);
    defer gpa.free(bytes);
    var back = try decode(gpa, bytes);
    defer back.deinit();
    // Read back, it writes the very same bytes: every value bit for bit.
    const again = try encode(gpa, &back);
    defer gpa.free(again);
    try testing.expectEqualSlices(u8, bytes, again);
    // And it is the same document.
    try testing.expectEqual(.inch, back.units);
    try testing.expectEqualStrings("V = \\frac{1}{2}", back.flowItems(c, r)[1].what.run.content);
    try testing.expect(back.flowItems(c, r)[1].what.run.equation);
    try testing.expectEqualStrings("Libertinus Math", back.textStyle(style).face("math").?.family);
    try testing.expectEqual(1.2, back.textStyle(style).rules.items[0].value.number);
    try testing.expectEqual(0.1 + 0.2, back.panels.items[p].hMm());
    try testing.expectEqual(2, back.spaces.items.len);
    try testing.expectEqual(1, back.spaces.items[0].views.items.len);
    try testing.expectEqualStrings("\x89PNG...", back.spaces.items[0].images.items[0].data);
    try testing.expectEqual(30, measure.degOf(back.spaces.items[0].guides.items[0].angle));
    try testing.expectEqual(model.GuideLock.angle, back.spaces.items[0].guides.items[0].lock);
    const fb = back.figures.items[fi].*;
    try testing.expectEqualStrings("Logo", m.nameOf(fb));
    try testing.expectEqual(0.7071067811865476, fb.paths[0].subpaths[0].segments[1].conic.w);
    try testing.expectEqual(.round, fb.paths[0].stroke.?.cap);
    try testing.expectEqual(30, fb.paths[0].fill.?.b);
    const pl = back.sketches.items[ski].sketch.constraints.items[dim_c].place;
    try testing.expectEqual(-12.5, pl.offset);
    try testing.expectEqual(3, pl.text);
    try testing.expect(pl.outside);
    try testing.expectEqual(@as(?f64, 0.5), pl.angle);
    const gb = &back.sketches.items[ski].sketch.groups.list.items[obj];
    try testing.expect(gb.sealed);
    try testing.expectEqual(@as(?f64, 4), gb.prop("sides"));
    try testing.expectEqualSlices(u32, members.items, gb.geometry.items);
    try testing.expectEqual(inside, gb.constraints.items.len);
    // It goes on being edited like any model.
    try back.insertRun(c, r, 0, .{ .style = back.refFor(model.TextStyle, style), .content = "more" });
}

test "a damaged file is refused, and unknown blocks are skipped" {
    const gpa = testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const bytes = try encode(gpa, &m);
    defer gpa.free(bytes);
    // One flipped bit: the checksum catches it.
    const bad = try gpa.dupe(u8, bytes);
    defer gpa.free(bad);
    bad[bad.len / 2] ^= 0x10;
    try testing.expectError(error.BadChecksum, decode(gpa, bad));
    // Cut short.
    try testing.expectError(error.Truncated, decode(gpa, bytes[0 .. bytes.len - 3]));
    // Not a native file.
    try testing.expectError(error.BadFile, decode(gpa, "PNG and such"));
    // A block of a type this reader does not know, before the model: skipped.
    var w: std.ArrayList(u8) = .empty;
    defer w.deinit(gpa);
    try w.appendSlice(gpa, magic);
    try appendBlock(gpa, &w, "XTRA".*, 3, "from a newer Graven");
    try w.appendSlice(gpa, bytes[magic.len..]);
    var back = try decode(gpa, w.items);
    back.deinit();
}

test "a model dumps as JSON, entry by entry" {
    const gpa = testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    const c: model.Parent = .{ .space = try m.startCanvas(.mm) };
    const style = try m.addStyle("Body", .{ .cap_height = 3 });
    const r = try m.addTracks(c, .{ .name = "text", .origin = .{ .x = 1.5, .y = 2 }, .style = style, .count = 1, .length = 40, .pitch = 5 });
    try m.insertRun(c, r, 0, .{ .style = m.refFor(model.TextStyle, style), .content = "Hello \"you\"" });
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try dumpModel(gpa, &out.writer, &m);
    const text = out.written();
    try testing.expect(std.mem.indexOf(u8, text, "\"Hello \\\"you\\\"\"") != null);
    try testing.expect(std.mem.indexOf(u8, text, "arena") == null);
}

test "a library object reads back with its type, parameters and their IDs" {
    const gpa = testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Plate");
    const lib = model.sketch_.library;
    const g = try m.editSketch(si, .{ .round_rect = .{ .variant = .centre, .b = .{ .x0 = -20, .y0 = -10, .x1 = 20, .y1 = 10 } } });
    const sk = &m.sketches.items[si].sketch;
    const obj = sk.geometry.items[g].group;
    const w = (try lib.object(sk, obj)).paramNamed("w").?.id;
    _ = try m.editSketch(si, .{ .param_apply = .{ .object = obj, .param = w, .value = 55 } });
    const bytes = try encode(gpa, &m);
    defer gpa.free(bytes);
    var back = try decode(gpa, bytes);
    defer back.deinit();
    const sk2 = &back.sketches.items[si].sketch;
    const o2 = try lib.object(sk2, obj);
    try testing.expectEqualStrings(lib.round_rect, o2.typeName());
    try testing.expectEqual(@as(usize, 3), o2.paramList().len);
    try testing.expectEqual(w, o2.paramNamed("w").?.id);
    try testing.expectApproxEqAbs(55, try lib.value(sk2, obj, w), 1e-6);
    try testing.expect(o2.sealed);
}

test "a symmetry reads back linked: a copy dragged drags its original" {
    const gpa = testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const si = try m.addSketchSpace("Flake");
    const g = try m.editSketch(si, .{ .segment = .{ .a = .{ .x = 5, .y = 1 }, .b = .{ .x = 9, .y = 3 } } });
    _ = try m.editSketch(si, .{ .symmetry = .{ .gs = &.{g}, .at = .{ .x = 0, .y = 0 }, .copies = 4, .mirrored = true } });
    const bytes = try encode(gpa, &m);
    defer gpa.free(bytes);
    var back = try decode(gpa, bytes);
    defer back.deinit();
    const sk = &back.sketches.items[si].sketch;
    const y = sk.symmetries.items[0];
    try testing.expectEqual(@as(usize, 7), y.images.items.len);
    const half = for (y.images.items) |im| {
        if (im.turn == 2 and !im.flip) break im.g;
    } else return error.TestUnexpectedResult;
    _ = try back.editSketch(si, .{ .drag = .{ .p = .{ .geom = half, .role = .end }, .to = .{ .x = -12, .y = -4 } } });
    const p = try sk.point(.{ .geom = g, .role = .end });
    try testing.expectApproxEqAbs(12, p.x, 1e-6);
    try testing.expectApproxEqAbs(4, p.y, 1e-6);
}

test {
    _ = file;
    _ = archive;
}

test "a length in a unit a newer Graven added reads as its size in mm" {
    const bytes = try encodeValue(std.testing.allocator, model.Length.File, .{ .mm = 201168, .value = 1, .unit = "furlong" });
    defer std.testing.allocator.free(bytes);
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const l = try decodeValue(arena.allocator(), model.Length, bytes);
    try std.testing.expectEqual(model.Length.ofMm(201168), l);
    const known = try encodeValue(std.testing.allocator, model.Length, .{ .mm = 25.4, .value = 1, .unit = model.typed_units.inch });
    defer std.testing.allocator.free(known);
    try std.testing.expectEqual(model.Length{ .mm = 25.4, .value = 1, .unit = model.typed_units.inch }, try decodeValue(arena.allocator(), model.Length, known));
}

test "a layer's look is kept on core and reads back" {
    const gpa = testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const li = try m.addLayer(0, "Guides");
    try m.setLayer(0, li, "Guides", .{ .visible = false, .locked = true, .opacity = 0.25, .blend = .screen, .output = .none });
    const bytes = try encode(gpa, &m);
    defer gpa.free(bytes);
    var back = try decode(gpa, bytes);
    defer back.deinit();
    const look = back.layerLook(0, li);
    try testing.expectEqual(model.LayerLook{ .visible = false, .locked = true, .opacity = 0.25, .blend = .screen, .output = .none }, look);
    try testing.expectEqualStrings("Guides", m.nameOf(back.spaces.items[0].layers.items[li]));
}

test "a flow's content is a core sequence of its items' IDs, kept across a save" {
    const gpa = testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    const c: model.Parent = .{ .space = try m.startCanvas(.mm) };
    const style = try m.addStyle("Label", .{ .cap_height = 3 });
    const key = try m.addPrototype("key", .{ .unit = 19.05 });
    const r = try m.addTracks(c, .{ .name = "keys", .origin = .{ .x = 10, .y = 50 }, .prototype = key, .count = 1, .length = 8, .pitch = 19.05 });
    _ = try m.insertTile(c, r, 0, key, 1);
    try m.insertRun(c, r, 1, .{ .style = m.refFor(model.TextStyle, style), .content = "x" });
    _ = try m.insertTile(c, r, 2, key, 1);
    try m.syncLogic();
    const f = m.trackFlow(c, r).?;
    try testing.expectEqual(f.items.items.len, f.content.s.len());
    for (f.items.items, 0..) |it, k| {
        try testing.expect(it.id != .none);
        try testing.expectEqual(it.id, f.content.s.at(@intCast(k)));
    }
    const bytes = try encode(gpa, &m);
    defer gpa.free(bytes);
    var back = try decode(gpa, bytes);
    defer back.deinit();
    const g = back.trackFlow(c, r).?;
    try testing.expectEqual(f.items.items.len, g.items.items.len);
    for (f.items.items, g.items.items) |a, b| try testing.expectEqual(a.id, b.id);
    try testing.expect(!back.upgraded);
}

test "names are kept on core (a core text store by ID), across a save" {
    const gpa = testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    const c: model.Parent = .{ .space = try m.startCanvas(.mm) };
    const style = try m.addStyle("Label", .{ .cap_height = 3 });
    const r = try m.addTracks(c, .{ .name = "Caption", .origin = .{ .x = 10, .y = 50 }, .style = style, .count = 1, .length = 8, .pitch = 5 });
    try m.syncLogic();
    const uid = m.regionsIn(c)[r].id;
    try testing.expectEqualStrings("Caption", m.logic.names.get(uid).?);
    // Renamed: the store follows after the action.
    try m.renameRegion(c, r, "Title");
    _ = try m.giveIds();
    try m.syncLogic();
    try testing.expectEqualStrings("Title", m.logic.names.get(uid).?);
    const bytes = try encode(gpa, &m);
    defer gpa.free(bytes);
    var back = try decode(gpa, bytes);
    defer back.deinit();
    try testing.expectEqualStrings("Title", m.nameOf(back.regionsIn(c)[r]));
    try testing.expectEqualStrings("Title", back.logic.names.get(uid).?);
    try testing.expect(!back.upgraded);
    // A style's name too (the document's own lists: styles, sketches …),
    // its field a mirror, made from the store on opening.
    const si = back.styles.items.len - 1;
    try testing.expectEqualStrings("Label", m.nameOf(back.styles.items[si]));
    try testing.expectEqualStrings("Label", back.logic.names.get(back.styles.items[si].id).?);
}

