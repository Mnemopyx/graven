const std = @import("std");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const words = @import("words.zig");
const skl = layout.model.sketch_;
const icons = @import("icons.zig");
const canvas_theme = @import("canvas/theme.zig");
const keymap = @import("keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const accepted = @import("fields.zig");
const elements = @import("elements.zig");
const ui_labels = @import("labels.zig");
const i18n = @import("i18n.zig");
const mesh_jobs = @import("view3d/mesh_jobs.zig");
const ref_planes = @import("view3d/ref_planes.zig");
const ribbon_pane = @import("ribbon_pane.zig");
const title_bar = @import("title_bar.zig");
const doc = @import("doc.zig");
const geom = layout.geom;
const TileId = layout.TileId;
const occt3d = @import("graven_occt3d");
const SkTool = @import("sketch/tools.zig").SkTool;
const app = @import("main.zig");
const canvas_colours = @import("canvas/colours.zig");
const canvas_grids = @import("canvas/grids.zig");
const figure_tol = layout.model.figure_tolerance;

pub var proto_sk_choice: usize = 0;

/// Indices into the sketch's parameters after "none" (one size).
pub var proto_sk_w: usize = 1;

pub var proto_sk_h: usize = 2;

pub var proto_sk_off: [2]f64 = .{ 0, 0 };

pub var proto_sk_centred = false;

const placed_from_names = [_][]const u8{ "its corner", "its center" };

var proto_preview: [2]f64 = .{ 1, 1 };

pub fn prototypeSketch(id: layout.model.PrototypeId) void {
    const saved_group = app.pushGroup("prototype.sketch");
    defer app.popGroup(saved_group);
    const proto = doc.state.model.proto(id).*;
    app.heading("{s}", .{"Drawn from a sketch"}, 8400);
    if (proto.sketch) |ps| {
        // Its copy: where it came from, and how it sits on its tiles.
        const from_ref: ?usize = doc.state.model.sketchIndex(layout.model.refId(ps.from));
        const from_name: []const u8 = if (from_ref) |fi| doc.state.model.nameOf(doc.state.model.sketches.items[fi]) else "a sketch since removed";
        app.propText("Copy of", "{s}", .{from_name}, 8401);
        app.propText("Width from", "{s}", .{if (ps.width_param.len == 0) "none: one size" else ps.width_param}, 8402);
        app.propText("Height from", "{s}", .{if (ps.height_param.len == 0) "none: one size" else ps.height_param}, 8403);
        if (app.choiceRow("Placed from", &placed_from_names, @intFromBool(ps.centred), 8407)) |c| {
            app.actV(.setPrototypeSketchCentred, .{ id, c == 1 });
        }
        app.propText("Offset", "({d:.2}, {d:.2}) mm", .{ ps.offset.x, ps.offset.y }, 8404);
        // The size preview: solved at another size, the tiles untouched.
        for ([_][]const u8{ "Preview width, u", "Preview height, u" }, 0..) |label, k| {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8405 + k * 10 });
            defer row.deinit();
            app.prop_plain = true;
            app.propName(label);
            if (accepted.numberField(@src(), f64, proto_preview[k], 0.25, 20, .{ .expand = .horizontal })) |v| proto_preview[k] = v;
        }
        sketchPreview(id, ps);
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8406 });
            defer row.deinit();
            if (from_ref != null) app.keyButton(@src(), "apply-again", 0, .{});
            app.keyButton(@src(), "remove", 0, .{});
        }
    }
    // Apply a sketch: which one, its size parameters, the offset.
    const nsk = doc.state.model.sketches.items.len;
    if (nsk == 0) {
        app.propText("Sketches", "{s}", .{"none in the document yet"}, 8410);
        return;
    }
    const arena = dvui.currentWindow().arena();
    const names = arena.alloc([]const u8, nsk) catch return;
    for (doc.state.model.sketches.items, names) |sk_, *n| n.* = doc.state.model.nameOf(sk_);
    if (proto_sk_choice >= nsk) proto_sk_choice = 0;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8411 });
        defer row.deinit();
        app.propName("Sketch");
        _ = app.tdropdown(@src(), names, .{ .choice = &proto_sk_choice }, .{}, .{ .expand = .horizontal });
    }
    const chosen = proto_sk_choice;
    const sk = &doc.state.model.sketches.items[chosen].sketch;
    // "none" first: a sketch of one size (external geometry, say) takes no
    // size parameters.
    const pnames = arena.alloc([]const u8, sk.params.items.len + 1) catch return;
    pnames[0] = "none: one size";
    for (sk.params.items, pnames[1..]) |pp, *n| n.* = pp.name;
    if (proto_sk_w >= pnames.len) proto_sk_w = @min(1, pnames.len - 1);
    if (proto_sk_h >= pnames.len) proto_sk_h = @min(2, pnames.len - 1);
    inline for (.{ .{ "Width from", &proto_sk_w, 8413 }, .{ "Height from", &proto_sk_h, 8414 } }) |row_def| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = row_def[2] });
        defer row.deinit();
        app.propName(row_def[0]);
        _ = app.tdropdown(@src(), pnames, .{ .choice = row_def[1] }, .{}, .{ .expand = .horizontal });
    }
    if (app.choiceRow("Placed from", &placed_from_names, @intFromBool(proto_sk_centred), 8416)) |c| proto_sk_centred = c == 1;
    for ([_][]const u8{ "Offset across, mm", "Offset up, mm" }, 0..) |label, k| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8415 + k * 10 });
        defer row.deinit();
        app.propName(label);
        if (accepted.unitNumberField(@src(), proto_sk_off[k], -1000, 1000, layout.units.mm, .{ .expand = .horizontal })) |v| proto_sk_off[k] = v;
    }
    app.keyButton(@src(), "apply-sketch-to-this-prototype", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
}

pub fn applyError(err: anyerror) []const u8 {
    return switch (err) {
        error.NotFullyConstrained => "Only a fully constrained sketch can be applied: finish constraining it first. ",
        error.NoSuchParameter => "The sketch has no parameter of that name. ",
        else => "The sketch could not be applied. ",
    };
}

/// The prototype's sketch solved at the preview size, drawn to fit a box.
fn sketchPreview(id: layout.model.PrototypeId, ps: layout.model.PrototypeSketch) void {
    const proto = doc.state.model.proto(id).*;
    const unit = proto.unit orelse 19.05;
    const w = proto_preview[0] * unit;
    const h = proto_preview[1] * unit;
    var box = dvui.box(@src(), .{}, .{ .expand = .horizontal, .min_size_content = .{ .h = 140 }, .background = true, .color_fill = .{ .color = canvas_colours.now.page }, .border = .all(1), .id_extra = 8420 });
    defer box.deinit();
    const r = box.data().contentRectScale().r;
    if (doc.state.labels == null) return;
    const labels = &doc.state.labels.?;
    const pitch: geom.Box = .{ .x0 = 0, .y0 = 0, .x1 = w, .y1 = h };
    const shapes = (labels.sketchShapes(dvui.currentWindow().arena(), ps, &.{}, pitch, &.{}) catch null) orelse {
        words.text(@src(), "It does not solve at this size.", .{}, .{ .gravity_x = 0.5, .gravity_y = 0.5, .color_text = .{ .color = canvas_colours.now.problem } });
        return;
    };
    // Fit the pitch box, with a margin.
    const m = 8 * dvui.windowNaturalScale();
    const k = @min((r.w - 2 * m) / @as(f32, @floatCast(w)), (r.h - 2 * m) / @as(f32, @floatCast(h)));
    const ox = r.x + (r.w - k * @as(f32, @floatCast(w))) / 2;
    const oy = r.y + (r.h + k * @as(f32, @floatCast(h))) / 2;
    const toPx = struct {
        fn f(p: geom.Point, kk: f32, x0: f32, y0: f32) dvui.Point.Physical {
            return .{ .x = x0 + kk * @as(f32, @floatCast(p.x)), .y = y0 - kk * @as(f32, @floatCast(p.y)) };
        }
    }.f;
    const px = dvui.windowNaturalScale();
    // The pitch box, faint.
    const corners = [_]geom.Point{ .{ .x = 0, .y = 0 }, .{ .x = w, .y = 0 }, .{ .x = w, .y = h }, .{ .x = 0, .y = h } };
    var cp: [4]dvui.Point.Physical = undefined;
    for (corners, &cp) |c, *o| o.* = toPx(c, k, ox, oy);
    dvui.Path.stroke(.{ .points = &cp }, .{ .thickness = px, .color = .{ .color = canvas_colours.now.name.opacity(0.5) }, .closed = true });
    const a = dvui.currentWindow().arena();
    for (shapes) |sh| for (sh.outline.wires) |c| {
        var pts: std.ArrayList(geom.Point) = .empty;
        if (c.segments.len == 0) continue;
        pts.append(a, c.segments[0].start()) catch return;
        for (c.segments) |seg| app.flatten(a, &pts, seg, 0.5 / @as(f64, k)) catch return;
        // Closed: the last point is the first again.
        if (pts.items.len > 1) _ = pts.pop();
        const phys = a.alloc(dvui.Point.Physical, pts.items.len) catch return;
        for (pts.items, phys) |p, *o| o.* = toPx(p, k, ox, oy);
        dvui.Path.stroke(.{ .points = phys }, .{ .thickness = 1.5 * px, .color = .{ .color = canvas_colours.now.ink }, .closed = true });
    };
}

/// A tile's switches: each parameter its prototype's sketch uses to switch
/// construction geometry on.
pub fn tileSketchParams(id: TileId) void {
    const saved_group = app.pushGroup("tile.sketch");
    defer app.popGroup(saved_group);
    const t = doc.state.model.tileConst(id);
    const ps = doc.state.model.proto(t.protoId()).sketch orelse return;
    var seen: [16][]const u8 = undefined;
    var n: usize = 0;
    for (ps.sketch.geometry.items) |g| {
        if (g.removed or g.physical_when.len == 0) continue;
        const dup = for (seen[0..n]) |x| {
            if (std.mem.eql(u8, x, g.physical_when)) break true;
        } else false;
        if (dup or n >= seen.len) continue;
        seen[n] = g.physical_when;
        n += 1;
    }
    if (n == 0) return;
    app.heading("{s}", .{"Sketch switches"}, 8500);
    for (seen[0..n], 0..) |name, i| {
        var on = for (t.params.items) |p| {
            if (std.mem.eql(u8, p.name, name)) break p.value != 0;
        } else ((ps.sketch.paramValue(name) catch 0) != 0);
        if (app.tcheckbox(@src(), &on, name, .{ .id_extra = i })) {
            app.actV(.setTileParam, .{ id, name, @as(?f64, if (on) 1 else 0) });
        }
    }
}

// Use cases ------------------------------------------------------------------
//
// The start screen's middle (the owner, 2026-12-05): "What would you like
// to make?", a card for each use case (use_cases.zig: a picture of the
// thing, a line on it, what makes it). Choosing one opens its starter and
// shows its next steps in a card over the view (`useCaseGuide`), ticked
// off by hand, closed with its ×. Back at the start screen the guide is
// gone.
