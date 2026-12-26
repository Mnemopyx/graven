//! A document laid out whole, away from the thread that edits it.
//!
//! A `Setter` has what laying out needs and keeps between times: faces of
//! its own (a face's outline cache is not shared safely), the styles'
//! resolved fonts, and the label renders made so far. `lay` gives a `Laid`:
//! every parent placed, threads followed across them to the end, and the
//! checks on it, with the copy of the document it was made from.
//!
//! The document goes on being edited meanwhile, so what is laid out may be
//! older than the document it is shown with. `Laid.fit` gives it for the
//! document as it is now: the parents and tracks matched by id, and what
//! names something no longer there left out, so that nothing in it leads to
//! what the document does not have. What moved or was typed since shows
//! when the next is laid out.

const std = @import("std");
const font = @import("graven_font");
const model = @import("model.zig");
const place = @import("place.zig");
const fonts = @import("fonts.zig");
const drc = @import("drc.zig");
const Allocator = std.mem.Allocator;
const Model = model.Model;
const ObjectId = model.ObjectId;
const Parent = model.Parent;
const refId = model.refId;
const reactive = @import("reactive.zig");

pub const Setter = struct {
    /// Used from any thread.
    gpa: Allocator,
    uses: std.atomic.Value(u32) = .init(1),
    faces: []*font.Face,
    /// The styles' fonts, over `faces`; null: all in the first face.
    resolved: ?fonts.Resolved = null,
    /// What `resolved`'s role names are kept in.
    names: std.heap.ArenaAllocator,
    /// The laying-out thread's alone, as `turn` is.
    labels: place.Labels,
    turn: u64 = 0,
    /// The turn of the oldest `Laid` still read: renders dropped before it
    /// was made are freed (`Labels.bury`).
    shown: std.atomic.Value(u64) = .init(0),
    /// How many holds there are on `Laid`s (`Laid.hold`), and the turn of
    /// the oldest held since there were none: its renders stay too.
    held: std.atomic.Value(u64) = .init(0),

    const Held = packed struct(u64) { turn: u48 = 0, holds: u16 = 0 };

    fn hold(s: *Setter, turn: u64) void {
        var was = s.held.load(.monotonic);
        while (true) {
            var h: Held = @bitCast(was);
            h.turn = if (h.holds == 0) @intCast(turn) else @min(h.turn, turn);
            h.holds += 1;
            was = s.held.cmpxchgWeak(was, @bitCast(h), .acq_rel, .monotonic) orelse return;
        }
    }

    fn unhold(s: *Setter) void {
        var was = s.held.load(.monotonic);
        while (true) {
            var h: Held = @bitCast(was);
            h.holds -= 1;
            was = s.held.cmpxchgWeak(was, @bitCast(h), .acq_rel, .monotonic) orelse return;
        }
    }

    /// The turn of the oldest `Laid` read, shown or held.
    fn oldest(s: *const Setter) u64 {
        // (In this order: one is held while it is shown.)
        const shown = s.shown.load(.acquire);
        const h: Held = @bitCast(s.held.load(.acquire));
        return if (h.holds == 0) shown else @min(shown, h.turn);
    }

    /// With copies of the faces of `table`, or of `resolved`'s.
    pub fn make(gpa: Allocator, table: []const *font.Face, resolved: ?*const fonts.Resolved) !*Setter {
        const from = if (resolved) |r| r.faces.items else table;
        const s = try gpa.create(Setter);
        errdefer gpa.destroy(s);
        const faces = try copyFaces(gpa, from);
        errdefer freeFaces(gpa, faces);
        s.* = .{ .gpa = gpa, .faces = faces, .names = .init(gpa), .labels = .init(gpa, faces) };
        errdefer s.names.deinit();
        if (resolved) |r| s.resolved = try copyOf(s.names.allocator(), r, faces);
        s.labels.keep = true;
        return s;
    }

    /// `r` over `faces`, all of it `a`'s (an arena's, so never freed).
    fn copyOf(a: Allocator, r: *const fonts.Resolved, faces: []*font.Face) Allocator.Error!fonts.Resolved {
        var out: fonts.Resolved = .{ .gpa = a };
        try out.faces.appendSlice(a, faces);
        for (r.styles.items) |st| try out.styles.append(a, .{ .id = st.id, .faces = try rolesOf(a, st.faces) });
        try out.plain.appendSlice(a, try rolesOf(a, r.plain.items));
        return out;
    }

    fn rolesOf(a: Allocator, roles: []const fonts.RoleFace) Allocator.Error![]const fonts.RoleFace {
        const out = try a.dupe(fonts.RoleFace, roles);
        for (out) |*x| x.role = try a.dupe(u8, x.role);
        return out;
    }

    pub fn use(s: *Setter) *Setter {
        _ = s.uses.fetchAdd(1, .monotonic);
        return s;
    }

    pub fn letGo(s: *Setter) void {
        if (s.uses.fetchSub(1, .acq_rel) != 1) return;
        s.labels.deinit();
        s.names.deinit();
        freeFaces(s.gpa, s.faces);
        s.gpa.destroy(s);
    }

    /// `m` laid out, and `m` its own from here on, whether or not it can
    /// be. `start` is where threads were last known to enter each parent;
    /// `stop` is asked as it goes, and ends it with `error.Canceled`.
    pub fn lay(s: *Setter, m: Model, start: []const place.Handoff, stop: ?place.Stop) place.Error!*Laid {
        const gpa = s.gpa;
        const l = gpa.create(Laid) catch |err| {
            var x = m;
            x.deinit();
            return err;
        };
        s.turn += 1;
        l.* = .{ .setter = s.use(), .model = m, .turn = s.turn };
        errdefer l.deinit();
        const labels = &s.labels;
        labels.bury(s.oldest());
        labels.turn = s.turn;
        labels.stop = stop;
        defer labels.stop = null;
        if (s.resolved) |*r| if (labels.resolved == null) try labels.syncResolved(r);
        l.entries = try place.handoffs(gpa, &l.model, labels, start);
        for (0..l.model.parentCount()) |k| {
            try place.Stop.check(stop);
            const p = try place.solveWith(gpa, &l.model, l.model.parentAt(k), labels, l.entries);
            l.placed.append(gpa, p) catch |err| {
                var x = p;
                x.deinit();
                return err;
            };
        }
        try place.Stop.check(stop);
        l.intrusions = try drc.marginIntrusions(gpa, &l.model, l.placed.items);
        l.panel_issues = try drc.panelIssues(gpa, &l.model);
        l.layer_issues = try l.model.layerIssues(gpa);
        l.drawn = try reactive.drawnOf(gpa, &l.model, l.placed.items);
        return l;
    }
};

fn copyFaces(gpa: Allocator, from: []const *font.Face) ![]*font.Face {
    const faces = try gpa.alloc(*font.Face, from.len);
    var n: usize = 0;
    errdefer {
        for (faces[0..n]) |f| f.deinit();
        gpa.free(faces);
    }
    for (from, faces) |f, *o| {
        o.* = try f.clone(gpa);
        n += 1;
    }
    return faces;
}

pub fn freeFaces(gpa: Allocator, faces: []*font.Face) void {
    for (faces) |f| f.deinit();
    gpa.free(faces);
}

pub const Laid = struct {
    setter: *Setter,
    /// Who has it: it goes with the last.
    uses: std.atomic.Value(u32) = .init(1),
    /// The document as laid out: what is placed points into it.
    model: Model,
    turn: u64,
    /// By `Model.parentSlot`, in `model`.
    placed: std.ArrayList(place.Placed) = .empty,
    /// Where threads enter each parent.
    entries: []place.Handoff = &.{},
    intrusions: []drc.MarginIntrusion = &.{},
    panel_issues: []drc.PanelIssue = &.{},
    layer_issues: []model.LayerIssue = &.{},
    /// How each thing in it lies and looks, for the reactive model to find
    /// what is drawn otherwise than before (`reactive.Reactive.laid`).
    drawn: []reactive.Drawn = &.{},

    /// It, to be read on another thread as well, whatever is laid out or
    /// shown next: nothing changes it. For the thread that shows it to call,
    /// on the one shown; `release` it, on any. (Its glyphs are in the
    /// setter's faces, which are not to be read on two threads: `ownFaces`.)
    pub fn hold(l: *Laid) *Laid {
        l.setter.hold(l.turn);
        _ = l.uses.fetchAdd(1, .monotonic);
        return l;
    }

    pub fn release(l: *Laid) void {
        l.setter.unhold();
        l.deinit();
    }

    /// Copies of the faces it is laid out in, `freeFaces`'s to free.
    pub fn ownFaces(l: *const Laid, gpa: Allocator) ![]*font.Face {
        return copyFaces(gpa, l.setter.faces);
    }

    pub fn deinit(l: *Laid) void {
        if (l.uses.fetchSub(1, .acq_rel) != 1) return;
        const s = l.setter;
        const gpa = s.gpa;
        for (l.placed.items) |*p| p.deinit();
        l.placed.deinit(gpa);
        gpa.free(l.entries);
        gpa.free(l.intrusions);
        gpa.free(l.panel_issues);
        gpa.free(l.layer_issues);
        gpa.free(l.drawn);
        l.model.deinit();
        gpa.destroy(l);
        s.letGo();
    }

    /// It is what is read from now on, and none before it is.
    pub fn show(l: *Laid) void {
        l.setter.shown.store(l.turn, .release);
    }

    /// What is laid out as it goes with document `now`.
    pub const Fitted = struct {
        /// By `Model.parentSlot`, in `now`. Borrowed: not to be deinited.
        placed: []const place.Placed = &.{},
        intrusions: []const drc.MarginIntrusion = &.{},
        panel_issues: []const drc.PanelIssue = &.{},
        layer_issues: []const model.LayerIssue = &.{},
    };

    /// It for the document as it is `now` (`same`: the one laid out, as it
    /// was), from arena `a`.
    pub fn fit(l: *const Laid, a: Allocator, now: *const Model, same: bool) Allocator.Error!Fitted {
        const was = &l.model;
        if (same and was.parentCount() == now.parentCount()) return .{ .placed = l.placed.items, .intrusions = l.intrusions, .panel_issues = l.panel_issues, .layer_issues = l.layer_issues };
        var f: Fitter = .{ .was = was, .now = now, .parents = try a.alloc(?Parent, was.parentCount()) };
        for (f.parents, 0..) |*o, k| o.* = f.parentNow(was.parentAt(k));
        for (now.tiles.items, 0..) |t, i| try f.tiles.put(a, t.id, i);

        const placed = try a.alloc(place.Placed, now.parentCount());
        // (A new parent has nothing in it yet.)
        for (placed) |*p| p.* = .{ .arena = undefined, .tiles = &.{}, .labels = &.{}, .issues = &.{}, .bounds = .empty };
        for (l.placed.items, f.parents, 0..) |*p, to, k| {
            const here = to orelse continue;
            f.at = was.parentAt(k);
            var q = p.*;
            q.exits = &.{};
            inline for (.{ "wraps", "tiles", "backs", "labels", "back_labels", "tracks", "items", "art", "rules", "flows", "issues" }) |list| @field(q, list) = try f.kept(a, @field(p, list));
            placed[now.parentSlot(here)] = q;
        }
        // (What the checks say goes by place: only where all of it stands.)
        return .{
            .placed = placed,
            .intrusions = try f.kept(a, @as([]const drc.MarginIntrusion, l.intrusions)),
            .panel_issues = if (f.sameParents()) l.panel_issues else &.{},
            .layer_issues = if (f.sameLayers()) l.layer_issues else &.{},
        };
    }
};

/// What is placed, from the document laid out to the one it is shown with.
const Fitter = struct {
    was: *const Model,
    now: *const Model,
    /// Where each parent laid out (by `Model.parentSlot`) is now.
    parents: []?Parent,
    /// Where each tile is now.
    tiles: std.AutoHashMapUnmanaged(model.TileId, usize) = .empty,
    /// The parent whose placement it is, as laid out.
    at: Parent = .{ .space = 0 },

    /// `list` with what is still there, as it is there now.
    fn kept(f: *const Fitter, a: Allocator, list: anytype) Allocator.Error!@TypeOf(list) {
        const T = std.meta.Elem(@TypeOf(list));
        const out = try a.alloc(T, list.len);
        var n: usize = 0;
        for (list) |x| {
            out[n] = f.one(T, x) orelse continue;
            n += 1;
        }
        return out[0..n];
    }

    fn one(f: *const Fitter, comptime T: type, x: T) ?T {
        var y = x;
        switch (T) {
            place.PlacedTile => {
                if (!f.tiles.contains(x.id)) return null;
                if (x.face_of != .none and f.now.protoIndex(x.face_of) == null) return null;
                // (One on a grid is in no track.)
                if (x.grid == null) y.region = f.track(f.at, x.region) orelse return null;
            },
            place.PlacedLabel => {
                if (x.style != .none and f.now.styleIndex(x.style) == null) return null;
                if (x.member) |r| y.member = f.track(f.at, r) orelse return null;
                if (x.run) |r| {
                    const t = f.of(r.parent, r.region) orelse return null;
                    const piece = pieceOf(f.now.flowItems(t.parent, t.region), r.item, r.from, r.len) orelse return null;
                    y.run = .{ .region = t.region, .parent = t.parent, .item = r.item, .from = piece[0], .len = piece[1] };
                }
                if (x.tile) |id| {
                    const t = f.now.tiles.items[f.tiles.get(id) orelse return null];
                    const tracks = f.now.proto(t.protoId()).tracks.items;
                    if (x.tile_run) |r| {
                        if (x.slot >= tracks.len) return null;
                        const own = f.now.tileFlow(id, tracks[x.slot].id);
                        if (own != null and own.?.items.items.len > 0) {
                            const piece = pieceOf(own.?.items.items, r.item, r.from, r.len) orelse return null;
                            y.tile_run = .{ .item = r.item, .from = piece[0], .len = piece[1] };
                        }
                    }
                }
            },
            place.PlacedTrack => {
                const t = f.of(x.flow_parent, x.region) orelse return null;
                y.flow_parent = t.parent;
                y.region = t.region;
                y.member = f.track(x.parent, x.member) orelse return null;
                y.parent = f.parent(x.parent) orelse return null;
            },
            place.PlacedItem => {
                const t = f.of(x.flow_parent, x.region) orelse return null;
                y.flow_parent = t.parent;
                y.region = t.region;
                if (x.index >= f.now.flowItems(t.parent, t.region).len) return null;
            },
            place.PlacedRule => {
                const t = f.of(x.flow_parent, x.region) orelse return null;
                y.flow_parent = t.parent;
                y.region = t.region;
                if (x.item >= f.now.flowItems(t.parent, t.region).len) return null;
            },
            place.PlacedFlow, place.PlacedWrap => {
                const t = f.of(x.flow_parent, x.region) orelse return null;
                y.flow_parent = t.parent;
                y.region = t.region;
            },
            place.PlacedArt => if (x.index >= f.now.artIn(f.parent(f.at) orelse return null).len) return null,
            place.Issue => {
                if (x.region) |r| {
                    y.region = f.track(f.at, r) orelse return null;
                    if (x.item) |i| if (i >= f.now.flowItems(f.parent(f.at) orelse return null, y.region.?).len) return null;
                }
                if (!f.tileStands(x.tile, x.slot)) return null;
                if (x.other) |id| if (!f.tiles.contains(id)) return null;
            },
            drc.MarginIntrusion => {
                y.parent = f.parent(x.parent) orelse return null;
                if (x.run_region) |r| {
                    y.run_region = f.track(x.parent, r) orelse return null;
                    if (x.slot >= f.now.flowItems(y.parent, y.run_region.?).len) return null;
                }
                if (!f.tileStands(x.tile, x.slot)) return null;
            },
            else => comptime unreachable,
        }
        return y;
    }

    fn tileStands(f: *const Fitter, tile: ?model.TileId, slot: ?usize) bool {
        const id = tile orelse return true;
        const t = f.now.tiles.items[f.tiles.get(id) orelse return false];
        return slot == null or slot.? < f.now.proto(t.protoId()).tracks.items.len;
    }

    /// The piece `from`, `len` long, of run `item`, as far as it still goes.
    fn pieceOf(items: []const model.Item, item: usize, from: u32, len: u32) ?[2]u32 {
        if (item >= items.len) return null;
        const has: usize = switch (items[item].what) {
            .run => |r| r.content.len,
            // (A table's words are its cells'.)
            .table => return .{ from, len },
            else => return null,
        };
        const at: u32 = @intCast(@min(from, has));
        return .{ at, @intCast(@min(len, has - at)) };
    }

    fn parentNow(f: *const Fitter, p: Parent) ?Parent {
        switch (p) {
            .space => |i| for (f.now.spaces.items, 0..) |s, k| if (s.id == f.was.spaces.items[i].id) return .{ .space = k },
            .panel => |i| if (f.now.panelIndex(f.was.panels.items[i].id)) |k| return .{ .panel = k },
        }
        return null;
    }

    fn parent(f: *const Fitter, p: Parent) ?Parent {
        return if (f.was.hasParent(p)) f.parents[f.was.parentSlot(p)] else null;
    }

    /// Track `r` of `p` as laid out, there now.
    fn track(f: *const Fitter, p: Parent, r: usize) ?usize {
        const to = f.parent(p) orelse return null;
        const had = f.was.regionsIn(p);
        if (r >= had.len) return null;
        const has = f.now.regionsIn(to);
        // (Nearly always where it was.)
        if (r < has.len and has[r].id == had[r].id) return r;
        for (has, 0..) |x, k| if (x.id == had[r].id) return k;
        return null;
    }

    fn of(f: *const Fitter, p: Parent, r: usize) ?model.TrackRef {
        return .{ .region = f.track(p, r) orelse return null, .parent = f.parent(p).? };
    }

    fn sameParents(f: *const Fitter) bool {
        if (f.was.parentCount() != f.now.parentCount()) return false;
        for (f.parents, 0..) |p, k| if (p == null or !p.?.eql(f.was.parentAt(k))) return false;
        return true;
    }

    fn sameLayers(f: *const Fitter) bool {
        if (!f.sameParents()) return false;
        for (f.was.spaces.items, f.now.spaces.items) |p, q| if (p.layers.items.len != q.layers.items.len or p.images.items.len != q.images.items.len) return false;
        return true;
    }
};
