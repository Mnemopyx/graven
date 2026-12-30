//! How a plan's printed parts are to come out (`layout.print_finish`): fuzzy
//! sides, a pattern on top surfaces, ironing, said of a whole part in its
//! operation's Properties, of an area drawn on it there too, and of a face
//! clicked in the plan's 3D view in that face's own. Nothing here changes the
//! design (Mnemopyx, 2026-12-28).

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const app = @import("main.zig");
const beads3d = @import("view3d/beads.zig");
const camera3d = @import("view3d/camera3d.zig");
const canvas_colours = @import("canvas/colours.zig");
const canvas_grids = @import("canvas/grids.zig");
const doc = @import("doc.zig");
const curves = @import("curves.zig");
const faces3d = @import("view3d/faces.zig");
const i18n = @import("i18n.zig");
const manufacture_view = @import("manufacture_view.zig");
const mesh_jobs = @import("view3d/mesh_jobs.zig");
const redraw = @import("redraw.zig");
const words = @import("words.zig");
const geom = layout.geom;
const v3 = geom.v3;
const manufacture = layout.model.manufacture;
const print_finish = layout.print_finish;
const ObjectId = layout.model.ObjectId;
const refId = layout.model.refId;
const PrintFinish = manufacture.PrintFinish;

/// A face of what a plan prints, chosen in its 3D view: by a point of it in
/// the design (so it holds whatever the view shows), to the micrometre.
pub const PlanFace = struct {
    plan: ObjectId,
    /// Its panel's or generated object's.
    of: ObjectId,
    at: [3]i32,
    normal: [3]i32,

    fn from(plan: ObjectId, of: ObjectId, f: print_finish.FacePoint) PlanFace {
        var out: PlanFace = .{ .plan = plan, .of = of, .at = undefined, .normal = undefined };
        for (&out.at, &out.normal, f.at, f.normal) |*a, *n, x, y| {
            a.* = @intFromFloat(@round(std.math.clamp(x, -2e6, 2e6) * 1000));
            n.* = @intFromFloat(@round(y * 1e6));
        }
        return out;
    }

    fn point(f: PlanFace) print_finish.FacePoint {
        var out: print_finish.FacePoint = .{};
        for (&out.at, &out.normal, f.at, f.normal) |*a, *n, x, y| {
            a.* = @as(f64, @floatFromInt(x)) / 1000;
            n.* = @as(f64, @floatFromInt(y)) / 1e6;
        }
        return out;
    }

    /// Whether what it is of is still printed by its plan.
    pub fn there(f: PlanFace) bool {
        const m = &doc.state.model;
        return finishOf(m.plans.items[m.planIndex(f.plan) orelse return false].*, f.of) != null;
    }
};

/// The finish of what `of` is, as `p` prints it; null: it does not.
fn finishOf(p: manufacture.Plan, of: ObjectId) ?PrintFinish {
    if (p.part(of)) |pt| return pt.finish;
    for (p.operations) |op| if (op.object(of)) |o| return o.finish;
    return null;
}

fn nameOf(of: ObjectId) []const u8 {
    const m = &doc.state.model;
    if (m.generatedPtr(of)) |g| return m.nameOf(g);
    return app.panelNameOf(of);
}

/// Sets the finish of `of` in plan `id`; edits in a row of one thing (`what`)
/// are one step back.
fn set(id: ObjectId, of: ObjectId, f: PrintFinish, what: []const u8) void {
    const m = &doc.state.model;
    const n = manufacture_view.planCopy(m.plans.items[m.planIndex(id) orelse return].*);
    for (@constCast(n.parts)) |*pt| if (refId(pt.panel) == of) {
        pt.finish = f;
    };
    for (n.operations) |op| for (@constCast(op.objects)) |*o| if (refId(o.object) == of) {
        o.finish = f;
    };
    app.actM(app.mergeKey(.{ "finish", what, id, of }), .setPlan, .{ id, n }) catch {};
}

/// `f` with the look of its spot `k` made `l`, or without it.
fn withSpot(f: PrintFinish, k: usize, l: ?print_finish.Look) PrintFinish {
    const ar = dvui.currentWindow().arena();
    var out = f;
    var spots: std.ArrayList(print_finish.Spot) = .empty;
    for (f.spots, 0..) |s, i| {
        if (i == k and l == null) continue;
        var t = s;
        if (i == k) t.look = l.?;
        spots.append(ar, t) catch return f;
    }
    out.spots = spots.items;
    return out;
}

// Properties ----------------------------------------------------------------

/// The finish of each part and object operation `k` prints from filament.
pub fn editor(id: ObjectId, p: manufacture.Plan, k: usize, n0: usize) void {
    const m = &doc.state.model;
    var n = n0;
    for (p.parts) |pt| {
        const pid = refId(pt.panel);
        if (m.panelIndex(pid) == null or !p.touches(k, pid) or !first(p, k, pid)) continue;
        thing(id, pid, pt.finish, n);
        n += 1000;
    }
    for (p.operations[k].objects) |o| {
        if (m.generatedPtr(refId(o.object)) == null) continue;
        thing(id, refId(o.object), o.finish, n);
        n += 1000;
    }
}

/// Whether operation `k` is the first that prints panel `pid`: a part is one
/// print, finished once.
fn first(p: manufacture.Plan, k: usize, pid: ObjectId) bool {
    for (p.operations[0..k], 0..) |op, i| if (doc.state.model.profileById(refId(op.process))) |pr| {
        if (pr.kind() == .fdm and p.touches(i, pid)) return false;
    };
    return true;
}

fn thing(id: ObjectId, of: ObjectId, f: PrintFinish, n0: usize) void {
    const m = &doc.state.model;
    const ar = dvui.currentWindow().arena();
    const name = nameOf(of);
    const saved_group = app.pushGroup("plan");
    defer app.popGroup(saved_group);
    app.headingAs("plan.finish", "{s}", .{words.fmt("Finish of {s}", .{name})}, n0);
    if (lookRows(name, f.look, .whole, n0 + 1)) |l| {
        var next = f;
        next.look = l;
        set(id, of, next, "look");
        return;
    }
    fuzzRows(id, of, f, name, n0 + 5);
    for (f.spots, 0..) |s, i| {
        const sn = n0 + 20 + 10 * i;
        const what = spotName(s, i);
        const full = words.fmt("{s} {s}", .{ name, what });
        app.propText(what, "{s}", .{i18n.text(switch (if (spotGone(of, s)) .gone else foundOf(id, of, f, i) orelse .yes) {
            .gone => "no longer there",
            .down => "on the bed",
            .yes => "finished otherwise",
        })}, sn);
        const kind: Kind = switch (s.where) {
            .area => .top,
            .face => |x| if (x.isSide()) .side else .top,
        };
        if (lookRows(full, s.look, kind, sn + 1)) |l| return set(id, of, withSpot(f, i, l), "spot");
        app.keyButton(@src(), "", flat(id, of, i) orelse continue, .{ .tag = app.listTag("plan.finish-remove", full), .id_extra = sn + 5 });
    }
    // The sketches drawn on it.
    if (m.panelIndex(of) == null) return;
    var names: std.ArrayList([]const u8) = .empty;
    var refs: std.ArrayList(layout.space_list.RefOf(layout.model.SketchItem)) = .empty;
    names.append(ar, i18n.text("choose a sketch on it")) catch return;
    for (m.sketches.items) |sk| {
        if (refId(sk.support.panel) != of) continue;
        const has = for (f.spots) |s| {
            if (s.where == .area and refId(s.where.area) == sk.id) break true;
        } else false;
        if (has) continue;
        names.append(ar, m.nameOf(sk)) catch return;
        refs.append(ar, layout.space_list.refTo(layout.model.SketchItem, sk)) catch return;
    }
    if (refs.items.len == 0) return;
    app.listItem("plan.finish-area", name);
    if (app.choiceRow("Finish an area", names.items, 0, n0 + 9)) |c| if (c > 0) {
        var next = f;
        // (Something to see at once.)
        next.spots = std.mem.concat(ar, print_finish.Spot, &.{ f.spots, &.{.{ .where = .{ .area = refs.items[c - 1] }, .look = .{ .top = .concentric } }} }) catch return;
        set(id, of, next, "area");
    };
}

const Kind = enum { whole, side, top };

/// The settings `l` of what is named `name`; null: not changed.
fn lookRows(name: []const u8, l: print_finish.Look, kind: Kind, n: usize) ?print_finish.Look {
    var next = l;
    if (kind != .top) {
        app.listItem("plan.finish-sides", name);
        // (Of one face, there are no holes to leave out.)
        const of_face = [_]print_finish.Sides{ .as_set, .smooth, .fuzzy };
        if (options(print_finish.Sides, "Sides", if (kind == .side) &of_face else std.enums.values(print_finish.Sides), l.sides, kind, n)) |x| next.sides = x;
    }
    if (kind != .side) {
        app.listItem("plan.finish-top", name);
        if (options(print_finish.Pattern, "Top surface", std.enums.values(print_finish.Pattern), l.top, kind, n + 1)) |x| next.top = x;
        app.listItem("plan.finish-ironing", name);
        const of_area = [_]print_finish.Ironing{ .as_set, .off, .top };
        if (options(print_finish.Ironing, "Ironing", if (kind == .top) &of_area else std.enums.values(print_finish.Ironing), l.ironing, kind, n + 2)) |x| next.ironing = x;
    }
    return if (std.meta.eql(next, l)) null else next;
}

fn options(comptime T: type, label: []const u8, all: []const T, now: T, kind: Kind, n: usize) ?T {
    const ar = dvui.currentWindow().arena();
    const names = ar.alloc([]const u8, all.len) catch return null;
    var at: usize = 0;
    for (all, names, 0..) |x, *d, i| {
        d.* = i18n.text(if (x == .as_set and kind != .whole)
            "As the rest"
        else if (T == print_finish.Ironing and x == .top and kind == .top)
            "Ironed"
        else
            x.label());
        if (x == now) at = i;
    }
    return all[app.choiceRow(label, names, at, n) orelse return null];
}

/// How coarse the fuzz is, where there is some.
fn fuzzRows(id: ObjectId, of: ObjectId, f: PrintFinish, name: []const u8, n: usize) void {
    if (!f.anyFuzzy()) return;
    var next = f;
    const own = f.fuzz_depth != null or f.fuzz_spacing != null;
    app.listItem("plan.finish-fuzz", name);
    if (app.choiceRow("Fuzz", &.{ i18n.text(print_finish.Sides.as_set.label()), i18n.text("Its own") }, @intFromBool(own), n)) |c| {
        // (What the slicers' own are.)
        next.fuzz_depth = if (c == 1) layout.model.measure.mm(0.3) else null;
        next.fuzz_spacing = if (c == 1) layout.model.measure.mm(0.8) else null;
        return set(id, of, next, "fuzz");
    }
    if (f.fuzz_depth) |x| {
        app.listItem("plan.finish-fuzz-depth", name);
        if (canvas_grids.measureProp("Fuzz depth", x, 0.01, 2, n + 1)) |v| {
            next.fuzz_depth = v;
            return set(id, of, next, "fuzz depth");
        }
    }
    if (f.fuzz_spacing) |x| {
        app.listItem("plan.finish-fuzz-spacing", name);
        if (canvas_grids.measureProp("Fuzz spacing", x, 0.05, 10, n + 2)) |v| {
            next.fuzz_spacing = v;
            return set(id, of, next, "fuzz spacing");
        }
    }
}

/// A spot in words, `i` its place among its part's.
fn spotName(s: print_finish.Spot, i: usize) []const u8 {
    const m = &doc.state.model;
    return switch (s.where) {
        .area => |r| if (m.sketchIndex(refId(r))) |k| words.fmt("Area {s}", .{m.nameOf(m.sketches.items[k])}) else words.fmt("Area {d}", .{i + 1}),
        .face => |f| words.fmt("Face {d}, {s}", .{ i + 1, faceWords(f) }),
    };
}

/// Which way a face looks, on the design.
fn faceWords(f: print_finish.FacePoint) []const u8 {
    if (!f.isSide()) return if (f.normal[2] > 0) words.fmt("top at {d:.1} mm", .{f.at[2]}) else words.fmt("underside at {d:.1} mm", .{f.at[2]});
    const n = f.normal;
    if (n[0] < -0.98) return i18n.text("left side");
    if (n[0] > 0.98) return i18n.text("right side");
    if (n[1] < -0.98) return i18n.text("front side");
    if (n[1] > 0.98) return i18n.text("back side");
    return words.fmt("side facing {d:.0}°", .{@mod(std.math.radiansToDegrees(std.math.atan2(n[1], n[0])) + 360, 360)});
}

/// What is found of spot `i` of `of`, as plan `id` was last worked out;
/// null: not yet.
fn foundOf(id: ObjectId, of: ObjectId, f: PrintFinish, i: usize) ?print_finish.Found {
    const h = hangsOf(id, of) orelse return null;
    // (One since added or taken away: it is being worked out again.)
    return if (h.found.len == f.spots.len) h.found[i] else null;
}

/// The faces and areas of plan `id` finished otherwise than the rest to no
/// effect: no longer there, or on the bed.
pub fn findLost(a: std.mem.Allocator, id: ObjectId) ![]const manufacture.Warning {
    const m = &doc.state.model;
    var out: std.ArrayList(manufacture.Warning) = .empty;
    var it: Spots = .{ .p = m.plans.items[m.planIndex(id) orelse return &.{}].* };
    while (it.next()) |x| {
        const f = finishOf(it.p, x.of) orelse continue;
        if (!f.spots[x.i].look.isSet()) continue;
        const found = foundOf(id, x.of, f, x.i) orelse continue;
        if (found == .yes) continue;
        try out.append(a, .{ .kind = if (found == .gone) .finish_gone else .finish_down, .panel = x.of, .layer = try a.dupe(u8, spotName(f.spots[x.i], x.i)), .spot = x.i });
    }
    return out.items;
}

/// Finishes a problem's face or area as the rest again.
pub fn fixFinishAsRest(p: *const app.Problem) void {
    const m = &doc.state.model;
    const id = p.plan orelse return;
    const of = p.container orelse return;
    const f = finishOf(m.plans.items[m.planIndex(id) orelse return].*, of) orelse return;
    const i = p.spot orelse return;
    if (i < f.spots.len) set(id, of, withSpot(f, i, null), "remove");
}

/// Whether the sketch or panel a spot is of is gone. (A face is looked for
/// when it is printed.)
fn spotGone(of: ObjectId, s: print_finish.Spot) bool {
    const m = &doc.state.model;
    if (s.where != .area) return false;
    const k = m.sketchIndex(refId(s.where.area)) orelse return true;
    return refId(m.sketches.items[k].support.panel) != of;
}

/// The Properties of a face chosen in a plan's 3D view.
pub fn faceProperties(f: PlanFace) void {
    const m = &doc.state.model;
    const p = m.plans.items[m.planIndex(f.plan) orelse return].*;
    const fin = finishOf(p, f.of) orelse return;
    const saved_group = app.pushGroup("plan");
    defer app.popGroup(saved_group);
    const name = nameOf(f.of);
    const at = f.point();
    app.propText("Of", "{s}", .{name}, 1);
    app.propText("Face", "{s}", .{faceWords(at)}, 2);
    app.headingAs("plan.finish", "{s}", .{i18n.text("Finish")}, 3);
    const k = spotAt(fin, at);
    // Which way it faces as it is printed is what counts.
    const down = if (hangsOf(f.plan, f.of)) |h| !at.isSide() and (at.normal[2] > 0) == h.stands.over else at.normal[2] < -0.7;
    if (down) return app.propText("On the bed", "{s}", .{i18n.text("It lies on the bed or faces it: the bed gives it its finish.")}, 4);
    const now: print_finish.Look = if (k) |i| fin.spots[i].look else .{};
    if (lookRows(name, now, if (at.isSide()) .side else .top, 10)) |l| {
        const ar = dvui.currentWindow().arena();
        var next = fin;
        if (!l.isSet()) {
            if (k) |i| next = withSpot(fin, i, null);
        } else if (k) |i| {
            next = withSpot(fin, i, l);
        } else next.spots = std.mem.concat(ar, print_finish.Spot, &.{ fin.spots, &.{.{ .where = .{ .face = at }, .look = l }} }) catch return;
        return set(f.plan, f.of, next, "face");
    }
    const fuzzy = now.sides == .fuzzy or (now.sides == .as_set and (fin.look.sides == .fuzzy or fin.look.sides == .fuzzy_and_holes));
    if (at.isSide() and fuzzy) fuzzRows(f.plan, f.of, fin, name, 14);
}

/// The spot of `f` that is the face at `at`.
fn spotAt(f: PrintFinish, at: print_finish.FacePoint) ?usize {
    for (f.spots, 0..) |s, i| if (s.where == .face and s.where.face.near(at)) return i;
    return null;
}

/// Spot `i` of `of` among all of plan `id`'s, for its button.
fn flat(id: ObjectId, of: ObjectId, i: usize) ?i32 {
    const m = &doc.state.model;
    var it: Spots = .{ .p = m.plans.items[m.planIndex(id) orelse return null].* };
    var n: i32 = 0;
    while (it.next()) |x| : (n += 1) if (x.of == of and x.i == i) return n;
    return null;
}

/// Every spot of a plan's parts, then of its objects.
const Spots = struct {
    p: manufacture.Plan,
    k: usize = 0,
    i: usize = 0,

    fn next(s: *Spots) ?struct { of: ObjectId, i: usize } {
        while (true) {
            const of, const f = s.thing() orelse return null;
            if (s.i < f.spots.len) {
                defer s.i += 1;
                return .{ .of = of, .i = s.i };
            }
            s.k += 1;
            s.i = 0;
        }
    }

    fn thing(s: Spots) ?struct { ObjectId, PrintFinish } {
        if (s.k < s.p.parts.len) return .{ refId(s.p.parts[s.k].panel), s.p.parts[s.k].finish };
        var k = s.k - s.p.parts.len;
        for (s.p.operations) |op| {
            if (k < op.objects.len) return .{ refId(op.objects[k].object), op.objects[k].finish };
            k -= op.objects.len;
        }
        return null;
    }
};

pub const handlers_finish = [_]app.ButtonHandler{
    app.handler("plan.finish-remove.*", struct {
        fn f(arg: i32) void {
            const c = manufacture_view.contextPlan() orelse return;
            var it: Spots = .{ .p = c.plan };
            var n: i32 = 0;
            while (it.next()) |x| : (n += 1) if (n == arg)
                return set(c.id, x.of, withSpot(finishOf(c.plan, x.of) orelse return, x.i, null), "remove");
        }
    }.f),
};

// In the plan's 3D view -------------------------------------------------------

/// A plan's mesh as its view shows it.
pub const Shown = struct { plan: ObjectId, faces: faces3d.Shown, hangs: []const mesh_jobs.Hangs };

fn hangsIn(hangs: []const mesh_jobs.Hangs, of: ObjectId) ?mesh_jobs.Hangs {
    for (hangs) |h| if (h.id() == of) return h;
    return null;
}

fn hangsOf(plan: ObjectId, of: ObjectId) ?mesh_jobs.Hangs {
    return hangsIn(mesh_jobs.planHangs(plan) orelse return null, of);
}

fn idOf(o: faces3d.Owner) ?ObjectId {
    return switch (o) {
        .panel, .generated => |id| id,
        else => null,
    };
}

/// What panel `of` is turned by on its canvas.
fn turnOf(of: ObjectId) ?geom.Affine {
    const pi = doc.state.model.panelIndex(of) orelse return null;
    return (app.placedOf(.{ .panel = pi }) orelse return null).map;
}

/// The face of the view at design point `f` of `of`.
fn faceIn(s: Shown, of: ObjectId, f: print_finish.FacePoint) ?faces3d.FaceRef {
    const h = hangsIn(s.hangs, of) orelse return null;
    var q = print_finish.stood(f, turnOf(of), h.stands);
    q.at[0] += h.at[0];
    q.at[1] += h.at[1];
    for (s.faces.owners) |o| if (idOf(o.owner) == of) {
        const to = @min(o.tris[1], s.faces.mesh.tris.len);
        const ti = print_finish.triangleAt(.{ .pos = s.faces.mesh.pos, .tris = s.faces.mesh.tris[@min(o.tris[0], to)..to] }, q) orelse continue;
        return faces3d.faceAt(s.faces, o.tris[0] + ti);
    };
    return null;
}

/// Face `r` of the view, by the middle of its largest triangle; the point it
/// is already finished by, if it is.
fn chosen(s: Shown, r: faces3d.FaceRef) ?PlanFace {
    const m = &doc.state.model;
    const of = idOf(r.owner) orelse return null;
    const fin = finishOf(m.plans.items[m.planIndex(s.plan) orelse return null].*, of) orelse return null;
    for (fin.spots) |x| if (x.where == .face) if (faceIn(s, of, x.where.face)) |g| {
        if (std.meta.eql(g, r)) return .from(s.plan, of, x.where.face);
    };
    const h = hangsIn(s.hangs, of) orelse return null;
    const ms = s.faces.mesh;
    var most: f64 = 0;
    var f: print_finish.FacePoint = .{};
    for (faces3d.faceTris(dvui.currentWindow().arena(), s.faces, r)) |ti| {
        const t = ms.tris[ti];
        const c = [3][3]f64{ v3.from32(ms.pos[t[0]]), v3.from32(ms.pos[t[1]]), v3.from32(ms.pos[t[2]]) };
        const x = v3.cross(v3.sub(c[1], c[0]), v3.sub(c[2], c[0]));
        if (v3.len(x) <= most) continue;
        most = v3.len(x);
        f.normal = v3.unit(x);
        for (&f.at, 0..) |*d, k| d.* = (c[0][k] + c[1][k] + c[2][k]) / 3;
    }
    if (most == 0) return null;
    f.at[0] -= h.at[0];
    f.at[1] -= h.at[1];
    return .from(s.plan, of, print_finish.designed(f, turnOf(of), h.stands));
}

var press_at: ?dvui.Point.Physical = null;

/// Where the plan's 3D view the pointer was last over is drawn.
pub var last_area: dvui.Rect.Physical = .{};

/// The pointer in a plan's 3D view `v`, seen before it turns the camera: the
/// face under it found; a click (not a drag) chooses it, one on nothing the
/// plan. Takes no event.
pub fn event(e: *dvui.Event, wd: *dvui.WidgetData, v: u8, area: dvui.Rect.Physical, cam: camera3d.Cam3d, s: Shown) void {
    const me = e.evt.mouse;
    last_area = area;
    switch (me.action) {
        .position, .motion => if (!dvui.captured(wd.id)) {
            const h = pick(s, area, cam, me.p);
            const same = if (faces3d.hover) |x| (x.view == v and h != null and std.meta.eql(x.hit.face, h.?.face)) else h == null;
            faces3d.hover = if (h) |x| .{ .view = v, .hit = x } else null;
            if (!same) redraw.ask();
        },
        .press => if (me.button == .left and dvui.eventMatchSimple(e, wd)) {
            press_at = me.p;
        },
        .release => if (me.button == .left) if (press_at) |from| {
            press_at = null;
            if (@abs(me.p.x - from.x) + @abs(me.p.y - from.y) > 4 * dvui.windowNaturalScale()) return;
            if (camera3d.view_cube.rect(area).contains(me.p)) return;
            const f: ?PlanFace = if (pick(s, area, cam, me.p)) |h| chosen(s, h.face) else null;
            doc.state.context = if (f) |x| .{ .plan_face = x } else .{ .plan = s.plan };
            redraw.ask();
        },
        else => {},
    }
}

/// The face there of something printed from filament.
fn pick(s: Shown, area: dvui.Rect.Physical, cam: camera3d.Cam3d, at: dvui.Point.Physical) ?faces3d.Hit {
    const h = faces3d.pick(s.faces, area, cam, at, .{}) orelse return null;
    return if (hangsIn(s.hangs, idOf(h.face.owner) orelse return null) != null) h else null;
}

/// The faces last found for a view's tint, while nothing they go by changes.
var kept: struct { key: u64 = 0, chosen: ?faces3d.FaceRef = null, finished: std.ArrayList(faces3d.FaceRef) = .empty } = .{};

/// Tints the face chosen, the one under the pointer and, while the plan or a
/// face of it is chosen, those finished otherwise than the rest.
pub fn tint(v: u8, area: dvui.Rect.Physical, s: Shown) void {
    const m = &doc.state.model;
    var h: std.hash.Wyhash = .init(doc.doc_generation);
    h.update(std.mem.asBytes(&m.revision));
    h.update(std.mem.asBytes(&s.faces.mesh.pos.ptr));
    h.update(std.mem.asBytes(&s.faces.mesh.tris.len));
    h.update(std.mem.asBytes(&doc.state.context.key()));
    const key = h.final();
    if (kept.key != key) {
        kept.key = key;
        kept.chosen = null;
        kept.finished.clearRetainingCapacity();
        const about = switch (doc.state.context) {
            .plan => |id| id == s.plan,
            .plan_face => |f| f.plan == s.plan,
            else => false,
        };
        if (about) if (m.planIndex(s.plan)) |i| {
            var it: Spots = .{ .p = m.plans.items[i].* };
            while (it.next()) |x| {
                const spot = finishOf(it.p, x.of).?.spots[x.i];
                if (spot.where != .face or !spot.look.isSet()) continue;
                if (faceIn(s, x.of, spot.where.face)) |r| kept.finished.append(std.heap.c_allocator, r) catch break;
            }
        };
        switch (doc.state.context) {
            .plan_face => |f| if (f.plan == s.plan) {
                kept.chosen = faceIn(s, f.of, f.point());
            },
            else => {},
        }
    }
    faces3d.tintThese(v, s.faces, null, kept.chosen, kept.finished.items, area);
}

/// The areas drawn on plan `p`'s parts to be finished otherwise, outlined
/// where they lie.
pub fn drawAreas(area: dvui.Rect.Physical, cam: camera3d.Cam3d, p: manufacture.Plan, hangs: []const mesh_jobs.Hangs) void {
    switch (doc.state.context) {
        .plan, .plan_face => {},
        else => return,
    }
    const m = &doc.state.model;
    const a = dvui.currentWindow().arena();
    const ax = camera3d.camAxes(cam);
    const width = 2 * dvui.windowNaturalScale();
    for (p.parts) |pt| for (pt.finish.spots) |s| {
        if (s.where != .area) continue;
        const pid = refId(pt.panel);
        const h = hangsIn(hangs, pid) orelse continue;
        const sk = m.sketches.items[m.sketchIndex(refId(s.where.area)) orelse continue];
        const pi = m.panelIndex(pid) orelse continue;
        if (refId(sk.support.panel) != pid) continue;
        const o = layout.print_finish.areaOf(a, sk) catch continue orelse continue;
        const map = turnOf(pid);
        const z = h.stands.height(layout.fab.faceZ(m.panels.items[pi].part.fab, sk.support.face)) + 0.05;
        // (Seen from its other side, the part hides it.)
        if (((ax[2][2] < 0) == sk.support.face.top) == h.stands.over) continue;
        for (o.wires) |w| for (w.segments) |g| {
            var from: ?[3]f64 = null;
            for (curves.run(dvui.currentWindow().arena(), &.{g}, .{ .tol = curves.at(cam.ppm) }) catch continue) |at| {
                var q = at;
                if (map) |mx| q = mx.apply(q);
                q = h.stands.map().apply(q);
                const to = [3]f64{ q.x + h.at[0], q.y + h.at[1], z };
                if (from) |x| dvui.Path.stroke(.{ .points = &.{ beads3d.screen(x, area, cam, ax), beads3d.screen(to, area, cam, ax) } }, .{ .thickness = width, .color = .{ .color = canvas_colours.now.selected } });
                from = to;
            }
        };
    };
}
