//! A plan's operations as a sequence (Mnemopyx, 2026-12-28: "step through
//! them, with cut pieces coming away"): each view of a plan shows it as it is
//! after one of them, from the stock to the finished parts. A cutter's sheet
//! lies on its bed until its parts are cut; then they come up out of it.
//! Which step a view is at is the view's, as its camera is: nothing of it is
//! saved.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const platform = @import("graven_platform");
const app = @import("main.zig");
const beds = @import("beds.zig");
const doc = @import("doc.zig");
const camera3d = @import("view3d/camera3d.zig");
const docviews = @import("graven_ui").views;
const i18n = @import("i18n.zig");
const mesh_jobs = @import("view3d/mesh_jobs.zig");
const redraw = @import("redraw.zig");
const ribbon_tiles = @import("ribbon_tiles.zig");
const title_bar = @import("title_bar.zig");
const ui = @import("graven_ui");
const words = @import("words.zig");
const geom = layout.geom;
const manufacture = layout.model.manufacture;
const ObjectId = layout.model.ObjectId;
const refId = layout.model.refId;
const sheet_cut = layout.sheet_cut;

const At = struct {
    plan: ObjectId = .none,
    /// How many operations are done; null: all, and the parts taken away.
    done: ?usize = null,
    /// When its parts began to come away; 0: not yet built.
    since: i128 = 0,
    /// What was shown last, until what is wanted is built.
    last: ?mesh_jobs.MeshSource = null,
};
var ats: [docviews.max_views]At = @splat(.{});

fn of(v: u8, plan: manufacture.Plan) *At {
    const at = &ats[v];
    if (at.plan != plan.id) at.* = .{ .plan = plan.id };
    if (at.done) |d| if (d > plan.operations.len) {
        at.done = null;
    };
    return at;
}

/// How many of `plan`'s operations are done where view `v` is (null: all).
pub fn done(v: u8, plan: manufacture.Plan) ?usize {
    return of(v, plan).done;
}

/// The same of the plan view `v` shows.
pub fn doneIn(v: u8) ?usize {
    return done(v, planOf(v) orelse return null);
}

/// Whether view `v` shows what operation `k` does.
pub fn shows(v: u8, plan: manufacture.Plan, k: usize) bool {
    return app.opShown(plan.id, k) and k < (done(v, plan) orelse plan.operations.len);
}

/// Whether `plan` has steps worth going through: more than one operation,
/// or one that cuts.
pub fn has(plan: manufacture.Plan) bool {
    if (plan.operations.len > 1) return true;
    for (0..plan.operations.len) |k| if (cutsOut(&doc.state.model, plan, k)) return true;
    return false;
}

// Sheets ------------------------------------------------------------------------

/// A sheet parts are cut from: by which operation, what of it is shown, and
/// the parts, by their panels.
pub const Sheet = struct { op: usize, box: geom.Box, parts: []const ObjectId };

/// How much of a sheet is shown round what is cut from it, mm, where the
/// plan does not say how large it is.
const round = 10;

/// Whether operation `k` cuts parts out: a cutter that makes an outline.
fn cutsOut(m: *const layout.model.Model, plan: manufacture.Plan, k: usize) bool {
    for (plan.parts) |pt| if (sheet_cut.cutBy(m, plan, refId(pt.panel))) |c| if (c.op == k) return true;
    return false;
}

/// Plan `plan`'s sheets as its parts stand on their beds, one for each bed
/// of an operation (those of a cutter with none on one).
pub fn sheets(a: std.mem.Allocator, plan: manufacture.Plan) ![]const Sheet {
    const m = &doc.state.model;
    const on = beds.of(plan);
    var out: std.ArrayList(Sheet) = .empty;
    for (0..plan.operations.len) |k| {
        var groups: std.ArrayList(struct { bed: ?geom.Box, box: geom.Box, parts: std.ArrayList(ObjectId) }) = .empty;
        for (plan.parts) |pt| {
            const id = refId(pt.panel);
            const cut = sheet_cut.cutBy(m, plan, id) orelse continue;
            if (cut.op != k) continue;
            const bed: ?geom.Box = if (on.holding(id)) |b| b.box else null;
            var box = beds.boxOf(on, m.panelIndex(id) orelse continue);
            // (A part that is the sheet itself goes no further than it.)
            if (!cut.frees) box = .{ .x0 = box.x0 - round, .y0 = box.y0 - round, .x1 = box.x1 + round, .y1 = box.y1 + round };
            // Not past its bed, where the part is not.
            if (bed) |bd| {
                const own = beds.boxOf(on, m.panelIndex(id).?);
                box = .{ .x0 = @min(own.x0, @max(box.x0, bd.x0)), .y0 = @min(own.y0, @max(box.y0, bd.y0)), .x1 = @max(own.x1, @min(box.x1, bd.x1)), .y1 = @max(own.y1, @min(box.y1, bd.y1)) };
            }
            for (groups.items) |*g| {
                if (!std.meta.eql(g.bed, bed)) continue;
                g.box = g.box.join(box);
                try g.parts.append(a, id);
                break;
            } else {
                try groups.append(a, .{ .bed = bed, .box = box, .parts = .empty });
                try groups.items[groups.items.len - 1].parts.append(a, id);
            }
        }
        for (groups.items) |g| {
            const said: ?geom.Box = if (on.holding(g.parts.items[0])) |b| b.sheet else null;
            try out.append(a, .{ .op = k, .box = said orelse g.box, .parts = g.parts.items });
        }
    }
    return out.items;
}

/// The sheet part `panel` is still in, or is just cut from, in view `v` from
/// above: each with whether it is cut.
pub fn sheetsShown(v: u8, plan: manufacture.Plan) []const struct { Sheet, bool } {
    const ar = dvui.currentWindow().arena();
    const d = done(v, plan) orelse return &.{};
    var out: std.ArrayList(struct { Sheet, bool }) = .empty;
    for (sheets(ar, plan) catch return &.{}) |s| if (d <= s.op + 1) out.append(ar, .{ s, d == s.op + 1 }) catch break;
    return @ptrCast(out.items);
}

// In 3D ---------------------------------------------------------------------------

/// The mesh view `v` shows `plan` by: as it is after the step it is at. What
/// it showed before stays until that is built.
pub fn mesh(v: u8, plan: manufacture.Plan) @TypeOf(mesh_jobs.sourceMesh(undefined, 0, null)) {
    const at = of(v, plan);
    const ppm: ?f64 = if (camera3d.cams[v].set) camera3d.cams[v].ppm else null;
    const want: mesh_jobs.MeshSource = if (at.done) |d| .{ .stage = .{ .plan = plan.id, .done = @intCast(d) } } else .{ .plan = plan.id };
    if (mesh_jobs.sourceMesh(want, plan.tolerance, ppm)) |sl| {
        if (at.since == 0) at.since = platform.monotonicNs();
        at.last = want;
        return sl;
    }
    return mesh_jobs.sourceMesh(at.last orelse return null, plan.tolerance, ppm);
}

/// How long parts take to come away, ns.
const away_ns = 700 * std.time.ns_per_ms;

/// How high the parts just cut are over their sheet in view `v`, mm (0: none
/// are, `lifted`); asks for the next frame while they are on their way.
pub fn lift(v: u8, plan: manufacture.Plan, lifted: []const [2]usize) f64 {
    if (lifted.len == 0) return 0;
    const t = @as(f64, @floatFromInt(platform.monotonicNs() - ats[v].since)) / away_ns;
    if (t < 1) redraw.ask();
    const x = std.math.clamp(t, 0, 1);
    return x * x * (3 - 2 * x) * (reach(plan) orelse return 0)[1][2];
}

/// What `plan`'s sheets take up with their parts come away, mm; null: it has
/// none.
pub fn reach(plan: manufacture.Plan) ?[2][3]f64 {
    var b = geom.Box.empty;
    for (sheets(dvui.currentWindow().arena(), plan) catch return null) |s| b = b.join(s.box);
    if (b.isEmpty()) return null;
    return .{ .{ b.x0, b.y0, 0 }, .{ b.x1, b.y1, std.math.clamp(0.2 * @max(b.width(), b.height()), 8, 80) } };
}

// Its steps on the view -----------------------------------------------------------

pub const strip_height: f32 = 44;
/// The view a step was just chosen in.
var chosen: ?u8 = null;
var covered: [docviews.max_views]dvui.Rect.Physical = @splat(.{});

pub fn covers(v: u8, p: dvui.Point.Physical) bool {
    return covered[v].contains(p);
}

/// The steps of `plan` at the foot of `area` in view `v`: the stock, after
/// each operation, and finished, the one shown marked.
pub fn strip(v: u8, plan: manufacture.Plan, area: dvui.Rect.Physical, full: dvui.Rect.Physical, view: dvui.Id) void {
    covered[v] = .{};
    if (!has(plan)) return;
    // A step chosen by the pointer leaves the keyboard with the view.
    if (chosen == v) {
        chosen = null;
        dvui.focusWidget(view, null, null);
    }
    const ns = dvui.windowNaturalScale();
    const now = done(v, plan);
    const saved_group = app.pushGroup("plan.step");
    defer app.popGroup(saved_group);
    const at: dvui.Rect = .{ .x = (area.x - full.x) / ns + 8, .y = (area.y + area.h - full.y) / ns + 2, .w = area.w / ns - 16, .h = strip_height - 4 };
    var scroll = dvui.scrollArea(@src(), .{ .horizontal = .auto, .vertical = .none, .horizontal_bar = .hide }, .{ .rect = at, .background = false, .id_extra = title_bar.nameId("plan.step", v) });
    defer scroll.deinit();
    var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 0.5, .background = true, .color_fill = .{ .color = app.colors.desk.opacity(0.9) }, .corners = .all(4) });
    defer bar.deinit();
    covered[v] = bar.data().borderRectScale().r;
    for (0..plan.operations.len + 2) |k| {
        const its: ?usize = if (k > plan.operations.len) null else k;
        const on = std.meta.eql(now, its);
        if (k > 0) dvui.labelNoFmt(@src(), "›", .{}, .{ .gravity_y = 0.5, .padding = .all(0), .margin = .{ .x = 2, .w = 2 }, .id_extra = k });
        const text = if (k == 0) i18n.text("Stock") else if (its == null) i18n.text("Finished") else words.fmt("{d}. {s}", .{ k, short(plan.operations[k - 1].name) });
        app.listItem("plan.step", if (k == 0) "stock" else if (its == null) "finished" else words.fmt("after {d}", .{k}));
        app.keyButtonText(@src(), text, @intCast(@as(usize, v) * 1000 + k), .{
            .gravity_y = 0.5,
            .margin = .all(2),
            .padding = .{ .x = 8, .y = 4, .w = 8, .h = 4 },
            .color_fill = if (on) .{ .color = app.colors.accent.opacity(0.35) } else null,
            .id_extra = title_bar.nameId("plan.step", @intCast(k)),
        });
    }
}

/// An operation's name without what is in brackets after it (its machine).
fn short(name: []const u8) []const u8 {
    const at = std.mem.indexOf(u8, name, " (") orelse return name;
    return if (at > 0) name[0..at] else name;
}

fn go(v: u8, to: ?usize) void {
    ats[v].done = to;
    ats[v].since = 0;
    redraw.ask();
}

/// The plan of view `v`, when it shows one.
fn planOf(v: u8) ?manufacture.Plan {
    if (v >= docviews.max_views or app.vl.views[v].kind != .manufacture) return null;
    const m = &doc.state.model;
    return m.plans.items[m.planIndex(@fromBackingInt(@intCast(app.vl.views[v].target))) orelse return null].*;
}

fn stepBy(by: i32) void {
    const v = app.vl.active;
    const plan = planOf(v) orelse return;
    if (!has(plan)) return app.tell("This plan has one step. ");
    const n: i32 = @intCast(plan.operations.len + 1);
    const now: i32 = if (done(v, plan)) |d| @intCast(d) else n;
    const to = std.math.clamp(now + by, 0, n);
    if (to != now) go(v, if (to == n) null else @intCast(to));
}

/// The ribbon's step keys: shown for a plan that has steps.
pub const states = std.StaticStringMap(ribbon_tiles.StateFn).initComptime(.{
    .{ "plan.step-back", state },
    .{ "plan.step-on", state },
});

fn state(_: *const ui.Tile) ribbon_tiles.State {
    const plan = planOf(app.vl.active) orelse return .{ .shown = false };
    return .{ .shown = has(plan) };
}

pub const handlers = [_]app.ButtonHandler{
    app.handler("plan.step.*", struct {
        fn f(arg: i32) void {
            const v: u8 = @intCast(@divFloor(arg, 1000));
            const plan = planOf(v) orelse return;
            const k: usize = @intCast(@mod(arg, 1000));
            _ = of(v, plan);
            go(v, if (k > plan.operations.len) null else k);
            chosen = v;
        }
    }.f),
    app.handler("plan.step-back", struct {
        fn f(_: i32) void {
            stepBy(-1);
        }
    }.f),
    app.handler("plan.step-on", struct {
        fn f(_: i32) void {
            stepBy(1);
        }
    }.f),
};
