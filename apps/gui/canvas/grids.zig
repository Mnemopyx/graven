const std = @import("std");
const title_bar = @import("../title_bar.zig");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const guides = @import("../guide.zig");
const keymap = @import("../keymap.zig");
const kact = keymap.act;
const kmode = keymap.mode;
const accepted = @import("../fields.zig");
const sheet_view = @import("../sheet/root.zig");
const manufacture_view = @import("../manufacture_view.zig");
const style_props = @import("../style_props.zig");
const doc = @import("../doc.zig");
const geom = layout.geom;
const Boundary = geom.path.Path;
const Parent = layout.model.Parent;
const canvas_dims = @import("dims.zig");
const canvas_select = @import("select.zig");
const app = @import("../main.zig");
const canvas_colours = @import("colours.zig");
const sketch_colours = @import("../sketch/colours.zig");
const canvas_tracks = @import("tracks.zig");
const flow_view = @import("../flow/root.zig");
const sketch_draw = @import("../sketch/draw.zig");
const sketch_pick = @import("../sketch/pick.zig");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const glyphic = @import("graven_glyphic");
const text_sample = @import("../text_sample.zig");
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
const digraphs = @import("../digraphs.zig");
const bg_grid = @import("../grid.zig");
const glyphs = @import("../glyphs.zig");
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
const eq_edit = @import("../eq_edit.zig");
const browser_pane = @import("../browser_pane.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const canvas_pointer = @import("pointer.zig");
const sketch_session = @import("../sketch/session.zig");
const sketch_ribbon = @import("../sketch/ribbon.zig");
const sketch_tools = @import("../sketch/tools.zig");
const part_design = @import("../view3d/part_design.zig");
const refs3d = @import("../refs3d.zig");
const figure_props = @import("../figure_props.zig");
const tile_sketch = @import("../tile_sketch.zig");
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
const Model = layout.Model;
const TileId = layout.TileId;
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
const canvas_panels = @import("panels.zig");
const canvas_transform = @import("transform.zig");
const canvas_paint = @import("paint.zig");
const canvas_layers = @import("layers.zig");
const canvas_insets = @import("insets.zig");
const canvas_events = @import("events.zig");
const canvas_levels = @import("levels.zig");
const canvas_pick = @import("pick.zig");

// Grids ---------------------------------------------------------------------
//
// A grid's points are where its construction lines cross; instances of its
// stamps (a prototype as a part, a hole or a legend, at a size and offset)
// are tiles bound to the points. Changing the grid's counts, spacing or
// stretch moves them all; on a part whose grid follows another, too.

/// From the pointer to a ruler's near edge, logical pixels.
pub const ruler_gap = 36;

/// What becomes of instances on points a grid no longer has.
var grid_dropped: layout.model.Model.Dropped = .leave;

/// A grid's construction lines on panel `pi`: faint, through its points,
/// reaching half a step past the outer ones; the context grid's stronger.
pub fn drawGrids(area: dvui.Rect.Physical, pi: Parent) void {
    const px = dvui.windowNaturalScale();
    for (doc.state.model.gridsIn(pi), 0..) |grid, gi| {
        const sel = switch (doc.state.context) {
            .grid => |g| g.parent.eql(pi) and g.index == gi,
            else => false,
        };
        // An array with construction of its own (in no sketch): its
        // lines and points, drawn as construction where it is placed.
        if (grid.construction) |*c| {
            drawArrayConstruction(area, pi, c, grid.at, sel);
            continue;
        }
        // An array's borders are its sketch's geometry, drawn as the
        // sketch.
        if (grid.array != null or grid.object != null) continue;
        const sh = doc.state.model.gridShape(pi, gi);
        const colour = if (sel) canvas_colours.now.selected.opacity(0.35) else canvas_colours.now.panel_grid.opacity(0.15);
        const cols: f64 = @floatFromInt(sh.cols);
        const rows: f64 = @floatFromInt(sh.rows);
        // Its cells: the borders halfway between points, the outer ones
        // half a step past the last points; stronger than the lines
        // through the points (an array reads as its cells).
        const cell = if (sel) canvas_colours.now.selected.opacity(0.75) else canvas_colours.now.panel_grid.opacity(0.4);
        for (0..sh.cols + 1) |c| {
            const cf: f64 = @as(f64, @floatFromInt(c)) - 0.5;
            gridLine(area, pi, gi, cf, -0.5, cf, rows - 0.5, cell, px);
        }
        for (0..sh.rows + 1) |r| {
            const rf: f64 = @as(f64, @floatFromInt(r)) - 0.5;
            gridLine(area, pi, gi, -0.5, rf, cols - 0.5, rf, cell, px);
        }
        for (0..sh.cols) |c| {
            const cf: f64 = @floatFromInt(c);
            gridLine(area, pi, gi, cf, -0.5, cf, rows - 0.5, colour, px);
        }
        for (0..sh.rows) |r| {
            const rf: f64 = @floatFromInt(r);
            gridLine(area, pi, gi, -0.5, rf, cols - 0.5, rf, colour, px);
        }
    }
}

/// An array's own construction geometry (sketch `s`, its origin at `at`
/// in parent `pi`'s frame): its curves as thin construction lines, its
/// points as dots; in the selection's colour when chosen.
fn drawArrayConstruction(area: dvui.Rect.Physical, pi: Parent, s: *const skl.Sketch, at: geom.Point, sel: bool) void {
    const px = dvui.windowNaturalScale();
    const a = dvui.currentWindow().arena();
    const colour = if (sel) canvas_colours.now.selected.opacity(0.85) else canvas_colours.now.panel_grid.opacity(0.55);
    const toPx = struct {
        fn f(ar: dvui.Rect.Physical, p0: Parent, o: geom.Point, p: geom.Point) dvui.Point.Physical {
            const b = sheet_view.onSheet(p0, pointBox(.{ .x = o.x + p.x, .y = o.y + p.y }));
            return doc.state.view.toPx(ar, .{ .x = b.x0, .y = b.y0 });
        }
    }.f;
    for (s.geometry.items) |g| {
        if (g.removed) continue;
        switch (g.kind) {
            .point => |p| if (sel) sketch_draw.skDot(toPx(area, pi, at, sketch_pick.skVal(s, p)), 2 * px, colour),
            .segment, .circle, .arc, .ellipse, .bezier, .polar_grid, .tessellation => {
                var segs: std.ArrayList(geom.Segment) = .empty;
                s.appendSegments(a, g, &segs) catch return;
                for (segs.items) |seg| {
                    var pts: std.ArrayList(geom.Point) = .empty;
                    pts.append(a, seg.start()) catch return;
                    app.flatten(a, &pts, seg, 0.5 / doc.state.view.ppm) catch return;
                    const phys = a.alloc(dvui.Point.Physical, pts.items.len) catch return;
                    for (pts.items, phys) |p, *o| o.* = toPx(area, pi, at, p);
                    dvui.Path.stroke(.{ .points = phys }, .{ .thickness = px, .color = .{ .color = colour } });
                }
            },
            else => {},
        }
    }
}

/// A line of grid `gi` from point (`c0`, `r0`) to (`c1`, `r1`) (fractions
/// allowed): straight on a Cartesian grid; on a polar one an arc or a ray,
/// drawn in short pieces.
fn gridLine(area: dvui.Rect.Physical, pi: Parent, gi: usize, c0: f64, r0: f64, c1: f64, r1: f64, colour: dvui.Color, px: f32) void {
    const n: usize = if (doc.state.model.gridShape(pi, gi).polar != null) 64 else 1;
    var prev = sheet_view.onSheet(pi, pointBox(doc.state.model.gridPoint(pi, gi, c0, r0)));
    for (1..n + 1) |k| {
        const t = @as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(n));
        const q = sheet_view.onSheet(pi, pointBox(doc.state.model.gridPoint(pi, gi, c0 + (c1 - c0) * t, r0 + (r1 - r0) * t)));
        strokeLine(area, .{ .x = prev.x0, .y = prev.y0 }, .{ .x = q.x0, .y = q.y0 }, colour, px);
        prev = q;
    }
}

pub fn pointBox(p: geom.Point) geom.Box {
    return .{ .x0 = p.x, .x1 = p.x, .y0 = p.y, .y1 = p.y };
}

/// A straight line between two sheet points.
pub fn strokeLine(area: dvui.Rect.Physical, a: geom.Point, b: geom.Point, colour: dvui.Color, px: f32) void {
    const pts = [_]dvui.Point.Physical{ doc.state.view.toPx(area, a), doc.state.view.toPx(area, b) };
    dvui.Path.stroke(.{ .points = &pts }, .{ .thickness = px, .color = .{ .color = colour } });
}

/// A number property row; returns the new value when it was changed.
pub fn numberProp(name: []const u8, value: f64, min: f64, max: f64, n: usize) ?f64 {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
    defer row.deinit();
    app.propName(name);
    return accepted.numberField(@src(), f64, value, min, max, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
}

/// A labelled field for `value`: a measurement kept with its unit
/// (`fields.measureField`: its number and a unit pop-up; `min` and `max`
/// in mm or degrees), or a plain number (`numberProp`).
pub fn measureProp(name: []const u8, value: anytype, min: f64, max: f64, n: usize) ?@TypeOf(value) {
    const T = @TypeOf(value);
    if (comptime !accepted.isMeasure(T)) return numberProp(name, value, min, max, n);
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
    defer row.deinit();
    app.propName(name);
    return accepted.measureField(@src(), T, value, min, max, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
}

/// A panel's grids, each opened by its name, and Add grid.
pub fn panelGrids(pi: usize) !void {
    const saved_group = app.pushGroup("panel.grids");
    defer app.popGroup(saved_group);
    const panel = doc.state.model.panels.items[pi].*;
    app.heading("Grids", .{}, 300);
    for (panel.grids.items, 0..) |g, gi| {
        app.keyButtonText(@src(), doc.state.model.nameOf(g), @intCast(gi), .{ .expand = .horizontal, .id_extra = 301 + gi, .tag = app.listTag("panel.grids", doc.state.model.nameOf(g)) });
    }
    app.keyButton(@src(), "add-grid", 0, .{ .expand = .horizontal, .id_extra = 299 });
}

/// A grid: its shape (counts, spacing, stretch), where it starts, what it
/// follows, and its stamps.
/// A stamp's shape: its prototype's, a ready-made sketch (made in the
/// document's sketches when first chosen), or one of the document's
/// sketches; and the sketch's parameters other than its size, for this
/// stamp.
fn stampShape(pi: Parent, gi: usize, si: usize, st: layout.model.Stamp, n: usize) !void {
    const Shape = layout.model.ShapeSketch;
    const kinds = std.enums.values(Shape);
    const ready = [_][]const u8{ "Circle", "Rectangle", "Rounded rectangle", "Slot", "Hexagon" };
    const ar = dvui.currentWindow().arena();
    const sketches = doc.state.model.sketches.items;
    var names: std.ArrayList([]const u8) = .empty;
    // What each entry after the ready-made ones is: a sketch's index.
    var others: std.ArrayList(usize) = .empty;
    try names.append(ar, "The prototype's");
    for (ready) |r| try names.append(ar, r);
    for (sketches, 0..) |item, i| if (item.shape == null) {
        try names.append(ar, try std.fmt.allocPrint(ar, "Sketch: {s}", .{doc.state.model.nameOf(item)}));
        try others.append(ar, i);
    };
    var choice: usize = 0;
    const cur = if (st.sketch.obj() != null) doc.state.model.sketchIndex(layout.model.refId(st.sketch)) else null;
    if (cur) |ci| {
        if (sketches[ci].shape) |k| choice = 1 + @backingInt(k) else for (others.items, 0..) |o, k| {
            if (o == ci) choice = 1 + ready.len + k;
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n });
        defer row.deinit();
        app.propName("Shape");
        if (app.tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = n })) {
            var next = st;
            next.sketch = if (choice == 0) .{} else if (choice <= ready.len)
                layout.space_list.refTo(layout.model.SketchItem, doc.state.model.sketches.items[try app.act(.addShapeSketch, .{kinds[choice - 1]})])
            else
                layout.space_list.refTo(layout.model.SketchItem, sketches[others.items[choice - 1 - ready.len]]);
            app.act(.setStamp, .{ pi, gi, si, next }) catch {
                app.tell("That shape cannot be used. ");
            };
            return;
        }
    }
    const ci = cur orelse return;
    // Its parameters other than the size: the stamp's value, else the
    // sketch's.
    const sk = &doc.state.model.sketches.items[ci].sketch;
    for (sk.params.items, 0..) |p, k| {
        if (std.mem.eql(u8, p.name, "w") or std.mem.eql(u8, p.name, "h")) continue;
        var value = sk.paramValue(p.name) catch 0;
        for (st.params) |sp| if (std.mem.eql(u8, sp.name, p.name)) {
            value = sp.value;
        };
        const label = try std.fmt.allocPrint(ar, "{s}, mm", .{p.name});
        if (numberProp(label, value, -1000, 1000, n + 1 + k)) |v| {
            var params: std.ArrayList(layout.model.TileParam) = .empty;
            for (st.params) |sp| if (!std.mem.eql(u8, sp.name, p.name)) try params.append(ar, sp);
            try params.append(ar, .{ .name = p.name, .value = v });
            var next = st;
            next.params = params.items;
            app.actM(app.mergeKey(.{ "stampparam", pi, gi, si, k }), .setStamp, .{ pi, gi, si, next }) catch {
                app.tell("That value cannot be used. ");
            };
        }
    }
}

pub fn gridProperties(pi: Parent, gi: usize) !void {
    const saved_group = app.pushGroup("grid");
    defer app.popGroup(saved_group);
    const g = doc.state.model.gridsIn(pi)[gi];
    var sh = doc.state.model.gridShape(pi, gi);
    app.propValue("Name", g.default_name, "{s}", .{doc.state.model.nameOf(g)}, 1);
    app.propText("On", "{s}", .{doc.state.model.parentName(pi)}, 2);
    // An array: its sketch, where its borders and captions are edited.
    if (g.sketch.obj() != null) app.keyButton(@src(), "edit-its-sketch", 0, .{ .expand = .horizontal, .id_extra = 7 });
    // Its keys' legends as a sheet (theirs and those beside them).
    if (g.instances.items.len > 0) app.keyButton(@src(), "make-a-legend-sheet", 0, .{ .expand = .horizontal, .id_extra = 6 });
    if (doc.state.model.findGrid(layout.model.refId(g.link))) |src| {
        const sg = doc.state.model.gridsIn(src.parent)[src.index];
        app.propText("Follows", "{s} on {s}", .{ doc.state.model.nameOf(sg), doc.state.model.parentName(src.parent) }, 3);
        app.keyButton(@src(), "show-the-grid-it-follows", 0, .{ .expand = .horizontal, .id_extra = 4 });
        app.propText("", "Changing its shape here stops it following.", .{}, 5);
    } else {
        var followers: usize = 0;
        for (0..doc.state.model.parentCount()) |k| for (doc.state.model.gridsIn(doc.state.model.parentAt(k))) |o| {
            if (layout.model.refId(o.link) == g.id) followers += 1;
        };
        if (followers > 0) app.propText("Followed by", "{d} grids", .{followers}, 3);
    }
    app.heading("Points", .{}, 10);
    if (sh.fill) {
        // A grid fill's points are its tessellation's corners: set there.
        const ns = doc.state.model.gridNodes(dvui.currentWindow().arena(), pi, gi) catch &.{};
        app.propText("Points", "{d}: its tiles' corners inside the fill", .{ns.len}, 11);
        app.propText("Apart", "{d:.3} mm", .{sh.stepX()}, 12);
        app.propText("", "Its spacing, turn, offset and margin are the tessellation's, in the sketch.", .{}, 13);
    } else {
        var changed = false;
        const polar = sh.polar != null;
        if (numberProp(if (polar) "Around" else "Columns", @floatFromInt(sh.cols), 1, 200, 11)) |v| {
            sh.cols = @intFromFloat(@round(v));
            changed = true;
        }
        if (numberProp(if (polar) "Rings" else "Rows", @floatFromInt(sh.rows), 1, 200, 12)) |v| {
            sh.rows = @intFromFloat(@round(v));
            changed = true;
        }
        if (sh.polar) |*pol| {
            if (measureProp("Angle between, °", pol.step orelse layout.model.measure.deg(sh.pitch_x.v), 0.1, 1000, 13)) |v| {
                pol.step = v;
                changed = true;
            }
        } else if (measureProp("Spacing across, mm", sh.pitch_x, 0.1, 1000, 13)) |v| {
            sh.pitch_x = v;
            changed = true;
        }
        if (measureProp(if (polar) "Ring spacing, mm" else "Spacing down, mm", sh.pitch_y, 0.1, 1000, 14)) |v| {
            sh.pitch_y = v;
            changed = true;
        }
        if (sh.polar) |*pol| {
            if (measureProp("First ring radius, mm", pol.radius, 0, 10000, 31)) |v| {
                pol.radius = v;
                changed = true;
            }
            if (measureProp("Start angle, °", pol.start, -360, 360, 32)) |v| {
                pol.start = v;
                changed = true;
            }
        }
        if (numberProp("Stretch across", sh.stretch_x, 0.01, 100, 15)) |v| {
            sh.stretch_x = v;
            changed = true;
        }
        if (numberProp("Stretch down", sh.stretch_y, 0.01, 100, 16)) |v| {
            sh.stretch_y = v;
            changed = true;
        }
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 17 });
            defer row.deinit();
            app.propName("Points removed");
            const names = [_][]const u8{ "remove what is on them", "leave it in place" };
            var choice: usize = if (grid_dropped == .remove) 0 else 1;
            if (app.tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 17 })) grid_dropped = if (choice == 0) .remove else .leave;
        }
        if (changed) app.actM(app.mergeKey(.{ "grid", pi, gi }), .setGridShape, .{ pi, gi, sh, grid_dropped }) catch {
            app.tell("That shape cannot be used. ");
        };
        const go = doc.state.model.gridOrigin(pi, gi);
        if (numberProp("First point across, mm", go.x, -10000, 10000, 18)) |v| try app.actM(app.mergeKey(.{ "gridat", pi, gi }), .moveGrid, .{ pi, gi, geom.Point{ .x = v, .y = go.y } });
        if (numberProp("First point up, mm", go.y, -10000, 10000, 19)) |v| try app.actM(app.mergeKey(.{ "gridat", pi, gi }), .moveGrid, .{ pi, gi, geom.Point{ .x = go.x, .y = v } });
    }

    // Its stamps.
    const lifo = dvui.currentWindow().lifo();
    const proto_names = try lifo.alloc([]const u8, doc.state.model.prototypes.items.len);
    defer lifo.free(proto_names);
    for (doc.state.model.prototypes.items, proto_names) |p, *nm| nm.* = doc.state.model.nameOf(p);
    const stamps = doc.state.model.gridsIn(pi)[gi].stamps.items;
    for (stamps, 0..) |st, si| {
        const n = 100 + si * 20;
        app.headingAs(app.scopeId("grid.stamp", st.name), "Stamp: {s}", .{st.name}, n);
        var next = st.*;
        var st_changed = false;
        var used: usize = 0;
        for (g.instances.items) |inst| {
            if (layout.model.refId(inst.stamp) == st.id) used += 1;
        }
        app.propText("Instances", "{d}", .{used}, n + 1);
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 2 });
            defer row.deinit();
            app.propName("Made as");
            const roles = [_][]const u8{ "part", "hole (cut through)", "legend (labels only)" };
            var choice: usize = @backingInt(st.role);
            if (app.tdropdown(@src(), &roles, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = n + 2 })) {
                next.role = @fromBackingInt(@intCast(choice));
                st_changed = true;
            }
        }
        if (proto_names.len > 0) {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 3 });
            defer row.deinit();
            app.propName("Prototype");
            var choice: usize = app.protoPos(layout.model.refId(st.prototype));
            if (app.tdropdown(@src(), proto_names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = n + 3 })) {
                next.prototype = layout.space_list.refTo(layout.model.TilePrototype, doc.state.model.prototypes.items[choice]);
                st_changed = true;
            }
        }
        if (st.role != .legend) try stampShape(pi, gi, si, st.*, n + 10);
        if (measureProp("Width, mm", st.w, 0.1, 1000, n + 4)) |v| {
            next.w = v;
            st_changed = true;
        }
        if (measureProp("Height, mm", st.h, 0.1, 1000, n + 5)) |v| {
            next.h = v;
            st_changed = true;
        }
        if (numberProp("Offset across, mm", st.offset.x, -1000, 1000, n + 6)) |v| {
            next.offset.x = v;
            st_changed = true;
        }
        if (numberProp("Offset up, mm", st.offset.y, -1000, 1000, n + 7)) |v| {
            next.offset.y = v;
            st_changed = true;
        }
        {
            // Turned with the grid (a polar grid's column, a fill's
            // pattern), then by its own transform about each point.
            var on = st.turn;
            if (app.tcheckbox(@src(), &on, "Turn with the grid", .{ .id_extra = n + 11 })) {
                next.turn = on;
                st_changed = true;
            }
        }
        if (canvas_transform.transformProps(st.xf, n + 12, @intCast(si), st.pivot.x != 0 or st.pivot.y != 0)) |xf| {
            next.xf = xf;
            st_changed = true;
        }
        // Its own transform's pivot, from each instance's centre.
        if (numberProp("Pivot across, mm", st.pivot.x, -1000, 1000, n + 21)) |v| {
            next.pivot.x = v;
            st_changed = true;
        }
        if (numberProp("Pivot up, mm", st.pivot.y, -1000, 1000, n + 22)) |v| {
            next.pivot.y = v;
            st_changed = true;
        }
        if (st_changed) app.actM(app.mergeKey(.{ "stamp", pi, gi, si }), .setStamp, .{ pi, gi, si, next }) catch {
            app.tell("That stamp cannot be used. ");
        };
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 8 });
            defer row.deinit();
            app.keyButton(@src(), "fill-empty-points", @intCast(si), .{ .id_extra = n + 8 });
            app.keyButton(@src(), "remove-stamp", @intCast(si), .{ .id_extra = n + 9 });
        }
    }
    app.heading("Add a stamp", .{}, 90);
    app.setGroup("grid.add-stamp", .{});
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 91 });
        defer row.deinit();
        inline for (.{ .{ "parts", layout.model.GridRole.part, 0.75, 0.75, 0.0 }, .{ "holes", layout.model.GridRole.hole, 0.85, 0.85, 0.0 }, .{ "legends", layout.model.GridRole.legend, 0.8, 0.25, 0.6 } }, 0..) |kind, k| {
            app.keyButton(@src(), kind[0], 0, .{ .id_extra = 92 + k });
        }
    }
    // A grid on another part following this one: the keys over a plate's
    // holes.
    {
        var others: std.ArrayList([]const u8) = .empty;
        var which: std.ArrayList(usize) = .empty;
        const arena = dvui.currentWindow().arena();
        for (doc.state.model.panels.items, 0..) |p, qi| {
            if (pi.eql(.{ .panel = qi })) continue;
            others.append(arena, doc.state.model.nameOf(p)) catch {};
            which.append(arena, qi) catch {};
        }
        if (others.items.len > 0) {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 96 });
            defer row.deinit();
            app.propName("Follow it on");
            var choice: usize = others.items.len;
            others.append(arena, "choose a part…") catch {};
            if (app.tdropdown(@src(), others.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 96 }) and choice < which.items.len) {
                const qi = which.items[choice];
                const ngi = try app.act(.addLinkedGrid, .{ Parent{ .panel = qi }, doc.state.model.gridOrigin(pi, gi), g.id });
                doc.state.context = .{ .grid = .{ .parent = .{ .panel = qi }, .index = ngi } };
                return;
            }
        }
    }
    // The grid's own, after its stamps.
    app.setGroup("{s}", .{app.base_group});
    app.keyButton(@src(), "remove-grid", 0, .{ .expand = .horizontal, .id_extra = 98, .margin = .{ .y = 8 } });
}

/// A tile bound to a grid: its point, how many points it spans, and
/// removing it; unbound, binding it again at the nearest point.
pub fn instanceProperties(pi: Parent, gi: usize, ii: usize) !void {
    const saved_group = app.pushGroup("instance");
    defer app.popGroup(saved_group);
    const g = doc.state.model.gridsIn(pi)[gi];
    const inst = g.instances.items[ii];
    const sh = doc.state.model.gridShape(pi, gi);
    _ = sh;
    app.next_element = "instance.grid";
    app.keyButtonText(@src(), doc.state.model.nameOf(g), 0, .{ .expand = .horizontal, .id_extra = 40 });
    if (doc.state.model.stampIndex(pi, gi, layout.model.refId(inst.stamp))) |si| app.propText("Stamp", "{s}", .{g.stamps.items[si].name}, 41);
    if (inst.loose) |c| {
        app.propText("Point", "none: left at ({d:.2}, {d:.2}) mm", .{ c.x, c.y }, 42);
        app.keyButton(@src(), "bind-to-the-nearest-point", 0, .{ .expand = .horizontal, .id_extra = 43 });
    } else {
        app.propText("Point", "column {d}, row {d}", .{ inst.col + 1, inst.row + 1 }, 42);
        if (numberProp("Spans columns", @floatFromInt(inst.cols), 1, 200, 44)) |v| app.act(.setInstanceSpan, .{ pi, gi, ii, @as(u32, @intFromFloat(@round(v))), inst.rows }) catch {
            app.tell("It would reach past the grid. ");
        };
        if (numberProp("Spans rows", @floatFromInt(inst.rows), 1, 200, 45)) |v| app.act(.setInstanceSpan, .{ pi, gi, ii, inst.cols, @as(u32, @intFromFloat(@round(v))) }) catch {
            app.tell("It would reach past the grid. ");
        };
    }
    if (doc.state.model.instanceBox(pi, gi, ii)) |b| app.propText("Box", "{d:.2} × {d:.2} mm", .{ b.width(), b.height() }, 46);
    app.keyButton(@src(), "remove-from-the-grid", 0, .{ .expand = .horizontal, .id_extra = 47 });
}

/// The canvas's axes through its origin, faint, with a mark at the origin.
/// View › Grid: graph paper behind the canvas (grid.zig).
/// How grids are drawn (a preference, kept in the settings): lines, dots
/// or pluses. Whether a canvas or frame has a grid, and its spacing, are
/// the document's (`Space.overlays`, `Space.grid_spacing`).
pub var grid_mode: bg_grid.Mode = .lines;

pub fn gridLook() bg_grid.Mode {
    return if (grid_mode == .none) .lines else grid_mode;
}

/// The grid's levels in the shown space, document units: adaptive
/// decades, or the space's own spacing (lines at it, stronger every ten).
pub fn gridLevels(lo: f64, buf: []bg_grid.Level) []bg_grid.Level {
    const unit_mm = 1 / app.docUnits().perMm();
    const px_per_unit = doc.state.view.ppm * unit_mm;
    const spacing = if (doc.shown_space < doc.state.model.spaces.items.len) doc.state.model.spaces.items[doc.shown_space].grid_spacing else 0;
    if (spacing > 0) return bg_grid.fixed(spacing / unit_mm, px_per_unit, lo, buf);
    return bg_grid.levels(px_per_unit, lo, canvas_events.gridScale(), buf);
}

/// One rectangle of the grid, device pixels, and its colour.
const GridQuad = struct { r: dvui.Rect.Physical, col: dvui.Color.PMA };

/// How strongly its major lines are laid on; minor ones fade from it.
fn majorStrength() f32 {
    return if (canvas_theme.glows()) 0.4 else 0.26;
}

fn gridInk() dvui.Color {
    return if (canvas_theme.in_sketch) sketch_colours.now.grid else canvas_colours.now.grid;
}

/// The background grid across `area`, under everything drawn on it: in the
/// document's units, each line one device pixel wide on the pixel grid
/// (or a dot at each crossing), all of it in a few batched draws.
pub fn drawGrid(area: dvui.Rect.Physical) void {
    if (!(doc.state.view.ppm > 0)) return;
    const look = gridLook();
    const unit_mm = 1 / app.docUnits().perMm();
    const lo = if (look == .lines) bg_grid.fade_lo else bg_grid.dots_lo;
    var buf: [8]bg_grid.Level = undefined;
    const lv = gridLevels(lo, &buf);
    if (lv.len == 0) return;
    const a = dvui.currentWindow().arena();
    var quads: std.ArrayList(GridQuad) = .empty;
    // The visible span, document units.
    const tl = doc.state.view.toMm(area, .{ .x = area.x, .y = area.y });
    const br = doc.state.view.toMm(area, .{ .x = area.x + area.w, .y = area.y + area.h });
    const x0 = tl.x / unit_mm;
    const x1 = br.x / unit_mm;
    const y0 = br.y / unit_mm;
    const y1 = tl.y / unit_mm;
    const t: f32 = @max(1, @round(dvui.windowNaturalScale()));
    const Ctx = struct {
        a: std.mem.Allocator,
        quads: *std.ArrayList(GridQuad),
        area: dvui.Rect.Physical,
        unit_mm: f64,
        t: f32,
        vertical: bool,

        fn col(s: f32) dvui.Color.PMA {
            return .fromColor(gridInk().opacity(majorStrength() * s));
        }

        fn line(c: @This(), at: f64, s: f32) void {
            const p = doc.state.view.toPx(c.area, if (c.vertical) .{ .x = at * c.unit_mm, .y = 0 } else .{ .x = 0, .y = at * c.unit_mm });
            // On the pixel grid: crisp at any pan.
            const r: dvui.Rect.Physical = if (c.vertical)
                .{ .x = @floor(p.x), .y = c.area.y, .w = c.t, .h = c.area.h }
            else
                .{ .x = c.area.x, .y = @floor(p.y), .w = c.area.w, .h = c.t };
            c.quads.append(c.a, .{ .r = r, .col = col(s) }) catch {};
        }
    };
    if (look == .lines) {
        const base: Ctx = .{ .a = a, .quads = &quads, .area = area, .unit_mm = unit_mm, .t = t, .vertical = true };
        bg_grid.lines(lv, x0, x1, base, Ctx.line);
        var h = base;
        h.vertical = false;
        bg_grid.lines(lv, y0, y1, h, Ctx.line);
    } else {
        // Dots at the crossings, each at the strength of the coarsest
        // decade both its lines are on.
        const d: f32 = @max(2, @round(2 * dvui.windowNaturalScale()));
        for (lv, 0..) |l, k| {
            if (l.strength <= 0) continue;
            // Never more dots than a screen could show (a view gone wrong).
            if (!((x1 - x0) / l.step <= bg_grid.max_lines and (y1 - y0) / l.step <= bg_grid.max_lines)) continue;
            const coarser = k + 1 < lv.len;
            var i: i64 = @intFromFloat(@ceil(x0 / l.step));
            while (@as(f64, @floatFromInt(i)) * l.step <= x1) : (i += 1) {
                var j: i64 = @intFromFloat(@ceil(y0 / l.step));
                while (@as(f64, @floatFromInt(j)) * l.step <= y1) : (j += 1) {
                    if (coarser and @mod(i, l.ratio) == 0 and @mod(j, l.ratio) == 0) continue;
                    const p = doc.state.view.toPx(area, .{ .x = @as(f64, @floatFromInt(i)) * l.step * unit_mm, .y = @as(f64, @floatFromInt(j)) * l.step * unit_mm });
                    // A dot is a few pixels where a line is a long run of them:
                    // it needs more contrast to read.
                    const dot: dvui.Color.PMA = .fromColor(gridInk().opacity(@min(0.85, 3 * majorStrength() * @sqrt(l.strength))));
                    if (look == .pluses) {
                        // A plus: two short bars a line's width, crossing.
                        const arm = 3 * d;
                        quads.append(a, .{ .r = .{ .x = @floor(p.x - arm / 2), .y = @floor(p.y), .w = arm, .h = t }, .col = dot }) catch {};
                        quads.append(a, .{ .r = .{ .x = @floor(p.x), .y = @floor(p.y - arm / 2), .w = t, .h = arm }, .col = dot }) catch {};
                    } else quads.append(a, .{ .r = .{ .x = @floor(p.x - d / 2), .y = @floor(p.y - d / 2), .w = d, .h = d }, .col = dot }) catch {};
                }
            }
        }
    }
    // Vertex indices may be 16-bit: in batches.
    const Index = dvui.Vertex.Index;
    const batch = 12000;
    const lifo = dvui.currentWindow().lifo();
    var from: usize = 0;
    while (from < quads.items.len) : (from += batch) {
        const part = quads.items[from..@min(from + batch, quads.items.len)];
        var b = dvui.Triangles.Builder.init(lifo, 4 * part.len, 6 * part.len) catch return;
        defer b.deinit(lifo);
        for (part, 0..) |q, k| {
            const r = q.r;
            b.appendVertex(.{ .pos = .{ .x = r.x, .y = r.y }, .col = q.col });
            b.appendVertex(.{ .pos = .{ .x = r.x, .y = r.y + r.h }, .col = q.col });
            b.appendVertex(.{ .pos = .{ .x = r.x + r.w, .y = r.y + r.h }, .col = q.col });
            b.appendVertex(.{ .pos = .{ .x = r.x + r.w, .y = r.y }, .col = q.col });
            const i: Index = @intCast(4 * k);
            b.appendTriangles(&.{ i, i + 1, i + 2, i, i + 2, i + 3 });
        }
        dvui.renderTriangles(b.build_unowned(), null) catch {};
    }
}

pub fn drawAxes(area: dvui.Rect.Physical) void {
    const px = dvui.windowNaturalScale();
    const o = doc.state.view.toPx(area, .{ .x = 0, .y = 0 });
    const ink = if (canvas_theme.in_sketch) sketch_colours.now.axis else canvas_colours.now.axis;
    const axis: dvui.ColorOrGradient = .{ .color = ink.opacity(0.3) };
    if (o.y >= area.y and o.y <= area.y + area.h) dvui.Path.stroke(.{ .points = &.{ .{ .x = area.x, .y = o.y }, .{ .x = area.x + area.w, .y = o.y } } }, .{ .thickness = px, .color = axis });
    if (o.x >= area.x and o.x <= area.x + area.w) dvui.Path.stroke(.{ .points = &.{ .{ .x = o.x, .y = area.y }, .{ .x = o.x, .y = area.y + area.h } } }, .{ .thickness = px, .color = axis });
    const r: f32 = 4 * px;
    const mark: dvui.ColorOrGradient = .{ .color = ink.opacity(0.7) };
    dvui.Path.stroke(.{ .points = &.{ .{ .x = o.x - r, .y = o.y }, .{ .x = o.x + r, .y = o.y } } }, .{ .thickness = 1.5 * px, .color = mark });
    dvui.Path.stroke(.{ .points = &.{ .{ .x = o.x, .y = o.y - r }, .{ .x = o.x, .y = o.y + r } } }, .{ .thickness = 1.5 * px, .color = mark });
}

// Snaps a worksheet point to the 1 mm grid the add panel tool uses. A
// panel starts on the sheet but may be drawn past its edge, flagged.
/// This operation's buttons (each an action's effect on the context).
pub const handlers = [_]app.ButtonHandler{
    // A panel's grids.
    app.handler("panel.grids.*", struct {
        fn f(arg: i32) void {
            const pi = app.contextPanel() orelse return;
            doc.state.context = .{ .grid = .{ .parent = .{ .panel = pi }, .index = @intCast(arg) } };
        }
    }.f),
    app.handler("panel.grids.add-grid", struct {
        fn f(_: i32) void {
            const pi = app.contextPanel() orelse return;
            const panel = doc.state.model.panels.items[pi].*;
            // Points 13 mm apart filling the ink area, from its top-left.
            const step: f64 = 13.0;
            const inner_w = panel.wMm() - panel.margins.mm().left - panel.margins.mm().right;
            const inner_h = panel.hMm() - panel.margins.mm().top - panel.margins.mm().bottom;
            const cols: u32 = @intFromFloat(@max(1, @floor(inner_w / step)));
            const rows: u32 = @intFromFloat(@max(1, @floor(inner_h / step)));
            const origin: geom.Point = .{ .x = panel.margins.mm().left + step / 2, .y = panel.hMm() - panel.margins.mm().top - step / 2 };
            const gi = app.act(.addGrid, .{ Parent{ .panel = pi }, origin, layout.model.GridShape{ .cols = cols, .rows = rows, .pitch_x = layout.model.measure.mm(step), .pitch_y = layout.model.measure.mm(step) } }) catch {
                app.tell("The grid could not be added. ");
                return;
            };
            doc.state.context = .{ .grid = .{ .parent = .{ .panel = pi }, .index = gi } };
        }
    }.f),
    app.handler("grid.make-a-legend-sheet", struct {
        fn f(_: i32) void {
            const g = app.contextGrid() orelse return;
            var nb: [96]u8 = undefined;
            const name = doc.state.model.freshName(&nb, .sheets, "Legends");
            if (app.act(.makeSheet, .{ name, doc.state.model.gridsIn(g.parent)[g.index].id })) |id| {
                doc.state.context = .{ .sheet = id };
                // Beside the canvas, to see its edits.
                app.openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
                app.tell("Sheet made, open beside the canvas: the keys' legends now come from it. ");
            } else |_| app.tell("The sheet was not made. ");
        }
    }.f),
    app.handler("grid.show-the-grid-it-follows", struct {
        fn f(_: i32) void {
            const g = app.contextGrid() orelse return;
            const link = layout.model.refId(doc.state.model.gridsIn(g.parent)[g.index].link);
            if (doc.state.model.findGrid(link)) |src| doc.state.context = .{ .grid = .{ .parent = src.parent, .index = src.index } };
        }
    }.f),
    app.handler("grid.stamp.*.fill-empty-points", struct {
        fn f(arg: i32) void {
            const g = app.contextGrid() orelse return;
            const made = app.act(.fillGrid, .{ g.parent, g.index, @as(usize, @intCast(arg)) }) catch 0;
            var buf: [64]u8 = undefined;
            app.tell(dvui.currentWindow().arena().dupe(u8, std.fmt.bufPrint(&buf, "{d} placed. ", .{made}) catch "") catch "");
        }
    }.f),
    app.handler("grid.stamp.*.remove-stamp", struct {
        fn f(arg: i32) void {
            const g = app.contextGrid() orelse return;
            app.act(.removeStamp, .{ g.parent, g.index, @as(usize, @intCast(arg)) }) catch {};
        }
    }.f),
    app.handler("grid.add-stamp.parts", struct {
        fn f(_: i32) void {
            app.addStampKind("Parts", .part, 0.75, 0.75, 0);
        }
    }.f),
    app.handler("grid.add-stamp.holes", struct {
        fn f(_: i32) void {
            app.addStampKind("Holes", .hole, 0.85, 0.85, 0);
        }
    }.f),
    app.handler("grid.add-stamp.legends", struct {
        fn f(_: i32) void {
            app.addStampKind("Legends", .legend, 0.8, 0.25, 0.6);
        }
    }.f),
    app.handler("grid.remove-grid", struct {
        fn f(_: i32) void {
            const g = app.contextGrid() orelse return;
            app.act(.removeGrid, .{ g.parent, g.index }) catch return;
            doc.state.context = app.parentContext(g.parent);
        }
    }.f),
    // A tile on a grid.
    app.handler("instance.grid", struct {
        fn f(_: i32) void {
            const at = app.contextInstance() orelse return;
            doc.state.context = .{ .grid = .{ .parent = at.parent, .index = at.grid } };
        }
    }.f),
    app.handler("instance.bind-to-the-nearest-point", struct {
        fn f(_: i32) void {
            const at = app.contextInstance() orelse return;
            const inst = doc.state.model.gridsIn(at.parent)[at.grid].instances.items[at.index];
            const c = inst.loose orelse return;
            const sh = doc.state.model.gridShape(at.parent, at.grid);
            if (sh.fill) {
                const n = doc.state.model.nearestGridNode(at.parent, at.grid, c, std.math.inf(f64)) orelse return app.tell("The grid fill has no points. ");
                app.act(.bindInstance, .{ at.parent, at.grid, at.index, n.col, n.row }) catch app.tell("It does not fit on the grid. ");
                return;
            }
            const o = doc.state.model.gridPoint(at.parent, at.grid, 0, 0);
            const col = @min(@as(f64, @floatFromInt(sh.cols - inst.cols)), @max(0, @round((c.x - o.x) / sh.stepX())));
            const row = @min(@as(f64, @floatFromInt(sh.rows - inst.rows)), @max(0, @round((o.y - c.y) / sh.stepY())));
            app.act(.bindInstance, .{ at.parent, at.grid, at.index, @as(u32, @intFromFloat(col)), @as(u32, @intFromFloat(row)) }) catch {
                app.tell("It does not fit on the grid. ");
            };
        }
    }.f),
    app.handler("instance.remove-from-the-grid", struct {
        fn f(_: i32) void {
            const at = app.contextInstance() orelse return;
            app.act(.removeInstance, .{ at.parent, at.grid, at.index }) catch return;
            doc.state.context = .{ .grid = .{ .parent = at.parent, .index = at.grid } };
        }
    }.f),
};
