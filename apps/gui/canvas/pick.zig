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
const canvas_groups = @import("groups.zig");
const canvas_insets = @import("insets.zig");
const canvas_levels = @import("levels.zig");
const app = @import("../main.zig");
const canvas_unhandled = @import("unhandled.zig");
const canvas_layers = @import("layers.zig");
const canvas_images = @import("images.zig");
const canvas_figures = @import("figures.zig");

// One selection -------------------------------------------------------------
//
// A click selects: the context (what the properties show) is what lies
// under the pointer, as `pick` finds it, and the container it is (a panel,
// a track, line art, an image, a group) is the selection, with its box
// and the handles its constraints leave. Another click at the same place
// selects the container it sits in, and so on out, then back in. Shift
// (or Ctrl) and a click add the container there to the selection or take
// it out. A drag on a selected container moves the selection; on an
// unselected panel, line art, image or group it selects it and moves it;
// on empty canvas it draws out an area, selecting what lies wholly inside.
// Panning: Space held and a drag, a middle-button drag, or the wheel.
// A click that sets the flow cursor in a text track selects nothing (its
// text is being typed into).

/// A plain click at canvas point `at` (device point `p`): picks, and
/// selects the container picked, or (clicked again in the same place) the
/// one it sits in.
/// Edits the context grid's sketch (an array's), where it is placed.
/// Whether there was one to edit.
pub fn editGridSketch() bool {
    const cg = app.contextGrid() orelse return false;
    const g = doc.state.model.gridsIn(cg.parent)[cg.index];
    if (g.sketch.obj == null) return false;
    const space = switch (cg.parent) {
        .space => |si| si,
        .panel => |pi| doc.state.model.spaceOf(pi),
    };
    for (doc.state.model.spaces.items[space].sketch_views.items, 0..) |v, k| if (v.sketch.obj == g.sketch.obj) {
        sketch_session.enterSketch(.{ .space = space, .index = k });
        return true;
    };
    app.tell("The array's sketch is not placed in this space. ");
    return false;
}

/// When an array's grid was last clicked, to enter its sketch on a
/// second click soon after (as a sketch's own view is).
var grid_click_ns: i128 = 0;

pub fn clickAt(at: geom.Point, p: dvui.Point.Physical) void {
    doc.picked_constraint = null;
    const ns = dvui.windowNaturalScale();
    const again = if (doc.last_click) |lc| @abs(lc.px.x - p.x) <= 4 * ns and @abs(lc.px.y - p.y) <= 4 * ns else false;
    const was_grid = app.contextGrid();
    pick(at);
    if (doc.track_cursor != null or doc.sketch_edit != null) {
        doc.last_click = null;
        return;
    }
    // An array's grid clicked twice: its sketch is edited (its borders,
    // its captions).
    if (app.contextGrid()) |cg| {
        const now = dvui.frameTimeNS();
        if (again and was_grid != null and std.meta.eql(was_grid.?, cg) and now - grid_click_ns < 500 * std.time.ns_per_ms) {
            grid_click_ns = 0;
            if (editGridSketch()) {
                doc.last_click = null;
                return;
            }
        }
        grid_click_ns = now;
    }
    // A tile is no container: clicked again, its track is the first one out.
    const tile_track: ?layout.model.ObjectId = switch (doc.state.context) {
        // A grid's tile sits in no track: its panel, then.
        // The track it lies in (as Ctrl+< finds it), else its panel.
        .tile => if (canvas_levels.levelParent(doc.state.context)) |up| switch (up) {
            .region => |r| doc.state.model.regionsIn(r.parent)[r.region].id,
            .grid => |g| doc.state.model.parentId(g.parent),
            .panel => |pi| doc.state.model.panels.items[pi].id,
            else => null,
        } else null,
        else => null,
    };
    const inner = canvas_levels.objectOfContext(doc.state.context) orelse tile_track orelse {
        doc.last_click = .{ .px = p, .depth = 0 };
        return;
    };
    var depth: usize = if (again) doc.last_click.?.depth + 1 else 0;
    if (tile_track != null and !again) {
        // The tile itself, first: nothing selected.
        doc.last_click = .{ .px = p, .depth = 0 };
        return;
    }
    if (tile_track != null) depth -= 1;
    var cur = inner;
    var k: usize = 0;
    while (k < depth) : (k += 1) {
        cur = canvas_levels.parentObject(cur) orelse {
            // Past the outermost: back in.
            depth = 0;
            cur = inner;
            break;
        };
    }
    if (cur != inner or tile_track != null) doc.state.context = canvas_levels.contextOfObject(cur);
    doc.selection.clearRetainingCapacity();
    doc.selection.append(doc.state.gpa, cur) catch {};
    canvas_select.hunt_clear();
    doc.last_click = .{ .px = p, .depth = if (tile_track != null) depth + 1 else depth };
    if (cur != inner or tile_track != null) {
        app.tell(std.fmt.bufPrint(&canvas_select.status_hunt_buf, "Selected {s}, which holds it (click again: further out). ", .{canvas_pointer.objectName(cur)}) catch "");
    }
}

pub fn isPanelId(id: layout.model.ObjectId) bool {
    for (doc.state.model.panels.items) |p| if (p.id == id) return true;
    return false;
}

/// The innermost container whose box holds canvas point `at`: the
/// smallest of them.
fn containerAt(at: geom.Point) ?layout.model.ObjectId {
    const a = dvui.currentWindow().arena();
    var best: ?layout.model.ObjectId = null;
    var best_area: f64 = std.math.inf(f64);
    for (canvas_select.constrainables(a)) |id| {
        if (canvas_pointer.isControlPoint(id)) continue;
        const b = canvas_select.containerBox(id) orelse continue;
        if (!contains(b, at)) continue;
        const ar = b.width() * b.height();
        if (ar < best_area) {
            best_area = ar;
            best = id;
        }
    }
    // Grouped, it is taken as its group.
    if (best) |id| {
        const top = doc.state.model.topLevel(id);
        if (top != id) return top;
    }
    return best;
}

/// Shift-click (or Ctrl-click) at `at`: the container there in or out of
/// the selection.
pub fn shiftClick(at: geom.Point) void {
    const id = containerAt(at) orelse {
        app.tell("No container there. ");
        return;
    };
    canvas_select.hunt_clear();
    doc.track_cursor = null;
    canvas_select.toggleSelected(id);
    doc.state.context = if (doc.selection.items.len == 0) app.workspaceContext() else if (doc.selection.items.len == 1) canvas_levels.contextOfObject(doc.selection.items[0]) else .selection;
}

/// Whether a drag from `at` should take what is there along: an
/// unselected panel, line art, image or group (a track is selected by a
/// click first: a drag in its text is the text's).
pub fn dragTakes(at: geom.Point) ?layout.model.ObjectId {
    const id = containerAt(at) orelse return null;
    if (canvas_select.selectedAt(id) != null) return id;
    if (doc.state.model.group(id) != null) return id;
    for (doc.state.model.panels.items) |pnl| {
        if (pnl.id == id) return id;
        for (pnl.art.items) |x| if (x.id == id) return id;
    }
    if (doc.shown_space < doc.state.model.spaces.items.len) for (doc.state.model.spaces.items[doc.shown_space].images.items) |im| if (im.id == id) return id;
    if (doc.shown_space < doc.state.model.spaces.items.len) for (doc.state.model.spaces.items[doc.shown_space].figure_places.items) |fp| if (fp.id == id) return id;
    return null;
}

/// The selected panel, when the pointer went down on it: a drag then moves it.
pub fn grabbedPanel() ?usize {
    return panelToMove(doc.state.press_at orelse return null);
}

/// Whether worksheet point `at` lies on panel `pi`.
pub fn panelHolds(pi: usize, at: geom.Point) bool {
    return contains(doc.state.model.panels.items[pi].box(doc.state.model.posOf(doc.state.model.panels.items[pi])), at);
}

/// The panel a drag from worksheet point `at` would move: the selected
/// panel when `at` is on it; from the worksheet context, the one panel
/// under `at`, if exactly one is (where panels overlap, select one first).
/// The context does not change.
pub fn panelToMove(at: geom.Point) ?usize {
    switch (doc.state.context) {
        // The canvas itself never moves.
        .panel => |pi| return if (contains(doc.state.model.panels.items[pi].box(doc.state.model.posOf(doc.state.model.panels.items[pi])), at)) pi else null,
        .worksheet => {
            var found: ?usize = null;
            for (doc.state.model.panels.items, 0..) |p, pi| {
                if (!contains(p.box(doc.state.model.posOf(p)), at)) continue;
                if (found != null) return null;
                found = pi;
            }
            return found;
        },
        else => return null,
    }
}

pub fn contains(b: geom.Box, p: geom.Point) bool {
    return p.x >= b.x0 and p.x <= b.x1 and p.y >= b.y0 and p.y <= b.y1;
}

/// Commits a panel drag. A panel that started compliant ends compliant,
/// stopped where it would stop complying; one that was not may end anywhere.
pub fn finishMove(pi: usize) void {
    const target = app.panelOrigin(pi);
    doc.state.moving = null;
    app.act(.movePanel, .{ pi, target }) catch |err| dvui.log.err("moving a panel: {s}", .{@errorName(err)});
}

/// Makes what is under worksheet point `at` the context: a tile, else a
/// panel, else the worksheet.
pub fn pick(at: geom.Point) void {
    // A click in a text track makes it the context and puts the flow
    // cursor there at once; in the context's tracks, the cursor too;
    // anywhere else picks as usual.
    if (canvas_pointer.textTrackAt(at)) |t| doc.state.context = .{ .region = .{ .parent = t.parent, .region = t.region } };
    if (flow_view.cursorAt(at)) |c| {
        doc.track_cursor = c;
        return;
    }
    doc.track_cursor = null;
    // Empty space is the worksheet, or on a canvas the shown space itself.
    doc.state.context = app.workspaceContext();
    doc.selection.clearRetainingCapacity();
    doc.segment_picks.clearRetainingCapacity();
    // An image, then a view, by their boxes; anything over them wins.
    if (canvas_images.imageUnder(at)) |im| doc.state.context = im;
    if (canvas_unhandled.under(at)) |u| doc.state.context = u;
    if (canvas_figures.figurePlaceUnder(at)) |fc| {
        doc.state.context = fc;
        // The container is the selection: its drag points show.
        if (canvas_levels.objectOfContext(fc)) |id| doc.selection.append(doc.state.gpa, id) catch {};
    }
    if (canvas_insets.viewUnder(at)) |v| doc.state.context = v;
    // A sketch, by its box; a second click on it soon after enters it.
    if (sketch_on_canvas.sketchUnder(at)) |sr| {
        sketch_on_canvas.pickSketch(sr);
        if (doc.sketch_edit != null) return;
    }
    for (0..doc.state.model.parentCount()) |k| {
        const pi = doc.state.model.parentAt(k);
        if (!app.shownIn(pi)) continue;
        if (pi.panelIndex()) |i| {
            if (doc.state.model.spaces.items.len > 0 and !canvas_layers.layerOpen(doc.state.model.spaceOf(i), canvas_layers.panelLayer(i))) continue;
            // Inside its boundary path: a panel made from a sketch is its
            // edge's shape, not its bounding box.
            const b = doc.state.model.panels.items[i].box(doc.state.model.posOf(doc.state.model.panels.items[i]));
            if (at.x >= b.x0 and at.x <= b.x1 and at.y >= b.y0 and at.y <= b.y1 and canvas_tracks.insideBoundary(.{ .panel = i }, at)) doc.state.context = .{ .panel = i };
        } else if (!canvas_layers.layerOpen(doc.shown_space, doc.state.model.spaces.items[doc.shown_space].baseLayer())) continue;
        const pl = app.placedOf(pi) orelse continue;
        for (pl.tiles) |t| {
            const body = sheet_view.onSheet(pi, t.body);
            if (at.x >= body.x0 and at.x <= body.x1 and at.y >= body.y0 and at.y <= body.y1) doc.state.context = .{ .tile = t.id };
        }
        // Line art, by its box: drawn over the tracks, it is picked over
        // what is under it.
        if (pi.panelIndex()) |i| for (pl.art) |pa| {
            if (contains(sheet_view.onSheet(pi, pa.box), at) and canvas_tracks.insideBoundary(.{ .art = .{ .panel = i, .index = pa.index } }, at)) {
                // A panel tile's drawing picks its tile.
                const owner = if (pa.index < doc.state.model.panels.items[i].art.items.len) doc.state.model.panels.items[i].art.items[pa.index].tile else layout.space_list.RefOf(layout.model.Tile){};
                doc.state.context = if (owner.obj != null) .{ .tile = layout.model.refId(owner) } else .{ .art = .{ .panel = i, .index = pa.index } };
            }
        };
        for (pl.labels) |l| {
            if (l.tile != null) continue;
            // A run of text or an equation in a track: the track becomes
            // the context, with the cursor just after the run.
            if (l.run) |run| {
                if (contains(sheet_view.onSheet(pi, l.box), at)) {
                    doc.state.context = .{ .region = .{ .parent = pi, .region = run.region } };
                    doc.track_cursor = .{ .parent = pi, .region = run.region, .index = run.item + 1 };
                }
                continue;
            }
        }
    }
    // A grouped object is picked as its group: one move places them all.
    if (canvas_groups.groupOf(doc.state.context)) |g| doc.state.context = .{ .group = g };
}

/// Adds the panel drawn out with the add panel tool. A drag under 1 mm on
/// either side is taken as a slip and ignored, leaving the tool ready.
pub fn addPanelFromDrag(b: geom.Box) void {
    if (b.width() < 1 or b.height() < 1) return;
    var buf: [32]u8 = undefined;
    const name = doc.state.model.nextPanelName(&buf, doc.state.model.spaces.items[doc.shown_space].id, "Panel");
    const pi = app.act(.placePanel, .{name, .{
        
        .default_name = true,
        .space = doc.state.model.refFor(layout.model.Space, app.spaceId(doc.shown_space)),
        .w = layout.model.measure.mm(b.width()),
        .h = layout.model.measure.mm(b.height()),
    }, geom.Point{ .x = b.x0, .y = b.y0 } }) catch |err| {
        app.tell(if (err == error.OffSheet) "Too little of it is on the sheet: start further in. " else "The panel was not added. ");
        return;
    };
    // On the layer last chosen in its space.
    if (doc.state.model.spaces.items.len > 0) doc.hist.join(&doc.state.model, .setPanelLayer, .{ pi, canvas_layers.newObjectLayer() }) catch {};
    // Tools are not modes: a use ends the tool, and the context it was
    // chosen in stays, so the next panel is one press away.
    doc.state.tool = .select;
}
