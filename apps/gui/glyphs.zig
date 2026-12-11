//! Glyphs drawn from multi-channel signed distance fields (see
//! `geom.msdf`): the canvas's display path for text.
//!
//! Each glyph's field is made once (per face and glyph). For the size it is
//! shown at and the weight it is grown by, the field is sampled into an
//! ordinary coverage raster, packed into an atlas page (a texture); every
//! occurrence of that glyph at that size and weight is a textured quad with
//! its own transform, rotation included. Sizes go in quarter octaves and
//! growth in eighths of a pixel, so neighbouring zooms and weights share
//! rasters; the quad is drawn at the exact size, the texture stretched by
//! at most a few percent.
//!
//! Exact outlines stay the truth: export and design-rule checks never use
//! this. Glyphs shown larger than `max_px` are drawn from their outlines.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const platform = @import("graven_platform");
const geom = layout.geom;

const Allocator = std.mem.Allocator;

/// Texels per cap height in a glyph's field, and its range in texels, at
/// resolution level 0; each level doubles both (the range stays an eighth
/// of the cap height, so growth up to that can be drawn). A field must
/// have at least a texel for every two pixels it is drawn at, or details
/// thinner than a texel (a gap a grown stroke nearly closes) break up:
/// level 0 to a 64 px cap height, 1 to 128, 2 past that.
const field_texels = 32.0;
const field_range = 4.0;
const max_level = 2;

fn levelFor(cap_px: f64) u2 {
    var level: u2 = 0;
    while (level < max_level and cap_px > field_texels * 2 * @as(f64, @floatFromInt(@as(u32, 1) << level))) level += 1;
    return level;
}
/// An atlas page's side, pixels. Pages past `max_pages` are made only while
/// every page holds a raster drawn this frame (up to `hard_max_pages`);
/// otherwise the least recently drawn page is emptied and filled again.
const page_side = 1024;
const max_pages = 8;
const hard_max_pages = 16;
/// Fields kept, bytes: past it the least recently used are forgotten (down
/// to three quarters of it), never one used this frame.
const field_budget = 128 << 20;
/// Glyphs drawn larger than this (raster height, pixels) are drawn exactly.
pub const max_px = 256.0;

/// The most glyphs a grapheme is rastered with besides its first; a longer
/// one is drawn exactly.
pub const max_marks = 7;

const FieldKey = struct { face: *layout.Face, gid: u32, level: u2 };
const SlotKey = struct {
    face: *layout.Face,
    gid: u32,
    /// The field level it was made from: a coarser one stands in while the
    /// right one is made.
    level: u2 = 0,
    size: i16,
    grow: i16,
    /// Upright on the pixel grid (see `Atlas.alignedSlot`): its horizontal
    /// phase in quarter pixels; else 255.
    phase: u8 = 255,
    /// The grapheme's other glyphs (`marksKey`): 0 for a grapheme of one
    /// glyph.
    marks: u64 = 0,
};

/// A glyph of a grapheme other than its first: its face, glyph and where
/// it sits, as a map from its font units to the first glyph's. The unit of
/// raster caching is one grapheme (a Unicode extended grapheme cluster,
/// UAX #29: a letter, a base and its combining marks, an icon), never a
/// word or run (the owner, 2026-12-11): it is rastered whole, into one
/// raster, and drawn as one quad, so each grapheme is cached once and
/// reused wherever it appears.
pub const Mark = struct {
    face: *layout.Face,
    gid: u32,
    rel: geom.Affine,
};

/// The key for a grapheme's marks: their faces, glyphs and placement (to a
/// 64th of a font unit), hashed; 0 for none.
fn marksKey(marks: []const Mark) u64 {
    if (marks.len == 0) return 0;
    var h: std.hash.Wyhash = .init(0x67726176);
    for (marks) |mk| {
        h.update(std.mem.asBytes(&@intFromPtr(mk.face)));
        h.update(std.mem.asBytes(&mk.gid));
        const r = mk.rel;
        for ([_]f64{ r.a * 1e6, r.b * 1e6, r.c * 1e6, r.d * 1e6, r.e * 64, r.f * 64 }) |v| {
            const q: i64 = @intFromFloat(std.math.clamp(@round(v), -1e15, 1e15));
            h.update(std.mem.asBytes(&q));
        }
    }
    const k = h.final();
    return if (k == 0) 1 else k;
}

/// The ink bounds of a grapheme in its first glyph's font units: its first
/// glyph and its `marks`; empty when all are blank.
pub fn graphemeBounds(face: *layout.Face, gid: u32, marks: []const Mark) !geom.Box {
    var b = (try face.outline(gid)).bounds();
    for (marks) |mk| {
        const mb = (try mk.face.outline(mk.gid)).bounds();
        if (mb.isEmpty()) continue;
        for ([_]geom.Point{ .{ .x = mb.x0, .y = mb.y0 }, .{ .x = mb.x1, .y = mb.y0 }, .{ .x = mb.x1, .y = mb.y1 }, .{ .x = mb.x0, .y = mb.y1 } }) |c| {
            const q = mk.rel.apply(c);
            if (b.isEmpty()) {
                b = .{ .x0 = q.x, .y0 = q.y, .x1 = q.x, .y1 = q.y };
            } else {
                b.x0 = @min(b.x0, q.x);
                b.y0 = @min(b.y0, q.y);
                b.x1 = @max(b.x1, q.x);
                b.y1 = @max(b.y1, q.y);
            }
        }
    }
    return b;
}

/// A mark's field, ready to raster: the map from the first glyph's font
/// units to the mark's, and the mark's font units per first-glyph unit.
const MarkField = struct {
    field: geom.msdf.Field,
    to_mark: geom.Affine,
    k: f64,
};

/// Coverage is raised to 1/gamma before it is stored: above 1 darkens the
/// antialiased edge pixels, as text renderers do so small text holds its
/// weight. GRAVEN_TEXT_GAMMA overrides it.
pub var gamma: f64 = 2.2;

/// Stem darkening, as FreeType and macOS do for small text: strokes grown by
/// up to this many pixels at small sizes, fading to none at a cap height of
/// `darken_until` pixels. Display only. GRAVEN_TEXT_DARKEN overrides it
/// (0: none).
pub var darken: f64 = 0;
pub const darken_until = 32.0;

fn darkening(cap_px: f64) f64 {
    return darken * std.math.clamp(1 - cap_px / darken_until, 0, 1);
}

/// Where a raster lies in the atlas, and what it covers.
pub const Slot = struct {
    page: u16,
    /// Its pixels in the page.
    x: u16,
    y: u16,
    w: u16,
    h: u16,
    /// The font-unit point at its bottom-left corner, and font units per
    /// pixel.
    origin: geom.Point,
    unit: f64,
    /// An upright raster made on the pixel grid: its bottom-left corner in
    /// whole pixels from the pixel holding the glyph's origin (right, and
    /// down from the baseline's row: positive below).
    aligned: ?struct { left: i32, bottom: i32 } = null,
};

const Page = struct {
    pixels: []dvui.Color.PMA,
    texture: ?dvui.Texture = null,
    /// Shelf packing: the current shelf's top and height, and the next x.
    shelf_y: u32 = 0,
    shelf_h: u32 = 0,
    next_x: u32 = 0,
    dirty: bool = false,
    /// The rows changed since the last upload (`dirty`): only they are sent.
    dirty_y0: u32 = page_side,
    dirty_y1: u32 = 0,
    /// The frame a raster on it was last drawn (see `Atlas.frame`).
    used: u32 = 0,
};

/// Makes glyph fields on threads of its own, so the drawing thread never
/// waits on one: requests go in a queue, finished fields come back to be
/// collected at the start of a frame, and `wake` asks for the frame that
/// shows them.
pub const FieldMaker = struct {
    gpa: Allocator,
    io: std.Io,
    wake: *const fn () void,
    mutex: std.Io.Mutex = .init,
    cond: std.Io.Condition = .init,
    threads: [4]?std.Thread = .{ null, null, null, null },
    queue: std.ArrayList(Request) = .empty,
    done: std.ArrayList(Done) = .empty,
    stop: bool = false,

    const Request = struct {
        key: FieldKey,
        generation: u32,
        /// Its own copy of the outline (the face's cache is the drawing
        /// thread's), freed with it.
        arena: std.heap.ArenaAllocator,
        outline: geom.Region,
        opts: geom.msdf.Options,
    };
    const Done = struct { key: FieldKey, generation: u32, field: ?geom.msdf.Field };

    fn submit(fm: *FieldMaker, r: Request) void {
        fm.mutex.lockUncancelable(fm.io);
        defer fm.mutex.unlock(fm.io);
        fm.queue.append(fm.gpa, r) catch {
            var rr = r;
            rr.arena.deinit();
            return;
        };
        if (fm.threads[0] == null) {
            const n = @min(fm.threads.len, @max(1, (std.Thread.getCpuCount() catch 2) -| 1));
            for (fm.threads[0..n]) |*t| t.* = std.Thread.spawn(.{}, loop, .{fm}) catch null;
        }
        fm.cond.signal(fm.io);
    }

    fn loop(fm: *FieldMaker) void {
        while (true) {
            fm.mutex.lockUncancelable(fm.io);
            while (fm.queue.items.len == 0 and !fm.stop) fm.cond.waitUncancelable(fm.io, &fm.mutex);
            if (fm.stop) {
                fm.mutex.unlock(fm.io);
                return;
            }
            // The newest first: what was asked for last is most likely
            // still in view.
            var r = fm.queue.pop().?;
            fm.mutex.unlock(fm.io);

            const f = geom.msdf.generate(fm.gpa, r.outline, r.opts) catch null;
            r.arena.deinit();

            fm.mutex.lockUncancelable(fm.io);
            fm.done.append(fm.gpa, .{ .key = r.key, .generation = r.generation, .field = f }) catch {
                if (f) |ff| ff.deinit(fm.gpa);
            };
            fm.mutex.unlock(fm.io);
            fm.wake();
        }
    }

    /// Stops the threads (each finishes the field it is making) and frees
    /// what is queued or done.
    fn deinit(fm: *FieldMaker) void {
        fm.mutex.lockUncancelable(fm.io);
        fm.stop = true;
        fm.cond.broadcast(fm.io);
        fm.mutex.unlock(fm.io);
        for (&fm.threads) |*t| if (t.*) |th| {
            th.join();
            t.* = null;
        };
        for (fm.queue.items) |*r| r.arena.deinit();
        fm.queue.deinit(fm.gpa);
        for (fm.done.items) |d| if (d.field) |f| f.deinit(fm.gpa);
        fm.done.deinit(fm.gpa);
    }
};

pub const Atlas = struct {
    gpa: Allocator,
    /// Made off the drawing thread when set (see `startMaker`); else made
    /// where asked for.
    maker: ?*FieldMaker = null,
    /// Fields asked of the maker and not yet back.
    pending: std.AutoHashMapUnmanaged(FieldKey, void) = .empty,
    /// Bumped when the fields are forgotten: fields made for an older
    /// generation (of faces since freed) are dropped when they come back.
    generation: u32 = 0,
    fields: std.AutoHashMapUnmanaged(FieldKey, Kept) = .empty,
    /// The fields' sizes together, bytes.
    field_bytes: usize = 0,
    slots: std.AutoHashMapUnmanaged(SlotKey, ?Slot) = .empty,
    pages: std.ArrayList(Page) = .empty,
    /// The page being filled.
    current: usize = 0,
    /// Counts frames (`beginFrame`): what was used when, for eviction.
    frame: u32 = 1,
    /// Counters: fields made, rasters made, pages emptied for reuse, fields
    /// forgotten.
    made_fields: usize = 0,
    made_rasters: usize = 0,
    evicted_pages: usize = 0,
    evicted_fields: usize = 0,
    /// Drawing-thread time this frame, ns: rastering, uploading pages.
    raster_ns: u64 = 0,
    upload_ns: u64 = 0,
    /// Coverage to stored value under `gamma` (made for `lut_gamma`).
    lut: [256]u8 = undefined,
    lut_gamma: f64 = -1,

    /// A field kept, and the frame it was last used.
    const Kept = struct { field: ?geom.msdf.Field, used: u32 };

    pub fn init(gpa: Allocator) Atlas {
        return .{ .gpa = gpa };
    }

    /// Makes fields off the drawing thread from now on; `wake` is called
    /// when some are ready.
    pub fn startMaker(at: *Atlas, io: std.Io, wake: *const fn () void) void {
        if (at.maker != null) return;
        const fm = at.gpa.create(FieldMaker) catch return;
        fm.* = .{ .gpa = at.gpa, .io = io, .wake = wake };
        at.maker = fm;
    }

    /// Starts a frame: what is drawn from now on counts as used in it.
    /// Takes in the fields made since the last; true if any came.
    pub fn beginFrame(at: *Atlas) bool {
        at.frame +%= 1;
        if (at.frame == 0) at.frame = 1;
        at.raster_ns = 0;
        at.upload_ns = 0;
        return at.collect();
    }

    /// Takes in the fields made since the last frame; true if any came.
    fn collect(at: *Atlas) bool {
        const fm = at.maker orelse return false;
        fm.mutex.lockUncancelable(fm.io);
        defer fm.mutex.unlock(fm.io);
        const any = fm.done.items.len > 0;
        for (fm.done.items) |d| {
            if (d.generation != at.generation) {
                if (d.field) |f| f.deinit(at.gpa);
                continue;
            }
            _ = at.pending.remove(d.key);
            at.keep(d.key, d.field);
        }
        fm.done.clearRetainingCapacity();
        if (any) at.trimFields();
        return any;
    }

    fn fieldSize(f: ?geom.msdf.Field) usize {
        return if (f) |ff| ff.data.len * @sizeOf(f32) else 0;
    }

    /// Keeps a field made (freed if it cannot be kept).
    fn keep(at: *Atlas, key: FieldKey, f: ?geom.msdf.Field) void {
        const gop = at.fields.getOrPut(at.gpa, key) catch {
            if (f) |ff| ff.deinit(at.gpa);
            return;
        };
        if (gop.found_existing) {
            at.field_bytes -= fieldSize(gop.value_ptr.field);
            if (gop.value_ptr.field) |old| old.deinit(at.gpa);
        }
        gop.value_ptr.* = .{ .field = f, .used = at.frame };
        at.field_bytes += fieldSize(f);
        at.made_fields += 1;
    }

    /// The field kept for `key`, marked used this frame.
    fn kept(at: *Atlas, key: FieldKey) ??geom.msdf.Field {
        const k = at.fields.getPtr(key) orelse return null;
        k.used = at.frame;
        return k.field;
    }

    /// Past the budget: forgets the least recently used fields (not those
    /// used this frame) down to three quarters of it.
    fn trimFields(at: *Atlas) void {
        if (at.field_bytes <= field_budget) return;
        const Old = struct { used: u32, key: FieldKey };
        var olds: std.ArrayList(Old) = .empty;
        defer olds.deinit(at.gpa);
        var it = at.fields.iterator();
        while (it.next()) |e| {
            if (e.value_ptr.used == at.frame or e.value_ptr.field == null) continue;
            olds.append(at.gpa, .{ .used = e.value_ptr.used, .key = e.key_ptr.* }) catch return;
        }
        std.mem.sortUnstable(Old, olds.items, {}, struct {
            fn lt(_: void, a: Old, b: Old) bool {
                return a.used < b.used;
            }
        }.lt);
        for (olds.items) |o| {
            if (at.field_bytes <= field_budget / 4 * 3) break;
            const e = at.fields.fetchRemove(o.key) orelse continue;
            at.field_bytes -= fieldSize(e.value.field);
            if (e.value.field) |f| f.deinit(at.gpa);
            at.evicted_fields += 1;
        }
    }

    /// Frees the atlas's memory; its textures go with the window.
    pub fn deinit(at: *Atlas) void {
        if (at.maker) |fm| {
            fm.deinit();
            at.gpa.destroy(fm);
            at.maker = null;
        }
        for (at.pages.items) |*p| p.texture = null;
        at.clear(true);
        at.pending.deinit(at.gpa);
        at.fields.deinit(at.gpa);
        at.slots.deinit(at.gpa);
        at.pages.deinit(at.gpa);
    }

    /// Forgets every raster (and, with `fields`, every field): when the
    /// faces change (their pointers key the cache) or the atlas is full.
    pub fn clear(at: *Atlas, fields: bool) void {
        for (at.pages.items) |p| {
            if (p.texture) |t| dvui.Texture.destroyLater(t);
            at.gpa.free(p.pixels);
        }
        at.pages.clearRetainingCapacity();
        at.current = 0;
        at.slots.clearRetainingCapacity();
        if (fields) {
            var it = at.fields.valueIterator();
            while (it.next()) |k| if (k.field) |ff| ff.deinit(at.gpa);
            at.fields.clearRetainingCapacity();
            at.field_bytes = 0;
            at.pending.clearRetainingCapacity();
            at.generation +%= 1;
        }
    }

    /// A field for `gid` at `level`, or the finest coarser one made while
    /// it is being made (the level used is returned); error.Pending when
    /// none is ready yet. Made off the drawing thread when there is a maker.
    fn field(at: *Atlas, face: *layout.Face, gid: u32, level: u2) !struct { field: ?geom.msdf.Field, level: u2 } {
        const key: FieldKey = .{ .face = face, .gid = gid, .level = level };
        if (at.kept(key)) |f| return .{ .field = f, .level = level };
        const o = try face.outline(gid);
        const cap = (try face.capHeight()) orelse @as(f64, @floatFromInt(face.upem)) * 0.7;
        const k: f64 = @floatFromInt(@as(u32, 1) << level);
        const opts: geom.msdf.Options = .{ .scale = field_texels * k / cap, .range = field_range * k };
        const fm = at.maker orelse {
            const f: ?geom.msdf.Field = if (o.wires.len == 0) null else try geom.msdf.generate(at.gpa, o, opts);
            at.keep(key, f);
            at.trimFields();
            return .{ .field = f, .level = level };
        };
        if (o.wires.len == 0) {
            at.keep(key, null);
            return .{ .field = null, .level = level };
        }
        if (!at.pending.contains(key)) {
            // The maker's own copy of the outline.
            var arena: std.heap.ArenaAllocator = .init(at.gpa);
            const copy = copyOutline(arena.allocator(), o) catch {
                arena.deinit();
                return error.OutOfMemory;
            };
            try at.pending.put(at.gpa, key, {});
            fm.submit(.{ .key = key, .generation = at.generation, .arena = arena, .outline = copy, .opts = opts });
        }
        // Meanwhile, the finest coarser field made.
        var lv = level;
        while (lv > 0) {
            lv -= 1;
            if (at.kept(.{ .face = face, .gid = gid, .level = lv })) |f| return .{ .field = f, .level = lv };
        }
        return error.Pending;
    }

    /// The raster of `gid` in `face` at `px_per_unit` pixels per font unit,
    /// grown by `grow` font units; null for a blank glyph, or one too large
    /// to raster (draw it exactly).
    pub fn slot(at: *Atlas, face: *layout.Face, gid: u32, px_per_unit: f64, grow: f64) !?Slot {
        return at.graphemeSlot(face, gid, &.{}, px_per_unit, grow);
    }

    /// The raster of a grapheme: `gid` in `face` and its `marks`, whole, as
    /// `slot`.
    pub fn graphemeSlot(at: *Atlas, face: *layout.Face, gid: u32, marks: []const Mark, px_per_unit: f64, grow: f64) !?Slot {
        if (!(px_per_unit > 0)) return null;
        // Quarter octaves of size, eighths of a pixel of growth.
        const size_step: i16 = @intFromFloat(@round(4 * std.math.log2(px_per_unit)));
        const s = std.math.pow(f64, 2, @as(f64, @floatFromInt(size_step)) / 4);
        const cap0 = (try face.capHeight()) orelse @as(f64, @floatFromInt(face.upem)) * 0.7;
        const grow_step: i16 = @intFromFloat(@round((@max(0, grow) * s + darkening(cap0 * s)) * 8));
        const want = levelFor(cap0 * s);
        // A raster made already at the right level: no field needed.
        const want_key: SlotKey = .{ .face = face, .gid = gid, .size = size_step, .grow = grow_step, .level = want, .marks = marksKey(marks) };
        if (at.slots.get(want_key)) |sl| return at.touch(sl);

        const g = @as(f64, @floatFromInt(grow_step)) / 8 / s;
        const b = try graphemeBounds(face, gid, marks);
        if (b.isEmpty()) {
            try at.slots.put(at.gpa, want_key, null);
            return null;
        }
        const unit = 1 / s;
        // A pixel of margin all round, past the growth.
        const w: u32 = @intFromFloat(@ceil((b.width() + 2 * g) * s + 2));
        const h: u32 = @intFromFloat(@ceil((b.height() + 2 * g) * s + 2));
        if (@as(f64, @floatFromInt(@max(w, h))) > max_px) return null;
        const got = try at.field(face, gid, want);
        var key = want_key;
        key.level = got.level;
        if (at.slots.get(key)) |sl| return at.touch(sl);
        var mf_buf: [max_marks]MarkField = undefined;
        const mfs = try at.markFields(marks, got.level, &mf_buf);
        if (got.field == null and mfs.len == 0) {
            try at.slots.put(at.gpa, key, null);
            return null;
        }
        const origin: geom.Point = .{ .x = b.x0 - g - unit, .y = b.y0 - g - unit };

        const sl = try at.raster(got.field, mfs, w, h, .{ .a = unit, .d = unit, .e = origin.x, .f = origin.y }, unit, g, origin, unit);
        try at.slots.put(at.gpa, key, sl);
        return sl;
    }

    /// The raster of `gid` for an upright glyph drawn at `px_per_unit`
    /// pixels per font unit, grown by `grow` font units, its origin
    /// `phase` quarter pixels right of a pixel's left edge, its baseline on
    /// a pixel row; made on that pixel grid at its exact size, so it is
    /// drawn texel for pixel, nothing resampled. Its height is fitted too:
    /// the cap height a whole number of pixels, so the baseline and the
    /// cap line both lie on pixel rows. Null as `slot`.
    pub fn alignedSlot(at: *Atlas, face: *layout.Face, gid: u32, px_per_unit: f64, grow: f64, phase: u2) !?Slot {
        return at.alignedGraphemeSlot(face, gid, &.{}, px_per_unit, grow, phase);
    }

    /// The aligned raster of a grapheme: `gid` in `face` and its `marks`,
    /// whole, as `alignedSlot`.
    pub fn alignedGraphemeSlot(at: *Atlas, face: *layout.Face, gid: u32, marks: []const Mark, px_per_unit: f64, grow: f64, phase: u2) !?Slot {
        if (!(px_per_unit > 0)) return null;
        // Sizes in 64ths of an octave: the quad is stretched by at most a
        // quarter of a percent.
        const size_step: i16 = @intFromFloat(@round(64 * std.math.log2(px_per_unit)));
        const sx = std.math.pow(f64, 2, @as(f64, @floatFromInt(size_step)) / 64);
        const cap0 = (try face.capHeight()) orelse @as(f64, @floatFromInt(face.upem)) * 0.7;
        const grow_step: i16 = @intFromFloat(@round((@max(0, grow) * sx + darkening(cap0 * sx)) * 8));
        const cap = cap0;
        // The cap height on whole pixels (from 4 pixels up).
        const cap_px = cap * sx;
        const want = levelFor(cap_px);
        const want_key: SlotKey = .{ .face = face, .gid = gid, .size = size_step, .grow = grow_step, .phase = phase, .level = want, .marks = marksKey(marks) };
        if (at.slots.get(want_key)) |sl| return at.touch(sl);
        const sy = if (cap_px >= 4) @round(cap_px) / cap else sx;
        const g = @as(f64, @floatFromInt(grow_step)) / 8 / sx;
        const b = try graphemeBounds(face, gid, marks);
        if (b.isEmpty()) {
            try at.slots.put(at.gpa, want_key, null);
            return null;
        }
        // Too large to raster: drawn exactly (decided before a field is made).
        if (@max(b.width(), b.height()) * sx > max_px) return null;
        const ph = @as(f64, @floatFromInt(phase)) / 4;
        // Pixel edges fall at font x = (k - ph) / sx and y = m / sy.
        const k: i32 = @as(i32, @intFromFloat(@floor((b.x0 - g) * sx + ph))) - 1;
        const m: i32 = @as(i32, @intFromFloat(@floor((b.y0 - g) * sy))) - 1;
        const kr: i32 = @as(i32, @intFromFloat(@ceil((b.x1 + g) * sx + ph))) + 1;
        const mt: i32 = @as(i32, @intFromFloat(@ceil((b.y1 + g) * sy))) + 1;
        const w: u32 = @intCast(kr - k);
        const h: u32 = @intCast(mt - m);
        if (@as(f64, @floatFromInt(@max(w, h))) > max_px) return null;
        const got = try at.field(face, gid, want);
        var key = want_key;
        key.level = got.level;
        if (at.slots.get(key)) |sl| return at.touch(sl);
        var mf_buf: [max_marks]MarkField = undefined;
        const mfs = try at.markFields(marks, got.level, &mf_buf);
        if (got.field == null and mfs.len == 0) {
            try at.slots.put(at.gpa, key, null);
            return null;
        }
        const origin: geom.Point = .{ .x = (@as(f64, @floatFromInt(k)) - ph) / sx, .y = @as(f64, @floatFromInt(m)) / sy };
        var sl = try at.raster(got.field, mfs, w, h, .{ .a = 1 / sx, .d = 1 / sy, .e = origin.x, .f = origin.y }, 1 / @sqrt(sx * sy), g, origin, 1 / sx);
        sl.aligned = .{ .left = k, .bottom = -m };
        try at.slots.put(at.gpa, key, sl);
        return sl;
    }

    /// Marks the page of raster `sl` drawn this frame.
    fn touch(at: *Atlas, sl: ?Slot) ?Slot {
        if (sl) |s| at.pages.items[s.page].used = at.frame;
        return sl;
    }

    /// Samples field `f` into a `w` × `h` raster (pixel to font units by
    /// `m`, `px` font units a pixel), grown by `g`, with the gamma, and
    /// packs it.
    /// The fields of a grapheme's `marks` at `level` (the level its first
    /// glyph's raster is made from), blank ones left out; error.Pending
    /// while one is still being made at that level.
    fn markFields(at: *Atlas, marks: []const Mark, level: u2, buf: *[max_marks]MarkField) ![]MarkField {
        if (marks.len > max_marks) return error.TooManyMarks;
        var n: usize = 0;
        for (marks) |mk| {
            const got = try at.field(mk.face, mk.gid, level);
            if (got.level != level) return error.Pending;
            const f = got.field orelse continue;
            const inv = mk.rel.inverse() orelse continue;
            buf[n] = .{ .field = f, .to_mark = inv, .k = 1 / @sqrt(@abs(mk.rel.det())) };
            n += 1;
        }
        return buf[0..n];
    }

    /// Rasters a grapheme: its first glyph's field `f` (null when blank) and
    /// its marks' `mfs`, each mapped from the raster's pixels by `m` (then
    /// its own map), into one coverage raster: the most coverage of any.
    fn raster(at: *Atlas, f: ?geom.msdf.Field, mfs: []const MarkField, w: u32, h: u32, m: geom.Affine, px: f64, g: f64, origin: geom.Point, unit: f64) !Slot {
        const t0 = platform.monotonicNs();
        defer at.raster_ns += @intCast(@max(0, platform.monotonicNs() - t0));
        const place = try at.pack(w, h);
        var arena: std.heap.ArenaAllocator = .init(at.gpa);
        defer arena.deinit();
        const cov = if (f) |ff| try ff.rasterize(arena.allocator(), w, h, m, px, g) else blk: {
            const z = try arena.allocator().alloc(u8, @as(usize, w) * h);
            @memset(z, 0);
            break :blk z;
        };
        for (mfs) |mf| {
            const c2 = try mf.field.rasterize(arena.allocator(), w, h, m.then(mf.to_mark), px * mf.k, g * mf.k);
            for (cov, c2) |*a, b| a.* = @max(a.*, b);
        }
        const page = &at.pages.items[place.page];
        if (at.lut_gamma != gamma) {
            const inv = 1 / gamma;
            for (&at.lut, 0..) |*v, c0| v.* = if (c0 == 0 or c0 == 255 or gamma == 1) @intCast(c0) else @intFromFloat(@round(255 * std.math.pow(f64, @as(f64, @floatFromInt(c0)) / 255, inv)));
            at.lut_gamma = gamma;
        }
        // Rows from the bottom in the raster, from the top in the page.
        for (0..h) |j| for (0..w) |i| {
            const c = at.lut[cov[j * w + i]];
            page.pixels[(place.y + (h - 1 - j)) * page_side + place.x + i] = .{ .r = c, .g = c, .b = c, .a = c };
        };
        page.dirty = true;
        page.dirty_y0 = @min(page.dirty_y0, place.y);
        page.dirty_y1 = @max(page.dirty_y1, place.y + h);
        page.used = at.frame;
        at.made_rasters += 1;
        return .{ .page = @intCast(place.page), .x = @intCast(place.x), .y = @intCast(place.y), .w = @intCast(w), .h = @intCast(h), .origin = origin, .unit = unit };
    }

    /// Room for a `w` × `h` raster (plus a pixel's gap), on a new shelf or
    /// page if need be. When the pages are all full, the least recently
    /// drawn one is emptied and filled again; a page is added past
    /// `max_pages` only while each holds a raster drawn this frame.
    fn pack(at: *Atlas, w: u32, h: u32) !struct { page: usize, x: u32, y: u32 } {
        const gw = w + 1;
        const gh = h + 1;
        if (at.current < at.pages.items.len) {
            const p = &at.pages.items[at.current];
            if (p.next_x + gw > page_side) {
                p.shelf_y += p.shelf_h;
                p.shelf_h = 0;
                p.next_x = 0;
            }
            if (p.shelf_y + gh <= page_side) {
                const x = p.next_x;
                p.next_x += gw;
                p.shelf_h = @max(p.shelf_h, gh);
                return .{ .page = at.current, .x = x, .y = p.shelf_y };
            }
        }
        // The least recently drawn page.
        var lru: usize = 0;
        for (at.pages.items, 0..) |p, i| {
            if (p.used < at.pages.items[lru].used) lru = i;
        }
        const n = at.pages.items.len;
        if (n < max_pages or (n < hard_max_pages and at.pages.items[lru].used == at.frame)) {
            const pixels = try at.gpa.alloc(dvui.Color.PMA, page_side * page_side);
            @memset(pixels, .{ .r = 0, .g = 0, .b = 0, .a = 0 });
            try at.pages.append(at.gpa, .{ .pixels = pixels, .next_x = gw, .shelf_h = gh, .used = at.frame });
            at.current = n;
            return .{ .page = n, .x = 0, .y = 0 };
        }
        at.evictPage(lru);
        at.current = lru;
        const p = &at.pages.items[lru];
        p.next_x = gw;
        p.shelf_h = gh;
        return .{ .page = lru, .x = 0, .y = 0 };
    }

    /// Empties page `i` for reuse: its rasters are forgotten (made again
    /// when next drawn) and its texture made anew, so what was drawn from
    /// the old one this frame keeps its pixels.
    fn evictPage(at: *Atlas, i: usize) void {
        var gone: std.ArrayList(SlotKey) = .empty;
        defer gone.deinit(at.gpa);
        var all = false;
        var it = at.slots.iterator();
        while (it.next()) |e| if (e.value_ptr.*) |sl| {
            if (sl.page == i) gone.append(at.gpa, e.key_ptr.*) catch {
                all = true;
                break;
            };
        };
        // Out of memory for the list: every raster forgotten instead.
        if (all) at.slots.clearRetainingCapacity() else for (gone.items) |k| {
            _ = at.slots.remove(k);
        }
        const p = &at.pages.items[i];
        if (p.texture) |t| dvui.Texture.destroyLater(t);
        p.texture = null;
        @memset(p.pixels, .{ .r = 0, .g = 0, .b = 0, .a = 0 });
        p.shelf_y = 0;
        p.shelf_h = 0;
        p.next_x = 0;
        p.dirty = true;
        p.used = at.frame;
        at.evicted_pages += 1;
    }

    /// Uploads pages changed since they were last drawn. Call before
    /// drawing quads from them.
    pub fn flush(at: *Atlas) void {
        const t0 = platform.monotonicNs();
        defer at.upload_ns += @intCast(@max(0, platform.monotonicNs() - t0));
        for (at.pages.items) |*p| {
            if (!p.dirty and p.texture != null) continue;
            if (p.texture) |*t| {
                // Only the rows changed.
                if (p.dirty_y1 > p.dirty_y0) t.updateSubRect(@ptrCast(p.pixels.ptr), 0, p.dirty_y0, page_side, p.dirty_y1 - p.dirty_y0) catch {};
            } else {
                p.texture = dvui.Texture.create(p.pixels, .{ .width = page_side, .height = page_side, .interpolation = .linear }) catch null;
            }
            p.dirty = false;
            p.dirty_y0 = page_side;
            p.dirty_y1 = 0;
        }
    }

    pub fn texture(at: *const Atlas, page: u16) ?dvui.Texture {
        if (page >= at.pages.items.len) return null;
        return at.pages.items[page].texture;
    }
};

fn copyOutline(a: Allocator, o: geom.Region) Allocator.Error!geom.Region {
    const contours = try a.alloc(geom.Wire, o.wires.len);
    for (o.wires, contours) |c, *d| d.* = .{ .segments = try a.dupe(geom.Segment, c.segments) };
    return .{ .wires = contours };
}

/// A quad to draw: its corners on screen (bottom-left, bottom-right,
/// top-right, top-left of the raster) and its texture coordinates.
pub const Quad = struct {
    page: u16,
    pos: [4]dvui.Point.Physical,
    uv: [4]@Vector(2, f32),
    col: dvui.Color.PMA,
};

/// The quad for slot `sl`, its font units mapped to screen by `to_px`.
pub fn quad(sl: Slot, to_px: anytype, col: dvui.Color.PMA) Quad {
    const wu = @as(f64, @floatFromInt(sl.w)) * sl.unit;
    const hu = @as(f64, @floatFromInt(sl.h)) * sl.unit;
    const o = sl.origin;
    const corners = [4]geom.Point{ o, .{ .x = o.x + wu, .y = o.y }, .{ .x = o.x + wu, .y = o.y + hu }, .{ .x = o.x, .y = o.y + hu } };
    var q: Quad = .{ .page = sl.page, .pos = undefined, .uv = undefined, .col = col };
    for (corners, &q.pos) |c, *p| p.* = to_px.map(c);
    const side: f32 = page_side;
    const ua = @as(f32, @floatFromInt(sl.x)) / side;
    const ub = @as(f32, @floatFromInt(@as(u32, sl.x) + sl.w)) / side;
    // The raster's bottom row is its last in the page.
    const v_top = @as(f32, @floatFromInt(sl.y)) / side;
    const v_bottom = @as(f32, @floatFromInt(@as(u32, sl.y) + sl.h)) / side;
    q.uv = .{ .{ ua, v_bottom }, .{ ub, v_bottom }, .{ ub, v_top }, .{ ua, v_top } };
    return q;
}

/// The quad for aligned slot `sl`: texel for pixel, its glyph's origin in
/// the pixel whose top-left corner is (`px`, `py`) (`py` the baseline's
/// row's bottom edge).
pub fn alignedQuad(sl: Slot, px: f32, py: f32, col: dvui.Color.PMA) Quad {
    return alignedQuadTurned(sl, .upright, px, py, col);
}

/// A quarter turn or mirror of the pixel grid: where the glyph's +x and its
/// "down" (−y) point on the screen, each a whole screen axis (±x or ±y,
/// y down). An aligned raster is drawn texel for pixel in any of the eight,
/// its texels moved, never resampled (the owner, 2026-12-10).
pub const GridTurn = struct {
    /// Screen direction of the glyph's +x.
    u: [2]i2,
    /// Screen direction of the glyph's −y (down its rows).
    v: [2]i2,

    pub const upright: GridTurn = .{ .u = .{ 1, 0 }, .v = .{ 0, 1 } };

    /// The turn for a linear map whose glyph +x goes to screen (`xx`, `xy`)
    /// and glyph +y to (`yx`, `yy`) (screen y down); null unless both are
    /// along screen axes, square to each other and the same length.
    pub fn of(xx: f64, xy: f64, yx: f64, yy: f64) ?GridTurn {
        const len = @max(@abs(xx), @abs(xy));
        if (!(len > 0)) return null;
        const tol = len * 1e-9;
        const ax = axis(xx, xy, tol) orelse return null;
        const ay = axis(-yx, -yy, tol) orelse return null;
        // Square to each other, and the same length (no stretch).
        if (ax[0] * ay[0] + ax[1] * ay[1] != 0) return null;
        const ylen = @max(@abs(yx), @abs(yy));
        if (@abs(ylen - len) > len * 1e-6) return null;
        return .{ .u = ax, .v = ay };
    }

    fn axis(x: f64, y: f64, tol: f64) ?[2]i2 {
        if (@abs(y) <= tol and @abs(x) > tol) return .{ if (x > 0) 1 else -1, 0 };
        if (@abs(x) <= tol and @abs(y) > tol) return .{ 0, if (y > 0) 1 else -1 };
        return null;
    }

    /// Screen point `p` in the turned grid's coordinates (along u, along v).
    pub fn local(t: GridTurn, p: dvui.Point.Physical) [2]f32 {
        return .{
            p.x * @as(f32, @floatFromInt(t.u[0])) + p.y * @as(f32, @floatFromInt(t.u[1])),
            p.x * @as(f32, @floatFromInt(t.v[0])) + p.y * @as(f32, @floatFromInt(t.v[1])),
        };
    }

    /// The screen point at turned-grid coordinates (`a`, `b`).
    pub fn screen(t: GridTurn, a: f32, b: f32) dvui.Point.Physical {
        return .{
            .x = a * @as(f32, @floatFromInt(t.u[0])) + b * @as(f32, @floatFromInt(t.v[0])),
            .y = a * @as(f32, @floatFromInt(t.u[1])) + b * @as(f32, @floatFromInt(t.v[1])),
        };
    }
};

/// The quad for aligned slot `sl` under quarter turn or mirror `t`: as
/// `alignedQuad`, with `px`, `py` in the turned grid's coordinates
/// (`GridTurn.local`); its corners land on whole screen pixels.
pub fn alignedQuadTurned(sl: Slot, t: GridTurn, px: f32, py: f32, col: dvui.Color.PMA) Quad {
    const al = sl.aligned.?;
    const left = px + @as(f32, @floatFromInt(al.left));
    const bottom = py + @as(f32, @floatFromInt(al.bottom));
    const w: f32 = @floatFromInt(sl.w);
    const h: f32 = @floatFromInt(sl.h);
    var q: Quad = .{ .page = sl.page, .col = col, .pos = .{
        t.screen(left, bottom),         t.screen(left + w, bottom),
        t.screen(left + w, bottom - h), t.screen(left, bottom - h),
    }, .uv = undefined };
    const side: f32 = page_side;
    const ua = @as(f32, @floatFromInt(sl.x)) / side;
    const ub = @as(f32, @floatFromInt(@as(u32, sl.x) + sl.w)) / side;
    const v_top = @as(f32, @floatFromInt(sl.y)) / side;
    const v_bottom = @as(f32, @floatFromInt(@as(u32, sl.y) + sl.h)) / side;
    q.uv = .{ .{ ua, v_bottom }, .{ ub, v_bottom }, .{ ub, v_top }, .{ ua, v_top } };
    return q;
}

/// Draws `quads`, a call per atlas page.
pub fn drawQuads(at: *Atlas, lifo: Allocator, quads: []const Quad) void {
    if (quads.len == 0) return;
    at.flush();
    var page: u16 = 0;
    while (page < at.pages.items.len) : (page += 1) {
        const tex = at.texture(page) orelse continue;
        var n: usize = 0;
        for (quads) |q| {
            if (q.page == page) n += 1;
        }
        if (n == 0) continue;
        // Vertex indices may be 16-bit: in batches.
        const batch = 8000;
        var done: usize = 0;
        var it: usize = 0;
        while (done < n) {
            const m = @min(batch, n - done);
            var b = dvui.Triangles.Builder.init(lifo, 4 * m, 6 * m) catch return;
            defer b.deinit(lifo);
            var k: usize = 0;
            while (k < m) : (it += 1) {
                const q = quads[it];
                if (q.page != page) continue;
                for (q.pos, q.uv) |p, uv| b.appendVertex(.{ .pos = p, .col = q.col, .uv = uv });
                const i: dvui.Vertex.Index = @intCast(4 * k);
                // Wound as DVUI wants: a mirrored transform turns the quad
                // over.
                const p0 = q.pos[0];
                const p1 = q.pos[1];
                const p2 = q.pos[2];
                const cross = (p1.x - p0.x) * (p2.y - p0.y) - (p1.y - p0.y) * (p2.x - p0.x);
                if (cross <= 0) b.appendTriangles(&.{ i, i + 1, i + 2, i, i + 2, i + 3 }) else b.appendTriangles(&.{ i, i + 2, i + 1, i, i + 3, i + 2 });
                k += 1;
            }
            dvui.renderTriangles(b.build_unowned(), tex) catch {};
            done += m;
        }
    }
}

test "a full atlas empties its least recently drawn page, keeping the others' rasters" {
    var at: Atlas = .init(std.testing.allocator);
    defer at.deinit();
    const face: *layout.Face = @ptrFromInt(@alignOf(layout.Face));
    // 200 px rasters: 25 a page. Fill every page, one a frame, a raster of
    // each kept as a slot.
    var gid: u32 = 0;
    for (0..max_pages) |_| {
        _ = at.beginFrame();
        for (0..25) |_| {
            const pl = try at.pack(200, 200);
            try at.slots.put(at.gpa, .{ .face = face, .gid = gid, .size = 0, .grow = 0 }, .{ .page = @intCast(pl.page), .x = @intCast(pl.x), .y = @intCast(pl.y), .w = 200, .h = 200, .origin = .{ .x = 0, .y = 0 }, .unit = 1 });
            at.pages.items[pl.page].used = at.frame;
            gid += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, max_pages), at.pages.items.len);
    // Page 0 drawn again now: page 1 is the least recently drawn.
    _ = at.beginFrame();
    _ = at.touch(at.slots.get(.{ .face = face, .gid = 0, .size = 0, .grow = 0 }).?);
    const pl = try at.pack(200, 200);
    try std.testing.expectEqual(@as(usize, 1), pl.page);
    try std.testing.expectEqual(@as(usize, 1), at.evicted_pages);
    try std.testing.expectEqual(@as(usize, max_pages), at.pages.items.len);
    // Page 1's rasters forgotten, the rest kept.
    try std.testing.expect(at.slots.get(.{ .face = face, .gid = 25, .size = 0, .grow = 0 }) == null);
    try std.testing.expect(at.slots.get(.{ .face = face, .gid = 0, .size = 0, .grow = 0 }) != null);
    try std.testing.expect(at.slots.get(.{ .face = face, .gid = 50, .size = 0, .grow = 0 }) != null);
    try std.testing.expectEqual(@as(usize, 25 * max_pages - 25), at.slots.count());
}

test "an atlas whose every page was drawn this frame grows past its limit rather than empty one" {
    var at: Atlas = .init(std.testing.allocator);
    defer at.deinit();
    _ = at.beginFrame();
    for (0..25 * max_pages + 1) |_| _ = try at.pack(200, 200);
    try std.testing.expectEqual(@as(usize, max_pages + 1), at.pages.items.len);
    try std.testing.expectEqual(@as(usize, 0), at.evicted_pages);
}
