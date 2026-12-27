const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const words = @import("../words.zig");
const refId = layout.model.refId;
const skl = layout.model.sketch_;
const glyphic = @import("graven_glyphic");
const desktop = @import("../desktop.zig");
const ghost_pane = @import("../ghost.zig");
const settings_file = @import("../settings.zig");
const history = layout.history;
const locale = @import("../locale.zig");
const fontwin = @import("../fontwin.zig");
const inspector = @import("../inspector.zig");
const treerow = @import("../treerow.zig");
const folders = @import("graven_fonts_folders");
const editor_fonts = @import("graven_editor_fonts");
const richtext = @import("graven_richtext");
const icons = @import("../icons.zig");
const ext_icon = @import("../ext_icon.zig");
const settings_view = @import("../settings/root.zig");
const menus = @import("../menus.zig");
const maturity = @import("../maturity.zig");
const wasm_widgets = @import("../wasm_widgets.zig");
const iconfile = @import("../iconfile.zig");
const motd = @import("../motd.zig");
const use_cases = @import("../use_cases.zig");
const guides = @import("../guide.zig");
const display = @import("../display.zig");
const gpu = @import("../gpu.zig");
const screen_profile = @import("../screen_profile.zig");
const canvas_theme = @import("theme.zig");
const chrome = @import("../chrome.zig");
const construction_style = @import("construction.zig");
const spark = @import("../cursor.zig");
const layouts = @import("../layouts.zig");
const docviews = @import("graven_ui").views;
const section3d = @import("../section3d.zig");
const ao3d = @import("../ao.zig");
const keymap = @import("../keymap.zig");
const digraphs = @import("../digraphs.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const bg_grid = @import("../grid.zig");
const glyphs = @import("../glyphs.zig");
const accepted = @import("../fields.zig");
const elements = @import("../elements.zig");
const ui_labels = @import("../labels.zig");
const messages = @import("../messages.zig");
const i18n = @import("../i18n.zig");
const camera3d = @import("../view3d/camera3d.zig");
const cut_view = @import("../view3d/cut_view.zig");
const draw3d = @import("../view3d/draw3d.zig");
const mesh_jobs = @import("../view3d/mesh_jobs.zig");
const project_tool = @import("../view3d/project_tool.zig");
const faces3d = @import("../view3d/faces.zig");
const ref_planes = @import("../view3d/ref_planes.zig");
const shade3d = @import("../view3d/shade3d.zig");
const test_api = @import("../test_api.zig");
const gen_objects = @import("../gen_objects.zig");
const sheet_view = @import("../sheet/root.zig");
const manufacture_view = @import("../manufacture_view.zig");
const eq_edit = @import("../eq_edit.zig");
const style_props = @import("../style_props.zig");
const browser_pane = @import("../browser_pane.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const title_bar = @import("../title_bar.zig");
const doc = @import("../doc.zig");
const canvas_dims = @import("dims.zig");
const canvas_grids = @import("grids.zig");
const canvas_pointer = @import("pointer.zig");
const canvas_select = @import("select.zig");
const canvas_tracks = @import("tracks.zig");
const flow_view = @import("../flow/root.zig");
const sketch_session = @import("../sketch/session.zig");
const sketch_ribbon = @import("../sketch/ribbon.zig");
const sketch_draw = @import("../sketch/draw.zig");
const sketch_tools = @import("../sketch/tools.zig");
const part_design = @import("../view3d/part_design.zig");
const refs3d = @import("../refs3d.zig");
const figure_props = @import("../figure_props.zig");
const tile_sketch = @import("../tile_sketch.zig");
const sketch_pick = @import("../sketch/pick.zig");
const sketch_place = @import("../sketch/place.zig");
const sketch_constrain = @import("../sketch/constrain.zig");
const sketch_select = @import("../sketch/select.zig");
const sketch_ink = @import("../sketch/ink.zig");
const sketch_paths = @import("../sketch/paths.zig");
const sketch_captions = @import("../sketch/captions.zig");
const sketch_events = @import("../sketch/events.zig");
const sketch_properties = @import("../sketch/properties.zig");
const sketch_external = @import("../sketch/external.zig");
const sketch_on_canvas = @import("../sketch/on_canvas.zig");
const testing_api = test_api.testing_api;
const geom = layout.geom;
const Boundary = geom.path.Path;
const Model = layout.Model;
const TileId = layout.TileId;
const Parent = layout.model.Parent;
const main = dvui.App.main;
const panic = dvui.App.panic;
const manufacture = layout.model.manufacture;
const ObjectId = layout.model.ObjectId;
const occt3d = @import("graven_occt3d");
const process = layout.model.process;
const constrain = layout.constrain;
const ConstraintEnd = layout.model.ConstraintEnd;
const Feature = layout.model.Feature;
const strokefont = geom.strokefont;
const SkTool = @import("../sketch/tools.zig").SkTool;
const canvas_events = @import("events.zig");
const canvas_pick = @import("pick.zig");
const app = @import("../main.zig");
const canvas_colours = @import("colours.zig");
const canvas_view = @import("view.zig");
const canvas_layers = @import("layers.zig");

// Views ---------------------------------------------------------------------
//
// A view is a live, read-only window onto another space, placed at a scale:
// the source's panels are drawn through it from the same solve, so an edit
// to the source shows in every view at once. Nothing in it is picked; the
// view itself is, by its box.

pub fn insetAt(space: usize, index: usize) ?layout.model.Inset {
    if (space >= doc.state.model.spaces.items.len) return null;
    const list = doc.state.model.spaces.items[space].views.items;
    return if (index < list.len) list[index].* else null;
}

/// What a view shows, in its source's coordinates: its window, else the
/// source frame's boundary, else all the source holds.
fn insetWindow(sv: layout.model.Inset) geom.Box {
    if (sv.window) |w| return w;
    if (doc.state.model.spaceIndex(refId(sv.source))) |src| if (doc.state.model.spaces.items[src].bound) |b| return b;
    return extentsOf(doc.state.model.spaceIndex(refId(sv.source)) orelse return .empty, 1);
}

/// Where a view lies in its host, mm.
pub fn insetBox(sv: layout.model.Inset) geom.Box {
    const w = insetWindow(sv);
    if (w.isEmpty()) return .{ .x0 = doc.state.model.posOf(sv).x, .y0 = doc.state.model.posOf(sv).y, .x1 = doc.state.model.posOf(sv).x + 20, .y1 = doc.state.model.posOf(sv).y + 10 };
    const c: geom.Point = .{ .x = w.x0, .y = w.y0 };
    const lo = sv.toHost(doc.state.model.posOf(sv), c, c);
    const hi = sv.toHost(doc.state.model.posOf(sv), c, .{ .x = w.x1, .y = w.y1 });
    return .{ .x0 = lo.x, .y0 = lo.y, .x1 = hi.x, .y1 = hi.y };
}

/// A view's box with room above it for its name, for fitting.
pub fn withNameRoom(b: geom.Box) geom.Box {
    var r = b;
    r.y1 += 0.08 * b.height();
    return r;
}

/// What space `space` holds, in its coordinates: its panels' outlines and
/// solved content, and its views.
pub fn extentsOf(space: usize, depth: usize) geom.Box {
    var b: geom.Box = .empty;
    for (doc.state.model.panels.items, 0..) |p, pi| {
        if (doc.state.model.spaces.items.len > 0 and layout.model.refId(p.space) != app.spaceId(space)) continue;
        if (app.placedOf(.{ .panel = pi })) |pl| if (!pl.bounds.isEmpty()) {
            b = b.join(sheet_view.onSheet(.{ .panel = pi }, pl.bounds));
        };
        b = b.join(doc.state.model.faceBox(pi));
    }
    if (space < doc.state.model.spaces.items.len) if (app.placedOf(.{ .space = space })) |pl| if (!pl.bounds.isEmpty()) {
        b = b.join(pl.bounds);
    };
    if (space < doc.state.model.spaces.items.len) for (doc.state.model.spaces.items[space].images.items) |im| {
        if (doc.state.model.shownBox(im.id)) |ib| b = b.join(ib);
    };
    if (space < doc.state.model.spaces.items.len) for (doc.state.model.spaces.items[space].figure_places.items) |fp| {
        if (doc.state.model.shownBox(fp.id)) |ib| b = b.join(ib);
    };
    // Sketches drawn in the space (a sketch's own space holds its sketch
    // this way): what they draw.
    if (space < doc.state.model.spaces.items.len) for (doc.state.model.spaces.items[space].sketch_views.items, 0..) |v, i| {
        var it = sketch_session.viewPlace(space, i) orelse continue;
        // Its own space shows it as it is being drawn, not as last
        // accepted (nothing, for one never accepted).
        if (doc.state.model.isHome(space)) it.sketch = &it.item.sketch;
        const sb = sketch_on_canvas.sketchBox(it);
        b = b.join(sb orelse canvas_grids.pointBox(doc.state.model.posOf(v)));
    };
    if (depth < app.view_depth and space < doc.state.model.spaces.items.len) for (doc.state.model.spaces.items[space].views.items) |sv| {
        const src = doc.state.model.spaceIndex(refId(sv.source)) orelse continue;
        if (sv.window == null and doc.state.model.spaces.items[src].bound == null and extentsOf(src, depth + 1).isEmpty()) continue;
        b = b.join(withNameRoom(insetBox(sv.*)));
    };
    return b;
}

/// The views placed in space `host`: each its source drawn through the
/// view's scale, clipped to the view's box, on a faint ground; the selected
/// one outlined. Views in the source are drawn inside, as deep as
/// `view_depth`.
pub fn drawViews(area: dvui.Rect.Physical, host: usize, depth: usize, layer: layout.model.ObjectId) void {
    if (depth >= app.view_depth or host >= doc.state.model.spaces.items.len) return;
    const px = dvui.windowNaturalScale();
    const base = doc.state.model.spaces.items[host].baseLayer();
    for (doc.state.model.spaces.items[host].views.items, 0..) |sv, vi| {
        if ((if (doc.state.model.layerOf(host, sv.id) == .none) base else doc.state.model.layerOf(host, sv.id)) != layer) continue;
        const hb = insetBox(sv.*);
        const r = doc.state.view.rect(area, hb);
        r.fill(.square, .{ .color = .{ .color = canvas_colours.now.page.opacity(0.7) } });
        const w = insetWindow(sv.*);
        if (!w.isEmpty()) {
            const prev = doc.state.view;
            const prev_clip = dvui.clip(r);
            doc.state.view.ppm = prev.ppm * sv.scale;
            doc.state.view.cx = w.x0 + (prev.cx - doc.state.model.posOf(sv).x) / sv.scale;
            doc.state.view.cy = w.y0 + (prev.cy - doc.state.model.posOf(sv).y) / sv.scale;
            if (doc.state.model.spaceIndex(refId(sv.source))) |src| canvas_view.drawSpace(area, src, depth + 1);
            doc.state.view = prev;
            dvui.clipSet(prev_clip);
        }
        const sel = depth == 0 and switch (doc.state.context) {
            .view => |v| v.space == host and v.index == vi,
            else => false,
        };
        if (sel) {
            canvas_tracks.marchingBox(area, hb, canvas_colours.now.selected, 2 * px);
        } else {
            canvas_tracks.guideBox(area, hb, canvas_colours.now.inset.opacity(0.8), px);
        }
        if (depth > 0) continue;
        // Its name above its corner, with the scale.
        var buf: [128]u8 = undefined;
        const text = std.fmt.bufPrint(&buf, "{s} · {s}", .{ doc.state.model.nameOf(sv), scaleText(sv.scale) }) catch doc.state.model.nameOf(sv);
        const corner = doc.state.view.toPx(area, .{ .x = hb.x0, .y = hb.y1 });
        const font = words.font(.small);
        dvui.labelNoFmt(@src(), text, .{}, .{
            .id_extra = vi,
            .rect = annotationRect(area, corner, font, 320),
            .padding = .{ .x = 0, .w = 0, .y = app.annotation_pad, .h = app.annotation_pad },
            .color_text = .{ .color = if (sel) canvas_colours.now.selected else canvas_colours.now.name },
            .font = font,
        });
    }
}

/// A one-line annotation's rectangle just above canvas point `corner`
/// (physical pixels), in the canvas's own logical coordinates: as tall as
/// the font's line with its padding, so no part of the text is clipped.
pub fn annotationRect(area: dvui.Rect.Physical, corner: dvui.Point.Physical, font: dvui.Font, w: f32) dvui.Rect {
    const ns = dvui.windowNaturalScale();
    const h = font.lineHeight() + 2 * app.annotation_pad;
    return .{ .x = (corner.x - area.x) / ns, .y = (corner.y - area.y) / ns - h - 2, .w = w, .h = h };
}

/// A scale as a ratio: 1:1, 1:2 (smaller), 2:1 (larger).
fn scaleText(scale: f64) []const u8 {
    const buf = dvui.currentWindow().arena().alloc(u8, 32) catch return "";
    if (scale >= 1) return std.fmt.bufPrint(buf, "{d}:1", .{@round(scale * 100) / 100}) catch "";
    return std.fmt.bufPrint(buf, "1:{d}", .{@round(100 / scale) / 100}) catch "";
}

/// The top-most view of the shown space under `at`, if any.
pub fn viewUnder(at: geom.Point) ?app.Context {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return null;
    var hit: ?app.Context = null;
    for (doc.state.model.spaces.items[doc.shown_space].views.items, 0..) |sv, vi| {
        if (canvas_pick.contains(insetBox(sv.*), at) and canvas_layers.layerOpen(doc.shown_space, doc.state.model.layerOf(doc.shown_space, sv.id))) hit = .{ .view = .{ .space = doc.shown_space, .index = vi } };
    }
    return hit;
}

/// A view's properties: what it shows and at what scale, where it lies,
/// and the way to its source.
pub fn insetProperties(host: usize, index: usize) !void {
    const saved_group = app.pushGroup("inset");
    defer app.popGroup(saved_group);
    const sv = insetAt(host, index) orelse return;
    app.propText("Name", "{s}", .{doc.state.model.nameOf(sv)}, 1);
    const src_i = doc.state.model.spaceIndex(refId(sv.source)) orelse return;
    const src = doc.state.model.spaces.items[src_i].*;
    app.propText("Shows", "{s}", .{if (src_i == 0) "the canvas" else doc.state.model.nameOf(src)}, 2);
    const hb = insetBox(sv);
    app.propText("Place", "({d:.1}, {d:.1}) mm", .{ hb.x0, hb.y0 }, 3);
    app.propText("Size", "{d:.1} × {d:.1} mm", .{ hb.width(), hb.height() }, 4);
    var buf: [32]u8 = undefined;
    if (app.sizesProp("Scale", std.fmt.bufPrint(&buf, "{d}", .{sv.scale}) catch "", 5)) |list| if (list.len == 1) {
        app.act(.setViewScale, .{ host, index, list[0] }) catch {
            app.tell("A scale must be more than 0. ");
        };
    };
    app.propText("Reads as", "{s}", .{scaleText(sv.scale)}, 6);
    app.propText("Moves", "{s}", .{"arrow keys, 1 mm"}, 7);
    app.propText("Edits", "{s}", .{"in its source: it shows them at once"}, 8);
    app.keyButton(@src(), "show-its-source", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    app.keyButton(@src(), "remove-inset", 0, .{ .expand = .horizontal });
}

/// Buttons placing a view of space `space` in each other space it may
/// show in (one that would show itself is left out).
pub fn placeInsetButtons(space: usize) void {
    const saved_group = app.pushGroup("inset.place-in");
    defer app.popGroup(saved_group);
    var any = false;
    for (doc.state.model.spaces.items, 0..) |sp, host| {
        if (doc.state.model.viewWouldCycle(host, space)) continue;
        if (!any) {
            words.text(@src(), "Insets of it", .{}, .{ .font = dvui.Font.theme(.heading), .margin = .{ .y = 8 } });
            any = true;
        }
        var buf: [96]u8 = undefined;
        const text = if (host == 0) ui_labels.get("inset.place-in.canvas") else ui_labels.fill(&buf, ui_labels.get("inset.place-in.frame"), .{doc.state.model.nameOf(sp)});
        app.keyButtonText(@src(), text, @intCast(host), .{ .expand = .horizontal, .id_extra = host, .tag = app.uniqueTag(if (host == 0) "inset.place-in.canvas" else "inset.place-in.frame") });
    }
}

/// Places a view of `source` in `host` at 1:1, just right of what the host
/// holds, and shows it there.
pub fn placeInset(source: usize, host: usize) void {
    const e = extentsOf(host, 0);
    const at: geom.Point = if (e.isEmpty()) .{ .x = 0, .y = 0 } else .{ .x = e.x1 + 20, .y = e.y0 };
    const vi = app.act(.addView, .{ host, source, at, 1 }) catch {
        app.tell("That inset would show itself. ");
        return;
    };
    doc.shown_space = host;
    doc.state.context = .{ .view = .{ .space = host, .index = vi } };
    doc.state.view.fit = app.contentExtents();
    app.tell("Placed an inset: edits to its source show in it at once. ");
}

/// Moves the selected view 1 mm the way an arrow points.
pub fn moveInsetKey(code: dvui.enums.Key) bool {
    const v = switch (doc.state.context) {
        .view => |v| v,
        else => return false,
    };
    const sv = insetAt(v.space, v.index) orelse return false;
    const d: geom.Point = switch (code) {
        .up => .{ .x = 0, .y = canvas_events.nudge_mm },
        .down => .{ .x = 0, .y = -canvas_events.nudge_mm },
        .left => .{ .x = -canvas_events.nudge_mm, .y = 0 },
        .right => .{ .x = canvas_events.nudge_mm, .y = 0 },
        else => return false,
    };
    app.actM(app.mergeKey(.{ "moveViewKey", doc.state.context }), .moveView, .{ v.space, v.index, .{ .x = doc.state.model.posOf(sv).x + d.x, .y = doc.state.model.posOf(sv).y + d.y } }) catch return false;
    return true;
}

/// This operation's buttons (each an action's effect on the context).
pub const handlers = [_]app.ButtonHandler{
    // A view of another space.
    app.handler("inset.show-its-source", struct {
        fn f(_: i32) void {
            const v = switch (doc.state.context) {
                .view => |v| v,
                else => return,
            };
            const sv = insetAt(v.space, v.index) orelse return;
            const src_i = doc.state.model.spaceIndex(refId(sv.source)) orelse return;
            doc.shown_space = src_i;
            doc.state.context = .{ .space = src_i };
            doc.state.view.fit = app.contentExtents();
        }
    }.f),
    app.handler("inset.remove-inset", struct {
        fn f(_: i32) void {
            const v = switch (doc.state.context) {
                .view => |v| v,
                else => return,
            };
            app.actV(.removeView, .{ v.space, v.index });
            doc.state.context = .{ .space = v.space };
        }
    }.f),
};
