//! The native file's log (`graven_format_native.file`): the checkpoint, then
//! the history's op log in segments with trailers. Writing, appending,
//! reading metadata and opening; moved from `lib/layout/history.zig`
//! (the owner, 2026-12-11).

const std = @import("std");
const measure = @import("graven_layout").model.measure;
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
const segment_version: u16 = 4;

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

pub const WriteKind = enum {
    /// The document as it is becomes the saved one.
    save,
    /// The steps since the last write are kept in the file as unsaved
    /// work, recoverable after a crash.
    autosave,
};

pub const WriteError = Error;

fn appendSegment(gpa: Allocator, out: *std.ArrayList(u8), previous: u32, who: Writer, now: i64, first: usize, entries: []const Entry, log_len: usize, saved: bool, views: []const u8, h: *const History) Allocator.Error!u32 {
    const at = out.items.len;
    const seg: Segment = .{ .writer = who.id, .device = who.device, .time = now, .tool = who.tool, .first = first, .entries = entries, .views = views, .read_only = h.read_only, .title = h.title, .description = h.description };
    const payload = try native.encodeValue(gpa, Segment, seg);
    defer gpa.free(payload);
    try native.appendBlock(gpa, out, segment_block, segment_version, payload);
    const block = out.items[at..];
    const t = trailerBytes(.{
        .segment_at = at,
        .segment_len = block.len,
        .segment_crc = native.checksum(block),
        .previous = previous,
        .log_len = log_len,
        .saved = saved,
        .writer = who.id,
    });
    try native.appendBlock(gpa, out, trailer_block, segment_version, &t);
    return native.checksum(&t);
}

/// The document as a whole file of segments (the recovery log's form):
/// the checkpoint, then the saved log, then (for an autosave) the unsaved
/// steps after it. Undone past the save, or that folded away, the saved
/// state is not in it: every step then counts as unsaved, and going back to
/// the save is opening the document's own file. From `gpa`.
pub fn prepareWrite(h: *const History, gpa: Allocator, who: Writer, now: i64, kind: WriteKind) WriteError![]u8 {
    const log = h.log.items;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    const saved_len: usize = if (kind == .save) log.len else h.savedInLog() orelse 0;
    try out.appendSlice(gpa, h.checkpoint);
    const crc = try appendSegment(gpa, &out, 0, who, now, 0, log[0..saved_len], saved_len, true, h.views, h);
    if (saved_len < log.len) _ = try appendSegment(gpa, &out, crc, who, now, saved_len, log[saved_len..], log.len, false, h.views, h);
    return out.toOwnedSlice(gpa);
}

/// The document as a whole file, saved: the checkpoint and the whole log.
/// Allocated from `gpa`.
pub fn fileBytes(h: *const History, gpa: Allocator, who: Writer, now: i64) WriteError![]u8 {
    return prepareWrite(h, gpa, who, now, .save);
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
        if (std.mem.eql(u8, &b.kind, &native.model_block) or std.mem.eql(u8, &b.kind, &native.parts_block)) break;
    }
    var h: History = .init(gpa);
    errdefer h.deinit();
    const a = h.arena.allocator();
    h.checkpoint = try gpa.dupe(u8, bytes[0..i]);
    var damaged = false;
    var pending: ?Segment = null;
    var pending_at: usize = 0;
    var previous: u32 = 0;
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
        }
        i = b.end;
    }
    // A segment with no trailer after it never finished being written.
    if (pending != null) damaged = true;
    var m = try native.decode(gpa, h.checkpoint);
    errdefer m.deinit();
    // An older kind of file brought up to date: its checkpoint written
    // again, so undo starts from it (what the upgrade made, IDs among it,
    // is made once).
    if (m.upgraded) {
        gpa.free(h.checkpoint);
        h.checkpoint = try native.encode(gpa, &m);
        m.upgraded = false;
    }
    var max_step: u32 = 0;
    for (h.log.items) |*e| {
        try history.applyEntry(&m, e, h.arena.allocator());
        max_step = @max(max_step, e.step);
    }
    m.revision = 1;
    h.next_step = max_step + 1;
    h.saved = .{ .len = saved_log.len, .last = if (saved_log.len > 0) saved_log[saved_log.len - 1].step else 0 };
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
    // (Before `h` is copied: its arena grows.)
    const views = try h.arena.allocator().dupe(u8, r.views);
    return .{ .model = m, .history = h, .views = views };
}

/// The document as an archive, as it stands now (the model, its history's
/// metadata, the app's views): what Save writes. From `gpa`.
pub fn archiveBytes(h: *const History, m: *const Model, gpa: Allocator) Allocator.Error![]u8 {
    return archive.write(gpa, m, .{ .read_only = h.read_only, .title = h.title, .description = h.description }, h.views);
}

const test_writer: Writer = .{ .id = @splat(7), .device = "test", .tool = "test" };
const other_writer: Writer = .{ .id = @splat(9), .device = "elsewhere", .tool = "test" };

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
    const w = try prepareWrite(&h, gpa, test_writer, 1, .save);
    defer gpa.free(w);
    h.markSaved();
    try testing.expect(!h.isDirty());
    // Undoing below the save point is unsaved; redoing back to it is not.
    _ = try h.undo(&m);
    try testing.expect(h.isDirty());
    _ = try h.redoStep(&m);
    try testing.expect(!h.isDirty());

    var o = try openFile(gpa, w);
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
    try testing.expectEqual(0, o.model.panels.items[c].art.items.len);
    // A damaged checkpoint cannot open at all.
    const bad = try gpa.dupe(u8, bytes);
    defer gpa.free(bad);
    bad[native.magic.len + 20] ^= 1;
    try testing.expectError(error.BadChecksum, openFile(gpa, bad));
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
    const g = try m.addGrid(.{ .panel = p }, .{ .x = 10, .y = 20 }, .{ .cols = 1, .rows = 1, .pitch_x = model.measure.mm(12), .pitch_y = model.measure.mm(12) });
    const st = try m.addStamp(.{ .panel = p }, g, .{ .name = "Keys", .prototype = m.protoRef(key), .w = measure.mm(8), .h = measure.mm(8) });
    const k = try m.addInstance(.{ .panel = p }, g, st, 0, 0);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    const sheet = try h.do(&m, .makeSheet, .{ "Legends", m.panels.items[p].grids.items[g].id });
    _ = try h.do(&m, .setSheetCell, .{ sheet, 1, 1, "ENTER" });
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
    try testing.expectEqualStrings("", o.model.sheets.items[0].gridCell(1, 1));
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
    _ = try h.do(&m, .setSheetCell, .{ sheet, 1, 1, "1" });
    _ = try h.do(&m, .setSheetCell, .{ sheet, 2, 1, "2" });
    const Ids = struct {
        rows: [8]@import("graven_core").Id = @splat(.none),
        cols: [8]@import("graven_core").Id = @splat(.none),
        fn of(md: *const Model) @This() {
            var x: @This() = .{};
            const sh = md.sheets.items[md.sheets.items.len - 1];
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
    h.markSaved();
    // Unsaved steps with other views: they are the ones read back.
    _ = try h.do(&m, .setCanvasUnits, .{.inch});
    h.views = "second";
    const w = try prepareWrite(&h, gpa, test_writer, 2, .autosave);
    defer gpa.free(w);
    var o = try openFile(gpa, w);
    defer o.model.deinit();
    defer o.history.deinit();
    try testing.expectEqualStrings("second", o.views);
    try testing.expect(o.unsaved != null);
}

test "a read-only file says so when opened; a file with no flag is writable" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    _ = try h.do(&m, .startCanvas, .{.mm});
    var w = try prepareWrite(&h, gpa, test_writer, 1, .save);
    {
        defer gpa.free(w);
        var o = try openFile(gpa, w);
        defer o.model.deinit();
        defer o.history.deinit();
        try testing.expect(!o.history.read_only);
    }
    h.read_only = true;
    w = try prepareWrite(&h, gpa, test_writer, 2, .save);
    defer gpa.free(w);
    var o = try openFile(gpa, w);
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
    const w = try prepareWrite(&h, gpa, test_writer, 1, .save);
    defer gpa.free(w);
    var o = try openFile(gpa, w);
    defer o.model.deinit();
    defer o.history.deinit();
    try testing.expectEqualStrings("Eddy", o.history.title);
    try testing.expectEqualStrings("A 6 HP Eurorack panel", o.history.description);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const meta = readMeta(arena.allocator(), w).?;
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
    const p = try h.do(&m, .placePanel, .{"Panel 1", .{ .space = m.spaceRef(0), .w = model.measure.mm(50), .h = model.measure.mm(30) }, @import("graven_geom").Point{ .x = 0, .y = 0 } });
    try h.do(&m, .renamePanel, .{ p, "Plate" });
    try h.do(&m, .setPanelSize, .{ p, model.measure.mm(128), model.measure.mm(62) });
    const st = try h.do(&m, .addStyle, .{ "s", model.StyleSize{} });
    try h.do(&m, .setLinePitch, .{ st, @as(?f64, 1.5) });
    const key = try h.do(&m, .addPrototype, .{"key", model.PrototypeSpec{ .unit = 19.05 }});
    const r = try h.do(&m, .addTracks, .{ .{ .panel = p }, Model.Tracks{ .name = "Tracks 1", .origin = .{ .x = 5, .y = 25 }, .prototype = key, .count = 1, .length = 4, .pitch = 19.05 } });
    try h.do(&m, .renameRegion, .{ .{ .panel = p }, r, "keys" });
    try h.do(&m, .moveRegion, .{ .{ .panel = p }, r, .{ .x = 10, .y = 20 } });
    try h.do(&m, .setRegionSize, .{ .{ .panel = p }, r, 4, 1 });
    _ = try h.do(&m, .insertTile, .{ .{ .panel = p }, r, 0, key, 1 });
    _ = try h.do(&m, .insertTile, .{ .{ .panel = p }, r, 1, key, 1 });
    try h.do(&m, .setItemGap, .{ .{ .panel = p }, r, 1, 0.25 });
    _ = try h.do(&m, .nameKeysInOrder, .{ .{ .panel = p }, r, "K" });
    try h.do(&m, .setPanelFab, .{ p, model.Fab{ .thickness = model.lengthMm(2), .layers = &.{.{ .name = "Base", .source = .edge, .op = .{ .add = .{ .name = "black", .color = .hex("#1e1e1e") } } }} } });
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
    const p = try h.do(&m, .placePanel, .{"Plate", .{ .space = m.spaceRef(0), .w = model.measure.mm(50), .h = model.measure.mm(30) }, @import("graven_geom").Point{ .x = 0, .y = 0 } });
    const pid = m.panels.items[p].id;
    try h.do(&m, .setPanelFab, .{ p, model.Fab{ .thickness = model.lengthMm(2), .layers = &.{ .{ .name = "Plate", .source = .edge, .op = .{ .add = .{ .name = "black", .color = .hex("#1e1e1e") } } }, .{ .name = "Legends", .source = .{ .text = "" }, .depth = model.measure.mm(0.1), .op = .subtract } } } });
    const mat = try h.do(&m, .addMaterial, .{model.manufacture.libraryMaterial("Aluminium 5052, black anodised").?});
    const jet = try h.do(&m, .addProcess, .{model.process.builtin("Generic waterjet").?});
    const eng = try h.do(&m, .addProcess, .{model.process.builtin("Generic laser engraver").?});
    const plan = try h.do(&m, .addPlan, .{model.manufacture.Plan{
        .name = "Production",
        .parts = &.{.{ .panel = m.refFor(model.Panel, pid), .material = m.refFor(model.manufacture.DocMaterial, mat) }},
        .operations = &.{
            .{ .name = "Engrave", .process = m.refFor(model.Process, eng), .targets = &.{.{ .panel = m.refFor(model.Panel, pid), .layer = "Legends", .colour = .{ .name = "bare aluminium", .color = .hex("#c8ccd0") } }} },
            .{ .name = "Cut", .process = m.refFor(model.Process, jet), .targets = &.{.{ .panel = m.refFor(model.Panel, pid), .layer = "Plate" }} },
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
    try testing.expectEqual(second, model.refId(o.model.active_plan));
    const back = o.model.plans.items[o.model.planIndex(plan).?];
    try testing.expectEqualStrings("Engrave", back.operations[0].name);
    try testing.expectEqualStrings("bare aluminium", back.operations[0].targets[0].colour.?.name);
    // Undone: the first plan active again, then the second gone.
    _ = try o.history.undo(&o.model);
    try testing.expectEqual(plan, model.refId(o.model.active_plan));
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
    sh.pitch_x = model.measure.mm(11.43);
    try h.do(&m, .setGridShape, .{ P{ .panel = c }, gi, sh, .remove });
    try testing.expectApproxEqAbs(11.43, model.measure.mmOf(m.gridShape(.{ .panel = c }, gi).pitch_x), 1e-9);
    try h.rebuild(&m);
    try testing.expectApproxEqAbs(11.43, model.measure.mmOf(m.gridShape(.{ .panel = c }, gi).pitch_x), 1e-9);
}

test "a tile track's size in u is a formula, kept in the file" {
    const gpa = testing.allocator;
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    const c = try m.addPanel("Panel", 200, 200);
    const ri = try m.addRegion(.{ .panel = c }, "Row1", .{ .length = model.measure.mm(4 * 19.05), .depth = model.measure.mm(19.05), .u = model.measure.mm(19.05), .kind = .track }, .{ .x = 0, .y = 50 });
    try testing.expectEqualStrings("=4*u", m.trackSizeFormula(.{ .panel = c }, ri, "length").?);
    var h: History = .init(gpa);
    defer h.deinit();
    try h.reset(&m);
    const w = try prepareWrite(&h, gpa, test_writer, 1, .save);
    defer gpa.free(w);
    var o = try openFile(gpa, w);
    defer o.model.deinit();
    defer o.history.deinit();
    try testing.expectEqualStrings("=4*u", o.model.trackSizeFormula(.{ .panel = c }, ri, "length").?);
}

/// Fields the type table is without for a while, as an older Graven's is.
const Older = struct {
    const space_list = layout.space_list;
    const names = .{ .{ model.Panel, "margins" }, .{ model.Panel, "holder" }, .{ model.Space, "grid_spacing" }, .{ model.DocumentRoot, "metadata" } };

    fn set(hidden: bool) void {
        const r = space_list.registry();
        inline for (names) |n| {
            const fields = r.get(r.idOf(n[0]).?).?.type.@"struct".fields;
            const f = @constCast(&fields[std.meta.fieldIndex(n[0], n[1]).?]);
            f.name = if (hidden) "(a newer Graven's)" else n[1];
            f.notes.unsaved = hidden;
        }
    }
};

test "a newer Graven's file edited here: what this one does not know stays in it, through undo and copies" {
    const gpa = testing.allocator;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var m: Model = .init(gpa);
    defer m.deinit();
    _ = try m.startCanvas(.mm);
    for ([_][]const u8{ "one", "two", "three" }) |n| _ = try m.addPanel(n, 100, 60);
    _ = try m.giveIds();
    m.panels.items[0].margins = .all(3);
    m.panels.items[2].margins = .all(7);
    m.panels.items[0].holder = m.refFor(model.Panel, m.panels.items[1].id);
    m.panels.items[2].holder = m.refFor(model.Panel, m.panels.items[0].id);
    m.spaces.items[0].grid_spacing = 2.5;
    m.metadata.licence = "CERN-OHL-S-2.0";
    // A kind of entry only a newer one has, which refers to a panel.
    m.kept_parts = &.{.{ .kind = "holograms", .id = 7, .obj = blk: {
        const o = try Older.space_list.documentObject(m.arena.allocator(), .{});
        Older.space_list.documentOf(o).?.metadata.title = "hologram";
        break :blk o;
    } }};
    const newer = try archive.write(gpa, &m, .{}, "");
    defer gpa.free(newer);

    const saved, const undone, const copied = blk: {
        Older.set(true);
        defer Older.set(false);
        var o = try openFile(gpa, newer);
        defer o.model.deinit();
        defer o.history.deinit();
        try testing.expectEqual(1, o.model.kept_parts.len);
        try testing.expectEqualStrings("", o.model.metadata.licence);
        try testing.expect(o.model.panels.items[0].holder.obj() == null);
        // Untouched, by a job from its copy.
        var c = try native.Copy.take(gpa, &o.model);
        var job = try c.open();
        defer job.deinit();
        const copied = try archive.write(a, &job, .{}, "");
        // Edited: one renamed, the second gone.
        try o.history.do(&o.model, .renamePanel, .{ 0, "first" });
        try o.history.do(&o.model, .removePanel, .{1});
        const saved = try archive.write(a, &o.model, .{}, "");
        // And both taken back.
        try testing.expect(try o.history.undo(&o.model));
        try testing.expect(try o.history.undo(&o.model));
        break :blk .{ saved, try archive.write(a, &o.model, .{}, ""), copied };
    };
    const x = try native.encode(gpa, &m);
    defer gpa.free(x);
    for ([_][]const u8{ copied, undone }) |bytes| {
        var b = (try archive.read(gpa, a, bytes)).model;
        defer b.deinit();
        const y = try native.encode(gpa, &b);
        defer gpa.free(y);
        try testing.expectEqualSlices(u8, x, y);
    }
    var e = (try archive.read(gpa, a, saved)).model;
    defer e.deinit();
    try testing.expectEqual(2, e.panels.items.len);
    try testing.expectEqualStrings("first", e.nameOf(e.panels.items[0]));
    try testing.expectEqual(3, measure.mmOf(e.panels.items[0].margins.left));
    try testing.expectEqual(7, measure.mmOf(e.panels.items[1].margins.left));
    try testing.expectEqual(2.5, e.spaces.items[0].grid_spacing);
    try testing.expectEqualStrings("CERN-OHL-S-2.0", e.metadata.licence);
    // What held the second panel is none; what held the first holds it.
    try testing.expect(e.panels.items[0].holder.obj() == null);
    try testing.expectEqual(e.panels.items[0].id, model.refId(e.panels.items[1].holder));
    try testing.expectEqualStrings("holograms", e.kept_parts[0].kind);
    try testing.expectEqualStrings("hologram", Older.space_list.documentOf(e.kept_parts[0].obj.?).?.metadata.title);
}
