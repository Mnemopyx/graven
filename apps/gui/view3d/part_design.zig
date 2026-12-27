const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const redraw = @import("../redraw.zig");
const layout = @import("graven_layout");
const refId = layout.model.refId;
const icons = @import("../icons.zig");
const docviews = @import("graven_ui").views;
const i18n = @import("../i18n.zig");
const camera3d = @import("camera3d.zig");
const style_props = @import("../style_props.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const Boundary = geom.path.Path;
const Parent = layout.model.Parent;
const ObjectId = layout.model.ObjectId;
const strokefont = geom.strokefont;
const SkTool = @import("../sketch/tools.zig").SkTool;
const app = @import("../main.zig");
const canvas_run = @import("../canvas/run.zig");
const canvas_tracks = @import("../canvas/tracks.zig");
const canvas_pointer = @import("../canvas/pointer.zig");
const canvas_grids = @import("../canvas/grids.zig");
const canvas_dims = @import("../canvas/dims.zig");
const flow_view = @import("../flow/root.zig");
const sketch_session = @import("../sketch/session.zig");
const skl = layout.model.sketch_;
const Tags = layout.tags.Tags;
const pad_colour = layout.fab.stock_colour;

/// The sketch a pad or pocket is made from: the one chosen or being
/// edited, if it is on a face; else the newest sketch on a face of the
/// chosen panel (or of any) that no layer takes yet.
fn faceSketch() ?usize {
    const m = &doc.state.model;
    const own: ?usize = if (doc.sketch_edit) |r| r.sketch else switch (doc.state.context) {
        .sketch_def => |si| si,
        else => null,
    };
    if (own) |si| if (si < m.sketches.items.len and m.sketches.items[si].support.panel.obj() != null) return si;
    const want: ObjectId = if (app.contextPanel()) |pi| m.panels.items[pi].id else .none;
    var k = m.sketches.items.len;
    while (k > 0) {
        k -= 1;
        const sk = m.sketches.items[k].*;
        if (sk.support.panel.obj() == null) continue;
        if (want != .none and layout.model.refId(sk.support.panel) != want) continue;
        const pi = m.panelIndex(refId(sk.support.panel)) orelse continue;
        const used = for (m.panels.items[pi].part.fab.layers) |l| {
            if (switch (l.source) {
                .sketch => |r| refId(r) == sk.id,
                .holes => |h| refId(h.sketch) == sk.id,
                else => false,
            }) break true;
        } else false;
        if (!used) return k;
    }
    return null;
}

fn topFace(pi: usize) layout.model.FabFace {
    return layout.fab.topFace(doc.state.model.panels.items[pi].part.fab);
}

/// The layers given to `pi` as they are, `add` appended.
fn addFabLayer(pi: usize, add: layout.model.FabLayer, key: []const u8) bool {
    const ar = dvui.currentWindow().arena();
    const fab = doc.state.model.panels.items[pi].part.fab;
    var n = fab;
    const layers = ar.alloc(layout.model.FabLayer, fab.layers.len + 1) catch return false;
    @memcpy(layers[0..fab.layers.len], fab.layers);
    layers[fab.layers.len] = add;
    n.layers = layers;
    _ = key;
    app.act(.setPanelFab, .{ pi, n }) catch {
        app.tell("The panel's layers were not changed. ");
        return false;
    };
    return true;
}

/// The active canvas view shown in depth (after a pad or pocket: what it
/// made is seen at once).
fn showDepth() void {
    if (app.activeKind() != .canvas or app.vl.views[app.vl.active].solid) return;
    _ = otherViewport(false);
    redraw.ask();
}

/// 3: the active view's other viewport onto what it shows (a canvas's
/// space, a plan): a 3D view from a 2D one, a 2D view from a 3D one. One
/// already open is brought forward; else a new one opens beside, side by
/// side. `focus`: it becomes the active view (else the active view stays,
/// the other shown beside it).
pub fn otherViewport(focus: bool) bool {
    const from = app.vl.active;
    const fv = app.vl.views[from];
    if (fv.kind != .canvas and fv.kind != .manufacture) return false;
    const want = !fv.solid;
    const space = app.viewSpace(from);
    for (0..docviews.max_views) |k| {
        const j: u8 = @intCast(k);
        if (!doc.partView(j) or app.vl.views[j].kind != fv.kind or app.vl.views[j].solid != want) continue;
        if (if (fv.kind == .canvas) app.viewSpace(j) != space else app.vl.views[j].target != fv.target) continue;
        // Its window shows it (another tab there gives way).
        if (app.vl.leafOf(j)) |leaf| {
            const n = &app.vl.nodes[leaf];
            n.current = @intCast(std.mem.indexOfScalar(u8, n.tabList(), j) orelse n.current);
        }
        if (focus) app.activateView(j);
        return true;
    }
    var view: docviews.View = .{ .kind = fv.kind, .target = if (fv.kind == .canvas) app.spaceTarget(space) else fv.target, .solid = want };
    view.page = fv.page;
    const look = doc.state.view;
    const nv = app.vl.split(from, .across, view) orelse {
        app.tell("No more viewports fit. ");
        return false;
    };
    app.vl.active = from;
    if (fv.kind == .canvas) {
        app.view_slots[nv] = .{ .view = look, .space = space };
        app.view_slots[nv].view.fit = null;
    }
    camera3d.cams[nv] = .{};
    if (focus) app.activateView(nv) else if (fv.kind == .canvas) app.takeCanvas(from);
    return true;
}

/// E: the chosen panel's outline padded (its holes cut through), or a
/// sketch on a face padded up from it.
pub fn partPad() void {
    const m = &doc.state.model;
    if (app.contextPanel() == null or doc.sketch_edit != null) if (faceSketch()) |si| return padSketch(si, false);
    const pi = app.contextPanel() orelse {
        app.tell("Pad: choose a panel (its outline is padded) or a sketch on a face. ");
        return;
    };
    const pn = m.panels.items[pi].*;
    if (!pn.part.on) {
        app.tell("Pad: only a panel has depth: promote the shape first (P). ");
        return;
    }
    if (pn.part.fab.layers.len > 0) {
        if (faceSketch()) |si| return padSketch(si, false);
        app.tell("The panel has depth already: N draws a sketch on its top face, D pockets it. ");
        return;
    }
    const ar = dvui.currentWindow().arena();
    var n = pn.part.fab;
    n.layers = ar.dupe(layout.model.FabLayer, &layout.fab.padLayers(pn.part.fab)) catch return;
    app.act(.setPanelFab, .{ pi, n }) catch {
        app.tell("The panel was not padded. ");
        return;
    };
    app.sayFmt(.info, "Padded {d} mm (its Pad layer's depth, in Properties). N: a sketch on its top face. ", .{pn.part.fab.thicknessMm()});
    showDepth();
}

/// The chosen panel's top face's edges filleted (`chamfer`: chamfered),
/// 1 mm (Part Design, 2026-12-07): every edge round the face, rounded as
/// OCCT makes the part's solid, in depth; pressed again, the same face's
/// rounding is replaced (a fillet by a chamfer, or the other way).
pub fn partRoundEdges(chamfer: bool) void {
    const m = &doc.state.model;
    const pi = app.contextPanel() orelse {
        app.tell(if (chamfer) "Chamfer: choose a panel: the edges round its top face are bevelled. " else "Fillet: choose a panel: the edges round its top face are rounded. ");
        return;
    };
    const pn = m.panels.items[pi].*;
    if (!pn.part.on) {
        app.tell("Only a panel has depth: promote the shape first (P), then pad it (E). ");
        return;
    }
    const ar = dvui.currentWindow().arena();
    var n = pn.part.fab;
    var list: std.ArrayList(layout.model.FabEdges) = .empty;
    const face: layout.model.FabFace = .{};
    for (pn.part.fab.edges) |e| if (!std.meta.eql(e.face, face)) list.append(ar, e) catch return;
    var nb: [32]u8 = undefined;
    const name = ar.dupe(u8, m.freshName(&nb, .{ .fab = pi }, if (chamfer) "Chamfer" else "Fillet")) catch return;
    list.append(ar, .{ .name = name, .face = face, .kind = if (chamfer) .chamfer else .fillet, .size = 1 }) catch return;
    n.edges = list.items;
    app.act(.setPanelFab, .{ pi, n }) catch {
        app.tell("The edges were not rounded. ");
        return;
    };
    app.tell(if (chamfer) "Chamfered the edges round its top face, 1 mm (shown in depth; Shift+E rounds them instead). " else "Filleted the edges round its top face, radius 1 mm (shown in depth; Shift+C bevels them instead). ");
    showDepth();
}

/// Sketch `si`, on a face, padded up from it (`pocket`: cut down into
/// it; `through`: through all).
fn padSketch(si: usize, pocket: bool) void {
    padOrPocket(si, pocket, false);
}

fn padOrPocket(si: usize, pocket: bool, through: bool) void {
    const m = &doc.state.model;
    const pi = m.panelIndex(refId(m.sketches.items[si].support.panel)) orelse {
        app.tell("The sketch's panel is gone. ");
        return;
    };
    // The sketch's draft accepted (whether or not its editor is open): a
    // feature reads the sketch as accepted.
    if (m.sketches.items[si].accepted != null) _ = app.act(.acceptSketch, .{si}) catch {};
    const sk = m.sketches.items[si].*;
    const prof = sk.usedConst().profiles(dvui.currentWindow().arena()) catch return;
    if (prof.wires.len == 0) {
        app.tell(if (pocket) "Pocket: the sketch has no closed profile (construction is left out). " else "Pad: the sketch has no closed profile (construction is left out). ");
        return;
    }
    var nb: [32]u8 = undefined;
    const ar = dvui.currentWindow().arena();
    const name = ar.dupe(u8, m.freshName(&nb, .{ .fab = pi }, if (pocket) "Pocket" else "Pad")) catch return;
    const depth: ?layout.model.measure.Length = if (through) null else layout.model.measure.mm(if (pocket) 1 else 2);
    const layer: layout.model.FabLayer = .{
        .name = name,
        .source = .{ .sketch = m.refFor(layout.model.SketchItem, sk.id) },
        .on = sk.support.face,
        .dir = if (pocket) .down else .up,
        .depth = depth,
        .op = if (pocket) .subtract else .{ .add = pad_colour },
    };
    if (!addFabLayer(pi, layer, name)) return;
    if (through) {
        app.sayFmt(.info, "{s}: {s}'s profiles cut through all. ", .{ name, doc.state.model.nameOf(sk) });
    } else app.sayFmt(.info, "{s}: {s}'s profiles, {d} mm {s} (its depth, in the panel's Properties). ", .{ name, doc.state.model.nameOf(sk), layout.model.measure.mmOf(depth.?), if (pocket) "deep" else "high" });
    showPart(pi);
}

/// Back on the canvas, panel `pi` chosen, in depth.
fn showPart(pi: usize) void {
    const m = &doc.state.model;
    if (doc.sketch_edit != null) sketch_session.leaveSketch();
    if (m.spaceIndex(refId(m.panels.items[pi].space))) |sp| for (0..docviews.max_views) |k| {
        const j: u8 = @intCast(k);
        if (doc.partView(j) and app.vl.views[j].kind == .canvas and !app.vl.views[j].solid and app.viewSpace(j) == sp) {
            app.activateView(j);
            break;
        }
    };
    doc.state.context = .{ .panel = pi };
    showDepth();
}

/// D: the sketch on a face pocketed down into it (`through`: through all).
pub fn partPocket(through: bool) void {
    const si = faceSketch() orelse {
        app.tell("Pocket: draw a sketch on a face first (choose a padded panel, then N). ");
        return;
    };
    padOrPocket(si, true, through);
}

/// H: the points and circles' centres of the sketch on a face chosen, or
/// being edited, made holes; without one, the Hole tool, which puts one
/// where each click lands.
pub fn partHole() void {
    const m = &doc.state.model;
    const own: ?usize = if (doc.sketch_edit) |r| r.sketch else switch (doc.state.context) {
        .sketch_def => |si| si,
        else => null,
    };
    const si = own orelse {
        // The tool's clicks are the 2D view's.
        if (app.vl.views[app.vl.active].solid) return app.tell("Holes are placed in the 2D view: 3 for it, then H. ");
        return canvas_run.toggle(.hole);
    };
    const sk = m.sketches.items[si];
    const pi = m.panelIndex(refId(sk.support.panel)) orelse {
        app.tell("Holes: the sketch is not on a panel's face (choose a padded panel, then N). ");
        return;
    };
    if (m.holeLayer(sk.id) != null) {
        app.tell("There are holes at this sketch's points already. ");
        return;
    }
    if (sk.accepted != null) _ = app.act(.acceptSketch, .{si}) catch {};
    const ar = dvui.currentWindow().arena();
    const places = m.holePlaces(ar, sk.id) catch return;
    if (places.len == 0) {
        app.tell("Holes: the sketch has no point or circle to put one at (construction is left out). ");
        return;
    }
    var nb: [32]u8 = undefined;
    const name = ar.dupe(u8, m.freshName(&nb, .{ .fab = pi }, "Hole")) catch return;
    if (!addFabLayer(pi, .{
        .name = name,
        .source = .{ .holes = .{ .sketch = m.refFor(layout.model.SketchItem, sk.id) } },
        .on = sk.support.face,
        .op = .subtract,
    }, name)) return;
    app.sayFmt(.info, "{s}: {d} at {s}'s points, 3 mm through (sizes in the panel's Properties). ", .{ name, places.len, m.nameOf(sk) });
    showPart(pi);
}

/// N with panel `pi` (one with depth) chosen: a new sketch in its own
/// space on the panel's top face, its origin the panel's, the face's
/// edges (its outline and holes) in it as construction to draw against.
pub fn newSketchOnFace(pi: usize) void {
    const m = &doc.state.model;
    const idx = faceSketchMade(pi, topFace(pi)) orelse {
        app.tell("The sketch was not started. ");
        return;
    };
    const home = m.homeOf(m.sketches.items[idx].id) orelse return;
    sketch_session.openHome(home);
    // Framed on the face: its edges as the sketch has them.
    // (Not on its origin, as another sketch's own space opens.)
    doc.state.view.origin = false;
    doc.state.view.fit = m.panels.items[pi].box(.{ .x = 0, .y = 0 });
    app.sayFmt(.info, "{s} on {s}'s top face, its edges as construction: draw closed shapes, then D pockets them (Shift+D through all), E pads them. ", .{ doc.state.model.nameOf(m.sketches.items[idx]), doc.state.model.nameOf(m.panels.items[pi]) });
}

/// A new sketch on panel `pi`'s face `face` (see `newSketchOnFace`), not
/// opened: its index.
fn faceSketchMade(pi: usize, face: layout.model.FabFace) ?usize {
    const m = &doc.state.model;
    // The face's edges, read before the new space shifts the solved parts.
    const ar = dvui.currentWindow().arena();
    var curves: std.ArrayList([]const geom.Point) = .empty;
    const back: ?geom.Affine = if (m.faceMap(pi)) |f| f.inverse() else null;
    if (app.placedOf(.{ .panel = pi })) |placed| {
        var outlines: std.ArrayList(geom.Region) = .empty;
        if (layout.fab.edgeOf(ar, m, pi, placed)) |e| outlines.append(ar, e) catch {} else |_| {}
        for (placed.art) |pa| if (pa.cutout) for (pa.shapes) |sh| outlines.append(ar, sh.outline) catch {};
        for (placed.tiles) |t| if (t.grid == .hole) for (t.shapes) |sh| outlines.append(ar, sh.outline) catch {};
        for (outlines.items) |o| for (o.wires) |c| {
            const pts = geom.grow.flatten(ar, c, 0.02) catch continue;
            if (pts.len < 2) continue;
            // What is placed is as shown: back into the panel's own frame.
            if (back) |b| for (pts) |*q| {
                q.* = b.apply(q.*);
            };
            const closed = ar.alloc(geom.Point, pts.len + 1) catch continue;
            @memcpy(closed[0..pts.len], pts);
            closed[pts.len] = pts[0];
            curves.append(ar, closed) catch {};
        };
    }
    const idx = app.act(.newSketch, .{}) catch return null;
    _ = app.act(.setSketchSupport, .{ idx, layout.model.SketchSupport{ .panel = layout.space_list.refTo(layout.model.Face, m.panels.items[pi]), .face = face } }) catch {};
    if (curves.items.len > 0) _ = app.act(.editSketch, .{ idx, layout.model.SketchEdit{ .external = .{ .curves = curves.items, .construction = true } } }) catch {};
    return idx;
}

/// GRAVEN_PART=1: the shown canvas's first panel made as Part Design
/// would: padded, a sketch on its top face pocketed 1 mm (a recess), a
/// second through all (holes), a third padded up (a boss), in depth;
/// GRAVEN_ROUND=fillet or chamfer: its top face's edges rounded.
pub fn partDemo() void {
    const m = &doc.state.model;
    const sid = if (doc.shown_space < m.spaces.items.len) m.spaces.items[doc.shown_space].id else ObjectId.none;
    const pi = for (m.panels.items, 0..) |pn, k| {
        if (layout.model.refId(pn.space) == sid and pn.part.on) break k;
    } else return;
    doc.state.context = .{ .panel = pi };
    if (m.panels.items[pi].part.fab.layers.len == 0) partPad();
    const w = m.panels.items[pi].wMm();
    const h = m.panels.items[pi].hMm();
    const Sk = layout.model.SketchEdit;
    // A recess: a rectangle in the middle.
    var recess: ?u32 = null;
    if (faceSketchMade(pi, topFace(pi))) |k| {
        const x0 = 0.3 * w;
        const x1 = 0.7 * w;
        const y0 = 0.3 * h;
        const y1 = 0.7 * h;
        const pts = [_]geom.Point{ .{ .x = x0, .y = y0 }, .{ .x = x1, .y = y0 }, .{ .x = x1, .y = y1 }, .{ .x = x0, .y = y1 } };
        for (0..4) |i| _ = app.act(.editSketch, .{ k, Sk{ .segment = .{ .a = pts[i], .b = pts[(i + 1) % 4] } } }) catch {};
        padOrPocket(k, true, false);
        recess = @intCast(m.panels.items[pi].part.fab.layers.len - 1);
    }
    // Holes through all: one near each end.
    if (faceSketchMade(pi, topFace(pi))) |k| {
        const r = 0.06 * @min(w, h);
        _ = app.act(.editSketch, .{ k, Sk{ .circle = .{ .c = .{ .x = 0.15 * w, .y = 0.5 * h }, .r = r } } }) catch {};
        _ = app.act(.editSketch, .{ k, Sk{ .circle = .{ .c = .{ .x = 0.85 * w, .y = 0.5 * h }, .r = r } } }) catch {};
        padOrPocket(k, true, true);
    }
    // A boss: a round pad up from the recess's floor, in its middle.
    if (faceSketchMade(pi, .{ .layer = recess, .top = false })) |k| {
        _ = app.act(.editSketch, .{ k, Sk{ .circle = .{ .c = .{ .x = 0.5 * w, .y = 0.5 * h }, .r = 0.12 * @min(w, h) } } }) catch {};
        padOrPocket(k, false, false);
    }
    // GRAVEN_ROUND=fillet or chamfer: then the top face's edges rounded.
    if (platform.env("GRAVEN_ROUND")) |r| {
        doc.state.context = .{ .panel = pi };
        partRoundEdges(std.mem.eql(u8, r, "chamfer"));
    }
    // GRAVEN_SAVE=file.gnf: the part written there.
    if (platform.env("GRAVEN_SAVE")) |path| _ = app.writeDocument(path);
}

/// GRAVEN_EXPORT_MESH=file.glb (or .gltf, .obj): once the canvas is in
/// depth, the 3D view exported there (File › Export 3D view).
pub var env_export_mesh_done = false;
