//! Cut, copy, paste and duplicate for what is drawn (Mnemopyx, 2026-12-31),
//! by the same keys, menu lines and buttons wherever that is; text and
//! sheets' cells have their own. Pasting is a tool of the kit
//! (`lib/tools/paste.zig`): it follows the pointer until it is clicked down.
//!
//! Elements are pasted by themselves; a group follows its original, and
//! Explode gives a copy its own geometry. So grouping is here too.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const tools = @import("graven_tools");
const app = @import("main.zig");
const doc = @import("doc.zig");
const keymap = @import("keymap.zig");
const redraw = @import("redraw.zig");
const platform = @import("graven_platform");
const canvas_groups = @import("canvas/groups.zig");
const canvas_levels = @import("canvas/levels.zig");
const canvas_run = @import("canvas/run.zig");
const sketch_pick = @import("sketch/pick.zig");
const sketch_place = @import("sketch/place.zig");
const sketch_run = @import("sketch/run.zig");
const sketch_select = @import("sketch/select.zig");
const sketch_session = @import("sketch/session.zig");
const sketch_tools = @import("sketch/tools.zig");
const kact = keymap.act;
const skl = layout.model.sketch_;
const Point = layout.geom.Point;

/// What was copied, and the sketch it was copied from.
const Held = struct {
    clip: *tools.Clipped,
    doc: u64,
    sketch: layout.model.ObjectId,

    fn letGo(h: *?Held) void {
        if (h.*) |x| x.clip.letGo();
        h.* = null;
    }
};

var copied: ?Held = null;
/// What the paste tool places: what was copied, or what is duplicated.
var placing: ?Held = null;

pub fn deinit() void {
    Held.letGo(&copied);
    Held.letGo(&placing);
    for ([_]*?Objects{ &held, &carried }) |h| Objects.letGo(h);
}

/// Runs `action`, if it is one of these: whether it could be done now.
pub fn run(action: keymap.ActionId) ?bool {
    switch (action) {
        kact("edit.cut"), kact("edit.copy"), kact("edit.paste"), kact("edit.duplicate"), kact("edit.group"), kact("edit.explode") => {},
        else => return null,
    }
    if (doc.sketch_edit == null) {
        if (app.activeKind() != .canvas or doc.state.model.spaces.items.len == 0) return false;
        onCanvas(action);
        redraw.ask();
        return true;
    }
    switch (action) {
        kact("edit.copy") => _ = copy(),
        kact("edit.cut") => if (copy()) {
            sketch_select.skDeleteSelection();
            app.tell("Cut. ");
        },
        kact("edit.paste") => {
            const c = copied orelse {
                app.tell("Nothing is copied yet: choose geometry and copy it first. ");
                return true;
            };
            place(.{ .clip = c.clip.use(), .doc = c.doc, .sketch = c.sketch });
        },
        kact("edit.duplicate") => if (take()) |h| place(h),
        kact("edit.group") => group(),
        kact("edit.explode") => explode(),
        else => unreachable,
    }
    redraw.ask();
    return true;
}

/// Whether there is something chosen to cut, copy or duplicate.
pub fn canCopy() bool {
    if (doc.sketch_edit == null) return objects(dvui.currentWindow().arena()).len > 0;
    const it = sketch_session.skItem() orelse return false;
    for (doc.sk_sel.items) |p| if (geometryOf(p)) |g| if (skl.copying.canCopy(it.sketch, g)) return true;
    return false;
}

pub fn canPaste() bool {
    return if (doc.sketch_edit != null) copied != null else held != null and held.?.doc == doc.doc_generation;
}

fn geometryOf(p: sketch_pick.SkPick) ?skl.GeomId {
    return switch (p) {
        .curve => |g| g,
        .piece => |f| f.geom,
        .point => |r| if (r.role == .point) r.geom else null,
        else => null,
    };
}

/// What is chosen, each once.
fn chosen(s: *const skl.Sketch, a: std.mem.Allocator) []const skl.GeomId {
    var out: std.ArrayList(skl.GeomId) = .empty;
    for (doc.sk_sel.items) |p| {
        const g = geometryOf(p) orelse continue;
        if (!skl.copying.canCopy(s, g) or std.mem.indexOfScalar(skl.GeomId, out.items, g) != null) continue;
        out.append(a, g) catch break;
    }
    return out.items;
}

/// How many elements are chosen: objects, and geometry of no object.
fn elements(s: *const skl.Sketch) usize {
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    var seen: std.ArrayList(skl.GroupId) = .empty;
    var n: usize = 0;
    for (chosen(s, arena.allocator())) |g| {
        if (skl.composite.objectOf(s, g)) |o| {
            if (std.mem.indexOfScalar(skl.GroupId, seen.items, o) != null) continue;
            seen.append(arena.allocator(), o) catch return n;
        }
        n += 1;
    }
    return n;
}

fn take() ?Held {
    const it = sketch_session.skItem() orelse return null;
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const gs = chosen(it.sketch, arena.allocator());
    if (gs.len == 0) {
        app.tell("Choose geometry first: click it, or drag a box round it. ");
        return null;
    }
    const clip = tools.Clipped.make(doc.state.gpa, it.sketch, gs, base(it.sketch, gs)) catch {
        app.tell("That could not be copied. ");
        return null;
    };
    return .{ .clip = clip, .doc = doc.doc_generation, .sketch = home() };
}

/// The point it is pasted by: the one of it nearest the pointer.
fn base(s: *const skl.Sketch, gs: []const skl.GeomId) Point {
    const near = sketch_pick.sk_pointer;
    var best: ?Point = null;
    for (gs) |g| {
        var buf: [3]skl.PointRef = undefined;
        for (skl.copying.pointsOf(s, g, &buf)) |r| {
            const p = s.point(r) catch continue;
            if (best == null or (near != null and tools.dist(p, near.?) < tools.dist(best.?, near.?))) best = p;
        }
    }
    return best orelse near orelse .{ .x = 0, .y = 0 };
}

fn home() layout.model.ObjectId {
    return doc.state.model.sketches.items[doc.sketch_edit.?.sketch].id;
}

fn copy() bool {
    const h = take() orelse return false;
    Held.letGo(&copied);
    copied = h;
    app.tell("Copied: Ctrl+V pastes it. ");
    return true;
}

fn place(h: Held) void {
    Held.letGo(&placing);
    placing = h;
    sketch_tools.skChooseTool(.paste);
    sketch_place.sk_step_typed = @splat(null);
}

/// What the paste tool has to place, and whether it came from the sketch
/// being edited.
pub fn toPlace() struct { clip: ?*tools.Clipped, own: bool } {
    const h = placing orelse return .{ .clip = null, .own = false };
    return .{ .clip = h.clip, .own = h.doc == doc.doc_generation and doc.sketch_edit != null and h.sketch == home() };
}

/// What is chosen can be made a group.
pub fn canGroup() bool {
    if (doc.sketch_edit == null) return doc.state.context == .selection and doc.selection.items.len > 1;
    const it = sketch_session.skItem() orelse return false;
    return elements(it.sketch) >= 2;
}

fn group() void {
    const it = sketch_session.skItem() orelse return;
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    if (elements(it.sketch) < 2) return app.tell("Choose two elements or more to group. ");
    const gs = chosen(it.sketch, arena.allocator());
    const first = sketch_session.skEdit(.{ .group = gs }) orelse return;
    const now = sketch_session.skItem() orelse return;
    if (skl.composite.objectOf(now.sketch, first)) |o| sketch_select.skSelectObject(now.sketch, o, false, null);
    sketch_session.tellKept("Grouped: it moves as one, and copies of it follow it. Explode takes it apart. ");
}

/// Whether the object chosen can be taken apart.
pub fn canExplode() bool {
    if (doc.sketch_edit == null) return switch (doc.state.context) {
        .group => true,
        .tile => |id| doc.state.model.panelTileOf(id) != null,
        else => false,
    };
    const it = sketch_session.skItem() orelse return false;
    const s = it.sketch;
    const o = app.skSelectedObject(it) orelse return false;
    const g = s.groups.get(o) catch return false;
    return switch (g.kind) {
        .library, .offset, .symmetry, .plain, .linked => true,
        else => false,
    };
}

fn explode() void {
    if (!canExplode()) return app.tell("Choose an object to explode: a group, a copy of one, or a shape. ");
    const it = sketch_session.skItem().?;
    const o = app.skSelectedObject(it).?;
    const copy_of = skl.linked.ofGroup(it.sketch, o) != null;
    const was = (it.sketch.groups.get(o) catch return).kind;
    doc.sk_sel.clearRetainingCapacity();
    const n0 = it.sketch.geometry.items.len;
    if (sketch_session.skEdit(.{ .explode = o }) == null) return;
    sketch_session.tellKept(if (copy_of)
        "Exploded: this copy has its own geometry and constraints now. Its original is as it was. "
    else if (was == .plain)
        "Exploded: ungrouped, its elements are as they were. "
    else
        "Exploded: its geometry and constraints are ordinary now, as they were. ");
    // What was made stays chosen.
    const now = sketch_session.skItem() orelse return;
    select(now.sketch, n0);
}

/// Everything from geometry `n0` on, chosen.
fn select(s: *const skl.Sketch, n0: usize) void {
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    var gs: std.ArrayList(skl.GeomId) = .empty;
    for (n0..s.geometry.items.len) |g| gs.append(arena.allocator(), @intCast(g)) catch return;
    choose(s, gs.items);
}

/// Geometry `gs` chosen, and nothing else.
pub fn choose(s: *const skl.Sketch, gs: []const skl.GeomId) void {
    if (gs.len == 0) return;
    doc.sk_sel.clearRetainingCapacity();
    doc.sk_clicked.clearRetainingCapacity();
    for (gs) |g| if (skl.copying.canCopy(s, g))
        doc.sk_sel.append(doc.state.gpa, if (s.geometry.items[g].kind == .point) .{ .point = .{ .geom = g, .role = .point } } else .{ .curve = g }) catch return;
}

/// `f`, whatever edits it makes, one step to undo.
pub fn oneStep(f: *const fn () void) void {
    const was = sketch_session.sk_edit_merge;
    defer sketch_session.sk_edit_merge = was;
    if (was == null) sketch_session.sk_edit_merge = app.mergeKey(.{ "edit step", platform.monotonicNs() });
    f();
}

// On a canvas ----------------------------------------------------------------

/// Objects of the document copied (or cut: they go when they are pasted),
/// by their IDs.
const Objects = struct {
    ids: []ObjectId,
    /// What stands for each once it is gone: the tile its group became.
    alt: []ObjectId,
    at: Point,
    cut: bool,
    doc: u64,
    serial: u32,

    fn letGo(h: *?Objects) void {
        if (h.*) |x| {
            doc.state.gpa.free(x.ids);
            doc.state.gpa.free(x.alt);
        }
        h.* = null;
    }

    fn again(x: Objects) ?Objects {
        const gpa = doc.state.gpa;
        const ids = gpa.dupe(ObjectId, x.ids) catch return null;
        const alt = gpa.dupe(ObjectId, x.alt) catch {
            gpa.free(ids);
            return null;
        };
        var c = x;
        c.ids = ids;
        c.alt = alt;
        return c;
    }
};

const ObjectId = layout.model.ObjectId;

/// What was copied, and what is being placed.
var held: ?Objects = null;
var carried: ?Objects = null;
var serial: u32 = 0;

fn onCanvas(action: keymap.ActionId) void {
    canvas_run.settle();
    switch (action) {
        kact("edit.copy"), kact("edit.cut") => {
            const h = takeObjects(action == kact("edit.cut")) orelse return;
            Objects.letGo(&held);
            held = h;
            app.tell(if (h.cut) "Cut: Ctrl+V moves it; until then it stays where it is. " else "Copied: Ctrl+V pastes it. ");
        },
        kact("edit.paste") => {
            const h = held orelse return app.tell("Nothing is copied yet: choose something and copy it first. ");
            if (h.doc != doc.doc_generation) return app.tell("That was copied in another document: pasting between documents is not in yet. ");
            placeObjects(h.again() orelse return);
        },
        kact("edit.duplicate") => placeObjects(takeObjects(false) orelse return),
        kact("edit.group") => if (canGroup()) canvas_groups.groupSelection() else app.tell("Choose two or more things to group: Shift+click them, or drag a box round them (A). "),
        kact("edit.explode") => {
            if (!canExplode()) return app.tell("Choose a group or a tile on a panel to explode. ");
            const tile = doc.state.context == .tile;
            _ = app.runButtonAction(.{ .action = if (tile) kact("tile.explode") else kact("group.ungroup"), .arg = 0 });
            app.tell(if (tile) "Exploded: this copy has its own elements now. The others are as they were. " else "Exploded: ungrouped, its elements are as they were. ");
        },
        else => unreachable,
    }
}

/// What is chosen that can be copied, less what is in or on another of it.
fn objects(a: std.mem.Allocator) []const ObjectId {
    const m = &doc.state.model;
    var all: std.ArrayList(ObjectId) = .empty;
    all.appendSlice(a, doc.selection.items) catch return &.{};
    if (all.items.len == 0) {
        const one: ?ObjectId = switch (doc.state.context) {
            .tile => |id| if (m.panelTileOf(id) != null) id else null,
            .sketch => |sc| if (sc.space < m.spaces.items.len and sc.index < m.spaces.items[sc.space].sketch_views.items.len) m.spaces.items[sc.space].sketch_views.items[sc.index].id else null,
            else => |c| canvas_levels.objectOfContext(c),
        };
        all.append(a, one orelse return &.{}) catch return &.{};
    }
    var out: std.ArrayList(ObjectId) = .empty;
    for (all.items) |id| {
        if (m.turnable(id) == null or std.mem.indexOfScalar(ObjectId, out.items, id) != null) continue;
        const in = for (all.items) |o| {
            if (o != id and m.holdsObject(o, id)) break true;
        } else false;
        if (!in) out.append(a, id) catch break;
    }
    return out.items;
}

fn takeObjects(cut: bool) ?Objects {
    const m = &doc.state.model;
    const ids = objects(dvui.currentWindow().arena());
    if (ids.len == 0) {
        app.tell("Choose something first: a shape, panel, track, tile, figure, image or group. ");
        return null;
    }
    // By the corner of it nearest the pointer.
    var b: layout.geom.Box = .empty;
    for (ids) |id| if (m.shownBox(id)) |x| {
        b = b.join(x);
    };
    if (b.isEmpty()) {
        const p = m.placeOf(ids[0]);
        b = .{ .x0 = p.x, .y0 = p.y, .x1 = p.x, .y1 = p.y };
    }
    const near = doc.state.mouse orelse Point{ .x = b.x0, .y = b.y1 };
    serial +%= 1;
    const h: Objects = .{
        .ids = @constCast(ids),
        .alt = @constCast(ids),
        .at = .{
            .x = if (@abs(near.x - b.x0) <= @abs(near.x - b.x1)) b.x0 else b.x1,
            .y = if (@abs(near.y - b.y0) <= @abs(near.y - b.y1)) b.y0 else b.y1,
        },
        .cut = cut,
        .doc = doc.doc_generation,
        .serial = serial,
    };
    return h.again();
}

fn placeObjects(h: Objects) void {
    const m = &doc.state.model;
    // What is still there; its group's tile where the group is one now.
    var n: usize = 0;
    for (h.ids, h.alt) |id, alt| {
        const now = if (m.turnable(id) != null) id else if (m.turnable(alt) != null) alt else continue;
        h.ids[n] = now;
        n += 1;
    }
    Objects.letGo(&carried);
    carried = h;
    if (n < h.ids.len) {
        const kept = doc.state.gpa.dupe(ObjectId, h.ids[0..n]) catch return Objects.letGo(&carried);
        doc.state.gpa.free(h.ids);
        carried.?.ids = kept;
        if (n == 0) {
            Objects.letGo(&carried);
            return app.tell("What was copied is no longer there. ");
        }
    }
    canvas_run.choose(.paste, null);
}

/// What the canvas's paste tool places.
pub fn placingObjects() struct { ids: []const ObjectId, at: Point, cut: bool, serial: u32 } {
    const h = carried orelse return .{ .ids = &.{}, .at = .{ .x = 0, .y = 0 }, .cut = false, .serial = 0 };
    if (h.doc != doc.doc_generation) return .{ .ids = &.{}, .at = h.at, .cut = false, .serial = h.serial };
    return .{ .ids = h.ids, .at = h.at, .cut = h.cut, .serial = h.serial };
}

/// It was placed at `at`: `ids`, each now of `of`. They are what is chosen.
pub fn pasted(ids: []const ObjectId, of: []const ObjectId, at: Point) void {
    if (carried) |c| if (held) |*h| if (h.serial == c.serial) {
        for (h.ids, h.alt) |id, *alt| {
            for (c.ids, 0..) |x, i| if ((x == id or x == alt.*) and i < of.len) {
                alt.* = of[i];
                break;
            };
        }
        // Cut, it has gone where it goes: pasted again, copies of it, from
        // where it is now.
        if (h.cut) {
            h.cut = false;
            h.at = at;
        }
    };
    const m = &doc.state.model;
    doc.selection.clearRetainingCapacity();
    doc.segment_picks.clearRetainingCapacity();
    if (ids.len == 1) {
        if (m.panelTileOf(ids[0]) != null) {
            doc.state.context = .{ .tile = ids[0] };
            return;
        }
        if (m.group(ids[0]) != null) {
            doc.state.context = .{ .group = ids[0] };
            return;
        }
        doc.state.context = if (m.locate(ids[0])) |loc| switch (loc) {
            .panel => |pi| .{ .panel = pi },
            .art => |l| .{ .art = .{ .panel = l.panel, .index = l.index } },
            .region => |l| .{ .region = .{ .parent = l.parent, .region = l.index } },
        } else canvas_levels.contextOfObject(ids[0]);
    } else doc.state.context = .selection;
    doc.selection.appendSlice(doc.state.gpa, ids) catch {};
}
