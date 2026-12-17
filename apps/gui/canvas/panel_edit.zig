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
const digraphs = @import("../digraphs.zig");
const bg_grid = @import("../grid.zig");
const reflow = @import("../reflow.zig");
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

// Panel editing ---------------------------------------------------------------
//
// A mode focused on one panel: the canvas shows it filling the view, and
// clicks go to its grids. A click on a point puts an instance of the
// chosen stamp there (or picks the one there); a drag across points puts
// one instance spanning them. Esc lets go of a drag or the picked
// instance, Delete removes the picked instance; the mode is left with its
// button, not a key.

pub const PanelEdit = struct {
    panel: usize,
    grid: usize = 0,
    stamp: usize = 0,
};

/// The grid point under the pointer, and where a press began.
pub const GridAt = struct { col: u32, row: u32 };

pub fn enterPanelEdit(pi: usize) void {
    doc.panel_edit = .{ .panel = pi };
    doc.pe_hover = null;
    doc.pe_press = null;
    doc.shown_space = doc.state.model.spaceOf(pi);
    doc.state.tool = .select;
    doc.selection.clearRetainingCapacity();
    doc.track_cursor = null;
    doc.state.view.fit = app.panelBox(pi);
    if (flow_view.caret.canvas_id) |id| dvui.focusWidget(id, null, null);
    app.tell("Panel editing: click a grid point to place the stamp there, drag across points to span them. ");
}

pub fn leavePanelEdit() void {
    if (doc.panel_edit) |pe| doc.state.context = .{ .panel = pe.panel };
    doc.panel_edit = null;
    doc.pe_hover = null;
    doc.pe_press = null;
    doc.state.status = "";
}

/// The panel editing mode's grid and stamp, when both exist.
fn peTarget() ?struct { parent: Parent, grid: usize, stamp: usize } {
    const pe = doc.panel_edit orelse return null;
    if (pe.panel >= doc.state.model.panels.items.len) return null;
    const grids = doc.state.model.gridsIn(.{ .panel = pe.panel });
    if (pe.grid >= grids.len) return null;
    if (pe.stamp >= grids[pe.grid].stamps.items.len) return null;
    return .{ .parent = .{ .panel = pe.panel }, .grid = pe.grid, .stamp = pe.stamp };
}

/// The point of the mode's grid nearest `at` (space mm), when `at` lies
/// within half a step of the grid's points.
fn peGridAt(at: geom.Point) ?GridAt {
    const pe = doc.panel_edit orelse return null;
    if (pe.panel >= doc.state.model.panels.items.len or pe.grid >= doc.state.model.gridsIn(.{ .panel = pe.panel }).len) return null;
    const sh = doc.state.model.gridShape(.{ .panel = pe.panel }, pe.grid);
    if (sh.fill) {
        // The corner nearest, within half a side (`at` on the sheet).
        const po = canvas_select.onSheetPoint(.{ .panel = pe.panel }, .{ .x = 0, .y = 0 });
        const n = doc.state.model.nearestGridNode(.{ .panel = pe.panel }, pe.grid, .{ .x = at.x - po.x, .y = at.y - po.y }, sh.stepX() / 2) orelse return null;
        return .{ .col = n.col, .row = n.row };
    }
    const o = canvas_select.onSheetPoint(.{ .panel = pe.panel }, doc.state.model.gridPoint(.{ .panel = pe.panel }, pe.grid, 0, 0));
    const c = @round((at.x - o.x) / sh.stepX());
    const r = @round((o.y - at.y) / sh.stepY());
    if (c < 0 or r < 0 or c >= @as(f64, @floatFromInt(sh.cols)) or r >= @as(f64, @floatFromInt(sh.rows))) return null;
    return .{ .col = @intFromFloat(c), .row = @intFromFloat(r) };
}

/// The panel being edited, outlined, and the stamp's box at the pointer,
/// or over the points a drag spans.
pub fn drawPanelEdit(area: dvui.Rect.Physical) void {
    const px = dvui.windowNaturalScale();
    const pe = doc.panel_edit orelse return;
    if (pe.panel >= doc.state.model.panels.items.len) return;
    canvas_tracks.marchingBox(area, app.panelBox(pe.panel), app.colors.select, 1.5 * px);
    const t = peTarget() orelse return;
    const hover = doc.pe_hover orelse return;
    const from = doc.pe_press orelse hover;
    const c0 = @min(from.col, hover.col);
    const r0 = @min(from.row, hover.row);
    const cols = @max(from.col, hover.col) - c0 + 1;
    const rows = @max(from.row, hover.row) - r0 + 1;
    const st = doc.state.model.gridsIn(t.parent)[t.grid].stamps.items[t.stamp];
    const sh = doc.state.model.gridShape(t.parent, t.grid);
    if (sh.fill and (cols != 1 or rows != 1)) return;
    const w = st.w + @as(f64, @floatFromInt(cols - 1)) * sh.stepX();
    const h = st.h + @as(f64, @floatFromInt(rows - 1)) * sh.stepY();
    const p = doc.state.model.gridPoint(t.parent, t.grid, @as(f64, @floatFromInt(c0)) + @as(f64, @floatFromInt(cols - 1)) / 2, @as(f64, @floatFromInt(r0)) + @as(f64, @floatFromInt(rows - 1)) / 2);
    const cx = p.x + st.offset.x;
    const cy = p.y + st.offset.y;
    canvas_tracks.guideBox(area, sheet_view.onSheet(t.parent, .{ .x0 = cx - w / 2, .x1 = cx + w / 2, .y0 = cy - h / 2, .y1 = cy + h / 2 }), app.colors.select, 1.5 * px);
}

pub fn panelEditEvent(e: *dvui.Event, box: *dvui.BoxWidget, area: dvui.Rect.Physical) void {
    const pe = doc.panel_edit orelse return;
    if (pe.panel >= doc.state.model.panels.items.len) {
        leavePanelEdit();
        return;
    }
    if (e.handled) return;
    if (e.evt == .key) {
        if (!flow_view.cursorKeysReach()) return;
        const inv = keymap.match1(e, kmode("panel-edit")) orelse return;
        switch (inv.action) {
            kact("panel-edit.cancel") => {
                if (doc.pe_press != null) {
                    doc.pe_press = null;
                } else doc.state.context = .{ .panel = pe.panel };
            },
            kact("panel-edit.remove-tile") => {
                const id = switch (doc.state.context) {
                    .tile => |id| id,
                    else => return,
                };
                const at = doc.state.model.gridInstanceOf(id) orelse return;
                app.act(.removeInstance, .{ at.parent, at.grid, at.index }) catch {};
                doc.state.context = .{ .panel = pe.panel };
            },
            else => return,
        }
        e.handle(@src(), box.data());
        dvui.refresh(null, @src(), box.data().id);
        return;
    }
    if (e.evt != .mouse) return;
    if (!dvui.eventMatchSimple(e, box.data())) return;
    const me = e.evt.mouse;
    const at = doc.state.view.toMm(area, me.p);
    switch (me.action) {
        .focus => {
            e.handle(@src(), box.data());
            dvui.focusWidget(box.data().id, null, e.num);
        },
        .position => {
            doc.state.mouse = at;
            doc.pe_hover = peGridAt(at);
            dvui.refresh(null, @src(), box.data().id);
        },
        .press => if (area.contains(me.p)) {
            e.handle(@src(), box.data());
            dvui.captureMouse(box.data(), e.num);
            if (me.button == .middle) {
                dvui.dragPreStart(me.button, me.p, .{});
                return;
            }
            if (!me.button.pointer()) return;
            doc.pe_press = peGridAt(at);
            if (doc.pe_press == null) pickInPanel(pe.panel, at);
        },
        .motion => if (dvui.captured(box.data().id)) {
            e.handle(@src(), box.data());
            doc.pe_hover = peGridAt(at);
            if (doc.pe_press == null) if (dvui.dragging(me, null)) |d| {
                doc.state.view.fit = null;
                doc.state.view.cx -= d.x / doc.state.view.ppm;
                doc.state.view.cy += d.y / doc.state.view.ppm;
            };
            dvui.refresh(null, @src(), box.data().id);
        },
        .release => if (dvui.captured(box.data().id)) {
            e.handle(@src(), box.data());
            if (doc.pe_press) |from| if (peGridAt(at)) |to| peRelease(from, to);
            doc.pe_press = null;
            dvui.captureMouse(null, e.num);
            dvui.dragEnd(me.button);
            dvui.refresh(null, @src(), box.data().id);
        },
        else => {},
    }
}

/// A click off the grid: picks what of the panel is there (an instance of
/// another grid or stamp, the panel itself).
fn pickInPanel(pi: usize, at: geom.Point) void {
    doc.state.context = .{ .panel = pi };
    const pl = app.placedOf(.{ .panel = pi }) orelse return;
    for (pl.tiles) |t| {
        if (canvas_pick.contains(sheet_view.onSheet(.{ .panel = pi }, t.pitch_box), at)) doc.state.context = .{ .tile = t.id };
    }
}

/// A press on `from` let go on `to`: on one point, picks what of the stamp
/// is there or places one; across points, one instance spans them.
fn peRelease(from: GridAt, to: GridAt) void {
    const t = peTarget() orelse {
        app.tell("Choose a grid and a stamp to place. ");
        return;
    };
    const sid = doc.state.model.gridsIn(t.parent)[t.grid].stamps.items[t.stamp].id;
    if (from.col == to.col and from.row == to.row) {
        if (doc.state.model.instanceAt(t.parent, t.grid, sid, from.col, from.row)) |ii| {
            doc.state.context = .{ .tile = doc.state.model.gridsIn(t.parent)[t.grid].instances.items[ii].tile };
            return;
        }
    }
    const c0 = @min(from.col, to.col);
    const r0 = @min(from.row, to.row);
    const id = app.act(.placeInstance, .{ t.parent, t.grid, t.stamp, c0, r0, @max(from.col, to.col) - c0 + 1, @max(from.row, to.row) - r0 + 1 }) catch {
        app.tell("It could not be placed there. ");
        return;
    };
    doc.state.context = .{ .tile = id };
}

/// The mode's own properties, above the context's: the grid and stamp to
/// place, and leaving the mode.
pub fn panelEditHeader() void {
    const saved_group = app.pushGroup("panel.editing");
    defer app.popGroup(saved_group);
    if (doc.panel_edit == null) return;
    const p = &doc.panel_edit.?;
    if (p.panel >= doc.state.model.panels.items.len) {
        leavePanelEdit();
        return;
    }
    const panel = doc.state.model.panels.items[p.panel];
    app.headingAs("panel.editing", "Editing {s}", .{doc.state.model.nameOf(panel)}, 7000);
    const arena = dvui.currentWindow().arena();
    if (panel.grids.items.len == 0) {
        app.propText("Grids", "none yet: add one below", .{}, 7001);
    } else {
        var names: std.ArrayList([]const u8) = .empty;
        for (panel.grids.items) |g| names.append(arena, doc.state.model.nameOf(g)) catch {};
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 7002 });
        defer row.deinit();
        app.propName("Grid");
        var choice: usize = @min(p.grid, names.items.len - 1);
        if (app.tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 7002 })) {
            p.grid = choice;
            p.stamp = 0;
        }
    }
    if (p.grid < panel.grids.items.len) {
        const stamps = panel.grids.items[p.grid].stamps.items;
        if (stamps.len == 0) {
            app.propText("Stamps", "none yet: add one in the grid's properties", .{}, 7003);
        } else {
            var names: std.ArrayList([]const u8) = .empty;
            for (stamps) |st| names.append(arena, st.name) catch {};
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 7004 });
            defer row.deinit();
            app.propName("Places");
            var choice: usize = @min(p.stamp, names.items.len - 1);
            if (app.tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 7004 })) p.stamp = choice;
        }
        app.keyButton(@src(), "grid-settings", 0, .{ .expand = .horizontal, .id_extra = 7005 });
    }
    inline for (.{ "Click a point: place or pick.", "Drag across points: span them.", "Delete removes the picked one." }, 0..) |line, k| {
        dvui.labelNoFmt(@src(), line, .{}, .{ .id_extra = 7010 + k, .color_text = .{ .color = dvui.themeGet().color(.control, .text).opacity(0.65) } });
    }
    app.keyButton(@src(), "leave-panel-editing", 0, .{ .expand = .horizontal, .id_extra = 7007, .margin = .{ .y = 6, .h = 10 } });
}
