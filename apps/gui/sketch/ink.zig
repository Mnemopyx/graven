const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const icons = @import("../icons.zig");
const docviews = @import("../views.zig");
const i18n = @import("../i18n.zig");
const camera3d = @import("../view3d/camera3d.zig");
const samples = @import("../samples.zig");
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
const sketch_session = @import("session.zig");
const sketch_tools = @import("tools.zig");
const sketch_pick = @import("pick.zig");
const sketch_select = @import("select.zig");
const skl = layout.model.sketch_;
const Tags = layout.tags.Tags;
const pad_colour = layout.fab.stock_colour;

/// Tessellate with closed paths chosen (curves, pieces, an object chosen
/// whole): they are tessellated, combined even-odd. An object's
/// construction (a polygon's circles) is left out when the rest closes by
/// itself.
pub fn skTessellateSelection() void {
    const it = sketch_session.skItem() orelse return;
    var buf: [256]skl.pieces.Found = undefined;
    const all = skFound(&buf);
    if (all.len == 0) return;
    var drawn_buf: [256]skl.pieces.Found = undefined;
    var n: usize = 0;
    for (all) |f| if (f.geom < it.sketch.geometry.items.len and !it.sketch.geometry.items[f.geom].construction) {
        drawn_buf[n] = f;
        n += 1;
    };
    const fs = if (n > 0 and skFoundCloses(it.sketch, drawn_buf[0..n])) drawn_buf[0..n] else all;
    if (!skFoundCloses(it.sketch, fs)) return app.tell("Tessellate: the selection is not a closed path; click inside an area instead. ");
    if (sketch_session.skEdit(.{ .tessellate_pieces = .{ .found = fs, .sides = sketch_tools.tess_sides, .whole = sketch_tools.tess_whole } })) |g| {
        sk_area_tess = g;
        doc.sk_sel.clearRetainingCapacity();
        if (skl.composite.objectOf(it.sketch, g)) |o| sketch_select.skSelectObject(it.sketch, o, false, null);
        app.tell("The selection tessellated; Ctrl+click adds more areas to it. ");
    }
}

/// Whether pieces `fs` make closed paths, end to end.
fn skFoundCloses(s: *const skl.Sketch, fs: []const skl.pieces.Found) bool {
    const a = dvui.currentWindow().arena();
    var segs: std.ArrayList(geom.Segment) = .empty;
    for (fs) |f| skl.pieces.foundSegments(s, a, f, &segs) catch return false;
    const ch = skl.Sketch.chain(a, segs.items) catch return false;
    return ch.wires.len > 0 and ch.open == 0;
}

/// The selected curves and pieces of curves, as chosen pieces (a curve
/// whole), for ink and fills.
pub fn skFound(buf: []skl.pieces.Found) []skl.pieces.Found {
    var n: usize = 0;
    for (doc.sk_sel.items) |p| {
        const f: skl.pieces.Found = switch (p) {
            .curve => |g| .{ .geom = g },
            .piece => |f| f,
            else => continue,
        };
        if (n < buf.len) {
            buf[n] = f;
            n += 1;
        }
    }
    return buf[0..n];
}

/// Ink (I): the selected curves and pieces of curves drawn in the current
/// stroke style, the sketch's drawing; when every one is inked in it
/// already, the ink comes off. A piece ending where curves cross gets a
/// point there, held on both.
pub fn skInk() void {
    const r = doc.sketch_edit orelse return;
    var buf: [256]skl.pieces.Found = undefined;
    const fs = skFound(&buf);
    if (fs.len == 0) {
        app.tell("Ink: select lines or arcs, or pieces of them (Shift+click), first. ");
        return;
    }
    var all = true;
    for (fs) |f| if (!doc.state.model.pieceInked(r.sketch, f)) {
        all = false;
    };
    const key = app.mergeKey(.{ "ink", r.sketch, doc.state.model.revision });
    _ = app.actM(key, .inkPiecesDraft, .{ r.sketch, fs, !all }) catch {};
    app.tell(if (all) "Ink taken off. " else "Inked in the current stroke style. ");
}

/// Whether every one of `fs` is stroked in the sketch's drawing.
pub fn skAllStroked(fs: []const skl.pieces.Found) bool {
    const r = doc.sketch_edit orelse return false;
    for (fs) |f| if (!doc.state.model.pieceInked(r.sketch, f)) return false;
    return true;
}

/// Stroke (K; the owner, 2026-12-01: one key for the selection and the
/// tool, as Fill): curves or pieces chosen, they are stroked in the
/// current stroke style (or, all stroked already, their stroke taken
/// off); none, the stroke tool on (or off, pressed again).
pub fn skStroke() void {
    var buf: [256]skl.pieces.Found = undefined;
    if (skFound(&buf).len > 0) return skInk();
    skToggleInkTool(.stroke);
}

/// The ink tools (the owner, 2026-11-28: inking by tool modes), one at a
/// time. The stroke tool (no key yet): the piece of a curve under the pointer is
/// shown, and Ctrl+click strokes it in the current stroke style or takes
/// that stroke off. The fill tool (B): the area under the pointer (the
/// smallest closed path round it) is shown, and Ctrl+click fills it in
/// the current fill style or takes that fill off. Plain clicks select as
/// ever; a geometry tool, S or Escape leaves either.
const SkInkTool = enum { none, stroke, fill };

pub var sk_ink_tool: SkInkTool = .none;

pub fn skToggleInkTool(t: SkInkTool) void {
    const was = sk_ink_tool == t and sketch_tools.sk_tool == .none;
    sk_ink_tool = if (was) .none else t;
    sk_area_level = 0;
    if (sk_ink_tool == .none) return app.tell(if (t == .stroke) "Stroke tool off. " else "Fill tool off. ");
    sketch_tools.sk_tool = .none;
    doc.sk_nclicks = 0;
    app.tell(if (t == .stroke) "Stroke tool: click a piece of a line or arc, or a text, to stroke it in the current stroke style, again to take it off. " else "Fill tool: click inside an area to fill it (again to take it off); Tab for a larger area round the pointer; Ctrl+click adds more to the last fill. ");
}

/// The areas a fill or a tessellation may take (the owner, 2026-11-28):
/// at the pointer, the face it is in, then each closed path round it
/// (`skl.pieces.areasAround`, smallest first). Tab and Shift+Tab step
/// through them; the level reached stays for the clicks after, until
/// Escape (back to the face) or the tool is left.
pub var sk_area_level: u32 = 0;

/// The fill or tessellation the last click made, which a Ctrl+click adds
/// to (or takes from): the fill's index in the drawing, the
/// tessellation's geometry.
var sk_area_fill: ?usize = null;

pub var sk_area_tess: ?u32 = null;

/// Whether a tool that takes areas is on: the fill tool, or Tessellate.
pub fn skAreaTool() bool {
    return (sk_ink_tool == .fill and sketch_tools.sk_tool == .none) or sketch_tools.sk_tool == .tessellate;
}

/// The areas round `q`, from the frame's arena.
pub fn skAreas(s: *const skl.Sketch, q: geom.Point) []skl.pieces.Area {
    // The fill tool's: to the nearest path of drawn geometry, construction
    // ignored (the owner, 2026-12-01); a tessellation's, every curve.
    const ar = dvui.currentWindow().arena();
    if (sketch_tools.sk_tool != .tessellate) return skl.pieces.inkAreasAround(s, ar, q) catch &.{};
    return skl.pieces.areasAround(s, ar, q) catch &.{};
}

/// The area round `q` at the level chosen (the largest when there are
/// fewer).
pub fn skAreaAt(s: *const skl.Sketch, q: geom.Point) ?skl.pieces.Area {
    const all = skAreas(s, q);
    if (all.len == 0) return null;
    return all[@min(sk_area_level, all.len - 1)];
}

/// Tab (or Shift+Tab, `back`) with an area tool: the next area out (or
/// in) round the pointer.
pub fn skAreaStep(back: bool) void {
    const it = sketch_session.skItem() orelse return;
    const q = sketch_pick.sk_pointer orelse return;
    const all = skAreas(it.sketch, q);
    if (all.len == 0) return app.tell("No closed path round the pointer. ");
    const now = @min(sk_area_level, @as(u32, @intCast(all.len - 1)));
    sk_area_level = if (back) now -| 1 else @min(now + 1, @as(u32, @intCast(all.len - 1)));
    app.tell(skAreaNote(all, sk_area_level));
}

/// What area level `k` of `all` is, for the status line.
fn skAreaNote(all: []const skl.pieces.Area, k: u32) []const u8 {
    const a = all[@min(k, all.len - 1)];
    return std.fmt.bufPrint(&app.status_buf, "{s} ({d} of {d}): Tab a larger one, Shift+Tab a smaller; click to {s}, Ctrl+click to add it to the last. ", .{
        if (a.kind == .face) "The face here" else "The path round it",
        @min(k, all.len - 1) + 1,
        all.len,
        if (sketch_tools.sk_tool == .tessellate) "tessellate it" else "fill it",
    }) catch "";
}

/// A click with the fill tool at `q`: the area round it (at the level
/// chosen) filled in the current fill style, or, filled already, that
/// fill taken off. With Ctrl (`add`), the area goes into the fill the
/// last click made, or comes out of it where it is in it already
/// (even-odd: a face beside it joins it, a path inside it makes a hole).
pub fn skFillAt(s: *const skl.Sketch, q: geom.Point, add: bool) void {
    const r = doc.sketch_edit orelse return;
    // Inside a tessellation's cell (the face level): that cell filled, or
    // its fill taken off; it stays that cell however the pattern changes.
    if (!add and sk_area_level == 0) if (skCellAt(s, q)) |cell| {
        const fi = doc.state.model.sketchFigure(doc.state.model.sketches.items[r.sketch].id);
        const was = if (fi) |f| for (sketch_session.skMarks(f).fills) |fl| {
            if (fl.cell) |c| if (std.meta.eql(c, cell)) break true;
        } else false else false;
        app.act(.setCellFill, .{ r.sketch, cell, !was, true }) catch {
            app.tell("The cell could not be filled. ");
            return;
        };
        app.tell(if (was) "Cell's fill taken off. " else "Cell filled in the current fill style. ");
        return;
    };
    const area = skAreaAt(s, q) orelse {
        app.tell("Fill: no closed path round that place. ");
        return;
    };
    if (add) if (sk_area_fill) |k| {
        app.act(.fillXorDraft, .{ r.sketch, k, area.found }) catch |err| {
            app.tell(if (err == error.NotEnclosed) "Fill: joined so, its path would not close. " else "The fill could not be changed. ");
            return;
        };
        // Taken off whole: nothing left to add to.
        if (doc.state.model.sketchFigure(doc.state.model.sketches.items[r.sketch].id)) |fi| {
            if (k >= sketch_session.skMarks(fi).fills.len) sk_area_fill = null;
        }
        app.tell("Fill changed: the area joined to it, or taken out of it. ");
        return;
    };
    const was = doc.state.model.piecesFill(r.sketch, area.found);
    const on = was == null;
    // A path takes in what is inside it; a face leaves its islands out.
    const enclosed = area.kind == .path or fill_enclosed;
    app.act(.fillPiecesDraft, .{ r.sketch, area.found, enclosed, on }) catch |err| {
        app.tell(if (err == error.NotEnclosed) "Fill: that area's path does not close. " else "The fill could not be made. ");
        return;
    };
    sk_area_fill = if (on) doc.state.model.piecesFill(r.sketch, area.found) else null;
    app.tell(if (on) "Filled in the current fill style; Ctrl+click adds more to it. " else "Fill taken off. ");
}

/// The tessellation cell of sketch `s` round `q`, if any (the last
/// tessellation drawn wins).
pub fn skCellAt(s: *const skl.Sketch, q: geom.Point) ?layout.figure.Fill.Cell {
    const a = dvui.currentWindow().arena();
    var gi = s.geometry.items.len;
    while (gi > 0) {
        gi -= 1;
        const g = s.geometry.items[gi];
        if (g.removed) continue;
        const t = switch (g.kind) {
            .tessellation => |x| x,
            else => continue,
        };
        if (t.grid) continue;
        const c = (skl.tessellation.cellAround(s, a, t, q) catch null) orelse continue;
        return .{ .geom = @intCast(gi), .i = c.i, .j = c.j, .k = c.k };
    }
    return null;
}

/// Ctrl+click with the stroke tool: the piece under the pointer stroked
/// in the current stroke style, or that stroke taken off.
pub fn skStrokeAt(s: *const skl.Sketch) void {
    const r = doc.sketch_edit orelse return;
    const h = sketch_select.skCurveHit() orelse {
        app.tell("Stroke: no line or arc there. ");
        return;
    };
    const f = skl.pieces.pieceAt(s, dvui.currentWindow().arena(), h.g, h.at) catch |err| {
        app.tell(if (err == error.Unbounded) "That part of the line has no end: it needs a crossing or a point on it each side. " else "Not a piece of a curve. ");
        return;
    };
    const on = !doc.state.model.pieceInked(r.sketch, f);
    _ = app.act(.inkPiecesDraft, .{ r.sketch, &[_]skl.pieces.Found{f}, on }) catch {
        app.tell("That piece could not be stroked. ");
        return;
    };
    app.tell(if (on) "Stroked in the current stroke style. " else "Stroke taken off. ");
}

/// A new stroke style, like the current one (or a fine black pen), made
/// current.
pub fn newStrokeStyle() void {
    const m = &doc.state.model;
    var stroke: layout.figure.Stroke = .{ .color = .{ .r = 0, .g = 0, .b = 0 }, .width = layout.model.measure.mm(0.3), .cap = .round, .join = .round };
    if (m.currentStroke()) |id| stroke = m.stroke_styles.items[m.strokeStyleIndex(id).?].stroke;
    var buf: [32]u8 = undefined;
    const name = std.fmt.bufPrint(&buf, "Pen {d}", .{m.stroke_styles.items.len + 1}) catch "Pen";
    const key = app.mergeKey(.{ "new-stroke", m.revision });
    const id = app.actM(key, .addStrokeStyle, .{ name, stroke }) catch return;
    _ = app.actM(key, .setCurrentStroke, .{id}) catch {};
}

/// Whether Fill (F) fills the closed paths inside the boundary too
/// (otherwise they are left out, holes).
pub var fill_enclosed = false;

/// The drawing's fill in the sketch being edited whose boundary is
/// exactly the chosen pieces `fs` (any order), if any.
pub fn skFillOf(fs: []const skl.pieces.Found) ?usize {
    const r = doc.sketch_edit orelse return null;
    return doc.state.model.piecesFill(r.sketch, fs);
}

/// Fill (F): the area the selected curves close filled in the current
/// fill style (its enclosed paths filled or left out as Properties says);
/// a boundary filled already has its fill taken off.
pub fn skFill() void {
    const r = doc.sketch_edit orelse return;
    var buf: [256]skl.pieces.Found = undefined;
    const fs = skFound(&buf);
    // No closed path chosen: the choice let go, and the fill tool on (or
    // off, pressed again), a click filling the area round it.
    if (!skSelEncloses(fs)) {
        doc.sk_sel.clearRetainingCapacity();
        if (sk_ink_tool == .fill and sketch_tools.sk_tool == .none) return skToggleInkTool(.fill);
        if (sk_ink_tool != .fill or sketch_tools.sk_tool != .none) skToggleInkTool(.fill);
        return;
    }
    const on = skFillOf(fs) == null;
    app.act(.fillPiecesDraft, .{ r.sketch, fs, fill_enclosed, on }) catch |err| {
        app.tell(if (err == error.NotEnclosed) "Fill: the selection must close a path (end to end, round to its start). " else "The fill could not be made. ");
        return;
    };
    app.tell(if (on) "Filled in the current fill style. " else "Fill taken off. ");
}

/// Whether the chosen pieces `fs` close a path, end to end (Fill toggles
/// its fill then; otherwise Fill is the fill tool).
pub fn skSelEncloses(fs: []const skl.pieces.Found) bool {
    const it = sketch_session.skItem() orelse return false;
    return skl.pieces.encloses(it.sketch, dvui.currentWindow().arena(), fs) catch false;
}

/// A new fill style, like the current one (or a 45° hatch), made current.
pub fn newFillStyle() void {
    const m = &doc.state.model;
    var st: layout.model.FillStyle = .{ .color = .{ .r = 0, .g = 0, .b = 0 }, .pattern = .{ .hatch = .{} }, .cutout = true };
    if (m.currentFill()) |id| st = m.fill_styles.items[m.fillStyleIndex(id).?].*;
    var buf: [32]u8 = undefined;
    const name = std.fmt.bufPrint(&buf, "Fill {d}", .{m.fill_styles.items.len + 1}) catch "Fill";
    const key = app.mergeKey(.{ "new-fill", m.revision });
    const id = app.actM(key, .addFillStyle, .{ name, st }) catch return;
    _ = app.actM(key, .setCurrentFill, .{id}) catch {};
}
