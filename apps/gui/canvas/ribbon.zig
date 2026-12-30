const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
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
const verbs = @import("../verbs.zig");
const active_view = @import("../control/active_view.zig");
const doc = @import("../doc.zig");
const canvas_dims = @import("dims.zig");
const canvas_grids = @import("grids.zig");
const canvas_pointer = @import("pointer.zig");
const canvas_select = @import("select.zig");
const canvas_tracks = @import("tracks.zig");
const flow_view = @import("../flow/root.zig");
const writing = @import("../writing.zig");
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
const canvas_transform = @import("transform.zig");
const canvas_snap = @import("snap.zig");
const canvas_rulers = @import("rulers.zig");
const ribbon_tiles = @import("../ribbon_tiles.zig");
const ui = @import("graven_ui");
const app = @import("../main.zig");

// The ribbon tiles' states: what each of the canvas ribbon's keys shows
// as Graven runs (ribbon_tiles.zig). In the ribbon every tool shows,
// faint where it does not apply to the context yet.

const State = ribbon_tiles.State;

fn lit(on: bool) State {
    return .{ .on = on };
}

fn onPanelOrSpace() bool {
    return doc.state.context == .panel or doc.state.context == .space;
}

fn solidView() bool {
    return app.vl.open[app.vl.active] and app.vl.views[app.vl.active].solid;
}

/// A project is open (not the start screen): what Save, Export and the
/// view keys need.
/// The text track's caret keys: in a flow's own view always (faint with
/// no caret), on a canvas only while text is being written there.
fn textShown() bool {
    return app.activeKind() != .canvas or writing.flow() != null;
}

fn projectOpen() bool {
    return !app.canvas_prompt;
}

/// The active view shows a space that zooms (not a sheet, a flow's
/// galley or Settings).
fn zooms() bool {
    if (app.canvas_prompt or app.vl.isEmpty()) return false;
    return switch (app.activeKind()) {
        .canvas => !flow_view.view.galleyShown(),
        .manufacture, .extension => true,
        else => false,
    };
}

pub const states = std.StaticStringMap(ribbon_tiles.StateFn).initComptime(.{
    // The title bar's app keys.
    .{ "app.save", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .applies = projectOpen() };
        }
    }.f },
    .{ "app.export", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .applies = projectOpen() };
        }
    }.f },
    .{ "app.undo", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .applies = projectOpen() and doc.hist.canUndo() };
        }
    }.f },
    .{ "app.redo", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .applies = projectOpen() and doc.hist.canRedo() };
        }
    }.f },
    .{ "app.help", struct {
        fn f(_: *const ui.Tile) State {
            return lit(app.guide_open);
        }
    }.f },
    // The view keys on every ribbon.
    .{ "tool.zoom-to-context", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .applies = zooms() };
        }
    }.f },
    .{ "tool.zoom-selection", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .applies = zooms() };
        }
    }.f },
    .{ "tool.depth", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .applies = zooms() and app.activeKind() == .canvas, .on = solidView() };
        }
    }.f },
    .{ "tool.split-view", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .applies = projectOpen() };
        }
    }.f },
    // Only Native and plain-text flows export as RTF; a markup's would
    // be a translation.
    .{ "flow.export-rtf", struct {
        fn f(_: *const ui.Tile) State {
            const id = app.contextFlow() orelse return .{ .applies = false };
            const fi = doc.state.model.flowIndex(id) orelse return .{ .applies = false };
            return .{ .applies = doc.state.model.flows.items[fi].markup.isPlain() };
        }
    }.f },
    // A track's own flow can become an object of its own.
    .{ "flow.make-independent", struct {
        fn f(_: *const ui.Tile) State {
            const id = app.contextFlow() orelse return .{ .applies = false };
            const fi = doc.state.model.flowIndex(id) orelse return .{ .applies = false };
            return .{ .applies = !doc.state.model.flows.items[fi].first_order };
        }
    }.f },
    // The flow's text marks: lit while the selection (or what is typed
    // next) has it; faint where its entry style cannot say it.
    .{ "text.style.bold", struct {
        fn f(_: *const ui.Tile) State {
            const s = flow_view.edit.textMarkState(.bold);
            return .{ .shown = textShown(), .applies = s.applies, .on = s.on };
        }
    }.f },
    .{ "text.style.italic", struct {
        fn f(_: *const ui.Tile) State {
            const s = flow_view.edit.textMarkState(.italic);
            return .{ .shown = textShown(), .applies = s.applies, .on = s.on };
        }
    }.f },
    .{ "text.style.underline", struct {
        fn f(_: *const ui.Tile) State {
            const s = flow_view.edit.textMarkState(.underline);
            return .{ .shown = textShown(), .applies = s.applies, .on = s.on };
        }
    }.f },
    .{ "text.style.strike", struct {
        fn f(_: *const ui.Tile) State {
            const s = flow_view.edit.textMarkState(.strike);
            return .{ .shown = textShown(), .applies = s.applies, .on = s.on };
        }
    }.f },
    .{ "text.style.superscript", struct {
        fn f(_: *const ui.Tile) State {
            const s = flow_view.edit.textMarkState(.superscript);
            return .{ .shown = textShown(), .applies = s.applies, .on = s.on };
        }
    }.f },
    .{ "text.style.subscript", struct {
        fn f(_: *const ui.Tile) State {
            const s = flow_view.edit.textMarkState(.subscript);
            return .{ .shown = textShown(), .applies = s.applies, .on = s.on };
        }
    }.f },
    // The text track's keys at the caret (Mnemopyx, 2026-12-29: the Text
    // menu's commands on keys): the paragraph's kind, its tables, letter
    // case.
    .{ "text.paragraph", struct {
        fn f(_: *const ui.Tile) State {
            const c = writing.flow() orelse return .{ .shown = textShown(), .applies = false, .variant = 3 };
            const k = doc.state.model.paraKindAt(c.parent, c.region, c.index);
            const v: usize = switch (k) {
                .heading_1 => 0,
                .heading_2 => 1,
                .heading_3 => 2,
                .body => 3,
            };
            return .{ .shown = textShown(), .on = k != .body, .variant = v };
        }
    }.f },
    .{ "text.insert-table", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .shown = textShown() and writing.cell() == null, .applies = writing.flow() != null };
        }
    }.f },
    .{ "text.table", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .shown = textShown() and writing.cell() != null };
        }
    }.f },
    .{ "text.edit.case", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .shown = textShown(), .applies = writing.selection() != null, .variant = flow_view.edit.last_case };
        }
    }.f },
    .{ "flow.remove", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .applies = app.contextFlow() != null };
        }
    }.f },
    .{ "tool.constrain", struct {
        fn f(_: *const ui.Tile) State {
            return lit(doc.state.tool == .constrain);
        }
    }.f },
    .{ "tool.add-prototype", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .shown = doc.state.context == .prototypes };
        }
    }.f },
    .{ "tool.duplicate-prototype", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .shown = doc.state.context == .prototype };
        }
    }.f },
    .{ "tool.delete-prototype", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .shown = doc.state.context == .prototype };
        }
    }.f },
    // Nothing is drawn directly on a canvas or in a frame, only inside a
    // container (Mnemopyx, 2026-11-22); a new sketch is always in its own
    // space (2026-12-01).
    .{ "tool.new-sketch", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .applies = doc.state.context == .space };
        }
    }.f },
    // Shapes (containers): straight on the canvas or a frame, or on a
    // panel (2026-12-02); its icon the shape it draws.
    .{ "tool.add-shape", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .on = doc.state.tool == .add_art, .icon = ribbon_pane.shapeIcon(@backingInt(app.shape_kind)) };
        }
    }.f },
    // One key for the content layout tool (2026-11-29: a tool's variants
    // in its ▾'s strip): it shows, and starts, the variant chosen last.
    .{ "tool.layout", struct {
        fn f(_: *const ui.Tile) State {
            const k = ribbon_pane.trackVariant();
            return .{ .applies = onPanelOrSpace(), .on = doc.state.tool == .add_tracks, .variant = k, .icon = ribbon_pane.trackIcon(k) };
        }
    }.f },
    .{ "tool.add-array", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .applies = onPanelOrSpace(), .on = doc.state.tool == .add_array, .icon = if (app.array_tool.polar) icons.graven(.tool_polar_array) else null };
        }
    }.f },
    .{ "tool.fit-to-tiles", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .applies = doc.state.context == .region };
        }
    }.f },
    .{ "tool.select-boundaries", struct {
        fn f(_: *const ui.Tile) State {
            return lit(canvas_snap.boundary_mode);
        }
    }.f },
    .{ "tool.construction-line", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .shown = doc.state.model.spaces.items.len > 0, .on = doc.state.tool == .construction };
        }
    }.f },
    .{ "tool.select-area", struct {
        fn f(_: *const ui.Tile) State {
            const c = doc.state.context;
            return .{ .applies = c == .space or c == .selection or c == .group, .on = doc.state.tool == .select_area };
        }
    }.f },
    .{ "tool.transform", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .applies = canvas_transform.xfTarget() != null, .on = doc.state.tool == .transform };
        }
    }.f },
    // Insert figure: the figure chosen in the Browser, dragged out.
    .{ "tool.insert-figure", struct {
        fn f(_: *const ui.Tile) State {
            const on = doc.state.tool == .insert_figure;
            return .{ .applies = doc.state.context == .figure_def or on, .on = on };
        }
    }.f },
    // Faint when nothing can be done with the thing selected.
    .{ "ribbon.actions", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .applies = verbs.offer(dvui.currentWindow().arena(), active_view.selected).verbs.len > 0 };
        }
    }.f },
    .{ "ribbon.layers", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .shown = doc.state.model.spaces.items.len > 0 };
        }
    }.f },
    // Toggles, lit while on (2026-11-29).
    .{ "tool.snap-grid", struct {
        fn f(_: *const ui.Tile) State {
            return lit(canvas_snap.snapGridOn());
        }
    }.f },
    .{ "tool.rulers", struct {
        fn f(_: *const ui.Tile) State {
            return lit(canvas_rulers.show_rulers);
        }
    }.f },
    .{ "tool.hole", struct {
        fn f(_: *const ui.Tile) State {
            return lit(doc.state.tool == .hole);
        }
    }.f },
    // A 3D view's (2026-12-09).
    .{ "tool.project-plane", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .shown = solidView(), .on = doc.state.tool == .project_plane };
        }
    }.f },
    .{ "tool.reference-plane", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .shown = solidView(), .on = doc.state.tool == .reference_plane };
        }
    }.f },
    .{ "tool.cut-plane", struct {
        fn f(_: *const ui.Tile) State {
            return .{ .shown = solidView() };
        }
    }.f },
});

/// Whether the context is a panel that takes line art: not the canvas's
/// own nor a frame's (nothing is drawn directly on a canvas or in a
/// frame; only inside a container: a panel, a sketch).
pub fn inDrawingContainer() bool {
    return switch (doc.state.context) {
        .panel => |pi| pi < doc.state.model.panels.items.len,
        else => false,
    };
}

/// Faint while drawn, unless it applies; the alpha before, to restore.
pub fn faintUnless(applies: bool) f32 {
    return dvui.alpha(if (applies) 1 else chrome.faint());
}
