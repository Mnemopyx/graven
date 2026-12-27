//! What in the document changed, as the views hear it (Mnemopyx,
//! 2026-12-26: "Just implement react."): the open document's reactive model
//! (`layout.reactive`), kept beside it, and the highlight that shows its
//! signals.
//!
//! Once a frame, `update` takes in the document if it is another than it was
//! (an action, an undo, a tool's preview shown in its place) and the layout
//! if there is a new one. What is signalled is an object's ID.
//!
//! The highlight (Tools › Highlight changes, developer mode): during a
//! redraw each object there was a signal for is lit, and the rest are not,
//! so one that changes unlit has gone round the reactive model. It fades
//! for a second from the object's last signal, by the clock, not by frames
//! drawn; the frames drawn to fade it signal nothing.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const geom = layout.geom;
const app = @import("main.zig");
const doc = @import("doc.zig");
const constrain = layout.constrain;
const canvas_select = @import("canvas/select.zig");
const canvas_colours = @import("canvas/colours.zig");
const platform = @import("graven_platform");
const ObjectId = layout.model.ObjectId;

/// The document as last taken in.
var live: ?*layout.reactive.Reactive = null;
var of: struct { generation: u64 = 0, revision: u64 = 0, laid: ?*const anyopaque = null, turn: u64 = 0 } = .{};

var last_turn: u64 = 0;

/// Whether the highlight is shown.
pub var shown = false;
var env_read = false;
/// When each object lit was last signalled (`dvui.frameTimeNS`).
var lit: Lit = .empty;
const Lit = std.AutoHashMapUnmanaged(ObjectId, i128);

/// The same of the copy of the document that views following a sketch show
/// (`following`), while it is not in the document's place.
var other: struct { live: @TypeOf(live) = null, of: @TypeOf(of) = .{}, lit: Lit = .empty } = .{};

/// That copy put in the document's place, or taken out of it.
pub fn swap() void {
    std.mem.swap(@TypeOf(live), &live, &other.live);
    std.mem.swap(@TypeOf(of), &of, &other.of);
    std.mem.swap(Lit, &lit, &other.lit);
}

const fade_ns = std.time.ns_per_s;

/// Once a frame, after the layout is brought up to date and before anything
/// is drawn.
pub fn update() void {
    if (!env_read) {
        env_read = true;
        if (platform.env("GRAVEN_SIGNALS")) |v| shown = v.len > 0 and !std.mem.eql(u8, v, "0");
    }
    take() catch |err| std.log.warn("changes not followed: {s}", .{@errorName(err)});
}

fn take() !void {
    const gpa = doc.state.gpa;
    const anew = live == null or of.generation != doc.doc_generation;
    if (anew) {
        // (Turns go on from one document to the next: none comes twice.)
        const from = if (live) |r| r.turn else last_turn;
        forget();
        const r = try gpa.create(layout.reactive.Reactive);
        r.* = .init(gpa);
        r.turn = from;
        live = r;
        of = .{ .generation = doc.doc_generation };
    }
    const r = live.?;
    const m = &doc.state.model;
    const another = anew or of.revision != m.revision;
    if (another) {
        try r.sync(m);
        of.revision = m.revision;
    }
    // (Where the layout is behind, what it moved is heard when it comes.)
    var placed_first = false;
    if (doc.state.laid) |l| if (of.laid != @as(*const anyopaque, l) or of.turn != l.turn) {
        placed_first = of.laid == null;
        try r.laid(l.drawn);
        of.laid = l;
        of.turn = l.turn;
    };
    // A document opened is not a change to it, nor is its first layout.
    if (anew or placed_first) _ = r.take() else try hear();
}

/// What was signalled, lit.
fn hear() !void {
    const heard = live.?.take();
    if (!shown) return;
    const now = dvui.frameTimeNS();
    for (heard) |id| try lit.put(doc.state.gpa, id, now);
}

/// The sketch editor is about to draw sketch `id` as `s`: a tool's trial, as
/// it goes, is not in the document yet.
pub fn sketch(id: ObjectId, s: *const layout.model.sketch_.Sketch) void {
    if (!shown) return;
    const r = live orelse return;
    r.sketchShown(id, s) catch return;
    hear() catch {};
}

/// Nothing is followed until the next `update`: at the end, and between
/// documents.
pub fn forget() void {
    const gpa = doc.state.gpa;
    if (live) |r| {
        last_turn = r.turn;
        r.deinit();
        gpa.destroy(r);
    }
    live = null;
    lit.clearAndFree(gpa);
}

pub fn toggle() void {
    shown = !shown;
    if (shown) return;
    lit.clearRetainingCapacity();
    other.lit.clearRetainingCapacity();
}

/// How brightly `id` is lit, 0 to 1.
pub fn light(id: ObjectId) f32 {
    const t = lit.get(id) orelse return 0;
    const age = dvui.frameTimeNS() - t;
    if (age >= fade_ns) return 0;
    return 1 - @as(f32, @floatFromInt(@max(0, age))) / fade_ns;
}

/// How many are lit.
pub fn count() usize {
    var n: usize = 0;
    var it = lit.keyIterator();
    while (it.next()) |id| n += @intFromBool(light(id.*) > 0);
    return n;
}

/// The frame drawn: what has faded put out, and another frame asked for
/// while anything is left.
pub fn endFrame() void {
    if (lit.count() + other.lit.count() == 0) return;
    for (0..2) |_| {
        var gone: std.ArrayList(ObjectId) = .empty;
        const a = dvui.currentWindow().arena();
        var it = lit.keyIterator();
        while (it.next()) |id| if (light(id.*) == 0) gone.append(a, id.*) catch break;
        for (gone.items) |id| _ = lit.remove(id);
        swap();
    }
    const id = dvui.currentWindow().data().id.update("signals");
    if (dvui.timerDoneOrNone(id)) dvui.timer(id, 33_000);
}

/// What is lit in the shown space, over the canvas in `area`: what is set
/// or placed as an area, what holds other things by its edge.
pub fn draw(area: dvui.Rect.Physical) void {
    if (!shown or lit.count() == 0) return;
    const m = &doc.state.model;
    for (doc.state.solved, 0..) |*p, k| {
        if (k >= m.parentCount()) break;
        const parent = m.parentAt(k);
        if (!inShown(parent)) continue;
        const o = app.parentOrigin(parent);
        for (p.tiles) |t| mark(area, t.pitch_box, o, light(t.id), true);
        // Text by its pieces: a run's words before one typed stay unlit.
        var pieces: layout.reactive.Pieces = .of(m, parent);
        for (p.labels) |l| {
            const run = l.run orelse continue;
            const items = m.flowItems(run.parent, run.region);
            if (run.item < items.len) mark(area, l.box, o, light(pieces.next(items[run.item].id)), true);
        }
        const regions = m.regionsIn(parent);
        for (p.tracks) |t| if (t.parent.eql(parent) and t.member < regions.len) mark(area, t.box, o, light(regions[t.member].id), false);
        const art = m.artIn(parent);
        for (p.art) |x| if (x.index < art.len) mark(area, x.box, o, light(art[x.index].id), true);
    }
    // The rest that has a place: panels, grids, groups, figures, sketches.
    var it = lit.keyIterator();
    while (it.next()) |id| {
        const parent = constrain.parentOf(m, id.*) orelse continue;
        if (!inShown(parent) or placed(parent, id.*)) continue;
        const b = canvas_select.containerBox(id.*) orelse continue;
        mark(area, b, .{ .x = 0, .y = 0 }, light(id.*), false);
    }
}

fn inShown(p: layout.model.Parent) bool {
    return switch (p) {
        .space => |si| si == doc.shown_space,
        .panel => |pi| app.shownPanel(pi),
    };
}

/// Whether `id` is drawn from the layout of `parent`.
fn placed(parent: layout.model.Parent, id: ObjectId) bool {
    for (doc.state.model.regionsIn(parent)) |r| if (r.id == id) return true;
    for (doc.state.model.artIn(parent)) |x| if (x.id == id) return true;
    return false;
}

fn mark(area: dvui.Rect.Physical, b: geom.Box, o: geom.Point, strength: f32, filled: bool) void {
    if (strength <= 0 or b.isEmpty()) return;
    const px = dvui.windowNaturalScale();
    const r = doc.state.view.rect(area, .{ .x0 = b.x0 + o.x, .y0 = b.y0 + o.y, .x1 = b.x1 + o.x, .y1 = b.y1 + o.y }).outsetAll(px);
    const c = canvas_colours.now.signal;
    if (filled) r.fill(.square, .{ .color = .{ .color = c.opacity(0.4 * strength) } });
    r.stroke(.square, .{ .thickness = 1.5 * px, .color = .{ .color = c.opacity(strength) } });
}

// Results kept until what they were worked out from changes ------------------

/// Now, for `changed`: kept with a result worked out from the document as it
/// is.
pub fn turn() u64 {
    fresh();
    return if (live) |r| r.turn else 0;
}

/// Whether `id`, anything in it or anything it is drawn from has changed
/// since `since` (`turn`), or is gone: another part of the document changing
/// says nothing here, where `Model.revision` goes up for all of it.
pub fn changed(id: ObjectId, since: u64) bool {
    fresh();
    const r = live orelse return true;
    const at = r.wholeOf(id);
    return at == 0 or at > since;
}

/// The document taken in as it is this moment, if an action came since the
/// frame's `update`.
fn fresh() void {
    if (live == null or of.generation != doc.doc_generation or of.revision != doc.state.model.revision) update();
}

/// The highlight's colour for `id` over a fill: null when it is not lit.
pub fn wash(id: ObjectId) ?dvui.Color {
    const l = if (shown) light(id) else 0;
    return if (l > 0) canvas_colours.now.signal.opacity(0.4 * l) else null;
}
