//! Guides for symmetric drawing in the editor (`skl.guide`; Mnemopyx,
//! 2026-12-29): how one is drawn, what is faded while a tool is part way
//! through, and Properties. What is drawn in one is the tool kit's
//! (`lib/tools/guides.zig`); its line is picked and dragged as any line is.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const app = @import("../main.zig");
const doc = @import("../doc.zig");
const elements = @import("../elements.zig");
const colours = @import("colours.zig");
const construction_style = @import("../canvas/construction.zig");
const canvas_grids = @import("../canvas/grids.zig");
const sketch_session = @import("session.zig");
const sketch_pick = @import("pick.zig");
const sketch_run = @import("run.zig");
const geom = layout.geom;
const skl = layout.model.sketch_;
const Frame = skl.guide.Frame;

/// How strong what is out of the pointer's section is, a tool part way
/// through.
pub const fade = 0.3;

/// The guides whose line is geometry `from` or after: the edge, the lines
/// between sections, and the mirror line, stronger.
pub fn draw(area: dvui.Rect.Physical, it: sketch_session.SkPlace, from: usize, px: f32) void {
    for (it.sketch.symmetries.items) |*y| {
        if (y.removed or (y.guide orelse continue) < from) continue;
        const f = skl.guide.frame(it.sketch, y) orelse continue;
        const c = colours.now.construction.opacity(if (f.on) 0.75 else 0.3);
        const n = f.turns();
        if (f.round()) {
            var pts: [97]dvui.Point.Physical = undefined;
            for (&pts, 0..) |*p, i| p.* = sketch_session.skPx(area, it, f.at(f.r, @as(f64, @floatFromInt(i)) * 2 * std.math.pi / 96));
            construction_style.line(&pts, c, px);
        } else for (0..n) |i| construction_style.line(&.{ sketch_session.skPx(area, it, f.corner(i)), sketch_session.skPx(area, it, f.corner(i + 1)) }, c, px);
        if (n > 1) for (0..n) |i| construction_style.line(&.{ sketch_session.skPx(area, it, f.c), sketch_session.skPx(area, it, f.corner(i)) }, c.opacity(0.6), px);
        if (f.mirrored) {
            const t = f.dir + f.angle;
            const back = t + std.math.pi;
            construction_style.line(&.{ sketch_session.skPx(area, it, f.at(f.reach(back), back)), sketch_session.skPx(area, it, f.at(f.reach(t), t)) }, c, 2 * px);
        }
    }
}

/// While a tool is part way through: which of what is drawn in guides is
/// out of the pointer's section, and every copy of what is being drawn
/// (from geometry `n0` on). Nothing otherwise.
pub fn faded(s: *const skl.Sketch, n0: usize) []const bool {
    if (sketch_run.clicks().len == 0) return &.{};
    const at = sketch_pick.sk_pointer orelse return &.{};
    const a = dvui.currentWindow().arena();
    var out: []bool = &.{};
    for (s.symmetries.items) |*y| {
        if (y.removed or y.guide == null) continue;
        const f = skl.guide.frame(s, y) orelse continue;
        if (!f.on) continue;
        if (out.len == 0) {
            out = a.alloc(bool, s.geometry.items.len) catch return &.{};
            @memset(out, false);
        }
        const here = f.part(at);
        for (y.members.items) |g| if (g < n0) {
            out[g] = f.part(middle(s, a, g) orelse continue) != here;
        };
        for (y.images.items) |im| out[im.g] = im.g >= n0 or f.part(middle(s, a, im.g) orelse continue) != here;
    }
    return out;
}

/// A place on `g`, for which section it is in: a circle's centre, a
/// curve's middle.
fn middle(s: *const skl.Sketch, a: std.mem.Allocator, g: skl.GeomId) ?geom.Point {
    switch (s.geometry.items[g].kind) {
        .point => return s.point(.{ .geom = g, .role = .point }) catch null,
        .circle, .ellipse => return s.point(.{ .geom = g, .role = .centre }) catch null,
        else => {},
    }
    var segs: std.ArrayList(geom.Segment) = .empty;
    s.appendSegments(a, s.geometry.items[g], &segs) catch return null;
    if (segs.items.len == 0) return null;
    const p = segs.items[0].start();
    const q = segs.items[segs.items.len - 1].end();
    return .{ .x = (p.x + q.x) / 2, .y = (p.y + q.y) / 2 };
}

/// The shapes about a guide's centre that no longer fit it.
pub fn misfits(s: *const skl.Sketch) []const bool {
    var out: []bool = &.{};
    for (s.symmetries.items) |*y| {
        if (y.removed or y.guide == null or y.whole.items.len == 0) continue;
        if (out.len == 0) {
            out = dvui.currentWindow().arena().alloc(bool, s.geometry.items.len) catch return &.{};
            @memset(out, false);
        }
        for (y.whole.items) |g| out[g] = skl.guide.misfit(s, y, g);
    }
    return out;
}

/// The one curve or point chosen of a guide, or drawn in one.
pub fn selected(s: *const skl.Sketch) ?skl.GeomId {
    for (doc.sk_sel.items) |p| {
        const g: skl.GeomId = switch (p) {
            .curve => |c| c,
            .point => |r| r.geom,
            .piece => |f| f.geom,
            .constraint, .crossing, .wire => continue,
        };
        if (g >= s.geometry.items.len or s.geometry.items[g].removed) continue;
        if (skl.guide.ofLine(s, g) != null or skl.guide.ofDrawing(s, g) != null) return g;
    }
    return null;
}

pub fn choose(line: skl.GeomId) void {
    doc.sk_sel.clearRetainingCapacity();
    doc.sk_sel.append(doc.state.gpa, .{ .curve = line }) catch {};
}

fn set(id: skl.GroupId, name: []const u8, value: f64) void {
    if (sketch_session.skEdit(.{ .object_prop = .{ .object = id, .name = name, .value = value } }) == null)
        return sketch_session.tellKept("A constraint holds the guide otherwise. ");
    app.refreshProblems();
}

/// How many shapes were drawn in guide `y`, an object one; or, `bad`, how
/// many of them no longer fit.
fn shapes(s: *const skl.Sketch, y: *const skl.symmetry.Symmetry, bad: bool) usize {
    var objects: std.ArrayList(skl.GroupId) = .empty;
    var n: usize = 0;
    for ([_][]const skl.GeomId{ y.members.items, y.whole.items, y.single.items }) |list| for (list) |g| {
        if (bad and !skl.guide.misfit(s, y, g)) continue;
        if (skl.composite.objectOf(s, g)) |o| {
            if (std.mem.indexOfScalar(skl.GroupId, objects.items, o) != null) continue;
            objects.append(dvui.currentWindow().arena(), o) catch return n;
        }
        n += 1;
    };
    return n;
}

/// A chosen guide's properties; or, for something drawn in one, what it is
/// there.
pub fn properties(it: sketch_session.SkPlace) void {
    const s = it.sketch;
    const g = selected(s) orelse return;
    const saved_group = app.pushGroup("guide");
    defer app.popGroup(saved_group);
    const y = skl.guide.ofLine(s, g) orelse {
        const y = skl.guide.ofDrawing(s, g).?;
        app.heading("{s}", .{"Symmetry guide"}, 8350);
        const copy = for (y.images.items) |im| {
            if (im.g == g) break true;
        } else false;
        const what = if (copy) "a linked copy" else if (std.mem.indexOfScalar(skl.GeomId, y.whole.items, g) != null) (if (skl.guide.misfit(s, y, g)) "no longer fits the guide" else "held to the symmetry") else if (std.mem.indexOfScalar(skl.GeomId, y.members.items, g) != null) "repeated in each section" else "an unlinked copy";
        app.propText("Selected", "{s}", .{what}, 8351);
        if (copy) app.keyButton(@src(), "unlink", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
        app.keyButton(@src(), "choose", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
        return;
    };
    const f = skl.guide.frame(s, y) orelse return;
    const id = y.group;
    const deg = std.math.pi / 180.0;
    app.heading("{s}", .{"Symmetry guide"}, 8350);
    var on = f.on;
    var rotary = f.rotary;
    var mirrored = f.mirrored;
    app.next_element = "guide.on";
    if (app.tcheckbox(@src(), &on, comptime elements.get("guide.on").label, .{ .id_extra = 8352 })) return set(id, "on", if (on) 1 else 0);
    app.next_element = "guide.rotary";
    if (app.tcheckbox(@src(), &rotary, comptime elements.get("guide.rotary").label, .{ .id_extra = 8353 })) return set(id, "rotary", if (rotary) 1 else 0);
    if (rotary) {
        app.next_element = "guide.sections";
        if (canvas_grids.numberProp(comptime elements.get("guide.sections").label, @floatFromInt(f.sections), 1, skl.guide.max_sections, 8354)) |v| {
            if (@round(v) != @as(f64, @floatFromInt(f.sections))) return set(id, "copies", @round(v));
        }
    }
    app.next_element = "guide.mirror";
    if (app.tcheckbox(@src(), &mirrored, comptime elements.get("guide.mirror").label, .{ .id_extra = 8355 })) return set(id, "mirrored", if (mirrored) 1 else 0);
    if (mirrored) {
        app.next_element = "guide.mirror-angle";
        if (canvas_grids.numberProp(comptime elements.get("guide.mirror-angle").label, f.angle / deg, -360, 360, 8356)) |v| {
            if (@abs(v * deg - f.angle) > 1e-12) return set(id, "angle", v * deg);
        }
    }
    app.next_element = "guide.radius";
    if (canvas_grids.numberProp(comptime elements.get("guide.radius").label, f.r, 0.001, 1e6, 8357)) |v| {
        if (@abs(v - f.r) > 1e-12) return set(id, "radius", v);
    }
    app.next_element = "guide.direction";
    if (canvas_grids.numberProp(comptime elements.get("guide.direction").label, f.dir / deg, -360, 360, 8358)) |v| {
        if (@abs(v * deg - f.dir) > 1e-12) return set(id, "direction", v * deg);
    }
    app.propText("Drawn in it", "{d}", .{shapes(s, y, false)}, 8359);
    const bad = shapes(s, y, true);
    if (bad > 0) app.propText("No longer fit", "{d}", .{bad}, 8360);
}
