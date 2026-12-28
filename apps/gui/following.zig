//! Canvases and 3D views that follow a sketch being drawn (Mnemopyx,
//! 2026-12-26: "By default, I think it's useful visualization to have
//! dependent views follow live sketching"), through a link with a filter
//! that says how closely (gom4z `links`; Settings › General).
//!
//! A sketch being edited is a scope of its own: its draft, and a tool's
//! trial over that, are in no other view until Update or Finish. While
//! another view is on screen, a lane makes a copy of the document as it
//! would be had the sketch been accepted as it stands (`Model.trySketch`),
//! laid out; those views draw that copy in the document's place, and only
//! while they draw (`in`, `out`). Nothing but them reads it: the sketch
//! editor, Properties, what is saved, logged, exported or undone all have
//! the document, and an action asked for from such a view is done to it
//! (`canvas_run.settle` calls `out` first).
//!
//! What is worked out from the document and kept (`Kept`) is kept for each
//! of the two apart.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const jobs = @import("graven_jobs");
const docviews = @import("graven_ui").views;
const app = @import("main.zig");
const doc = @import("doc.zig");
const laying = @import("laying.zig");
const off_thread = @import("off_thread.zig");
const platform = @import("graven_platform");
const redraw = @import("redraw.zig");
const settings_file = @import("settings.zig");
const signals = @import("signals.zig");
const sketch_run = @import("sketch/run.zig");
const gom = layout.space_list.gom;
pub const links = gom.links;
const Model = layout.Model;
const ObjectId = layout.model.ObjectId;
const Laid = layout.laid.Laid;
const Setter = layout.laid.Setter;

// How closely ----------------------------------------------------------------

/// The filters to choose from, and after them: not until the sketch is
/// updated.
pub const kinds = &links.kinds;
/// The one chosen; past the last: not until the sketch is updated.
var chosen: usize = 0;
/// One of each, with its settings.
var filters: [kinds.len]gom.Obj = undefined;
var filters_made = false;
var filter_types: gom.Registry = .{ .track = false };

fn filter(k: usize) !links.Use {
    if (!filters_made) {
        for (kinds, &filters) |*x, *o| o.* = try x.make(&filter_types, std.heap.page_allocator);
        filters_made = true;
    }
    return links.Use.of(&filter_types, filters[k]) orelse error.NotAFilter;
}

pub fn choice() usize {
    return chosen;
}

pub fn choose(k: usize) void {
    chosen = @min(k, kinds.len);
    link.filter = if (chosen < kinds.len) filter(chosen) catch null else null;
    link.recount(now());
    redraw.ask();
}

/// A setting of the filter chosen that is a length of time, ns.
pub const Setting = struct { name: []const u8, value: *i64 };

pub fn settings(buf: *[4]Setting) []Setting {
    if (chosen >= kinds.len) return buf[0..0];
    const use = filter(chosen) catch return buf[0..0];
    var n: usize = 0;
    const c = filter_types.get(use.filter.obj.type).?.type.class;
    for (filter_types.get(c.part).?.type.@"struct".fields) |f| {
        const t = filter_types.get(f.type).?;
        if (t.type != .int or t.size != 8 or n == buf.len) continue;
        buf[n] = .{ .name = f.name, .value = @ptrCast(@alignCast(use.filter.obj.bytes() + c.part_offset + f.offset)) };
        n += 1;
    }
    return buf[0..n];
}

const pref = "views.follow_sketch";
const pref_off = "On update";

fn settingPref(buf: *[96]u8, kind: []const u8, name: []const u8) []const u8 {
    const s = std.fmt.bufPrint(buf, "views.follow_{s}_{s}_ms", .{ kind, name }) catch return pref;
    for (s) |*c| c.* = if (c.* == ' ') '_' else std.ascii.toLower(c.*);
    // (`views` is the table.)
    return s;
}

/// The preferences read.
pub fn load(ps: *const settings_file.Store) void {
    var buf: [96]u8 = undefined;
    for (0..kinds.len) |k| {
        chosen = k;
        var all: [4]Setting = undefined;
        for (settings(&all)) |s| if (ps.get(settingPref(&buf, kinds[k].title, s.name))) |v| if (v == .integer) {
            s.value.* = std.math.clamp(v.integer, 1, 10_000) * std.time.ns_per_ms;
        };
    }
    chosen = 0;
    if (ps.get(pref)) |v| if (v == .string) {
        if (std.mem.eql(u8, v.string, pref_off)) chosen = kinds.len;
        for (kinds, 0..) |x, k| if (std.mem.eql(u8, v.string, x.title)) {
            chosen = k;
        };
    };
    choose(chosen);
}

/// The choice and its settings kept, for every machine.
pub fn save() void {
    const ps = if (app.prefs_store) |*p| p else return;
    ps.put(pref, .{ .string = if (chosen < kinds.len) kinds[chosen].title else pref_off }, .shared);
    var buf: [96]u8 = undefined;
    var all: [4]Setting = undefined;
    for (settings(&all)) |s| ps.put(settingPref(&buf, kinds[chosen].title, s.name), .{ .integer = @divTrunc(s.value.*, std.time.ns_per_ms) }, .shared);
    if (ps.save(dvui.io)) |msg| app.tell(msg);
}

// The link -------------------------------------------------------------------

/// From the sketch being edited to the views that use it.
pub var link: links.Newest = .{ .gpa = std.heap.smp_allocator };

/// The sketch followed, and as it was when last heard of.
var heard: struct { generation: u64 = 0, sketch: ObjectId = .none, space: usize = 0, revision: u64 = 0, trial: u64 = 0 } = .{};
/// It has changes not accepted, and a view to show them in.
var live = false;

pub fn now() i64 {
    return @intCast(platform.monotonicNs());
}

/// The sketch being edited, if there is something of it to follow.
fn followed() ?layout.model.SketchItem {
    const r = doc.sketch_edit orelse return null;
    if (chosen >= kinds.len or !doc.part_open or r.sketch >= doc.state.model.sketches.items.len) return null;
    const it = doc.state.model.sketches.items[r.sketch].*;
    if (it.accepted == null and sketch_run.trial() == null) return null;
    return it;
}

/// Whether view `v` shows what may use the sketch edited in space `home`.
fn shows(v: u8, home: usize) bool {
    return app.vl.open[v] and app.vl.views[v].kind == .canvas and app.viewSpace(v) != home;
}

fn seen(home: usize) bool {
    var buf: [docviews.max_views]u8 = undefined;
    for (app.vl.leaves(&buf)) |leaf| if (shows(app.vl.currentOf(leaf), home)) return true;
    return false;
}

/// Once a frame after the document is laid out, and once the sketch tools
/// have been followed: what is made taken, what changed heard, and what the
/// filter lets through made.
pub fn tick() void {
    if (heard.generation != doc.doc_generation) forget();
    if (lane) |*l| if (l.take()) |d| took(d);
    follow() catch |err| std.log.warn("views do not follow the sketch: {s}", .{@errorName(err)});
    // (Accepted, the copy stands until the document itself is laid out.)
    if (!live and laid != null and laying.current()) drop();
}

fn follow() !void {
    const it = followed() orelse return end();
    const r = doc.sketch_edit.?;
    link.receiver.shown = seen(r.space);
    if (!link.receiver.shown) return end();
    const t = now();
    // (gom4z's IDs and Graven's are the same number.)
    const ids: []const gom.Id = @ptrCast(&[_]ObjectId{it.id});
    const rev = doc.state.model.revision;
    const trial = sketch_run.trialTurn();
    if (!live or heard.sketch != it.id) {
        if (!live) link.forget();
        live = true;
        heard = .{ .generation = doc.doc_generation, .sketch = it.id, .space = r.space, .revision = rev };
        if (it.accepted != null) {
            try link.recorded(ids, t);
            try link.finish(.kept, t);
        }
    } else if (rev != heard.revision) {
        heard.revision = rev;
        try link.recorded(ids, t);
        try link.finish(.kept, t);
    } else if (trial == 0 and heard.trial != 0) {
        heard.trial = 0;
        try link.finish(.abandoned, t);
    }
    // (The end of one trial goes before the next begins.)
    if (trial != heard.trial and trial != 0) if (link.ended) redraw.ask() else {
        heard.trial = trial;
        try link.trial(ids, t);
    };
    // One at a time: what comes meanwhile waits, and goes as one.
    if (link.receiver.busy) return;
    if (try link.poll(t)) |u| {
        post(it, r.sketch, u.trial) catch |err| {
            link.done(now());
            return err;
        };
    } else if (link.wake) |w| {
        const id = dvui.currentWindow().data().id.update("following");
        dvui.timer(id, @intCast(std.math.clamp(@divTrunc(w - t, std.time.ns_per_us), 1, std.time.us_per_s)));
    }
}

/// Nothing is followed any more: accepted, given up, or no one looks.
fn end() void {
    if (!live) return;
    live = false;
    if (lane) |*l| l.cancel();
    link.forget();
    heard.trial = 0;
}

// The copy, made on a lane ---------------------------------------------------

const Lane = jobs.Lane(Work);
var lane: ?Lane = null;
var setter: ?*Setter = null;
var setter_of: Of = .{};
var made: u63 = 0;

const Of = struct { generation: u64 = 0, fonts: u64 = 0 };

/// A tool's trial, its own copy.
const Trial = struct {
    arena: std.heap.ArenaAllocator,
    made: layout.model.SketchMade,

    fn take(gpa: std.mem.Allocator, m: layout.model.SketchMade) !Trial {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const a = arena.allocator();
        const s = try a.create(layout.model.sketch_.Sketch);
        s.* = try m.sketch.clone(a);
        s.stop = null;
        const cuts = try a.dupe(layout.model.SketchCut, m.cuts);
        return .{ .arena = arena, .made = .{ .sketch = s, .cuts = cuts, .out = m.out } };
    }
};

const Work = struct {
    gpa: std.mem.Allocator,
    of: Of,
    /// The document, its own copy; none once opened.
    doc: ?layout.native.Copy,
    sketch: usize,
    trial: ?Trial,
    setter: *Setter,
    start: []layout.place.Handoff,
    revision: u64,

    pub const name = "views following a sketch";
    pub const order: jobs.Order = .newest;
    pub const Result = struct { of: Of, laid: *Laid };

    pub fn run(w: *Work, t: *jobs.Task) !Result {
        try t.at("opening its copy of the document");
        var d = w.doc.?;
        w.doc = null;
        var m = try d.open();
        change(w, t, &m) catch |err| {
            m.deinit();
            return err;
        };
        return .{ .of = w.of, .laid = try w.setter.lay(m, w.start, .{ .ctx = t, .asked = jobs.Task.hook }) };
    }

    /// The sketch and what follows it, as an action would leave them.
    fn change(w: *Work, t: *jobs.Task, m: *Model) !void {
        try t.at("making what uses the sketch");
        try m.trySketch(w.sketch, if (w.trial) |x| x.made else null);
        try t.check();
        _ = try m.giveIds();
        try m.syncLogic();
        try m.syncSheets();
        try t.check();
        try layout.constrain.solve(m, w.gpa, null);
        m.revision = w.revision;
        try t.at("laying out the views that follow");
    }

    pub fn deinit(w: *Work) void {
        if (w.doc) |*d| d.deinit();
        if (w.trial) |*x| x.arena.deinit();
        w.setter.letGo();
        w.gpa.free(w.start);
    }

    pub fn drop(r: *Result) void {
        r.laid.deinit();
    }
};

fn post(it: layout.model.SketchItem, index: usize, trying: bool) !void {
    const gpa = doc.state.gpa;
    const of: Of = .{ .generation = doc.doc_generation, .fonts = laying.fonts };
    if (lane == null) lane = .init(off_thread.host());
    if (setter == null or !std.meta.eql(setter_of, of)) {
        const s: *Setter = try .make(gpa, &doc.state.faces, if (doc.resolved) |*r| r else null);
        if (setter) |old| old.letGo();
        setter = s;
        setter_of = of;
    }
    var trial: ?Trial = null;
    if (trying) if (sketch_run.trial()) |m| {
        trial = try .take(gpa, m.handOver());
    };
    errdefer if (trial) |*x| x.arena.deinit();
    // (Its trial let go of since: nothing is left to show but the document.)
    if (trial == null and it.accepted == null) return link.done(now());
    var d: layout.native.Copy = try .take(gpa, &doc.state.model);
    errdefer d.deinit();
    const from = laid orelse doc.state.laid;
    const start = try gpa.dupe(layout.place.Handoff, if (from) |l| l.entries else &.{});
    made += 1;
    const w: Work = .{
        .gpa = gpa,
        .of = of,
        .doc = d,
        .sketch = index,
        .trial = trial,
        .setter = setter.?.use(),
        .start = start,
        // Unlike any the document has: what is made from one is kept by it.
        .revision = @as(u64, 1 << 63) | made,
    };
    // (The work is the lane's, whether or not it can be posted.)
    _ = lane.?.post(w) catch |err| {
        std.log.warn("views following a sketch: {s}", .{@errorName(err)});
        link.done(now());
    };
}

fn took(d: Lane.Done) void {
    link.done(now());
    var r = d.result catch |err| {
        if (err != error.Canceled) std.log.warn("views following a sketch: {s}", .{@errorName(err)});
        return;
    };
    if (!live or !std.meta.eql(r.of, Of{ .generation = doc.doc_generation, .fonts = laying.fonts })) return Work.drop(&r);
    drop();
    laid = r.laid;
    r.laid.show();
    changed = true;
}

// The copy, shown ------------------------------------------------------------

/// The document as those views show it.
var laid: ?*Laid = null;
/// It has not been shown yet.
var changed = false;

/// What is the document's, while the copy is in its place.
var truth: ?Kept = null;
/// What is kept of the copy, while it is not.
var other: Kept.Caches = .{};

/// Each thing read of the document as it is drawn.
const Kept = struct {
    model: Model,
    state: State,

    const names = .{ "laid", "solved", "intrusions", "panel_issues", "layer_issues", "placed_rev", "fitted_rev" };
    const State = struct {
        laid: @FieldType(app.State, "laid"),
        solved: @FieldType(app.State, "solved"),
        intrusions: @FieldType(app.State, "intrusions"),
        panel_issues: @FieldType(app.State, "panel_issues"),
        layer_issues: @FieldType(app.State, "layer_issues"),
        placed_rev: u64,
        fitted_rev: u64,
    };

    /// Worked out from it, and kept.
    const Caches = struct {
        ink: app.InkAreas = .{},
        figure_tris: @TypeOf(doc.figure_tris) = .empty,
        figure_tris_arena: @TypeOf(doc.figure_tris_arena) = null,
        figure_draft_tris: @TypeOf(doc.figure_draft_tris) = .empty,
        constraint_issues: @TypeOf(doc.constraint_issues) = &.{},
        constraint_issues_rev: u64 = std.math.maxInt(u64),
        free_cache: @TypeOf(doc.free_cache) = null,
        movable_cache: @TypeOf(doc.movable_cache) = null,
    };

    fn swapCaches() void {
        std.mem.swap(app.InkAreas, &app.ink_areas, &other.ink);
        inline for (@typeInfo(Caches).@"struct".field_names) |n| {
            if (comptime std.mem.eql(u8, n, "ink")) continue;
            std.mem.swap(@FieldType(Caches, n), &@field(doc, n), &@field(other, n));
        }
        signals.swap();
    }

    fn put(k: Kept) void {
        doc.state.model = k.model;
        inline for (names) |n| @field(doc.state, n) = @field(k.state, n);
    }

    fn get() Kept {
        var k: Kept = .{ .model = doc.state.model, .state = undefined };
        inline for (names) |n| @field(k.state, n) = @field(doc.state, n);
        return k;
    }
};

/// View `v` is about to be drawn: if it follows, the copy is in the
/// document's place until `out`.
pub fn in(v: u8) void {
    const l = laid orelse return;
    if (truth != null or heard.generation != doc.doc_generation or !shows(v, heard.space)) return;
    truth = .get();
    // (Others may be reading the layout, on other threads: a copy of the
    // copy, which nothing changes.)
    const rev = l.model.revision;
    Kept.put(.{ .model = l.model, .state = .{ .laid = l, .solved = l.placed.items, .intrusions = l.intrusions, .panel_issues = l.panel_issues, .layer_issues = l.layer_issues, .placed_rev = rev, .fitted_rev = rev } });
    Kept.swapCaches();
    if (changed) {
        changed = false;
        signals.update();
    }
}

/// The document in its own place, whether or not it was: after such a view
/// is drawn, and before anything changes it.
pub fn out() void {
    const t = truth orelse return;
    // Only ever looked at.
    if (doc.state.model.revision != laid.?.model.revision) std.log.err("the copy of the document views follow a sketch by was changed", .{});
    truth = null;
    Kept.swapCaches();
    t.put();
}

/// The document as it is, while the copy is in its place.
pub fn document() ?*Model {
    return if (truth) |*t| &t.model else null;
}

/// A copy is what the other views show.
pub fn showing() bool {
    return laid != null;
}

/// It is being made.
pub fn busy() bool {
    return live and link.receiver.busy;
}

/// What they show: the document as it would be, to read (for tests).
pub fn copy() ?*const Model {
    return if (laid) |l| &l.model else null;
}

/// The copy let go of: nothing kept points into it.
fn drop() void {
    const l = laid orelse return;
    out();
    laid = null;
    app.forgetFlat();
    if (other.figure_tris_arena) |*ar| ar.deinit();
    other.figure_tris_arena = null;
    other.figure_tris.clearRetainingCapacity();
    other.figure_draft_tris.clearRetainingCapacity();
    other.constraint_issues_rev = std.math.maxInt(u64);
    other.free_cache = null;
    other.movable_cache = null;
    l.deinit();
}

/// Another document.
pub fn forget() void {
    end();
    drop();
    heard = .{ .generation = doc.doc_generation };
    Kept.swapCaches();
    app.forgetInkAreas();
    signals.forget();
    Kept.swapCaches();
}

/// At the end, before the host it works on.
pub fn deinit() void {
    out();
    end();
    if (lane) |*l| l.deinit();
    lane = null;
    forget();
    doc.state.gpa.free(other.constraint_issues);
    other.constraint_issues = &.{};
    other.figure_tris.clearAndFree(doc.state.gpa);
    other.figure_draft_tris.clearAndFree(doc.state.gpa);
    if (setter) |s| s.letGo();
    setter = null;
    setter_of = .{};
    link.deinit();
    link = .{ .gpa = link.gpa, .filter = link.filter };
}
