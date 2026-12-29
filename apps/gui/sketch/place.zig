const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const icons = @import("../icons.zig");
const docviews = @import("graven_ui").views;
const i18n = @import("../i18n.zig");
const camera3d = @import("../view3d/camera3d.zig");
const style_props = @import("../style_props.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const Boundary = geom.path.Path;
const Parent = layout.model.Parent;
const ObjectId = layout.model.ObjectId;
const strokefont = geom.strokefont;
const SkTool = @import("tools.zig").SkTool;
const app = @import("../main.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_pointer = @import("../canvas/pointer.zig");
const canvas_grids = @import("../canvas/grids.zig");
const canvas_dims = @import("../canvas/dims.zig");
const flow_view = @import("../flow/root.zig");
const skl = layout.model.sketch_;
const marks = layout.sketch_marks;
const Tags = layout.tags.Tags;
const pad_colour = layout.fab.stock_colour;
const canvas_theme = @import("../canvas/theme.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const accepted = @import("../fields.zig");
const elements = @import("../elements.zig");
const ui_labels = @import("../labels.zig");
const mesh_jobs = @import("../view3d/mesh_jobs.zig");
const ref_planes = @import("../view3d/ref_planes.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const title_bar = @import("../title_bar.zig");
const TileId = layout.TileId;
const occt3d = @import("graven_occt3d");
const sketch_session = @import("session.zig");
const sketch_tools = @import("tools.zig");
const sketch_pick = @import("pick.zig");
const tools = @import("graven_tools");
const sketch_run = @import("run.zig");
const sketch_ink = @import("ink.zig");
const canvas_snap = @import("../canvas/snap.zig");
const canvas_events = @import("../canvas/events.zig");
const redraw = @import("../redraw.zig");
const figure_tol = layout.model.figure_tolerance;

/// Where a click lands: on the locked point of interest, else at the
/// pointer.
pub fn skClickPoint() ?geom.Point {
    sk_auto_on = null;
    sk_auto_lie = null;
    sk_auto_like = null;
    sk_auto_kept = .{};
    sk_auto_near = .{};
    if (doc.sk_lock) |l| return l.at;
    const p = sketch_pick.sk_pointer orelse return null;
    // (Where the way it lies counts, Alt frees that: nothing takes it.)
    if (sketch_run.turns() and dvui.currentWindow().modifiers.alt()) return p;
    return skAutoPoint(skTypedTarget(skSnap(p)));
}

// Auto constraints (the owner, 2026-11-29: joined and closed paths made
// easier) ------------------------------------------------------------------

/// What is done with a constraint that a place being drawn to suggests:
/// nothing; shown by the pointer, made when its key accepts it (Mnemopyx:
/// nothing applied silently); or made without asking.
pub const Offering = enum { off, offer, apply };

/// Each kind of constraint offered (`tools.Offers` says which a tool's
/// question can take): a place exactly on another element's point, joined
/// to it; one near a curve, put on it and held on it; a line within
/// `level_pct` (its slope, in percent) of horizontal or vertical, made so
/// (moved there only once accepted). Not to members of composite or macro
/// objects. `relate`: a line as near parallel or square to one it starts
/// on or the pointer touched last, tangent to a circle or an arc, or of one
/// size with it (`tools.relate`). Alt held: none.
pub const SkAuto = struct { join: Offering = .offer, on_curve: Offering = .offer, level: Offering = .offer, relate: Offering = .offer, level_pct: f32 = 5 };

pub var sk_auto: SkAuto = .{};

/// What the last `skClickPoint` put the click on, and the way the line to
/// it lies or nearly does: given to the click.
pub var sk_auto_on: ?sketch_pick.SkPick = null;

pub var sk_auto_lie: ?tools.Lie = null;
pub var sk_auto_like: ?skl.GeomId = null;

/// What of it was made so without being accepted; and what else it nearly
/// is, where the pointer is.
var sk_auto_kept: tools.Kept = .{};
pub var sk_auto_near: tools.Hints = .{};

/// The curve the pointer touched last while drawing: lines are offered to
/// lie as it does.
pub var sk_touched: ?skl.GeomId = null;

/// Whether geometry `g` may be auto-constrained to: not a member of a
/// composite or macro object (library objects, such as circles and arcs,
/// are basic shapes and may).
fn skAutoTarget(s: *const skl.Sketch, g: skl.GeomId) bool {
    if (g < 3) return true;
    const o = skl.composite.objectOf(s, g) orelse return true;
    const grp = s.groups.get(o) catch return false;
    return grp.kind == .library or grp.kind == .plain;
}

/// The place on curve `g` that a click at `p` is for: a point on it or a
/// crossing of it within the pick radius (not its own ends), `p` where that
/// is on it (a middle, snapped to), else the nearest to the pointer.
pub fn skOnCurve(s: *const skl.Sketch, g: skl.GeomId, p: geom.Point) geom.Point {
    const eps = 1e-6;
    if (!canvas_snap.altHeld()) {
        for (sketch_pick.sk_hits[0..sketch_pick.sk_nhits]) |h| switch (h.pick) {
            .crossing => |x| if (x.a == g or x.b == g) return x.at,
            .point => |r| if (r.geom != g) {
                const at = s.point(r) catch continue;
                if (sketch_pick.skDist(skl.pieces.nearestOn(s, g, at) orelse continue, at) < eps) return at;
            },
            else => {},
        };
        if (skl.pieces.nearestOn(s, g, p)) |on| if (sketch_pick.skDist(on, p) < eps) return on;
    }
    const q = sketch_pick.sk_pointer orelse p;
    return skl.pieces.nearestOn(s, g, q) orelse q;
}

/// Click point `q` (snapped) as what is offered and accepted there has it.
fn skAutoPoint(q0: geom.Point) geom.Point {
    var q = q0;
    const held = sketch_run.holding();
    if ((sketch_tools.sk_tool == .none and !held) or canvas_snap.altHeld()) return q;
    const asked = sketch_run.asking() orelse return q;
    if (asked.kind == .free or (held and asked.offers.on == .nothing)) return q;
    const it = sketch_session.skItem() orelse return q;
    const s = it.sketch;
    const typed = !held and sk_step_of.tool == sketch_tools.sk_tool and sk_step_of.n == sketch_run.clicks().len;
    if (!held) for (sketch_pick.sk_hits[0..sketch_pick.sk_nhits]) |h| if (h.pick == .curve and h.pick.curve >= 3 and skAutoTarget(s, h.pick.curve)) {
        sk_touched = h.pick.curve;
        break;
    };
    // How the line to it lies, and its length: put so when that is accepted
    // (then wherever the pointer goes), else only offered when near.
    var line: ?struct { from: tools.Answer, lie: ?tools.Lie } = null;
    const reach = 6 * dvui.windowNaturalScale() / doc.state.view.ppm;
    if (asked.offers.lie != .nothing or asked.offers.like != .nothing) if (sketch_run.last()) |from| {
        const near = tools.relate.hints(s, asked.offers, from, q, .{ .slope = sk_auto.level_pct / 100.0, .level = sk_auto.level != .off, .others = sk_auto.relate != .off, .touched = sk_touched });
        sk_auto_near = near;
        const taken = sketch_run.taken();
        const d = if (typed) sk_step_typed[2] else null;
        const all = sk_auto.relate == .apply;
        // An angle typed is kept.
        sk_auto_lie = if (typed and sk_step_typed[3] != null) null else taken.lie orelse if (d != null) null else (if (sk_auto.level == .apply) near.level else null) orelse if (all) near.turned orelse near.tangent else null;
        sk_auto_like = if (d != null) null else taken.like orelse if (all) near.like else null;
        sk_auto_kept = .{ .lie = sk_auto_lie != null and taken.lie == null, .like = sk_auto_like != null and taken.like == null };
        if (sk_auto_lie != null or sk_auto_like != null) {
            line = .{ .from = from, .lie = sk_auto_lie };
            q = tools.relate.place(s, sk_auto_lie, from, q, d orelse if (sk_auto_like) |g| tools.relate.size(s, asked.offers.like, g) else null, reach);
        }
    };
    // On the curve accepted, wherever the pointer goes.
    const kept_on: ?skl.GeomId = switch (sketch_run.taken().on) {
        .curve => |g| if (g < s.geometry.items.len and !s.geometry.items[g].removed) g else null,
        else => null,
    };
    // On a point already there.
    if (sk_auto.join != .off and kept_on == null) {
        const eps = 1e-6;
        for (sketch_pick.sk_hits[0..sketch_pick.sk_nhits]) |h| switch (h.pick) {
            .point => |r| if (sketch_pick.skDist(h.at, q) < eps and skAutoTarget(s, r.geom) and sketch_run.canHold(q, h.pick)) {
                sk_auto_on = h.pick;
                return q;
            },
            .crossing => |x| if (sketch_pick.skDist(x.at, q) < eps and skAutoTarget(s, x.a) and skAutoTarget(s, x.b) and sketch_run.canHold(q, h.pick)) {
                sk_auto_on = h.pick;
                return q;
            },
            else => {},
        };
    }
    // Near a curve: placed on it (where the line meets it, when it is
    // made to lie some way).
    // Values typed for the step place it exactly: not moved onto a curve.
    const valued = typed and for (sk_step_typed) |v| {
        if (v != null) break true;
    } else false;
    if (!valued) if (kept_on) |g| if (sketch_run.canHold(q, .{ .curve = g })) if (skOnto(s, g, q, if (line) |l| .{ l.from, l.lie } else null, reach)) |on| {
        sk_auto_on = .{ .curve = g };
        return on;
    };
    if (sk_auto.on_curve != .off and !valued) {
        for (sketch_pick.sk_hits[0..sketch_pick.sk_nhits]) |h| switch (h.pick) {
            .curve => |cv| {
                if (cv < 3 or cv >= s.geometry.items.len or !skAutoTarget(s, cv) or !sketch_run.canHold(q, h.pick)) continue;
                if (s.geometry.items[cv].removed) continue;
                const on = skOnto(s, cv, q, if (line) |l| .{ l.from, l.lie } else null, reach) orelse continue;
                if (sketch_pick.skDist(on, q) > reach) continue;
                sk_auto_on = .{ .curve = cv };
                return on;
            },
            else => {},
        };
    }
    return q;
}

/// Where on curve `cv` a place at `q` goes: the nearest, or, for the end
/// of a line that lies some way (`line`: from where, and how), where the
/// line meets it.
fn skOnto(s: *const skl.Sketch, cv: skl.GeomId, q: geom.Point, line: ?struct { tools.Answer, ?tools.Lie }, reach: f64) ?geom.Point {
    const g = s.geometry.items[cv];
    const on = sketch_pick.skNearestOn(s, g, cv, q) orelse return null;
    const from, const lie = line orelse return on;
    // Of a set length, it is on the curve or it is not.
    if (sk_auto_like != null) return if (sketch_pick.skDist(on, q) > 1e-6) null else on;
    // Alternate between the curve and the line until they meet (they cross
    // there).
    var t = q;
    for (0..40) |_| t = tools.relate.place(s, lie, from, sketch_pick.skNearestOn(s, g, cv, t) orelse break, null, reach);
    const met = sketch_pick.skNearestOn(s, g, cv, t) orelse return null;
    return if (sketch_pick.skDist(met, t) > 1e-7) null else t;
}

/// Sketch point `p` (in the sketch's frame) snapped, through the shared
/// snapper (`geom.snap`, as the canvas's drags): onto the sketch's other
/// points (and lined up with them across either axis), segments'
/// midpoints, its infinite lines and their crossings; else the grid of the
/// space the sketch is placed in. Alt held flips grid and object snapping. `moving`: the point
/// being dragged (it and what lies on it are no targets).
pub fn skSnap(p: geom.Point) geom.Point {
    const it = sketch_session.skItem() orelse return p;
    const moving: ?geom.Point = if (sketch_run.held()) |h| (if (h.on == .point) it.sketch.point(h.on.point) catch null else null) else null;
    const s = skSnapper(it, moving);
    const r = s.point(.{ .x = p.x + it.at.x, .y = p.y + it.at.y }, true, true, canvas_snap.snapTol());
    canvas_snap.snap_guide = r;
    return .{ .x = p.x + r.dx, .y = p.y + r.dy };
}

var sk_snap_cache: struct { frame: i128 = -1, s: geom.snap.Snapper = .{} } = .{};

fn skSnapper(it: sketch_session.SkPlace, moving: ?geom.Point) *const geom.snap.Snapper {
    const now_frame = dvui.frameTimeNS();
    if (sk_snap_cache.frame == now_frame) return &sk_snap_cache.s;
    const a = dvui.currentWindow().arena();
    var s: geom.snap.Snapper = .{ .grid = canvas_snap.snapStep() };
    if (canvas_snap.snapObjectsOn() and doc.state.view.ppm > 0) {
        const sk = it.sketch;
        const o = it.at;
        const Add = struct {
            fn pt(sn: *geom.snap.Snapper, al: std.mem.Allocator, q: geom.Point, off: geom.Point, mv: ?geom.Point) void {
                if (mv) |m| if (@abs(m.x - q.x) < 1e-9 and @abs(m.y - q.y) < 1e-9) return;
                sn.addAligned(al, .{ .x = q.x + off.x, .y = q.y + off.y }) catch {};
            }
        };
        for (sk.geometry.items, 0..) |g, gi| {
            if (g.removed) continue;
            const id: skl.GeomId = @intCast(gi);
            const P = struct {
                fn at(skk: *const skl.Sketch, gid: skl.GeomId, role: @FieldType(skl.PointRef, "role")) ?geom.Point {
                    return skk.point(.{ .geom = gid, .role = role }) catch null;
                }
            };
            switch (g.kind) {
                .point, .affine => if (P.at(sk, id, .point)) |q| Add.pt(&s, a, q, o, moving),
                .segment => {
                    const p0 = P.at(sk, id, .start);
                    const p1 = P.at(sk, id, .end);
                    if (p0) |q| Add.pt(&s, a, q, o, moving);
                    if (p1) |q| Add.pt(&s, a, q, o, moving);
                    if (p0 != null and p1 != null) {
                        const mid: geom.Point = .{ .x = (p0.?.x + p1.?.x) / 2, .y = (p0.?.y + p1.?.y) / 2 };
                        if (moving == null or (sketch_pick.skDist(moving.?, p0.?) > 1e-9 and sketch_pick.skDist(moving.?, p1.?) > 1e-9)) s.addPoint(a, .{ .x = mid.x + o.x, .y = mid.y + o.y }) catch {};
                    }
                },
                .circle => if (P.at(sk, id, .centre)) |q| Add.pt(&s, a, q, o, moving),
                .arc => for ([_]@FieldType(skl.PointRef, "role"){ .centre, .start, .end }) |role| {
                    if (P.at(sk, id, role)) |q| Add.pt(&s, a, q, o, moving);
                },
                .ellipse => for ([_]@FieldType(skl.PointRef, "role"){ .centre, .major, .minor, .start, .end }) |role| {
                    if (P.at(sk, id, role)) |q| Add.pt(&s, a, q, o, moving);
                },
                // Its ends snap; its handles do not (they are shape, not
                // place).
                .bezier => for ([_]@FieldType(skl.PointRef, "role"){ .start, .end }) |role| {
                    if (P.at(sk, id, role)) |q| Add.pt(&s, a, q, o, moving);
                },
                .ray => |r| if (P.at(sk, id, .origin)) |q| {
                    Add.pt(&s, a, q, o, moving);
                    const ang = sk.vars.items[r.angle];
                    s.addLine(a, .{ .x = q.x + o.x, .y = q.y + o.y }, .{ .x = @cos(ang), .y = @sin(ang) }) catch {};
                },
                .line => |l| {
                    const th = sk.vars.items[l.theta];
                    const rho = sk.vars.items[l.rho];
                    s.addLine(a, .{ .x = rho * @cos(th) + o.x, .y = rho * @sin(th) + o.y }, .{ .x = -@sin(th), .y = @cos(th) }) catch {};
                },
                // A macro's centre and bind points.
                .polar_grid, .tessellation => {
                    var buf: [marks.most_points]skl.PointRef = undefined;
                    for (marks.pointsOf(sk, g, &buf, id, dvui.currentWindow().arena())) |r| if (sk.point(r) catch null) |q| Add.pt(&s, a, q, o, moving);
                },
            }
        }
        // Divided paths' marks: a grid along each path.
        for (sk.wires.items) |w| {
            if (w.removed) continue;
            for (skl.wires.marks(sk, a, w) catch continue) |mk| s.addPoint(a, .{ .x = mk.at.x + o.x, .y = mk.at.y + o.y }) catch {};
        }
        s.addCrossings(a) catch {};
    }
    sk_snap_cache = .{ .frame = now_frame, .s = s };
    return &sk_snap_cache.s;
}

/// What the step being placed measures from: the click before (or, for
/// an arc's end, its centre), and which typed values it has.
const SkStepBase = struct { base: ?geom.Point, from_prev: bool, arc_end: bool };

fn skStepBase() SkStepBase {
    const n = sketch_run.clicks().len;
    const arc_end = sketch_tools.sk_tool == .arc_centre and n == 2;
    const from_prev = skStepFromPrev();
    const base: ?geom.Point = if (arc_end) sketch_run.clicks()[0] else if (n > 0) sketch_run.clicks()[n - 1] else null;
    return .{ .base = base, .from_prev = from_prev, .arc_end = arc_end };
}

/// Point `p` as the values typed for the step being placed have it: a
/// typed length or angle (from the click before) wins over a typed x or
/// y; what is not typed follows `p`.
fn skTypedTarget(p: geom.Point) geom.Point {
    if (sk_step_of.tool != sketch_tools.sk_tool or sk_step_of.n != sketch_run.clicks().len) return p;
    const t = sk_step_typed;
    // A rectangle's width and height, on the pointer's side of its first
    // click.
    if (skStepBoxed() and (t[2] != null or t[3] != null)) {
        const b = sketch_run.clicks()[0];
        const k = skBoxedTimes();
        return .{
            .x = if (t[2]) |w| b.x + std.math.copysign(w / k, p.x - b.x) else t[0] orelse p.x,
            .y = if (t[3]) |h| b.y + std.math.copysign(h / k, p.y - b.y) else t[1] orelse p.y,
        };
    }
    const sb = skStepBase();
    if ((sb.from_prev or sb.arc_end) and (t[2] != null or t[3] != null)) if (sb.base) |b| {
        const r = if (sb.arc_end) sketch_pick.skDist(sketch_run.clicks()[0], sketch_run.clicks()[1]) else t[2] orelse sketch_pick.skDist(b, p);
        const a = if (t[3]) |deg| deg * std.math.pi / 180 else std.math.atan2(p.y - b.y, p.x - b.x);
        return .{ .x = b.x + r * @cos(a), .y = b.y + r * @sin(a) };
    };
    return .{ .x = t[0] orelse p.x, .y = t[1] orelse p.y };
}

// Drawing tools -----------------------------------------------------------------

/// Values typed for the step being placed: kept, not followed live, until
/// it is placed (or the tool changes).
pub var sk_step_typed = [4]?f64{ null, null, null, null };

pub var sk_step_of: struct { tool: sketch_tools.SkTool, n: usize } = .{ .tool = .none, .n = 0 };

/// What a click lands on, the way the line to it lies or nearly does, and
/// which of these are held without being accepted.
pub const SkLanding = struct { on: ?sketch_pick.SkPick = null, lie: ?tools.Lie = null, like: ?skl.GeomId = null, kept: tools.Kept = .{} };

/// What a click where `skClickPoint` last was lands on: what the pointer
/// is locked onto (locking it is asking for that), else what was found
/// there (`skAutoPoint`), held unasked only when set to be (`Offering`).
/// Values typed only place it: none constrains what is made (Mnemopyx
/// 2026-12-22: they set current values).
pub fn skLanding() SkLanding {
    if (doc.sk_lock) |l| return if (sketch_run.canHold(l.at, l.pick)) .{ .on = l.pick, .kept = .{ .on = true } } else .{};
    const how = if (sk_auto_on) |p| (if (p == .curve) sk_auto.on_curve else sk_auto.join) else .off;
    return .{ .on = sk_auto_on, .lie = sk_auto_lie, .like = sk_auto_like, .kept = .{
        .on = how == .apply,
        // Held on something, a line lies as that has it.
        .lie = sk_auto_kept.lie and sk_auto_on == null,
        .like = sk_auto_kept.like and sk_auto_on == null,
    } };
}

// The values box beside the pointer or the selection (Mnemopyx 2026-12-22) --

/// The values box: x, y, d (a length or radius) and a (an angle), beside
/// the pointer while drawing, beside a single selected element otherwise.
/// Tab chooses the box as a whole (its border shows it), so the sketch's
/// keys still act; Tab again types its first value, Tab moves on (Shift+Tab
/// back), Enter applies, Escape steps back out (typing, then the box).
/// Typed values only set where things are (Mnemopyx: entering values sets
/// current values); none becomes a constraint.
pub var sk_box_active = false;
pub var sk_typing: ?u2 = null;
pub var sk_typing_buf: [24]u8 = undefined;
pub var sk_typing_len: usize = 0;
/// Values typed for the selected element, applied on Enter or a press
/// elsewhere.
pub var sk_sel_typed: [4]?f64 = .{ null, null, null, null };
var sk_sel_of: ?sketch_pick.SkPick = null;

pub const SkBox = enum { none, drawing, selection };

/// What the values box is showing now.
pub fn skBox() SkBox {
    if (sketch_run.holding()) return .none;
    if (sketch_tools.sk_tool != .none) return .drawing;
    const it = sketch_session.skItem() orelse return .none;
    return if (skBoxPick(it.sketch) != null) .selection else .none;
}

/// The one element selected that the box shows: a point, a segment, a
/// circle or an arc.
pub fn skBoxPick(s: *const skl.Sketch) ?sketch_pick.SkPick {
    if (doc.sk_sel.items.len != 1) return null;
    const p = doc.sk_sel.items[0];
    switch (p) {
        .point => |r| {
            _ = s.point(r) catch return null;
            return p;
        },
        .curve => |g| {
            if (g >= s.geometry.items.len or s.geometry.items[g].removed) return null;
            return switch (s.geometry.items[g].kind) {
                .segment, .circle, .arc => p,
                else => null,
            };
        },
        else => return null,
    }
}

/// An element's values as the box shows them, in the space's units (a
/// point's x and y; a segment's start, length and angle; a circle's or an
/// arc's centre and radius), and its box in the sketch, mm.
pub fn skValuesOf(s: *const skl.Sketch, pick: sketch_pick.SkPick) ?struct { lo: geom.Point, hi: geom.Point, vals: [4]?f64, dname: []const u8 } {
    const k = app.lenPerMm();
    var lo: geom.Point = undefined;
    var hi: geom.Point = undefined;
    var vals: [4]?f64 = .{ null, null, null, null };
    var dname: []const u8 = "d";
    switch (pick) {
        .point => |r| {
            const p = s.point(r) catch return null;
            lo = p;
            hi = p;
            vals = .{ p.x * k, p.y * k, null, null };
        },
        .curve => |g| switch (s.geometry.items[g].kind) {
            .segment => |sg| {
                const a = sketch_pick.skVal(s, sg.a);
                const b = sketch_pick.skVal(s, sg.b);
                lo = .{ .x = @min(a.x, b.x), .y = @min(a.y, b.y) };
                hi = .{ .x = @max(a.x, b.x), .y = @max(a.y, b.y) };
                vals = .{ a.x * k, a.y * k, sketch_pick.skDist(a, b) * k, std.math.atan2(b.y - a.y, b.x - a.x) * 180 / std.math.pi * app.angPerDeg() };
            },
            .circle, .arc => {
                const o, const r = switch (s.geometry.items[g].kind) {
                    .circle => |c| .{ sketch_pick.skVal(s, c.c), s.vars.items[c.r] },
                    .arc => |c| .{ sketch_pick.skVal(s, c.c), sketch_pick.skDist(sketch_pick.skVal(s, c.c), sketch_pick.skVal(s, c.a)) },
                    else => unreachable,
                };
                lo = .{ .x = o.x - r, .y = o.y - r };
                hi = .{ .x = o.x + r, .y = o.y + r };
                vals = .{ o.x * k, o.y * k, r * k, null };
                dname = "r";
            },
            else => return null,
        },
        else => return null,
    }
    return .{ .lo = lo, .hi = hi, .vals = vals, .dname = dname };
}

/// Whether the step being placed measures from the click before (a length
/// and an angle).
pub fn skStepFromPrev() bool {
    return sketch_run.sized() == .last and sketch_run.clicks().len > 0;
}

/// The distance typed for the parallel being placed, mm.
pub fn skTypedDistance() ?f64 {
    return if (stepTyped()) |t| t[2] else null;
}

/// What is typed for the step being placed, if anything can be.
fn stepTyped() ?[4]?f64 {
    if (sk_step_of.tool != sketch_tools.sk_tool or sk_step_of.n != sketch_run.clicks().len) return null;
    return sk_step_typed;
}

/// Which way it lies, typed, degrees.
pub fn skTypedWay() ?f64 {
    return if (stepTyped()) |t| t[3] else null;
}

/// Whether the step being placed is a box's far corner: its values are the
/// width and height, not a length and angle.
pub fn skStepBoxed() bool {
    return sketch_run.sized() == .box;
}

/// What the keys for it change while drawing (Mnemopyx, 2026-12-29).
pub const Adjust = enum { size, turn };

/// + and - (`size`), < and > (`turn`): the step being placed made one step
/// larger or smaller, or turned: by a tenth of the grid's step at this
/// zoom (1 mm at full size) and by 15 degrees; `fine`, a tenth of that and 1 degree. It is then as if typed: the
/// pointer no longer says it. False: nothing is being drawn, and the key is
/// the view's.
pub fn skAdjust(what: Adjust, up: bool, fine: bool) bool {
    if (skBox() != .drawing or sketch_run.clicks().len == 0) return false;
    skTypingSync();
    const size = sketch_run.sized();
    const sb = skStepBase();
    const t = &sk_step_typed;
    const p = skClickPoint() orelse return true;
    switch (what) {
        .size => {
            // (An inch is halved, not cut in ten.)
            const part: f64 = if (canvas_events.gridScale() == .imperial) 8 else 10;
            const step = canvas_events.nudgeStep(false) / if (fine) part * part else part;
            const now: [2]?f64 = switch (size) {
                .none => return none("This step has no size to change. "),
                .last => .{ t[2] orelse sketch_pick.skDist(sb.base.?, p), null },
                .made => .{ t[2] orelse (sketch_run.shown() orelse return true).size orelse return true, null },
                .box => blk: {
                    const b = sketch_run.clicks()[0];
                    const k = skBoxedTimes();
                    const w = @abs(p.x - b.x) * k;
                    const h = @abs(p.y - b.y) * k;
                    // (Held square, it is as large as the longer.)
                    break :blk if (sketch_run.squared()) .{ @max(w, h), @max(w, h) } else .{ w, h };
                },
            };
            for (now, t[2..4]) |v, *x| if (v) |y| {
                const to = tools.stepped(y, step, up);
                x.* = if (to > step * 0.5) to else y;
            };
        },
        .turn => {
            const now = t[3] orelse if (sketch_run.turns())
                (sketch_run.shown() orelse return true).way orelse return true
            else if (size == .last or sb.arc_end)
                std.math.radiansToDegrees(tools.angle(if (sb.arc_end) sketch_run.clicks()[0] else sb.base.?, p))
            else
                return none("This step has no angle to turn. ");
            const to = tools.stepped(now, if (fine) 1 else 15, up);
            t[3] = to - 360 * @ceil((to - 180) / 360);
        },
    }
    redraw.ask();
    return true;
}

fn none(why: []const u8) bool {
    app.tell(why);
    return true;
}

/// A rectangle step's size over how far its corner is from the first
/// click: twice as much about its centre.
pub fn skBoxedTimes() f64 {
    return switch (sketch_tools.sk_tool) {
        .rect_centre, .round_rect_centre => 2,
        else => 1,
    };
}

/// The box's values that take typing, in Tab order.
pub fn skTypingOrder(buf: *[4]u2) []const u2 {
    switch (skBox()) {
        .drawing => {
            if (sketch_run.sized() == .made) {
                buf[0] = 2;
                buf[1] = 3;
                return buf[0..if (sketch_run.turns()) 2 else 1];
            }
            if (skStepFromPrev() or skStepBoxed()) {
                buf.* = .{ 2, 3, 0, 1 };
                return buf[0..4];
            }
        },
        .selection => {
            const it = sketch_session.skItem() orelse return buf[0..0];
            switch (skBoxPick(it.sketch).?) {
                .curve => |g| if (it.sketch.geometry.items[g].kind == .segment) {
                    buf.* = .{ 0, 1, 2, 3 };
                    return buf[0..4];
                },
                else => {},
            }
        },
        .none => return buf[0..0],
    }
    buf.* = .{ 0, 1, 0, 0 };
    return buf[0..2];
}

/// A new step, tool or selection forgets what was typed for the last.
pub fn skTypingSync() void {
    const box = skBox();
    if (box == .none) {
        sk_box_active = false;
        sk_typing = null;
        return;
    }
    if (sk_step_of.tool != sketch_tools.sk_tool or sk_step_of.n != sketch_run.clicks().len) {
        sk_step_typed = .{ null, null, null, null };
        sk_step_of = .{ .tool = sketch_tools.sk_tool, .n = sketch_run.clicks().len };
        if (box == .drawing) sk_typing = null;
    }
    const now: ?sketch_pick.SkPick = if (box == .selection) doc.sk_sel.items[0] else null;
    if (!std.meta.eql(now, sk_sel_of)) {
        sk_sel_typed = .{ null, null, null, null };
        sk_sel_of = now;
        sk_typing = null;
    }
}

/// The values typed for what the box shows.
pub fn skTyped() *[4]?f64 {
    return if (skBox() == .selection) &sk_sel_typed else &sk_step_typed;
}

/// Text typed into the value being typed: true when it took it. Read as
/// every field's text is (`units.read`): "1in", "+2" and "50%" of the
/// element's own value.
pub fn skTypingText(txt: []const u8) bool {
    skTypingSync();
    if (sk_typing == null or txt.len == 0 or txt[0] < ' ') return false;
    if (sk_typing_len + txt.len <= sk_typing_buf.len) {
        @memcpy(sk_typing_buf[sk_typing_len..][0..txt.len], txt);
        sk_typing_len += txt.len;
        skReadTyping();
    }
    return true;
}

/// What is typed holds as it is typed: read in the space's units, kept in
/// mm and degrees; while it does not read (emptied, a unit half typed) the
/// current value stands again.
fn skReadTyping() void {
    const f = sk_typing orelse return;
    const box = skBox();
    const angle = f == 3 and !(box == .drawing and skStepBoxed());
    const unit = if (angle) app.spaceAngle() else app.partLength();
    const now: ?f64 = if (box != .selection) null else blk: {
        const it = sketch_session.skItem() orelse break :blk null;
        const of = skValuesOf(it.sketch, skBoxPick(it.sketch) orelse break :blk null) orelse break :blk null;
        break :blk of.vals[f];
    };
    skTyped()[f] = if (layout.units.read(sk_typing_buf[0..sk_typing_len], now, unit, true)) |t| t.v * layout.units.base(t.unit.?) else null;
}

/// A key for the values box: true when it took it.
pub fn skTypingKey(k: dvui.Event.Key) bool {
    if (k.action == .up) return false;
    if (k.mod.control() or k.mod.alt() or k.mod.command()) return false;
    skTypingSync();
    const box = skBox();
    if (box == .none) return false;
    var ob: [4]u2 = undefined;
    const order = skTypingOrder(&ob);
    const f = sk_typing orelse {
        // The box chosen, not a value: only Tab, Enter and Escape are its;
        // every other key is the sketch's.
        switch (k.code) {
            .tab => {
                // (Where an area is taken, Tab steps through those there.)
                if (sketch_ink.skAreaTool()) return false;
                if (!sk_box_active) {
                    sk_box_active = true;
                } else if (order.len > 0) {
                    sk_typing = if (k.mod.shift()) order[order.len - 1] else order[0];
                    sk_typing_len = 0;
                }
                return true;
            },
            .escape => if (sk_box_active) {
                sk_box_active = false;
                return true;
            } else return false,
            .enter, .kp_enter => if (sk_box_active) {
                skBoxApply(box);
                return true;
            } else return false,
            else => return false,
        }
    };
    switch (k.code) {
        .backspace => {
            // A whole character.
            while (sk_typing_len > 0) {
                sk_typing_len -= 1;
                if (sk_typing_buf[sk_typing_len] & 0xc0 != 0x80) break;
            }
            skReadTyping();
        },
        .tab => {
            const at = std.mem.indexOfScalar(u2, order, f) orelse 0;
            const next = if (k.mod.shift()) (at + order.len - 1) % order.len else (at + 1) % order.len;
            sk_typing = order[next];
            sk_typing_len = 0;
            return true;
        },
        .enter, .kp_enter => {
            sk_typing = null;
            skBoxApply(box);
            return true;
        },
        .escape => {
            // (A step's value typed stays, to be placed with.)
            if (box == .selection) sk_sel_typed[f] = null;
            sk_typing = null;
            return true;
        },
        // While a value is being typed, keys are its: characters come as
        // text (`skTypingText`).
        else => {},
    }
    return true;
}

/// A press elsewhere: values typed for what is chosen are accepted, as any
/// field's are when it is left. Whether there were any.
pub fn skBoxLeave() bool {
    skTypingSync();
    if (skBox() != .selection) return false;
    for (sk_sel_typed) |v| if (v != null) {
        sk_typing = null;
        skBoxApply(.selection);
        return true;
    };
    return false;
}

/// Enter: the step placed where the values put it, or the selected
/// element moved to them (as a drag would move it: its constraints kept,
/// none added).
fn skBoxApply(box: SkBox) void {
    switch (box) {
        .drawing => {
            const p = skClickPoint() orelse return;
            sketch_run.click(p, .{});
        },
        .selection => {
            const it = sketch_session.skItem() orelse return;
            const s = it.sketch;
            const v = sk_sel_typed;
            switch (skBoxPick(s) orelse return) {
                .point => |r| {
                    const cur = s.point(r) catch return;
                    if (v[0] != null or v[1] != null)
                        _ = sketch_session.skEdit(.{ .drag = .{ .p = r, .to = .{ .x = v[0] orelse cur.x, .y = v[1] orelse cur.y } } });
                },
                .curve => |g| switch (s.geometry.items[g].kind) {
                    .segment => |sg| {
                        const a = sketch_pick.skVal(s, sg.a);
                        if (v[0] != null or v[1] != null)
                            _ = sketch_session.skEdit(.{ .drag_segment = .{ .g = g, .by = .{ .x = (v[0] orelse a.x) - a.x, .y = (v[1] orelse a.y) - a.y } } });
                        if (v[2] != null or v[3] != null) {
                            const s2 = (sketch_session.skItem() orelse return).sketch;
                            const sg2 = s2.geometry.items[g].kind.segment;
                            const a2 = sketch_pick.skVal(s2, sg2.a);
                            const b2 = sketch_pick.skVal(s2, sg2.b);
                            const len = v[2] orelse sketch_pick.skDist(a2, b2);
                            const ang = if (v[3]) |deg| deg * std.math.pi / 180 else std.math.atan2(b2.y - a2.y, b2.x - a2.x);
                            _ = sketch_session.skEdit(.{ .drag = .{ .p = .{ .geom = g, .role = .end }, .to = .{ .x = a2.x + len * @cos(ang), .y = a2.y + len * @sin(ang) } } });
                        }
                    },
                    .circle => |c| {
                        const cur = sketch_pick.skVal(s, c.c);
                        if (v[0] != null or v[1] != null)
                            _ = sketch_session.skEdit(.{ .drag = .{ .p = .{ .geom = g, .role = .centre }, .to = .{ .x = v[0] orelse cur.x, .y = v[1] orelse cur.y } } });
                    },
                    .arc => |c| {
                        const cur = sketch_pick.skVal(s, c.c);
                        if (v[0] != null or v[1] != null)
                            _ = sketch_session.skEdit(.{ .drag = .{ .p = .{ .geom = g, .role = .centre }, .to = .{ .x = v[0] orelse cur.x, .y = v[1] orelse cur.y } } });
                    },
                    else => {},
                },
                else => {},
            }
            sk_sel_typed = .{ null, null, null, null };
        },
        .none => {},
    }
}

/// H or V with one segment selected: its level constraint toggled (taken
/// off when it has one, else put on), the selection kept.
pub fn skToggleLevel(vertical: bool) bool {
    const it = sketch_session.skItem() orelse return false;
    const s = it.sketch;
    const g = switch (skBoxPick(s) orelse return false) {
        .curve => |g| g,
        else => return false,
    };
    if (s.geometry.items[g].kind != .segment) return false;
    if (skLevelOf(s, g, vertical)) |c| {
        _ = sketch_session.skEdit(.{ .unconstrain = c });
    } else {
        const lin: skl.Linear = .{ .geom = g };
        _ = sketch_session.skEdit(.{ .constrain = .{ .kind = if (vertical) .{ .vertical = lin } else .{ .horizontal = lin } } });
    }
    return true;
}

/// With one segment selected, whether it is held level (or upright);
/// null with anything else selected.
pub fn skLevelOn(vertical: bool) ?bool {
    const it = sketch_session.skItem() orelse return null;
    const s = it.sketch;
    const g = switch (skBoxPick(s) orelse return null) {
        .curve => |g| g,
        else => return null,
    };
    if (s.geometry.items[g].kind != .segment) return null;
    return skLevelOf(s, g, vertical) != null;
}

/// Segment `g`'s horizontal (or vertical) constraint, if it has one.
pub fn skLevelOf(s: *const skl.Sketch, g: skl.GeomId, vertical: bool) ?skl.ConstraintId {
    for (s.constraints.items, 0..) |c, i| {
        const lin = switch (c.kind) {
            .horizontal => |l| if (!vertical) l else continue,
            .vertical => |l| if (vertical) l else continue,
            else => continue,
        };
        const on = switch (lin) {
            .geom => |lg| lg == g,
            .points => |ps| ps[0].geom == g and ps[1].geom == g,
        };
        if (on) return @intCast(i);
    }
    return null;
}
