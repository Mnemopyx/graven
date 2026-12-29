const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const tools = @import("graven_tools");
const kit = tools.canvas.transform;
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
const canvas_levels = @import("levels.zig");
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
const app = @import("../main.zig");
const canvas_colours = @import("colours.zig");

/// What the Transform tool's drag changes (M cycles).
pub var xf_mode: kit.Mode = .rotate;

/// While the Transform tool is on: the point the chosen object turns
/// about, a ring with a cross (the owner, 2026-11-29: its centre unless
/// another point is chosen; a click without a drag chooses one).
pub fn drawPivot(area: dvui.Rect.Physical) void {
    const on = if (doc.sketch_edit != null) sketch_tools.sk_xf else doc.state.tool == .transform;
    if (!on) return;
    const t = xfTarget() orelse return;
    const ns = dvui.windowNaturalScale();
    const c = doc.state.view.toPx(area, t.pivot);
    const r: f32 = 6 * ns;
    var ring: [33]dvui.Point.Physical = undefined;
    for (&ring, 0..) |*q, i| {
        const a = @as(f32, @floatFromInt(i)) / 32.0 * 2 * std.math.pi;
        q.* = .{ .x = c.x + r * @cos(a), .y = c.y + r * @sin(a) };
    }
    dvui.Path.stroke(.{ .points = &ring }, .{ .thickness = 1.5 * ns, .color = .{ .color = canvas_colours.now.selected } });
    const k: f32 = 10 * ns;
    dvui.Path.stroke(.{ .points = &.{ .{ .x = c.x - k, .y = c.y }, .{ .x = c.x + k, .y = c.y } } }, .{ .thickness = 1 * ns, .color = .{ .color = canvas_colours.now.selected } });
    dvui.Path.stroke(.{ .points = &.{ .{ .x = c.x, .y = c.y - k }, .{ .x = c.x, .y = c.y + k } } }, .{ .thickness = 1 * ns, .color = .{ .color = canvas_colours.now.selected } });
}

/// A click with the sketch's Transform: the point under the pointer is what
/// the object turns about (none there: nothing changes).
pub fn choosePivot() void {
    const obj = app.skSelectedObject(sketch_session.skItem() orelse return) orelse return;
    const t = sketch_pick.skTarget() orelse return;
    if (t.pick != .point) return;
    if (sketch_session.skEdit(.{ .object_pivot = .{ .object = obj, .point = t.pick.point } }) != null) app.tell("Turns about the point clicked (Pivot at center in Properties goes back). ");
}

/// What on the canvas the Transform tool works on: the object chosen
/// (`.none`: nothing, or something with no transform of its own).
pub fn target() ObjectId {
    const id = switch (doc.state.context) {
        .sketch => |s| if (doc.state.model.sketchView(s.space, s.index) catch null) |v| v.id else return .none,
        .tile => |t| t,
        else => |c| canvas_levels.objectOfContext(c) orelse return .none,
    };
    return if (doc.state.model.turnable(id) != null) id else .none;
}

/// Object `id`'s transform in its Properties: its fields, its pivot. All
/// kinds of object have the same.
pub fn objectProps(id: ObjectId, n: usize) void {
    const t = doc.state.model.turnable(id) orelse return;
    const own = t.own.*;
    const xf = transformProps(own.xf(), n, 0, pivotChosen(id, own)) orelse return;
    app.actM(app.mergeKey(.{ "transform", id }), .setTransform, .{ id, own.with(xf) }) catch app.tell("That transform cannot be used. ");
}

/// Whether the point it turns about is one that was chosen. A group's is
/// kept from when it was first turned: its middle then.
fn pivotChosen(id: ObjectId, own: layout.model.Own) bool {
    const p = own.pivot orelse return false;
    if (doc.state.model.group(id) == null) return true;
    const c = doc.state.model.groupMiddle(id) orelse return true;
    return @abs(p.x - c.x) > 1e-6 or @abs(p.y - c.y) > 1e-6;
}

/// The chosen object's transform, and its pivot on the sheet, if it is one
/// that has a transform.
pub fn xfTarget() ?kit.Held {
    // In the sketch editor: the object chosen there.
    const it = sketch_session.skItem() orelse return kit.of(&doc.state.model, target());
    const obj = app.skSelectedObject(it) orelse return null;
    const g = it.sketch.groups.get(obj) catch return null;
    const lp = skl.library.pivotOf(it.sketch, dvui.currentWindow().arena(), obj) catch return null;
    const p = it.sketch.groups.matrix(obj).apply(lp);
    return .{ .xf = g.xf, .pivot = .{ .x = p.x + it.at.x, .y = p.y + it.at.y }, .axes = kit.axesOf(g.xf.rotate) };
}

/// What the transform's values were opened for: the context, and the
/// sketch's object in it.
var opened: struct { context: ?app.Context = null, which: i32 = 0 } = .{};

fn shownFor(which: i32) bool {
    return opened.which == which and std.meta.eql(opened.context, @as(?app.Context, doc.state.context));
}

pub fn openValues(which: i32) void {
    opened = .{ .context = doc.state.context, .which = which };
}

/// An object's transform (the owner, 2026-11-29): rotate, skew and scale
/// about its object origin, the same fields for every kind of object. Its
/// geometry is kept as made; these numbers are all that change. Returns
/// the transform when a field changes it.
pub fn transformProps(xf: geom.Transform, n: usize, which: i32, pivot_chosen: bool) ?geom.Transform {
    const saved_group = app.pushGroup("transform");
    defer app.popGroup(saved_group);
    var out = xf;
    var changed = false;
    // Neither turned, leaned nor scaled: one line, opened by a press, until
    // something else is chosen (Mnemopyx, 2026-12-29: on trial).
    if (xf.isIdentity() and !pivot_chosen and !shownFor(which)) {
        app.keyButton(@src(), "show", which, .{ .expand = .horizontal, .margin = .{ .y = 4 }, .id_extra = n + 8 });
        return null;
    }
    const deg = 180.0 / std.math.pi;
    const angles = [_]struct { label: []const u8, v: *f64, lim: f64 }{
        .{ .label = "Rotate, °", .v = &out.rotate, .lim = 360 },
        .{ .label = "Skew X, °", .v = &out.skew_x, .lim = 89 },
        .{ .label = "Skew Y, °", .v = &out.skew_y, .lim = 89 },
    };
    for (angles, 0..) |f, k| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + k });
        defer row.deinit();
        app.propName(f.label);
        if (accepted.unitNumberField(@src(), f.v.* * deg, -f.lim, f.lim, layout.units.deg, .{ .expand = .horizontal, .id_extra = n + k })) |v| {
            f.v.* = v / deg;
            changed = true;
        }
    }
    if (canvas_grids.numberProp("Scale X", out.scale_x, -1000, 1000, n + 3)) |v| if (v != 0) {
        out.scale_x = v;
        changed = true;
    };
    if (canvas_grids.numberProp("Scale Y", out.scale_y, -1000, 1000, n + 4)) |v| if (v != 0) {
        out.scale_y = v;
        changed = true;
    };
    if (!xf.isIdentity()) app.keyButton(@src(), "reset", which, .{ .expand = .horizontal, .margin = .{ .y = 4 }, .id_extra = n + 5 });
    // The point it turns about: its centre unless one was chosen (a click
    // of the Transform tool).
    app.propText("Pivot", "{s}", .{if (pivot_chosen) "a point chosen" else i18n.text("its center")}, n + 6);
    if (pivot_chosen) app.keyButton(@src(), "pivot-centre", which, .{ .expand = .horizontal, .margin = .{ .y = 4 }, .id_extra = n + 7 });
    return if (changed) out else null;
}
