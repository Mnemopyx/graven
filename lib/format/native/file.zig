//! The native file's log (`graven_format_native.file`): the checkpoint, then
//! the history's op log in segments with trailers. Writing, appending,
//! reading metadata and opening; moved from `lib/layout/history.zig`
//! (the owner, 2026-12-11).

const std = @import("std");
const layout = @import("graven_layout");
const native = @import("root.zig");
const archive = @import("archive.zig");
const history = layout.history;
const model = layout.model;
const constrain = layout.constrain;
const Model = model.Model;
const History = history.History;
const Entry = history.Entry;
const Op = history.Op;
const Error = history.Error;
const Limits = history.Limits;
const Allocator = std.mem.Allocator;
const applyOnly = history.applyOnly;
const copyOp = history.copyOp;
const apply = history.apply;
const testing = std.testing;

// The document file ------------------------------------------------------------
//
// A document file is the checkpoint (a native file: magic and model block),
// then the op log in segments. Each segment is a block saying who wrote it
// (the app run's random ID, the device, the time, the tool's version) and
// where in the log its entries go: they replace the log from that entry on,
// so a segment written after an undo shortens the log as well as extending
// it. A trailer block follows each segment: its offset, length and
// checksum, the checksum of the trailer before it (so the segments form a
// chain), the log's length after it, whether it marks a save, and the
// writer's ID.
//
// A segment counts only once its trailer is intact: a torn tail, from a
// crash or a partial sync, is dropped and reported, and the rest opens.
// Segments after the last save are unsaved work (periodic appends, from a
// run that ended before saving); the one opening the file chooses to keep
// or discard them.
//
// Writing appends a segment while the file is as this history last left it
// and the checkpoint has not moved; otherwise it writes the whole file
// afresh. Neither moves the checkpoint (only the limits do), so undo
// reaches back past a save, after reopening too.

pub const segment_block = "OPSG".*;
pub const trailer_block = "TRLR".*;
/// The segments' and trailers' version: the only one read.
const segment_version: u16 = 3;

/// Who writes: one run of an app. A new run is a new writer, so a crashed
/// run's unsaved segments count as someone else's.
pub const Writer = struct {
    /// Random (version 4 UUID), fresh for each run.
    id: [16]u8,
    device: []const u8 = "",
    tool: []const u8 = "",
};

/// The tool and version segments record.
pub const tool_version = "Graven 0.1.0";

/// A writer ID from 16 random bytes: a version 4 UUID.
pub fn writerId(random: [16]u8) [16]u8 {
    var id = random;
    id[6] = (id[6] & 0x0f) | 0x40;
    id[8] = (id[8] & 0x3f) | 0x80;
    return id;
}

/// A segment's block.
pub const Segment = struct {
    writer: [16]u8 = @splat(0),
    device: []const u8 = "",
    /// When it was written, in seconds since 1970 (UTC).
    time: i64 = 0,
    tool: []const u8 = "",
    /// The log entry its entries start at; those from there on are
    /// replaced.
    first: u64 = 0,
    entries: []const Entry = &.{},
    /// The app's views of the document as they were when written (the
    /// app's own encoding; empty when it gave none). Opening takes the
    /// last intact segment's.
    views: []const u8 = &.{},
    /// The file is read-only: opened, it may be changed in memory, but it
    /// is never written over (no save, no autosave), only saved as another
    /// file. Opening takes the last intact segment's.
    read_only: bool = false,
    /// The file's title and description, for lists of files (the start
    /// screen's examples). Opening takes the last intact segment's.
    title: []const u8 = "",
    description: []const u8 = "",
};

/// A file's metadata, as its last intact segment holds it.
pub const Meta = struct {
    read_only: bool = false,
    title: []const u8 = "",
    description: []const u8 = "",
};

/// The metadata of the file `bytes` (`Meta`), read from its segments
/// alone: the model and the log are not decoded, so it is quick enough to
/// read for a list of files. Strings from `a`. Null when it is not a
/// Graven file.
pub fn readMeta(a: Allocator, bytes: []const u8) ?Meta {
    if (archive.isArchive(bytes)) {
        const m = archive.readMeta(a, bytes) orelse return null;
        return .{ .read_only = m.read_only, .title = m.title, .description = m.description };
    }
    if (bytes.len < native.magic.len or !std.mem.eql(u8, bytes[0..native.magic.len], native.magic)) return null;
    var i: usize = native.magic.len;
    var meta: Meta = .{};
    var pending: ?Meta = null;
    while (i < bytes.len) {
        const b = native.readBlock(bytes, i) catch break;
        if (std.mem.eql(u8, &b.kind, &segment_block)) {
            pending = if (b.version == segment_version) native.decodeValue(a, Meta, b.payload) catch null else null;
        } else if (std.mem.eql(u8, &b.kind, &trailer_block)) {
            if (pending) |p| meta = p;
            pending = null;
        }
        i = b.end;
    }
    return meta;
}

const Trailer = struct {
    segment_at: u64,
    segment_len: u64,
    segment_crc: u32,
    previous: u32,
    /// The log's length after this segment.
    log_len: u64,
    /// The log as it stands after this segment is the document as saved.
    saved: bool,
    writer: [16]u8 = @splat(0),
};

const trailer_len = 52;

fn trailerBytes(t: Trailer) [trailer_len]u8 {
    var b: [trailer_len]u8 = undefined;
    std.mem.writeInt(u64, b[0..8], t.segment_at, .little);
    std.mem.writeInt(u64, b[8..16], t.segment_len, .little);
    std.mem.writeInt(u32, b[16..20], t.segment_crc, .little);
    std.mem.writeInt(u32, b[20..24], t.previous, .little);
    std.mem.writeInt(u64, b[24..32], t.log_len, .little);
    std.mem.writeInt(u32, b[32..36], @intFromBool(t.saved), .little);
    b[36..52].* = t.writer;
    return b;
}

fn readTrailer(version: u16, p: []const u8) ?Trailer {
    if (version != segment_version or p.len < trailer_len) return null;
    return .{
        .segment_at = std.mem.readInt(u64, p[0..8], .little),
        .segment_len = std.mem.readInt(u64, p[8..16], .little),
        .segment_crc = std.mem.readInt(u32, p[16..20], .little),
        .previous = std.mem.readInt(u32, p[20..24], .little),
        .log_len = std.mem.readInt(u64, p[24..32], .little),
        .saved = std.mem.readInt(u32, p[32..36], .little) & 1 != 0,
        .writer = p[36..52].*,
    };
}

/// A file as this history last wrote or opened it, to append to it and to
/// notice when someone else has.
pub const FileState = struct {
    len: u64,
    /// Where its last trailer block starts, and that trailer's checksum.
    trailer_at: u64 = 0,
    trailer_crc: u32 = 0,
    /// The log's length it holds.
    entries: usize = 0,
    /// False after folding (the checkpoint moved) or a damaged tail: the
    /// next write is the whole file.
    appendable: bool = true,
    /// It holds steps after its last save (autosaved, or from a run that
    /// never saved them).
    unsaved: bool = false,
};

/// Bytes to write, from `History.prepareWrite`.
pub const Write = struct {
    bytes: []u8,
    /// Append at this offset of the file as it is; null: write the whole
    /// file afresh.
    at: ?u64,
    next: FileState,
    save: bool,

    pub fn deinit(w: *Write, gpa: Allocator) void {
        gpa.free(w.bytes);
        w.* = undefined;
    }
};

pub const WriteKind = enum {
    /// The document as it is becomes the saved one.
    save,
    /// The steps since the last write are kept in the file as unsaved
    /// work, recoverable after a crash.
    autosave,
};

pub const WriteError = Error || error{
    /// An autosave would have to write the whole file, and the saved state
    /// is no longer in the history to write it: only a save can.
    SavedStateLost,
};

fn appendSegment(gpa: Allocator, out: *std.ArrayList(u8), base: u64, previous: u32, who: Writer, now: i64, first: usize, entries: []const Entry, log_len: usize, saved: bool, views: []const u8, h: *const History) Allocator.Error!struct { at: u64, crc: u32 } {
    const at = out.items.len;
    const seg: Segment = .{ .writer = who.id, .device = who.device, .time = now, .tool = who.tool, .first = first, .entries = entries, .views = views, .read_only = h.read_only, .title = h.title, .description = h.description };
    const payload = try native.encodeValue(gpa, Segment, seg);
    defer gpa.free(payload);
    try native.appendBlock(gpa, out, segment_block, segment_version, payload);
    const block = out.items[at..];
    const t = trailerBytes(.{
        .segment_at = base + at,
        .segment_len = block.len,
        .segment_crc = native.checksum(block),
        .previous = previous,
        .log_len = log_len,
        .saved = saved,
        .writer = who.id,
    });
    const t_at = out.items.len;
    try native.appendBlock(gpa, out, trailer_block, segment_version, &t);
    return .{ .at = base + t_at, .crc = native.checksum(&t) };
}

/// What to write to keep the file up to date: a segment to append when the
/// file is as this history last left it, else the whole file. `fresh`
/// asks for the whole file whatever the state (Save As, or a file someone
/// else changed). Hand the result to `wrote` once it is written.
pub fn prepareWrite(h: *const History, gpa: Allocator, who: Writer, now: i64, kind: WriteKind, fresh: bool) WriteError!Write {
    const save = kind == .save;
    const log = h.log.items;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    if (!fresh) if (h.file) |f| if (f.appendable) {
        const first = @min(h.stable, f.entries);
        const t = try appendSegment(gpa, &out, f.len, f.trailer_crc, who, now, first, log[first..], log.len, save, h.views, h);
        const len = f.len + out.items.len;
        return .{
            .bytes = try out.toOwnedSlice(gpa),
            .at = f.len,
            .next = .{ .len = len, .trailer_at = t.at, .trailer_crc = t.crc, .entries = log.len, .unsaved = !save },
            .save = save,
        };
    };
    // The whole file: the checkpoint, then the saved log, then (for an
    // autosave) the unsaved steps after it.
    const saved_len: usize = if (save) log.len else h.savedInLog() orelse return error.SavedStateLost;
    try out.appendSlice(gpa, h.checkpoint);
    var t = try appendSegment(gpa, &out, 0, 0, who, now, 0, log[0..saved_len], saved_len, true, h.views, h);
    if (saved_len < log.len) t = try appendSegment(gpa, &out, 0, t.crc, who, now, saved_len, log[saved_len..], log.len, false, h.views, h);
    const len = out.items.len;
    return .{
        .bytes = try out.toOwnedSlice(gpa),
        .at = null,
        .next = .{ .len = len, .trailer_at = t.at, .trailer_crc = t.crc, .entries = log.len, .unsaved = saved_len < log.len },
        .save = save,
    };
}

/// What to write to drop the unsaved steps a file holds (the user chose
/// not to save them): a segment putting the log back as saved, marked as
/// the save. Null when the file holds none. The history itself is left as
/// it is; hand the result to `wroteDiscard` once it is written.
pub fn prepareDiscard(h: *const History, gpa: Allocator, who: Writer, now: i64) WriteError!?Write {
    const f = h.file orelse return null;
    if (!f.unsaved) return null;
    const saved_len = h.savedInLog() orelse return error.SavedStateLost;
    const log = h.log.items;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var at: ?u64 = null;
    var t: @TypeOf(try appendSegment(gpa, &out, 0, 0, who, now, 0, &.{}, 0, true, h.views, h)) = undefined;
    if (f.appendable) {
        const first = @min(h.stable, f.entries, saved_len);
        t = try appendSegment(gpa, &out, f.len, f.trailer_crc, who, now, first, log[first..saved_len], saved_len, true, h.views, h);
        at = f.len;
    } else {
        try out.appendSlice(gpa, h.checkpoint);
        t = try appendSegment(gpa, &out, 0, 0, who, now, 0, log[0..saved_len], saved_len, true, h.views, h);
    }
    const len = (at orelse 0) + out.items.len;
    return .{
        .bytes = try out.toOwnedSlice(gpa),
        .at = at,
        .next = .{ .len = len, .trailer_at = t.at, .trailer_crc = t.crc, .entries = saved_len },
        .save = false,
    };
}

/// Records that `w`, from `prepareDiscard`, was written.
pub fn wroteDiscard(h: *History, w: *const Write) void {
    h.file = w.next;
    h.stable = @min(h.stable, w.next.entries);
}

/// Whether the log has changed since the file was last written.
pub fn changedSinceWrite(h: *const History) bool {
    const f = h.file orelse return h.log.items.len > 0;
    return h.stable != h.log.items.len or f.entries != h.log.items.len;
}

/// Records that `w` was written.
pub fn wrote(h: *History, w: *const Write) void {
    h.file = w.next;
    h.stable = h.log.items.len;
    if (w.save) h.markSaved();
}

/// Whether the file's bytes are as this history last wrote or opened them:
/// false when another run (or anything else) has written to it since.
pub fn fileIsAsLeft(h: *const History, bytes: []const u8) bool {
    const f = h.file orelse return false;
    if (bytes.len != f.len) return false;
    if (f.trailer_at == 0) return true;
    const b = native.readBlock(bytes, @intCast(f.trailer_at)) catch return false;
    return std.mem.eql(u8, &b.kind, &trailer_block) and b.end == bytes.len and native.checksum(b.payload) == f.trailer_crc;
}

/// The document as a whole file, saved: the checkpoint and the whole log.
/// Allocated from `gpa`.
pub fn fileBytes(h: *const History, gpa: Allocator, who: Writer, now: i64) WriteError![]u8 {
    const w = try prepareWrite(h, gpa, who, now, .save, true);
    return w.bytes;
}

/// Unsaved work found on opening: the segments after the last save.
pub const Unsaved = struct {
    /// Entries they hold.
    entries: usize,
    /// Who wrote the first of them, and when.
    writer: [16]u8,
    device: []const u8,
    time: i64,
};

/// A document file opened: its model (the checkpoint with the log
/// replayed), its history, and what had to be dropped or decided.
pub const Opened = struct {
    model: Model,
    history: History,
    /// The end of the file was damaged and dropped: what it held is lost,
    /// everything before it is here.
    damaged: bool = false,
    /// Steps after the last save, which the model includes. `discardUnsaved`
    /// goes back to the save.
    unsaved: ?Unsaved = null,
    /// The log as saved.
    saved_log: []const Entry = &.{},
    /// The app's views as the last intact segment kept them (empty when
    /// none did). In the history's arena.
    views: []const u8 = &.{},

    /// Back to the document as last saved: the unsaved steps are dropped.
    /// The file still holds them, so the next write is the whole file.
    pub fn discardUnsaved(o: *Opened) Error!void {
        if (o.unsaved == null) return;
        const h = &o.history;
        h.log.clearRetainingCapacity();
        try h.log.appendSlice(h.gpa, o.saved_log);
        h.redo.clearRetainingCapacity();
        try h.rebuild(&o.model);
        h.markSaved();
        h.stable = 0;
        if (h.file) |*f| f.appendable = false;
        o.unsaved = null;
    }
};

/// Opens a document file. The checkpoint must be intact; a damaged tail
/// of the log is dropped (see `Opened.damaged`).
pub fn openFile(gpa: Allocator, bytes: []const u8) Error!Opened {
    if (archive.isArchive(bytes)) return openArchive(gpa, bytes);
    if (bytes.len < native.magic.len or !std.mem.eql(u8, bytes[0..native.magic.len], native.magic)) return error.BadFile;
    var i: usize = native.magic.len;
    // Up to and including the model block: the checkpoint.
    while (true) {
        const b = try native.readBlock(bytes, i);
        i = b.end;
        if (std.mem.eql(u8, &b.kind, &native.model_block)) break;
    }
    var h: History = .init(gpa);
    errdefer h.deinit();
    const a = h.arena.allocator();
    h.checkpoint = try gpa.dupe(u8, bytes[0..i]);
    var damaged = false;
    var pending: ?Segment = null;
    var pending_at: usize = 0;
    var previous: u32 = 0;
    var file: FileState = .{ .len = i, .appendable = false };
    var saved_log: []const Entry = &.{};
    var unsaved: ?Unsaved = null;
    var views: []const u8 = &.{};
    var meta: Meta = .{};
    while (i < bytes.len) {
        const b = native.readBlock(bytes, i) catch {
            damaged = true;
            break;
        };
        if (std.mem.eql(u8, &b.kind, &segment_block)) {
            // Segments of another version (an older file's): not read.
            if (b.version != segment_version) {
                damaged = true;
                break;
            }
            pending = native.decodeValue(a, Segment, b.payload) catch {
                damaged = true;
                break;
            };
            pending_at = i;
        } else if (std.mem.eql(u8, &b.kind, &trailer_block)) {
            const t = readTrailer(b.version, b.payload) orelse {
                damaged = true;
                break;
            };
            const seg = pending orelse {
                damaged = true;
                break;
            };
            const n_entries = seg.entries.len;
            const log_len = h.log.items.len;
            const fits = t.segment_at == pending_at and t.previous == previous and seg.first <= log_len and
                t.log_len == seg.first + n_entries and t.segment_at + t.segment_len <= bytes.len and
                native.checksum(bytes[@intCast(t.segment_at)..@intCast(t.segment_at + t.segment_len)]) == t.segment_crc;
            if (!fits) {
                damaged = true;
                break;
            }
            h.log.shrinkRetainingCapacity(@intCast(seg.first));
            try h.log.appendSlice(gpa, seg.entries);
            if (seg.views.len > 0) views = seg.views;
            meta = .{ .read_only = seg.read_only, .title = seg.title, .description = seg.description };
            pending = null;
            previous = native.checksum(b.payload);
            if (t.saved) {
                saved_log = try a.dupe(Entry, h.log.items);
                unsaved = null;
            } else if (unsaved) |*u| {
                u.entries += n_entries;
            } else {
                unsaved = .{ .entries = n_entries, .writer = seg.writer, .device = seg.device, .time = seg.time };
            }
            file = .{ .len = b.end, .trailer_at = i, .trailer_crc = previous, .appendable = true };
        }
        i = b.end;
    }
    // A segment with no trailer after it never finished being written.
    if (pending != null) damaged = true;
    if (damaged) file.appendable = false;
    file.entries = h.log.items.len;
    file.unsaved = unsaved != null;
    var m = try native.decode(gpa, h.checkpoint);
    errdefer m.deinit();
    // An older kind of file brought up to date: its checkpoint written
    // again, so undo starts from it (what the upgrade made, IDs among it,
    // is made once), and the file is written whole at the next save.
    if (m.upgraded) {
        gpa.free(h.checkpoint);
        h.checkpoint = try native.encode(gpa, &m);
        m.upgraded = false;
        file.appendable = false;
    }
    var max_step: u32 = 0;
    for (h.log.items) |*e| {
        try history.applyEntry(&m, e, h.arena.allocator());
        max_step = @max(max_step, e.step);
    }
    m.revision = 1;
    h.next_step = max_step + 1;
    h.saved = .{ .len = saved_log.len, .last = if (saved_log.len > 0) saved_log[saved_log.len - 1].step else 0 };
    h.file = file;
    h.stable = h.log.items.len;
    h.read_only = meta.read_only;
    try h.setMeta(meta.title, meta.description);
    return .{ .model = m, .history = h, .damaged = damaged, .unsaved = unsaved, .saved_log = saved_log, .views = views };
}

/// Opens an archive (`archive.zig`): its model, with a history starting
/// there (an archive holds no history: what is done after opening is
/// kept in the recovery log), marked as saved.
fn openArchive(gpa: Allocator, bytes: []const u8) Error!Opened {
    var h: History = .init(gpa);
    errdefer h.deinit();
    // The metadata and views read into an arena of their own: `h.reset`
    // empties the history's.
    var read_arena: std.heap.ArenaAllocator = .init(gpa);
    defer read_arena.deinit();
    const r = archive.read(gpa, read_arena.allocator(), bytes) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.TooNew => error.TooNew,
        error.TooOld => error.TooOld,
        error.BadChecksum, error.Corrupt => error.BadChecksum,
        error.Truncated => error.Truncated,
        else => error.BadFile,
    };
    var m = r.model;
    errdefer m.deinit();
    try h.reset(&m);
    m.upgraded = false;
    m.revision = 1;
    h.next_step = 1;
    h.markSaved();
    h.read_only = r.meta.read_only;
    try h.setMeta(r.meta.title, r.meta.description);
    return .{ .model = m, .history = h, .views = try h.arena.allocator().dupe(u8, r.views) };
}

/// The document as an archive, as it stands now (the model, its history's
/// metadata, the app's views): what Save writes. From `gpa`.
pub fn archiveBytes(h: *const History, m: *const Model, gpa: Allocator) Allocator.Error![]u8 {
    return archive.write(gpa, m, .{ .read_only = h.read_only, .title = h.title, .description = h.description }, h.views);
}

const test_writer: Writer = .{ .id = @splat(7), .device = "test", .tool = "test" };
const other_writer: Writer = .{ .id = @splat(9), .device = "elsewhere", .tool = "test" };

/// Writes `w` into `file` as an app would: appended, or the whole file.
fn testWrite(gpa: Allocator, file: *std.ArrayList(u8), w: *const Write) !void {
    if (w.at) |at| {
        try testing.expectEqual(file.items.len, at);
        try file.appendSlice(gpa, w.bytes);
    } else {
        file.clearRetainingCapacity();
        try file.appendSlice(gpa, w.bytes);
    }
}

test "a saved document reopens with its history: undo reaches back past the save" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const c = try m.addPanel("Panel", 200, 200);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    try testing.expect(!h.isDirty());
    _ = try h.do(&m, .addArt, .{ c, .{ .name = "first", .at = .{ .x = 1, .y = 2 }, .shapes = &.{} } });
    try h.do(&m, .moveArt, .{ c, 0, .{ .x = 2, .y = 2 } });
    try testing.expect(h.isDirty());
    var w = try prepareWrite(&h, gpa, test_writer, 1, .save, false);
    defer w.deinit(gpa);
    try testing.expectEqual(null, w.at);
    wrote(&h, &w);
    try testing.expect(!h.isDirty());
    // Undoing below the save point is unsaved; redoing back to it is not.
    _ = try h.undo(&m);
    try testing.expect(h.isDirty());
    _ = try h.redoStep(&m);
    try testing.expect(!h.isDirty());

    var o = try openFile(gpa, w.bytes);
    defer o.model.deinit();
    defer o.history.deinit();
    try testing.expect(!o.damaged);
    try testing.expectEqual(null, o.unsaved);
    try testing.expect(!o.history.isDirty());
    try testing.expectEqual(2, o.model.panels.items[c].art.items[0].at.x);
    // Undo after reopening reaches back past the save, to the checkpoint.
    try testing.expect(try o.history.undo(&o.model));
    try testing.expectEqual(1, o.model.panels.items[c].art.items[0].at.x);
    try testing.expect(try o.history.undo(&o.model));
    try testing.expectEqual(0, o.model.panels.items[c].art.items.len);
    // New steps after reopening carry on numbering.
    _ = try o.history.redoStep(&o.model);
    _ = try o.history.do(&o.model, .addArt, .{ c, .{ .name = "third", .at = .{ .x = 0, .y = 0 }, .shapes = &.{} } });
    try testing.expect(o.history.log.items[o.history.log.items.len - 1].step > o.history.log.items[0].step);
}

test "a torn end of the file is dropped, and the checkpoint still opens" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const c = try m.addPanel("Panel", 200, 200);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    _ = try h.do(&m, .addArt, .{ c, .{ .name = "lost", .at = .{ .x = 1, .y = 2 }, .shapes = &.{} } });
    const bytes = try fileBytes(&h, gpa, test_writer, 1);
    defer gpa.free(bytes);
    // Cut in the trailer: the segment never counted.
    var o = try openFile(gpa, bytes[0 .. bytes.len - 10]);
    defer o.model.deinit();
    defer o.history.deinit();
    try testing.expect(o.damaged);
    try testing.expect(!o.history.file.?.appendable);
    try testing.expectEqual(0, o.model.panels.items[c].art.items.len);
    // A damaged checkpoint cannot open at all.
    const bad = try gpa.dupe(u8, bytes);
    defer gpa.free(bad);
    bad[native.magic.len + 20] ^= 1;
    try testing.expectError(error.BadChecksum, openFile(gpa, bad));
}

test "autosaves append unsaved steps; undo then edit appends a segment that replaces the log's tail" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const c = try m.addPanel("Panel", 200, 200);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    var file: std.ArrayList(u8) = .empty;
    defer file.deinit(gpa);

    _ = try h.do(&m, .addArt, .{ c, .{ .name = "a", .at = .{ .x = 1, .y = 2 }, .shapes = &.{} } });
    {
        var w = try prepareWrite(&h, gpa, test_writer, 1, .save, false);
        defer w.deinit(gpa);
        try testWrite(gpa, &file, &w);
        wrote(&h, &w);
    }
    _ = try h.do(&m, .addArt, .{ c, .{ .name = "b", .at = .{ .x = 3, .y = 4 }, .shapes = &.{} } });
    _ = try h.do(&m, .addArt, .{ c, .{ .name = "c", .at = .{ .x = 5, .y = 6 }, .shapes = &.{} } });
    {
        var w = try prepareWrite(&h, gpa, test_writer, 2, .autosave, false);
        defer w.deinit(gpa);
        try testing.expect(w.at != null);
        try testWrite(gpa, &file, &w);
        wrote(&h, &w);
    }
    try testing.expect(h.isDirty());
    try testing.expect(fileIsAsLeft(&h, file.items));
    // Undo "c" and add "d" instead: the next segment starts at "c".
    _ = try h.undo(&m);
    _ = try h.do(&m, .addArt, .{ c, .{ .name = "d", .at = .{ .x = 7, .y = 8 }, .shapes = &.{} } });
    {
        var w = try prepareWrite(&h, gpa, test_writer, 3, .autosave, false);
        defer w.deinit(gpa);
        try testing.expect(w.at != null);
        try testWrite(gpa, &file, &w);
        wrote(&h, &w);
    }

    // Opened elsewhere (a crash, say): the unsaved steps come back, and can
    // be discarded back to the save.
    var o = try openFile(gpa, file.items);
    defer o.model.deinit();
    defer o.history.deinit();
    try testing.expect(!o.damaged);
    const art = o.model.panels.items[c].art.items;
    try testing.expectEqual(3, art.len);
    try testing.expectEqualStrings("d", art[2].name);
    try testing.expect(o.unsaved != null);
    try testing.expectEqualStrings("test", o.unsaved.?.device);
    try testing.expect(o.history.isDirty());
    try o.discardUnsaved();
    try testing.expectEqual(1, o.model.panels.items[c].art.items.len);
    try testing.expect(!o.history.isDirty());
    // The file still holds the discarded steps: the next write is whole.
    var w = try prepareWrite(&o.history, gpa, other_writer, 4, .autosave, false);
    defer w.deinit(gpa);
    try testing.expectEqual(null, w.at);
}

test "another writer's append is noticed before writing" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const c = try m.addPanel("Panel", 200, 200);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    var file: std.ArrayList(u8) = .empty;
    defer file.deinit(gpa);
    var w = try prepareWrite(&h, gpa, test_writer, 1, .save, false);
    try testWrite(gpa, &file, &w);
    wrote(&h, &w);
    w.deinit(gpa);
    try testing.expect(fileIsAsLeft(&h, file.items));

    // The other run opens it, edits and saves.
    var o = try openFile(gpa, file.items);
    defer o.model.deinit();
    defer o.history.deinit();
    _ = try o.history.do(&o.model, .addArt, .{ c, .{ .name = "theirs", .at = .{ .x = 0, .y = 0 }, .shapes = &.{} } });
    var w2 = try prepareWrite(&o.history, gpa, other_writer, 2, .save, false);
    defer w2.deinit(gpa);
    try testing.expect(w2.at != null);
    try testWrite(gpa, &file, &w2);
    try testing.expect(!fileIsAsLeft(&h, file.items));
}

test "past the limits the oldest steps fold into the checkpoint" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const c = try m.addPanel("Panel", 200, 200);
    var h: History = .init(gpa);
    defer h.deinit();
    h.limits = .{ .steps = 4 };
    try h.reset(&m);
    _ = try h.do(&m, .addArt, .{ c, .{ .name = "0", .at = .{ .x = 0, .y = 0 }, .shapes = &.{} } });
    h.markSaved();
    var buf: [4]u8 = undefined;
    _ = &buf;
    for (1..10) |k| try h.do(&m, .moveArt, .{ c, 0, .{ .x = @floatFromInt(k), .y = 0 } });
    try testing.expect(h.stepCount() <= 4);
    // The save was folded away: still unsaved, whatever is undone.
    try testing.expect(h.saved_lost);
    // Undo goes back as far as is kept, and no further.
    var undone: usize = 0;
    while (try h.undo(&m)) undone += 1;
    try testing.expectEqual(h.redo.items.len, undone);
    try testing.expect(h.isDirty());
    const first = m.panels.items[c].art.items[0].at.x;
    try testing.expect(first != 0);
    // Redo all: the model is as it was.
    while (try h.redoStep(&m)) {}
    try testing.expectEqual(9, m.panels.items[c].art.items[0].at.x);
    // Compacting folds the rest.
    try h.compact();
    try testing.expectEqual(0, h.log.items.len);
    var back = try native.decode(gpa, h.checkpoint);
    defer back.deinit();
    try testing.expectEqual(9, back.panels.items[c].art.items[0].at.x);
}

test "not saving drops the autosaved steps from the file" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const c = try m.addPanel("Panel", 200, 200);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    var file: std.ArrayList(u8) = .empty;
    defer file.deinit(gpa);
    _ = try h.do(&m, .addArt, .{ c, .{ .name = "kept", .at = .{ .x = 1, .y = 2 }, .shapes = &.{} } });
    var w = try prepareWrite(&h, gpa, test_writer, 1, .save, false);
    try testWrite(gpa, &file, &w);
    wrote(&h, &w);
    w.deinit(gpa);
    try testing.expectEqual(null, try prepareDiscard(&h, gpa, test_writer, 2));
    _ = try h.do(&m, .addArt, .{ c, .{ .name = "dropped", .at = .{ .x = 3, .y = 4 }, .shapes = &.{} } });
    w = try prepareWrite(&h, gpa, test_writer, 2, .autosave, false);
    try testWrite(gpa, &file, &w);
    wrote(&h, &w);
    w.deinit(gpa);
    try testing.expect(!changedSinceWrite(&h));
    var d = (try prepareDiscard(&h, gpa, test_writer, 3)).?;
    defer d.deinit(gpa);
    try testWrite(gpa, &file, &d);
    wroteDiscard(&h, &d);
    try testing.expect(fileIsAsLeft(&h, file.items));
    var o = try openFile(gpa, file.items);
    defer o.model.deinit();
    defer o.history.deinit();
    try testing.expectEqual(null, o.unsaved);
    try testing.expectEqual(1, o.model.panels.items[c].art.items.len);
}

test "style edits undo and redo, and survive saving and reopening" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    const style = try h.do(&m, .addStyle, .{ "Label", .{ .cap_height = 3 } });
    try h.do(&m, .setStyleFace, .{ style, "text", @as(?model.FontName, .{ .family = "Inter" }) });
    try h.do(&m, .setStyleRule, .{ style, @as(?@import("graven_glyphic").Kind, .variable), .scale, @as(?@import("graven_glyphic").Value, .{ .number = 1.1 }) });
    // Undo the rule; redo it.
    _ = try h.undo(&m);
    try testing.expectEqual(0, m.textStyle(style).rules.items.len);
    _ = try h.redoStep(&m);
    try testing.expectEqual(1.1, m.textStyle(style).rules.items[0].value.number);

    const bytes = try fileBytes(&h, gpa, test_writer, 1);
    defer gpa.free(bytes);
    var o = try openFile(gpa, bytes);
    defer o.model.deinit();
    defer o.history.deinit();
    const back = o.model.textStyle(style);
    try testing.expectEqualStrings("Label", m.nameOf(back));
    try testing.expectEqualStrings("Inter", back.face("text").?.family);
    try testing.expectEqual(.variable, back.rules.items[0].kind.?);
}

test "a thread of tracks is kept in the file, and its join is a step undo takes back" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    const p = try m.addPanel("page", 200, 100);
    const key = try m.addPrototype("key", .{});
    const a = try m.addTracks(.{ .panel = p }, .{ .name = "A", .origin = .{ .x = 10, .y = 90 }, .prototype = key, .count = 1, .length = 3, .pitch = 10 });
    const b = try m.addTracks(.{ .panel = p }, .{ .name = "B", .origin = .{ .x = 60, .y = 90 }, .prototype = key, .count = 1, .length = 3, .pitch = 10 });
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    _ = try h.do(&m, .joinTracks, .{ .{ .panel = p }, a, b });
    const bytes = try fileBytes(&h, gpa, test_writer, 1);
    defer gpa.free(bytes);
    var o = try openFile(gpa, bytes);
    defer o.model.deinit();
    defer o.history.deinit();
    try testing.expectEqual(b, o.model.threadAfter(.{ .panel = p }, a).?.region);
    try testing.expect(try o.history.undo(&o.model));
    try testing.expect(o.model.threadAfter(.{ .panel = p }, a) == null);
}

test "a sheet's edits are steps undo takes back, and the sheet is kept in the file" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const p = try m.addPanel("Keys", 60, 30);
    const key = try m.addPrototype("key", .{ .tracks = &.{.{ .name = "top" }} });
    const g = try m.addGrid(.{ .panel = p }, .{ .x = 10, .y = 20 }, .{ .cols = 1, .rows = 1, .pitch_x = 12, .pitch_y = 12 });
    const st = try m.addStamp(.{ .panel = p }, g, .{ .name = "Keys", .prototype = key, .w = 8, .h = 8 });
    const k = try m.addInstance(.{ .panel = p }, g, st, 0, 0);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    const sheet = try h.do(&m, .makeSheet, .{ "Legends", m.panels.items[p].grids.items[g].id });
    _ = try h.do(&m, .setSheetCell, .{ sheet, 0, 1, "ENTER" });
    const bytes = try fileBytes(&h, gpa, test_writer, 1);
    defer gpa.free(bytes);
    var o = try openFile(gpa, bytes);
    defer o.model.deinit();
    defer o.history.deinit();
    const top = o.model.tileTrackNamed(k, "top").?;
    var text = try o.model.tileTrackText(gpa, k, top);
    try testing.expectEqualStrings("ENTER", text);
    gpa.free(text);
    try testing.expect(try o.history.undo(&o.model));
    text = try o.model.tileTrackText(gpa, k, top);
    defer gpa.free(text);
    try testing.expectEqualStrings("", text);
    try testing.expectEqualStrings("", o.model.sheets.items[0].dataCell(0, 0));
}

test "a sheet's rows and columns keep the IDs their edits made, through undo, redo and reopening" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    _ = try h.do(&m, .startCanvas, .{.mm});
    const sheet = try h.do(&m, .addWorksheet, .{ "Data", 3, 3 });
    _ = try h.do(&m, .setSheetCell, .{ sheet, 0, 1, "1" });
    _ = try h.do(&m, .setSheetCell, .{ sheet, 1, 1, "2" });
    const Ids = struct {
        rows: [8]@import("graven_core").Id = @splat(.none),
        cols: [8]@import("graven_core").Id = @splat(.none),
        fn of(md: *const Model) @This() {
            var x: @This() = .{};
            const sh = &md.sheets.items[md.sheets.items.len - 1];
            for (0..@min(8, sh.cells.table.rows.len())) |i| x.rows[i] = sh.trackAt(.rows, i);
            for (0..@min(8, sh.cells.table.cols.len())) |i| x.cols[i] = sh.trackAt(.cols, i);
            // And what the cells hold keeps its IDs too.
            if (sh.cells.table.contentAt(sh.cells.table.cellAt(.{ .row = 1, .col = 2 }))) |c| x.rows[7] = c;
            return x;
        }
    };
    const before = Ids.of(&m);
    try testing.expect(before.rows[0] != .none and before.cols[0] != .none);
    // Undo replays from the checkpoint: the same IDs come back.
    try testing.expect(try h.undo(&m));
    try testing.expect(try h.redoStep(&m));
    try testing.expectEqual(before, Ids.of(&m));
    // Saved and opened again: the same.
    const bytes = try fileBytes(&h, gpa, test_writer, 1);
    defer gpa.free(bytes);
    var o = try openFile(gpa, bytes);
    defer o.model.deinit();
    defer o.history.deinit();
    try testing.expectEqual(before, Ids.of(&o.model));
}

test "the app's views go with each segment, and the last intact one's come back" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    _ = try h.do(&m, .startCanvas, .{.mm});
    h.views = "first";
    var w = try prepareWrite(&h, gpa, test_writer, 1, .save, true);
    var file: std.ArrayList(u8) = .empty;
    defer file.deinit(gpa);
    try file.appendSlice(gpa, w.bytes);
    wrote(&h, &w);
    gpa.free(w.bytes);
    // An append with other views: they are the ones read back.
    _ = try h.do(&m, .setCanvasUnits, .{.inch});
    h.views = "second";
    w = try prepareWrite(&h, gpa, test_writer, 2, .autosave, false);
    try testing.expect(w.at != null);
    try file.appendSlice(gpa, w.bytes);
    wrote(&h, &w);
    gpa.free(w.bytes);
    var o = try openFile(gpa, file.items);
    defer o.model.deinit();
    defer o.history.deinit();
    try testing.expectEqualStrings("second", o.views);
}

test "a read-only file says so when opened; a file with no flag is writable" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    _ = try h.do(&m, .startCanvas, .{.mm});
    var w = try prepareWrite(&h, gpa, test_writer, 1, .save, true);
    {
        defer gpa.free(w.bytes);
        var o = try openFile(gpa, w.bytes);
        defer o.model.deinit();
        defer o.history.deinit();
        try testing.expect(!o.history.read_only);
    }
    h.read_only = true;
    w = try prepareWrite(&h, gpa, test_writer, 2, .save, true);
    defer gpa.free(w.bytes);
    var o = try openFile(gpa, w.bytes);
    defer o.model.deinit();
    defer o.history.deinit();
    try testing.expect(o.history.read_only);
}

test "a file's title and description: written with its segments, read back, and read without the model" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    _ = try h.do(&m, .startCanvas, .{.mm});
    try h.setMeta("Eddy", "A 6 HP Eurorack panel");
    h.read_only = true;
    const w = try prepareWrite(&h, gpa, test_writer, 1, .save, true);
    defer gpa.free(w.bytes);
    var o = try openFile(gpa, w.bytes);
    defer o.model.deinit();
    defer o.history.deinit();
    try testing.expectEqualStrings("Eddy", o.history.title);
    try testing.expectEqualStrings("A 6 HP Eurorack panel", o.history.description);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const meta = readMeta(arena.allocator(), w.bytes).?;
    try testing.expect(meta.read_only);
    try testing.expectEqualStrings("Eddy", meta.title);
    try testing.expectEqualStrings("A 6 HP Eurorack panel", meta.description);
    try testing.expect(readMeta(arena.allocator(), "not a graven file") == null);
}

test "the actions added for making the examples in the GUI save and reopen" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    const p = try h.do(&m, .placePanel, .{"Panel 1", .{ .space = m.spaces.items[0].id, .w = 50, .h = 30 }, @import("graven_geom").Point{ .x = 0, .y = 0 } });
    try h.do(&m, .renamePanel, .{ p, "Plate" });
    try h.do(&m, .setPanelSize, .{ p, 128, 62 });
    const st = try h.do(&m, .addStyle, .{ "s", model.StyleSize{} });
    try h.do(&m, .setLinePitch, .{ st, @as(?f64, 1.5) });
    const key = try h.do(&m, .addPrototype, .{"key", model.TilePrototype{ .unit = 19.05 }});
    const r = try h.do(&m, .addTracks, .{ .{ .panel = p }, Model.Tracks{ .name = "Tracks 1", .origin = .{ .x = 5, .y = 25 }, .prototype = key, .count = 1, .length = 4, .pitch = 19.05 } });
    try h.do(&m, .renameRegion, .{ .{ .panel = p }, r, "keys" });
    try h.do(&m, .moveRegion, .{ .{ .panel = p }, r, .{ .x = 10, .y = 20 } });
    try h.do(&m, .setRegionSize, .{ .{ .panel = p }, r, 4, 1 });
    _ = try h.do(&m, .insertTile, .{ .{ .panel = p }, r, 0, key, 1 });
    _ = try h.do(&m, .insertTile, .{ .{ .panel = p }, r, 1, key, 1 });
    try h.do(&m, .setItemGap, .{ .{ .panel = p }, r, 1, 0.25 });
    _ = try h.do(&m, .nameKeysInOrder, .{ .{ .panel = p }, r, "K" });
    try h.do(&m, .setPanelFab, .{ p, model.Fab{ .thickness = 2, .layers = &.{.{ .name = "Base", .source = .edge, .op = .{ .add = .{ .name = "black", .color = .hex("#1e1e1e") } } }} } });
    const bytes = try fileBytes(&h, gpa, test_writer, 1);
    defer gpa.free(bytes);
    var o = try openFile(gpa, bytes);
    defer o.model.deinit();
    defer o.history.deinit();
    try testing.expect(!o.damaged);
    try testing.expectEqualStrings("Plate", m.nameOf(o.model.panels.items[p]));
    try testing.expectEqualStrings("K2", o.model.tileConst(o.model.flowItems(.{ .panel = p }, r)[1].tileOf().?).designator);
}

test "materials, plans and the active plan: saved with their steps, reopened, undone" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    const p = try h.do(&m, .placePanel, .{"Plate", .{ .space = m.spaces.items[0].id, .w = 50, .h = 30 }, @import("graven_geom").Point{ .x = 0, .y = 0 } });
    const pid = m.panels.items[p].id;
    try h.do(&m, .setPanelFab, .{ p, model.Fab{ .thickness = 2, .layers = &.{ .{ .name = "Plate", .source = .edge, .op = .{ .add = .{ .name = "black", .color = .hex("#1e1e1e") } } }, .{ .name = "Legends", .source = .{ .text = "" }, .depth = 0.1, .op = .subtract } } } });
    const mat = try h.do(&m, .addMaterial, .{model.manufacture.libraryMaterial("Aluminium 5052, black anodised").?});
    const jet = try h.do(&m, .addProcess, .{model.process.builtin("Generic waterjet").?});
    const eng = try h.do(&m, .addProcess, .{model.process.builtin("Generic laser engraver").?});
    const plan = try h.do(&m, .addPlan, .{model.manufacture.Plan{
        .name = "Production",
        .parts = &.{.{ .panel = pid, .material = mat }},
        .operations = &.{
            .{ .name = "Engrave", .process = eng, .targets = &.{.{ .panel = pid, .layer = "Legends", .colour = .{ .name = "bare aluminium", .color = .hex("#c8ccd0") } }} },
            .{ .name = "Cut", .process = jet, .targets = &.{.{ .panel = pid, .layer = "Plate" }} },
        },
    }});
    const second = try h.do(&m, .addPlan, .{model.manufacture.Plan{ .name = "Prototype" }});
    try h.do(&m, .setActivePlan, .{second});
    const bytes = try fileBytes(&h, gpa, test_writer, 1);
    defer gpa.free(bytes);
    var o = try openFile(gpa, bytes);
    defer o.model.deinit();
    defer o.history.deinit();
    try testing.expect(!o.damaged);
    try testing.expectEqual(2, o.model.plans.items.len);
    try testing.expectEqual(second, o.model.active_plan);
    const back = o.model.plans.items[o.model.planIndex(plan).?];
    try testing.expectEqualStrings("Engrave", back.operations[0].name);
    try testing.expectEqualStrings("bare aluminium", back.operations[0].targets[0].colour.?.name);
    // Undone: the first plan active again, then the second gone.
    _ = try o.history.undo(&o.model);
    try testing.expectEqual(plan, o.model.active_plan);
    _ = try o.history.undo(&o.model);
    try testing.expectEqual(1, o.model.plans.items.len);
}

test "a sketch's Update is one step: undone, the draft is pending again, its ink with it" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    const si = try h.do(&m, .addSketch, .{ 0, "Sketch 1", .{ .x = 0, .y = 0 } });
    const seg = try h.do(&m, .editSketchDraft, .{ si, .{ .segment = .{ .a = .{ .x = 0, .y = 0 }, .b = .{ .x = 9, .y = 0 } } } });
    try h.do(&m, .setInkDraft, .{ si, seg, true });
    try h.do(&m, .acceptSketch, .{si});
    const fi = m.sketchFigure(m.sketches.items[si].id).?;
    try testing.expectEqual(1, m.figures.items[fi].inks.len);
    try testing.expect(m.sketches.items[si].accepted == null);
    try testing.expect(try h.undo(&m));
    try testing.expect(m.sketches.items[si].accepted != null);
    try testing.expectEqual(0, m.figures.items[fi].inks.len);
    try testing.expectEqual(1, m.figures.items[fi].pending.?.inks.len);
    // Saved mid-draft and read back: the draft and the accepted sketch both kept.
    const bytes = try native.encode(gpa, &m);
    defer gpa.free(bytes);
    var back = try native.decode(gpa, bytes);
    defer back.deinit();
    try testing.expect(back.sketches.items[si].accepted != null);
    try testing.expectEqual(1, back.figures.items[fi].pending.?.inks.len);
}

test "ink on a piece between crossings: a point made where they cross; undone, gone; saved, kept" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    const si = try h.do(&m, .addSketch, .{ 0, "Sketch 1", .{ .x = 0, .y = 0 } });
    const seg = try h.do(&m, .editSketchDraft, .{ si, .{ .segment = .{ .a = .{ .x = 0, .y = 0 }, .b = .{ .x = 10, .y = 0 } } } });
    _ = try h.do(&m, .editSketchDraft, .{ si, .{ .segment = .{ .a = .{ .x = 4, .y = -5 }, .b = .{ .x = 4, .y = 5 }, .construction = true } } });
    const pieces = model.sketch_.pieces;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const f = try pieces.pieceAt(&m.sketches.items[si].sketch, arena.allocator(), seg, .{ .x = 8, .y = 0 });
    const n = m.sketches.items[si].sketch.geometry.items.len;
    try h.do(&m, .inkPiecesDraft, .{ si, &[_]pieces.Found{f}, true });
    try testing.expectEqual(n + 1, m.sketches.items[si].sketch.geometry.items.len);
    try testing.expect(m.pieceInked(si, f));
    const fi = m.sketchFigure(m.sketches.items[si].id).?;
    try testing.expectEqual(1, m.figures.items[fi].pending.?.inks.len);
    try testing.expect(m.figures.items[fi].pending.?.inks[0].from != null);
    // Saved and read back.
    const bytes = try native.encode(gpa, &m);
    defer gpa.free(bytes);
    var back = try native.decode(gpa, bytes);
    defer back.deinit();
    try testing.expect(back.figures.items[fi].pending.?.inks[0].from != null);
    try testing.expect(try h.undo(&m));
    try testing.expectEqual(n, m.sketches.items[si].sketch.geometry.items.len);
    try testing.expect(!m.pieceInked(si, f));
}

test "an array grid shaped by typing replays the same" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const c = try m.addPanel("Panel", 128, 62);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    const P = model.Parent;
    const gi = try h.do(&m, .addArray, .{ P{ .panel = c }, @import("graven_geom").Point{ .x = 15, .y = 55 }, false, @as(u32, 10), @as(u32, 4), @import("graven_geom").Point{ .x = 100, .y = 40 }, @as(f64, 0) });
    var sh = m.gridShape(.{ .panel = c }, gi);
    sh.pitch_x = 11.43;
    try h.do(&m, .setGridShape, .{ P{ .panel = c }, gi, sh, .remove });
    try testing.expectApproxEqAbs(11.43, m.gridShape(.{ .panel = c }, gi).pitch_x, 1e-9);
    try h.rebuild(&m);
    try testing.expectApproxEqAbs(11.43, m.gridShape(.{ .panel = c }, gi).pitch_x, 1e-9);
}
