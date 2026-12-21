const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const icons = @import("../icons.zig");
const accepted = @import("../fields.zig");
const ui_labels = @import("../labels.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const Parent = layout.model.Parent;
const constrain = layout.constrain;
const ConstraintEnd = layout.model.ConstraintEnd;
const strokefont = geom.strokefont;
const canvas_pointer = @import("pointer.zig");
const canvas_select = @import("select.zig");
const app = @import("../main.zig");
const canvas_tracks = @import("tracks.zig");
const flow_view = @import("../flow/root.zig");
const sketch_annotate = @import("../sketch/annotate.zig");
const sketch_properties = @import("../sketch/properties.zig");
const cdim = @import("graven_layout").model.sketch_.constraint.dimension;

// Stroke text ----------------------------------------------------------------
//
// Dimension values and constraint marks are drawn in the stroke font
// (geom.strokefont): polylines, turned to any angle, drawn each frame.

/// The cap height of dimension text, logical pixels.
pub const dim_cap: f32 = 9;

const StrokeInk = struct {
    colour: dvui.Color,
    thick: f32,

    fn emit(k: StrokeInk, pts: []const geom.Point) void {
        var buf: [strokefont.max_points]dvui.Point.Physical = undefined;
        for (pts, 0..) |q, i| buf[i] = .{ .x = @floatCast(q.x), .y = @floatCast(q.y) };
        // Strip joins: a translucent stroke (a reference value) composites
        // once per pixel, no darker spots where its pieces meet.
        dvui.Path.stroke(.{ .points = buf[0..pts.len] }, .{ .thickness = k.thick, .color = .{ .color = k.colour }, .join = .strip });
    }
};

/// Draws `text` as placed by `p` (device pixels, y down).
pub fn strokeText(text: []const u8, p: strokefont.Place, colour: dvui.Color) void {
    // A little over a pixel: a 1 px core with its fade read faint at 100 %.
    strokefont.strokes(text, p, StrokeInk{ .colour = colour, .thick = 1.35 * dvui.windowNaturalScale() }, StrokeInk.emit);
}

/// Text along the screen line from `a` to `b`, upright (it never reads
/// upside down), its middle at `t` of the way, standing clear of the line.
pub fn alongPlace(a: dvui.Point.Physical, b: dvui.Point.Physical, t: f32) strokefont.Place {
    var angle = std.math.atan2(b.y - a.y, b.x - a.x);
    // Upright: turned no more than a quarter either way (a vertical line
    // reads upward, as drawings do).
    if (@cos(angle) < -1e-3 or (@abs(@cos(angle)) <= 1e-3 and @sin(angle) > 0)) angle += std.math.pi;
    return .{
        .at = .{ .x = a.x + (b.x - a.x) * t, .y = a.y + (b.y - a.y) * t },
        .size = dim_cap * dvui.windowNaturalScale(),
        .angle = angle,
        .y_down = true,
        .align_x = 0.5,
        .align_y = -0.45,
    };
}

// Constraints -------------------------------------------------------------------
//
// The Constrain tool picks a feature (an edge, centre line or origin line)
// of an object, then a second on the same axis: of the same object, a peer
// in the same parent, or the parent itself. A prompt then asks for the
// relation and its value, offering the current measurement; applying it
// moves the first object into place. Constraints show as dimension glyphs
// in the annotation hue (flagged ones in the warning hue), and an object's
// properties list its constraints, with their values to edit, and its
// object origin to choose.

// Constraint dimensions ------------------------------------------------------
//
// An offset constraint is drawn as a dimension: a line from the
// reference's feature to the constrained one, its ends ticked, its value
// beside it. Where it is drawn is the constraint's own (`place`, in the
// model, so it is kept, undone and saved): the line `across` mm from the
// middle of the constrained object, the value `along` of its way. Both
// can be dragged (the line sideways; the value along the line and, with
// it, the line); a click selects the constraint, Delete removes it.

/// A layout dimension as drawn: what it measures and its drafting
/// geometry (workspace mm, `zparades_constraint.dimension`), and whether its
/// features coincide on screen (an alignment, drawn as a double bar).
pub const DimGeom = struct { ms: cdim.Measure, d: cdim.Drawn, aligned: bool };

pub fn dimGeom(c: layout.model.Constraint) ?DimGeom {
    const m = &doc.state.model;
    const parent = constrain.parentOf(m, c.a.object) orelse return null;
    if (constrain.spaceOf(m, parent) != doc.shown_space) return null;
    const ms = constrain.dimensionOf(m, c) orelse return null;
    var tb: [32]u8 = undefined;
    const px = dvui.windowNaturalScale();
    const w = strokefont.width(dimText(&tb, c)) * dim_cap * px;
    const d = cdim.linear(ms, c.place, cdim.Style.screen(doc.state.view.ppm / px, w / px));
    const span = @abs((ms.p1.x - ms.p0.x) * ms.dir.x + (ms.p1.y - ms.p0.y) * ms.dir.y);
    return .{ .ms = ms, .d = d, .aligned = span * doc.state.view.ppm < 2 };
}

/// A dimension's value as drawn, in the document's units.
/// A reference dimension's in parentheses: what the geometry measures.
pub fn dimText(buf: []u8, c: layout.model.Constraint) []const u8 {
    const v = @round(constrain.shownValue(&doc.state.model, c) * app.docUnits().perMm() * 100) / 100;
    return (if (c.driving) std.fmt.bufPrint(buf, "{d}", .{v}) else std.fmt.bufPrint(buf, "({d})", .{v})) catch "";
}

/// Where a dimension's value is drawn: on its line, upright (device
/// pixels).
pub fn dimTextPlace(area: dvui.Rect.Physical, g: DimGeom) strokefont.Place {
    const d = g.d;
    const q0 = doc.state.view.toPx(area, d.text_at);
    const q1 = doc.state.view.toPx(area, .{ .x = d.text_at.x + d.text_dir.x, .y = d.text_at.y + d.text_dir.y });
    var p = alongPlace(q0, q1, 0);
    p.at = .{ .x = q0.x, .y = q0.y };
    return p;
}

pub fn constraintById(id: layout.model.ObjectId) ?layout.model.Constraint {
    for (doc.state.model.constraints.items) |c| if (c.id == id) return c.*;
    return null;
}

/// Distance from `q` to segment `a`–`b`, device pixels.
pub fn segDistPx(q: dvui.Point.Physical, a: dvui.Point.Physical, b: dvui.Point.Physical) f32 {
    const vx = b.x - a.x;
    const vy = b.y - a.y;
    const len2 = vx * vx + vy * vy;
    const t = if (len2 > 0) std.math.clamp(((q.x - a.x) * vx + (q.y - a.y) * vy) / len2, 0, 1) else 0;
    const dx = a.x + t * vx - q.x;
    const dy = a.y + t * vy - q.y;
    return @sqrt(dx * dx + dy * dy);
}

/// Starts a drag of dimension hit `h`.
pub fn dimPress(h: canvas_select.EngageHit, at: geom.Point) void {
    const c = constraintById(h.id) orelse return;
    const g = dimGeom(c) orelse return;
    canvas_select.drag_count += 1;
    doc.dim_drag = .{ .id = h.id, .kind = h.kind, .place = c.place, .pointer0 = at, .g = g, .key = app.mergeKey(.{ "dim", canvas_select.drag_count }) };
}

/// The dimension follows the pointer: the line sideways; the value along
/// the line, and the line with it.
pub fn dimMotion(at: geom.Point) void {
    const d = &(doc.dim_drag orelse return);
    const dx = at.x - d.pointer0.x;
    const dy = at.y - d.pointer0.y;
    if (!d.moved and @sqrt(dx * dx + dy * dy) * doc.state.view.ppm < 3) return;
    d.moved = true;
    // The line through the pointer; the value, taken, at it along the line.
    const place = cdim.withinReach(d.g.ms, if (d.kind == .dim_value) cdim.textAt(d.g.ms, d.place, at) else cdim.offsetThrough(d.g.ms, d.place, at), dimReach());
    _ = app.actM(d.key, .setConstraintPlace, .{ d.id, place }) catch {};
}

/// How far a dimension may be dragged from what it measures, mm: 12 mm,
/// or 90 points on screen when zoomed far out.
pub fn dimReach() f64 {
    return @max(12.0, 90.0 * @as(f64, dvui.windowNaturalScale()) / @as(f64, doc.state.view.ppm));
}

/// The drag ends; one that did not move picks the constraint. Whether
/// there was one.
pub fn dimRelease() bool {
    const d = doc.dim_drag orelse return false;
    doc.dim_drag = null;
    if (!d.moved) {
        doc.picked_constraint = d.id;
        doc.selection.clearRetainingCapacity();
        doc.track_cursor = null;
        app.tell("Constraint picked: drag its line or value to place it; Delete removes it. ");
    }
    return true;
}

/// The picked constraint, in the properties: what it holds, its value,
/// its place reset, its removal.
pub fn pickedConstraintProperties() bool {
    const saved_group = app.pushGroup("constraint");
    defer app.popGroup(saved_group);
    const id = doc.picked_constraint orelse return false;
    const c = constraintById(id) orelse {
        doc.picked_constraint = null;
        return false;
    };
    app.heading("Constraint", .{}, 9580);
    var b1: [120]u8 = undefined;
    var b2: [120]u8 = undefined;
    var b3: [260]u8 = undefined;
    const what = if (c.isSet())
        setText(&b3, c)
    else if (c.kind == .equal_size)
        std.fmt.bufPrint(&b3, "{s} size − {s}", .{ canvas_pointer.endText(&b1, c.a, null), canvas_pointer.endText(&b2, c.b, c.a.object) }) catch ""
    else
        std.fmt.bufPrint(&b3, "{s} from {s}", .{ canvas_pointer.endText(&b1, c.a, null), canvas_pointer.endText(&b2, c.b, c.a.object) }) catch "";
    dvui.labelNoFmt(@src(), what, .{}, .{ .expand = .horizontal, .font = dvui.Font.theme(.body).larger(-1), .id_extra = 9581 });
    const k = app.docUnits().perMm();
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
        defer row.deinit();
        app.propName("Value");
        if (c.isSet()) {
            dvui.labelNoFmt(@src(), "Equal: whichever member changes, the others follow", .{}, .{ .gravity_y = 0.5, .id_extra = 9585 });
        } else if (c.driving) {
            const v0 = @round(c.value * k * 1000) / 1000;
            accepted.label_unit = if (k == 1) layout.units.mm else layout.units.inch;
            if (accepted.numberField(@src(), f64, v0, -100000, 100000, .{ .min_size_content = .{ .w = 60 }, .max_size_content = .{ .w = 70, .h = 100 }, .gravity_y = 0.5, .id_extra = 9582 })) |v| setConstraintValue(c.id, v / k);
        } else {
            var vb: [32]u8 = undefined;
            dvui.labelNoFmt(@src(), dimText(&vb, c), .{}, .{ .gravity_y = 0.5, .id_extra = 9583 });
        }
    }
    app.propText("Kind", "{s}", .{if (c.driving) "Driving: it sets where things are" else "Reference: it reports, and moves nothing"}, 9584);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
        defer row.deinit();
        app.keyButton(@src(), "driving-or-reference", 0, .{});
        app.keyButton(@src(), "place-it-as-at-first", 0, .{});
        app.keyButton(@src(), "remove", 0, .{});
    }
    return true;
}

/// "Column1's left edge from construction line 1, 20", a constraint in a
/// line; "Abandoned: …" when an object it names is gone.
pub fn constraintText(buf: []u8, c: layout.model.Constraint) []const u8 {
    var b1: [120]u8 = undefined;
    var b2: [120]u8 = undefined;
    var vb: [32]u8 = undefined;
    const gone = constrain.abandoned(&doc.state.model, c);
    if (c.isSet()) {
        var sb: [260]u8 = undefined;
        return std.fmt.bufPrint(buf, "{s}{s}", .{ if (gone) "Abandoned: " else "", setText(&sb, c) }) catch "";
    }
    const rel = if (c.kind == .equal_size) "size equal to" else "from";
    const what = if (c.kind == .equal_size) std.fmt.bufPrint(&b2, "{s}'s", .{canvas_pointer.objectName(c.b.object)}) catch "" else canvas_pointer.endText(&b2, c.b, c.a.object);
    return std.fmt.bufPrint(buf, "{s}{s} {s} {s}{s}{s}", .{
        if (gone) "Abandoned: " else "",
        if (c.kind == .equal_size) canvas_pointer.objectName(c.a.object) else canvas_pointer.endText(&b1, c.a, null),
        rel,
        what,
        if (c.kind == .equal_size) "" else ", ",
        if (c.kind == .equal_size or gone) "" else dimText(&vb, c),
    }) catch "";
}

/// "Equal widths: Column1, Column2, Column3", a set of peers (its members
/// still there).
fn setText(buf: []u8, c: layout.model.Constraint) []const u8 {
    var w: std.Io.Writer = .fixed(buf);
    w.writeAll(if (c.a.feature.vertical()) "Equal heights: " else "Equal widths: ") catch return buf[0..0];
    var n: usize = 0;
    for (c.peers.items) |id| {
        if (constrain.parentOf(&doc.state.model, id) == null) continue;
        if (n > 0) w.writeAll(", ") catch break;
        w.writeAll(canvas_pointer.objectName(id)) catch break;
        n += 1;
    }
    return w.buffered();
}

/// The document's constraints: how many, the abandoned ones (an object
/// they name was removed) removed together, each listed to choose.
pub fn constraintsProperties() void {
    const saved_group = app.pushGroup("constraints-list");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    var gone: usize = 0;
    for (m.constraints.items) |c| if (constrain.abandoned(m, c.*)) {
        gone += 1;
    };
    app.propText("Constraints", "{d}", .{m.constraints.items.len}, 9650);
    app.propText("Abandoned", "{d}", .{gone}, 9651);
    if (gone > 0) app.keyButton(@src(), "remove-abandoned", 0, .{});
    for (m.constraints.items, 0..) |c, ci| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = ci, .margin = .{ .y = 2 } });
        defer row.deinit();
        if (icons.button(@src(), .trash, ui_labels.get("constraints.remove-constraint"), .{ .id_extra = ci, .size = 14, .opts = .{ .gravity_y = 0.5 } })) {
            app.act(.removeConstraint, .{c.id}) catch {};
            return;
        }
        var b: [300]u8 = undefined;
        const flagged = constrain.abandoned(m, c.*) or canvas_select.constraintIssue(c.id) != null;
        if (dvui.labelClick(@src(), "{s}", .{constraintText(&b, c.*)}, .{}, .{ .expand = .horizontal, .gravity_y = 0.5, .font = dvui.Font.theme(.body).larger(-2), .color_text = if (flagged) .{ .color = app.colors.overflow } else null, .id_extra = ci })) {
            doc.state.context = .{ .constraint = c.id };
            doc.picked_constraint = c.id;
        }
    }
}

/// Every abandoned constraint removed: one step.
pub fn removeAbandoned() void {
    const m = &doc.state.model;
    var ids: std.ArrayList(layout.model.ObjectId) = .empty;
    defer ids.deinit(doc.state.gpa);
    for (m.constraints.items) |c| if (constrain.abandoned(m, c.*)) ids.append(doc.state.gpa, c.id) catch return;
    doc.hist.beginStep();
    for (ids.items) |id| _ = doc.hist.join(m, .removeConstraint, .{id}) catch {};
    if (doc.picked_constraint) |p| if (constraintById(p) == null) {
        doc.picked_constraint = null;
    };
    app.tell("Abandoned constraints removed. ");
}

/// Constraint `id` made a reference, or driving at what it measures now
/// (so nothing moves).
pub fn toggleDriving(id: layout.model.ObjectId) void {
    const c = constraintById(id) orelse return;
    if (c.driving) {
        _ = app.act(.setConstraintDriving, .{ id, false, 0.0, 1.0 }) catch {};
        app.tell("A reference dimension now: it follows what it measures. ");
        return;
    }
    const measured = constrain.measure(&doc.state.model, c) orelse return;
    _ = app.act(.setConstraintDriving, .{ id, true, @abs(measured), @as(f64, if (measured < 0) -1 else 1) }) catch {};
    app.tell("Driving now: it holds what it measured. ");
}

/// A constraint's value as typed: never negative (its side stays as it
/// was made).
fn setConstraintValue(id: layout.model.ObjectId, mm: f64) void {
    if (mm < 0) {
        app.tell("A distance is never negative: the side is kept as drawn. ");
        return;
    }
    _ = app.act(.setConstraintValue, .{ id, mm }) catch {};
}

/// The Constraints layer: space `space`'s constraints, as dimensions and
/// equal marks.
pub fn drawConstraintsLayer(area: dvui.Rect.Physical, space: usize) void {
    const m = &doc.state.model;
    const px = dvui.windowNaturalScale();
    for (m.constraints.items) |c| {
        const parent = constrain.constraintParent(m, c.*) orelse continue;
        if (constrain.spaceOf(m, parent) != space) continue;
        const off = constrain.frameOffset(m, parent);
        const hot = (doc.picked_constraint != null and doc.picked_constraint.? == c.id) or (if (canvas_select.engageTarget()) |h| canvas_select.isDimKind(h.kind) and h.id == c.id else false) or (doc.dim_drag != null and doc.dim_drag.?.id == c.id);
        const lit = if (canvas_select.constraintIssue(c.id) != null) app.colors.overflow else if (hot) app.colors.select else app.colors.guide;
        // A reference dimension: quieter, it only reports.
        const colour = if (c.driving or hot) lit else lit.opacity(0.6);
        const ink: dvui.ColorOrGradient = .{ .color = colour };
        const v = c.a.feature.vertical();
        _ = off;
        switch (c.kind) {
            .offset => {
                const g = dimGeom(c.*) orelse continue;
                if (g.aligned) {
                    // Aligned: a small double bar across the shared line.
                    const q0 = doc.state.view.toPx(area, g.d.ends[0]);
                    const t: f32 = 4 * px;
                    for ([_]f32{ -2, 2 }) |d| {
                        const pts: [2]dvui.Point.Physical = if (v) .{ .{ .x = q0.x + d * px, .y = q0.y - t }, .{ .x = q0.x + d * px, .y = q0.y + t } } else .{ .{ .x = q0.x - t, .y = q0.y + d * px }, .{ .x = q0.x + t, .y = q0.y + d * px } };
                        dvui.Path.stroke(.{ .points = &pts }, .{ .thickness = px, .color = ink });
                    }
                    continue;
                }
                var buf: [32]u8 = undefined;
                sketch_annotate.drawDimension(area, .{ .x = 0, .y = 0 }, g.ms, c.place, dimText(&buf, c.*), colour, hot);
            },
            .equal_size => {
                // "=" on each object's extent (each member's, of a set).
                var ob: [2]layout.model.ObjectId = undefined;
                for (c.objects(&ob)) |id| {
                    const ep = constrain.parentOf(m, id) orelse continue;
                    const b = canvas_select.offsetBox(constrain.boxOf(m, id) orelse continue, constrain.frameOffset(m, ep));
                    const at: geom.Point = if (v) .{ .x = b.x1, .y = (b.y0 + b.y1) / 2 } else .{ .x = (b.x0 + b.x1) / 2, .y = b.y1 };
                    const q = doc.state.view.toPx(area, at);
                    strokeText("=", .{ .at = .{ .x = q.x + 3 * px, .y = q.y + 2 * px }, .size = dim_cap * px, .y_down = true, .align_y = 1 }, colour);
                }
            },
        }
    }
}

/// The constraint marks of the view being worked in: the context object's
/// origin and, while constraining, the picks.
pub fn drawConstraintMarks(area: dvui.Rect.Physical) void {
    const m = &doc.state.model;
    const px = dvui.windowNaturalScale();
    // The context object's origin: a ring with a cross (not while text is
    // typed: `quietText`).
    if (!canvas_tracks.quietText()) if (canvas_select.contextObject()) |id| if (constrain.parentOf(m, id)) |parent| if (constrain.originOf(m, id)) |o| {
        const off = constrain.frameOffset(m, parent);
        const q = doc.state.view.toPx(area, .{ .x = o.x + off.x, .y = o.y + off.y });
        const r: f32 = 5 * px;
        var ring: [17]dvui.Point.Physical = undefined;
        for (&ring, 0..) |*p, k| {
            const t = @as(f32, @floatFromInt(k)) / 16.0 * 2 * std.math.pi;
            p.* = .{ .x = q.x + r * @cos(t), .y = q.y + r * @sin(t) };
        }
        const ink: dvui.ColorOrGradient = .{ .color = app.colors.guide };
        dvui.Path.stroke(.{ .points = &ring }, .{ .thickness = 1.5 * px, .color = ink });
        dvui.Path.stroke(.{ .points = &.{ .{ .x = q.x - 2 * r, .y = q.y }, .{ .x = q.x + 2 * r, .y = q.y } } }, .{ .thickness = px, .color = ink });
        dvui.Path.stroke(.{ .points = &.{ .{ .x = q.x, .y = q.y - 2 * r }, .{ .x = q.x, .y = q.y + 2 * r } } }, .{ .thickness = px, .color = ink });
    };
    drawLayFlash(area);
    // While constraining: the first pick, and what is under the pointer.
    if (doc.state.tool == .constrain) {
        if (doc.constrain_first) |f| strokeFeature(area, f, app.colors.guide, 3);
        if (doc.constrain_hover) |h| strokeFeature(area, h, app.colors.select, 2.5);
    }
}

fn strokeFeature(area: dvui.Rect.Physical, h: canvas_select.FeatureHit, colour: dvui.Color, width: f32) void {
    const px = dvui.windowNaturalScale();
    dvui.Path.stroke(.{ .points = &.{ doc.state.view.toPx(area, h.p0), doc.state.view.toPx(area, h.p1) } }, .{ .thickness = width * px, .color = .{ .color = colour } });
}

fn layConstraintIcon(c: layout.model.Constraint) icons.GIcon {
    if (c.kind == .equal_size) return .con_equal;
    if (c.driving and c.value == 0) return .con_coincident;
    return if (c.a.feature.vertical()) .con_distance_y else .con_distance_x;
}

/// Showing (or no longer showing) one end of a container's constraint.
pub fn layFlashEnd(arg: i32) void {
    const id = canvas_select.contextObject() orelse return;
    const ci: usize = @intCast(@divTrunc(arg, 256));
    const e: usize = @intCast(@mod(arg, 256));
    if (ci >= doc.state.model.constraints.items.len) return;
    const cid = doc.state.model.constraints.items[ci].id;
    if (doc.lay_flash) |f| if (f.c == cid and f.end == e) {
        doc.lay_flash = null;
        return;
    };
    doc.lay_flash = .{ .context = id, .c = cid, .end = e };
}

/// The picked constraint end, drawn: a feature's line across its object
/// (or its parent), or for a size the object's box.
fn drawLayFlash(area: dvui.Rect.Physical) void {
    const f = doc.lay_flash orelse return;
    const m = &doc.state.model;
    const c = for (m.constraints.items) |x| {
        if (x.id == f.c) break x;
    } else return;
    // A set's member: its box.
    const end: ConstraintEnd = if (c.isSet())
        .{ .object = if (f.end < c.peers.items.len) c.peers.items[f.end] else return, .feature = c.a.feature }
    else if (f.end == 0) c.a else c.b;
    const other = if (c.isSet()) end else if (f.end == 0) c.b else c.a;
    const parent = constrain.parentOf(m, if (end.object != .none) end.object else other.object) orelse return;
    const off = constrain.frameOffset(m, parent);
    const far = 1e5;
    const box: geom.Box = if (end.object != .none)
        canvas_select.offsetBox(constrain.boxOf(m, end.object) orelse return, off)
    else if (parent == .panel) canvas_select.offsetBox(m.panels.items[parent.panel].box(doc.state.model.posOf(m.panels.items[parent.panel])), off) else .{ .x0 = -far, .x1 = far, .y0 = -far, .y1 = far };
    const px = dvui.windowNaturalScale();
    if (c.kind == .equal_size) {
        const pts = [_]geom.Point{ .{ .x = box.x0, .y = box.y0 }, .{ .x = box.x1, .y = box.y0 }, .{ .x = box.x1, .y = box.y1 }, .{ .x = box.x0, .y = box.y1 }, .{ .x = box.x0, .y = box.y0 } };
        var q: [5]dvui.Point.Physical = undefined;
        for (pts, &q) |p, *o| o.* = doc.state.view.toPx(area, p);
        dvui.Path.stroke(.{ .points = &q }, .{ .thickness = 8 * px, .color = .{ .color = sketch_properties.flash_colour.opacity(0.35) } });
        dvui.Path.stroke(.{ .points = &q }, .{ .thickness = 2.5 * px, .color = .{ .color = sketch_properties.flash_colour } });
        return;
    }
    const pos = (constrain.featureAt(m, parent, end) orelse return) + if (end.feature.vertical()) off.y else off.x;
    const line = canvas_select.featureLine(end.feature, pos, box);
    const h: canvas_select.FeatureHit = .{ .end = end, .parent = parent, .p0 = line[0], .p1 = line[1] };
    strokeFeature(area, h, sketch_properties.flash_colour.opacity(0.35), 9);
    strokeFeature(area, h, sketch_properties.flash_colour, 3);
}

/// The context object's origin and constraints, below its properties.
pub fn constraintProperties() void {
    const saved_group = app.pushGroup("constraints");
    defer app.popGroup(saved_group);
    // A flow's galley is placed by its workspace, never constrained.
    if (doc.state.context == .region and doc.state.model.isReading(doc.state.context.region.parent, doc.state.context.region.region)) return;
    const id = canvas_select.contextObject() orelse return;
    const m = &doc.state.model;
    app.heading("Constraints", .{}, 9600);
    originPicker(id);
    var any = false;
    const k = app.docUnits().perMm();
    if (doc.lay_flash) |f| if (f.context != id) {
        doc.lay_flash = null;
    };
    for (m.constraints.items, 0..) |c, ci| {
        if (!c.names(id)) continue;
        any = true;
        const flagged = canvas_select.constraintIssue(c.id);
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{
            .expand = .horizontal,
            .id_extra = ci,
            .margin = .{ .y = 1 },
            .background = flagged != null,
            .color_fill = if (flagged != null) .{ .color = app.colors.overflow.opacity(0.18) } else null,
            .corners = .all(4),
        });
        defer row.deinit();
        var b1: [120]u8 = undefined;
        var b2: [120]u8 = undefined;
        var b3: [260]u8 = undefined;
        const what = if (c.isSet())
            setText(&b3, c.*)
        else if (c.kind == .equal_size)
            std.fmt.bufPrint(&b3, "Equal size: {s} − {s}", .{ canvas_pointer.endText(&b1, c.a, id), canvas_pointer.endText(&b2, c.b, c.a.object) }) catch ""
        else
            std.fmt.bufPrint(&b3, "{s} from {s}", .{ canvas_pointer.endText(&b1, c.a, id), canvas_pointer.endText(&b2, c.b, c.a.object) }) catch "";
        const pad: dvui.Rect = .all(2);
        app.keyIcon(@src(), "constraint", icons.gravenAny(layConstraintIcon(c.*)) orelse dvui.entypo.link, @intCast(ci), .{ .id_extra = 0, .gravity_y = 0.5, .padding = pad, .min_size_content = .{ .w = 22, .h = 22 }, .label = .{ .text = what } });
        // A set: each member; else the two ends.
        const eb: [2]ConstraintEnd = .{ c.a, c.b };
        const n_ends = if (c.isSet()) @min(c.peers.items.len, 255) else 2;
        for (0..n_ends) |ei| {
            if (c.isSet() and constrain.parentOf(m, c.peers.items[ei]) == null) continue;
            const e: ConstraintEnd = if (c.isSet()) .{ .object = c.peers.items[ei], .feature = c.a.feature } else eb[ei];
            const on = if (doc.lay_flash) |f| f.c == c.id and f.end == ei else false;
            var nb: [120]u8 = undefined;
            const tip = if (c.kind == .equal_size) (std.fmt.bufPrint(&nb, "{s} size", .{if (e.object == .none) "The parent's" else canvas_pointer.objectName(e.object)}) catch "") else canvas_pointer.endText(&nb, e, null);
            app.keyIcon(@src(), "constraint-object", icons.gravenAny(if (c.kind == .equal_size) .geo_edge else .geo_segment) orelse dvui.entypo.dot_single, @intCast(ci * 256 + ei), .{
                .id_extra = 1 + ei,
                .gravity_y = 0.5,
                .padding = pad,
                .min_size_content = .{ .w = 22, .h = 22 },
                .label = .{ .text = tip },
                .background = true,
                .color_fill = if (on) .{ .color = sketch_properties.flash_colour.opacity(0.45) } else null,
                .border = if (on) .all(1) else null,
                .color_border = if (on) .{ .color = sketch_properties.flash_colour } else null,
            });
        }
        _ = dvui.spacer(@src(), .{ .expand = .horizontal });
        if (c.isSet()) {
            // Taking this object out: the rest stay equal.
            if (icons.button(@src(), .trash, ui_labels.get("constraints.take-out-of-set"), .{ .id_extra = ci, .size = 14, .opts = .{ .gravity_y = 0.5 } })) {
                app.act(.removeConstraintMember, .{ c.id, id }) catch {};
                return;
            }
            continue;
        }
        if (!c.driving) {
            var vb: [32]u8 = undefined;
            dvui.labelNoFmt(@src(), dimText(&vb, c.*), .{}, .{ .gravity_y = 0.5, .id_extra = ci });
        } else {
            const v0 = @round(c.value * k * 1000) / 1000;
            accepted.label_unit = if (k == 1) layout.units.mm else layout.units.inch;
            if (accepted.numberField(@src(), f64, v0, -100000, 100000, .{ .min_size_content = .{ .w = 60 }, .max_size_content = .{ .w = 70, .h = 100 }, .gravity_y = 0.5, .id_extra = ci })) |v| setConstraintValue(c.id, v / k);
        }
        if (icons.button(@src(), .trash, ui_labels.get("constraints.remove-constraint"), .{ .id_extra = ci, .size = 14, .opts = .{ .gravity_y = 0.5 } })) {
            app.act(.removeConstraint, .{c.id}) catch {};
            return;
        }
    }
    if (!any) dvui.labelNoFmt(@src(), "None. Constrain (in the tools) picks a feature, then another.", .{}, .{ .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = dvui.themeGet().color(.control, .text).opacity(0.65) } });
    for (canvas_select.constraintIssues()) |i| {
        for (m.constraints.items) |c| if (c.id == i.constraint and c.names(id)) {
            app.propText("Issue", "{s}", .{switch (i.kind) {
                .missing_object => "a constraint names something removed",
                .cross_parent => "a constraint crosses workspaces",
                .no_parent_edge => "the parent has no edges to keep to",
                .mixed_axes => "a constraint mixes axes",
                .conflict => "a constraint contradicts others: left out",
                .inverted => "constraints turn it inside out",
                .no_feature => "a constraint names a feature it lacks",
            }}, 9700);
            break;
        };
    }
}

/// Nine buttons, the object's box's corners, edge midpoints and centre:
/// the one lit is its object origin. Choosing moves nothing.
fn originPicker(id: layout.model.ObjectId) void {
    const m = &doc.state.model;
    const holds: layout.model.OriginPoint = blk: {
        for (m.panels.items) |p| {
            if (p.id == id) break :blk p.holds;
            for (p.regions.items) |r| if (r.id == id) break :blk r.holds;
            for (p.art.items) |x| if (x.id == id) break :blk x.holds;
        }
        for (m.spaces.items) |s| for (s.regions.items) |r| if (r.id == id) break :blk r.holds;
        for (m.spaces.items) |s| for (s.images.items) |im| if (im.id == id) break :blk im.holds;
        return;
    };
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
    defer row.deinit();
    app.propName("Origin");
    var grid = dvui.box(@src(), .{ .dir = .vertical }, .{});
    defer grid.deinit();
    const ys = [_]layout.model.Third{ .high, .mid, .low };
    const xs = [_]layout.model.Third{ .low, .mid, .high };
    for (ys, 0..) |y, yi| {
        var line = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = yi });
        defer line.deinit();
        for (xs, 0..) |x, xi| {
            const on = holds.x == x and holds.y == y;
            var nb: [16]u8 = undefined;
            app.keyButtonText(@src(), "", @intCast(yi * 3 + xi), .{
                // Which point of it is its origin: constraints.origin-at.high-low …
                .tag = app.listTag("constraints.origin-at", std.fmt.bufPrint(&nb, "{s} {s}", .{ @tagName(y), @tagName(x) }) catch "x"),
                .id_extra = yi * 3 + xi,
                .min_size_content = .{ .w = 10, .h = 10 },
                .margin = .all(1),
                .padding = .all(3),
                .color_fill = if (on) .{ .color = app.colors.guide } else null,
            });
        }
    }
}

// Track paths -------------------------------------------------------------------
//
// While a track (or one of its rows) is the context, its path shows through
// its rows' starts with its control points. Dragging a point moves it;
// dragging anywhere else on the path makes a point there and moves it; a
// click on the path adds a point, and a click on a point selects it, for
// Delete. Rows keep their pitch: the path only sets where each starts.

/// The track whose path is shown: the context's, or its row's.
pub fn pathRegion() ?struct { parent: Parent, region: usize } {
    return switch (doc.state.context) {
        .region => |r| .{ .parent = r.parent, .region = r.region },
        // The track the row lies in (in a thread, not always the flow's).
        .row => |r| if (flow_view.placedTrack(r.parent, r.region, r.row)) |pt| .{ .parent = pt.parent, .region = pt.member } else .{ .parent = r.parent, .region = r.region },
        else => null,
    };
}

/// A path point (u from the region's origin) on the canvas, mm: at the
/// start of a row, half a row in (the middle of its thickness).
pub fn pathToMm(pi: Parent, ri: usize, along: f64, across: f64) geom.Point {
    const o = app.parentOrigin(pi);
    const r = doc.state.model.regionsIn(pi)[ri];
    var q: geom.Point = if (r.major() == .row)
        .{ .x = doc.state.model.posOf(r).x + along * r.pitchMm(), .y = doc.state.model.posOf(r).y - (across + 0.5) * r.pitchMm() }
    else
        .{ .x = doc.state.model.posOf(r).x + (across + 0.5) * r.pitchMm(), .y = doc.state.model.posOf(r).y - along * r.pitchMm() };
    // A turned track's: mapped as its content is.
    if (r.matrix(doc.state.model.posOf(r))) |mx| q = mx.apply(q);
    return .{ .x = o.x + q.x, .y = o.y + q.y };
}

fn pathFromMm(pi: Parent, ri: usize, p: geom.Point) struct { along: f64, across: f64 } {
    const o = app.parentOrigin(pi);
    const r = doc.state.model.regionsIn(pi)[ri];
    var q: geom.Point = .{ .x = p.x - o.x, .y = p.y - o.y };
    if (r.matrix(doc.state.model.posOf(r))) |mx| if (mx.inverse()) |inv| {
        q = inv.apply(q);
    };
    return if (r.major() == .row)
        .{ .along = (q.x - doc.state.model.posOf(r).x) / r.pitchMm(), .across = (doc.state.model.posOf(r).y - q.y) / r.pitchMm() - 0.5 }
    else
        .{ .along = (doc.state.model.posOf(r).y - q.y) / r.pitchMm(), .across = (q.x - doc.state.model.posOf(r).x) / r.pitchMm() - 0.5 };
}

/// How far across the path is drawn: its soft area, its last point, or
/// its last row, whichever is furthest.
fn pathReach(pi: Parent, ri: usize) f64 {
    const r = doc.state.model.regionsIn(pi)[ri];
    var reach = r.hU();
    if (r.major() == .column) reach = r.wU();
    for (r.path.items) |cp| reach = @max(reach, cp.across + 1);
    if (flow_view.segmentOrigin(pi, ri, flow_view.segmentCount(pi, ri) -| 1)) |o| reach = @max(reach, o.across + 1);
    return reach;
}

/// The path point at `at` (canvas mm): a control point (its ID), or a
/// place on the path (no ID), with where it is across.
pub fn pathHit(at: geom.Point) ?struct { id: ?layout.model.ObjectId, across: f64 } {
    const t = pathRegion() orelse return null;
    const r = doc.state.model.regionsIn(t.parent)[t.region];
    const tol = 7 / doc.state.view.ppm;
    for (r.path.items) |cp| {
        const q = pathToMm(t.parent, t.region, cp.along, cp.across);
        if (@abs(q.x - at.x) <= tol and @abs(q.y - at.y) <= tol) return .{ .id = cp.id, .across = cp.across };
    }
    const u = pathFromMm(t.parent, t.region, at);
    if (u.across < -0.5 or u.across > pathReach(t.parent, t.region)) return null;
    const across = @max(0, u.across);
    if (@abs(u.along - r.pathAt(across)) * r.pitchMm() > tol) return null;
    return .{ .id = null, .across = across };
}

pub fn finishPathDrag() void {
    const pd = doc.path_drag orelse return;
    doc.path_drag = null;
    const moved = @abs(pd.at.x - pd.start.x) + @abs(pd.at.y - pd.start.y);
    if (moved * doc.state.view.ppm < 3) {
        // A click: select the point, or add one where the path is.
        if (pd.id) |id| {
            doc.path_selected = id;
            app.tell("Control point: drag it to bend the path; Delete removes it. ");
            return;
        }
        const r = doc.state.model.regionsIn(pd.parent)[pd.region];
        doc.path_selected = app.act(.addControlPoint, .{ pd.parent, pd.region, r.pathAt(pd.from_across), pd.from_across }) catch null;
        app.tell("A control point: drag it to bend the path. ");
        return;
    }
    const u = pathFromMm(pd.parent, pd.region, pd.at);
    const across = @max(0, u.across);
    if (pd.id) |id| {
        app.act(.moveControlPoint, .{ id, u.along, across }) catch {};
        doc.path_selected = id;
    } else {
        doc.path_selected = app.act(.bendPath, .{ pd.parent, pd.region, pd.from_across, u.along, across }) catch null;
    }
    doc.state.status = "";
}

/// The context track's path, its control points (the selected one lit)
/// and, while one is dragged, where it goes.
pub fn drawTrackPath(area: dvui.Rect.Physical) void {
    if (canvas_tracks.quietText()) return;
    const t = pathRegion() orelse {
        doc.path_selected = null;
        return;
    };
    if (!doc.state.model.hasParent(t.parent) or t.region >= doc.state.model.regionsIn(t.parent).len) return;
    const r = doc.state.model.regionsIn(t.parent)[t.region];
    const px = dvui.windowNaturalScale();
    const reach = pathReach(t.parent, t.region);
    var pts: std.ArrayList(dvui.Point.Physical) = .empty;
    const a = dvui.currentWindow().arena();
    const steps: usize = @intFromFloat(@min(2000, @ceil(reach * 8)));
    for (0..steps + 1) |k| {
        const across = reach * @as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(@max(1, steps)));
        pts.append(a, doc.state.view.toPx(area, pathToMm(t.parent, t.region, r.pathAt(across), across))) catch return;
    }
    const ink: dvui.ColorOrGradient = .{ .color = app.colors.guide.opacity(0.85) };
    if (pts.items.len >= 2) dvui.Path.stroke(.{ .points = pts.items }, .{ .thickness = 1.5 * px, .color = ink });
    for (r.path.items) |cp| {
        const dragged = if (doc.path_drag) |pd| pd.id != null and pd.id.? == cp.id else false;
        const at = if (dragged) doc.path_drag.?.at else pathToMm(t.parent, t.region, cp.along, cp.across);
        const q = doc.state.view.toPx(area, at);
        const s: f32 = 4 * px;
        const box: dvui.Rect.Physical = .{ .x = q.x - s, .y = q.y - s, .w = 2 * s, .h = 2 * s };
        const lit = doc.path_selected != null and doc.path_selected.? == cp.id;
        box.fill(.square, .{ .color = .{ .color = if (lit) app.colors.select else app.colors.guide } });
    }
    if (doc.path_drag) |pd| if (pd.id == null) {
        const q = doc.state.view.toPx(area, pd.at);
        const s: f32 = 4 * px;
        const box: dvui.Rect.Physical = .{ .x = q.x - s, .y = q.y - s, .w = 2 * s, .h = 2 * s };
        box.fill(.square, .{ .color = .{ .color = app.colors.select } });
    };
}
