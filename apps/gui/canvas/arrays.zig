const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const glyphic = @import("graven_glyphic");
const text_sample = @import("../text_sample.zig");
const desktop = @import("../desktop.zig");
const ghost_pane = @import("../ghost.zig");
const settings_file = @import("../settings.zig");
const graven_project = @import("graven_project");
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
const links = @import("../links.zig");
const display = @import("../display.zig");
const gpu = @import("../gpu.zig");
const screen_profile = @import("../screen_profile.zig");
const canvas_theme = @import("theme.zig");
const chrome = @import("../chrome.zig");
const construction_style = @import("construction.zig");
const spark = @import("../cursor.zig");
const layouts = @import("../layouts.zig");
const docviews = @import("../views.zig");
const section3d = @import("../section3d.zig");
const ao3d = @import("../ao.zig");
const keymap = @import("../keymap.zig");
const digraphs = @import("../digraphs.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const bg_grid = @import("../grid.zig");
const reflow = @import("../reflow.zig");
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
const samples = @import("../samples.zig");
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
const sketch_make = @import("../sketch/make.zig");
const sketch_constrain = @import("../sketch/constrain.zig");
const sketch_select = @import("../sketch/select.zig");
const sketch_drag = @import("../sketch/drag.zig");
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
const canvas_insets = @import("insets.zig");
const app = @import("../main.zig");

/// Keeps the Add tracks tool's "size to" valid as prototypes and styles
/// come and go: one gone (or never chosen) becomes the document's first
/// prototype, else the default style. Called when the tool is picked and
/// when a drag is planned, so it holds with the Properties pane hidden
/// (the owner, 2026-11-22: rows could not be laid out on the canvas while
/// the pane, which alone did this, was auto-hidden).
pub fn validTracksSizeTo() void {
    const protos = doc.state.model.prototypes.items;
    switch (app.tracks_tool.size_to) {
        .prototype => |pid| if (doc.state.model.protoIndex(pid) == null) {
            // Text first (the owner, 2026-11-23): a text style chosen in
            // the Text style panel, else the default one. Tiles only when
            // a prototype is chosen in the tool's options.
            _ = protos;
            app.tracks_tool.size_to = if (doc.text_style != null and doc.state.model.styleIndex(doc.text_style.?) != null)
                .{ .style = doc.text_style }
            else
                .{ .style = null };
        },
        .style => |sid| if (sid != null and doc.state.model.styleIndex(sid.?) == null) {
            app.tracks_tool.size_to = .{ .style = null };
        },
    }
}

/// The Add tracks tool's choices, above the context's properties while it
/// is active.
pub fn tracksToolOptions() !void {
    const saved_group = app.pushGroup("tool.add-tracks");
    defer app.popGroup(saved_group);
    app.headingAs("tool.add-tracks", "{s}", .{app.tracksToolName()}, 9000);
    const protos = doc.state.model.prototypes.items;
    const styles = doc.state.model.styles.items;
    validTracksSizeTo();
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9001 });
        defer row.deinit();
        app.propName("Size to");
        // Tile prototypes, then text styles (the default one offered while
        // there is none).
        const lifo = dvui.currentWindow().lifo();
        const n_styles = @max(1, styles.len);
        const names = try lifo.alloc([]const u8, protos.len + n_styles);
        defer lifo.free(names);
        const arena = dvui.currentWindow().arena();
        for (protos, 0..) |p, i| names[i] = try std.fmt.allocPrint(arena, "Tile: {s}", .{doc.state.model.nameOf(p)});
        if (styles.len == 0) names[protos.len] = "Text: Label";
        for (styles, 0..) |st, i| names[protos.len + i] = try std.fmt.allocPrint(arena, "Text: {s}", .{doc.state.model.nameOf(st)});
        var choice: usize = switch (app.tracks_tool.size_to) {
            .prototype => |pid| app.protoPos(pid),
            .style => |sid| protos.len + (if (sid) |x| doc.state.model.styleIndex(x) orelse 0 else 0),
        };
        if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal })) {
            app.tracks_tool.size_to = if (choice < protos.len)
                .{ .prototype = protos[choice].id }
            else if (styles.len == 0) .{ .style = null } else .{ .style = styles[choice - protos.len].id };
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9002 });
        defer row.deinit();
        app.propName(if (app.tracks_tool.kind == .track) "Runs" else "Tracks");
        if (app.tracks_tool.kind == .track and app.tracks_tool.major == .row) {
            dvui.labelNoFmt(@src(), "right, the way it reads", .{}, .{ .expand = .horizontal });
        } else if (app.tracks_tool.kind == .track) {
            dvui.labelNoFmt(@src(), "down, a column: content upright, filling down it", .{}, .{ .expand = .horizontal });
        } else {
            const names = [_][]const u8{ "Rows (column of rows)", "Columns (row of columns)" };
            var choice: usize = @backingInt(app.tracks_tool.major);
            if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal })) app.tracks_tool.major = @fromBackingInt(@intCast(choice));
        }
    }
    // Text: the style template its flow starts from (the Default until
    // another is chosen). Choosing one sizes the tracks to its text style.
    if (app.tracks_tool.size_to == .style) {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9004 });
        defer row.deinit();
        app.propName("Template");
        const templates = doc.state.model.templates.items;
        const arena = dvui.currentWindow().arena();
        const names = try arena.alloc([]const u8, @max(1, templates.len));
        if (templates.len == 0) names[0] = "Default";
        var choice: usize = 0;
        for (templates, 0..) |t, k| {
            names[k] = doc.state.model.nameOf(t);
            if (t.id == app.tracks_tool.template) choice = k;
        }
        if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal }) and choice < templates.len) {
            const t = templates[choice];
            app.tracks_tool.template = t.id;
            if (doc.state.model.styleIndex(t.text) != null) app.tracks_tool.size_to = .{ .style = t.text };
        }
    }
    var buf: [96]u8 = undefined;
    switch (app.tracks_tool.size_to) {
        .prototype => |pid| if (doc.state.model.protoIndex(pid)) |pidx| {
            const p = protos[pidx];
            const along = p.smallest(app.tracks_tool.major, .along);
            const step_ = p.step(app.tracks_tool.major, .along);
            const across = p.smallest(app.tracks_tool.major, .across);
            app.propText("Snaps to", "{s}", .{std.fmt.bufPrint(&buf, "{d} u thick; {d} u long or more, in {d} u steps", .{ across, along, step_ }) catch ""}, 9003);
        },
        .style => |sid| if (styleLinePitch(sid)) |lp| {
            app.propText("Snaps to", "{s}", .{std.fmt.bufPrint(&buf, "one line ({d:.2} mm) thick; {d} mm steps along", .{ lp, app.text_track_step }) catch ""}, 9003);
        },
    }
    _ = dvui.separator(@src(), .{ .expand = .horizontal, .margin = .{ .y = 6, .h = 6 } });
}

/// A text style's baseline-to-baseline distance, mm, in the current font;
/// for no style, what the default Label style's would be (3 mm caps).
pub fn styleLinePitch(style: ?layout.model.StyleId) ?f64 {
    const labels = if (doc.state.labels) |*l| l else return null;
    if (style) |sid| {
        const st = labels.context(sid) orelse return null;
        return st.line_pitch;
    }
    if (doc.state.faces.len == 0) return null;
    const f = doc.state.faces[0];
    const ext = f.extents();
    return (ext.ascender - ext.descender) * 3 / layout.legend.capUnits(f);
}

/// Sets a track's or region's orientation, saying why when it cannot be.
pub fn setOrientationOf(pi: Parent, ri: usize, direction: f64, rotation: f64) void {
    app.actM(app.mergeKey(.{ "track orientation", pi, ri }), .setOrientation, .{ pi, ri, direction, rotation }) catch |err| {
        app.tell(if (err == error.BadJoin) "A flow's tracks all run one way: take this one out of its flow to turn it. " else "The orientation was not set. ");
    };
}

/// Removes a track or region; its flow goes on in its other tracks (the
/// last one's text kept, unplaced). Its panel becomes the context.
pub fn removeRegionOf(pi: Parent, ri: usize) void {
    app.actV(.removeRegion, .{ pi, ri });
    doc.track_cursor = null;
    doc.path_selected = null;
    doc.state.context = app.parentContext(pi);
}

/// "Row" or "Column".
pub fn trackWord(major: layout.model.Major) []const u8 {
    return if (major == .row) "Row" else "Column";
}

/// A prototype to draw tracks of: the first, made as a plain keycap when
/// there is none.
fn ensurePrototype() !void {
    if (doc.state.model.prototypes.items.len > 0) return;
    var p: layout.model.TilePrototype = .{
        .unit = 19.05,
        .body_inset = .all(0.5),
        .face_inset = .all(2),
        // In the document's first style; the default Label style only when
        // it has none (made for it, it would stay behind unused once the
        // slot is given the style meant).
        .tracks = &.{.{ .name = "top", .style = if (doc.state.model.styles.items.len > 0) doc.state.model.styles.items[0].id else try app.labelStyle(), .place = .{ .inset = .all(0.8) } }},
    };
    p.art = try layout.art.redrawKeycap(dvui.currentWindow().arena(), p, 19.05);
    _ = try app.act(.addPrototype, .{ "Key", p });
}

/// Tracks a drag from `start` to `at` (worksheet, mm) would make on the
/// context panel: the region snapped to whole tracks across, as thick as
/// the prototype's smallest tile, and along to its size step, no shorter
/// than its smallest tile; set out from `start` the way the drag went.
const TrackPlan = struct {
    parent: Parent,
    count: usize,
    length: f64,
    pitch: f64,
    major: layout.model.Major,
    /// On the worksheet, mm.
    box: geom.Box,
};

pub fn planTracks(from: geom.Point, at: geom.Point) ?TrackPlan {
    validTracksSizeTo();
    const pi: Parent = switch (doc.state.context) {
        .panel => |pi| .{ .panel = pi },
        .space => |si| .{ .space = si },
        else => return null,
    };
    // A single track runs right, a single column stands up; a region runs
    // the way the tool says.
    const major: layout.model.Major = app.tracks_tool.major;
    // The unit (mm per u), and in it: the thickness of one track, the
    // shortest length and the step along.
    var pitch: f64 = undefined;
    var along_min: f64 = undefined;
    var step_: f64 = undefined;
    var across: f64 = 1;
    switch (app.tracks_tool.size_to) {
        .prototype => |pid| {
            if (doc.state.model.protoIndex(pid) == null) return null;
            const p = doc.state.model.proto(pid).*;
            // Its own unit: a 1 u key is 19.05 mm in any track.
            pitch = p.unit orelse if (p.art) |art| art.pitch else 19.05;
            along_min = p.smallest(major, .along);
            step_ = p.step(major, .along);
            across = p.smallest(major, .across);
        },
        .style => |sid| {
            // One line thick: the unit is the style's line pitch.
            pitch = styleLinePitch(sid) orelse return null;
            step_ = app.text_track_step / pitch;
            along_min = step_;
        },
    }
    const dx = at.x - from.x;
    const dy = at.y - from.y;
    const d_along = @abs(if (major == .row) dx else dy) / pitch;
    const d_across = @abs(if (major == .row) dy else dx) / pitch;
    const length = @max(along_min, @round(d_along / step_) * step_);
    const tracks: usize = if (app.tracks_tool.kind == .track) 1 else @max(1, @as(usize, @intFromFloat(@round(d_across / across))));
    const thickness = @as(f64, @floatFromInt(tracks)) * across;
    const w = (if (major == .row) length else thickness) * pitch;
    const h = (if (major == .row) thickness else length) * pitch;
    const x0 = if (dx >= 0) from.x else from.x - w;
    const y0 = if (dy >= 0) from.y else from.y - h;
    return .{ .parent = pi, .count = tracks, .length = length, .pitch = pitch, .major = major, .box = .{ .x0 = x0, .y0 = y0, .x1 = x0 + w, .y1 = y0 + h } };
}

pub fn drawTrackPlan(area: dvui.Rect.Physical, plan: TrackPlan) void {
    const px = dvui.windowNaturalScale();
    const fits = if (plan.parent.panelIndex()) |i| layout.model.within(plan.box, doc.state.model.panels.items[i].box(doc.state.model.posOf(doc.state.model.panels.items[i]))) else true;
    const colour = if (fits) app.colors.select else app.colors.overflow;
    const r = doc.state.view.rect(area, plan.box);
    r.fill(.square, .{ .color = .{ .color = colour.opacity(0.12) } });
    r.stroke(.square, .{ .thickness = 1.5 * px, .color = .{ .color = colour } });
    // The lines between tracks.
    const n = plan.count;
    for (1..n) |i| {
        const f = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n));
        const b = plan.box;
        const a_pt: geom.Point = if (plan.major == .row) .{ .x = b.x0, .y = b.y1 - f * b.height() } else .{ .x = b.x0 + f * b.width(), .y = b.y1 };
        const b_pt: geom.Point = if (plan.major == .row) .{ .x = b.x1, .y = a_pt.y } else .{ .x = a_pt.x, .y = b.y0 };
        dvui.Path.stroke(.{ .points = &.{ doc.state.view.toPx(area, a_pt), doc.state.view.toPx(area, b_pt) } }, .{ .thickness = px, .color = .{ .color = colour.opacity(0.6) } });
    }
    var buf: [64]u8 = undefined;
    const word = if (app.tracks_tool.kind == .track) (if (plan.major == .row) "track, right" else "column, down") else if (plan.major == .row) "row" else "column";
    const plural = if (n == 1) "" else "s";
    // Text tracks in mm: a unit of one line pitch means little to anyone.
    const text = if (app.tracks_tool.size_to == .style)
        std.fmt.bufPrint(&buf, "{d} {s}{s} × {d:.1} mm", .{ n, word, plural, plan.length * plan.pitch }) catch ""
    else
        std.fmt.bufPrint(&buf, "{d} {s}{s} × {d} u", .{ n, word, plural, plan.length }) catch "";
    const corner = doc.state.view.toPx(area, .{ .x = plan.box.x0, .y = plan.box.y1 });
    const font = dvui.themeGet().font_body;
    dvui.labelNoFmt(@src(), text, .{}, .{
        // In the canvas's own coordinates, just above the region.
        .rect = canvas_insets.annotationRect(area, corner, font, 220),
        .padding = .{ .x = 4, .w = 4, .y = app.annotation_pad, .h = app.annotation_pad },
        .font = font,
        .color_text = .{ .color = colour },
        .background = true,
        .color_fill = .{ .color = dvui.themeGet().color(.window, .fill).opacity(0.85) },
    });
}

/// Makes the empty tracks a finished drag planned, makes their region the
/// context and puts the flow cursor at the start of the first, ready for
/// tiles. One use ends the tool.
/// The array being dragged out: its outline and its cells' borders.
pub fn drawArrayPlan(area: dvui.Rect.Physical, b: geom.Box) void {
    const px = dvui.windowNaturalScale();
    const r = doc.state.view.rect(area, b);
    r.fill(.square, .{ .color = .{ .color = app.colors.select.opacity(0.08) } });
    r.stroke(.square, .{ .thickness = 1.5 * px, .color = .{ .color = app.colors.select } });
    const cols: f64 = @floatFromInt(app.array_tool.cols);
    const rows: f64 = @floatFromInt(app.array_tool.rows);
    for (1..app.array_tool.cols) |c| {
        const x = b.x0 + (b.x1 - b.x0) * @as(f64, @floatFromInt(c)) / cols;
        canvas_grids.strokeLine(area, .{ .x = x, .y = b.y0 }, .{ .x = x, .y = b.y1 }, app.colors.select.opacity(0.7), px);
    }
    for (1..app.array_tool.rows) |k| {
        const y = b.y0 + (b.y1 - b.y0) * @as(f64, @floatFromInt(k)) / rows;
        canvas_grids.strokeLine(area, .{ .x = b.x0, .y = y }, .{ .x = b.x1, .y = y }, app.colors.select.opacity(0.7), px);
    }
}

/// A polar array being dragged out from its centre `c` to its outer edge
/// at `at`: its rings and the borders between its cells.
pub fn drawPolarPlan(area: dvui.Rect.Physical, c: geom.Point, at: geom.Point) void {
    const px = dvui.windowNaturalScale();
    const R = @sqrt((at.x - c.x) * (at.x - c.x) + (at.y - c.y) * (at.y - c.y));
    if (R <= 0) return;
    const n = app.array_tool.around;
    const sweep = @min(360, @max(1, app.array_tool.sweep));
    const full = sweep >= 360;
    const step = sweep / @as(f64, @floatFromInt(n));
    const first = 90 + if (full) step / 2 else sweep / 2;
    const rings: f64 = @floatFromInt(app.array_tool.rings);
    // Rings (arcs over the sweep): the outer edge, and the borders
    // between rings.
    for (1..app.array_tool.rings + 1) |k| {
        const r = R * @as(f64, @floatFromInt(k)) / rings;
        const outer = k == app.array_tool.rings;
        var prev: ?geom.Point = null;
        for (0..97) |j| {
            const a = std.math.degreesToRadians(first - sweep * @as(f64, @floatFromInt(j)) / 96);
            const q: geom.Point = .{ .x = c.x + r * @cos(a), .y = c.y + r * @sin(a) };
            if (prev) |p0| canvas_grids.strokeLine(area, p0, q, if (outer) app.colors.select else app.colors.select.opacity(0.7), if (outer) 1.5 * px else px);
            prev = q;
        }
    }
    // Radial borders.
    const lines = if (full) n else n + 1;
    for (0..lines) |i| {
        const a = std.math.degreesToRadians(first - @as(f64, @floatFromInt(i)) * step);
        canvas_grids.strokeLine(area, c, .{ .x = c.x + R * @cos(a), .y = c.y + R * @sin(a) }, app.colors.select.opacity(0.7), px);
    }
}

/// Add array, polar: its sketch (a centre point, radial borders a fixed
/// angle apart, equally spaced rings) centred at `c`, out to `at`'s
/// distance, and a grid whose points are its cells' middles (column 0
/// straight up, then clockwise).
pub fn addPolarFromDrag(c: geom.Point, at: geom.Point) void {
    defer doc.state.tool = .select;
    const parent = arrayParent() orelse return;
    const R = @sqrt((at.x - c.x) * (at.x - c.x) + (at.y - c.y) * (at.y - c.y));
    if (!(R > 0.5)) {
        app.tell("The array was too small: drag from its center out to its edge. ");
        return;
    }
    // Its first border: column 0 straight up, the sweep either side.
    const sweep = @min(360, @max(1, app.array_tool.sweep));
    const first = 90 + if (sweep >= 360) 180.0 / @as(f64, @floatFromInt(app.array_tool.around)) else sweep / 2;
    addArrayGrid(parent, c, true, app.array_tool.around, app.array_tool.rings, .{ .x = R, .y = first }, sweep);
}

/// Where a new array goes: the workspace shown, or the panel chosen.
fn arrayParent() ?Parent {
    return switch (doc.state.context) {
        .panel => |pi| .{ .panel = pi },
        .space => |si| .{ .space = si },
        else => null,
    };
}

/// An array made (its sketch and its grid), and chosen.
fn addArrayGrid(parent: Parent, at: geom.Point, polar: bool, cols: u32, rows: u32, size: geom.Point, sweep: f64) void {
    const gi = app.act(.addArray, .{ parent, at, polar, cols, rows, size, sweep }) catch {
        app.tell("The array was not added. ");
        return;
    };
    doc.state.context = .{ .grid = .{ .parent = parent, .index = gi } };
}

/// Add array: a rectangular array over box `b` (sheet mm): its sketch's
/// borders, equally spaced, and a grid whose points are its cells'
/// middles. On the workspace (canvas or frame) or the panel chosen.
pub fn addArrayFromDrag(b: geom.Box) void {
    defer doc.state.tool = .select;
    const parent = arrayParent() orelse return;
    const w = b.x1 - b.x0;
    const h = b.y1 - b.y0;
    if (!(w > 0.5 and h > 0.5)) {
        app.tell("The array was too small: drag out its area. ");
        return;
    }
    addArrayGrid(parent, .{ .x = b.x0, .y = b.y1 }, false, app.array_tool.cols, app.array_tool.rows, .{ .x = w, .y = h }, 0);
}

pub fn addTracksFromDrag(from: geom.Point, at: geom.Point) void {
    defer doc.state.tool = .select;
    const plan = planTracks(from, at) orelse return;
    const o = app.parentOrigin(plan.parent);
    // Tracks may run past the panel: flagged, to be fitted or the panel
    // resized once their tiles show what is needed.
    var name_buf: [32]u8 = undefined;
    // Generated names are identifiers, numbered within the panel (or the
    // workspace).
    const name = doc.state.model.freshName(&name_buf, doc.state.model.containerOf(plan.parent), if (app.tracks_tool.kind == .track) "Track" else if (plan.major == .row) "Column" else "Row");
    const r = app.act(.addTracks, .{ plan.parent, .{
        .name = name,
        .origin = .{ .x = plan.box.x0 - o.x, .y = plan.box.y1 - o.y },
        .major = plan.major,
        .kind = app.tracks_tool.kind,
        .prototype = switch (app.tracks_tool.size_to) {
            .prototype => |pid| pid,
            .style => null,
        },
        .style = switch (app.tracks_tool.size_to) {
            .prototype => null,
            .style => |sid| sid orelse (app.labelStyle() catch return),
        },
        .count = plan.count,
        .length = plan.length,
        .pitch = plan.pitch,
    } }) catch {
        app.tell("The tracks were not added. ");
        return;
    };
    // A text layout's new flow: the styles of the template chosen in the
    // tool's options (the Default), in the same undo step.
    if (app.tracks_tool.size_to == .style) flow_view.styleNewFlow(plan.parent, r) catch {};
    // Empty tracks, the user fills them: the cursor waits at the start.
    doc.state.context = .{ .region = .{ .parent = plan.parent, .region = r } };
    doc.track_cursor = .{ .parent = plan.parent, .region = r, .index = 0 };
}
