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
const app = @import("../main.zig");

/// What the Transform tool's drag changes (M cycles).
const XfMode = enum { rotate, skew, scale };

pub var xf_mode: XfMode = .rotate;

/// The Transform tool's drag: where it started, the transform then, and
/// the object's origin on the sheet and its own frame's linear part
/// (its rotation, for skewing and scaling along its own axes).
pub var xf_drag: ?struct { start: geom.Point, xf: geom.Transform, pivot: geom.Point, local: geom.Affine, start_px: dvui.Point.Physical = .{}, moved: bool = false } = null;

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
    dvui.Path.stroke(.{ .points = &ring }, .{ .thickness = 1.5 * ns, .color = .{ .color = app.colors.select } });
    const k: f32 = 10 * ns;
    dvui.Path.stroke(.{ .points = &.{ .{ .x = c.x - k, .y = c.y }, .{ .x = c.x + k, .y = c.y } } }, .{ .thickness = 1 * ns, .color = .{ .color = app.colors.select } });
    dvui.Path.stroke(.{ .points = &.{ .{ .x = c.x, .y = c.y - k }, .{ .x = c.x, .y = c.y + k } } }, .{ .thickness = 1 * ns, .color = .{ .color = app.colors.select } });
}

/// A click of the Transform tool without a drag, at `at` (the sheet, mm):
/// chooses the point the object turns about. In a sketch, the sketch's
/// point under the pointer (none: nothing changes); for line art, the
/// place clicked.
pub fn xfChoosePivot(at: geom.Point) void {
    if (sketch_session.skItem()) |it| {
        const obj = app.skSelectedObject(it) orelse return;
        const t = sketch_pick.skTarget() orelse return;
        switch (t.pick) {
            .point => |r| if (sketch_session.skEdit(.{ .object_pivot = .{ .object = obj, .point = r } }) != null) app.tell("Turns about the point clicked (Pivot at center in Properties goes back). "),
            else => {},
        }
        return;
    }
    switch (doc.state.context) {
        .art => |l| {
            const pa = doc.state.model.panels.items[l.panel].art.items[l.index];
            const o = app.panelOrigin(l.panel);
            const inv = pa.matrix().inverse() orelse return;
            const q = inv.apply(.{ .x = at.x - o.x, .y = at.y - o.y });
            app.act(.setArtPivot, .{ l.panel, l.index, @as(?geom.Point, q) }) catch return;
            app.tell("Turns about the point clicked (Pivot at center in Properties goes back). ");
        },
        .region => |r| {
            const reg = doc.state.model.regionsIn(r.parent)[r.region];
            const po = app.parentOrigin(r.parent);
            var q: geom.Point = .{ .x = at.x - po.x, .y = at.y - po.y };
            if (reg.matrix(doc.state.model.posOf(reg))) |mx| q = (mx.inverse() orelse return).apply(q);
            app.act(.setRegionPivot, .{ r.parent, r.region, @as(?geom.Point, .{ .x = q.x - doc.state.model.posOf(reg).x, .y = q.y - doc.state.model.posOf(reg).y }) }) catch return;
            app.tell("Turns about the point clicked (Pivot at center in Properties goes back). ");
        },
        else => {},
    }
}

/// The chosen object's transform and its origin on the sheet, if it is
/// one that has a transform.
pub fn xfTarget() ?struct { xf: geom.Transform, pivot: geom.Point, local: geom.Affine } {
    // In the sketch editor: the object chosen there.
    if (sketch_session.skItem()) |it| {
        const obj = app.skSelectedObject(it) orelse return null;
        const g = it.sketch.groups.get(obj) catch return null;
        const lp = skl.library.pivotOf(it.sketch, dvui.currentWindow().arena(), obj) catch return null;
        const p = it.sketch.groups.matrix(obj).apply(lp);
        return .{ .xf = g.xf, .pivot = .{ .x = p.x + it.at.x, .y = p.y + it.at.y }, .local = (geom.Transform{ .rotate = g.xf.rotate }).linear() };
    }
    switch (doc.state.context) {
        .art => |l| {
            if (l.panel >= doc.state.model.panels.items.len) return null;
            const list = doc.state.model.panels.items[l.panel].art.items;
            if (l.index >= list.len) return null;
            const pa = list[l.index];
            const lb = pa.localBox();
            if (lb.isEmpty()) return null;
            const o = app.panelOrigin(l.panel);
            const p = pa.matrix().apply(pa.pivotLocal());
            return .{ .xf = pa.xf, .pivot = .{ .x = p.x + o.x, .y = p.y + o.y }, .local = (geom.Transform{ .rotate = pa.xf.rotate }).linear() };
        },
        .region => |r| {
            const regs = doc.state.model.regionsIn(r.parent);
            if (r.region >= regs.len) return null;
            const reg = regs[r.region];
            const po = app.parentOrigin(r.parent);
            const pv = reg.pivotAt(doc.state.model.posOf(reg));
            const p = if (reg.matrix(doc.state.model.posOf(reg))) |mx| mx.apply(pv) else pv;
            return .{ .xf = reg.xf, .pivot = .{ .x = p.x + po.x, .y = p.y + po.y }, .local = (geom.Transform{ .rotate = reg.xf.rotate + std.math.degreesToRadians(reg.turn) }).linear() };
        },
        else => return null,
    }
}

/// Sets the chosen object's transform (one step per drag).
fn setXfTarget(xf: geom.Transform) void {
    if (sketch_session.skItem()) |it| {
        const obj = app.skSelectedObject(it) orelse return;
        const saved = sketch_make.sk_edit_merge;
        sketch_make.sk_edit_merge = app.mergeKey(.{ "xfDrag", it.item.id, obj });
        defer sketch_make.sk_edit_merge = saved;
        _ = sketch_session.skEdit(.{ .object_transform = .{ .object = obj, .xf = xf } });
        return;
    }
    switch (doc.state.context) {
        .art => |l| {
            const id = doc.state.model.panels.items[l.panel].art.items[l.index].id;
            app.actM(app.mergeKey(.{ "xfDrag", id }), .setArtTransform, .{ l.panel, l.index, xf }) catch {};
        },
        .region => |r| app.actM(app.mergeKey(.{ "xfDrag", doc.state.model.regionsIn(r.parent)[r.region].id }), .setRegionTransform, .{ r.parent, r.region, xf }) catch {},
        else => {},
    }
}

/// The Transform tool's drag at `at`: a turn by the angle swept about the
/// origin (Shift: to 15°), a skew along the object's own x by how far the
/// pointer went across, or a scale by how far out it went along each of
/// its axes (Shift: both alike).
pub fn xfDragTo(at: geom.Point, shift: bool, px: dvui.Point.Physical) void {
    if (xf_drag) |*dd| if (!dd.moved) {
        // A few pixels before it counts as a drag (less: a click, which
        // chooses the pivot).
        const dx = px.x - dd.start_px.x;
        const dy = px.y - dd.start_px.y;
        if (dx * dx + dy * dy < 16 * dvui.windowNaturalScale() * dvui.windowNaturalScale()) return;
        dd.moved = true;
    };
    const d = xf_drag orelse return;
    var xf = d.xf;
    const v0: geom.Point = .{ .x = d.start.x - d.pivot.x, .y = d.start.y - d.pivot.y };
    const v1: geom.Point = .{ .x = at.x - d.pivot.x, .y = at.y - d.pivot.y };
    // Into the object's own axes (its rotation undone).
    const inv = d.local.inverse() orelse return;
    const l0 = inv.apply(v0);
    const l1 = inv.apply(v1);
    const step = 15.0 * std.math.pi / 180.0;
    switch (xf_mode) {
        .rotate => {
            if (std.math.hypot(v0.x, v0.y) < 1e-6 or std.math.hypot(v1.x, v1.y) < 1e-6) return;
            xf.rotate = d.xf.rotate + std.math.atan2(v1.y, v1.x) - std.math.atan2(v0.y, v0.x);
            if (shift) xf.rotate = @round(xf.rotate / step) * step;
            // Kept within a turn either way.
            xf.rotate = std.math.atan2(@sin(xf.rotate), @cos(xf.rotate));
        },
        .skew => {
            if (@abs(l0.y) < 1e-3) return;
            const t = @tan(d.xf.skew_x) + (l1.x - l0.x) / l0.y;
            xf.skew_x = std.math.atan(t);
            if (shift) xf.skew_x = @round(xf.skew_x / (step / 3.0)) * (step / 3.0);
        },
        .scale => {
            if (shift) {
                const r0 = std.math.hypot(l0.x, l0.y);
                if (r0 < 1e-3) return;
                const k = std.math.hypot(l1.x, l1.y) / r0;
                xf.scale_x = d.xf.scale_x * k;
                xf.scale_y = d.xf.scale_y * k;
            } else {
                if (@abs(l0.x) > 1e-3) xf.scale_x = d.xf.scale_x * l1.x / l0.x;
                if (@abs(l0.y) > 1e-3) xf.scale_y = d.xf.scale_y * l1.y / l0.y;
            }
            if (@abs(xf.scale_x) < 1e-3 or @abs(xf.scale_y) < 1e-3) return;
        },
    }
    if (xf.valid()) setXfTarget(xf);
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
        if (accepted.unitNumberField(@src(), f.v.* * deg, -f.lim, f.lim, .deg, .{ .expand = .horizontal, .id_extra = n + k })) |v| {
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
