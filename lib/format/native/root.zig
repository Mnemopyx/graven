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
pub const model_version: u16 = 7;
/// The oldest model version a reader must have for this one's files:
/// raised only by a change older readers would get wrong (they keep what
/// they do not know and write it back).
pub const reads_from_model_version: u16 = 7;

pub const Error = Allocator.Error || error{ BadFile, BadChecksum, Truncated, UnknownTag, NoModel, TooNew, TooOld, BadProgram, UnknownAction };

/// Archive entries as action programs (`program.zig`).
pub const program = @import("program.zig");

/// The version of the literal make actions (`make.document`,
/// `make.<list>`) entries are written as: their arguments are the
/// object's fields as this file's reflection writes them.
pub const make_version: u16 = 1;

fn crc(bytes: []const u8) u32 {
    return std.hash.crc.@"CRC-32/ISCSI".hash(bytes);
}

fn nameHash(name: []const u8) u32 {
    @setEvalBranchQuota(10_000);
    return std.hash.Fnv1a_32.hash(name);
}

// Writing --------------------------------------------------------------------

const Writer = struct {
    out: std.ArrayList(u8) = .empty,
    gpa: Allocator,

    fn bytes(w: *Writer, b: []const u8) Allocator.Error!void {
        try w.out.appendSlice(w.gpa, b);
    }

    fn int(w: *Writer, comptime T: type, v: T) Allocator.Error!void {
        // Its width in bytes, not its size in memory (a u24 takes four).
        var buf: [@divExact(@typeInfo(T).int.bits, 8)]u8 = undefined;
        std.mem.writeInt(T, &buf, v, .little);
        try w.bytes(&buf);
    }

    /// Room for a u32 length, filled by `endLength`.
    fn beginLength(w: *Writer) Allocator.Error!usize {
        const at = w.out.items.len;
        try w.int(u32, 0);
        return at;
    }

    fn endLength(w: *Writer, at: usize) void {
        const len: u32 = @intCast(w.out.items.len - at - 4);
        std.mem.writeInt(u32, w.out.items[at..][0..4], len, .little);
    }

    fn name(w: *Writer, s: []const u8) Allocator.Error!void {
        try w.int(u16, @intCast(s.len));
        try w.bytes(s);
    }

    fn value(w: *Writer, comptime T: type, v: T) Allocator.Error!void {
        switch (@typeInfo(T)) {
            .void => {},
            .bool => try w.int(u8, @intFromBool(v)),
            .int => |i| {
                if (T == usize or T == isize) {
                    try w.int(if (i.signedness == .signed) i64 else u64, v);
                } else {
                    const Bits = @Int(i.signedness, std.mem.alignForward(u16, i.bits, 8));
                    try w.int(Bits, v);
                }
            },
            .float => |f| {
                const U = @Int(.unsigned, f.bits);
                try w.int(U, @bitCast(v));
            },
            .@"enum" => |e| if (e.mode == .exhaustive) {
                try w.name(@tagName(v));
            } else {
                try w.value(e.tag_type, @intFromEnum(v));
            },
            .optional => |o| if (v) |x| {
                try w.int(u8, 1);
                try w.value(o.child, x);
            } else try w.int(u8, 0),
            .array => |arr| for (v) |x| try w.value(arr.child, x),
            .pointer => |p| {
                // A space's data in its object (`Model.adopt`): written as it.
                if (comptime p.size == .one and space_list.isObjectData(p.child)) return w.value(p.child, v.*);
                if (p.size != .slice) @compileError("only slices are written: " ++ @typeName(T));
                try w.int(u32, @intCast(v.len));
                if (p.child == u8) try w.bytes(v) else for (v) |x| try w.value(p.child, x);
            },
            .@"union" => |u| {
                if (u.tag_type == null) @compileError("only tagged unions are written: " ++ @typeName(T));
                try w.name(@tagName(v));
                const at = try w.beginLength();
                switch (v) {
                    inline else => |payload| try w.value(@TypeOf(payload), payload),
                }
                w.endLength(at);
            },
            .@"struct" => |s| {
                // A reference to an object of the Graven Object Model (a
                // cell's formula): the object written in its place, by
                // value (a copy of its own when read).
                if (comptime @hasDecl(T, "gom_ref_target")) {
                    const C = T.gom_ref_target;
                    // A reference to a list's item or a space: by the
                    // ID of what it refers to (none: 0), made a
                    // reference again on reading (`ref_model`).
                    if (comptime isItemRef(T)) return w.int(u128, @intFromEnum(model.refId(v)));
                    const part: ?C = if (v.get(space_list.registry())) |p| p.* else null;
                    return w.value(?C, part);
                }
                if (comptime isList(T) and !hasFile(T)) return w.value(@TypeOf(v.items), v.items);
                // A type whose memory is not plain data (a tree, a map)
                // says what it is written as (`File`), made by `toFile`.
                if (comptime hasFile(T)) {
                    var scratch: std.heap.ArenaAllocator = .init(w.gpa);
                    defer scratch.deinit();
                    return w.value(T.File, try v.toFile(scratch.allocator()));
                }
                // A type whose values carry what is made again on reading
                // (a cache, derived geometry) says what of it is written:
                // `_saved` (the owner, 2026-12-04: no cache in files).
                if (comptime @hasDecl(T, "_saved")) {
                    const kept: T = v._saved();
                    return w.valueFields(T, s, kept);
                }
                return w.valueFields(T, s, v);
            },
            else => @compileError("cannot write " ++ @typeName(T)),
        }
    }

    /// Fields a newer Graven wrote that this one kept unread: as read.
    fn keptFields(w: *Writer, kept: []const model.KeptField) Allocator.Error!void {
        for (kept) |f| {
            try w.int(u32, f.hash);
            try w.int(u32, @intCast(f.bytes.len));
            try w.bytes(f.bytes);
        }
    }

    fn valueFields(w: *Writer, comptime T: type, comptime s: std.builtin.Type.Struct, v: T) Allocator.Error!void {
        {
            {
                var n: u32 = 0;
                inline for (s.field_names) |fname| {
                    if (comptime !skipped(T, fname) and !readOnly(T, fname)) n += 1;
                }
                const kept: []const model.KeptField = if (comptime @hasField(T, "unknown_fields")) v.unknown_fields else &.{};
                try w.int(u32, n + @as(u32, @intCast(kept.len)));
                inline for (s.field_names, s.field_types) |fname, ftype| {
                    if (comptime !(skipped(T, fname) or readOnly(T, fname))) {
                        try w.int(u32, comptime nameHash(fname));
                        const at = try w.beginLength();
                        try w.value(ftype, @field(v, fname));
                        w.endLength(at);
                    }
                }
                try w.keptFields(kept);
            }
        }
    }
};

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
    // Fields a newer Graven wrote: written back by `valueFields` as they
    // were read, never as a field of their own.
    if (comptime std.mem.eql(u8, field, "unknown_fields")) return true;
    if (T == model.Model) {
        @setEvalBranchQuota(100_000);
        inline for (.{ "arena", "revision", "sheet_react", "sheet_hold", "upgraded", "kept_parts", "space_list" }) |n| if (std.mem.eql(u8, field, n)) return true;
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

/// Appends a block of type `kind` holding `payload`.
fn block(w: *Writer, kind: [4]u8, version: u16, payload: []const u8) Allocator.Error!void {
    const start = w.out.items.len;
    try w.bytes(&kind);
    try w.int(u16, version);
    try w.int(u16, 0);
    try w.int(u64, payload.len);
    try w.bytes(payload);
    try w.int(u32, crc(w.out.items[start..]));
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
    var body: Writer = .{ .gpa = gpa };
    defer body.out.deinit(gpa);
    try body.int(u32, @intCast(parts.len));
    for (parts) |p| {
        try body.value([]const u8, p.kind);
        try body.value(?u128, p.id);
        try body.value([]const u8, p.bytes);
    }
    var w: Writer = .{ .gpa = gpa };
    errdefer w.out.deinit(gpa);
    try w.bytes(magic);
    try block(&w, parts_block, model_version, body.out.items);
    return w.out.toOwnedSlice(gpa);
}

/// A block of a model's archive entries (`encode`).
pub const parts_block = "PRTS".*;

fn decodePartsBlock(gpa: Allocator, b: Block) Error!model.Model {
    if (b.version > model_version) return error.TooNew;
    if (b.version < model_version) return error.TooOld;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var r: Reader = .{ .in = b.payload, .a = arena.allocator() };
    const n = try r.value(u32);
    const parts = try arena.allocator().alloc(PartIn, n);
    for (parts) |*p| p.* = .{ .kind = try r.value([]const u8), .id = try r.value(?u128), .bytes = try r.value([]const u8) };
    if (r.i != b.payload.len) return error.BadFile;
    return decodeParts(gpa, parts);
}

/// The model references to list items and spaces are made in when read
/// (they are written by ID: an op's arguments, a copied value); set by
/// whoever reads such a value (`history`). None: read as none (an op
/// decoded again later against its model).
pub threadlocal var ref_model: ?*const model.Model = null;

/// Whether `T` is a reference to a list's item or a space (written by ID).
fn isItemRef(comptime T: type) bool {
    if (!@hasDecl(T, "gom_ref_target")) return false;
    const C = T.gom_ref_target;
    if (@hasDecl(C, "Data")) return space_list.ItemClassOf(C.Data) != null;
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

/// Any value the codec writes (a model, an op's arguments), as bytes in
/// the same encoding, allocated from `gpa`.
pub fn encodeValue(gpa: Allocator, comptime T: type, v: T) Allocator.Error![]u8 {
    var w: Writer = .{ .gpa = gpa };
    errdefer w.out.deinit(gpa);
    try w.value(T, v);
    return w.out.toOwnedSlice(gpa);
}

/// A value read from `encodeValue`'s bytes, its strings and lists
/// allocated from `a` (an arena suits).
pub fn decodeValue(a: Allocator, comptime T: type, bytes: []const u8) Error!T {
    var r: Reader = .{ .in = bytes, .a = a };
    const v = try r.value(T);
    if (r.i != bytes.len) return error.BadFile;
    return v;
}

// Reading --------------------------------------------------------------------

const Reader = struct {
    in: []const u8,
    i: usize = 0,
    a: Allocator,

    fn take(r: *Reader, n: usize) Error![]const u8 {
        if (r.in.len - r.i < n) return error.Truncated;
        defer r.i += n;
        return r.in[r.i..][0..n];
    }

    fn int(r: *Reader, comptime T: type) Error!T {
        const n = @divExact(@typeInfo(T).int.bits, 8);
        return std.mem.readInt(T, (try r.take(n))[0..n], .little);
    }

    fn name(r: *Reader) Error![]const u8 {
        return r.take(try r.int(u16));
    }

    fn value(r: *Reader, comptime T: type) Error!T {
        switch (@typeInfo(T)) {
            .void => return {},
            .bool => return (try r.int(u8)) != 0,
            .int => |i| {
                if (T == usize or T == isize) {
                    const v = try r.int(if (i.signedness == .signed) i64 else u64);
                    return std.math.cast(T, v) orelse error.BadFile;
                }
                const Bits = @Int(i.signedness, std.mem.alignForward(u16, i.bits, 8));
                return std.math.cast(T, try r.int(Bits)) orelse error.BadFile;
            },
            .float => |f| {
                const U = @Int(.unsigned, f.bits);
                return @bitCast(try r.int(U));
            },
            .@"enum" => |e| if (e.mode == .exhaustive) {
                const n = try r.name();
                inline for (e.field_names, e.field_values) |fname, fvalue| {
                    if (std.mem.eql(u8, n, fname)) return @enumFromInt(fvalue);
                }
                return error.UnknownTag;
            } else {
                return @enumFromInt(try r.value(e.tag_type));
            },
            .optional => |o| return if ((try r.int(u8)) != 0) try r.value(o.child) else null,
            .array => |arr| {
                var out: T = undefined;
                for (&out) |*x| x.* = try r.value(arr.child);
                return out;
            },
            .pointer => |p| {
                // A space's data: read into a new object of its kind.
                if (comptime p.size == .one and space_list.isObjectData(p.child)) {
                    const v = try r.value(p.child);
                    return space_list.newObjectData(p.child, r.a, v);
                }
                if (p.size != .slice) @compileError("only slices are read: " ++ @typeName(T));
                const n = try r.int(u32);
                if (p.child == u8) {
                    const src = try r.take(n);
                    const out = try r.a.alloc(u8, n);
                    @memcpy(out, src);
                    return out;
                }
                // A count larger than what is left cannot be right.
                if (n > r.in.len - r.i) return error.Truncated;
                const out = try r.a.alloc(p.child, n);
                for (out) |*x| x.* = try r.value(p.child);
                return out;
            },
            .@"union" => |u| {
                const n = try r.name();
                const len = try r.int(u32);
                const end = r.i + len;
                if (end > r.in.len) return error.Truncated;
                inline for (u.field_names, u.field_types) |fname, ftype| {
                    if (std.mem.eql(u8, n, fname)) {
                        const payload = try r.value(ftype);
                        if (r.i != end) return error.BadFile;
                        return @unionInit(T, fname, payload);
                    }
                }
                return error.UnknownTag;
            },
            .@"struct" => |s| {
                if (comptime @hasDecl(T, "gom_ref_target")) {
                    const C = T.gom_ref_target;
                    if (comptime isItemRef(T)) {
                        const id: model.ObjectId = @enumFromInt(try r.int(u128));
                        if (id == .none) return .{};
                        const mm = ref_model orelse return .{}; // decoded again against a model (`history.applyEntry`)
                        const ref = mm.refFor(space_list.DataOfRef(T), id);
                        return if (ref.obj() == null) error.BadFile else ref;
                    }
                    const part = try r.value(?C) orelse return .{};
                    const reg = space_list.registry();
                    const h = reg.create(r.a, reg.idOf(C) orelse return error.BadFile) catch |e| switch (e) {
                        error.OutOfMemory => return error.OutOfMemory,
                        else => return error.BadFile,
                    };
                    reg.partAs(C, h).?.* = part;
                    return .of(h);
                }
                if (comptime hasFile(T)) return T.fromFile(try r.value(T.File), r.a) catch |e| switch (e) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => return error.BadFile,
                };
                if (comptime isList(T)) {
                    const Item = @typeInfo(@FieldType(T, "items")).pointer.child;
                    const items = try r.value([]Item);
                    var list: T = .empty;
                    list.items = items;
                    list.capacity = items.len;
                    return list;
                }
                var out: T = defaultOf(T);
                var kept: std.ArrayList(model.KeptField) = .empty;
                var unknown_tag = false;
                const n = try r.int(u32);
                for (0..n) |_| {
                    const h = try r.int(u32);
                    const len = try r.int(u32);
                    const end = r.i + len;
                    if (end > r.in.len) return error.Truncated;
                    var known = false;
                    inline for (s.field_names, s.field_types) |fname, ftype| {
                        if (comptime !skipped(T, fname)) if (h == (comptime nameHash(fileName(T, fname)))) {
                            // A length or angle written before it kept its
                            // unit (a bare f64, 8 bytes): millimetres or
                            // degrees, what Graven stored then (gom4z's
                            // units, Mnemopyx 2026-12-20).
                            const bare = comptime bareMeasure(ftype);
                            const bare_opt = comptime if (@typeInfo(ftype) == .optional) bareMeasure(@typeInfo(ftype).optional.child) else null;
                            if (bare != null and len == 8) {
                                if (comptime bare) |unit| @field(out, fname) = .{ .v = try r.value(f64), .unit = unit };
                            } else if (bare_opt != null and len == 9) {
                                if (comptime bare_opt) |unit| @field(out, fname) = if ((try r.int(u8)) != 0) .{ .v = try r.value(f64), .unit = unit } else null;
                            } else
                            // A tag a newer Graven added (a unit, say):
                            // the field keeps its default where the type
                            // says how to stand in for it.
                            if (r.value(ftype)) |v| {
                                @field(out, fname) = v;
                                if (r.i != end) return error.BadFile;
                            } else |e| {
                                if (!(@hasDecl(T, "onUnknownTag") and e == error.UnknownTag)) return e;
                                unknown_tag = true;
                            }
                            known = true;
                        };
                    }
                    // A field this reader does not know: kept to be
                    // written back where the type keeps them (a newer
                    // Graven's), else skipped.
                    if (!known and @hasField(T, "unknown_fields")) try kept.append(r.a, .{ .hash = h, .bytes = try r.a.dupe(u8, r.in[r.i..end]) });
                    r.i = end;
                }
                if (comptime @hasField(T, "unknown_fields")) out.unknown_fields = kept.items;
                if (comptime @hasDecl(T, "onUnknownTag")) if (unknown_tag) out.onUnknownTag();
                return out;
            },
            else => @compileError("cannot read " ++ @typeName(T)),
        }
    }
};

/// The unit a measure field (gom4z's `units.Measure`) written as a bare
/// number was in: lengths in mm, angles in degrees; null for any other
/// type.
fn bareMeasure(comptime T: type) ?gom_units.Unit {
    if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "interface") or @TypeOf(T.interface) != gom_units.Iface) return null;
    return switch (T.interface) {
        .length => gom_units.mm,
        .angle => gom_units.deg,
        else => null,
    };
}

/// What a field the file lacks takes: its default, else zero, false, the
/// first tag, null or empty.
fn defaultOf(comptime T: type) T {
    switch (@typeInfo(T)) {
        .void => return {},
        .bool => return false,
        .int, .float => return 0,
        .@"enum" => |e| return if (e.mode == .exhaustive) @enumFromInt(e.field_values[0]) else @enumFromInt(0),
        .optional => return null,
        .array => |arr| return @splat(defaultOf(arr.child)),
        .pointer => return &.{},
        .@"union" => |u| return @unionInit(T, u.field_names[0], defaultOf(u.field_types[0])),
        .@"struct" => |s| {
            if (comptime isList(T)) return .empty;
            if (comptime hasFile(T)) return .{};
            var out: T = undefined;
            inline for (s.field_names, s.field_types, s.field_attrs) |fname, ftype, fattrs| {
                if (comptime fattrs.defaultValue(ftype)) |d| {
                    @field(out, fname) = d;
                } else if (comptime skipped(T, fname)) {
                    // Set by the caller.
                } else {
                    @field(out, fname) = defaultOf(ftype);
                }
            }
            return out;
        },
        else => @compileError("no default for " ++ @typeName(T)),
    }
}

/// Reads a native file into a new model, its strings and lists in the
/// model's own arena.
/// One block of a native file, read and checked.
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
    var w: Writer = .{ .gpa = gpa, .out = out.* };
    defer out.* = w.out;
    try block(&w, kind, version, payload);
}

/// The CRC-32C files use.
pub fn checksum(bytes: []const u8) u32 {
    return crc(bytes);
}

/// The model held in a model block's payload, in a new model's arena.
/// Only the current version is read: no step converts an older file's
/// model (the owner, 2026-12-11; told first whenever one would be
/// needed).
pub fn decodeModelBlock(gpa: Allocator, b: Block) Error!model.Model {
    if (b.version > model_version) return error.TooNew;
    if (b.version < model_version) return error.TooOld;
    var m: model.Model = .init(gpa);
    errdefer m.deinit();
    var r: Reader = .{ .in = b.payload, .a = m.arena.allocator() };
    const read = try r.value(model.Model);
    const arena = m.arena;
    m = read;
    m.arena = arena;
    try finishDecoded(&m);
    return m;
}

/// What a model read from a file needs before use: what files do not
/// hold made again, older files' tables brought up to date.
fn finishDecoded(m: *model.Model) Error!void {
    m.revision = 0;
    // What is not written (`_saved`) made again: sketches', arrays'
    // and panels' groups' member lists, from their members; sketch
    // panels' ink.
    for (m.sketches.items) |it| {
        try it.sketch.rebuildGroups(m.arena.allocator());
        if (it.accepted) |*acc| try acc.rebuildGroups(m.arena.allocator());
    }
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
        _ = try m.adopt("generators", .{ .id = m.newId(), .sheet = m.refFor(model.LegendSheet, sh.id), .build = b });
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
    // Sheets' formulas: their texts as saved are as printed from their
    // programs (`Cell.kept`).
    for (m.sheets.items) |sh| {
        var it = sh.cells.content.valueIterator();
        while (it.next()) |c| {
            if (c.formula()) |f| if (f.code.len > 0) {
                f.printed = f.source;
            };
        }
    }
    for (m.bindings.items) |b| if (b.formula.code.len > 0) {
        b.formula.printed = b.formula.source;
    };
    // Tiles' own content in one form (`Model.normalTileFlows`).
    m.normalTileFlows();
    m.rebuildConstructionGroups() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {},
    };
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
fn topList(comptime fname: []const u8) bool {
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
        // Then their nested objects, each saved in its item's entry.
        var nested: std.ArrayList(Nested) = .empty;
        defer nested.deinit(a);
        try nestedObjects(a, m, &nested);
        for (nested.items) |x| {
            try outside.putWithin(a, x.obj, n, x.root);
            n += 1;
        }
        for (aliases) |al| if (outside.at.get(al.copy)) |k| try outside.put(a, al.original, k);
    }
    inline for (s.field_names) |fname| {
        if (comptime !topList(fname)) continue;
        const Item = ListItem(fname);
        for (@field(m.*, fname).items, 0..) |item_, i| {
            const item = itemValue(fname, item_);
            const id: ?u128 = if (comptime @hasField(Item, "id") and @typeInfo(@FieldType(Item, "id")) == .@"enum") @as(u128, @intFromEnum(item.id)) else null;
            // A space: its object as a gom4z tree (20 Dec).
            const bytes = if (comptime model.Model.adopted(fname)) try space_list.writeObject(a, space_list.objectOfData(ListItem(fname), item_), &types, &outside) else blk: {
                var iw: Writer = .{ .gpa = a };
                try iw.value(Item, item);
                break :blk try makeProgram(a, "make." ++ fname, iw.out.items);
            };
            try out.append(a, .{
                .name = try std.fmt.allocPrint(a, "{s}/{d:0>4}", .{ fname, i + 1 }),
                .kind = fname,
                .id = id,
                .bytes = bytes,
            });
        }
    }
    // The document's own fields as its object (20 Dec), then the table.
    try out.insert(a, 0, .{ .name = try a.dupe(u8, "document"), .kind = "document", .bytes = try space_list.writeDocument(a, m.rootFields(), &types, &outside) });
    try out.insert(a, 0, .{ .name = try a.dupe(u8, "types"), .kind = "types", .bytes = try space_list.writeTypes(a, &types) });
    // Entries of kinds this Graven does not know (a newer one's), as read.
    for (m.kept_parts, 0..) |k, i| try out.append(a, .{
        .name = try std.fmt.allocPrint(a, "kept/{d:0>4}", .{i + 1}),
        .kind = k.kind,
        .id = k.id,
        .bytes = try a.dupe(u8, k.bytes),
    });
    return out.toOwnedSlice(a);
}

/// An entry's program of one literal make action, `op`, carrying `fields`.
fn makeProgram(a: Allocator, comptime op: []const u8, fields: []const u8) Allocator.Error![]u8 {
    return program.write(a, &.{.{ .name = program.nameHash(op), .version = make_version, .args = fields }});
}

// Sheets as programs (stage 2, 2026-12-16) --------------------------------------
//
// A sheet's entry: `sheet.make`, the sheet with its cells left out (its
// grid, formats, merges, style, kept ranges, facets); then its cells'
// table as the core table's own fewest actions (`Actions(Table).program`:
// its rows, its columns, each content placed), each `sheet.table`,
// written by `core.codec`; then each content's cell, `sheet.cell` (its
// ID and the cell), in reading order.

const SheetTableActions = core.table.Actions(sheet_model_.Cells.Table);
pub const sheet_version: u16 = 1;

fn sheetProgram(a: Allocator, sh: sheet_model_.LegendSheet) Allocator.Error![]u8 {
    var acts: std.ArrayList(program.Action) = .empty;
    var shell = sh;
    shell.cells = .{};
    var w: Writer = .{ .gpa = a };
    try w.value(sheet_model_.LegendSheet, shell);
    try acts.append(a, .{ .name = program.nameHash("sheet.make"), .version = sheet_version, .args = w.out.items });
    var table: std.ArrayList(SheetTableActions.Action) = .empty;
    try SheetTableActions.program(&sh.cells.table, a, &table);
    for (table.items) |act| {
        var b: std.ArrayList(u8) = .empty;
        try core.codec.encode(SheetTableActions.Action, act, a, &b);
        try acts.append(a, .{ .name = program.nameHash("sheet.table"), .version = sheet_version, .args = b.items });
    }
    for (table.items) |act| switch (act) {
        .place => |x| {
            var cw: Writer = .{ .gpa = a };
            try cw.value(core.Id, x.content);
            try cw.value(sheet_model_.Cell, sh.cells.content.get(x.content).?);
            try acts.append(a, .{ .name = program.nameHash("sheet.cell"), .version = sheet_version, .args = cw.out.items });
        },
        else => {},
    };
    return program.write(a, acts.items);
}

/// Runs a sheet's action on `m`; false when `act` is not one.
fn runSheetAction(m: *model.Model, act: program.Action) Error!bool {
    const al = m.arena.allocator();
    if (act.name == program.nameHash("sheet.make")) {
        try program.checkVersion(act.version, sheet_version);
        _ = try m.adopt("sheets", try decodeValue(al, sheet_model_.LegendSheet, act.args));
    } else if (act.name == program.nameHash("sheet.table")) {
        try program.checkVersion(act.version, sheet_version);
        if (m.sheets.items.len == 0) return error.BadProgram;
        var r: core.codec.Reader = .{ .s = act.args };
        const t = core.codec.decode(SheetTableActions.Action, al, &r) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadRecord => return error.BadProgram,
        };
        if (!r.done()) return error.BadProgram;
        const sh = m.sheets.items[m.sheets.items.len - 1];
        SheetTableActions.apply(&sh.cells.table, al, t, al, null) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.BadProgram,
        };
    } else if (act.name == program.nameHash("sheet.cell")) {
        try program.checkVersion(act.version, sheet_version);
        if (m.sheets.items.len == 0) return error.BadProgram;
        var r: Reader = .{ .in = act.args, .a = al };
        const id = try r.value(core.Id);
        const cell = try r.value(sheet_model_.Cell);
        if (r.i != act.args.len) return error.BadProgram;
        const sh = m.sheets.items[m.sheets.items.len - 1];
        if (sh.cells.table.cellOf(id) == null) return error.BadProgram;
        try sh.cells.content.put(al, id, cell);
    } else return false;
    return true;
}

/// A part to read back: its kind and its bytes.
pub const PartIn = struct { kind: []const u8, id: ?u128 = null, bytes: []const u8 };

/// A model from its parts (`encodeParts`'), in order, the document first;
/// in a new model's arena. A part of a kind this reader does not know is
/// skipped.
pub fn decodeParts(gpa: Allocator, parts: []const PartIn) Error!model.Model {
    // The document's entry first, after the type table (20 Dec on).
    const doc_part = for (parts) |p| {
        if (!std.mem.eql(u8, p.kind, "types")) break p;
    } else return error.NoModel;
    if (!std.mem.eql(u8, doc_part.kind, "document")) return error.NoModel;
    var m: model.Model = .init(gpa);
    errdefer m.deinit();
    var made_document = false;
    // Every entry's program run in order: the document's first.
    var kept: std.ArrayList(model.KeptPart) = .empty;
    var types: ?space_list.Types = null;
    defer if (types) |*t| t.deinit();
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
            continue;
        }
        // A space as a gom4z tree (20 Dec on).
        if (space_list.isObject(p.bytes)) {
            const tree = space_list.readObject(m.arena.allocator(), p.bytes, if (types) |*t| t else null, &later) catch |e| return if (e == error.OutOfMemory) error.OutOfMemory else error.BadFile;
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
                made_document = true;
                continue;
            }
            if (!made_document) return error.NoModel;
            try m.adoptObject(h);
            try numbered.append(gpa, h);
            continue;
        }
        var it = try program.iterate(p.bytes);
        var first = true;
        while (try it.next()) |act| : (first = false) {
            runAction(&m, act, &made_document) catch |e| switch (e) {
                // An entry a newer Graven wrote, of a kind this one does
                // not know (its first action unknown): kept whole and
                // written back (docs/data-model.md, Compatibility).
                error.UnknownAction => if (first and made_document) {
                    try kept.append(m.arena.allocator(), .{ .kind = try m.arena.allocator().dupe(u8, p.kind), .id = p.id, .bytes = try m.arena.allocator().dupe(u8, p.bytes) });
                    break;
                } else return e,
                else => return e,
            };
        }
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

/// Runs one action of an entry's program on `m`. Stage 1 knows the
/// literal make actions; an action this reader does not know is refused.
fn runAction(m: *model.Model, act: program.Action, made_document: *bool) Error!void {
    const s = @typeInfo(model.Model).@"struct";
    if (act.name == program.nameHash("make.document")) {
        try program.checkVersion(act.version, make_version);
        if (made_document.*) return error.BadProgram;
        var r: Reader = .{ .in = act.args, .a = m.arena.allocator() };
        const read = try r.value(model.Model);
        if (r.i != act.args.len) return error.BadFile;
        const arena = m.arena;
        m.* = read;
        m.arena = arena;
        made_document.* = true;
        return;
    }
    if (made_document.* and try runSheetAction(m, act)) return;
    inline for (s.field_names) |fname| {
        if (comptime !topList(fname)) continue;
        if (comptime ListItem(fname) == sheet_model_.LegendSheet) continue;
        if (act.name == program.nameHash("make." ++ fname)) {
            try program.checkVersion(act.version, make_version);
            if (!made_document.*) return error.BadProgram;
            const item = try decodeValue(m.arena.allocator(), ListItem(fname), act.args);
            if (comptime model.Model.adopted(fname)) {
                _ = try m.adopt(fname, item);
            } else try @field(m.*, fname).append(m.arena.allocator(), item);
            return;
        }
    }
    return error.UnknownAction;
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
        if (std.mem.eql(u8, &b.kind, &model_block)) return decodeModelBlock(gpa, b);
    }
    return error.NoModel;
}

/// As `decode`, for a snapshot in an op log (`history`).
pub fn decodeSnapshot(gpa: Allocator, bytes: []const u8) Error!model.Model {
    return decode(gpa, bytes);
}

// Text dump --------------------------------------------------------------------

/// `v` as readable text, a field a line, nested by indentation: for reading
/// a document, and for comparing two versions of one (graven dump, as
/// git's text converter). Written by the same reflection as the format, so
/// it keeps step with the model. Not read back.
pub fn dump(w: *std.Io.Writer, comptime T: type, v: T) std.Io.Writer.Error!void {
    // A struct's fields start at the first line, not after a label.
    if (comptime @typeInfo(T) == .@"struct" and !isList(T) and !scalar(T)) {
        var first = true;
        inline for (@typeInfo(T).@"struct".field_names, @typeInfo(T).@"struct".field_types) |fname, ftype| {
            if (comptime skipped(T, fname) or readOnly(T, fname)) continue;
            if (!first) try w.writeByte('\n');
            first = false;
            try w.writeAll(fname);
            try w.writeByte(':');
            if (comptime scalar(ftype)) try w.writeByte(' ');
            try dumpValue(w, ftype, @field(v, fname), 2);
        }
    } else {
        try dumpValue(w, T, v, 0);
    }
    try w.writeByte('\n');
}

/// Whether a value of `T` is written on its field's own line.
fn scalar(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .void, .bool, .int, .float, .@"enum" => true,
        .optional => |o| scalar(o.child),
        .pointer => |p| p.child == u8,
        .array => |arr| arr.child == u8,
        .@"struct" => |st| !isList(T) and st.field_names.len == 0,
        else => false,
    };
}

fn newline(w: *std.Io.Writer, indent: usize) std.Io.Writer.Error!void {
    try w.writeByte('\n');
    try w.splatByteAll(' ', indent);
}

fn dumpBytes(w: *std.Io.Writer, b: []const u8) std.Io.Writer.Error!void {
    if (std.unicode.utf8ValidateSlice(b) and std.mem.indexOfScalar(u8, b, 0) == null) {
        try w.printStringEscaped(b);
    } else {
        try w.print("<{d} bytes>", .{b.len});
    }
}

fn dumpList(w: *std.Io.Writer, comptime T: type, items: []const T, indent: usize) std.Io.Writer.Error!void {
    if (items.len == 0) return w.writeAll(" []");
    for (items) |x| {
        try newline(w, indent);
        try w.writeByte('-');
        if (comptime scalar(T)) {
            try w.writeByte(' ');
            try dumpValue(w, T, x, indent + 2);
        } else {
            try dumpValue(w, T, x, indent + 2);
        }
    }
}

/// Writes `v`: a scalar after its label, anything else on the lines after
/// it at `indent`.
fn dumpValue(w: *std.Io.Writer, comptime T: type, v: T, indent: usize) std.Io.Writer.Error!void {
    @setEvalBranchQuota(100_000);
    switch (@typeInfo(T)) {
        .void => try w.writeAll("-"),
        .bool => try w.writeAll(if (v) "true" else "false"),
        .int => try w.print("{d}", .{v}),
        .float => try w.print("{d}", .{v}),
        .@"enum" => |e| if (e.mode == .exhaustive) try w.writeAll(@tagName(v)) else try w.print("{d}", .{@intFromEnum(v)}),
        .optional => |o| if (v) |x| {
            try dumpValue(w, o.child, x, indent);
        } else try w.writeAll(if (comptime scalar(o.child)) "none" else " none"),
        .array => |arr| if (arr.child == u8) {
            for (v) |b| try w.print("{x:0>2}", .{b});
        } else try dumpList(w, arr.child, &v, indent),
        .pointer => |p| if (p.size == .one) try dumpValue(w, p.child, v.*, indent) else if (p.child == u8) try dumpBytes(w, v) else try dumpList(w, p.child, v, indent),
        .@"union" => |u| {
            _ = u;
            switch (v) {
                inline else => |payload| {
                    const P = @TypeOf(payload);
                    if (comptime scalar(P)) {
                        try w.writeAll(" ");
                        try w.writeAll(@tagName(v));
                        if (P != void) {
                            try w.writeByte(' ');
                            try dumpValue(w, P, payload, indent);
                        }
                    } else {
                        try newline(w, indent);
                        try w.writeAll(@tagName(v));
                        try w.writeByte(':');
                        try dumpValue(w, P, payload, indent + 2);
                    }
                },
            }
        },
        .@"struct" => |st| {
            if (comptime isList(T)) return dumpList(w, @typeInfo(@TypeOf(v.items)).pointer.child, v.items, indent);
            // A reference: what class it refers to (its object is dumped
            // where it is held).
            if (comptime @hasDecl(T, "gom_ref_target")) return if (v.ptr == null) w.writeAll(" none") else w.print(" -> type {d}", .{@intFromEnum(v.type)});
            if (comptime hasFile(T)) {
                var scratch: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
                defer scratch.deinit();
                const f = v.toFile(scratch.allocator()) catch return error.WriteFailed;
                return dumpValue(w, T.File, f, indent);
            }
            if (st.field_names.len == 0) return w.writeAll("{}");
            inline for (st.field_names, st.field_types) |fname, ftype| {
                if (comptime skipped(T, fname)) continue;
                try newline(w, indent);
                try w.writeAll(fname);
                try w.writeByte(':');
                if (comptime scalar(ftype)) try w.writeByte(' ');
                try dumpValue(w, ftype, @field(v, fname), indent + 2);
            }
        },
        else => @compileError("cannot dump " ++ @typeName(T)),
    }
}

// Schema ---------------------------------------------------------------------

/// The model block's format as text (`schema`), checked in beside this
/// file and compared by a test, so a change to the saved model's types (a
/// field renamed, retyped or moved) shows as a diff to accept on purpose,
/// not as a side effect of a refactor. `zig build schema` writes it again.
pub const schema_file = "schema.txt";

pub const SchemaError = Allocator.Error || std.Io.Writer.Error;

/// The format of `T` as written: every named struct, union and enum it
/// holds, once each, in the order first met: a struct's written fields by
/// file name and type (fields kept only to read older files marked), a
/// union's tags and payloads, an enum's tags. A type declared in place (no
/// name of its own) is set out under the field that holds it.
pub fn schema(gpa: Allocator, w: *std.Io.Writer, comptime T: type) SchemaError!void {
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    defer seen.deinit(gpa);
    var s: Schema = .{ .gpa = gpa, .w = w, .seen = &seen };
    try w.print("model block version {d}\n\n", .{model_version});
    try s.section(T);
}

const Schema = struct {
    gpa: Allocator,
    w: *std.Io.Writer,
    seen: *std.StringHashMapUnmanaged(void),

    fn section(s: *Schema, comptime T: type) SchemaError!void {
        const name = comptime @typeName(T);
        if (s.seen.contains(name)) return;
        try s.seen.put(s.gpa, name, {});
        try s.w.print("{s}{s}\n", .{ name, comptime kindWord(T) });
        try s.body(T, 1);
        try s.w.writeByte('\n');
        try s.children(T);
    }

    fn line(s: *Schema, indent: usize) SchemaError!void {
        for (0..indent) |_| try s.w.writeAll("  ");
    }

    /// The lines of composite `T` at `indent`.
    fn body(s: *Schema, comptime T: type, indent: usize) SchemaError!void {
        switch (@typeInfo(T)) {
            .@"struct" => |st| {
                inline for (st.field_names, st.field_types) |fname, ftype| {
                    if (comptime skipped(T, fname)) continue;
                    try s.line(indent);
                    try s.w.print("{s}: {s}", .{ comptime fileName(T, fname), comptime desc(ftype) });
                    if (comptime readOnly(T, fname)) try s.w.print(" (read only: {s})", .{fname});
                    try s.w.writeByte('\n');
                    const B = comptime base(ftype);
                    if (comptime anonymous(B)) try s.body(B, indent + 1);
                }
            },
            .@"union" => |u| {
                inline for (u.field_names, u.field_types) |tag, ptype| {
                    try s.line(indent);
                    try s.w.print("| {s}: {s}\n", .{ tag, comptime desc(ptype) });
                    const B = comptime base(ptype);
                    if (comptime anonymous(B)) try s.body(B, indent + 1);
                }
            },
            .@"enum" => |e| {
                inline for (e.field_names) |tag| {
                    try s.line(indent);
                    try s.w.print("| {s}\n", .{tag});
                }
            },
            else => {},
        }
    }

    /// The named types `T` holds, each a section; through types declared
    /// in place.
    fn children(s: *Schema, comptime T: type) SchemaError!void {
        switch (@typeInfo(T)) {
            .@"struct" => |st| inline for (st.field_names, st.field_types) |fname, ftype| {
                if (comptime skipped(T, fname)) continue;
                try s.child(base(ftype));
            },
            .@"union" => |u| inline for (u.field_types) |ptype| try s.child(base(ptype)),
            else => {},
        }
    }

    fn child(s: *Schema, comptime B: type) SchemaError!void {
        if (comptime !composite(B)) return;
        if (comptime anonymous(B)) return s.children(B);
        return s.section(B);
    }
};

/// `T` without the optionals, arrays, slices and lists around it.
fn base(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .optional => |o| base(o.child),
        .array => |a| base(a.child),
        .pointer => |p| base(p.child),
        .@"struct" => if (isList(T)) base(@TypeOf(@as(T, undefined).items)) else if (hasFile(T)) base(T.File) else T,
        else => T,
    };
}

/// A struct, union or named-tag enum: set out in sections.
fn composite(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"struct" => !isList(T),
        .@"union" => true,
        .@"enum" => |e| e.mode == .exhaustive,
        else => false,
    };
}

/// Declared in place: Zig names it after its container with a number that
/// changes as code does, so it is set out where it is used.
fn anonymous(comptime T: type) bool {
    @setEvalBranchQuota(100_000);
    if (!composite(T)) return false;
    const n = @typeName(T);
    return std.mem.indexOf(u8, n, "__struct_") != null or std.mem.indexOf(u8, n, "__union_") != null or std.mem.indexOf(u8, n, "__enum_") != null;
}

fn kindWord(comptime T: type) []const u8 {
    return switch (@typeInfo(T)) {
        .@"struct" => " struct",
        .@"union" => " union",
        .@"enum" => " enum",
        else => "",
    };
}

/// `T` as written, in a word or two.
fn desc(comptime T: type) []const u8 {
    @setEvalBranchQuota(100_000);
    return switch (@typeInfo(T)) {
        .void => "void",
        .bool => "bool",
        .int => |i| if (T == usize) "u64" else if (T == isize) "i64" else std.fmt.comptimePrint("{s}{d}", .{ if (i.signedness == .signed) "i" else "u", std.mem.alignForward(u16, i.bits, 8) }),
        .float => |f| std.fmt.comptimePrint("f{d}", .{f.bits}),
        .@"enum" => |e| if (e.mode == .exhaustive) (if (anonymous(T)) "enum" else @typeName(T)) else "id " ++ desc(e.tag_type),
        .optional => |o| "?" ++ desc(o.child),
        .array => |a| std.fmt.comptimePrint("[{d}]", .{a.len}) ++ desc(a.child),
        .pointer => |p| if (p.child == u8) "bytes" else "[]" ++ desc(p.child),
        .@"struct" => if (isList(T)) "[]" ++ desc(base(T)) else if (hasFile(T)) desc(T.File) else if (anonymous(T)) "struct" else @typeName(T),
        .@"union" => if (anonymous(T)) "union" else @typeName(T),
        else => @typeName(T),
    };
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
    var w: Writer = .{ .gpa = gpa };
    defer w.out.deinit(gpa);
    try w.bytes(magic);
    try block(&w, "XTRA".*, 3, "from a newer Graven");
    try w.bytes(bytes[magic.len..]);
    var back = try decode(gpa, w.out.items);
    back.deinit();
}

test "fields a reader does not know are skipped, and fields a file lacks take their defaults" {
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const Old = struct { a: u32, gone: []const u8, b: f64 };
    const New = struct { b: f64, a: u32, added: u16 = 7, maybe: ?bool = null };
    var w: Writer = .{ .gpa = gpa };
    defer w.out.deinit(gpa);
    try w.value(Old, .{ .a = 5, .gone = "dropped", .b = 2.5 });
    var r: Reader = .{ .in = w.out.items, .a = arena.allocator() };
    const n = try r.value(New);
    try testing.expectEqual(5, n.a);
    try testing.expectEqual(2.5, n.b);
    try testing.expectEqual(7, n.added);
    try testing.expectEqual(null, n.maybe);
}

test "a model dumps as text, a field a line" {
    const gpa = testing.allocator;
    var m: model.Model = .init(gpa);
    defer m.deinit();
    const c: model.Parent = .{ .space = try m.startCanvas(.mm) };
    const style = try m.addStyle("Body", .{ .cap_height = 3 });
    const r = try m.addTracks(c, .{ .name = "text", .origin = .{ .x = 1.5, .y = 2 }, .style = style, .count = 1, .length = 40, .pitch = 5 });
    try m.insertRun(c, r, 0, .{ .style = m.refFor(model.TextStyle, style), .content = "Hello \"you\"" });
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try dump(&out.writer, model.Model, m);
    const text = out.written();
    try testing.expect(std.mem.indexOf(u8, text, "content: \"Hello \\\"you\\\"\"") != null);
    try testing.expect(std.mem.indexOf(u8, text, "units: mm") != null);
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
    try testing.expectEqual(@as(usize, 3), o2.params.items.len);
    try testing.expectEqual(w, o2.paramNamed("w").?.id);
    try testing.expectApproxEqAbs(55, try lib.value(sk2, obj, w), 1e-6);
    try testing.expect(o2.sealed);
}

test "the saved model's format matches schema.txt (zig build schema writes it again)" {
    const gpa = testing.allocator;
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try schema(gpa, &out.writer, model.Model);
    const want = @embedFile("schema.txt");
    if (!std.mem.eql(u8, want, out.written())) {
        std.debug.print("\nThe saved model's format changed. If that is meant, run `zig build schema` and commit lib/format/native/schema.txt with the change.\n", .{});
        return error.SchemaChanged;
    }
}


test {
    _ = file;
    _ = archive;
    _ = program;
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
