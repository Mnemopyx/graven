//! Graven GUI editor, on DVUI over SDL3.
//!
//! Immediate mode: the panes are rebuilt from the model every frame, so the
//! model stays the single source of truth. Edits go through the layout
//! library's actions, and the panel is re-solved when the model's revision
//! moves. Legends on the canvas are Graven's own outlines, filled nonzero;
//! DVUI's text is for the interface only.
//!
//! This first slice follows one workflow: open the PC keyboard sample, look
//! around it, select tiles, edit their legends, and try other fonts.

const std = @import("std");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const skl = layout.model.sketch_;
const glyphic = @import("graven_glyphic");
const text_sample = @import("text_sample.zig");
const desktop = @import("desktop.zig");
const ghost_pane = @import("ghost.zig");
const settings_file = @import("settings.zig");
const graven_project = @import("graven_project");
const graven_workbooks = @import("graven_workbooks");
const history = layout.history;
const locale = @import("locale.zig");
const fontwin = @import("fontwin.zig");
const inspector = @import("inspector.zig");
const treerow = @import("treerow.zig");
const folders = @import("graven_fonts_folders");
const editor_fonts = @import("graven_editor_fonts");
const richtext = @import("graven_richtext");
const icons = @import("icons.zig");
const ext_icon = @import("ext_icon.zig");
const settings_view = @import("settings/root.zig");
const menus = @import("menus.zig");
const maturity = @import("maturity.zig");
const wasm_widgets = @import("wasm_widgets.zig");
const schema_form = @import("schema_form.zig");
const iconfile = @import("iconfile.zig");
const motd = @import("motd.zig");
const use_cases = @import("use_cases.zig");
const guides = @import("guide.zig");
const links = @import("links.zig");
const display = @import("display.zig");
const gpu = @import("gpu.zig");
const screen_profile = @import("screen_profile.zig");
const canvas_theme = @import("canvas/theme.zig");
const chrome = @import("chrome.zig");
const contrast_review = @import("contrast_review.zig");
const construction_style = @import("canvas/construction.zig");
const spark = @import("cursor.zig");
const layouts = @import("layouts.zig");
const docviews = @import("views.zig");
const section3d = @import("section3d.zig");
const ao3d = @import("ao.zig");
const keymap = @import("keymap.zig");
const digraphs = @import("digraphs.zig");
const kact = keymap.act;
const kmode = keymap.mode;
comptime {
    _ = keymap.R.tables;
}
const bg_grid = @import("grid.zig");
const reflow = @import("reflow.zig");
const glyphs = @import("glyphs.zig");
/// Fields that commit on accept (`fields.zig`).
const accepted = @import("fields.zig");
/// The interface's elements, named in logical groups (`elements.zig`).
const elements = @import("elements.zig");
const ui_labels = @import("labels.zig");
const messages = @import("messages.zig");
const i18n = @import("i18n.zig");
const camera3d = @import("view3d/camera3d.zig");
const cut_view = @import("view3d/cut_view.zig");
const draw3d = @import("view3d/draw3d.zig");
const mesh_jobs = @import("view3d/mesh_jobs.zig");
const project_tool = @import("view3d/project_tool.zig");
const faces3d = @import("view3d/faces.zig");
const ref_planes = @import("view3d/ref_planes.zig");
const shade3d = @import("view3d/shade3d.zig");
const samples = @import("samples.zig");
const test_api = @import("test_api.zig");
const gen_objects = @import("gen_objects.zig");
const placed_models = @import("placed_models.zig");
const sheet_view = @import("sheet/root.zig");
const manufacture_view = @import("manufacture_view.zig");
const eq_edit = @import("eq_edit.zig");
const style_props = @import("style_props.zig");
const browser_pane = @import("browser_pane.zig");
const ribbon_pane = @import("ribbon_pane.zig");
const title_bar = @import("title_bar.zig");
const doc = @import("doc.zig");
const settings_work_folder = @import("settings/work_folder.zig");
const recovery_log = @import("recovery_log.zig");
const staged_save = @import("staged_save.zig");
const canvas_dims = @import("canvas/dims.zig");
const canvas_grids = @import("canvas/grids.zig");
const canvas_pointer = @import("canvas/pointer.zig");
const canvas_select = @import("canvas/select.zig");
const canvas_tracks = @import("canvas/tracks.zig");
const flow_view = @import("flow/root.zig");
const sketch_session = @import("sketch/session.zig");
const sketch_ribbon = @import("sketch/ribbon.zig");
const sketch_draw = @import("sketch/draw.zig");
const sketch_tools = @import("sketch/tools.zig");
const part_design = @import("view3d/part_design.zig");
const refs3d = @import("refs3d.zig");
const figure_props = @import("figure_props.zig");
const tile_sketch = @import("tile_sketch.zig");
const sketch_pick = @import("sketch/pick.zig");
const sketch_place = @import("sketch/place.zig");
const sketch_make = @import("sketch/make.zig");
const sketch_constrain = @import("sketch/constrain.zig");
const sketch_select = @import("sketch/select.zig");
const sketch_drag = @import("sketch/drag.zig");
const sketch_ink = @import("sketch/ink.zig");
const sketch_paths = @import("sketch/paths.zig");
const sketch_captions = @import("sketch/captions.zig");
const sketch_events = @import("sketch/events.zig");
const sketch_properties = @import("sketch/properties.zig");
const sketch_external = @import("sketch/external.zig");
const sketch_on_canvas = @import("sketch/on_canvas.zig");
const canvas_view = @import("canvas/view.zig");
const canvas_panels = @import("canvas/panels.zig");
const canvas_properties = @import("canvas/properties.zig");
const canvas_groups = @import("canvas/groups.zig");
const canvas_transform = @import("canvas/transform.zig");
const canvas_paint = @import("canvas/paint.zig");
const canvas_layers = @import("canvas/layers.zig");
const canvas_images = @import("canvas/images.zig");
const canvas_unhandled = @import("canvas/unhandled.zig");
const canvas_insets = @import("canvas/insets.zig");
const canvas_snap = @import("canvas/snap.zig");
const canvas_events = @import("canvas/events.zig");
const canvas_navigate = @import("canvas/navigate.zig");
const canvas_arrays = @import("canvas/arrays.zig");
const canvas_ribbon = @import("canvas/ribbon.zig");
const canvas_handlers = @import("canvas/handlers.zig");
const canvas_rulers = @import("canvas/rulers.zig");
const canvas_panel_edit = @import("canvas/panel_edit.zig");
const canvas_figures = @import("canvas/figures.zig");
/// What the GUI tests drive Graven through (apps/gui/test_api.zig).
pub const testing_api = test_api.testing_api;

const geom = layout.geom;
/// An object's boundary as a path (Select boundaries).
const Boundary = geom.path.Path;
const Model = layout.Model;
const TileId = layout.TileId;
const Parent = layout.model.Parent;

pub const dvui_app: dvui.App = .{
    .config = .{ .startFn = start },
    .frameFn = frame,
    .initFn = init,
    .deinitFn = deinit,
};
/// Runs before SDL starts. SDL 3.4 falls back to XWayland on compositors
/// without the fifo-v1 protocol (COSMIC, for one), where it cannot see the
/// display scale; an editor wants correct scaling over frame pacing, so
/// Wayland comes first. SDL_VIDEO_DRIVER in the environment still wins.
/// Only where those drivers exist: on Windows or macOS the hint would leave
/// SDL with no driver at all.
fn start() dvui.App.StartOptions {
    if (dvui.backend.kind == .sdl3) {
        const c = dvui.backend.c;
        if (!platform.is_windows and !platform.is_macos) _ = c.SDL_SetHint(c.SDL_HINT_VIDEO_DRIVER, "wayland,x11");
        // The identifier becomes the Wayland app id, which the desktop uses
        // to find Graven's .desktop file and icon.
        _ = c.SDL_SetAppMetadata("Graven", layout.version, "com.mnemopyx.graven");
        gpu.chooseDriver();
    }
    return .{
        .size = .{ .w = 1500, .h = 820 },
        .min_size = .{ .w = 800, .h = 500 },
        .title = "Graven",
        .app = "Graven",
        .org = "com.mnemopyx.graven",
    };
}

pub const main = dvui.App.main;

pub const panic = dvui.App.panic;
pub const std_options: std.Options = .{ .logFn = dvui.App.logFn };

/// The bundled example font, relative to the repository root. The GUI opens
/// with an installed Inter Medium if fontconfig finds one (system or user
/// fonts), else this file when run from the repository root, else the first
/// font found.
const example_font = "examples/fonts/Inter-Medium.otf";

pub const Font = struct {
    name: []const u8,
    path: []const u8,
    /// Face index within a collection (.ttc, .otc); 0 for a single font.
    index: u32 = 0,
    family: []const u8 = "",
    style: []const u8 = "",
};

pub const State = struct {
    gpa: std.mem.Allocator,
    fonts: []Font = &.{},
    font_choice: usize = 0,
    font_loaded: ?usize = null,
    face: ?*layout.Face = null,
    faces: [1]*layout.Face = undefined,
    model: Model,
    labels: ?layout.Labels = null,
    /// One solve per panel, in the panel's own frame.
    /// Each parent placed, by `Model.parentSlot`: the workspaces, then
    /// the panels (see `placedOf`).
    solved: std.ArrayList(layout.place.Placed) = .empty,
    placed_rev: u64 = std.math.maxInt(u64),
    /// Labels whose ink reaches into the worksheet's margins.
    intrusions: []layout.drc.MarginIntrusion = &.{},
    /// Panels out of compliance, as sheet and margin changes can leave them.
    panel_issues: []layout.drc.PanelIssue = &.{},
    /// Layers the checks flag (see `Model.layerIssues`).
    layer_issues: []layout.model.LayerIssue = &.{},
    /// The canvas tool, and a rectangle being dragged out with it.
    tool: Tool = .select,
    drag: ?struct { start: geom.Point, at: geom.Point } = null,
    /// The pointer's position on the worksheet, mm; null off the canvas.
    mouse: ?geom.Point = null,
    /// The press was used by a tool, so its release does not pick.
    press_consumed: bool = false,
    /// Where the pointer went down on the canvas, mm.
    press_at: ?geom.Point = null,
    /// A selected panel being dragged to a new place: shown at its preview
    /// position, committed on release.
    moving: ?struct { panel: usize, start: geom.Point, at: geom.Point } = null,
    /// The style new runs get, made with the first one; its size is the
    /// app's choice until the user sets it.
    label_style: ?layout.model.StyleId = null,
    label_style_set: bool = false,
    solve_ms: f64 = 0,
    flat: Flat,
    view: View = .{},
    /// The file's name; a new file is untitled until saved or renamed.
    file_name: []const u8 = "untitled",
    /// Whether the user has given the file name and the legend font. Until
    /// then they are the app's choices, shown in italic.
    file_name_set: bool = false,
    font_set: bool = false,
    /// What the tree, canvas, tools and properties are about.
    context: Context = .worksheet,
    /// Browser nodes the user has opened or closed, by fold key
    /// (`foldKey`, `Fold`).
    expanded: std.AutoHashMapUnmanaged(u64, browser_pane.Fold) = .empty,
    status: []const u8 = "",
};

/// What a canvas drag does: pick things, or draw out a new panel.
const Tool = enum { select, construction, add_panel, add_tracks, add_art, select_area, constrain, join, insert_figure, add_array, transform };

/// The array tool's choices (its drop): the cell counts across and down.
/// Apply arms the tool; a drag then lays the array's cells over the area
/// dragged, as a grid (the shared primitive: its points are the cells'
/// centres) on the canvas, a frame or a panel.
pub var array_tool: struct {
    cols: u32 = 4,
    rows: u32 = 3,
    /// A polar array: `cols` round a centre, `rows` rings; dragged out
    /// from the centre to its outer edge.
    polar: bool = false,
    around: u32 = 8,
    rings: u32 = 1,
    /// How far round it goes, degrees (360: all the way).
    sweep: f64 = 360,
} = .{};

/// What Add shape draws (the owner, 2026-12-02): an enclosed library
/// object or a regular polygon, dragged out as a box: a shaped container.
const ShapeKind = enum { rect, rounded, circle, ellipse, polygon };
/// A polygon's sides.
pub var shape_sides: u32 = 6;
pub var shape_kind: ShapeKind = .rounded;
/// The Add tracks tool's choices: what sizes the rows or columns (a tile
/// prototype, or a text style), and which way the tracks run.
pub var tracks_tool: struct {
    size_to: SizeTo = .{ .prototype = .none },
    major: layout.model.Major = .row,
    /// A region (rows or columns added as content needs them) or one
    /// track laid out in advance: a single track (`major` .row: the
    /// single-row case of a column of rows, running right) or a single
    /// column (.column: the single-column case of a row of columns, its
    /// content upright, down it; the owner, 2026-11-29).
    kind: layout.model.TileRegion.Kind = .region,
    /// The style template a new text layout's flow starts from (`.none`,
    /// or one since removed: the Default).
    template: layout.model.ObjectId = .none,
} = .{};

/// The tracks tool's name, as its button and heading give it.
pub fn tracksToolName() []const u8 {
    return if (tracks_tool.kind == .track)
        (if (tracks_tool.major == .row) "Layout: single track" else "Layout: single column")
    else if (tracks_tool.major == .row) "Layout: column of rows" else "Layout: row of columns";
}

/// What new tracks are sized to: a tile prototype's smallest tile, or a
/// text style's line pitch. A null style is the default Label style, made
/// when the tracks are.
const SizeTo = union(enum) {
    prototype: layout.model.PrototypeId,
    style: ?layout.model.StyleId,
};

/// The current context: a node of the component tree.
pub const Context = union(enum) {
    /// The file: everything, the worksheet included.
    file,
    /// The file's canvases (the canvas and its frames): a space type's
    /// list in the Browser.
    canvases,
    /// What the file's spaces share and are made from (tile prototypes,
    /// styles, processes, materials, figures, images, 3D references,
    /// constraints): listed in the Browser after the space types.
    definitions,
    worksheet,
    /// A workspace: the canvas, or a frame (by index).
    space: usize,
    panel: usize,
    region: struct { parent: Parent, region: usize },
    row: struct { parent: Parent, region: usize, row: usize },
    tile: TileId,
    /// Line art placed on a panel.
    art: struct { panel: usize, index: usize },
    /// A selection group of a space.
    group: layout.model.ObjectId,
    /// Objects picked together with Select area (see `selection`).
    selection,
    /// A view of another space, placed in space `space`.
    view: struct { space: usize, index: usize },
    /// A layer of a space.
    layer: struct { space: usize, index: usize },
    /// A raster image placed in a space.
    image: struct { space: usize, index: usize },
    /// An object of a kind this Graven does not handle, in a space.
    unhandled: struct { space: usize, id: layout.model.CoreId },
    /// A figure placed in a space.
    figure_place: struct { space: usize, index: usize },
    /// A construction line of a space.
    guide: struct { space: usize, index: usize },
    /// A view of a sketch, placed in a space.
    sketch: struct { space: usize, index: usize },
    /// The document's sketches, and one of them.
    sketches,
    sketch_def: usize,
    /// The document's figures (line art kept as prototypes), and one.
    figures,
    figure_def: usize,
    /// The document's image files (what image fills paint with), and one.
    image_files,
    image_file: usize,
    /// The document's 3D references (parts read from STEP files), and one.
    references3d,
    reference3d: usize,
    /// A generated object on a space (an extension's result, kept as its
    /// operation and arguments): its properties are its parameters.
    generated: ObjectId,
    /// A 3D model placed in a space (`placed_models.zig`).
    placed_model: ObjectId,
    /// A face of what a 3D view shows (`view3d/faces.zig`): its object
    /// and its number there.
    face: faces3d.FaceRef,
    /// A reference plane of a space, in 3D (`view3d/ref_planes.zig`).
    ref_plane: ObjectId,
    /// A grid on a panel.
    grid: struct { parent: Parent, index: usize },
    /// A table set straight on a workspace or panel (plan 4).
    table: struct { parent: Parent, id: layout.model.ObjectId },
    /// The file's tile prototypes, and one of them.
    prototypes,
    prototype: layout.model.PrototypeId,
    /// The document's flows, and one of them.
    flows,
    flow: layout.model.ObjectId,
    /// The document's legend sheets, and one of them.
    sheets,
    sheet: layout.model.ObjectId,
    /// The document's text styles, and one of them.
    styles,
    style: layout.model.StyleId,
    /// The document's style templates (each new flow's style is copied
    /// from one), and one of them.
    templates,
    template: layout.model.ObjectId,
    /// The document's process profiles, and one of them.
    processes,
    process: layout.model.ObjectId,
    /// Its manufacturing plans and materials, and one of each.
    plans,
    plan: layout.model.ObjectId,
    materials,
    material: layout.model.ObjectId,
    /// Every layout constraint in the document (the abandoned among them),
    /// and one of them.
    constraints,
    constraint: layout.model.ObjectId,
    /// The extensions Graven has (built in and installed: not the
    /// document's), and one of them by its index in `wasm_widgets.exts`.
    extensions,
    extension: usize,

    pub fn key(c: Context) u64 {
        var h: std.hash.Wyhash = .init(0);
        std.hash.autoHash(&h, c);
        return h.final();
    }

    pub fn eql(a: Context, b: Context) bool {
        return std.meta.eql(a, b);
    }

    pub fn kindName(c: Context) []const u8 {
        return switch (c) {
            .file => "File",
            .worksheet => "Worksheet",
            // A shape not promoted is a container only.
            .panel => |pi| if (pi < doc.state.model.panels.items.len and !doc.state.model.panels.items[pi].promoted) "Shape" else "Panel",
            // A track laid out in advance is a track, not a region.
            .space => |si| if (doc.state.model.isCanvas(si)) "Canvas" else "Frame",
            .region => |r| if (doc.state.model.hasParent(r.parent) and r.region < doc.state.model.regionsIn(r.parent).len and doc.state.model.isReading(r.parent, r.region)) "Flow" else if (doc.state.model.hasParent(r.parent) and r.region < doc.state.model.regionsIn(r.parent).len and doc.state.model.regionsIn(r.parent)[r.region].kind == .track) "Content layout: single track" else "Content layout",
            .row => "Row",
            .tile => "Tile",
            .art => "Line art",
            .figure_place => "Placed figure",
            .group => "Group",
            .selection => "Selection",
            .view => "Inset",
            .layer => "Layer",
            .image => "Reference image",
            .unhandled => "Unhandled object",
            .generated => "Generated object",
            .placed_model => "Placed 3D model",
            .face => "Face",
            .ref_plane => "Reference plane",
            .guide => "Construction line",
            .sketch => "Sketch inset",
            .sketches => "Sketches",
            .sketch_def => "Sketch",
            .figures => "Figures",
            .figure_def => "Figure",
            .image_files => "Images",
            .image_file => "Image file",
            .references3d => "3D models",
            .reference3d => "3D reference",
            .grid => "Grid",
            .table => "Table",
            .prototypes => "Tile prototypes",
            .prototype => "Tile prototype",
            .flows => "Flows",
            .flow => "Flow",
            .sheets => "Sheets",
            .sheet => |id| sheet_view.sheetKindName(id),
            .styles => "Text styles",
            .style => "Text style",
            .templates => "Style templates",
            .template => "Style template",
            .processes => "Processes",
            .process => "Process profile",
            .plans => "Manufacturing plans",
            .plan => "Manufacturing plan",
            .materials => "Materials",
            .material => "Material",
            .constraints => "Constraints",
            .constraint => "Constraint",
            .extensions => "Extensions",
            .canvases => "Canvases",
            .definitions => "Definitions",
            .extension => "Extension",
        };
    }
};

/// The canvas view: the mm point at the canvas centre, and physical pixels
/// per mm. While `fit` holds a box, the view keeps that box centred and
/// filling the canvas (through window resizes) until the user zooms or pans.
pub const View = struct {
    cx: f64 = 0,
    cy: f64 = 0,
    ppm: f64 = 0,
    fit: ?geom.Box = null,
    /// To be put on the origin at actual size when next drawn (its first
    /// look: `originView`), in the part of it the panes leave clear.
    origin: bool = false,

    pub fn toPx(v: View, area: dvui.Rect.Physical, p: geom.Point) dvui.Point.Physical {
        return .{
            .x = @floatCast(area.x + area.w / 2 + (p.x - v.cx) * v.ppm),
            .y = @floatCast(area.y + area.h / 2 - (p.y - v.cy) * v.ppm),
        };
    }

    pub fn toMm(v: View, area: dvui.Rect.Physical, p: dvui.Point.Physical) geom.Point {
        return .{
            .x = v.cx + (p.x - area.x - area.w / 2) / v.ppm,
            .y = v.cy - (p.y - area.y - area.h / 2) / v.ppm,
        };
    }

    pub fn rect(v: View, area: dvui.Rect.Physical, b: geom.Box) dvui.Rect.Physical {
        const tl = v.toPx(area, .{ .x = b.x0, .y = b.y1 });
        const br = v.toPx(area, .{ .x = b.x1, .y = b.y0 });
        return .{ .x = tl.x, .y = tl.y, .w = br.x - tl.x, .h = br.y - tl.y };
    }
};

/// What a filled shape came from: ink, faint preview text (source shown
/// literally while it is not valid), or a placeholder for what is to come.
const PieceKind = enum { ink, faint, placeholder };

/// One item's outline, flattened and resolved: its overlaps removed, as
/// simple loops and the triangles that fill them.
const Piece = struct { region: geom.fill.Region, kind: PieceKind };

/// Label outlines flattened to polylines in mm and triangulated, per
/// render, at a tolerance matched to the zoom. Rebuilt when the zoom
/// changes a lot or the panel is re-solved (renders may be freed then).
/// One shape of a tile's art, flattened: its region for the fill and its
/// contours as drawn for the edge.
const TilePiece = struct {
    shape: *const layout.art.Shape,
    region: geom.fill.Region,
    lines: []const []const geom.Point,
};

const Flat = struct {
    arena: std.heap.ArenaAllocator,
    map: std.AutoHashMapUnmanaged(*const layout.Render, []const Piece) = .empty,
    /// As `map`, with glyphs left empty: what is drawn from outlines when
    /// glyphs come from the atlas.
    paths: std.AutoHashMapUnmanaged(*const layout.Render, []const Piece) = .empty,
    /// Tile art, by its placed shapes (owned by the placement, which resets
    /// this cache when it changes).
    tiles: std.AutoHashMapUnmanaged([*]const layout.art.Shape, []const TilePiece) = .empty,
    tol: f64 = 0,

    pub fn reset(f: *Flat, tol: f64) void {
        f.map = .empty;
        f.paths = .empty;
        f.tiles = .empty;
        _ = f.arena.reset(.retain_capacity);
        f.tol = tol;
    }

    fn get(f: *Flat, r: *const layout.Render, faces: []const *layout.Face) ![]const Piece {
        return f.getWith(r, faces, false);
    }

    /// Item for item; with `paths_only`, glyphs' pieces empty.
    pub fn getWith(f: *Flat, r: *const layout.Render, faces: []const *layout.Face, paths_only: bool) ![]const Piece {
        const cache = if (paths_only) &f.paths else &f.map;
        if (cache.get(r)) |c| return c;
        const a = f.arena.allocator();
        var contours: std.ArrayList(Piece) = .empty;
        for (r.items) |item| {
            if (paths_only and item == .glyph) {
                try contours.append(a, .{ .region = .{ .loops = &.{}, .triangles = &.{} }, .kind = .ink });
                continue;
            }
            const o = switch (item) {
                .glyph => |g| try layout.render.glyphOutline(a, faces[g.face], g),
                .path => |p| p.outline,
            };
            const kind: PieceKind = switch (item) {
                .glyph => |g| if (g.faint) .faint else .ink,
                .path => |p| if (p.role == .placeholder) .placeholder else .ink,
            };
            // Overlaps resolved here, once: glyphs from variable fonts keep
            // overlapping and self-crossing contours, which DVUI's
            // triangulator fills wrongly. The triangles are drawn as they are.
            const polys = try a.alloc([]const geom.Point, o.wires.len);
            for (o.wires, polys) |c, *poly| {
                var pts: std.ArrayList(geom.Point) = .empty;
                for (c.segments) |s| try flatten(a, &pts, s, f.tol);
                poly.* = pts.items;
            }
            try contours.append(a, .{ .region = try geom.fill.nonzero(a, polys, f.tol * 0.1), .kind = kind });
        }
        const out = contours.items;
        try cache.put(a, r, out);
        return out;
    }
};

/// A tile's art shapes flattened and resolved, made once per placement and
/// zoom.
pub fn flatTile(f: *Flat, shapes: []const layout.art.Shape) ![]const TilePiece {
    if (shapes.len == 0) return &.{};
    if (f.tiles.get(shapes.ptr)) |c| return c;
    const a = f.arena.allocator();
    const out = try a.alloc(TilePiece, shapes.len);
    for (shapes, out) |*s, *piece| {
        const lines = try a.alloc([]const geom.Point, s.outline.wires.len);
        for (s.outline.wires, lines) |c, *line| {
            var pts: std.ArrayList(geom.Point) = .empty;
            for (c.segments) |seg| try flatten(a, &pts, seg, f.tol);
            line.* = pts.items;
        }
        piece.* = .{ .shape = s, .region = try geom.fill.nonzero(a, lines, f.tol * 0.1), .lines = lines };
    }
    try f.tiles.put(a, shapes.ptr, out);
    return out;
}

/// Strokes an outline's contours placed at worksheet point `at`.
pub fn strokeOutline(area: dvui.Rect.Physical, o: geom.Region, at: geom.Point, width: f32, color: dvui.Color) void {
    const arena = dvui.currentWindow().arena();
    for (o.wires) |c| {
        var pts: std.ArrayList(geom.Point) = .empty;
        // Each segment adds the points after its start: the loop closes on
        // the last one, so the first point is not repeated.
        for (c.segments) |seg| flatten(arena, &pts, seg, doc.state.flat.tol) catch return;
        strokeLoop(area, pts.items, at, width, color);
    }
}

/// Strokes a closed polyline placed at worksheet point `at`.
pub fn strokeLoop(area: dvui.Rect.Physical, line: []const geom.Point, at: geom.Point, width: f32, color: dvui.Color) void {
    if (line.len < 2) return;
    const lifo = dvui.currentWindow().lifo();
    const pts = lifo.alloc(dvui.Point.Physical, line.len) catch return;
    defer lifo.free(pts);
    for (line, pts) |q, *out| out.* = doc.state.view.toPx(area, .{ .x = q.x + at.x, .y = q.y + at.y });
    glowUnder(pts, true, width, color);
    dvui.Path.stroke(.{ .points = pts }, .{ .thickness = width, .color = .{ .color = color }, .closed = true });
}

/// Appends a segment's points after its start, within `tol` of the curve.
pub fn flatten(a: std.mem.Allocator, pts: *std.ArrayList(geom.Point), s: geom.Segment, tol: f64) !void {
    switch (s) {
        .line => |p| try pts.append(a, p[1]),
        .arc => |ar| {
            const n = @max(2, ar.steps(tol));
            for (1..n + 1) |i| try pts.append(a, ar.at(@as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n))));
        },
        .conic => |c| {
            // Sampled by angle: enough pieces that each chord stays within
            // `tol` of the curve.
            const e = c.ellipse();
            const r = @max(@sqrt(e.a.x * e.a.x + e.a.y * e.a.y), @sqrt(e.b.x * e.b.x + e.b.y * e.b.y));
            const step = 2 * std.math.acos(@max(0, 1 - tol / @max(r, 1e-12)));
            const n: usize = @max(2, @min(256, @as(usize, @intFromFloat(@ceil(2 * e.half / @max(step, 1e-6))))));
            for (1..n + 1) |i| try pts.append(a, c.at(@as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n))));
        },
        .quad => |p| {
            const dev = 0.25 * @sqrt(sq(p[0].x - 2 * p[1].x + p[2].x) + sq(p[0].y - 2 * p[1].y + p[2].y));
            const n: usize = @max(1, @as(usize, @intFromFloat(@ceil(@sqrt(dev / tol)))));
            for (1..n + 1) |i| {
                const t: f64 = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n));
                const u = 1 - t;
                try pts.append(a, .{
                    .x = u * u * p[0].x + 2 * u * t * p[1].x + t * t * p[2].x,
                    .y = u * u * p[0].y + 2 * u * t * p[1].y + t * t * p[2].y,
                });
            }
        },
        .cubic => |p| {
            const d1 = @sqrt(sq(p[0].x - 2 * p[1].x + p[2].x) + sq(p[0].y - 2 * p[1].y + p[2].y));
            const d2 = @sqrt(sq(p[1].x - 2 * p[2].x + p[3].x) + sq(p[1].y - 2 * p[2].y + p[3].y));
            const dev = 0.75 * @max(d1, d2);
            const n: usize = @max(1, @as(usize, @intFromFloat(@ceil(@sqrt(dev / tol)))));
            for (1..n + 1) |i| {
                const t: f64 = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n));
                const u = 1 - t;
                try pts.append(a, .{
                    .x = u * u * u * p[0].x + 3 * u * u * t * p[1].x + 3 * u * t * t * p[2].x + t * t * t * p[3].x,
                    .y = u * u * u * p[0].y + 3 * u * u * t * p[1].y + 3 * u * t * t * p[2].y + t * t * t * p[3].y,
                });
            }
        },
    }
}

fn sq(x: f64) f64 {
    return x * x;
}

/// Names a new part "Part n", the first n no open part is called.
fn namePart() void {
    namePartAs("Part");
}

/// Names a new document "<what> n" ("Part 1", "Book 1"), the first n no
/// open part is called.
pub fn namePartAs(what: []const u8) void {
    var n: usize = 1;
    while (n < 1000) : (n += 1) {
        var nb: [32]u8 = undefined;
        const name = std.fmt.bufPrint(&nb, "{s} {d}", .{ what, n }) catch return;
        // Taken when an open part has that name, or the file it gives
        // ("Part 1": part-1.gnf) once kept in the project.
        var kb: [64]u8 = undefined;
        const key = graven_project.keyFrom(&kb, name);
        const taken = for (0..doc.open_parts.items.len) |i| {
            if (i == doc.cur_part) continue;
            const other = partName(i);
            var ob: [64]u8 = undefined;
            if (std.mem.eql(u8, other, name) or std.mem.eql(u8, graven_project.keyFrom(&ob, std.fs.path.stem(other)), key)) break true;
        } else false;
        if (!taken) {
            // Kept for the session, as a file's name is (a few bytes).
            doc.state.file_name = std.heap.page_allocator.dupe(u8, name) catch "Part";
            doc.state.file_name_set = false;
            return;
        }
    }
}

/// A new, empty part, made the current one, in a tab of its own (the
/// active window's), or the first view when it is the only part. It has
/// no canvas: what it starts with is chosen in its view (a canvas or a
/// sketch).
pub fn newPart(units: layout.model.Units) void {
    ensureProject();
    const rec = doc.state.gpa.create(doc.Part) catch return;
    if (doc.open_parts.items.len > 0) {
        // The one before parked; the globals the new one's.
        const gpa = doc.state.gpa;
        const fonts = doc.state.fonts;
        const choice = doc.state.font_choice;
        doc.swapGlobals(&doc.open_parts.items[doc.cur_part].parked);
        doc.freshPartGlobals(gpa, fonts, choice);
    } else {
        // From the start screen: what the globals hold is no part's.
        newCanvas();
        doc.canvas_owner = docviews.none;
        doc.doc_generation = doc.nextGeneration();
    }
    rec.* = .{ .id = doc.next_part_id, .parked = doc.fresh_globals };
    doc.next_part_id += 1;
    doc.open_parts.append(doc.state.gpa, rec) catch {
        doc.state.gpa.destroy(rec);
        return;
    };
    doc.cur_part = doc.open_parts.items.len - 1;
    doc.state.model.has_sheet = false;
    doc.state.model.units = units;
    last_units = units;
    doc.hist.reset(&doc.state.model) catch {};
    canvas_prompt = false;
    namePart();
    doc.state.context = .file;
    showPartView(doc.open_parts.items.len == 1);
}

/// The current part's first view: the only one (`only`: the views start
/// over), else a tab in the active window.
fn showPartView(only: bool) void {
    const look: View = originView();
    if (only) {
        resetViews();
        vl.views[0].part = doc.curPartId();
        doc.canvas_owner = 0;
        doc.state.view = look;
        return;
    }
    const leaf = vl.leafOf(vl.active) orelse return;
    const nv = vl.addTab(vl.currentOf(leaf), .{ .part = doc.curPartId() }) orelse {
        tell("No more viewports fit. ");
        return;
    };
    view_slots[nv] = .{ .view = look, .space = doc.shown_space };
    view_preview[nv] = false;
    activateView(nv);
}

/// The current part's canvas, as what it starts with or added later.
fn startPartCanvas(units: layout.model.Units) void {
    if (doc.state.model.isEmptyPart()) {
        // Its first content: where its history starts.
        const ci = doc.state.model.startCanvas(units) catch return;
        doc.hist.reset(&doc.state.model) catch {};
        doc.state.context = .{ .space = ci };
        doc.shown_space = ci;
        doc.state.view = originView();
        return;
    }
    const ci = act(.startCanvas, .{units}) catch {
        tell("The part has a canvas already. ");
        return;
    };
    const leaf = vl.leafOf(vl.active) orelse return;
    _ = openInWindow(leaf, .{ .target = spaceTarget(ci), .part = doc.curPartId() }, ci, false);
    doc.state.context = .{ .space = ci };
}

/// Closes part `j`: its views, its state. The start screen when it was the
/// last.
fn closePart(j: usize) void {
    if (j >= doc.open_parts.items.len) return;
    doc.switchPart(j);
    const id = doc.curPartId();
    if (doc.sketch_edit != null) sketch_session.leaveSketch();
    dropPartState();
    const rec = doc.open_parts.orderedRemove(j);
    doc.state.gpa.destroy(rec);
    if (doc.open_parts.items.len == 0) {
        // The last part: the project closes with it.
        doc.cur_part = 0;
        newCanvas();
        dropProject();
        return;
    }
    // Its views go; another part's view is active.
    var other: u8 = docviews.none;
    for (0..docviews.max_views) |k| {
        if (vl.open[k] and vl.views[k].part != id) {
            other = @intCast(k);
            break;
        }
    }
    const to = doc.partIndex(vl.views[other].part) orelse 0;
    // The globals (the closed part's, gone) take the next part's.
    doc.cur_part = to;
    doc.swapGlobals(&doc.open_parts.items[to].parked);
    if (vl.views[vl.active].part == id) vl.select(other);
    for (0..docviews.max_views) |k| {
        const v: u8 = @intCast(k);
        if (!vl.open[v] or vl.views[v].part != id) continue;
        if (view_slots[v].flat) |*f| f.arena.deinit();
        view_slots[v] = .{};
        view_preview[v] = false;
        _ = vl.close(v);
    }
    activateView(vl.active);
    tell("The part is closed. ");
}

/// Frees what the current part holds (it is being closed).
fn dropPartState() void {
    forgetThreads();
    clearPlaced();
    if (doc.state.labels) |*l| l.deinit();
    doc.state.labels = null;
    if (doc.resolved) |*r| r.deinit();
    doc.resolved = null;
    if (doc.atlas) |*a| a.deinit();
    doc.atlas = null;
    if (doc.state.face) |f| f.deinit();
    doc.state.face = null;
    doc.state.font_loaded = null;
    doc.state.flat.arena.deinit();
    doc.state.flat = .{ .arena = .init(doc.state.gpa) };
    doc.state.expanded.deinit(doc.state.gpa);
    doc.state.expanded = .empty;
    doc.state.model.deinit();
    doc.state.model = .init(doc.state.gpa);
    doc.hist.deinit();
    doc.hist = .init(doc.state.gpa);
    if (doc.file_path) |f| doc.state.gpa.free(f);
    doc.file_path = null;
    if (doc.fonts_from) |f| doc.state.gpa.free(f);
    doc.fonts_from = null;
    doc.doc_fonts.deinit(doc.state.gpa);
    doc.doc_fonts = .init(doc.state.gpa);
    if (doc.doc_fonts_for) |h| doc.state.gpa.free(h);
    doc.doc_fonts_for = null;
    doc.doc_fonts_loaded = false;
    doc.selection.clearAndFree(doc.state.gpa);
    clearChecks();
    manufacture_view.clearPlanChecks();
}

/// Frees every part but the current one (Graven is closing).
fn dropOtherParts() void {
    var j = doc.open_parts.items.len;
    while (j > 0) {
        j -= 1;
        if (j == doc.cur_part) continue;
        var keep = doc.cur_part;
        doc.switchPart(j);
        dropPartState();
        // The kept part back in the globals; the dropped one's record goes.
        doc.swapGlobals(&doc.open_parts.items[keep].parked);
        doc.state.gpa.destroy(doc.open_parts.orderedRemove(j));
        if (j < keep) keep -= 1;
        doc.cur_part = keep;
    }
}

/// A part's name, as the Browser and tabs show it: its file's, else the
/// name it was given.
fn partName(j: usize) []const u8 {
    if (j == doc.cur_part) return doc.state.file_name;
    return doc.open_parts.items[j].parked.state.file_name;
}

/// What a click in a part not current asked for: that part made active
/// at the frame's end (its view, or a new tab for it).
pub var part_to_activate: ?u32 = null;

fn activatePart(id: u32) void {
    const j = doc.partIndex(id) orelse return;
    // The view it was last seen in, else any of its, else a new tab.
    var best: u8 = docviews.none;
    for (0..docviews.max_views) |k| {
        if (!vl.open[k] or vl.views[k].part != id) continue;
        if (best == docviews.none) best = @intCast(k);
        if (vl.leafOf(@intCast(k))) |leaf| if (vl.nodes[leaf].tabs[vl.nodes[leaf].current] == k) {
            best = @intCast(k);
            break;
        };
    }
    if (best != docviews.none) {
        activateView(best);
        return;
    }
    doc.switchPart(j);
    showPartView(false);
}

/// Part `id` shown in window `leaf`: its tab there if it has one, else a
/// new tab of its canvas (or its first space; an empty part's start).
fn showPartInWindow(leaf: u8, id: u32) void {
    const j = doc.partIndex(id) orelse return;
    doc.switchPart(j);
    const space = doc.state.model.canvasIndex() orelse 0;
    _ = openInWindow(leaf, .{ .target = spaceTarget(space), .part = id }, space, false);
}

/// An empty part's view: what to start it with. C a canvas (in the part's
/// units), S a sketch in its own space.
pub fn partStartChooser(active: bool) void {
    var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .gravity_x = 0.5, .gravity_y = 0.4, .min_size_content = .{ .w = 340 } });
    defer col.deinit();
    if (active) partStartKeys(col.data());
    var tb: [96]u8 = undefined;
    dvui.labelNoFmt(@src(), std.fmt.bufPrint(&tb, "Start {s} with", .{doc.state.file_name}) catch "Start the part with", .{}, .{ .font = dvui.Font.theme(.heading), .margin = .{ .h = 8 } });
    var ub: [64]u8 = undefined;
    const sub = std.fmt.bufPrint(&ub, "A workspace for panels and text, in {s}", .{doc.state.model.units.symbol()}) catch "";
    if (startRow(.file_plus, "Canvas", sub, "C", 101, false, "")) startPartCanvas(doc.state.model.units);
    if (startRow(.file_plus, "Sketch", "Construction geometry, then ink, in its own tab", "S", 102, false, "")) sketch_session.newDrawing();
}

/// C and S while an empty part's view is active.
fn partStartKeys(wd: *dvui.WidgetData) void {
    if (filePromptOpen()) return;
    for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("part-start")) orelse continue;
        switch (inv.action) {
            kact("part-start.canvas") => startPartCanvas(doc.state.model.units),
            kact("part-start.sketch") => sketch_session.newDrawing(),
            else => continue,
        }
        e.handle(@src(), wd);
        dvui.refresh(null, @src(), null);
    }
}

// The project -------------------------------------------------------------------
//
// The top level (the owner, 2026-11-28): a folder holding its project file
// (graven-project.toml: graven_project), its parts and the files that go
// with them. One is open while any part is: a part made or opened alone
// is in an untitled project, held in memory until saved to a folder. Its
// home page, a view of its own, shows its name and information, its parts
// and files, and makes, loads or refers to parts and adds files and links.

pub var project: graven_project.Project = undefined;
pub var project_open = false;
/// Its folder, once saved or opened (owned); null while untitled.
pub var project_dir: ?[]u8 = null;

/// The project, made untitled if none is open.
fn ensureProject() void {
    if (project_open) return;
    project = .init(doc.state.gpa);
    project.name = "Untitled project";
    project_open = true;
    if (project_dir) |d| doc.state.gpa.free(d);
    project_dir = null;
}

/// Closes the project (its parts are closed already).
fn dropProject() void {
    link_states_stale = true;
    if (project_open) project.deinit();
    project_open = false;
    if (project_dir) |d| doc.state.gpa.free(d);
    project_dir = null;
}

// Every part is in a project (the owner, 2026-12-05) ---------------------------
//
// New work always starts as a project, its folder made at once in the
// projects folder, so autosave covers it from the first minute. A part
// opened from elsewhere (a self-contained part someone shared, an example)
// is brought into the open project: written into its folder, its images
// linked from images/, its 3D references (embedded STEP too) written into
// references/ and its fonts into fonts/. With no project open, one is made
// or chosen for it first. One project is open per running Graven.

/// Where new projects' folders go, from the config (`files.projects_folder`,
/// "~/" the home folder); owned.
var projects_folder_pref: ?[]u8 = null;

/// The folder new projects are made in: GRAVEN_PROJECTS, else the config's
/// choice, else Graven in the home folder's Documents (in the home folder
/// when it has none). Under the GUI's tests, a scratch folder.
fn projectsFolder(a: std.mem.Allocator) []const u8 {
    if (comptime builtin.is_test) return "/tmp/graven-gui-test/projects";
    if (platform.env("GRAVEN_PROJECTS")) |p| return p;
    if (projects_folder_pref) |p| return platform.expandHome(a, p);
    const h = platform.home() orelse return "Graven projects";
    const docs = std.fs.path.join(a, &.{ h, "Documents" }) catch return h;
    const has_docs = if (std.Io.Dir.cwd().openDir(dvui.io, docs, .{})) |d| blk: {
        var dd = d;
        dd.close(dvui.io);
        break :blk true;
    } else |_| false;
    return std.fs.path.join(a, &.{ if (has_docs) docs else h, "Graven" }) catch h;
}

/// The projects folder as the start screen shows it: the home folder as ~.
pub fn projectsFolderShown(a: std.mem.Allocator) []const u8 {
    const f = projectsFolder(a);
    const h = platform.home() orelse return f;
    if (std.mem.startsWith(u8, f, h) and f.len > h.len) return std.fmt.allocPrint(a, "~{s}", .{f[h.len..]}) catch f;
    return f;
}

/// A new project named after `name_in`, in a folder of its own in the
/// projects folder (" 2", " 3" … when the name is taken), its project file
/// written: the open project. Only with no part open. Whether it was made.
pub fn createProject(name_in: []const u8) bool {
    // No projects (Mnemopyx, 2026-12-15): a .gnf archive holds everything a
    // piece of work needs; nothing is made on disk until it is saved. The
    // in-memory list of open files stays.
    _ = name_in;
    ensureProject();
    return true;
}

fn createProjectFolder(name_in: []const u8) bool {
    if (doc.open_parts.items.len > 0) return false;
    const a = dvui.currentWindow().arena();
    const base = projectsFolder(a);
    // A folder's name: what a file system refuses made a space.
    const name = a.dupe(u8, std.mem.trim(u8, name_in, " .")) catch return false;
    for (name) |*c| if (std.mem.indexOfScalar(u8, "/\\:*?\"<>|", c.*) != null or c.* < 0x20) {
        c.* = ' ';
    };
    const stem = if (name.len > 0) name else "Untitled project";
    var k: usize = 1;
    const dir = while (k < 1000) : (k += 1) {
        const leaf = (if (k == 1) a.dupe(u8, stem) else std.fmt.allocPrint(a, "{s} {d}", .{ stem, k })) catch return false;
        const d = std.fs.path.join(a, &.{ base, leaf }) catch return false;
        std.Io.Dir.cwd().access(dvui.io, d, .{}) catch break d;
    } else return false;
    std.Io.Dir.cwd().createDirPath(dvui.io, dir) catch {
        tell(std.fmt.bufPrint(&status_buf, "A folder for the project could not be made in {s}. ", .{base}) catch "A folder for the project could not be made. ");
        return false;
    };
    dropProject();
    project = .init(doc.state.gpa);
    project_open = true;
    project.name = project.own(std.fs.path.basename(dir)) catch "Untitled project";
    project_dir = doc.state.gpa.dupe(u8, platform.absolutePath(dvui.io, a, dir) orelse dir) catch null;
    if (!writeProjectFile()) tell("The project file could not be written. ");
    if (projectFilePath(a)) |p| noteRecent(p);
    return true;
}

/// Whether `path` is inside folder `dir`.
fn pathInside(dir: []const u8, path: []const u8) bool {
    const a = dvui.currentWindow().arena();
    const abs: []const u8 = platform.absolutePath(dvui.io, a, path) orelse path;
    const rel = std.fs.path.relativeAlloc(a, "/", null, dir, abs) catch return false;
    return !(std.mem.startsWith(u8, rel, "..") or std.fs.path.isAbsolute(rel));
}

/// The current part kept in the project's folder: a new part, or one
/// brought in from elsewhere (`copy_in`), written there at once beside the
/// project file as `<stem>.gnf` (`stem` or its name), what it used
/// brought in with it, and listed in the project file; from then on it is
/// autosaved. A part already in the folder is only listed.
/// The current part's sheets moved out of it (Mnemopyx, 2026-12-13:
/// sheets live in projects; one move, after bindings): written as a
/// workbook of the project beside it (`<part>-sheets.gnf`), the part then
/// reading them there (legend and text sheets as bindings, build sheets as
/// the part's generators, every other link by the workbook's sheet IDs).
/// The part is left with changes to save. Nothing happens to a part with
/// no sheets, a workbook, or outside a project.
pub fn moveSheetsOut() void {
    if (!project_open or builtin.is_test) return;
    const dir = project_dir orelse return;
    if (doc.cur_part >= doc.open_parts.items.len or doc.hist.read_only) return;
    const m = &doc.state.model;
    if (!m.hasSheetsToMove()) return;
    const a = dvui.currentWindow().arena();
    var kb: [64]u8 = undefined;
    const stem = graven_project.keyFrom(&kb, partStem(doc.cur_part) orelse "part");
    const base = std.fmt.allocPrint(a, "{s}-sheets", .{stem}) catch return;
    const target = freePartName(a, dir, base) orelse return;
    const bytes = (layout.native.move.sheetsToWorkbook(doc.state.gpa, m, .{ .title = base }) catch {
        tell("Its sheets could not be moved to the project. ");
        return;
    }) orelse return;
    defer doc.state.gpa.free(bytes);
    if (!writeWhole(target, bytes)) {
        tell("Its sheets could not be written to the project. ");
        return;
    }
    const rel = projectRelative(a, target);
    const k = project.addPart(rel) catch return;
    project.parts.items[k].kind = .workbook;
    const number = project.parts.items[k].number;
    _ = writeProjectFile();
    // The workbook lent first, so the part's expressions find its sheets.
    sheet_view.files.syncLinkedSheets();
    const n = m.sheetsMoved(number) catch 0;
    doc.hist.reset(m) catch {};
    doc.hist.saved_lost = true;
    var nb: [160]u8 = undefined;
    tell(std.fmt.bufPrint(&nb, "Moved {d} sheet{s} to the project's workbook {s}: save this part to keep it so. ", .{ n, if (n == 1) "" else "s", std.fs.path.basename(target) }) catch "Its sheets moved to a workbook of the project. ");
}

pub fn keepPartInProject(stem_hint: ?[]const u8) void {
    // No projects: a file is kept where it is saved, when it is saved.
    if (true) return;
    const dir = project_dir orelse return;
    if (doc.cur_part >= doc.open_parts.items.len) return;
    const a = dvui.currentWindow().arena();
    const rec = doc.open_parts.items[doc.cur_part];
    if (doc.file_path == null or rec.copy_in) {
        // Where what it uses was found: beside its old file, or the
        // example it was copied from.
        const from = doc.file_path orelse doc.fonts_from;
        const from_dir: ?[]const u8 = if (from) |f| (a.dupe(u8, std.fs.path.dirname(f) orelse ".") catch null) else null;
        rec.copy_in = false;
        bringInReferences(from_dir, dir);
        if (from_dir) |fd| bringInFonts(fd, dir);
        // Its images as read, embedded, then linked from images/.
        embedLinkedImages();
        var kb: [64]u8 = undefined;
        const stem = graven_project.keyFrom(&kb, stem_hint orelse std.fs.path.stem(doc.state.file_name));
        const target = freePartName(a, dir, stem) orelse return;
        canvas_images.linkPartImages(dir);
        // A copy brought in starts its own history, so nothing it carried
        // (embedded STEP files, images) stays in the project's part.
        if (from != null) doc.hist.reset(&doc.state.model) catch {};
        if (!writeDocument(target)) return;
    }
    const rel = projectRelative(a, doc.file_path.?);
    if (project.partOf(rel) == null) {
        if (project.addPart(rel)) |k| {
            if (doc.state.model.workbook) project.parts.items[k].kind = .workbook;
        } else |_| {}
        _ = writeProjectFile();
    }
}

/// The part's 3D references brought into the project's `references/`: a
/// STEP file a self-contained part carries written out, a file beside the
/// part's old folder (`from_dir`) copied; each then linked by its path
/// there and listed in the project's files.
fn bringInReferences(from_dir: ?[]const u8, dir: []const u8) void {
    const a = dvui.currentWindow().arena();
    const m = &doc.state.model;
    const refs_dir = std.fs.path.join(a, &.{ dir, "references" }) catch return;
    var k: usize = 0;
    while (k < m.references3d.items.len) : (k += 1) {
        const r = m.references3d.items[k];
        var name = std.fs.path.basename(r.path);
        if (name.len == 0) name = std.fmt.allocPrint(a, "{s}.step", .{r.name}) catch continue;
        const target = std.fs.path.join(a, &.{ refs_dir, name }) catch continue;
        const rel = std.fmt.allocPrint(a, "references/{s}", .{name}) catch continue;
        if (r.data.len > 0) {
            std.Io.Dir.cwd().createDirPath(dvui.io, refs_dir) catch continue;
            std.Io.Dir.cwd().access(dvui.io, target, .{}) catch {
                if (!writeWhole(target, r.data)) continue;
            };
        } else {
            if (std.fs.path.isAbsolute(r.path)) continue;
            const fd = from_dir orelse continue;
            const src = std.fs.path.join(a, &.{ fd, r.path }) catch continue;
            if (pathInside(dir, src)) continue;
            std.Io.Dir.cwd().access(dvui.io, src, .{}) catch continue;
            std.Io.Dir.cwd().createDirPath(dvui.io, refs_dir) catch continue;
            std.Io.Dir.cwd().access(dvui.io, target, .{}) catch {
                std.Io.Dir.cwd().copyFile(src, std.Io.Dir.cwd(), target, dvui.io, .{}) catch continue;
            };
        }
        var c = r;
        c.path = rel;
        c.data = "";
        c.sha256 = "";
        act(.setReference3d, .{ r.id, c }) catch continue;
        noteProjectFile(rel, .other);
    }
}

/// The fonts in a `fonts/` folder beside the part's old file copied into
/// the project's `fonts/` (those not there already), each listed in the
/// project's files: a document names its fonts, so they are found there.
fn bringInFonts(from_dir: []const u8, dir: []const u8) void {
    const a = dvui.currentWindow().arena();
    const src_dir = std.fs.path.join(a, &.{ from_dir, "fonts" }) catch return;
    const dst_dir = std.fs.path.join(a, &.{ dir, "fonts" }) catch return;
    if (std.mem.eql(u8, src_dir, dst_dir)) return;
    var d = std.Io.Dir.cwd().openDir(dvui.io, src_dir, .{ .iterate = true }) catch return;
    defer d.close(dvui.io);
    var it = d.iterate();
    while (it.next(dvui.io) catch null) |entry| {
        if (entry.kind != .file) continue;
        const src = std.fs.path.join(a, &.{ src_dir, entry.name }) catch continue;
        const dst = std.fs.path.join(a, &.{ dst_dir, entry.name }) catch continue;
        std.Io.Dir.cwd().createDirPath(dvui.io, dst_dir) catch return;
        std.Io.Dir.cwd().access(dvui.io, dst, .{}) catch {
            std.Io.Dir.cwd().copyFile(src, std.Io.Dir.cwd(), dst, dvui.io, .{}) catch continue;
        };
        const ext = std.fs.path.extension(entry.name);
        const font = for ([_][]const u8{ ".otf", ".ttf", ".ttc", ".otc", ".woff", ".woff2" }) |e| {
            if (std.ascii.eqlIgnoreCase(ext, e)) break true;
        } else false;
        noteProjectFile(std.fmt.allocPrint(a, "fonts/{s}", .{entry.name}) catch continue, if (font) .font else .other);
    }
}

/// `rel` (relative to the project's folder) listed in its files, once.
fn noteProjectFile(rel: []const u8, role: graven_project.Role) void {
    for (project.files.items) |f| if (std.mem.eql(u8, f.path, rel)) return;
    var kb: [64]u8 = undefined;
    const key = project.own(graven_project.keyFrom(&kb, std.fs.path.stem(rel))) catch return;
    project.files.append(project.arena.allocator(), .{ .key = key, .path = project.own(rel) catch return, .role = role }) catch return;
    _ = writeProjectFile();
}

/// New work from the start screen: a new project, and in it a part with
/// its canvas in `units`, kept in the project's folder at once.
fn newProjectWork(units: layout.model.Units) void {
    if (!createProject("Untitled project")) return;
    createCanvas(units);
    keepPartInProject(null);
}

/// A part to open with no project open: one must be made or chosen for
/// it first (asked over the start screen). Owned.
var no_project_part: ?[]u8 = null;
/// The part to bring in once the project chosen for it has opened. Owned.
var part_after_project: ?[]u8 = null;
/// Opening a project's own listed parts, or one referred to: they stay
/// where they are, not copied in.
var open_in_place = false;
/// The project to open once the open one's parts are closed. Owned.
var switch_project_path: ?[]u8 = null;

fn askProjectFor(path: []const u8) void {
    if (no_project_part) |p| doc.state.gpa.free(p);
    no_project_part = doc.state.gpa.dupe(u8, path) catch null;
    dvui.refresh(null, @src(), null);
}

/// "This part is in no project": make one for it, or open one for it.
fn noProjectPrompt() void {
    const path = no_project_part orelse return;
    const saved_group = pushGroup("dialog.no-project");
    defer popGroup(saved_group);
    const c = region_rect;
    if (c.w <= 0 or c.h <= 0) return;
    const w: f32 = 500;
    const h: f32 = 180;
    var r: dvui.Rect = .{ .x = c.x + (c.w - w) / 2, .y = c.y + (c.h - h) / 2, .w = w, .h = h };
    var fw = dvui.floatingWindow(@src(), .{ .rect = &r, .resize = .none, .modal = true }, overlayOptions(14));
    defer fw.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(12) });
    defer body.deinit();
    dvui.label(@src(), "{s} needs a project", .{std.fs.path.basename(path)}, .{ .font = dvui.Font.theme(.heading) });
    var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .margin = .{ .y = 6 } });
    tl.addText(i18n.text("Every part is worked on in a project. Make a new project for it, or open a project to bring it into."), .{});
    tl.deinit();
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 10 } });
    defer row.deinit();
    keyButton(@src(), "cancel", 0, .{});
    keyButton(@src(), "open-a-project", 0, .{});
    keyButton(@src(), "make-a-project-for-it", 0, .{});
    var answer: ?bool = null;
    var answered = false;
    if (dialogAnswered(kact("dialog.confirm"))) {
        answer = true;
        answered = true;
    }
    if (dialogAnswered(kact("dialog.cancel"))) answered = true;
    // Enter makes a project for it; Esc leaves it.
    for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("dialog")) orelse continue;
        if (inv.action == kact("dialog.confirm")) {
            answer = true;
        } else if (inv.action != kact("dialog.cancel")) continue;
        e.handle(@src(), fw.data());
        answered = true;
    }
    if (answered) projectForPart(answer);
}

/// The answer to `noProjectPrompt`: a new project for the part (`true`),
/// a project to open for it (`false`), or neither (null).
fn projectForPart(make: ?bool) void {
    const path = no_project_part orelse return;
    no_project_part = null;
    defer doc.state.gpa.free(path);
    const m = make orelse return;
    if (m) {
        if (!createProject(std.fs.path.stem(path))) return;
        openDocument(path);
    } else {
        if (part_after_project) |p| doc.state.gpa.free(p);
        part_after_project = doc.state.gpa.dupe(u8, path) catch null;
        askForFile(.open_project);
    }
}

/// The project's name, as the Browser and its home page show it.
pub fn projectName() []const u8 {
    if (!project_open) return "Project";
    return if (project.name.len > 0) project.name else "Untitled project";
}

/// `path` relative to the project's folder (forward slashes), when it is
/// inside it or near it; else `path` as it is.
pub fn projectRelative(a: std.mem.Allocator, path: []const u8) []const u8 {
    const dir = project_dir orelse return path;
    const abs: []const u8 = platform.absolutePath(dvui.io, a, path) orelse return path;
    const rel = std.fs.path.relativeAlloc(a, "/", null, dir, abs) catch return path;
    for (rel) |*c| if (c.* == '\\') {
        c.* = '/';
    };
    return rel;
}

/// The project file's path, in its folder.
fn projectFilePath(a: std.mem.Allocator) ?[]const u8 {
    const dir = project_dir orelse return null;
    return std.fs.path.join(a, &.{ dir, graven_project.file_name }) catch null;
}

/// Writes the project file (the project has a folder). Whether written.
pub fn writeProjectFile() bool {
    const a = dvui.currentWindow().arena();
    const path = projectFilePath(a) orelse return false;
    const text = project.toText(doc.state.gpa) catch return false;
    defer doc.state.gpa.free(text);
    return writeWhole(path, text);
}

/// Saves the project to folder `dir`: each open part with no file of its
/// own into the folder itself, beside the project file (the owner,
/// 2026-12-04: parts sit at the project's root), then the project file,
/// listing every part (a part opened from elsewhere by reference, where it
/// is). A read-only part is listed but not written.
fn saveProjectTo(dir_in: []const u8) void {
    ensureProject();
    const a = dvui.currentWindow().arena();
    std.Io.Dir.cwd().createDirPath(dvui.io, dir_in) catch {
        tell("The project's folder could not be made there. ");
        return;
    };
    const dir: []const u8 = platform.absolutePath(dvui.io, a, dir_in) orelse dir_in;
    const next = doc.state.gpa.dupe(u8, dir) catch return;
    if (project_dir) |d| doc.state.gpa.free(d);
    project_dir = next;
    if (std.mem.eql(u8, project.name, "Untitled project")) project.name = project.own(std.fs.path.basename(dir)) catch project.name;
    const was = doc.cur_part;
    defer doc.switchPart(was);
    var skipped_read_only: usize = 0;
    for (0..doc.open_parts.items.len) |j| {
        doc.switchPart(j);
        if (doc.file_path == null or doc.open_parts.items[j].copy_in) {
            doc.open_parts.items[j].copy_in = false;
            var kb: [64]u8 = undefined;
            const stem = graven_project.keyFrom(&kb, doc.state.file_name);
            const target = freePartName(a, dir, stem) orelse continue;
            // In the project now: its images linked from its images/.
            canvas_images.linkPartImages(dir);
            if (!writeDocument(target)) continue;
        } else if (doc.hist.read_only) {
            if (doc.hist.isDirty()) skipped_read_only += 1;
        } else {
            if (canvas_images.partDir()) |pd| canvas_images.linkPartImages(pd);
            if (doc.hist.isDirty()) _ = writeDocument(doc.file_path.?);
        }
        const rel = projectRelative(a, doc.file_path.?);
        if (project.partOf(rel) == null) _ = project.addPart(rel) catch {};
    }
    if (!writeProjectFile()) {
        tell("The project file could not be written. ");
        return;
    }
    if (projectFilePath(a)) |p| noteRecent(p);
    tell(if (skipped_read_only > 0)
        (std.fmt.bufPrint(&status_buf, "The project is saved; {d} read-only part{s} with changes not written (Save as… writes a copy). ", .{ skipped_read_only, if (skipped_read_only == 1) "" else "s" }) catch "The project is saved. ")
    else
        "The project is saved. ");
}

/// `<dir>/<stem>.gnf`, or with " 2", " 3" … after the stem when a file
/// of that name is there already. From `a`.
fn freePartName(a: std.mem.Allocator, dir: []const u8, stem: []const u8) ?[]const u8 {
    var k: usize = 1;
    while (k < 1000) : (k += 1) {
        const name = (if (k == 1)
            std.fmt.allocPrint(a, "{s}/{s}{s}", .{ dir, stem, doc_ext })
        else
            std.fmt.allocPrint(a, "{s}/{s} {d}{s}", .{ dir, stem, k, doc_ext })) catch return null;
        std.Io.Dir.cwd().access(dvui.io, name, .{}) catch return name;
    }
    return null;
}

/// Opens the project in folder `path` (or whose project file `path` is):
/// its parts, each in a part of its own; the first's view shown.
fn openProject(path: []const u8) void {
    openProjectWith(path, null);
}

/// Opens the project at `path`: every part it lists, or (`only`, a part's
/// path) that part alone, the folder its project (the owner, 2026-12-15:
/// opening one file loads only it; the Browser shows what is loaded).
fn openProjectWith(path: []const u8, only: ?[]const u8) void {
    link_states_stale = true;
    const a = dvui.currentWindow().arena();
    const is_file = std.mem.eql(u8, std.fs.path.basename(path), graven_project.file_name);
    const dir = if (is_file) (std.fs.path.dirname(path) orelse ".") else path;
    const file = std.fs.path.join(a, &.{ dir, graven_project.file_name }) catch return;
    const text = std.Io.Dir.cwd().readFileAlloc(dvui.io, file, doc.state.gpa, .limited(1 << 24)) catch {
        tell("There is no project there (no graven-project.toml). ");
        return;
    };
    defer doc.state.gpa.free(text);
    const parsed = graven_project.parse(doc.state.gpa, text, null) catch {
        tell("The project file could not be read. ");
        return;
    };
    if (doc.open_parts.items.len > 0) {
        // One project at a time: the open one's parts are closed first
        // (each with unsaved changes asked about), then this opens.
        var p = parsed;
        p.deinit();
        if (switch_project_path) |sp| doc.state.gpa.free(sp);
        switch_project_path = doc.state.gpa.dupe(u8, path) catch return;
        leave(.switch_project);
        return;
    }
    dropProject();
    project = parsed;
    project_open = true;
    project_dir = doc.state.gpa.dupe(u8, platform.absolutePath(dvui.io, a, dir) orelse dir) catch null;
    noteRecent(file);
    var opened: usize = 0;
    open_in_place = true;
    if (only) |o| {
        open_in_place = false;
        tell(std.fmt.bufPrint(&status_buf, "In the project {s}. ", .{projectName()}) catch "");
        openDocument(o);
        return;
    }
    for (project.parts.items) |pt| {
        const p = std.fs.path.join(a, &.{ dir, pt.file }) catch continue;
        const before = doc.open_parts.items.len;
        openDocument(p);
        if (doc.open_parts.items.len > before) opened += 1;
    }
    open_in_place = false;
    if (opened == 0) {
        // A project with no parts yet: its home page.
        showHome();
    }
    tell(std.fmt.bufPrint(&status_buf, "Opened the project {s}: {d} part{s}. ", .{ projectName(), opened, if (opened == 1) "" else "s" }) catch "Opened the project. ");
    // A part waiting for a project: brought into this one.
    if (part_after_project) |pp| {
        part_after_project = null;
        defer doc.state.gpa.free(pp);
        openDocument(pp);
    }
}

/// Save project: in its folder, or a folder asked for.
fn saveProject() void {
    if (project_dir) |d| {
        const copy = dvui.currentWindow().arena().dupe(u8, d) catch return;
        saveProjectTo(copy);
    } else askForFile(.save_project);
}

/// The project's home page, in the active window (its tab there if it
/// has one).
pub fn showHome() void {
    ensureProject();
    for (0..docviews.max_views) |k| {
        if (vl.open[k] and vl.views[k].kind == .home) {
            vl.select(@intCast(k));
            return;
        }
    }
    if (doc.open_parts.items.len == 0) {
        resetViews();
        vl.views[0] = .{ .kind = .home };
        canvas_prompt = false;
        return;
    }
    const leaf = vl.leafOf(vl.active) orelse return;
    const nv = vl.addTab(vl.currentOf(leaf), .{ .kind = .home, .part = doc.curPartId() }) orelse {
        tell("No more viewports fit. ");
        return;
    };
    vl.select(nv);
}

/// A row of the home page: `label`, then a field for `value`; the text
/// typed when it changed.
fn homeField(label: []const u8, value: []const u8, id: usize, tag: []const u8) ?[]const u8 {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(label, @intCast(id)), .margin = .{ .y = 2 } });
    defer row.deinit();
    dvui.labelNoFmt(@src(), i18n.text(label), .{}, .{ .min_size_content = .{ .w = 110 }, .gravity_y = 0.5 });
    checkElement(tag, .field, label);
    var te = dvui.textEntry(@src(), .{ .text_initial = value }, .{ .expand = .horizontal, .tag = tag });
    defer te.deinit();
    const focused = dvui.focusedWidgetId() == te.data().id;
    if (focused) home_focus = te.data().id;
    // Accepted by Enter or by leaving the field; until then, typing.
    const left = !focused and home_focus == te.data().id;
    if (left) home_focus = null;
    const now = te.textGet();
    if ((te.enter_pressed or left) and !std.mem.eql(u8, now, value)) {
        return dvui.currentWindow().arena().dupe(u8, now) catch null;
    }
    // Not being typed in: it shows the project as it is.
    if (!focused and !std.mem.eql(u8, now, value)) te.textSet(value, false);
    return null;
}

/// The home page's field last typed in.
var home_focus: ?dvui.Id = null;

/// The project's home page: its name and information, its parts (a click
/// shows one; those not open open), its files and links, and what adds to
/// it.
fn homeView() void {
    ensureProject();
    const saved_group = pushGroup("project");
    defer popGroup(saved_group);
    var scroll = dvui.scrollArea(@src(), .{ .horizontal = .none }, .{ .expand = .both, .background = true, .color_fill = .{ .color = colors.desk } });
    defer scroll.deinit();
    var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .gravity_x = 0.5, .min_size_content = .{ .w = 560 }, .max_size_content = .width(720), .padding = .{ .y = 28, .h = 28 } });
    defer col.deinit();
    dvui.labelNoFmt(@src(), projectName(), .{}, .{ .font = dvui.Font.theme(.title).larger(4), .margin = .{ .h = 4 } });
    const where = project_dir orelse "Not saved yet: Save project puts it in a folder of its own";
    dvui.labelNoFmt(@src(), where, .{}, .{ .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.6) }, .margin = .{ .h = 14 } });

    var changed = false;
    if (homeField("Name", project.name, 1, "project.name")) |v| {
        project.name = project.own(v) catch project.name;
        changed = true;
    }
    if (homeField("Description", project.description, 2, "project.description")) |v| {
        project.description = project.own(v) catch project.description;
        changed = true;
    }
    {
        var ab: [512]u8 = undefined;
        var w: std.Io.Writer = .fixed(&ab);
        for (project.authors, 0..) |au, i| w.print("{s}{s}", .{ if (i > 0) ", " else "", au }) catch {};
        if (homeField("Authors", w.buffered(), 3, "project.authors")) |v| {
            var list: std.ArrayList([]const u8) = .empty;
            var it = std.mem.splitScalar(u8, v, ',');
            while (it.next()) |x| {
                const t = std.mem.trim(u8, x, " ");
                if (t.len > 0) list.append(project.arena.allocator(), project.own(t) catch continue) catch {};
            }
            project.authors = list.items;
            changed = true;
        }
    }
    if (homeField("License", project.licence, 4, "project.licence")) |v| {
        project.licence = project.own(v) catch project.licence;
        changed = true;
    }
    if (homeField("Version", project.version, 5, "project.version")) |v| {
        project.version = project.own(v) catch project.version;
        changed = true;
    }
    // Written at once when it has a folder; else with Save project.
    if (changed and project_dir != null) _ = writeProjectFile();

    homeHeading("Parts", 10);
    {
        // Every part open, and those the project lists that are not.
        for (doc.open_parts.items, 0..) |op, j| {
            var lb: [160]u8 = undefined;
            const name = partName(j);
            const file = if (j == doc.cur_part) doc.file_path else op.parked.file_path;
            const is_book = if (j == doc.cur_part) doc.state.model.workbook else op.parked.state.model.workbook;
            const text = std.fmt.bufPrint(&lb, "{s}{s}{s}{s}", .{ name, if (is_book) "  ·  workbook" else "", if (file != null) "  ·  " else "  ·  not saved", if (file) |f| projectRelative(dvui.currentWindow().arena(), f) else "" }) catch name;
            if (homeRow(.file, text, listTag("project.parts", name), @intCast(op.id), 100 + j)) {}
        }
        for (project.parts.items, 0..) |pt, k| {
            if (projectPartOpen(pt.file)) continue;
            var lb: [160]u8 = undefined;
            const text = std.fmt.bufPrint(&lb, "{s}{s}  ·  not open", .{ pt.file, if (pt.kind == .workbook) "  ·  workbook" else "" }) catch pt.file;
            _ = homeRow(.folder_open, text, listTag("project.listed", pt.key), @intCast(k), 300 + k);
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
        defer row.deinit();
        keyButton(@src(), "new-part", 0, .{});
        keyButton(@src(), "load-part", 0, .{});
        keyButton(@src(), "reference-part", 0, .{});
    }
    homeHeading("Files and links", 11);
    for (project.files.items, 0..) |f, k| {
        var lb: [200]u8 = undefined;
        _ = homeRow(.file, std.fmt.bufPrint(&lb, "{s}  ·  {s}{s}{s}", .{ f.path, @tagName(f.role), if (f.licence.len > 0) "  ·  " else "", f.licence }) catch f.path, listTag("project.files", f.key), @intCast(k), 500 + k);
    }
    const states = linkStates();
    for (project.links.items, 0..) |l, k| {
        var lb: [300]u8 = undefined;
        const st: []const u8 = if (links.busy()) "fetching…" else if (k < states.len) switch (states[k]) {
            .ok => "linked, fetched and checked",
            .missing => "linked, not fetched",
            .unpinned => "linked, not fetched (pinned when fetched)",
            .mismatch => "linked: the copy fetched does not match its SHA-256, not used",
        } else "linked";
        _ = homeRow(.file, std.fmt.bufPrint(&lb, "{s}  ·  {s}  ·  {s}", .{ l.uri, @tagName(l.role), st }) catch l.uri, listTag("project.links", l.key), @intCast(k), 700 + k);
    }
    if (project.files.items.len == 0 and project.links.items.len == 0) {
        dvui.labelNoFmt(@src(), "None yet: fonts and other files shipped with the project, or linked where they cannot be.", .{}, .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.6) } });
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
        defer row.deinit();
        keyButton(@src(), "add-file", 0, .{});
        keyButton(@src(), "add-link", 0, .{});
        for (states) |st| {
            if (st != .ok and !links.busy()) {
                keyButton(@src(), "fetch-links", 0, .{});
                break;
            }
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 18 } });
        defer row.deinit();
        keyButton(@src(), "save-project", 0, .{});
    }
}

fn homeHeading(text: []const u8, id: usize) void {
    dvui.labelNoFmt(@src(), text, .{}, .{ .id_extra = title_bar.nameId(text, @intCast(id)), .font = dvui.Font.theme(.heading), .margin = .{ .y = 18, .h = 6 } });
}

/// A list row of the home page; whether it was clicked (pushed as the
/// tag's button event, with `arg`).
fn homeRow(comptime i: icons.Icon, text: []const u8, tag: []const u8, arg: i32, id: usize) bool {
    recordDrawn(tag, arg);
    var bw: dvui.ButtonWidget = undefined;
    bw.init(@src(), .{}, .{ .id_extra = title_bar.nameId(text, @intCast(id)), .expand = .horizontal, .tag = tag, .margin = .all(1), .padding = .{ .x = 6, .w = 6, .y = 4, .h = 4 }, .corners = .all(5) });
    bw.processEvents();
    bw.drawBackground();
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        icons.image(@src(), i, 18, 0, null);
        dvui.labelNoFmt(@src(), text, .{}, .{ .gravity_y = 0.5, .padding = .{ .x = 8 } });
    }
    const clicked = bw.clicked();
    if (clicked) pushButtonEvent(tag, arg);
    bw.drawFocus();
    bw.deinit();
    return clicked;
}

/// Whether the part file `rel` (relative to the project's folder) is open.
fn projectPartOpen(rel: []const u8) bool {
    const a = dvui.currentWindow().arena();
    for (doc.open_parts.items, 0..) |op, j| {
        const f = (if (j == doc.cur_part) doc.file_path else op.parked.file_path) orelse continue;
        if (std.mem.eql(u8, projectRelative(a, f), rel)) return true;
    }
    return false;
}

/// Adds file `path` to the project (its role from its extension), by its
/// path relative to the folder.
fn addProjectFile(path: []const u8) void {
    ensureProject();
    const a = dvui.currentWindow().arena();
    const ext = std.fs.path.extension(path);
    const role: graven_project.Role = for ([_][]const u8{ ".otf", ".ttf", ".ttc", ".otc", ".woff", ".woff2" }) |e| {
        if (std.ascii.eqlIgnoreCase(ext, e)) break .font;
    } else if (std.ascii.eqlIgnoreCase(ext, ".svg")) .figure else if (std.ascii.eqlIgnoreCase(ext, ".png") or std.ascii.eqlIgnoreCase(ext, ".jpg")) .image else if (std.ascii.eqlIgnoreCase(ext, ".csv")) .sheet else .other;
    const rel = projectRelative(a, path);
    var kb: [64]u8 = undefined;
    const key = project.own(graven_project.keyFrom(&kb, std.fs.path.stem(path))) catch return;
    project.files.append(project.arena.allocator(), .{ .key = key, .path = project.own(rel) catch return, .role = role }) catch return;
    if (project_dir != null) _ = writeProjectFile();
    tell("Added to the project's files. ");
}

/// Adds a link to a file distributed separately (by URI).
fn addProjectLink(uri: []const u8) void {
    ensureProject();
    const base = std.fs.path.basename(uri);
    var kb: [64]u8 = undefined;
    const key = project.own(graven_project.keyFrom(&kb, std.fs.path.stem(base))) catch return;
    const ext = std.fs.path.extension(base);
    const font = for ([_][]const u8{ ".otf", ".ttf", ".ttc", ".woff", ".woff2" }) |e| {
        if (std.ascii.eqlIgnoreCase(ext, e)) break true;
    } else false;
    project.links.append(project.arena.allocator(), .{ .key = key, .uri = project.own(uri) catch return, .role = if (font) .font else .other }) catch return;
    link_states_stale = true;
    if (project_dir != null) _ = writeProjectFile();
    tell("Linked: the file is not shipped with the project. ");
}

/// What the cache holds for each of the project's links, worked out again
/// only when something may have changed it (a file read and hashed each).
var link_states: std.ArrayList(graven_project.LinkState) = .empty;
var link_states_stale = true;

fn linkStates() []const graven_project.LinkState {
    if (!link_states_stale and link_states.items.len == project.links.items.len) return link_states.items;
    link_states_stale = false;
    link_states.clearRetainingCapacity();
    const cache = platform.appDir(doc.state.gpa, .cache) catch null;
    defer if (cache) |c| doc.state.gpa.free(c);
    for (project.links.items) |l| {
        const st: graven_project.LinkState = if (cache) |c| graven_project.linkState(doc.state.gpa, dvui.io, c, l) else if (l.sha256.len == 0) .unpinned else .missing;
        link_states.append(doc.state.gpa, st) catch break;
    }
    return link_states.items;
}

/// Fetches the project's links not yet in the cache (or not matching it).
fn fetchLinks() void {
    const a = dvui.currentWindow().arena();
    const cache = platform.appDir(a, .cache) catch {
        tell("There is no cache folder to fetch into. ");
        return;
    };
    const states = linkStates();
    var todo: std.ArrayList(links.Job) = .empty;
    for (project.links.items, 0..) |l, k| {
        if (k < states.len and states[k] == .ok) continue;
        todo.append(a, .{ .key = l.key, .uri = l.uri, .role = l.role, .sha256 = l.sha256 }) catch return;
    }
    if (todo.items.len == 0) {
        tell("Every linked file is fetched and checked. ");
        return;
    }
    if (links.start(dvui.io, cache, todo.items)) tell("Fetching the linked files… ");
}

/// Takes in a fetch's outcomes: unpinned links pinned to what came, the
/// project file written, and every part's fonts looked for again.
fn linksFetched(done: []const links.Outcome) void {
    link_states_stale = true;
    var got: usize = 0;
    var pinned = false;
    var first_why: ?[]const u8 = null;
    var first_key: []const u8 = "";
    for (done) |o| {
        const hash = o.sha256 orelse {
            if (first_why == null) {
                first_why = o.why;
                first_key = o.key;
            }
            continue;
        };
        got += 1;
        for (project.links.items) |*l| if (std.mem.eql(u8, l.key, o.key) and l.sha256.len == 0) {
            l.sha256 = project.own(hash) catch l.sha256;
            pinned = true;
        };
    }
    if (pinned and project_dir != null) _ = writeProjectFile();
    // The fonts fetched are in folders the parts look in: load them again.
    if (got > 0) {
        const was = doc.cur_part;
        for (0..doc.open_parts.items.len) |j| {
            doc.switchPart(j);
            doc.doc_fonts_loaded = false;
        }
        doc.switchPart(was);
    }
    if (first_why) |why|
        tell(std.fmt.bufPrint(&status_buf, "Fetched {d} of {d} linked files; {s}: {s}. ", .{ got, done.len, first_key, why }) catch "Some linked files could not be fetched. ")
    else
        tell(std.fmt.bufPrint(&status_buf, "Fetched and checked {d} linked file{s}. ", .{ got, if (got == 1) "" else "s" }) catch "Fetched the linked files. ");
    dvui.refresh(null, @src(), null);
}

fn init(win: *dvui.Window) !void {
    const gpa = win.gpa;
    // Fallback extents of what only the GUI measures (older Gravens draw
    // them for kinds they do not handle).
    layout.model.Model.extent_hook = canvas_unhandled.extentHook;
    // The part's own globals as they start: a new part's.
    doc.takeFreshGlobals();
    title_bar.initWindowFrame(win);
    // Match the desktop now, then follow its changes.
    main_window = win;
    // The whole interface in DejaVu Sans (`ui_fonts`, set with the theme in
    // `applyDesktop`); fields and cells say so too.
    ghost_pane.field_family = "DejaVu Sans";
    const settings = desktop.read(gpa, dvui.io);
    applyDesktop(win, settings);
    desktop.watch(dvui.io, settings, wakeGui);
    doc.state = .{ .gpa = gpa, .model = .init(gpa), .flat = .{ .arena = .init(gpa) } };
    doc.hist = .init(gpa);
    doc.doc_generation = doc.nextGeneration();
    initWriter();
    // Work starts on a canvas, not a worksheet: the user picks its units.
    doc.state.model.has_sheet = false;
    const installed: []Font = listFonts(gpa) catch &.{};
    if (std.Io.Dir.cwd().access(dvui.io, example_font, .{})) |_| {
        const fonts = try gpa.alloc(Font, installed.len + 1);
        fonts[0] = .{ .name = "Inter Medium (examples)", .path = example_font, .family = "Inter", .style = "Medium" };
        @memcpy(fonts[1..], installed);
        gpa.free(installed);
        doc.state.fonts = fonts;
    } else |_| {
        doc.state.fonts = installed;
    }
    doc.state.font_choice = defaultFont(doc.state.fonts);
    loadPrefs();
    // The screen's colour profile, then the display correction the config
    // (or GRAVEN_DISPLAY) sets.
    if (dvui.backend.kind == .sdl3) {
        screen_profile.load(win.backend.impl.window);
        screen_profile.startWatching();
        gpu.report();
    }
    applyDesktop(win, desk);
    // This version's news for the start screen: the cache at once, a
    // fetch (at most daily) on a thread of its own.
    startMotd();
}

/// The start screen's news in the interface's language: its own message
/// where there is one, down the language's chain (motd.zig).
fn startMotd() void {
    var chain: [10][]const u8 = undefined;
    var n: usize = 0;
    if (ui_lang.find(ui_lang.tag) == null and !std.mem.eql(u8, ui_lang.tag, "en-US") and !std.mem.eql(u8, ui_lang.tag, "en")) {
        chain[n] = ui_lang.tag;
        n += 1;
    }
    for (ui_lang.chain[0..ui_lang.chain_len]) |c| if (n < chain.len) {
        chain[n] = c.tag;
        n += 1;
    };
    motd.start(doc.state.gpa, dvui.io, layout.version, ui_lang.tag, chain[0..n]);
}

/// Asking for a new canvas's units, before anything is drawn.
pub var canvas_prompt = true;
/// The units the last canvas was made in: the next one's default. (Kept
/// for the session; shared preferences will keep it across sessions.)
pub var last_units: layout.model.Units = .mm;

/// The part of the canvas a new one first shows, mm: its origin near the
/// bottom left.
pub const canvas_default_box: geom.Box = .{ .x0 = -15, .y0 = -15, .x1 = 185, .y1 = 120 };

/// The shown workspace, as a parent, if the document is a canvas.
pub fn shownParent() ?Parent {
    if (doc.shown_space >= doc.state.model.spaces.items.len) return null;
    return .{ .space = doc.shown_space };
}

/// The context for empty space: the shown workspace on a canvas, else the
/// worksheet.
pub fn workspaceContext() Context {
    return if (shownParent() != null) .{ .space = doc.shown_space } else .worksheet;
}

/// Whether what is directly in parent `p` can be picked: its layer (a
/// panel's own, a workspace's base layer) shown and not locked.
pub fn parentLayerOpen(p: Parent) bool {
    if (doc.state.model.spaces.items.len == 0) return true;
    return switch (p) {
        .space => |si| si < doc.state.model.spaces.items.len and canvas_layers.layerOpen(si, doc.state.model.spaces.items[si].base_layer),
        .panel => |pi| canvas_layers.layerOpen(doc.state.model.spaceOf(pi), canvas_layers.panelLayer(pi)),
    };
}

/// The context for parent `p`: its workspace or its panel.
pub fn parentContext(p: Parent) Context {
    return switch (p) {
        .space => |si| .{ .space = si },
        .panel => |pi| .{ .panel = pi },
    };
}

/// Whether parent `p` is shown: the shown workspace, or a panel in it.
pub fn shownIn(p: Parent) bool {
    return switch (p) {
        .space => |si| si == doc.shown_space,
        .panel => |pi| shownPanel(pi),
    };
}

/// The placed content of parent `p` (see `State.solved`), if placed.
pub fn placedOf(p: Parent) ?*const layout.place.Placed {
    if (!doc.state.model.hasParent(p)) return null;
    const k = doc.state.model.parentSlot(p);
    return if (k < doc.state.solved.items.len) &doc.state.solved.items[k] else null;
}

/// Whether panel `pi` is shown: it lives in the shown space (a worksheet
/// document shows every panel).
pub fn shownPanel(pi: usize) bool {
    if (doc.state.model.spaces.items.len == 0) return true;
    return doc.state.model.spaceOf(pi) == doc.shown_space;
}

/// Shows the space the context belongs to.
fn followContext() void {
    if (doc.state.model.spaces.items.len == 0) return;
    const pi: ?Parent = switch (doc.state.context) {
        .space => |si| .{ .space = si },
        .panel => |pi| .{ .panel = pi },
        .art => |l| .{ .panel = l.panel },
        .region => |r| r.parent,
        .row => |r| r.parent,
        .grid => |g| g.parent,
        .tile => |id| if (findTile(id)) |f| f.parent else null,
        .group => |g| {
            if (doc.state.model.spaceOfId(g)) |sp| doc.shown_space = sp;
            return;
        },
        .view => |v| {
            doc.shown_space = v.space;
            return;
        },
        .layer => |l| {
            doc.shown_space = l.space;
            return;
        },
        .image => |im| {
            doc.shown_space = im.space;
            return;
        },
        else => null,
    };
    if (pi) |p| if (doc.state.model.hasParent(p)) {
        doc.shown_space = doc.state.model.spaceOfParent(p);
    };
    if (doc.shown_space >= doc.state.model.spaces.items.len) doc.shown_space = 0;
}

/// Whether the document is an open canvas (no sheet).
pub fn openCanvas() bool {
    return !doc.state.model.has_sheet;
}

/// The units lengths are shown and typed in: the sheet's, or the canvas's.
pub fn docUnits() layout.model.Units {
    return if (doc.state.model.has_sheet) doc.state.model.sheet.units else doc.state.model.units;
}

/// Starts over with an empty document and asks for the new canvas's units.
fn newCanvas() void {
    doc.label_store.forget();
    // Nothing of the last document's clicks or editing carries over: a
    // first click in the new one picks, not "again, further out".
    doc.last_click = null;
    canvas_select.hunt_clear();
    doc.canvas_eq = null;
    // Ids may repeat in another document: no slot is remembered.
    doc.expr_track = .none;
    resetViews();
    setFilePath(null);
    clearPlaced();
    forgetThreads();
    doc.state.model.deinit();
    doc.state.model = .init(doc.state.gpa);
    doc.state.model.has_sheet = false;
    if (doc.state.labels) |*l| l.clear();
    doc.state.label_style = null;
    doc.state.label_style_set = false;
    doc.state.context = .worksheet;
    doc.state.tool = .select;
    doc.state.drag = null;
    doc.state.moving = null;
    doc.state.placed_rev = std.math.maxInt(u64);
    doc.track_cursor = null;
    doc.state.view = originView();
    canvas_prompt = true;
    doc.shown_space = 0;
    doc.selection.clearRetainingCapacity();
}

/// A new part, started with a canvas in `units`, the canvas the context.
fn createCanvas(units: layout.model.Units) void {
    newPart(units);
    startPartCanvas(units);
}

// The start screen ---------------------------------------------------------
//
// Before there is a document, none of the canvas's interface shows: the
// window's middle is a splash (Graven's mark, name, version, licence), with
// two panes over it. On the left, the message of the day (news for this
// version, fetched and cached: motd.zig); on the right (the owner,
// 2026-12-04), what to start with: New part (a part with its canvas: the
// part's interface, sketches added from there), Open recent (files opened
// or saved lately, read-only ones such as the examples left out), Open
// file… (a part, or a project: its folder or its project file), and the
// examples, a scrolling list by their titles, their descriptions as
// tooltips (both metadata in the files, `history.Meta`). Since 2026-12-05
// (the owner: every part is in a project) New part is New project, its
// folder made at once in the projects folder, and the use cases and the
// examples each start a new project too. Single keys: M
// (I: in inches), O, and 1 to 9 for the recent files; D display
// correction, from a faint button under the splash.

const start_pane_width = 300;

/// What the splash says the licence is (LICENSE: the libraries LGPL, the
/// applications AGPL).
const licence_text = "License: AGPL-3.0 (libraries LGPL-3.0)";

/// Files opened or saved lately, the latest first (absolute paths), kept
/// in the local config as `files.recent`.
var recent_files: std.ArrayList([]u8) = .empty;
const recent_max = 9;

fn loadRecent(ps: *const settings_file.Store) void {
    const v = ps.get("files.recent") orelse return;
    if (v != .array) return;
    for (v.array) |x| {
        if (x != .string or recent_files.items.len >= recent_max) continue;
        // Read-only files (the examples) are not recent files.
        if (fileIsReadOnly(x.string)) continue;
        recent_files.append(doc.state.gpa, doc.state.gpa.dupe(u8, x.string) catch continue) catch {};
    }
}

/// Puts `path` first in the recent files, and writes them out. A
/// read-only file (an example) is left out.
fn noteRecent(path: []const u8) void {
    if (fileIsReadOnly(path)) return;
    const full = platform.absolutePath(dvui.io, doc.state.gpa, path);
    defer if (full) |r| doc.state.gpa.free(r);
    const abs: []const u8 = full orelse path;
    var k: usize = 0;
    while (k < recent_files.items.len) {
        if (std.mem.eql(u8, recent_files.items[k], abs)) {
            doc.state.gpa.free(recent_files.orderedRemove(k));
        } else k += 1;
    }
    recent_files.insert(doc.state.gpa, 0, doc.state.gpa.dupe(u8, abs) catch return) catch return;
    while (recent_files.items.len > recent_max) doc.state.gpa.free(recent_files.pop().?);
    const ps = &(prefs_store orelse return);
    const a = dvui.currentWindow().arena();
    const vals = a.alloc(settings_file.Value, recent_files.items.len) catch return;
    for (recent_files.items, vals) |f, *v| v.* = .{ .string = f };
    ps.put("files.recent", .{ .array = vals }, .local);
    if (ps.save(dvui.io)) |msg| tell(msg);
}

/// Opens recent file `k`; one no longer there is dropped from the list.
fn openRecent(k: usize) void {
    if (k >= recent_files.items.len) return;
    const path = recent_files.items[k];
    std.Io.Dir.cwd().access(dvui.io, path, .{}) catch {
        tell("That file is no longer there: it is taken off the list. ");
        doc.state.gpa.free(recent_files.orderedRemove(k));
        return;
    };
    const copy = dvui.currentWindow().arena().dupe(u8, path) catch return;
    openFile(copy);
}

/// Opens what `path` names: a project (its folder, or its project file)
/// as a project, else a part (with its project, when it is in one).
fn openFile(path: []const u8) void {
    const trimmed = std.mem.trimEnd(u8, path, "/\\");
    const p = if (trimmed.len > 0) trimmed else path;
    if (std.mem.eql(u8, std.fs.path.basename(p), graven_project.file_name)) {
        tell("Graven has no projects any more: open a .gnf file. ");
        return;
    }
    if (std.Io.Dir.cwd().openDir(dvui.io, p, .{})) |d| {
        var dir = d;
        dir.close(dvui.io);
        tell("That is a folder: open a .gnf file. ");
        return;
    } else |_| {}
    openDocument(p);
}

fn startScreen() void {
    var area = dvui.box(@src(), .{}, .{ .expand = .both, .background = true, .color_fill = .{ .color = colors.desk } });
    defer area.deinit();
    const ns = dvui.windowNaturalScale();
    const ar = area.data().contentRectScale().r;
    // Prompts (Open) centre on it.
    doc.canvas_rect = .{ .x = ar.x / ns, .y = ar.y / ns, .w = ar.w / ns, .h = ar.h / ns };
    region_rect = doc.canvas_rect;
    if (motd.poll()) dvui.refresh(null, @src(), null);
    // While the news is being fetched, look again now and then: nothing
    // else wakes an idle window.
    if (motd.busy() and dvui.timerDoneOrNone(area.data().id)) dvui.timer(area.data().id, 300_000);
    startKeys(area.data());
    // No part is shown: no use case's steps either.
    guide = null;
    // With no viewport tabs (Mnemopyx, 2026-12-15): the news where the
    // Browser docks, recent and example projects where Properties docks,
    // the splash behind, with what to start between them.
    const g: f32 = overlay_gap;
    const t: f32 = tab_size;
    const lw = tree_pane.size;
    const rw = props_pane.size;
    const h = @max(120, ar.h / ns - 2 * g);
    {
        const mid_x = t + lw + 2 * g;
        const mid_w = @max(320, ar.w / ns - mid_x - rw - t - 2 * g);
        var mid = dvui.box(@src(), .{ .dir = .vertical }, .{ .rect = .{ .x = mid_x, .y = g, .w = mid_w, .h = h } });
        defer mid.deinit();
        var scroll = dvui.scrollArea(@src(), .{ .horizontal = .none }, .{ .expand = .both, .background = false });
        defer scroll.deinit();
        splash();
        workspaceCards(mid_w - 8);
        startTabs(mid_w - 8);
    }
    {
        var left = dvui.box(@src(), .{ .dir = .vertical }, startPaneOptions(1, .{ .x = t, .y = g, .w = lw, .h = h }));
        defer left.deinit();
        motdPane();
    }
    {
        var right = dvui.box(@src(), .{ .dir = .vertical }, startPaneOptions(2, .{ .x = @max(g, ar.w / ns - rw - t), .y = g, .w = rw, .h = h }));
        defer right.deinit();
        startChoices();
    }
}

fn startPaneOptions(id: usize, r: dvui.Rect) dvui.Options {
    return overlayOptions(id).override(.{ .rect = r, .padding = .all(14) });
}

/// View › Display correction… (or D on the start screen) is open.
pub var display_window = false;
var display_window_shown = false;

/// The display correction window: midtones (gamma) and the brightest the
/// interface gets (white), live, with a gauge to judge them by. Esc or
/// Close closes it; Reset puts both back to 1.
fn displayWindow() void {
    const saved_group = pushGroup("dialog.display");
    defer popGroup(saved_group);
    if (!display_window) {
        display_window_shown = false;
        return;
    }
    // The profile files on this machine, looked for as it opens.
    if (!display_window_shown) {
        display_window_shown = true;
        findScreenProfiles();
    }
    const win = dvui.currentWindow();
    const ws = win.rect_pixels;
    const ns = dvui.windowNaturalScale();
    const w: f32 = 480;
    const h: f32 = 456;
    var r: dvui.Rect = .{ .x = (ws.w / ns - w) / 2, .y = (ws.h / ns - h) / 2, .w = w, .h = h };
    // Opaque: the gauge is judged against nothing showing through.
    var fw = dvui.floatingWindow(@src(), .{ .rect = &r, .resize = .none }, overlayOptions(14).override(.{ .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) } }));
    defer fw.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(14) });
    defer body.deinit();
    dvui.labelNoFmt(@src(), "Display correction", .{}, .{ .font = dvui.Font.theme(.heading) });
    const ink = dvui.themeGet().color(.window, .text);
    {
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .padding = .{ .y = 4, .h = 8 } });
        tl.addText(i18n.text("For a screen that shows Graven too bright or washed out. The screen's color profile converts every color first; Midtones above 1 then darken grays and deepen color, and Brightest lowers white. Kept for this machine; exports are not affected."), .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = ink.opacity(0.75) } });
        tl.deinit();
    }
    {
        var buf: [96]u8 = undefined;
        dvui.label(@src(), "Drawn through {s}", .{gpu.describe(&buf)}, .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = ink.opacity(0.75) }, .padding = .{ .h = 6 } });
    }
    var close = false;
    for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("dialog")) orelse continue;
        if (inv.action != kact("dialog.cancel")) continue;
        close = true;
        e.handle(@src(), fw.data());
    }
    var dc = display.get();
    const before = dc;
    screenProfileChoice();
    displayGauge();
    displaySlider("Midtones", &dc.gamma, display.gamma_min, display.gamma_max, 1);
    displaySlider("Brightest", &dc.white, display.white_min, display.white_max, 2);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 10 } });
        defer row.deinit();
        keyButton(@src(), "screen-size", 0, .{});
        keyButton(@src(), "reset", 0, .{});
        keyButton(@src(), "close", 0, .{});
    }
    if (!std.meta.eql(dc, before)) {
        display.set(dc);
        applyDesktop(win, desk);
        dvui.refresh(null, @src(), null);
    }
    if (close) {
        display_window = false;
        dvui.refresh(null, @src(), null);
    }
}

/// Loads the chosen screen profile again and redraws every colour by it.
fn reloadScreenProfile() void {
    if (dvui.backend.kind != .sdl3) return;
    const win = dvui.currentWindow();
    screen_profile.load(win.backend.impl.window);
    applyDesktop(win, desk);
    dvui.refresh(null, @src(), null);
}

/// The profile files found on this machine, for the Display correction
/// window: looked for when it opens.
var found_profiles: []const screen_profile.Found = &.{};
var found_profiles_arena: ?std.heap.ArenaAllocator = null;

fn findScreenProfiles() void {
    if (found_profiles_arena) |*ar| ar.deinit();
    found_profiles_arena = std.heap.ArenaAllocator.init(doc.state.gpa);
    found_profiles = screen_profile.findProfiles(found_profiles_arena.?.allocator());
}

/// The screen profile choice: the system's, none, a file found on this
/// machine, or another file (the file prompt).
fn screenProfileChoice() void {
    const a = dvui.currentWindow().arena();
    var names: std.ArrayList([]const u8) = .empty;
    names.append(a, "The system's") catch return;
    names.append(a, "None (an sRGB screen)") catch return;
    var choice: usize = switch (screen_profile.get()) {
        .system => 0,
        .none => 1,
        .file => 0,
    };
    var chosen_listed = false;
    for (found_profiles, 0..) |f, i| {
        names.append(a, std.fmt.allocPrint(a, "{s} ({s})", .{ f.name, std.fs.path.basename(f.path) }) catch f.name) catch return;
        if (screen_profile.get() == .file and std.mem.eql(u8, f.path, screen_profile.file())) {
            choice = 2 + i;
            chosen_listed = true;
        }
    }
    // A file chosen that is not among those found: shown as it is.
    if (screen_profile.get() == .file and !chosen_listed) {
        choice = names.items.len;
        names.append(a, std.fs.path.basename(screen_profile.file())) catch return;
    }
    const other = names.items.len;
    names.append(a, "Other file…") catch return;
    const before = choice;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
        defer row.deinit();
        propName(asElement("dialog.display.profile"));
        _ = tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal });
    }
    {
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .padding = .{ .y = 2, .h = 4 } });
        tl.addText(screen_profile.status(), .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.75) } });
        tl.deinit();
    }
    if (choice == before) return;
    if (choice == other) {
        askForFile(.open_profile);
        return;
    }
    if (choice == 0) screen_profile.set(.system, "") else if (choice == 1) screen_profile.set(.none, "") else if (choice - 2 < found_profiles.len) screen_profile.set(.file, found_profiles[choice - 2].path) else return;
    reloadScreenProfile();
}

/// A slider from `lo` to `hi` with its value beside it.
fn displaySlider(name: []const u8, v: *f32, lo: f32, hi: f32, id: usize) void {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(id)), .margin = .{ .y = 4 } });
    defer row.deinit();
    dvui.labelNoFmt(@src(), name, .{}, .{ .min_size_content = .{ .w = 80 }, .gravity_y = 0.5 });
    var frac = (v.* - lo) / (hi - lo);
    var vb: [16]u8 = undefined;
    const shown = std.fmt.bufPrint(&vb, "{d:.2}", .{v.*}) catch "";
    dvui.labelNoFmt(@src(), shown, .{}, .{ .gravity_x = 1, .gravity_y = 0.5, .font = dvui.Font.theme(.mono), .min_size_content = .{ .w = 44 } });
    if (dvui.slider(@src(), .{ .fraction = &frac }, .{ .expand = .horizontal, .gravity_y = 0.5 })) {
        // In steps of 0.05.
        v.* = @round((lo + std.math.clamp(frac, 0, 1) * (hi - lo)) * 20) / 20;
    }
}

/// What to judge the correction by: a ramp of greys from black to white
/// in tenths (each step should stand apart from its neighbours), and a
/// 50 % patch of fine black and white lines around a solid grey of the
/// same light on a standard (sRGB) screen. With the correction right for
/// the screen, the grey all but vanishes into the lines when seen from a
/// little way off.
fn displayGauge() void {
    var g = dvui.box(@src(), .{}, .{ .expand = .horizontal, .min_size_content = .{ .h = 96 }, .margin = .{ .y = 4, .h = 8 } });
    defer g.deinit();
    const r = g.data().contentRectScale().r;
    const ramp_h = @round(r.h * 0.38);
    const steps = 11;
    const sw = r.w / steps;
    for (0..steps) |i| {
        const v: u8 = @intFromFloat(@round(@as(f32, @floatFromInt(i)) * 25.5));
        const cell: dvui.Rect.Physical = .{ .x = @round(r.x + @as(f32, @floatFromInt(i)) * sw), .y = r.y, .w = @round(sw) + 1, .h = ramp_h };
        cell.fill(.square, .{ .color = .{ .color = display.fix(dvui.Color{ .r = v, .g = v, .b = v }) } });
    }
    // The lines: black and white, one device pixel each, so their light
    // averages to half of white's.
    const top = @round(r.y + ramp_h + 10);
    const lines: dvui.Rect.Physical = .{ .x = r.x, .y = top, .w = r.w, .h = @round(r.y + r.h - top) };
    const white = display.fix(dvui.Color{ .r = 255, .g = 255, .b = 255 });
    lines.fill(.square, .{ .color = .{ .color = .black } });
    var y = lines.y;
    while (y < lines.y + lines.h) : (y += 2) {
        (dvui.Rect.Physical{ .x = lines.x, .y = y, .w = lines.w, .h = 1 }).fill(.square, .{ .color = .{ .color = white } });
    }
    // Half of white's light, in sRGB: 188 of 255.
    const grey = display.fix(dvui.Color{ .r = 188, .g = 188, .b = 188 });
    const inner: dvui.Rect.Physical = .{ .x = @round(lines.x + lines.w / 3), .y = lines.y + 8, .w = @round(lines.w / 3), .h = @max(1, lines.h - 16) };
    inner.fill(.square, .{ .color = .{ .color = grey } });
}

/// View › Calibrate screen size… is open; the card outline's width while
/// it is (device pixels).
var size_window = false;
var card_px: f32 = 0;
/// Where the window is: placed once when opened, so the card's corner
/// stays put while its edge is dragged (it can be moved by its title).
var size_rect: dvui.Rect = .{};

/// Opens the screen size calibration, the card at the scale in use.
pub fn openSizeWindow() void {
    size_window = true;
    const ns = dvui.windowNaturalScale();
    card_px = display.pxPerMm(ns) * display.card_w_mm;
    const ws = dvui.currentWindow().rect_pixels;
    // Room for a card a third bigger than the estimate.
    const w = @max(520, 1.33 * card_px / ns + 60);
    size_rect = .{ .x = @max(0, (ws.w / ns - w) / 2), .y = @max(0, ws.h / ns * 0.2), .w = w, .h = 0 };
    dvui.refresh(null, @src(), null);
}

/// The screen size calibration: an outline of a bank card, dragged (or
/// moved with Left and Right, a device pixel at a time; Shift: ten) until
/// it covers a real card held against the screen. Save keeps the scale for
/// this machine; Use estimate forgets it; Cancel or Esc leaves it as it was.
fn sizeWindow() void {
    const saved_group = pushGroup("dialog.size");
    defer popGroup(saved_group);
    if (!size_window) return;
    const ns = dvui.windowNaturalScale();
    const card_w = card_px / ns;
    const card_h = card_w * display.card_h_mm / display.card_w_mm;
    size_rect.w = @max(size_rect.w, card_w + 60);
    size_rect.h = card_h + 300;
    var fw = dvui.floatingWindow(@src(), .{ .rect = &size_rect, .resize = .none }, overlayOptions(15).override(.{ .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) } }));
    defer fw.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(14) });
    defer body.deinit();
    dvui.labelNoFmt(@src(), "Screen size", .{}, .{ .font = dvui.Font.theme(.heading) });
    const ink = dvui.themeGet().color(.window, .text);
    {
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .padding = .{ .y = 4, .h = 8 } });
        tl.addText("Hold a bank card (or any card of that size, 85.6 × 54 mm) against the screen, its top left corner on the outline's. Drag the outline, or press Left and Right (Shift for bigger steps), until its right edge meets the card's. Then View › Actual size shows designs at the size they will be made.", .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = ink.opacity(0.75) } });
        tl.deinit();
    }
    var do_save = false;
    var cancel = false;
    // The card.
    {
        var area = dvui.box(@src(), .{}, .{ .min_size_content = .{ .w = card_w, .h = card_h }, .max_size_content = .{ .w = card_w, .h = card_h }, .margin = .{ .y = 6, .h = 10 } });
        defer area.deinit();
        const cr = area.data().contentRectScale().r;
        const card: dvui.Rect.Physical = .{ .x = @round(cr.x), .y = @round(cr.y), .w = @round(card_px), .h = @round(card_px * display.card_h_mm / display.card_w_mm) };
        const rad = card_px / display.card_w_mm * display.card_radius_mm;
        card.fill(.round(rad), .{ .color = .{ .color = colors.select.opacity(0.10) } });
        card.stroke(.round(rad), .{ .thickness = 1, .color = .{ .color = colors.select } });
        // The right edge, to meet the card's.
        const edge: dvui.Rect.Physical = .{ .x = card.x + card.w - 2, .y = card.y + rad, .w = 2, .h = @max(1, card.h - 2 * rad) };
        edge.fill(.square, .{ .color = .{ .color = colors.select } });
        // Centimetre ticks along the top, as a check against a ruler.
        var mm: f32 = 10;
        while (mm < display.card_w_mm) : (mm += 10) {
            const x = @round(card.x + mm * card_px / display.card_w_mm);
            (dvui.Rect.Physical{ .x = x, .y = card.y, .w = 1, .h = 6 * ns }).fill(.square, .{ .color = .{ .color = colors.select.opacity(0.7) } });
        }
        const ad = area.data();
        for (dvui.events()) |*e| {
            if (keymap.match1(e, kmode("dialog.calibrate-size"))) |inv| {
                switch (inv.action) {
                    kact("dialog.calibrate-size.grow") => card_px += @floatFromInt(inv.arg),
                    kact("dialog.cancel") => cancel = true,
                    kact("dialog.confirm") => do_save = true,
                    else => continue,
                }
                e.handle(@src(), fw.data());
                dvui.refresh(null, @src(), null);
                continue;
            }
            if (!dvui.eventMatchSimple(e, ad)) continue;
            if (e.evt != .mouse) continue;
            const me = e.evt.mouse;
            switch (me.action) {
                .press => if (me.button.pointer()) {
                    e.handle(@src(), ad);
                    dvui.captureMouse(ad, e.num);
                    dvui.dragPreStart(me.button, me.p, .{ .cursor = .arrow_w_e });
                },
                .release => if (dvui.captured(ad.id)) {
                    e.handle(@src(), ad);
                    dvui.captureMouse(null, e.num);
                    dvui.dragEnd(me.button);
                },
                .motion => if (dvui.captured(ad.id)) {
                    e.handle(@src(), ad);
                    // The right edge follows the pointer.
                    card_px = me.p.x - card.x;
                    dvui.refresh(null, @src(), null);
                },
                .position => dvui.cursorSet(.arrow_w_e),
                else => {},
            }
        }
        card_px = std.math.clamp(card_px, display.px_per_mm_min * display.card_w_mm, display.px_per_mm_max * display.card_w_mm);
    }
    {
        const ppm = display.fromCardWidth(card_px);
        const est = display.estimatePxPerMm(ns);
        var lb: [96]u8 = undefined;
        const text = std.fmt.bufPrint(&lb, "{d:.3} pixels per mm: {d:.1} dpi", .{ ppm, display.dpi(ppm) }) catch "";
        dvui.labelNoFmt(@src(), text, .{}, .{ .font = dvui.Font.theme(.mono) });
        var sb: [128]u8 = undefined;
        const sub = std.fmt.bufPrint(&sb, "{d:.0} % of the estimate (96 dpi × {d:.2}). {s}", .{
            100 * ppm / est,                                                                    ns,
            if (display.measuredPxPerMm() != null) "Measured before." else "Not measured yet.",
        }) catch "";
        dvui.labelNoFmt(@src(), sub, .{}, .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = ink.opacity(0.7) } });
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 10 } });
        defer row.deinit();
        keyButton(@src(), "use-estimate", 0, .{});
        keyButton(@src(), "cancel", 0, .{});
        keyButton(@src(), "save", 0, .{ .style = .highlight });
        // Its buttons as Enter and Esc: the answer pressed.
        if (dialogAnswered(kact("dialog.confirm"))) do_save = true;
        if (dialogAnswered(kact("dialog.cancel"))) cancel = true;
    }
    if (do_save) {
        display.setPxPerMm(display.fromCardWidth(card_px));
        size_window = false;
    }
    if (cancel) size_window = false;
    if (!size_window) dvui.refresh(null, @src(), null);
}

/// A canvas's or a sketch's first look (the owner, 2026-12-07): its
/// origin in the middle, at actual size (a millimetre on screen a
/// millimetre: the screen's measure, View › Calibrate size).
pub fn originView() View {
    return .{ .cx = 0, .cy = 0, .ppm = display.pxPerMm(dvui.windowNaturalScale()), .fit = null, .origin = true };
}

/// View › Actual size: the zoom at which a millimetre on screen is a
/// millimetre, about the view's centre.
fn actualSize() void {
    zoomToPercent(100);
}

/// Zooms to `pct` per cent of actual size, about the view's centre.
fn zoomToPercent(pct: f64) void {
    doc.state.view.fit = null;
    doc.state.view.ppm = display.pxPerMm(dvui.windowNaturalScale()) * pct / 100;
    dvui.refresh(null, @src(), null);
}

/// The zoom, as a share of actual size.
pub fn zoomPercent() f64 {
    return 100 * doc.state.view.ppm / display.pxPerMm(dvui.windowNaturalScale());
}

/// M, I, O, D, Enter and 1 to 9, while no prompt is open over the start screen.
fn startKeys(wd: *dvui.WidgetData) void {
    if (filePromptOpen() or recovery != null) return;
    for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("start")) orelse continue;
        switch (inv.action) {
            kact("start.new-part") => newProjectWork(if (inv.arg == 1) .inch else .mm),
            kact("start.open") => proceed(.open),
            kact("start.workspace") => startWorkspace(@intCast(inv.arg)),
            kact("start.display-correction") => display_window = true,
            kact("start.open-recent") => openRecent(@intCast(inv.arg)),
            kact("start.new-part-last") => newProjectWork(last_units),
            else => continue,
        }
        e.handle(@src(), wd);
        dvui.refresh(null, @src(), null);
    }
}

const graven_mark_png = @embedFile("logo/graven-mark.png");

/// Graven's mark, its name, version and licence, centred.
/// The splash without its controls: the mark beside the name, the version
/// under it (behind the viewports, nothing to press).
fn splashMark() void {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 0.5 });
    defer row.deinit();
    _ = dvui.image(@src(), .{ .source = .{ .imageFile = .{ .bytes = graven_mark_png, .name = "graven-mark.png" } }, .shrink = .ratio }, .{ .gravity_y = 0.5, .min_size_content = .{ .w = 64, .h = 64 }, .max_size_content = .{ .w = 64, .h = 64 }, .margin = .{ .w = 14 } });
    var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .gravity_y = 0.5 });
    defer col.deinit();
    dvui.labelNoFmt(@src(), "Graven", .{}, .{ .font = dvui.Font.theme(.title).larger(2), .padding = .{}, .color_text = .{ .color = colors.chrome_ink } });
    dvui.label(@src(), "Version {s}", .{layout.version}, .{ .padding = .{}, .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = colors.chrome_muted } });
}

fn splash() void {
    // Compact (the owner, 2026-12-11: the start screen is about what to
    // work on): the mark beside the name, the tagline and version.
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 0.5, .margin = .{ .y = 2, .h = 12 } });
    defer row.deinit();
    // The mark (the owner, 2026-12-01): the halftone grotesque in a
    // border, a capital G outlined over it, the image dimmed inside the G
    // (made by scripts/logo.py).
    _ = dvui.image(@src(), .{ .source = .{ .imageFile = .{ .bytes = graven_mark_png, .name = "graven-mark.png" } }, .shrink = .ratio }, .{ .gravity_y = 0.5, .min_size_content = .{ .w = 64, .h = 64 }, .max_size_content = .{ .w = 64, .h = 64 }, .margin = .{ .w = 14 } });
    var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .gravity_y = 0.5 });
    defer col.deinit();
    dvui.labelNoFmt(@src(), "Graven", .{}, .{ .font = dvui.Font.theme(.title).larger(2), .padding = .{} });
    tagline();
    dvui.label(@src(), "Version {s} \u{00b7} {s}", .{ layout.version, i18n.text(licence_text) }, .{ .padding = .{ .x = 0, .y = 0 }, .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.6) } });
    // Display correction, out of the way: faint until pointed at.
    const ink = dvui.themeGet().color(.window, .text);
    if (dvui.button(@src(), i18n.text("Display correction… (D)"), .{}, .{ .margin = .{ .y = 0 }, .padding = .{ .x = 0, .w = 10, .y = 2, .h = 2 }, .corners = .all(6), .font = dvui.Font.theme(.body).larger(-3), .background = false, .border = .{}, .color_text = .{ .color = ink.opacity(0.5) } })) display_window = true;
}

/// The tagline under the name (the owner, 2026-12-01), its terms each
/// with a tooltip saying what it means here.
fn tagline() void {
    const parts = [_]struct { text: []const u8, tip: ?[]const u8 = null }{
        .{ .text = "CAD", .tip = "Computer-aided design: geometry drawn, constrained and measured exactly (sketches, dimensions, constraints)" },
        .{ .text = "/" },
        .{ .text = "CAM", .tip = "Computer-aided manufacturing: that geometry made into what machines and services take (cut, engraved, printed: SVG, 3MF, STEP, PDF)" },
        .{ .text = " for " },
        .{ .text = "glyphic", .tip = "Glyphic: of carved or engraved characters and symbols (Greek glyphē, a carving): text and symbols set as shapes whose legibility and look matter" },
        .{ .text = " and " },
        .{ .text = "graphic", .tip = "Graphic: of drawing and marks: line art, strokes, fills and images, placed and made with the text" },
        .{ .text = " representation" },
    };
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .padding = .{ .y = 2, .h = 4 } });
    defer row.deinit();
    const ink = dvui.themeGet().color(.window, .text);
    inline for (parts, 0..) |p, i| {
        // A term: underlined faintly with dots, its tooltip on hover.
        var wd: dvui.WidgetData = undefined;
        dvui.labelNoFmt(@src(), p.text, .{}, .{ .id_extra = i, .padding = .{}, .data_out = &wd, .color_text = .{ .color = ink.opacity(if (p.tip != null) 0.85 else 0.7) } });
        if (p.tip) |tip| {
            const r = wd.borderRectScale().r;
            const ns = dvui.windowNaturalScale();
            var x = r.x;
            while (x < r.x + r.w) : (x += 3 * ns) {
                (dvui.Rect.Physical{ .x = x, .y = r.y + r.h - 1.5 * ns, .w = 1.2 * ns, .h = 1.2 * ns }).fill(.{}, .{ .color = .{ .color = ink.opacity(0.45) } });
            }
            dvui.tooltip(@src(), .{ .active_rect = r }, "{s}", .{tip}, .{ .id_extra = i });
        }
    }
}

/// The message of the day: a `# ` line a heading, paragraphs between
/// blank lines.
fn motdPane() void {
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .h = 8 } });
        defer row.deinit();
        icons.image(@src(), .megaphone, 22, 0, null);
        dvui.labelNoFmt(@src(), "News", .{}, .{ .gravity_y = 0.5, .font = dvui.Font.theme(.heading), .padding = .{ .x = 8 } });
    }
    {
        var scroll = dvui.scrollArea(@src(), .{ .horizontal = .none }, .{ .expand = .both });
        defer scroll.deinit();
        const news = if (motd.from() == .builtin) (i18n.id("motd.builtin") orelse motd.text()) else motd.text();
        var it = std.mem.splitSequence(u8, news, "\n\n");
        var k: usize = 0;
        while (it.next()) |para_raw| : (k += 1) {
            const para = std.mem.trim(u8, para_raw, " \n\r");
            if (para.len == 0) continue;
            const is_heading = std.mem.startsWith(u8, para, "# ");
            const body = if (is_heading) para[2..] else para;
            var tl = dvui.textLayout(@src(), .{}, .{ .id_extra = k, .expand = .horizontal, .background = false, .padding = .{ .h = 8 } });
            // Line breaks inside a paragraph are spaces.
            var lines = std.mem.splitScalar(u8, body, '\n');
            var first = true;
            while (lines.next()) |line| {
                if (!first) tl.addText(" ", .{});
                first = false;
                tl.addText(line, .{ .font = if (is_heading) dvui.Font.theme(.heading).larger(-1) else dvui.Font.theme(.body) });
            }
            tl.deinit();
        }
    }
    const note = switch (motd.from()) {
        .builtin => if (motd.busy()) "Fetching the news…" else "No news fetched yet.",
        .cache => if (motd.busy()) "Checking for newer news…" else "Fetched earlier.",
        .fetched => "Fetched just now.",
    };
    dvui.labelNoFmt(@src(), note, .{}, .{ .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.55) } });
}

/// A choice on the start screen: an icon, its label (and below it, faint,
/// `sub`), and its key at the right. Whether it was chosen.
/// `tip`, when not empty, shows as its tooltip.
fn startRow(comptime i: icons.Icon, label: []const u8, sub: []const u8, key: []const u8, id: usize, faint: bool, tip: []const u8) bool {
    var bw: dvui.ButtonWidget = undefined;
    bw.init(@src(), .{}, .{ .id_extra = title_bar.nameId(label, @intCast(id)), .expand = .horizontal, .padding = .{ .x = 8, .w = 8, .y = 6, .h = 6 }, .margin = .{ .h = 2 }, .corners = .all(6), .label = .{ .text = label } });
    bw.processEvents();
    bw.drawBackground();
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        icons.image(@src(), i, 26, 0, null);
        const text_col = dvui.themeGet().color(.window, .text);
        {
            var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .gravity_y = 0.5, .padding = .{ .x = 10 } });
            defer col.deinit();
            dvui.labelNoFmt(@src(), i18n.text(label), .{}, .{ .color_text = .{ .color = text_col.opacity(if (faint) 0.5 else 1) } });
            if (sub.len > 0) dvui.labelNoFmt(@src(), i18n.text(sub), .{}, .{ .font = dvui.Font.theme(.body).larger(-3), .color_text = .{ .color = text_col.opacity(0.55) } });
        }
        if (key.len > 0) dvui.labelNoFmt(@src(), key, .{}, .{ .gravity_y = 0.5, .font = dvui.Font.theme(.mono), .padding = .{ .x = 6, .w = 6, .y = 1, .h = 1 }, .background = true, .corners = .all(4), .color_fill = .{ .color = text_col.opacity(0.08) }, .color_text = .{ .color = text_col.opacity(0.7) } });
    }
    const clicked = bw.clicked();
    if (tip.len > 0) dvui.tooltip(@src(), .{ .active_rect = bw.data().borderRectScale().r }, "{s}", .{tip}, .{ .id_extra = title_bar.nameId(label, @intCast(id)), .max_size_content = .{ .w = 360, .h = dvui.max_float_safe } });
    bw.drawFocus();
    bw.deinit();
    return clicked;
}

/// A section's heading on the start screen: an icon and a name.
fn startHeading(comptime i: icons.Icon, text: []const u8, id: usize, top: f32) void {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = title_bar.nameId(text, @intCast(id)), .expand = .horizontal, .margin = .{ .y = top, .h = 6 } });
    defer row.deinit();
    icons.image(@src(), i, 20, 0, null);
    dvui.labelNoFmt(@src(), i18n.text(text), .{}, .{ .gravity_y = 0.5, .font = dvui.Font.theme(.heading).larger(-2), .padding = .{ .x = 8 } });
}

/// A faint line under a section with nothing in it.
fn startEmpty(text: []const u8) void {
    dvui.labelNoFmt(@src(), i18n.text(text), .{}, .{ .font = dvui.Font.theme(.body).larger(-1), .padding = .{ .x = 8, .y = 2, .h = 2 }, .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.55) } });
}

fn startChoices() void {
    dvui.labelNoFmt(@src(), "Start", .{}, .{ .font = dvui.Font.theme(.heading), .margin = .{ .h = 8 } });
    // A project is one .gnf file (Mnemopyx, 2026-12-15).
    if (startRow(.file_plus, "New project", "A canvas in millimeters (I: inches)", "M", 1, false, "A new project with a canvas in millimeters (I: in inches); nothing is written until you save it, and until then changes are kept in the recovery log")) newProjectWork(.mm);
    if (startRow(.folder_open, "Open project…", "A .gnf file", "O", 3, false, "A project: one .gnf file, everything it needs inside it")) proceed(.open);
    // What is left of the pane: the recent files, then the examples, each
    // scrolling when it outgrows its share.
    startHeading(.clock_counter_clockwise, "Open recent", 0, 14);
    if (recent_files.items.len == 0) {
        startEmpty("Projects you open or save show here.");
    } else {
        var scroll = dvui.scrollArea(@src(), .{ .horizontal = .none }, .{ .expand = .horizontal, .max_size_content = .{ .w = dvui.max_float_safe, .h = 5 * 50 } });
        defer scroll.deinit();
        var chosen: ?usize = null;
        for (recent_files.items, 0..) |path, k| {
            var kb: [4]u8 = undefined;
            const key = std.fmt.bufPrint(&kb, "{d}", .{k + 1}) catch "";
            const there = if (std.Io.Dir.cwd().access(dvui.io, path, .{})) true else |_| false;
            // A project by its folder's name; a long folder shown by its
            // end, which tells files apart.
            const is_project = std.mem.eql(u8, std.fs.path.basename(path), graven_project.file_name);
            // An old project folder: no longer opened (a project is a .gnf).
            if (is_project) continue;
            const dir = std.fs.path.dirname(path) orelse "";
            const name = if (is_project) std.fs.path.basename(dir) else std.fs.path.basename(path);
            const where = if (is_project) (std.fs.path.dirname(dir) orelse "") else dir;
            const keep = 34;
            const shown = if (where.len <= keep) where else std.fmt.allocPrint(dvui.currentWindow().arena(), "…{s}", .{where[where.len - keep ..]}) catch where;
            const picked = if (is_project) startRow(.folder_open, name, shown, key, 10 + k, !there, path) else startRow(.file, name, shown, key, 10 + k, !there, path);
            if (picked) chosen = k;
        }
        if (chosen) |k| openRecent(k);
    }
    startHeading(.file, "Examples", 1, 14);
    {
        var scroll = dvui.scrollArea(@src(), .{ .horizontal = .none }, .{ .expand = .both });
        defer scroll.deinit();
        startExamples();
    }
}

/// The examples, in the start screen's Examples tab: a row each, its
/// description under its title.
fn startExamples() void {
    const examples = exampleList();
    if (examples.len == 0) {
        startEmpty("No examples found (Graven looks in examples/, where it was started).");
        return;
    }
    var chosen: ?usize = null;
    for (examples, 0..) |ex, k| {
        if (startRow(.file, ex.title, ex.description, "", 40 + k, false, ex.sub)) chosen = k;
    }
    if (chosen) |k| leave(.{ .example = examples[k].path });
}

/// An example part, as the start screen lists it: its title and
/// description from the file's metadata (`history.readMeta`).
const Example = struct {
    path: []const u8,
    title: []const u8,
    /// Under the title: the file's name.
    sub: []const u8,
    description: []const u8,
};

/// The examples (`examples/*.gnf`, from where Graven was started), by
/// title; read once, when first asked for. From the gpa, for the run.
var examples_read = false;
var examples_list: []Example = &.{};

fn exampleList() []const Example {
    if (examples_read) return examples_list;
    examples_read = true;
    const gpa = doc.state.gpa;
    const io = dvui.io;
    var list: std.ArrayList(Example) = .empty;
    var dir = std.Io.Dir.cwd().openDir(io, "examples", .{ .iterate = true }) catch return examples_list;
    defer dir.close(io);
    var it = dir.iterate();
    while (it.next(io) catch null) |entry| {
        if (!std.ascii.eqlIgnoreCase(std.fs.path.extension(entry.name), doc_ext)) continue;
        const path = std.fs.path.join(gpa, &.{ "examples", entry.name }) catch continue;
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(1 << 30)) catch continue;
        defer gpa.free(bytes);
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const meta = history.readMeta(arena.allocator(), bytes) orelse continue;
        const stem = entry.name[0 .. entry.name.len - doc_ext.len];
        list.append(gpa, .{
            .path = path,
            .title = gpa.dupe(u8, if (meta.title.len > 0) meta.title else stem) catch continue,
            .sub = gpa.dupe(u8, entry.name) catch continue,
            .description = gpa.dupe(u8, meta.description) catch continue,
        }) catch continue;
    }
    std.mem.sort(Example, list.items, {}, struct {
        fn lt(_: void, x: Example, y: Example) bool {
            return std.ascii.lessThanIgnoreCase(x.title, y.title);
        }
    }.lt);
    examples_list = list.toOwnedSlice(gpa) catch &.{};
    return examples_list;
}

/// Whether the file at `path` is marked read-only (`history.Meta`): such a
/// file (an example) is never listed among the recent ones.
fn fileIsReadOnly(path: []const u8) bool {
    if (!std.mem.eql(u8, std.fs.path.extension(path), doc_ext)) return false;
    const gpa = doc.state.gpa;
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, gpa, .limited(1 << 30)) catch return false;
    defer gpa.free(bytes);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const meta = history.readMeta(arena.allocator(), bytes) orelse return false;
    return meta.read_only;
}

/// File › Export SVG is asking where to write.
var export_prompt = false;

pub fn exportSvg() void {
    if (canvas_prompt) return;
    export_prompt = true;
}

/// What Export SVG writes: the selected panel (or the workspace a chosen
/// content layout is set on), else the shown workspace's content layouts
/// and grids (on a worksheet, the first panel).
fn exportPanel() ?Parent {
    switch (doc.state.context) {
        .panel => |pi| return .{ .panel = pi },
        .art => |l| return .{ .panel = l.panel },
        .region => |r| return r.parent,
        .row => |r| return r.parent,
        else => {},
    }
    if (shownParent()) |p| return p;
    return if (doc.state.model.panels.items.len > 0) .{ .panel = 0 } else null;
}

/// The panel a 3MF is made of: the chosen one (only a panel is made).
pub fn exportPart() ?usize {
    return (exportPanel() orelse return null).panelIndex();
}

/// The export prompt: the file to write, then Export (or Enter); Esc or
/// Cancel closes it.
fn exportPrompt() void {
    const saved_group = pushGroup("dialog.export");
    defer popGroup(saved_group);
    const c = region_rect;
    if (c.w <= 0 or c.h <= 0) return;
    const w: f32 = 460;
    const h: f32 = 185;
    var r: dvui.Rect = .{ .x = c.x + (c.w - w) / 2, .y = c.y + (c.h - h) / 2, .w = w, .h = h };
    var fw = dvui.floatingWindow(@src(), .{ .rect = &r, .resize = .none }, overlayOptions(10));
    defer fw.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(12) });
    defer body.deinit();
    const pi = exportPanel();
    const what = if (pi) |p| (if (p == .space) "the workspace's content layouts" else doc.state.model.parentName(p)) else "nothing yet";
    dvui.label(@src(), "Export SVG: {s}", .{what}, .{ .font = dvui.Font.theme(.heading) });
    var go = false;
    var cancel = false;
    for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("dialog")) orelse continue;
        switch (inv.action) {
            kact("dialog.confirm") => go = true,
            kact("dialog.cancel") => cancel = true,
            else => continue,
        }
        e.handle(@src(), fw.data());
    }
    var path: []const u8 = "graven.svg";
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        defer row.deinit();
        propName("File");
        const dir = exportDir();
        const initial = if (dir.len > 0) (std.fs.path.join(dvui.currentWindow().arena(), &.{ dir, "graven.svg" }) catch "graven.svg") else "graven.svg";
        var te = dvui.textEntry(@src(), .{ .text_initial = initial }, .{ .expand = .horizontal });
        defer te.deinit();
        path = dvui.currentWindow().arena().dupe(u8, std.mem.trim(u8, te.textGet(), " ")) catch "graven.svg";
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 8 } });
        defer row.deinit();
        keyButton(@src(), "cancel", 0, .{});
        keyButton(@src(), "export", 0, .{});
        // Its buttons as Enter and Esc: the answer pressed.
        if (dialogAnswered(kact("dialog.confirm"))) go = true;
        if (dialogAnswered(kact("dialog.cancel"))) cancel = true;
    }
    if (cancel) {
        export_prompt = false;
        return;
    }
    if (!go) return;
    export_prompt = false;
    const p = pi orelse {
        tell("There is nothing to export yet. ");
        return;
    };
    if (placedOf(p) == null or path.len == 0) return;
    makeFolderFor(path);
    // Never a stale layout: threads followed to the end first.
    const labels = if (doc.state.labels) |*l| l else return;
    const entries = layout.place.handoffs(doc.state.gpa, &doc.state.model, labels, doc.thread_entries) catch {
        tell("The SVG could not be made. ");
        return;
    };
    defer doc.state.gpa.free(entries);
    var current = layout.place.solveWith(doc.state.gpa, &doc.state.model, p, labels, entries) catch {
        tell("The SVG could not be made. ");
        return;
    };
    defer current.deinit();
    const svg = layout.output.panelSvg(doc.state.gpa, &current, faceTable(), .{}) catch {
        tell("The SVG could not be made. ");
        return;
    };
    defer doc.state.gpa.free(svg);
    std.Io.Dir.cwd().writeFile(dvui.io, .{ .sub_path = path, .data = svg }) catch {
        tell("The SVG could not be written there. ");
        return;
    };
    tell("Exported. ");
}

/// Adds the text sample (a track of text with an equation in it) to the
/// shown space's canvas, right of what it holds, with the cursor in it;
/// where its track starts (its first row's top left).
pub fn loadText() !geom.Point {
    const pi = shownParent() orelse return error.NoCanvas;
    const held = canvas_view.spaceExtents();
    const at: geom.Point = if (held.isEmpty()) .{ .x = 0, .y = 30 } else .{ .x = held.x1 + 20, .y = held.y1 };
    const r = try text_sample.build(&doc.state.model, pi, try labelStyle(), at);
    try doc.hist.snapshot(&doc.state.model);
    doc.state.context = .{ .region = .{ .parent = pi, .region = r } };
    doc.track_cursor = .{ .parent = pi, .region = r, .index = 1, .offset = 0 };
    doc.state.view.fit = .{ .x0 = at.x - 5, .y0 = at.y - 25, .x1 = at.x + 65, .y1 = at.y + 5 };
    return at;
}

/// GRAVEN_SAMPLE=typography: two tracks of the same words, ligatures off
/// and on, on the shown canvas; the cursor in the second, after "cafe" and
/// its accent.
fn loadTypography() !void {
    const pi = shownParent() orelse return error.NoCanvas;
    const at: geom.Point = .{ .x = 0, .y = 10 };
    const rs = try text_sample.buildTypography(&doc.state.model, pi, at);
    try doc.hist.snapshot(&doc.state.model);
    doc.state.context = .{ .region = .{ .parent = pi, .region = rs[1] } };
    // "office affluent fjord: cafe" then U+0301 (2 bytes).
    doc.track_cursor = .{ .parent = pi, .region = rs[1], .index = 0, .offset = 29 };
    doc.state.view.fit = .{ .x0 = at.x - 5, .y0 = at.y - 30, .x1 = at.x + 145, .y1 = at.y + 26 };
}

/// Where prototype `id` is in the document's list, for dropdowns; 0 when
/// it is none of them.
/// The ID of space `si` (by position); `.none` without spaces (a
/// worksheet), as its panels have.
pub fn spaceId(si: usize) layout.model.ObjectId {
    return if (si < doc.state.model.spaces.items.len) doc.state.model.spaces.items[si].id else .none;
}

pub fn protoPos(id: layout.model.PrototypeId) usize {
    return doc.state.model.protoIndex(id) orelse 0;
}

fn deinit(_: *dvui.Window) void {
    // The other parts' state freed; the current one's below, as ever.
    dropOtherParts();
    for (doc.open_parts.items) |p| doc.state.gpa.destroy(p);
    doc.open_parts.clearAndFree(doc.state.gpa);
    doc.cur_part = 0;
    doc.next_part_id = 1;
    dropProject();
    motd.deinit();
    if (ui_lang_ready) {
        i18n.current = null;
        ui_lang.deinit();
        // Made again by the next start (the GUI tests start it again in
        // one process).
        ui_lang_ready = false;
    }
    if (found_profiles_arena) |*ar| ar.deinit();
    for (recent_files.items) |f| doc.state.gpa.free(f);
    recent_files.deinit(doc.state.gpa);
    recent_files = .empty;
    doc.hist.deinit();
    if (prefs_store) |*ps| ps.deinit();
    prefs_store = null;
    freeFonts(doc.state.gpa);
    // The resolved faces point into the font window's: dropped first.
    if (doc.resolved) |*r| r.deinit();
    doc.resolved = null;
    fontwin.deinit();
    doc.doc_fonts.deinit(doc.state.gpa);
    doc.doc_fonts = .init(doc.state.gpa);
    doc.doc_fonts_loaded = false;
    if (doc.doc_fonts_for) |h| doc.state.gpa.free(h);
    doc.doc_fonts_for = null;
    if (doc.fonts_from) |f| doc.state.gpa.free(f);
    doc.fonts_from = null;
    // Started again (the GUI's tests start Graven several times in one
    // process): a fresh start screen, one view, nothing chosen.
    canvas_prompt = true;
    if (doc.file_path) |f| doc.state.gpa.free(f);
    doc.file_path = null;
    resetViews();
    doc.selection.clearRetainingCapacity();
    doc.track_cursor = null;
    doc.panel_edit = null;
    dg_table.deinit(doc.state.gpa);
    dg_table = .{};
    clearChecks();
    manufacture_view.clearPlanChecks();
    doc.op_hidden.clearAndFree(doc.state.gpa);
    mesh_jobs.clearMeshes();
    camera3d.cams = @splat(.{});
    tags_given.deinit(doc.state.gpa);
    tags_given = .empty;
    clearPlaced();
    doc.state.solved.deinit(doc.state.gpa);
    if (doc.state.labels) |*l| l.deinit();
    if (doc.state.face) |f| f.deinit();
    doc.state.flat.arena.deinit();
    if (doc.atlas) |*a| a.deinit();
    doc.atlas = null;
    if (doc.resolved) |*r| r.deinit();
    doc.resolved = null;
    doc.state.expanded.deinit(doc.state.gpa);
    forgetThreads();
    doc.state.model.deinit();
}

/// The best match for Inter Medium, preferring installed fonts (they come
/// after the bundled one) and exact names: Inter Medium, then any Inter
/// family in Medium, then any Inter, then the first font.
fn defaultFont(fonts: []const Font) usize {
    var best: usize = 0;
    var best_score: u8 = 0;
    for (fonts, 0..) |f, i| {
        const inter = std.mem.startsWith(u8, f.family, "Inter") and !std.mem.startsWith(u8, f.family, "Inter Display");
        const medium = std.mem.eql(u8, f.style, "Medium");
        const installed: u8 = if (std.mem.eql(u8, f.path, example_font)) 0 else 1;
        const score: u8 = if (inter and medium and std.mem.eql(u8, f.family, "Inter"))
            6 + installed
        else if (inter and medium)
            4 + installed
        else if (inter)
            2 + installed
        else
            0;
        if (score > best_score) {
            best = i;
            best_score = score;
        }
    }
    return best;
}

/// Installed outline fonts from fontconfig (system and user folders, such
/// as ~/.local/share/fonts), sorted by name. Each face of a collection is
/// listed; a variable font is listed once, at its default instance, under
/// that instance's style (fontconfig also lists the font itself, unstyled).
/// fc-list's output, which the listed fonts' strings point into.
var fonts_text: []u8 = &.{};

/// Frees the font list (`state.fonts`) and what it points into.
fn freeFonts(gpa: std.mem.Allocator) void {
    for (doc.state.fonts) |f| if (!std.mem.eql(u8, f.path, example_font)) gpa.free(f.name);
    gpa.free(doc.state.fonts);
    doc.state.fonts = &.{};
    gpa.free(fonts_text);
    fonts_text = &.{};
}

fn listFonts(gpa: std.mem.Allocator) ![]Font {
    const r = try std.process.run(gpa, dvui.io, .{ .argv = &.{ "fc-list", "--format", "%{family[0]}\t%{style[0]}\t%{index}\t%{file}\n" } });
    defer gpa.free(r.stderr);
    // The fonts' paths, families and styles point into it: kept until exit.
    fonts_text = r.stdout;
    var list: std.ArrayList(Font) = .empty;
    var lines = std.mem.splitScalar(u8, r.stdout, '\n');
    while (lines.next()) |line| {
        var fields = std.mem.splitScalar(u8, line, '\t');
        const family = fields.next() orelse continue;
        const style = fields.next() orelse continue;
        const index = std.fmt.parseInt(u32, fields.next() orelse continue, 10) catch continue;
        const path = fields.rest();
        const ext = std.fs.path.extension(path);
        const known = for ([_][]const u8{ ".otf", ".ttf", ".ttc", ".otc", ".woff", ".woff2" }) |e| {
            if (std.ascii.eqlIgnoreCase(ext, e)) break true;
        } else false;
        // Named instances of a variable font carry the instance above bit 16.
        if (!known or index >> 16 != 0) continue;
        const user = platform.isUserFontPath(path);
        const name = try std.fmt.allocPrint(gpa, "{s}{s}{s}{s}", .{ family, if (style.len > 0) " " else "", style, if (user) " (user)" else "" });
        const font: Font = .{ .name = name, .path = path, .index = index, .family = family, .style = style };
        // One entry per face of a file: a styled one replaces an unstyled.
        const same = for (list.items) |*f| {
            if (f.index == index and std.mem.eql(u8, f.path, path)) break f;
        } else null;
        if (same) |f| {
            if (f.style.len == 0 and style.len > 0) {
                gpa.free(f.name);
                f.* = font;
            } else gpa.free(name);
            continue;
        }
        try list.append(gpa, font);
    }
    std.mem.sort(Font, list.items, {}, struct {
        fn less(_: void, x: Font, y: Font) bool {
            return std.mem.lessThan(u8, x.name, y.name);
        }
    }.less);
    return list.toOwnedSlice(gpa);
}

/// Counts layouts (`solvePanels`): what is worked out from `State.solved`
/// is kept while it stays the same (the flow's caret stops).
pub var solve_serial: u64 = 0;

/// Every workspace and panel laid out at once (`State.solved`), threads
/// entering where they did when last worked out (`thread_entries`).
fn solvePanels(labels: *layout.Labels) !void {
    clearPlaced();
    solve_serial += 1;
    for (0..doc.state.model.parentCount()) |k| {
        try doc.state.solved.append(doc.state.gpa, try layout.place.solveWith(doc.state.gpa, &doc.state.model, doc.state.model.parentAt(k), labels, doc.thread_entries));
    }
}

/// The reflow worker (see reflow.zig), made when a thread first crosses
/// panels, and where threads entered each panel when last worked out.
var reflower: ?reflow.Worker = null;
/// Another document: its threads start from nothing, and a batch still
/// running for the last one is ignored when it completes.
fn forgetThreads() void {
    doc.state.gpa.free(doc.thread_entries);
    doc.thread_entries = &.{};
    doc.submitted_rev = std.math.maxInt(u64);
    doc.catching_up = false;
    doc.doc_generation += 1;
}
/// Build sheets the project's other parts lend this part (Travis, 7 Dec
/// 2026: the board and the deeds in parts of their own, the board's lots
/// reading their deed's row): `Model.linked`, set again each frame from
/// the other parts, open (their own model) or else read from their files
/// (kept while the file is unchanged). A change in them re-solves.
pub var linked_list: std.ArrayList(layout.model.LinkedSheet) = .empty;
const LinkedFile = struct { path: []u8, mtime: i96, opened: layout.history.Opened };
var linked_files: std.ArrayList(LinkedFile) = .empty;

pub fn linkedFileModel(path: []const u8) ?*const layout.Model {
    const st = std.Io.Dir.cwd().statFile(dvui.io, path, .{}) catch return null;
    const mt: i96 = st.mtime.nanoseconds;
    for (linked_files.items) |*lf| if (std.mem.eql(u8, lf.path, path)) {
        if (lf.mtime == mt) return &lf.opened.model;
        const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, doc.state.gpa, .limited(1 << 30)) catch return &lf.opened.model;
        defer doc.state.gpa.free(bytes);
        var fresh = layout.history.openFile(doc.state.gpa, bytes) catch return &lf.opened.model;
        fresh.model.syncSheets() catch {};
        lf.opened.model.deinit();
        lf.opened.history.deinit();
        lf.opened = fresh;
        lf.mtime = mt;
        return &lf.opened.model;
    };
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, doc.state.gpa, .limited(1 << 30)) catch return null;
    defer doc.state.gpa.free(bytes);
    var opened = layout.history.openFile(doc.state.gpa, bytes) catch return null;
    // Its formulas' results, for what reads its cells.
    opened.model.syncSheets() catch {};
    const p = doc.state.gpa.dupe(u8, path) catch return null;
    linked_files.append(doc.state.gpa, .{ .path = p, .mtime = mt, .opened = opened }) catch return null;
    return &linked_files.items[linked_files.items.len - 1].opened.model;
}

/// Articles' page counts (plan 10) kept up with their text: a page more
/// while the last page's body overflows, one fewer while it holds none
/// of the text; each change joined to the edit that caused it, one a
/// layout, so the count settles over a few frames.
fn syncArticlePages() void {
    const m = &doc.state.model;
    const ar = std.heap.page_allocator;
    for (m.articles.items) |a| {
        const pages = m.articlePages(ar, a.id) catch continue;
        defer ar.free(pages);
        if (pages.len == 0) continue;
        const last = pages[pages.len - 1] orelse continue;
        const pl = placedOf(.{ .space = last }) orelse continue;
        const regions = m.spaces.items[last].regions.items;
        var over = false;
        for (pl.issues) |is| if ((is.kind == .row_overflow or is.kind == .past_soft_area) and is.region != null and is.region.? < regions.len and regions[is.region.?].body) {
            over = true;
        };
        var used = false;
        for (pl.tracks) |t| if (t.parent.eql(.{ .space = last }) and t.member < regions.len and regions[t.member].body) {
            // A segment the flow reached: past the first, or with text.
            if (t.local > 0) used = true;
        };
        for (pl.labels) |l| if (l.run) |r| {
            if (l.tile == null and r.parent.eql(.{ .space = last }) and r.region < regions.len and regions[r.region].body) used = true;
        };
        if (!used) for (pl.labels) |l| {
            // Text placed inside a body track's area.
            for (regions) |rg| if (rg.body) {
                const top = doc.state.model.posOf(rg).y;
                const bottom = doc.state.model.posOf(rg).y - rg.h * rg.pitch;
                if (l.box.y1 <= top + 0.01 and l.box.y0 >= bottom - 0.01 and l.box.x0 >= doc.state.model.posOf(rg).x - 0.01 and l.box.x1 <= doc.state.model.posOf(rg).x + rg.w * rg.pitch + 0.01) used = true;
            };
        };
        if (over) {
            _ = doc.hist.join(m, .setArticlePages, .{ a.id, a.pages + 1 }) catch {};
            return;
        }
        if (!used and a.pages > 1) {
            _ = doc.hist.join(m, .setArticlePages, .{ a.id, a.pages - 1 }) catch {};
            return;
        }
    }
}

/// After the panels are laid out: where an edit moved where a thread goes
/// on into another panel, those downstream are behind; a batch for the
/// worker brings them up to date. With composed fonts (whose faces the
/// app keeps, not to be shared with a thread) it is worked out here.
fn followThreads(labels: *layout.Labels) !void {
    const gpa = doc.state.gpa;
    var exits: std.ArrayList(layout.place.Handoff) = .empty;
    defer exits.deinit(gpa);
    for (doc.state.solved.items) |pl| try exits.appendSlice(gpa, pl.exits);
    if (layout.place.sameHandoffs(exits.items, doc.thread_entries)) {
        doc.catching_up = reflower != null and reflower.?.busy();
        return;
    }
    if (doc.resolved != null) {
        const e = try layout.place.handoffs(gpa, &doc.state.model, labels, exits.items);
        gpa.free(doc.thread_entries);
        doc.thread_entries = e;
        try solvePanels(labels);
        doc.catching_up = false;
        return;
    }
    doc.catching_up = true;
    if (doc.submitted_rev == doc.state.model.revision) return;
    doc.submitted_rev = doc.state.model.revision;
    const encoded = try layout.native.encode(gpa, &doc.state.model);
    errdefer gpa.free(encoded);
    const table = faceTable();
    const faces = try gpa.alloc(*layout.Face, table.len);
    var made: usize = 0;
    errdefer {
        for (faces[0..made]) |f| f.deinit();
        gpa.free(faces);
    }
    for (table, 0..) |f, k| {
        faces[k] = try f.clone(gpa);
        made += 1;
    }
    const first_guess = try gpa.dupe(layout.place.Handoff, exits.items);
    if (reflower == null) reflower = .{ .gpa = gpa, .io = dvui.io, .wake = wakeGui };
    reflower.?.submit(.{ .rev = doc.state.model.revision, .generation = doc.doc_generation, .doc = encoded, .faces = faces, .start = first_guess });
}

/// Loads the chosen font if it changed, and re-solves when the model or the
/// font changed.
fn update() !void {
    followContext();
    sheet_view.syncLinkedSheets();
    // Articles' page counts from the last layout, while it is current
    // (a change re-solves below).
    if (!doc.catching_up and doc.state.placed_rev == doc.state.model.revision) syncArticlePages();
    if (doc.state.font_loaded != doc.state.font_choice and doc.state.fonts.len > 0) {
        const f = doc.state.fonts[doc.state.font_choice];
        const bytes = try std.Io.Dir.cwd().readFileAlloc(dvui.io, f.path, doc.state.gpa, .limited(64 << 20));
        defer doc.state.gpa.free(bytes);
        const face = try layout.Face.init(doc.state.gpa, bytes, f.index);
        clearPlaced();
        if (doc.state.labels) |*l| l.deinit();
        if (doc.state.face) |old| old.deinit();
        doc.state.face = face;
        doc.state.faces = .{face};
        doc.state.labels = .init(doc.state.gpa, &doc.state.faces);
        doc.state.font_loaded = doc.state.font_choice;
        doc.state.placed_rev = std.math.maxInt(u64);
        if (doc.resolved) |*r| r.deinit();
        doc.resolved = null;
        facesChanged();
    }
    const labels = if (doc.state.labels) |*l| l else return;
    resolveFonts(labels);
    // A reflow batch done: where threads now enter each panel.
    if (reflower) |*w| if (w.take()) |res| {
        if (res.generation == doc.doc_generation) {
            doc.state.gpa.free(doc.thread_entries);
            doc.thread_entries = res.entries;
            doc.state.placed_rev = std.math.maxInt(u64);
        } else doc.state.gpa.free(res.entries);
    };
    if (doc.state.placed_rev == doc.state.model.revision and (doc.resolved == null or doc.resolved_rev == doc.state.model.revision)) return;
    const t0: std.Io.Timestamp = .now(dvui.io, .awake);
    try solvePanels(labels);
    try followThreads(labels);
    doc.state.intrusions = try layout.drc.marginIntrusions(doc.state.gpa, &doc.state.model, doc.state.solved.items);
    doc.state.panel_issues = try layout.drc.panelIssues(doc.state.gpa, &doc.state.model);
    doc.state.layer_issues = try doc.state.model.layerIssues(doc.state.gpa);
    checkNotices();
    doc.state.solve_ms = @as(f64, @floatFromInt(t0.untilNow(dvui.io, .awake).toNanoseconds())) / 1e6;
    doc.state.placed_rev = doc.state.model.revision;
    doc.state.flat.reset(doc.state.flat.tol);
    // Every view's: they hold the placement's renders.
    for (&view_slots) |*sl| if (sl.flat) |*f| f.reset(f.tol);
    // A selected row the flow no longer reaches gives way to its track.
    switch (doc.state.context) {
        .row => |r| if (flow_view.placedTrack(r.parent, r.region, r.row) == null and doc.state.model.hasParent(r.parent) and r.region < doc.state.model.regionsIn(r.parent).len) {
            doc.state.context = .{ .region = .{ .parent = r.parent, .region = r.region } };
        },
        else => {},
    }
}

// Fonts ------------------------------------------------------------------------
//
// The fonts window (fontwin.zig) finds and composes fonts; the document's
// composed fonts are resolved against the installed fonts it indexes, and
// the canvas renders with the faces that gives.

/// The face table labels render with: the resolved one, or the chosen
/// font alone.
/// GRAVEN_EXACT_TEXT set: text drawn from its outlines, not the atlas (to
/// compare the two).
pub var exact_text = false;

pub fn glyphAtlas() *glyphs.Atlas {
    if (doc.atlas == null) {
        doc.atlas = .init(doc.state.gpa);
        // GRAVEN_FIELDS_INLINE set: fields made on the drawing thread (to
        // compare).
        if (platform.env("GRAVEN_FIELDS_INLINE") == null) doc.atlas.?.startMaker(dvui.io, wakeGui);
    }
    return &doc.atlas.?;
}

fn facesChanged() void {
    if (doc.atlas) |*a| a.clear(true);
}

pub fn faceTable() []const *layout.Face {
    if (doc.resolved) |*r| return r.faces.items;
    return &doc.state.faces;
}

/// Resolves the document's styles' fonts again when the document changed.
fn resolveFonts(labels: *layout.Labels) void {
    // Any style: one that names no faces still takes its bold and italic
    // from the default face's family.
    const uses = doc.state.model.styles.items.len > 0;
    if (!uses) {
        if (doc.resolved) |*r| {
            labels.resolved = null;
            r.deinit();
            doc.resolved = null;
            facesChanged();
            labels.deinit();
            doc.state.labels = .init(doc.state.gpa, &doc.state.faces);
        }
        // Nothing holds the index's faces: earlier generations' can go.
        fontwin.releaseRetired();
        return;
    }
    const doc_changed = syncDocFonts();
    if (!doc_changed and doc.resolved != null and doc.resolved_rev == doc.state.model.revision and doc.resolved_gen == fontwin.generation) {
        fontwin.releaseRetired();
        return;
    }
    _ = fontwin.indexRecords(doc.state.gpa, false);
    var names_arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer names_arena.deinit();
    // The document's font folders first, then the installed fonts: as the
    // CLI finds them (folders.zig).
    const installed = fontwin.catalog(names_arena.allocator());
    const cat = if (doc.doc_fonts.faces.items.len > 0)
        (if (installed) |i| layout.fonts.join(names_arena.allocator(), doc.doc_fonts.catalog(), i) catch return else doc.doc_fonts.catalog())
    else
        installed orelse return;
    // The default face by name: a style set in it takes its bold and
    // italic from its family.
    const default_name: ?layout.model.FontName = if (doc.state.fonts.len > 0) .{ .family = doc.state.fonts[doc.state.font_choice].family, .style = doc.state.fonts[doc.state.font_choice].style } else null;
    const next = layout.fonts.resolveWith(doc.state.gpa, &doc.state.model, cat, doc.state.faces[0], default_name) catch return;
    const next_hash = next.hash();
    // The same faces for every style as before (an edit to the text, not
    // to fonts): the labels' renders and the glyph atlas stay; clearing
    // them made each key in a long flow set all of it again.
    if (!doc_changed and doc.resolved != null and next_hash == doc.resolved_hash and doc.resolved_gen == fontwin.generation) {
        if (doc.resolved) |*old| old.deinit();
        doc.resolved = next;
        doc.resolved_rev = doc.state.model.revision;
        labels.resolved = &doc.resolved.?;
        labels.faces = doc.resolved.?.faces.items;
        return;
    }
    doc.resolved_hash = next_hash;
    if (doc_changed) doc.state.placed_rev = std.math.maxInt(u64);
    if (doc.resolved) |*old| old.deinit();
    facesChanged();
    doc.resolved = next;
    doc.resolved_rev = doc.state.model.revision;
    // Fonts may have come or gone without the document changing: place
    // again, with the faces resolved now.
    if (doc.resolved_gen != fontwin.generation) doc.state.placed_rev = std.math.maxInt(u64);
    doc.resolved_gen = fontwin.generation;
    labels.syncResolved(&doc.resolved.?) catch {};
    // A font not installed is a problem (`refreshProblems`): logged,
    // highlighted, with its fixes.
}

/// Loads the document's folders' fonts when the document's place changed;
/// whether it did.
fn syncDocFonts() bool {
    const want: ?[]const u8 = doc.fonts_from orelse doc.file_path;
    const same = if (want) |w| (if (doc.doc_fonts_for) |h| std.mem.eql(u8, std.fs.path.dirname(w) orelse ".", h) else false) else doc.doc_fonts_for == null;
    if (doc.doc_fonts_loaded and same) return false;
    // Faces resolved from the old ones are dropped with them: resolve
    // again before anything draws.
    if (doc.resolved) |*r| {
        if (doc.state.labels) |*l| l.resolved = null;
        r.deinit();
        doc.resolved = null;
        facesChanged();
    }
    doc.doc_fonts.deinit(doc.state.gpa);
    doc.doc_fonts = .init(doc.state.gpa);
    if (doc.doc_fonts_for) |h| doc.state.gpa.free(h);
    doc.doc_fonts_for = if (want) |w| doc.state.gpa.dupe(u8, std.fs.path.dirname(w) orelse ".") catch null else null;
    doc.doc_fonts_loaded = true;
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const dirs = folders.dirsFor(arena.allocator(), dvui.io, want) catch return true;
    for (dirs) |d| doc.doc_fonts.addDir(doc.state.gpa, dvui.io, d) catch {};
    // The faces built into Graven (Source Serif 4, the flow editor's), when
    // no folder has them.
    for (editor_fonts.files) |f| doc.doc_fonts.addBytes(doc.state.gpa, f.bytes, f.name) catch {};
    return true;
}

/// Each font-window change that takes two actions is undone as one.
var font_step: u64 = 0;

fn hostSetStyleFace(style: layout.model.StyleId, role: []const u8, font: ?layout.model.FontName) void {
    act(.setStyleFace, .{ style, role, font }) catch {};
}
fn hostSetStyleFamily(style: layout.model.StyleId, main_font: layout.model.FontName, variants: fontwin.Variants) void {
    font_step += 1;
    setFamily(mergeKey(.{ "font family", font_step }), style, main_font, variants);
}

/// Style `style`'s text face and its italic and bolds, as one step (merge
/// key `key`); a variant the family lacks is cleared.
fn setFamily(key: u64, style: layout.model.StyleId, main_font: layout.model.FontName, variants: fontwin.Variants) void {
    _ = actM(key, .setStyleFace, .{ style, "text", @as(?layout.model.FontName, main_font) }) catch return;
    _ = actM(key, .setStyleFace, .{ style, "italic", variants.italic }) catch {};
    _ = actM(key, .setStyleFace, .{ style, "bold", variants.bold }) catch {};
    _ = actM(key, .setStyleFace, .{ style, "bold_italic", variants.bold_italic }) catch {};
}

fn fontHost() fontwin.Host {
    return .{
        .model = &doc.state.model,
        .setStyleFace = hostSetStyleFace,
        .setStyleFamily = hostSetStyleFamily,
    };
}

fn clearPlaced() void {
    doc.state.gpa.free(doc.state.intrusions);
    doc.state.intrusions = &.{};
    doc.state.gpa.free(doc.state.panel_issues);
    doc.state.panel_issues = &.{};
    doc.state.gpa.free(doc.state.layer_issues);
    doc.state.layer_issues = &.{};
    for (doc.state.solved.items) |*p| p.deinit();
    doc.state.solved.clearRetainingCapacity();
    doc.state.placed_rev = std.math.maxInt(u64);
}

/// A placed tile and the panel it is on.
const Found = struct { parent: Parent, tile: *const layout.place.PlacedTile };

pub fn findTile(id: TileId) ?Found {
    for (doc.state.solved.items, 0..) |*p, k| if (p.findTile(id)) |t| return .{ .parent = doc.state.model.parentAt(k), .tile = t };
    return null;
}

/// Where parent `p`'s frame origin sits in its space: a panel's (as
/// dragged, see `panelOrigin`), or a workspace's own (0, 0).
pub fn parentOrigin(p: Parent) geom.Point {
    return switch (p) {
        .space => .{ .x = 0, .y = 0 },
        .panel => |pi| panelOrigin(pi),
    };
}

/// Where panel `pi` sits on the worksheet: its origin, or its preview
/// position while it is being dragged (whole millimetres of travel).
pub fn panelOrigin(pi: usize) geom.Point {
    const o = doc.state.model.posOf(doc.state.model.panels.items[pi]);
    // It may be dragged past the sheet's edge, but keeps a grip on it.
    if (doc.state.moving) |mv| if (mv.panel == pi) {
        // Its origin on the grid when snapping; else wherever it is taken.
        // Or its edges and centre on another object's or a line.
        const p = doc.state.model.panels.items[pi];
        const sh = canvas_snap.snapMove(.{ .x0 = o.x, .y0 = o.y, .x1 = o.x + p.w, .y1 = o.y + p.h }, mv.at.x - mv.start.x, mv.at.y - mv.start.y, 0, 0, &.{p.id});
        const sx = sh.x;
        const sy = sh.y;
        return doc.state.model.clampOnSheet(pi, .{ .x = o.x + sx, .y = o.y + sy });
    };
    return o;
}

pub fn panelBox(pi: usize) geom.Box {
    const p = doc.state.model.panels.items[pi];
    const o = panelOrigin(pi);
    return .{ .x0 = o.x, .y0 = o.y, .x1 = o.x + p.w, .y1 = o.y + p.h };
}

/// Whether the document named on the command line has been opened.
var opened_arg = false;

/// GRAVEN_DUMP_OUTLINES=file.svg: the exact outlines of every glyph drawn,
/// in window pixels, written there (each frame's, at the start of the
/// next); to lay over a screenshot and see how the display path renders
/// them.
pub var dump_path: ?[]const u8 = null;
var dump_frame: u32 = 0;
var dump_svg: std.ArrayList(u8) = .empty;

pub fn dumpGlyph(area: dvui.Rect.Physical, face: *layout.Face, g: layout.render.GlyphItem, at: geom.Point) void {
    if (dump_path == null) return;
    const lifo = dvui.currentWindow().lifo();
    var arena: std.heap.ArenaAllocator = .init(lifo);
    defer arena.deinit();
    const o = layout.render.glyphOutline(arena.allocator(), face, g) catch return;
    for (o.wires) |c| {
        if (c.segments.len == 0) continue;
        const P = struct {
            pub fn px(ar: dvui.Rect.Physical, a: geom.Point, q: geom.Point) dvui.Point.Physical {
                return doc.state.view.toPx(ar, .{ .x = q.x + a.x, .y = q.y + a.y });
            }
        };
        const s0 = P.px(area, at, c.segments[0].start());
        dumpPrint("M{d:.3} {d:.3}", .{ s0.x, s0.y });
        for (c.segments) |seg| switch (seg) {
            .line => |p| {
                const q = P.px(area, at, p[1]);
                dumpPrint("L{d:.3} {d:.3}", .{ q.x, q.y });
            },
            .quad => |p| {
                const q1 = P.px(area, at, p[1]);
                const q2 = P.px(area, at, p[2]);
                dumpPrint("Q{d:.3} {d:.3} {d:.3} {d:.3}", .{ q1.x, q1.y, q2.x, q2.y });
            },
            .cubic => |p| {
                const q1 = P.px(area, at, p[1]);
                const q2 = P.px(area, at, p[2]);
                const q3 = P.px(area, at, p[3]);
                dumpPrint("C{d:.3} {d:.3} {d:.3} {d:.3} {d:.3} {d:.3}", .{ q1.x, q1.y, q2.x, q2.y, q3.x, q3.y });
            },
            .conic => |cc| {
                const q = P.px(area, at, cc.p[2]);
                dumpPrint("L{d:.3} {d:.3}", .{ q.x, q.y });
            },
            .arc => |ar| {
                const q = P.px(area, at, ar.ends[1]);
                dumpPrint("L{d:.3} {d:.3}", .{ q.x, q.y });
            },
        };
        dumpPrint("Z", .{});
    }
}

fn dumpPrint(comptime fmt: []const u8, args: anytype) void {
    var buf: [256]u8 = undefined;
    const t = std.fmt.bufPrint(&buf, fmt, args) catch return;
    dump_svg.appendSlice(doc.state.gpa, t) catch {};
}

/// Frame times (Mnemopyx, 16 Dec): each frame's time from the top of
/// `frame` to its end, in a fixed ring of the last `frame_ring.len` frames
/// with a running sum, so the average costs one add and one subtract. The
/// average is drawn on the title bar's right as the frame's last drawing
/// (`title_bar.drawFrameTime`); it can't include its own drawing, nor what
/// DVUI does after `frame` returns (deferred subwindow rendering, present).
var frame_ring: [120]u64 = @splat(0);
var frame_next: usize = 0;
var frame_filled: usize = 0;
var frame_sum: u64 = 0;
/// GRAVEN_FRAME_LOG set: each frame's time printed.
var frame_log = false;

fn recordFrame(ns: u64) void {
    frame_sum -= frame_ring[frame_next];
    frame_ring[frame_next] = ns;
    frame_sum += ns;
    frame_next = (frame_next + 1) % frame_ring.len;
    if (frame_filled < frame_ring.len) frame_filled += 1;
}

/// The average frame time over the ring, ms.
fn frameAverageMs() f64 {
    if (frame_filled == 0) return 0;
    return @as(f64, @floatFromInt(frame_sum)) / @as(f64, @floatFromInt(frame_filled)) / 1e6;
}

var elements_log_opened = false;

fn frame() !dvui.App.Result {
    // The frame's time: from here to the end of everything `frame` draws.
    const frame_start: std.Io.Timestamp = .now(dvui.io, .awake);
    title_bar.frame_time_slot = null;
    defer {
        const end: std.Io.Timestamp = .now(dvui.io, .awake);
        const ns: u64 = @intCast(@max(0, frame_start.durationTo(end).nanoseconds));
        recordFrame(ns);
        if (frame_log) {
            const ms = @as(f64, @floatFromInt(ns)) / 1e6;
            if (doc.atlas) |*ga| {
                std.debug.print("frame {d:.2} ms  atlas: {d} pages ({d} emptied), {d} rasters, {d} fields ({d:.1} MB, {d} forgotten); raster {d:.1} ms, upload {d:.1} ms\n", .{ ms, ga.pages.items.len, ga.evicted_pages, ga.made_rasters, ga.fields.count(), @as(f64, @floatFromInt(ga.field_bytes)) / (1 << 20), ga.evicted_fields, @as(f64, @floatFromInt(ga.raster_ns)) / 1e6, @as(f64, @floatFromInt(ga.upload_ns)) / 1e6 });
            } else std.debug.print("frame {d:.2} ms\n", .{ms});
        }
        // The last thing the frame draws.
        title_bar.drawFrameTime(frameAverageMs());
    }
    keymap.beginFrame();
    defer flow_view.noteTextFocus();
    // The part a Browser click in another part asked for; then the active
    // view's part the current one (a part drawn in another view, or listed
    // in the Browser, was made current for that).
    if (part_to_activate) |id| {
        part_to_activate = null;
        if (doc.open_parts.items.len > 0 and vl.views[vl.active].part != id) activatePart(id);
    }
    if (doc.open_parts.items.len > 0) doc.backToActivePart();
    if (links.poll()) |done| linksFetched(done);
    // The screen's profile changed, or the window went to another screen.
    if (dvui.backend.kind == .sdl3) if (screen_profile.takeChanged()) {
        reloadScreenProfile();
    };
    if (!elements_log_opened) {
        elements_log_opened = true;
        if (platform.env("GRAVEN_ELEMENTS_LOG")) |path| elements_log = std.Io.Dir.cwd().createFile(dvui.io, path, .{}) catch null;
    }
    // Elements drawn outside any group (menus, the tools) are in none.
    elem_group = "";
    base_group = "";
    // A press away from a field being edited ends the edit first.
    accepted.on_accept = newFieldStep;
    accepted.measure_unit_get = measureUnitGet;
    accepted.measure_unit_set = measureUnitSet;
    accepted.beginFrame();
    if (leave_field) {
        leave_field = false;
        // Fields are in the panes' own subwindows too (pinned over the
        // canvas): none keeps the keyboard, the main window takes it.
        for (all_panes) |p| if (p.sub_id) |id| dvui.focusWidget(null, id, null);
        dvui.focusSubwindow(dvui.currentWindow().data().id, null);
        dvui.focusWidget(null, null, null);
    }
    // Where the selection and the flow cursor are before this frame's keys.
    const step_from = stepSignature();
    // Buttons pressed last frame (or by a script): their actions.
    dispatchButtons();
    // GRAVEN_SHEET=1: the document's first sheet opened beside the canvas,
    // once (for looking at sheets under a test display); the id of a
    // built-in sheet (`css-named-colours`) or an extension's
    // (`iso-metric-coarse`): that one added, chosen and opened.
    // (A few frames in: a sample is loaded first.)
    if (env_sheet_frames < 30) env_sheet_frames += 1;
    if (!env_sheet_opened and env_sheet_frames >= 5) if (platform.env("GRAVEN_SHEET")) |which| if (layout.datasheets.builtin(which) != null) {
        env_sheet_opened = true;
        sheet_view.addBuiltinSheet(which);
    } else {
        // An extension's sheet (`unified-inch`: an extension's
        // sheets/unified-inch.csv), imported, chosen and opened.
        var pb: [128]u8 = undefined;
        const path = std.fmt.bufPrint(&pb, "sheets/{s}.csv", .{which}) catch "";
        for (wasm_widgets.exts) |x| if (wasm_widgets.extensionFile(x.id, path) != null) {
            env_sheet_opened = true;
            if (sheet_view.importFromExtension(x.id, path, which)) |id| {
                doc.state.context = .{ .sheet = id };
                openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
            }
            break;
        };
    };
    // GRAVEN_FLOW=1: the workspace of the document's longest flow opened
    // (its galley), once; GRAVEN_FLOW=name: that flow's; =independent: the
    // longest made first-order (under Flows in the Browser), then opened.
    if (!flow_view.view.env_flow_done and env_sheet_frames >= 5) {
        flow_view.view.env_flow_done = true;
        if (platform.env("GRAVEN_FLOW")) |which| {
            var best: ?layout.model.ObjectId = null;
            var most: usize = 0;
            for (doc.state.model.flows.items) |f| {
                if (std.mem.eql(u8, f.name, which)) {
                    best = f.id;
                    break;
                }
                if (f.items.items.len > most) {
                    most = f.items.items.len;
                    best = f.id;
                }
            }
            // GRAVEN_FLOW=independent: that flow made first-order first.
            if (best) |id| if (std.mem.eql(u8, which, "independent")) {
                _ = act(.setFlowFirstOrder, .{ id, true }) catch {};
            };
            flow_view.view.open_flow_pending = best;
        }
    }
    // GRAVEN_VIEW3D=1: the document's first plan opened in a manufacturing
    // view, shown in 3D (with GRAVEN_SAMPLE=hp15c, for instance);
    // GRAVEN_PLAN_VIEW=1: the same from above (contact sheets, plan 5).
    if (!env_view3d_done and env_sheet_frames >= 5) {
        const flat = platform.env("GRAVEN_PLAN_VIEW") != null;
        if (platform.env("GRAVEN_VIEW3D") == null and !flat) env_view3d_done = true;
        if (!env_view3d_done and doc.state.model.plans.items.len > 0) {
            env_view3d_done = true;
            // GRAVEN_PLAN_VIEW=n: the nth plan (from 1).
            const nth: usize = if (platform.env("GRAVEN_PLAN_VIEW")) |v| (std.fmt.parseInt(usize, v, 10) catch 1) else 1;
            manufacture_view.showManufactureView(doc.state.model.plans.items[@min(@max(nth, 1), doc.state.model.plans.items.len) - 1].id);
            if (!flat) {
                vl.views[vl.active].solid = true;
                camera3d.cams[vl.active].set = false;
            }
        }
    }
    // GRAVEN_DEPTH=1: the canvas shown in depth (a few frames in, its
    // panels laid out).
    if (!env_depth_done) {
        if (platform.env("GRAVEN_DEPTH") == null) env_depth_done = true;
        if (!env_depth_done and env_sheet_frames >= 20 and activeKind() == .canvas and !doc.state.model.isEmptyPart() and doc.state.placed_rev == doc.state.model.revision) {
            env_depth_done = true;
            // GRAVEN_TILE_DEPTH=mm: every tile prototype that height in 3D
            // (`mm!`: its 3D references dropped, so the height shows).
            if (platform.env("GRAVEN_TILE_DEPTH")) |t| if (std.fmt.parseFloat(f64, std.mem.trimEnd(u8, t, "!")) catch null) |h| {
                for (doc.state.model.prototypes.items) |pr| {
                    var np = pr;
                    np.depth = h;
                    if (std.mem.endsWith(u8, t, "!")) np.solids = &.{};
                    _ = act(.setPrototype, .{ pr.id, np }) catch {};
                }
            };
            vl.views[vl.active].solid = true;
            camera3d.cams[vl.active].set = false;
        }
        if (!env_depth_done) dvui.refresh(null, @src(), null);
    }
    // GRAVEN_PART=1: Part Design's steps on the canvas's first panel.
    if (!env_part_done) {
        if (platform.env("GRAVEN_PART") == null) env_part_done = true;
        if (!env_part_done and env_sheet_frames >= 20 and activeKind() == .canvas and !doc.state.model.isEmptyPart() and doc.state.placed_rev == doc.state.model.revision) {
            env_part_done = true;
            part_design.partDemo();
        }
        if (!env_part_done) dvui.refresh(null, @src(), null);
    }
    if (!part_design.env_export_mesh_done and env_part_done) {
        if (platform.env("GRAVEN_EXPORT_MESH")) |f| {
            if (doc.state.placed_rev == doc.state.model.revision) {
                part_design.env_export_mesh_done = true;
                exportMesh(f);
                std.debug.print("GRAVEN_EXPORT_MESH: {s}\n", .{doc.state.status});
            } else dvui.refresh(null, @src(), null);
        } else part_design.env_export_mesh_done = true;
    }
    // GRAVEN_PLAN_CHECK=1: the last plan opened in a manufacturing view
    // (from above) and checked, once its panels are laid out.
    if (!env_plan_check_done and env_sheet_frames >= 5) {
        if (platform.env("GRAVEN_PLAN_CHECK") == null or doc.state.model.plans.items.len == 0) env_plan_check_done = true;
        if (!env_plan_check_done) {
            const pid = doc.state.model.plans.items[doc.state.model.plans.items.len - 1].id;
            if (env_sheet_frames == 5) manufacture_view.showManufactureView(pid);
            if (env_sheet_frames >= 20) {
                env_plan_check_done = true;
                manufacture_view.runPlanChecks(pid);
                doc.state.context = .{ .plan = pid };
            }
        }
    }
    // GRAVEN_PRESS=<element id>: that button's action run once, a few
    // frames in.
    if (!env_press_done and env_sheet_frames >= 10) {
        env_press_done = true;
        // Its action run on the context, as its key would: drawn or not
        // (a button scrolled out of Properties too).
        if (platform.env("GRAVEN_PRESS")) |id| if (buttonActionId(id)) |aid| {
            _ = runButtonAction(.{ .action = aid, .arg = 0 });
        };
    }
    // A plan made a moment ago (Make as a PCB): checked once laid out.
    manufacture_view.runPendingChecks();
    // GRAVEN_PLAN_WRITE=1: the last plan's files written, once its panels
    // are laid out (the status says where).
    if (!env_plan_write_done and platform.env("GRAVEN_PLAN_WRITE") != null and env_sheet_frames < 20) dvui.refresh(null, @src(), null);
    if (!env_plan_write_done and env_sheet_frames >= 20) {
        if (platform.env("GRAVEN_PLAN_WRITE") == null or doc.state.model.plans.items.len == 0) env_plan_write_done = true;
        if (!env_plan_write_done and doc.state.placed_rev == doc.state.model.revision) {
            env_plan_write_done = true;
            manufacture_view.writePlanFiles(doc.state.model.plans.items[doc.state.model.plans.items.len - 1].id);
            std.debug.print("GRAVEN_PLAN_WRITE: {s}\n", .{doc.state.status});
        } else if (!env_plan_write_done) dvui.refresh(null, @src(), null);
    }
    // GRAVEN_PALETTE=file: that palette imported as a colour sheet, once.
    if (!env_palette_done and env_sheet_frames >= 5) {
        env_palette_done = true;
        if (platform.env("GRAVEN_PALETTE")) |p| {
            importColours(p);
            env_sheet_opened = true;
        }
    }
    if (!env_sheet_opened and doc.state.model.sheets.items.len > 0) {
        env_sheet_opened = true;
        if (platform.env("GRAVEN_SHEET") != null) doc.open_texts_sheet = doc.state.model.sheets.items[0].id;
    }
    if (doc.open_texts_sheet) |id| {
        doc.open_texts_sheet = null;
        openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
    }
    if (doc.close_home) |h| {
        doc.close_home = null;
        sketch_session.closeSpaceViewports(h);
    }
    if (doc.delete_sketch != .none) {
        const id = doc.delete_sketch;
        doc.delete_sketch = .none;
        sketch_session.deleteSketchNow(id);
    }
    if (sketch_session.new_drawing) {
        sketch_session.new_drawing = false;
        sketch_session.newSketchInOwnSpace();
        sketch_session.followHome();
    }
    if (doc.sample_edit_home) |home| {
        doc.sample_edit_home = null;
        sketch_session.openHome(home);
        sketch_session.followHome();
        // The deck's card face: its picture chosen.
        if (samples.sample_pick_picture) if (sketch_session.skItem()) |it| {
            samples.sample_pick_picture = false;
            const pics = skl.library.pictures(it.sketch, dvui.currentWindow().arena()) catch &.{};
            if (pics.len > 0) sketch_select.skSelectObject(it.sketch, pics[0], false, null);
        };
    }
    if (samples.sample_keycap_sketch) {
        // GRAVEN_SAMPLE=keycap-sketch: the PC keyboard; a new sketch in
        // its own space with the DSA 1u cap's top face and its foot as
        // external geometry, the top chosen (Properties shows the object
        // and the faces to add).
        samples.sample_keycap_sketch = false;
        sketch_session.newSketchInOwnSpace();
        sketch_session.followHome();
        if (doc.sketch_edit != null) if (doc.state.model.reference3dByName("DSA 1u")) |ri| {
            sketch_external.sk_ext_ref = ri;
            if (sketch_external.refFaces(ri)) |faces| {
                const ups = sketch_external.upFaces(dvui.currentWindow().arena(), faces);
                if (ups.len > 0) {
                    // The foot as construction; the dish (one closed
                    // path) as the sketch's profile.
                    sketch_tools.sk_construction = true;
                    sketch_external.skAddExternalFace(ups[ups.len - 1]);
                    sketch_tools.sk_construction = false;
                    const dish = for (ups) |fi| {
                        if (faces[fi].surface == .sphere) break fi;
                    } else ups[0];
                    sketch_external.skAddExternalFace(dish);
                    if (sketch_session.skItem()) |it| {
                        const n = it.sketch.geometry.items.len;
                        if (n > 0) sketch_select.skClickSelect(.{ .curve = @intCast(n - 1) }, false);
                    }
                }
            }
        };
        // GRAVEN_SAMPLE=keycap-tile: that sketch then applied to the key
        // prototype, one size, placed from its tiles' centres.
        if (samples.sample_keycap_tile) if (doc.sketch_edit) |r| {
            samples.sample_keycap_tile = false;
            const index = r.sketch;
            sketch_session.finishSketch();
            for (doc.state.model.prototypes.items) |pr| if (std.mem.eql(u8, doc.state.model.nameOf(pr), "key")) {
                if (act(.applySketch, .{ pr.id, index, "", "", geom.Point{ .x = 0, .y = 0 } })) {
                    actV(.setPrototypeSketchCentred, .{ pr.id, true });
                    doc.state.context = .{ .prototype = pr.id };
                } else |err| tell(tile_sketch.applyError(err));
                break;
            };
        };
    }
    ref_planes.samplePoll();
    if (samples.sample_sketch_space) {
        samples.sample_sketch_space = false;
        sketch_session.newSketchInOwnSpace();
        sketch_session.followHome();
        if (doc.sketch_edit != null) {
            _ = sketch_session.skEdit(.{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 12 } });
            _ = sketch_session.skEdit(.{ .circle = .{ .c = .{ .x = 0, .y = 0 }, .r = 5 } });
        }
    }
    if (samples.sample_objects) {
        // GRAVEN_SAMPLE=objects: a pentagon and a polar array as composite
        // objects in a new sketch; a side of the pentagon selected, so
        // Properties shows the object (GRAVEN_OBJECT_SIDES: its sides then
        // changed, as from Properties).
        samples.sample_objects = false;
        sketch_session.newSketchInOwnSpace();
        sketch_session.followHome();
        if (doc.sketch_edit != null) {
            if (sketch_session.skEdit(.{ .polygon = .{ .c = .{ .x = -18, .y = 0 }, .corner = .{ .x = -18, .y = 12 }, .sides = 5 } })) |side| sketch_select.skClickSelect(.{ .curve = side }, false);
            _ = sketch_session.skEdit(.{ .array = .{ .polar = true, .at = .{ .x = 18, .y = 0 }, .to = .{ .x = 18, .y = 12 }, .cols = 8, .rows = 2 } });
            if (platform.env("GRAVEN_OBJECT_SIDES")) |v| {
                const n = std.fmt.parseFloat(f64, v) catch 5;
                if (sketch_session.skItem()) |it| if (skSelectedObject(it)) |obj| {
                    _ = sketch_session.skEdit(.{ .object_prop = .{ .object = obj, .name = "sides", .value = n } });
                };
                doc.sk_sel.clearRetainingCapacity();
                if (sketch_session.skItem()) |it| for (it.sketch.geometry.items, 0..) |g, gi| {
                    if (!g.removed and g.kind == .segment and !g.construction and skl.composite.objectOf(it.sketch, @intCast(gi)) != null) {
                        sketch_select.skClickSelect(.{ .curve = @intCast(gi) }, false);
                        break;
                    }
                };
            }
        }
    }
    if (samples.sample_tessellation) {
        samples.sample_tessellation = false;
        samples.loadTessellationSample();
    }
    if (samples.sample_dial) {
        samples.sample_dial = false;
        samples.loadDialSample();
    }
    if (samples.sample_nameplate) {
        samples.sample_nameplate = false;
        loadNameplateStarter();
    }
    if (guide_starter) |ci| {
        guide_starter = null;
        makeGuideStarter(ci);
    }
    if (samples.keep_part_after_samples) {
        samples.keep_part_after_samples = false;
        keepPartInProject(if (guide) |g| use_cases.all[g].title else null);
    }
    if (samples.sample_round_rect) {
        samples.sample_round_rect = false;
        samples.loadRoundRectSample();
    }
    if (samples.sample_slots) {
        samples.sample_slots = false;
        samples.loadSlotsSample();
    }
    if (samples.sample_builder) {
        samples.sample_builder = false;
        samples.loadBuilderSample();
    }
    if (samples.sample_fillets) {
        samples.sample_fillets = false;
        samples.loadFilletsSample();
    }
    if (samples.sample_ellipses) {
        samples.sample_ellipses = false;
        samples.loadEllipsesSample();
    }
    if (samples.sample_bezier) {
        samples.sample_bezier = false;
        samples.loadBezierSample();
    }
    // New sketch from the canvas's key or button: made here, between
    // frames, so its tab opens (made amid the canvas's events, the tab
    // was taken back).
    if (new_sketch_pending) {
        new_sketch_pending = false;
        if (new_sketch_on) |pi| part_design.newSketchOnFace(pi) else sketch_session.newSketchInOwnSpace();
        new_sketch_on = null;
    }
    if (flow_view.view.open_flow_pending) |id| {
        flow_view.view.open_flow_pending = null;
        flow_view.openFlowSpace(id);
    }
    if (open_sketch_pending) |ski| {
        open_sketch_pending = null;
        if (act(.homeSpace, .{ski})) |home| sketch_session.openHome(home) else |_| tell("The sketch's own space was not made. ");
    }
    if (samples.sample_wires) {
        samples.sample_wires = false;
        samples.loadWiresSample();
    }
    if (samples.sample_circles) {
        samples.sample_circles = false;
        samples.loadCirclesSample();
    }
    if (samples.sample_sketch_transforms) {
        samples.sample_sketch_transforms = false;
        samples.loadSketchTransformsSample();
    }
    if (samples.sample_arcs) {
        samples.sample_arcs = false;
        samples.loadArcsSample();
    }
    // GRAVEN_TRACK_TURN=degrees: every track of the sample turned so, once
    // it has some (track rotation to look at).
    if (!track_turn_done) if (platform.env("GRAVEN_TRACK_TURN")) |v| {
        // "deg" turns every track; "deg,n" only the nth (counted over all).
        var parts = std.mem.splitScalar(u8, v, ',');
        const deg = std.fmt.parseFloat(f64, parts.first()) catch 0;
        const only: ?usize = if (parts.next()) |n| std.fmt.parseInt(usize, n, 10) catch null else null;
        var seen: usize = 0;
        for (0..doc.state.model.parentCount()) |k| {
            const pi = doc.state.model.parentAt(k);
            for (doc.state.model.regionsIn(pi), 0..) |_, ri| {
                track_turn_done = true;
                seen += 1;
                if (only) |o| if (o != seen - 1) continue;
                act(.setRegionTransform, .{ pi, ri, geom.Transform{ .rotate = std.math.degreesToRadians(deg) } }) catch {};
            }
        }
    };
    sketch_select.skPruneSelection();
    ghost_pane.fieldsFollowTheme();
    // Glyph fields made since the last frame.
    if (doc.atlas) |*ga| _ = ga.beginFrame();
    if (dump_path) |p| {
        dump_frame += 1;
        if (dump_svg.items.len > 0) {
            const head = "<svg xmlns=\"http://www.w3.org/2000/svg\"><path fill=\"none\" d=\"";
            const svg_text = std.mem.concat(doc.state.gpa, u8, &.{ head, dump_svg.items, "\"/></svg>\n" }) catch "";
            std.Io.Dir.cwd().writeFile(dvui.io, .{ .sub_path = p, .data = svg_text }) catch {};
            dump_svg.clearAndFree(doc.state.gpa);
        }
    }
    if (desktop.take()) |s| applyDesktop(dvui.currentWindow(), s);
    // `graven-gui file.gnf` opens that document.
    if (!opened_arg) {
        opened_arg = true;
        if (dvui.App.main_init) |mi| {
            const args = mi.minimal.args.toSlice(dvui.currentWindow().arena()) catch &.{};
            // `--dev`: developer mode for this run; the first other
            // argument, the document.
            var doc_arg: ?[]const u8 = null;
            for (args[@min(1, args.len)..]) |a| {
                if (std.mem.eql(u8, a, "--dev")) {
                    maturity.forced = true;
                    maturity.on = true;
                } else if (doc_arg == null) doc_arg = a;
            }
            if (doc_arg) |d| openDocument(d);
        }
        // GRAVEN_SAMPLE=hp15c or keyboard: a new canvas with that sample, for
        // trying the app (and its tests) without the menus.
        exact_text = platform.env("GRAVEN_EXACT_TEXT") != null;
        // GRAVEN_FONTS_WINDOW set: the Fonts window opens at start.
        if (platform.env("GRAVEN_FONTS_WINDOW") != null) fontwin.open = true;
        // GRAVEN_INSPECTOR set: the object inspector opens at start (in
        // developer mode only, as from its menu item).
        if (platform.env("GRAVEN_INSPECTOR") != null) inspector.open = true;
        // GRAVEN_SETTINGS=extensions (a section): Settings open at start.
        if (platform.env("GRAVEN_SETTINGS")) |v| settings_pending = std.meta.stringToEnum(settings_view.Section, v) orelse .general;
        frame_log = platform.env("GRAVEN_FRAME_LOG") != null;
        keymap.log = platform.env("GRAVEN_KEY_LOG") != null;
        if (platform.env("GRAVEN_DUMP_OUTLINES")) |v| dump_path = v;
        if (platform.env("GRAVEN_TEXT_GAMMA")) |v| glyphs.gamma = std.fmt.parseFloat(f64, v) catch glyphs.gamma;
        if (platform.env("GRAVEN_TEXT_DARKEN")) |v| glyphs.darken = std.fmt.parseFloat(f64, v) catch glyphs.darken;
        if (platform.env("GRAVEN_SAMPLE")) |which| {
            if (canvas_prompt) createCanvas(.mm);
            // The two keyboards are example files (examples/, from the
            // repository's root), opened as untitled copies.
            if (std.mem.eql(u8, which, "hp15c")) openExample("examples/hp15c.gnf") else if (std.mem.eql(u8, which, "keyboard")) openExample("examples/pc-keyboard.gnf") else if (std.mem.eql(u8, which, "text")) _ = loadText() catch {} else if (std.mem.eql(u8, which, "sketch")) samples.loadSketchSample() else if (std.mem.eql(u8, which, "diameters")) samples.loadDiametersSample() else if (std.mem.eql(u8, which, "sketch-panel")) samples.loadSketchPanelSample() else if (std.mem.eql(u8, which, "sketch-texts")) {
                samples.sample_texts = true;
                samples.loadSketchPanelSample();
            } else if (std.mem.eql(u8, which, "interface")) {
                samples.loadInterfaceSample();
            } else if (std.mem.eql(u8, which, "connections")) {
                samples.sample_connections = true;
                samples.loadSketchPanelSample();
            } else if (std.mem.eql(u8, which, "sketch-fab")) {
                samples.sample_fab = true;
                samples.loadSketchPanelSample();
            } else if (std.mem.eql(u8, which, "drawing-panel")) samples.loadDrawingPanelSample() else if (std.mem.eql(u8, which, "transforms")) samples.loadTransformsSample() else if (std.mem.eql(u8, which, "faults")) samples.loadFaultsSample() else if (std.mem.eql(u8, which, "sequence")) samples.loadSequenceSample() else if (std.mem.eql(u8, which, "array")) samples.loadArraySample() else if (std.mem.eql(u8, which, "sketch-space")) {
                samples.sample_sketch_space = true;
            } else if (std.mem.eql(u8, which, "keycap-sketch") or std.mem.eql(u8, which, "keycap-tile")) {
                openExample("examples/pc-keyboard.gnf");
                samples.sample_keycap_sketch = true;
                samples.sample_keycap_tile = std.mem.eql(u8, which, "keycap-tile");
            } else if (std.mem.eql(u8, which, "objects")) {
                samples.sample_objects = true;
            } else if (std.mem.eql(u8, which, "tessellation")) {
                samples.sample_tessellation = true;
            } else if (std.mem.eql(u8, which, "unhandled")) {
                openExample("examples/eurorack.gnf");
                samples.addUnhandledObjects();
            } else if (std.mem.eql(u8, which, "eurorack")) {
                samples.loadEurorackSample();
            } else if (std.mem.eql(u8, which, "grid-fill")) {
                samples.loadGridFillSample();
            } else if (std.mem.eql(u8, which, "hex-tiles")) {
                samples.loadHexTilesSample();
            } else if (std.mem.eql(u8, which, "deck")) {
                samples.loadDeckSample();
            } else if (std.mem.eql(u8, which, "deeds")) {
                samples.loadDeedsSample();
            } else if (std.mem.eql(u8, which, "board")) {
                samples.loadBoardSample();
            } else if (std.mem.eql(u8, which, "pieces")) {
                samples.loadPiecesSample();
            } else if (std.mem.eql(u8, which, "rulebook")) {
                samples.loadRulebookSample();
            } else if (std.mem.eql(u8, which, "money")) {
                samples.loadMoneySample();
            } else if (std.mem.eql(u8, which, "dial")) {
                samples.sample_dial = true;
            } else if (std.mem.eql(u8, which, "round-rect")) {
                samples.sample_round_rect = true;
            } else if (std.mem.eql(u8, which, "slots")) {
                samples.sample_slots = true;
            } else if (std.mem.eql(u8, which, "builder")) {
                samples.sample_builder = true;
            } else if (std.mem.eql(u8, which, "fillets")) {
                samples.sample_fillets = true;
            } else if (std.mem.eql(u8, which, "ellipses")) {
                samples.sample_ellipses = true;
            } else if (std.mem.eql(u8, which, "bezier")) {
                samples.sample_bezier = true;
            } else if (std.mem.eql(u8, which, "wires")) {
                samples.sample_wires = true;
            } else if (std.mem.eql(u8, which, "sketch-transforms")) {
                samples.sample_sketch_transforms = true;
            } else if (std.mem.eql(u8, which, "circles")) {
                samples.sample_circles = true;
            } else if (std.mem.eql(u8, which, "arcs")) {
                samples.sample_arcs = true;
            } else if (std.mem.eql(u8, which, "columns")) samples.loadColumnsSample() catch {} else if (std.mem.eql(u8, which, "columns-free")) samples.loadColumnsSampleWith(false) catch {} else if (std.mem.eql(u8, which, "flow-turned")) samples.loadFlowTurned() catch {} else if (std.mem.eql(u8, which, "typography")) loadTypography() catch {} else if (std.mem.eql(u8, which, "shapes")) samples.loadShapesSample() catch {};
        }
        // GRAVEN_GUIDE_CHAPTER=n: the board-game guide's nth chapter
        // started (its project made), the Guide pane open.
        if (platform.env("GRAVEN_GUIDE_CHAPTER")) |v| {
            const n = std.fmt.parseInt(usize, v, 10) catch 0;
            if (canvas_prompt and n >= 1 and n <= guides.board_game.chapters.len) startGuideChapter(n - 1);
        }
        // GRAVEN_USE_CASE=n: the start screen's nth use case chosen.
        if (platform.env("GRAVEN_USE_CASE")) |v| {
            const n = std.fmt.parseInt(usize, v, 10) catch 0;
            if (canvas_prompt and n >= 1 and n <= use_cases.all.len) openUseCase(n - 1);
            // GRAVEN_GUIDE=0: its steps not shown (for pictures of it).
            if (platform.env("GRAVEN_GUIDE")) |g| if (std.mem.eql(u8, g, "0")) {
                guide = null;
            };
        }
        // GRAVEN_FIGURE=file.svg: that drawing imported as a figure, made
        // the context.
        if (platform.env("GRAVEN_FIGURE")) |path| {
            if (canvas_prompt) createCanvas(.mm);
            figure_props.importFigure(path);
        }
        // GRAVEN_IMPORT_SHEET=file.xlsx (or .csv): that file imported as
        // File › Import sheet does.
        if (platform.env("GRAVEN_IMPORT_SHEET")) |path| sheet_view.importSheet(path);
        // GRAVEN_IMPORT_TEXT=file.rtf (or plain text): that file imported
        // as a new (Native) flow, run through the canvas's first track
        // when there is one (with GRAVEN_SAMPLE=text: in place of its own).
        if (platform.env("GRAVEN_IMPORT_TEXT")) |path| {
            if (canvas_prompt) createCanvas(.mm);
            doc.track_cursor = null;
            doc.state.context = .file;
            const before = doc.state.model.flows.items.len;
            importText(path);
            if (doc.state.model.flows.items.len > before) if (doc.state.model.canvas()) |cv| if (doc.state.model.regionsIn(cv).len > 0) {
                const id = doc.state.model.flows.items[doc.state.model.flows.items.len - 1].id;
                act(.assignTrack, .{ cv, 0, id, null }) catch tell("The imported flow could not run through the track. ");
            };
        }
        // GRAVEN_IMAGE=file.png: that image placed as a reference image,
        // made the context.
        if (platform.env("GRAVEN_IMAGE")) |path| {
            if (canvas_prompt) createCanvas(.mm);
            canvas_images.placeImage(path);
        }
        // GRAVEN_MODEL=file.step[;file2.step …]: each imported as a 3D
        // model (File › Import 3D model) and placed on the canvas, side by
        // side from the view's centre; the last one chosen.
        if (platform.env("GRAVEN_MODEL")) |list| {
            if (canvas_prompt) createCanvas(.mm);
            var it = std.mem.splitScalar(u8, list, ';');
            var x = doc.state.view.cx;
            while (it.next()) |path| {
                if (path.len == 0) continue;
                refs3d.addReference3d(path);
                const ri = switch (doc.state.context) {
                    .reference3d => |i| i,
                    else => continue,
                };
                // GRAVEN_MODEL_UP=y (or x): the files' up axis.
                if (platform.env("GRAVEN_MODEL_UP")) |u| if (std.meta.stringToEnum(layout.model.Up3d, u)) |up| {
                    var r = doc.state.model.references3d.items[ri];
                    r.up = up;
                    act(.setReference3d, .{ r.id, r }) catch {};
                };
                const t = placed_models.topOf(doc.state.model.references3d.items[ri]) orelse continue;
                const cx = doc.state.view.cx;
                doc.state.view.cx = x + t.size[0] / 2;
                placed_models.placeOnCanvas(ri);
                doc.state.view.cx = cx;
                x += t.size[0] + 5;
            }
        }
        // GRAVEN_WORK_AREA=x0,y0,x1,y1: a frame with that boundary (mm),
        // the canvas's panels moved into it, shown (the work area check).
        if (platform.env("GRAVEN_WORK_AREA")) |v| samples.sampleWorkArea(v);
        // GRAVEN_VIEW=cx,cy,ppm: the view's centre (mm) and zoom (px/mm).
        if (platform.env("GRAVEN_VIEW")) |v| {
            var it = std.mem.splitScalar(u8, v, ',');
            var vals: [3]f64 = .{ doc.state.view.cx, doc.state.view.cy, doc.state.view.ppm };
            for (&vals) |*x| x.* = std.fmt.parseFloat(f64, it.next() orelse break) catch x.*;
            doc.state.view.cx = vals[0];
            doc.state.view.cy = vals[1];
            doc.state.view.ppm = vals[2];
            doc.state.view.fit = null;
        }
    }
    try update();
    updateModeStack();
    // Digraphs take their characters before anything reads them; then the
    // place text is typed this frame is the next one's.
    digraphEvents();
    caret_mark = null;
    defer {
        digraphHint();
        keyChoiceHint();
        flow_view.caseHint();
        flow_view.caseOverlay();
        text_wanted = dvui.currentWindow().textInputRequested();
    }

    var root = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .background = true, .style = .window });
    defer root.deinit();
    // Undo and redo take their keys before any widget does.
    historyKeys(root.data());
    recovery_log.tick(root.data().id);
    // The fonts window, a window of its own, while open.
    fontwin.window(fontHost(), doc.state.gpa);
    // The Browser inspects (a developer tool) only in developer mode.
    if (maturity.hidden("tools.inspector")) inspector.open = false;
    displayWindow();
    sizeWindow();

    if (title_bar.titleBar()) |r| return r;

    // No document yet: the start screen, none of the canvas's interface.
    if (!canvas_prompt and !doc.state.model.isEmptyPart() and activeKind() != .home) ribbon_pane.ribbon();
    if (canvas_prompt) {
        startScreen();
        startPrompts();
        logStatus();
        savePrefsIfChanged();
        updateWindowTitle();
        if (quit_now) {
            recovery_log.finish();
            return .close;
        }
        return .ok;
    }

    {
        // The body, the docked bottom bar and the bottom edge's strip are
        // placed explicitly, so a tall pane can never push them off the
        // bottom of the window.
        var rest = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both });
        defer rest.deinit();
        body_px = rest.data().borderRectScale().r;
        panesForView();
        const size = rest.data().contentRect();
        const t: f32 = tab_size;
        // The edges' strips and the views; the panes lie over the views
        // (`overlays`), never moving them.
        const body_h = @max(0, size.h - t);
        {
            var body = dvui.box(@src(), .{ .dir = .horizontal }, .{ .rect = .{ .x = 0, .y = 0, .w = size.w, .h = body_h } });
            defer body.deinit();
            sideStrip(&tree_pane, body_h, 1);
            // The Guide pane, docked: the views narrowed to leave it room.
            const guide_w: f32 = if (guide_open and !canvas_prompt) guide_width else 0;
            viewArea(@max(100, size.w - 2 * t - guide_w));
            guidePane(body_h);
            rightStrip(body_h);
        }
        {
            // The bottom edge: the bottom bar's tab, as wide as the bar,
            // then the log's at the right, as wide as the log.
            var strip = dvui.box(@src(), .{}, .{ .rect = .{ .x = 0, .y = size.h - t, .w = size.w, .h = t }, .background = true, .color_fill = .{ .color = colors.titlebar } });
            defer strip.deinit();
            // Where the log lies over the views, in the strip's terms.
            const lr = logRect(region_rect);
            const lw = lr.w;
            const lx = @max(t, lr.x - region_rect.x + t);
            applyTab(&bottom_pane, ghost_pane.tab(&bottom_pane, .{ .x = t, .y = 0, .w = @max(0, lx - t - log_tab_gap), .h = t }, 3));
            applyTab(&log_pane, ghost_pane.tab(&log_pane, .{ .x = lx, .y = 0, .w = lw, .h = t }, 5));
            logTabLabel(.{ .x = lx, .y = 0, .w = lw, .h = t });
        }
    }
    try overlays();
    useCaseGuide();
    guidePulseDraw();
    guideBeatDraw();
    logStatus();
    // The ribbon's drops, over the panes.
    if (!canvas_prompt and !doc.state.model.isEmptyPart()) ribbon_pane.ribbonDrops();
    savePrefsIfChanged();
    updateWindowTitle();
    if (quit_now) {
        recovery_log.finish();
        return .close;
    }
    // Ghosts answer the pointer on their tabs when hot edges are on;
    // auto-hide panes always. Then the slides, and the hot corners.
    // The Browser held in while no view is open (derived: once a tab opens
    // it follows its own mode again).
    tree_pane.held = vl.isEmpty();
    ghost_pane.hotEdges(&all_panes, root.data().id);
    ghost_pane.slide(&all_panes, root.data().id);
    hotCorners(root.data().id);
    canvas_pointer.sparkFrameEnd();
    revealStep(step_from);
    return .ok;
}

// Panes ---------------------------------------------------------------------
//
// The tree, the tools with the properties, and the bottom bar (the
// expression and status lines) are ghost panes (see ghost.zig): attached to
// an edge of the window, with a tab along that edge whose icons choose the
// pane's mode (ghost over the canvas, docked beside it, or hidden), and
// whose body makes a ghost pane active or ghost again.

pub var tree_pane: ghost_pane.Pane = .{ .id = "browser", .name = "Browser", .edge = .left, .size = default_tree_width, .look = .{} };
/// The right edge holds two panes, one above the other: the tool palette
/// and the properties. They meet at `tools_height` below the top, which
/// the grip between their tabs moves.
var tools_pane: ghost_pane.Pane = .{ .id = "tools", .name = "Tools", .edge = .right, .size = default_properties_width, .look = .{} };
var props_pane: ghost_pane.Pane = .{ .id = "properties", .name = "Properties", .edge = .right, .size = default_properties_width, .look = .{} };
/// The tool palette's height, logical pixels.
var tools_height: f32 = 260;
const split_grip = 8;
/// The grip between the right edge's panes is being dragged.
var split_dragging = false;
const min_pane_height = 48;
/// Docked by default: the expression line is typed into often.
var bottom_pane: ghost_pane.Pane = .{ .id = "expression-bar", .name = "Expression bar", .edge = .bottom, .size = default_status_height, .pinned = true, .active = true, .reveal = 1, .look = .{} };
/// The log: the messages said (messages.zig), at the bottom edge's right,
/// above the bar; its size is its height.
pub var log_pane: ghost_pane.Pane = .{ .id = "log", .name = "Log", .edge = .bottom, .size = default_log_height, .look = .{} };
pub const all_panes = [_]*ghost_pane.Pane{ &tree_pane, &tools_pane, &props_pane, &bottom_pane, &log_pane };

// Files ------------------------------------------------------------------------
//
// A document file holds the model as the history's checkpoint and the op
// log since it (see layout.history): saved, it reopens with its undo
// history. Save writes the whole file beside the old one and renames it
// over it, so a failed save never leaves half a file. New, Open and Quit
// with unsaved changes first ask whether to save them.

const FilePromptKind = enum { install_extension, open_project, save_project, export_part, load_part, reference_part, add_file, add_link, open, save_as, import_text, import_sheet, import_figure, import_model, replace_figure, export_sheet, export_3mf, export_mesh, export_drawing, export_drawing_outlined, open_profile, import_colours };
/// A file name is being asked for.
var file_prompt: ?FilePromptKind = null;
var file_prompt_new = false;

/// What waits on the unsaved-changes question, or on a save.
const Pending = union(enum) {
    new_canvas,
    open,
    /// The current part closed.
    close_part,
    quit,
    /// An example document, opened as an untitled copy.
    example: []const u8,
    /// Another project opened (`switch_project_path`): the open one's
    /// parts closed first, each in turn.
    switch_project,
    /// Another file opened in place of the one open (`replace_path`): one
    /// .gnf per running Graven (Mnemopyx, 2026-12-15).
    open_path,
};
/// The file to open once the open one is closed (`Pending.open_path`). Owned.
var replace_path: ?[]u8 = null;

/// Every open file closed (asked about already): one .gnf per running
/// Graven, so new work or another file takes the place of the open one.
fn closeAllFiles() void {
    while (doc.open_parts.items.len > 0) closePart(doc.cur_part);
}
pub var leave_prompt: ?Pending = null;
var after_save: ?Pending = null;
var quit_now = false;

/// The extension Graven's documents take.
const doc_ext = ".gnf";

fn setFilePath(path: ?[]const u8) void {
    // A document's fonts are found beside it from now on.
    if (doc.fonts_from) |f| doc.state.gpa.free(f);
    doc.fonts_from = null;
    // Copied before the old one is freed: `path` may be it.
    const next = if (path) |p| doc.state.gpa.dupe(u8, p) catch null else null;
    if (doc.file_path) |old| doc.state.gpa.free(old);
    doc.file_path = next;
    if (doc.file_path) |p| {
        doc.state.file_name = std.fs.path.basename(p);
        doc.state.file_name_set = true;
        noteRecent(p);
    } else {
        doc.state.file_name = "untitled";
        doc.state.file_name_set = false;
    }
}

var shown_title: [256]u8 = undefined;
var shown_title_len: usize = 0;

/// The window's title for the desktop: the file, marked while unsaved.
fn updateWindowTitle() void {
    if (dvui.backend.kind != .sdl3) return;
    var buf: [256]u8 = undefined;
    const dirty = !canvas_prompt and doc.hist.isDirty();
    const t = std.fmt.bufPrintSentinel(&buf, "{s}{s}{s} — Graven", .{ if (dirty) "• " else "", doc.state.file_name, if (doc.hist.read_only) " (read-only)" else "" }, 0) catch return;
    if (std.mem.eql(u8, t, shown_title[0..shown_title_len])) return;
    @memcpy(shown_title[0..t.len], t);
    shown_title_len = t.len;
    _ = dvui.backend.c.SDL_SetWindowTitle(dvui.currentWindow().backend.impl.window, t.ptr);
}

/// Does `p` now, or first asks about unsaved changes.
/// A new part, Open and an example add a part: nothing is left. Closing
/// the part, or Graven (each part in turn), asks first.
pub fn leave(p: Pending) void {
    switch (p) {
        .open => proceed(p),
        .new_canvas, .example, .open_path, .close_part, .quit, .switch_project => if (!canvas_prompt and doc.hist.isDirty()) {
            leave_prompt = p;
        } else proceed(p),
    }
}

fn proceed(p: Pending) void {
    switch (p) {
        // A new part: in the open project, kept in its folder; with none,
        // a new project.
        .new_canvas => {
            closeAllFiles();
            newProjectWork(last_units);
        },
        .open_path => {
            const path = replace_path orelse return;
            replace_path = null;
            defer doc.state.gpa.free(path);
            closeAllFiles();
            openDocument(path);
        },
        .open => {
            askForFile(.open);
        },
        .close_part => closePart(doc.cur_part),
        // Each part closed in turn, each with unsaved changes asked about.
        .quit => if (doc.open_parts.items.len == 0) {
            quit_now = true;
        } else {
            closePart(doc.cur_part);
            leave(.quit);
        },
        .example => |path| {
            closeAllFiles();
            openExample(path);
        },
        .switch_project => if (doc.open_parts.items.len == 0) {
            const sp = switch_project_path orelse return;
            switch_project_path = null;
            defer doc.state.gpa.free(sp);
            openProject(sp);
        } else {
            closePart(doc.cur_part);
            leave(.switch_project);
        },
    }
}

/// Saves to the document's file, or asks for one. A read-only file is
/// saved as another.
fn save() void {
    if (doc.hist.read_only) {
        tell("This file is read-only: save it under another name. ");
        saveAs();
        return;
    }
    if (doc.file_path) |p| {
        _ = writeDocument(p);
    } else saveAs();
}

fn saveAs() void {
    read_only_notice = 0;
    askForFile(.save_as);
}

var save_as_name: [std.fs.max_path_bytes]u8 = undefined;

/// The name Save as offers: the file's own, or for a read-only file (only
/// ever saved as another) "<name> copy.gnf" beside it.
fn saveAsName() []const u8 {
    const fp = doc.file_path orelse return "untitled" ++ doc_ext;
    if (!doc.hist.read_only) return fp;
    const ext = std.fs.path.extension(fp);
    return std.fmt.bufPrint(&save_as_name, "{s} copy{s}", .{ fp[0 .. fp.len - ext.len], if (ext.len > 0) ext else doc_ext }) catch fp;
}

// Files: writing, autosave, recovery and other writers -----------------------
//
// A save appends a segment to the document's file when the file is as this
// run left it, and otherwise writes the whole file beside it and renames
// it over it. Nothing is written to it until a save (Mnemopyx,
// 2026-12-13): what was done since is kept in the recovery log
// (`recovery_log.zig`), which a later run offers back if this one ends
// without saving. Before
// every write the file is read again: if another run (or anything else)
// has written to it, nothing is written and the user decides.

/// This run, as the writer of what it adds to files: a fresh random ID.
var this_run: history.Writer = .{ .id = @splat(0) };
var device_buf: [platform.host_name_max]u8 = undefined;

fn initWriter() void {
    var random: [16]u8 = undefined;
    dvui.io.random(&random);
    const device = platform.hostName(&device_buf);
    this_run = .{ .id = history.writerId(random), .device = device, .tool = history.tool_version };
}

/// This run as a writer (`recovery_log`).
pub fn thisRun() history.Writer {
    return this_run;
}

pub fn nowSeconds() i64 {
    return std.Io.Clock.real.now(dvui.io).toSeconds();
}

/// "2026-11-10 23:31" (UTC), for names and messages.
pub fn stamp(buf: []u8, seconds: i64, sep: u8) []const u8 {
    const es: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@max(0, seconds)) };
    const yd = es.getEpochDay().calculateYearDay();
    const md = yd.calculateMonthDay();
    const ds = es.getDaySeconds();
    return std.fmt.bufPrint(buf, "{d}-{d:0>2}-{d:0>2} {d:0>2}{c}{d:0>2}", .{ yd.year, md.month.numeric(), md.day_index + 1, ds.getHoursIntoDay(), sep, ds.getMinutesIntoHour() }) catch "";
}

/// Another run has written to the file: the write of this kind waits for
/// the user's choice.
pub var contention: ?history.WriteKind = null;

/// A save to this file that did not finish (`staged_save.zig`): its path,
/// waiting for the user to finish it, save it elsewhere or drop it.
pub var pending_transfer: ?[]u8 = null;

/// A file opened with unsaved steps in it, waiting for the user to keep or
/// discard them.
pub var recovery: ?struct { opened: history.Opened, path: []u8 } = null;

/// Whether a prompt about files is up, over the new-canvas prompt.
pub fn filePromptOpen() bool {
    return file_prompt != null or leave_prompt != null or no_project_part != null or recovery != null or pending_transfer != null or contention != null or read_only_notice > 0 or canvas_images.image_problems.items.len > 0;
}

/// Writes the document to `path` as a save.
pub fn writeDocument(path: []const u8) bool {
    return writeTo(path, .save, false);
}

/// `path` with " (<what> <time>)" before its extension: a backup or a copy.
fn sideName(buf: []u8, path: []const u8, what: []const u8) []const u8 {
    const ext = std.fs.path.extension(path);
    var tb: [32]u8 = undefined;
    const now = nowSeconds();
    return std.fmt.bufPrint(buf, "{s} ({s} {s}.{d:0>2}){s}", .{ path[0 .. path.len - ext.len], what, stamp(&tb, now, '.'), @as(u64, @intCast(@mod(now, 60))), if (ext.len > 0) ext else doc_ext }) catch path;
}

/// Copies the file at `path` aside, as it is, before it is overwritten.
fn backup(path: []const u8, buf: []u8) ?[]const u8 {
    const name = sideName(buf, path, "backup");
    const dir = std.Io.Dir.cwd();
    dir.copyFile(path, dir, name, dvui.io, .{}) catch return null;
    return name;
}

/// Writes `bytes` as the whole file at `path`: beside it first, then
/// renamed over it, so there is never half a file.
pub fn writeWhole(path: []const u8, bytes: []const u8) bool {
    var tmp_buf: [std.fs.max_path_bytes]u8 = undefined;
    const tmp = std.fmt.bufPrint(&tmp_buf, "{s}.saving", .{path}) catch return false;
    const dir = std.Io.Dir.cwd();
    dir.writeFile(dvui.io, .{ .sub_path = tmp, .data = bytes }) catch return false;
    dir.rename(tmp, dir, path, dvui.io) catch return false;
    return true;
}

/// Writes the document to `path` as a save: an archive, staged in the
/// work folder and then transferred (`staged_save.zig`). `force` writes
/// over whatever is there; otherwise a file changed elsewhere since this
/// part read or wrote it is left as it is (`contention`). Only a save
/// writes the file (Mnemopyx, 2026-12-13): `kind` other than `.save`
/// writes nothing. Returns whether it was written.
fn writeTo(path: []const u8, kind: history.WriteKind, force: bool) bool {
    if (kind != .save) return false;
    const same = if (doc.file_path) |p| std.mem.eql(u8, p, path) else false;
    // A read-only file is never written over (the owner, 2026-12-04);
    // written under another name, the copy is writable.
    const was_read_only = doc.hist.read_only;
    if (same and was_read_only) {
        tell("This file is read-only: save it under another name. ");
        return false;
    }
    if (!same) doc.hist.read_only = false;
    // The views as they are, written with it.
    doc.hist.views = encodeViews();
    const bytes = history.archiveBytes(&doc.hist, &doc.state.model, doc.state.gpa) catch {
        doc.hist.read_only = was_read_only;
        tell("The document could not be made ready to write. ");
        return false;
    };
    defer doc.state.gpa.free(bytes);
    makeFolderFor(path);
    const opened: ?[32]u8 = if (same and !force) doc.log_base else null;
    const outcome = staged_save.save(path, bytes, opened);
    if (outcome != .saved) doc.hist.read_only = was_read_only;
    switch (outcome) {
        .saved => {},
        .conflict => {
            contention = kind;
            dvui.refresh(null, @src(), null);
            return false;
        },
        .no_room => {
            tell("There is not enough room there for the file: nothing was written. ");
            return false;
        },
        .no_stage => {
            tell("The work folder could not hold the save, so nothing was written: check it in Settings › General. ");
            return false;
        },
        .transfer_failed => {
            tell("The file could not be written there. The save is kept in the work folder and offered again when you open the file. ");
            return false;
        },
    }
    // Saved: the history's state is the file's, and what the recovery
    // log is recorded against from now on is what was written.
    doc.hist.markSaved();
    doc.hist.file = null;
    doc.log_base = recovery_log.baseOf(bytes);
    doc.log_fresh = false;
    doc.logged = null;
    recovery_log.dropCurrent();
    setFilePath(path);
    tell(if (was_read_only and !same) "Saved as a writable copy. " else "Saved. ");
    dvui.refresh(null, @src(), null);
    if (after_save) |p| {
        after_save = null;
        proceed(p);
    }
    return true;
}

pub var status_buf: [256]u8 = undefined;

pub var import_count: u64 = 0;
pub var import_status_buf: [320]u8 = undefined;

/// Where imported text goes: at the flow cursor; else at the end of the
/// flow chosen in the Browser; else into a new flow, unplaced.
const ImportTarget = union(enum) { cursor, flow_end: layout.model.ObjectId, new_flow };

fn importTarget() ImportTarget {
    if (doc.track_cursor != null) return .cursor;
    if (doc.state.context == .flow) if (doc.state.model.flowIndex(doc.state.context.flow) != null) return .{ .flow_end = doc.state.context.flow };
    return .new_flow;
}

var import_title_buf: [160]u8 = undefined;

fn importTitle() []const u8 {
    return switch (importTarget()) {
        .cursor => "Import text (RTF or plain) at the flow cursor",
        .flow_end => |id| std.fmt.bufPrint(&import_title_buf, "Import text (RTF or plain) at the end of {s}", .{doc.state.model.flows.items[doc.state.model.flowIndex(id).?].name}) catch "Import text at the end of the flow",
        .new_flow => "Import text (RTF or plain) as a new flow",
    };
}

/// Reads the file at `path` (RTF, else plain text) into a flow (see
/// `importTarget`), recording where it came from, as one undoable step,
/// and says what came in and what did not.
fn importText(path: []const u8) void {
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, doc.state.gpa, .limited(64 << 20)) catch {
        tell("That file could not be read. ");
        return;
    };
    defer doc.state.gpa.free(bytes);
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const aa = arena.allocator();
    const is_rtf = std.mem.startsWith(u8, std.mem.trimStart(u8, bytes, " \t\r\n"), "{\\rtf");
    const rich_doc = if (is_rtf) richtext.rtf.read(aa, bytes) catch {
        tell("That RTF file could not be read. ");
        return;
    } else layout.import.plain(aa, bytes) catch return;
    import_count += 1;
    const key = mergeKey(.{ "import", import_count });
    const target = importTarget();
    // The flow, the place in it, the base style and the lines' spacing.
    var flow: layout.model.ObjectId = .none;
    var at: usize = 0;
    var base: layout.model.StyleId = undefined;
    switch (target) {
        .cursor => {
            const c = doc.track_cursor.?;
            const region = doc.state.model.regionsIn(c.parent)[c.region];
            flow = region.flow;
            at = c.index;
            base = region.style orelse (labelStyleIn(key) catch return);
        },
        .flow_end => |id| {
            flow = id;
            at = doc.state.model.flows.items[doc.state.model.flowIndex(id).?].items.items.len;
            base = labelStyleIn(key) catch return;
        },
        .new_flow => {
            const stem = std.fs.path.stem(path);
            flow = doc.hist.doMerged(&doc.state.model, key, .addFlow, .{if (stem.len > 0) stem else "Imported"}) catch {
                tell("The text could not be imported. ");
                return;
            };
            base = labelStyleIn(key) catch return;
        },
    }
    const pitch = doc.state.model.flowPitch(flow) orelse canvas_arrays.styleLinePitch(base) orelse 5;
    var rep = layout.import.rich(doc.state.gpa, &doc.hist, &doc.state.model, key, flow, at, rich_doc, base, pitch) catch {
        tell("The text could not be imported. ");
        return;
    };
    // Where it came from: a URI (relative in the document's folder), the
    // hash of what was read, and when.
    {
        const abs = std.fs.path.resolve(aa, &.{path}) catch path;
        const doc_dir: ?[]const u8 = if (doc.file_path) |fp| std.fs.path.dirname(std.fs.path.resolve(aa, &.{fp}) catch fp) else null;
        const uri = layout.import.sourceUri(aa, abs, doc_dir) catch "";
        const hash = layout.import.sha256Hex(bytes);
        if (uri.len > 0) _ = doc.hist.doMerged(&doc.state.model, key, .addFlowSource, .{ flow, .{ .uri = uri, .sha256 = &hash, .imported = nowSeconds() } }) catch {};
    }
    if (target == .new_flow) doc.state.context = .{ .flow = flow };
    defer rep.deinit(doc.state.gpa);
    // Fonts made for the text's families: their installed faces, with
    // their own italic and bolds.
    var missing: usize = 0;
    for (rep.fonts_made.items) |made| {
        const found = fontwin.installedFamily(doc.state.gpa, made.family) orelse {
            missing += 1;
            continue;
        };
        setFamily(key, made.style, found.main, found.variants);
    }
    var notes: std.Io.Writer.Allocating = .init(arena.allocator());
    const w = &notes.writer;
    w.print("Imported {d} paragraph{s}", .{ rep.paragraphs, if (rep.paragraphs == 1) "" else "s" }) catch {};
    if (target == .new_flow) w.print(" into a new flow, {s}, unplaced (give it a track from a track's Flow)", .{doc.state.model.flows.items[doc.state.model.flowIndex(flow).?].name}) catch {};
    if (rep.styles_made > 0) w.print(", {d} new style{s}", .{ rep.styles_made, if (rep.styles_made == 1) "" else "s" }) catch {};
    if (rep.paragraph_styles_made > 0) w.print(", {d} new paragraph style{s}", .{ rep.paragraph_styles_made, if (rep.paragraph_styles_made == 1) "" else "s" }) catch {};
    w.writeAll(".") catch {};
    const sk = rep.skipped;
    if (missing > 0) w.print(" {d} font famil{s} not installed.", .{ missing, if (missing == 1) "y" else "ies" }) catch {};
    if (rep.tabs > 0) w.print(" {d} tab{s} set as spaces.", .{ rep.tabs, if (rep.tabs == 1) "" else "s" }) catch {};
    if (rep.coloured > 0) i18n.print(w, " Color not kept ({d} span{s}).", .{ rep.coloured, if (rep.coloured == 1) "" else "s" }) catch {};
    if (sk.pictures > 0) w.print(" {d} picture{s} left out.", .{ sk.pictures, if (sk.pictures == 1) "" else "s" }) catch {};
    if (sk.table_rows > 0) w.print(" Tables as tabbed lines ({d} row{s}).", .{ sk.table_rows, if (sk.table_rows == 1) "" else "s" }) catch {};
    if (sk.footnotes > 0) w.print(" {d} footnote{s} left out.", .{ sk.footnotes, if (sk.footnotes == 1) "" else "s" }) catch {};
    if (sk.objects > 0) w.print(" {d} object{s} left out.", .{ sk.objects, if (sk.objects == 1) "" else "s" }) catch {};
    if (sk.fields > 0) w.print(" {d} field{s} kept as their text.", .{ sk.fields, if (sk.fields == 1) "" else "s" }) catch {};
    const msg = notes.written();
    const n = @min(msg.len, import_status_buf.len - 1);
    @memcpy(import_status_buf[0..n], msg[0..n]);
    import_status_buf[n] = ' ';
    tell(import_status_buf[0 .. n + 1]);
}

/// Where exports go at first (the owner, 2026-12-04): in a project with a
/// folder, its exports/ folder; else beside the document; else "" (the
/// working folder).
pub fn exportDir() []const u8 {
    const a = dvui.currentWindow().arena();
    if (project_dir) |d| return std.fs.path.join(a, &.{ d, layout.produce.exports_dir }) catch d;
    return if (doc.file_path) |fp| (std.fs.path.dirname(fp) orelse "") else "";
}

/// The flow the context is about: a flow chosen, a track's (the galley's
/// own in its workspace).
pub fn contextFlow() ?ObjectId {
    return switch (doc.state.context) {
        .flow => |id| id,
        .region => |r| if (doc.state.model.trackFlow(r.parent, r.region)) |f| f.id else null,
        else => if (flow_view.view.galleyShown()) doc.state.model.spaces.items[doc.shown_space].galley else null,
    };
}

/// Flow `id` (Native or plain) written as RTF where exports go, named
/// after it; what RTF could not hold said.
fn exportFlowRtf(id: ObjectId) void {
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const fi = doc.state.model.flowIndex(id) orelse return;
    const name = doc.state.model.flows.items[fi].name;
    if (!doc.state.model.flows.items[fi].markup.isPlain()) {
        tell("Only a Native or plain-text flow exports as RTF: a markup's would need translating. ");
        return;
    }
    const out = layout.import.richOut(a, &doc.state.model, id) catch {
        tell("The flow could not be exported. ");
        return;
    };
    var w: std.Io.Writer.Allocating = .init(a);
    richtext.rtf.write(&w.writer, out.doc) catch return;
    const dir = exportDir();
    const path = (if (dir.len > 0) std.fmt.allocPrint(a, "{s}{c}{s}.rtf", .{ dir, std.fs.path.sep, name }) else std.fmt.allocPrint(a, "{s}.rtf", .{name})) catch return;
    makeFolderFor(path);
    std.Io.Dir.cwd().writeFile(dvui.io, .{ .sub_path = path, .data = w.written() }) catch {
        tell("The RTF file could not be written. ");
        return;
    };
    const lost = out.lost;
    const msg = if (lost.any())
        std.fmt.allocPrint(a, "Written: {s}. Left out: {d} tiles; {d} equations as their source. ", .{ path, lost.tiles, lost.equations }) catch return
    else
        std.fmt.allocPrint(a, "Written: {s}. ", .{path}) catch return;
    tell(msg);
}

/// Makes the folder `path` is to be written in, when it is not there yet
/// (a project's exports/ folder, the first time).
fn makeFolderFor(path: []const u8) void {
    const dir = std.fs.path.dirname(path) orelse return;
    std.Io.Dir.cwd().createDirPath(dvui.io, dir) catch {};
}

var threemf_name: [600]u8 = undefined;

/// The panel's name as a .3mf file where exports go (`exportDir`).
fn threeMfName() []const u8 {
    const pi = exportPart() orelse return "";
    const name = doc.state.model.nameOf(doc.state.model.panels.items[pi]);
    const dir = exportDir();
    return (if (dir.len > 0)
        std.fmt.bufPrint(&threemf_name, "{s}/{s}.3mf", .{ dir, name })
    else
        std.fmt.bufPrint(&threemf_name, "{s}.3mf", .{name})) catch "panel.3mf";
}

/// Writes the chosen panel as a 3MF at `path`: its fabrication layers
/// planned over its layout, one object a colour, as built (as the CLI's
/// `graven 3mf` does).
fn exportThreeMf(path: []const u8) void {
    const pi = exportPart() orelse return;
    const labels = if (doc.state.labels) |*l| l else return;
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const entries = layout.place.handoffs(doc.state.gpa, &doc.state.model, labels, doc.thread_entries) catch {
        tell("The 3MF could not be made. ");
        return;
    };
    defer doc.state.gpa.free(entries);
    var placed = layout.place.solveWith(doc.state.gpa, &doc.state.model, .{ .panel = pi }, labels, entries) catch {
        tell("The 3MF could not be made. ");
        return;
    };
    defer placed.deinit();
    const zip = blk: {
        const plan = layout.fab.plan(a, &doc.state.model, pi, &placed, faceTable()) catch break :blk null;
        const slabs = layout.fab.slabs(a, plan.steps) catch break :blk null;
        const parts = layout.threemf.parts(a, slabs, doc.state.model.exportTolerance(), .colours) catch break :blk null;
        const ps = layout.threemf.orient(a, parts, .bottom) catch break :blk null;
        break :blk layout.threemf.package(a, doc.state.model.nameOf(doc.state.model.panels.items[pi]), ps) catch null;
    } orelse {
        tell("The 3MF could not be made. ");
        return;
    };
    std.Io.Dir.cwd().writeFile(dvui.io, .{ .sub_path = path, .data = zip }) catch {
        tell("That file could not be written. ");
        return;
    };
    tell(std.fmt.bufPrint(&import_status_buf, "Exported {s} as 3MF ({d} KB). ", .{ std.fs.path.basename(path), zip.len / 1024 }) catch "Exported. ");
}

var mesh_export_name: [600]u8 = undefined;

/// What Export 3D view writes: the active manufacturing view's plan, as
/// it makes the parts; otherwise the shown canvas in depth (its panels as
/// their own design makes them, its generated objects).
fn meshExportSource() mesh_jobs.MeshSource {
    if (activeKind() == .manufacture) return .{ .plan = @fromBackingInt(@intCast(vl.views[vl.active].target)) };
    return .{ .space = if (openCanvas() and doc.shown_space < doc.state.model.spaces.items.len) spaceId(doc.shown_space) else .none };
}

/// Its file's name: in the exports folder, after the plan or the part, as
/// binary glTF.
fn meshExportName() []const u8 {
    const m = &doc.state.model;
    const stem: []const u8 = switch (meshExportSource()) {
        .plan => |id| if (m.planIndex(id)) |k| m.plans.items[k].name else "3d-view",
        .space => if (doc.file_path) |fp| std.fs.path.stem(fp) else "3d-view",
    };
    const dir = exportDir();
    return (if (dir.len > 0)
        std.fmt.bufPrint(&mesh_export_name, "{s}/{s}.glb", .{ dir, stem })
    else
        std.fmt.bufPrint(&mesh_export_name, "{s}.glb", .{stem})) catch "3d-view.glb";
}

/// The 3D view (`meshExportSource`) written at `path` for other programs,
/// as its extension asks (.glb, .gltf or .obj; none: .glb added): each
/// panel's solids exact (not simplified for viewing), named after the
/// panel and colour, meshed within the export tolerance.
fn exportMesh(path_in: []const u8) void {
    const m = &doc.state.model;
    if (doc.state.placed_rev != m.revision) {
        tell("The panels are still being laid out: export again in a moment. ");
        return;
    }
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const format = occt3d.MeshFormat.of(path_in);
    const path = if (format == null) (std.mem.concat(a, u8, &.{ path_in, ".glb" }) catch return) else path_in;
    var parts: std.ArrayList(occt3d.NamedSlabs) = .empty;
    var solids: std.ArrayList(occt3d.PlacedSolid) = .empty;
    switch (meshExportSource()) {
        .plan => |id| if (m.planIndex(id)) |pk| {
            const plan = m.plans.items[pk];
            for (plan.parts) |pt| {
                const pi = m.panelIndex(pt.panel) orelse continue;
                if (placedOf(.{ .panel = pi }) == null) continue;
                const steps = mesh_jobs.planSteps(a, plan, pi) catch continue;
                const slabs = layout.fab.slabs(a, steps) catch continue;
                const o = panelOrigin(pi);
                parts.append(a, .{ .name = doc.state.model.nameOf(m.panels.items[pi]), .slabs = slabs, .offset = .{ o.x, o.y } }) catch return;
            }
        },
        .space => |sid| {
            for (m.panels.items, 0..) |pn, pi| {
                if (pn.space != sid or !pn.promoted) continue;
                const placed = placedOf(.{ .panel = pi }) orelse continue;
                const steps = layout.fab.depth(a, m, pi, placed, faceTable()) catch continue;
                const slabs = layout.fab.slabs(a, steps) catch continue;
                const o = panelOrigin(pi);
                parts.append(a, .{ .name = doc.state.model.nameOf(pn), .slabs = slabs, .offset = .{ o.x, o.y }, .rounds = layout.fab.rounds(a, pn.fab) catch &.{} }) catch return;
            }
            if (m.spaceIndex(sid)) |si| for (m.spaces.items[si].generated.items) |g| {
                const gc = gen_objects.genCache(g) orelse continue;
                const s = gc.solid orelse continue;
                const cl = gc.colour.color;
                solids.append(a, .{ .name = doc.state.model.nameOf(g), .solid = s, .at = .{ g.at.x, g.at.y }, .rgb = .{ @as(f64, @floatFromInt(cl.r)) / 255, @as(f64, @floatFromInt(cl.g)) / 255, @as(f64, @floatFromInt(cl.b)) / 255 } }) catch return;
            };
        },
    }
    if (parts.items.len == 0 and solids.items.len == 0) {
        tell("There is nothing in 3D to export here: promote a panel (P) and pad it (E), or open a plan's 3D view. ");
        return;
    }
    var clock = mesh_jobs.Clock.start();
    occt3d.writeMeshFile(doc.state.gpa, a, parts.items, solids.items, path, format orelse .glb, m.exportTolerance()) catch {
        tell(std.fmt.bufPrint(&import_status_buf, "The 3D view could not be written: {s}. ", .{occt3d.lastError()}) catch "The 3D view could not be written. ");
        return;
    };
    const ms = clock.lap();
    const size = if (std.Io.Dir.cwd().statFile(dvui.io, path, .{})) |st| st.size else |_| 0;
    tell(std.fmt.bufPrint(&import_status_buf, "Exported {s} ({d} KB, {d} part{s}) in {d:.0} ms. ", .{ std.fs.path.basename(path), size / 1024, parts.items.len + solids.items.len, if (parts.items.len + solids.items.len == 1) "" else "s", ms }) catch "Exported. ");
}

/// The drawing exported as SVG: the one the sketch editor inks in, else
/// the chosen sketch's, panel's, placed figure's or figure's.
fn drawingToExport() ?usize {
    const m = &doc.state.model;
    if (doc.sketch_edit) |r| if (r.sketch < m.sketches.items.len) return m.sketchFigure(m.sketches.items[r.sketch].id);
    return switch (doc.state.context) {
        .figure_def => |fi| if (fi < m.figures.items.len) fi else null,
        .sketch_def => |si| if (si < m.sketches.items.len) m.sketchFigure(m.sketches.items[si].id) else null,
        .sketch => |sc| if (sc.space < m.spaces.items.len and sc.index < m.spaces.items[sc.space].sketch_views.items.len)
            m.sketchFigure(m.spaces.items[sc.space].sketch_views.items[sc.index].sketch)
        else
            null,
        .figure_place => |fc| if (canvas_figures.figurePlaceAt(fc.space, fc.index)) |fp| m.figureIndex(fp.figure) else null,
        .panel => |pi| if (pi < m.panels.items.len and m.panels.items[pi].sketch != .none) m.panelDrawing(pi) else null,
        else => null,
    };
}

pub fn askForDrawingSvg(outlined: bool) void {
    const fi = drawingToExport() orelse {
        tell("Choose a drawing first (a sketch, its panel or a figure), or open a sketch: its drawing is what is exported. ");
        return;
    };
    if (doc.state.model.figures.items[fi].paths.len == 0) {
        tell("This drawing has no ink yet (or none accepted): there is nothing to export. ");
        return;
    }
    askForFile(if (outlined) .export_drawing_outlined else .export_drawing);
}

var drawing_svg_name: [600]u8 = undefined;
fn drawingSvgName() []const u8 {
    const fi = drawingToExport() orelse return "";
    const name = doc.state.model.nameOf(doc.state.model.figures.items[fi]);
    const dir = exportDir();
    return (if (dir.len > 0)
        std.fmt.bufPrint(&drawing_svg_name, "{s}/{s}.svg", .{ dir, name })
    else
        std.fmt.bufPrint(&drawing_svg_name, "{s}.svg", .{name})) catch "drawing.svg";
}

/// Writes the drawing to export as SVG at `path`: its ink only, strokes
/// as centrelines with their attributes or, `outlined`, as outlines.
fn exportDrawingSvg(path: []const u8, outlined: bool) void {
    const fi = drawingToExport() orelse return;
    const f = doc.state.model.figures.items[fi];
    const data = layout.output.figureSvg(doc.state.gpa, f, .{ .title = doc.state.model.nameOf(f), .outline_strokes = outlined }) catch {
        tell("The SVG could not be made. ");
        return;
    };
    defer doc.state.gpa.free(data);
    std.Io.Dir.cwd().writeFile(dvui.io, .{ .sub_path = path, .data = data }) catch {
        tell("That file could not be written. ");
        return;
    };
    // While the sketch has changes not yet accepted, what is written is
    // what its uses see: the accepted drawing.
    const pending = f.pending != null or (if (doc.state.model.sketchIndex(f.sketch)) |si| doc.state.model.sketches.items[si].accepted != null else false);
    doc.state.status = std.fmt.bufPrint(&import_status_buf, "Exported {s} as SVG, strokes {s} ({d} KB){s}. ", .{
        std.fs.path.basename(path),
        if (outlined) "outlined" else i18n.text("as centerlines"),
        (data.len + 1023) / 1024,
        if (pending) "; changes not yet accepted (Update) are left out" else "",
    }) catch "Exported. ";
}

/// Reads the palette at `path` (`layout.palette`) into a colour sheet of
/// the document's, recording where it came from, as one undoable step; the
/// sheet opens beside the canvas, and its names are offered for pens and
/// fills before the built-in ones.
fn importColours(path: []const u8) void {
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, doc.state.gpa, .limited(16 << 20)) catch {
        tell("That file could not be read. ");
        return;
    };
    defer doc.state.gpa.free(bytes);
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const aa = arena.allocator();
    const p = layout.palette.read(aa, bytes) catch {
        tell("No colors were found in that file: Graven reads Adobe swatch exchange (.ase), GIMP palettes (.gpl), and tables of names and colors. ");
        return;
    };
    const csv = layout.palette.toCsv(aa, p) catch return;
    import_count += 1;
    const key = mergeKey(.{ "colour import", import_count });
    const name = if (p.name.len > 0) p.name else std.fs.path.stem(path);
    const id = doc.hist.doMerged(&doc.state.model, key, .addColourSheet, .{ name, csv }) catch {
        tell("Those colors could not be imported. ");
        return;
    };
    {
        const abs = std.fs.path.resolve(aa, &.{path}) catch path;
        const doc_dir: ?[]const u8 = if (doc.file_path) |fp| std.fs.path.dirname(std.fs.path.resolve(aa, &.{fp}) catch fp) else null;
        const uri = layout.import.sourceUri(aa, abs, doc_dir) catch "";
        const hash = layout.import.sha256Hex(bytes);
        if (uri.len > 0) _ = doc.hist.doMerged(&doc.state.model, key, .addSheetSource, .{ id, .{ .uri = uri, .sha256 = &hash, .imported = nowSeconds() } }) catch {};
    }
    openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
    const msg = i18n.format(&import_status_buf, "Imported {d} color{s}.{s} ", .{
        p.entries.len,                                                                             if (p.entries.len == 1) "" else "s",
        if (p.skipped > 0) i18n.text(" Some swatches were left out (CMYK, or no color).") else "",
    });
    tell(msg);
}

/// Opens the document at `path`, replacing the one open; when it holds
/// unsaved steps, asks first whether to keep them.
fn openDocument(path: []const u8) void {
    // A file opens alone (Mnemopyx, 2026-12-15: no projects; the Browser
    // lists what is loaded, nothing beside it), in place of the one open:
    // one .gnf per running Graven.
    if (doc.open_parts.items.len > 0) {
        if (replace_path) |r| doc.state.gpa.free(r);
        replace_path = doc.state.gpa.dupe(u8, path) catch return;
        leave(.open_path);
        return;
    }
    ensureProject();
    // A save to it that did not finish: asked about first.
    if (staged_save.pendingFor(doc.state.gpa, path)) |staged| {
        doc.state.gpa.free(staged);
        if (pending_transfer) |p| doc.state.gpa.free(p);
        pending_transfer = doc.state.gpa.dupe(u8, path) catch null;
        dvui.refresh(null, @src(), null);
        return;
    }
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, doc.state.gpa, .limited(1 << 30)) catch {
        tell("That file could not be read. ");
        return;
    };
    defer doc.state.gpa.free(bytes);
    // Changes a run that ended without saving left for this file, offered
    // back if it is the very file they were recorded against.
    const with_log = recovery_log.recover(doc.state.gpa, path, bytes);
    defer if (with_log) |b| doc.state.gpa.free(b);
    var opened = history.openFile(doc.state.gpa, with_log orelse bytes) catch |err| {
        doc.state.status = switch (err) {
            error.BadFile, error.NoModel => "That is not a Graven document. ",
            error.TooNew => "That document is from a newer Graven. ",
            error.BadChecksum, error.Truncated => "That document is damaged where its model is stored: it cannot be opened. ",
            else => "That document could not be opened. ",
        };
        return;
    };
    if (opened.unsaved != null) {
        const p = doc.state.gpa.dupe(u8, path) catch {
            opened.model.deinit();
            opened.history.deinit();
            return;
        };
        recovery = .{ .opened = opened, .path = p };
        dvui.refresh(null, @src(), null);
        return;
    }
    install(&opened, path);
    // From outside the project's folder: brought into it.
    if (project_dir) |pd| if (!open_in_place and !pathInside(pd, path)) {
        // The copy is writable: no read-only notice for it.
        if (doc.hist.read_only and read_only_notice > 0) read_only_notice -= 1;
        doc.open_parts.items[doc.cur_part].copy_in = true;
        keepPartInProject(null);
        tell("Brought into the project: a copy of it is in the project's folder, the file opened left as it was. ");
        return;
    };
    tell(if (opened.damaged) "Opened. The end of the file was damaged: the last changes in it are lost. " else "Opened. ");
}

/// Opens the document at `path` as an untitled copy (Save asks where):
/// an example stays as it is. Its fonts are still looked for beside it.
pub fn openExample(path: []const u8) void {
    const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, path, doc.state.gpa, .limited(1 << 30)) catch {
        tell("The example is not there: Graven looks for it in examples/, from where it was started. ");
        return;
    };
    defer doc.state.gpa.free(bytes);
    var opened = history.openFile(doc.state.gpa, bytes) catch {
        tell("The example could not be opened. ");
        return;
    };
    // New work is a project (the owner, 2026-12-05): with none open, one
    // named after the example. (Not under the GUI's tests.)
    if (!project_open and !builtin.is_test) {
        const title = if (history.readMeta(dvui.currentWindow().arena(), bytes)) |meta| (if (meta.title.len > 0) meta.title else std.fs.path.stem(path)) else std.fs.path.stem(path);
        if (!createProject(title)) {
            opened.model.deinit();
            opened.history.deinit();
            return;
        }
    }
    // Not a recovery: an example has no unsaved steps worth keeping.
    opened.discardUnsaved() catch {};
    // An untitled copy: writable, whatever the example is.
    opened.history.read_only = false;
    install(&opened, path);
    setFilePath(null);
    // In no project: its linked images kept in it (embedded), as read.
    embedLinkedImages();
    // Untitled, as a new part is: "Part n".
    namePart();
    doc.fonts_from = doc.state.gpa.dupe(u8, path) catch null;
    doc.hist.markSaved();
    // Shown whole: its panels fill the view.
    var all: ?geom.Box = null;
    for (doc.state.model.panels.items) |pn| {
        all = if (all) |b| b.join(pn.box(doc.state.model.posOf(pn))) else pn.box(doc.state.model.posOf(pn));
    }
    if (all) |b| doc.state.view.fit = b;
    // Kept in the project's folder, what it uses brought in with it.
    if (project_dir != null) {
        bringInWorkbooks(path);
        keepPartInProject(std.fs.path.stem(path));
        tell("The example is copied into the project: change it as you like. ");
        return;
    }
    // In no project: its workbooks lent as they are, read only, so what
    // it reads from them shows.
    lendExampleWorkbooks(path);
    tell("Opened the example as a new, untitled document. ");
}

/// The workbooks an example opened in no project reads, kept while it is.
var example_books: ?graven_workbooks.Lent = null;

fn lendExampleWorkbooks(path: []const u8) void {
    if (example_books) |*l| l.deinit();
    example_books = graven_workbooks.lend(doc.state.gpa, dvui.io, &doc.state.model, path, null) catch null;
    doc.hist.reset(&doc.state.model) catch {};
    doc.hist.markSaved();
}

/// The workbooks part `from` (an example, in its own project) reads its
/// sheets from, copied into the project open (writable), each listed
/// there; the current part (its copy) linked to them by their numbers
/// here (`Model.renumberWorkbook`).
fn bringInWorkbooks(from: []const u8) void {
    const dir = project_dir orelse return;
    const gpa = doc.state.gpa;
    const a = dvui.currentWindow().arena();
    const m = &doc.state.model;
    var want: std.ArrayList(layout.model.ObjectId) = .empty;
    m.foreignSheets(a, &want) catch return;
    if (want.items.len == 0) return;
    const src_dir = graven_project.folderOf(gpa, dvui.io, from) orelse return;
    defer gpa.free(src_dir);
    const pf = std.fs.path.join(a, &.{ src_dir, graven_project.file_name }) catch return;
    const text = std.Io.Dir.cwd().readFileAlloc(dvui.io, pf, a, .limited(1 << 20)) catch return;
    var src = graven_project.parse(gpa, text, null) catch return;
    defer src.deinit();
    var moved: usize = 0;
    for (src.parts.items) |pt| {
        if (pt.kind != .workbook) continue;
        const src_path = std.fs.path.join(a, &.{ src_dir, pt.file }) catch continue;
        const bytes = std.Io.Dir.cwd().readFileAlloc(dvui.io, src_path, gpa, .limited(1 << 30)) catch continue;
        defer gpa.free(bytes);
        var opened = history.openFile(gpa, bytes) catch continue;
        defer {
            opened.model.deinit();
            opened.history.deinit();
        }
        const named = for (opened.model.sheets.items) |sh| {
            if (std.mem.indexOfScalar(layout.model.ObjectId, want.items, sh.id) != null) break true;
        } else false;
        if (!named) continue;
        opened.history.read_only = false;
        const out = history.archiveBytes(&opened.history, &opened.model, gpa) catch continue;
        defer gpa.free(out);
        const target = freePartName(a, dir, std.fs.path.stem(pt.file)) orelse continue;
        if (!writeWhole(target, out)) continue;
        const k = project.addPart(projectRelative(a, target)) catch continue;
        project.parts.items[k].kind = .workbook;
        moved += 1;
    }
    if (moved == 0) return;
    _ = writeProjectFile();
    sheet_view.files.syncLinkedSheets();
    doc.hist.reset(m) catch {};
}

/// Where a self-contained export is offered: the project's exports/
/// folder, the part's name.
fn selfContainedName() []const u8 {
    const a = dvui.currentWindow().arena();
    const stem = std.fs.path.stem(doc.state.file_name);
    const name = std.fmt.allocPrint(a, "{s}{s}", .{ if (stem.len > 0) stem else "part", doc_ext }) catch return "part.gnf";
    const dir = exportDir();
    if (dir.len == 0) return name;
    return std.fs.path.join(a, &.{ dir, name }) catch name;
}

/// The current part written to `path` self-contained, to be shared (the
/// owner, 2026-12-05): its images and the STEP files of its 3D references
/// carried in it, so it needs nothing beside it; fonts stay named. A copy
/// as it stands now, without its undo history; the part itself is not
/// changed. Opened elsewhere, it is brought into that project.
fn exportSelfContained(path: []const u8) void {
    const gpa = doc.state.gpa;
    const a = dvui.currentWindow().arena();
    const bytes = layout.native.encode(gpa, &doc.state.model) catch {
        tell("The part could not be exported. ");
        return;
    };
    defer gpa.free(bytes);
    var m = layout.native.decode(gpa, bytes) catch {
        tell("The part could not be exported. ");
        return;
    };
    defer m.deinit();
    var missing: usize = 0;
    // Images: their bytes in it (read when the part was opened).
    for (m.image_files.items, doc.state.model.image_files.items) |*f, live| if (f.path.len > 0) {
        f.data = if (live.data.len > 0) live.data else (layout.linked.get(f.sha256) orelse "");
        if (f.data.len == 0) missing += 1;
        f.path = "";
        f.sha256 = "";
    };
    for (m.spaces.items, doc.state.model.spaces.items) |*sp, live_sp| for (sp.images.items, live_sp.images.items) |*im, live| if (im.path.len > 0) {
        im.data = if (live.data.len > 0) live.data else (layout.linked.get(im.sha256) orelse "");
        if (im.data.len == 0) missing += 1;
        im.path = "";
        im.sha256 = "";
    };
    // 3D references: their STEP files in it.
    for (m.references3d.items) |*r| if (r.data.len == 0) {
        const file = mesh_jobs.refPath(a, r.path);
        const data = std.Io.Dir.cwd().readFileAlloc(dvui.io, file, a, .limited(1 << 30)) catch {
            missing += 1;
            continue;
        };
        r.data = data;
        r.sha256 = a.dupe(u8, &layout.linked.sha256Hex(data)) catch "";
        r.path = std.fs.path.basename(r.path);
    };
    var h = history.History.init(gpa);
    defer h.deinit();
    h.reset(&m) catch {
        tell("The part could not be exported. ");
        return;
    };
    h.setMeta(doc.hist.title, doc.hist.description) catch {};
    const out = history.archiveBytes(&h, &m, gpa) catch {
        tell("The part could not be exported. ");
        return;
    };
    defer gpa.free(out);
    makeFolderFor(path);
    if (staged_save.save(path, out, null) != .saved) {
        tell("The part could not be written there. ");
        return;
    }
    tell(if (missing > 0)
        (std.fmt.bufPrint(&status_buf, "Exported self-contained, but {d} file{s} could not be read and {s} left out. ", .{ missing, if (missing == 1) "" else "s", if (missing == 1) "is" else "are" }) catch "Exported, with files left out. ")
    else
        "Exported self-contained: its images and STEP files are in it. ");
}

/// The open part's linked images, read already, embedded again: a copy
/// that leaves its project (an example opened as an untitled part).
fn embedLinkedImages() void {
    for (doc.state.model.image_files.items) |f| {
        if (f.path.len > 0 and f.data.len > 0) act(.linkImageFile, .{ f.id, @as([]const u8, ""), @as([]const u8, "") }) catch {};
    }
    for (doc.state.model.spaces.items, 0..) |sp, si| for (sp.images.items) |im| {
        if (im.path.len > 0 and im.data.len > 0) act(.linkImage, .{ si, im.id, @as([]const u8, ""), @as([]const u8, "") }) catch {};
    };
}

/// Makes `opened` the document open, from `path`.
fn install(opened: *history.Opened, path: []const u8) void {
    // A part of its own; a new part still empty (nothing in it, nothing
    // done) gives way to it.
    const reuse = doc.open_parts.items.len > 0 and doc.file_path == null and !doc.hist.isDirty() and doc.hist.stepCount() == 0;
    if (!reuse) newPart(last_units);
    doc.label_store.forget();
    forgetThreads();
    doc.state.model.deinit();
    doc.state.model = opened.model;
    doc.hist.deinit();
    doc.hist = opened.history;
    canvas_prompt = false;
    doc.shown_space = 0;
    doc.shown_space = doc.state.model.canvasIndex() orelse 0;
    doc.state.context = if (doc.state.model.spaces.items.len > 0) .{ .space = doc.shown_space } else .worksheet;
    for (doc.state.model.styles.items) |st| {
        if (std.mem.eql(u8, doc.state.model.nameOf(st), "Label")) doc.state.label_style = st.id;
    }
    doc.state.view = originView();
    loadViews(opened.views);
    setFilePath(path);
    doc.autosave_paused = false;
    recovery_log.noteBase(path);
    doc.log_fresh = false;
    doc.logged = null;
    canvas_images.loadLinkedImages(path);
    if (doc.hist.read_only) noteReadOnly(doc.state.file_name);
    // Sheets stay in the file (no projects, Mnemopyx 2026-12-15).
    dvui.refresh(null, @src(), null);
}

/// Read-only files opened and not yet acknowledged: how many, and the
/// first's name. Shown as a notice until it is answered.
var read_only_notice: usize = 0;
var read_only_name_buf: [256]u8 = undefined;
var read_only_name: []const u8 = "";

fn noteReadOnly(name: []const u8) void {
    if (read_only_notice == 0) {
        const n = @min(name.len, read_only_name_buf.len);
        @memcpy(read_only_name_buf[0..n], name[0..n]);
        read_only_name = read_only_name_buf[0..n];
    }
    read_only_notice += 1;
}

/// The notice a read-only file gives on opening (the owner, 2026-12-04):
/// changes are allowed in memory; nothing is written to it, autosave
/// included, until it is saved under another name.
fn readOnlyPrompt() void {
    const saved_group = pushGroup("dialog.read-only");
    defer popGroup(saved_group);
    var fw = promptWindow(@src(), 16, 620, 175) orelse return;
    defer fw.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(12) });
    defer body.deinit();
    if (read_only_notice == 1)
        dvui.label(@src(), "{s} is read-only", .{read_only_name}, .{ .font = dvui.Font.theme(.heading) })
    else
        dvui.label(@src(), "{s} and {d} more are read-only", .{ read_only_name, read_only_notice - 1 }, .{ .font = dvui.Font.theme(.heading) });
    dvui.labelNoFmt(@src(), "You can change it here, but nothing is written to its file:", .{}, .{ .margin = .{ .y = 6 } });
    dvui.labelNoFmt(@src(), "save it under another name to keep your changes.", .{}, .{});
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 10 } });
    defer row.deinit();
    keyButton(@src(), "save-as", 0, .{});
    keyButton(@src(), "ok", 0, .{});
    // Enter or Esc, or OK: taken in.
    var done = dialogAnswered(kact("dialog.confirm")) or dialogAnswered(kact("dialog.cancel"));
    for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("dialog")) orelse continue;
        if (inv.action != kact("dialog.confirm") and inv.action != kact("dialog.cancel")) continue;
        e.handle(@src(), fw.data());
        done = true;
    }
    if (done) {
        read_only_notice = 0;
        dvui.refresh(null, @src(), null);
    }
}

/// A centred modal prompt over the canvas.
pub fn promptWindow(src: std.builtin.SourceLocation, id: usize, w: f32, h: f32) ?*dvui.FloatingWindowWidget {
    const c = region_rect;
    if (c.w <= 0 or c.h <= 0) return null;
    const S = struct {
        var r: dvui.Rect = .{};
    };
    S.r = .{ .x = c.x + (c.w - w) / 2, .y = c.y + (c.h - h) / 2, .w = w, .h = h };
    return dvui.floatingWindow(src, .{ .rect = &S.r, .resize = .none, .modal = true }, overlayOptions(id));
}

/// The file holds steps after its last save, by a run that ended (or is
/// still open elsewhere) without saving them: keep them, or go back to
/// the save.
fn recoveryPrompt() void {
    const saved_group = pushGroup("dialog.recovery");
    defer popGroup(saved_group);
    const rec = &(recovery orelse return);
    const u = rec.opened.unsaved.?;
    var fw = promptWindow(@src(), 14, 600, 175) orelse return;
    defer fw.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(12) });
    defer body.deinit();
    dvui.label(@src(), "{s} has changes that were never saved", .{std.fs.path.basename(rec.path)}, .{ .font = dvui.Font.theme(.heading) });
    var tb: [32]u8 = undefined;
    const by = if (u.device.len > 0) u.device else "another computer";
    dvui.label(@src(), "Made after its last save, on {s} at {s} UTC,", .{ by, stamp(&tb, u.time, ':') }, .{ .margin = .{ .y = 6 } });
    dvui.labelNoFmt(@src(), "by a session that ended without saving them, or is still open there.", .{}, .{});
    if (rec.opened.damaged) dvui.labelNoFmt(@src(), "The end of the file was damaged: the last of them are lost.", .{}, .{});
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 10 } });
    defer row.deinit();
    keyButton(@src(), "cancel", 0, .{});
    keyButton(@src(), "discard-them", 0, .{});
    keyButton(@src(), "keep-them", 0, .{});
}

/// Installs the recovered document. The file is not written: it is saved
/// only when the user saves; kept changes stay in the recovery log, whole.
fn finishRecovery(rec: anytype, kind: history.WriteKind) void {
    install(&rec.opened, rec.path);
    recovery_log.answered();
    doc.log_fresh = kind != .save;
    doc.state.gpa.free(rec.path);
    recovery = null;
}

/// A save that did not reach its file.
fn pendingPrompt() void {
    const saved_group = pushGroup("dialog.pending-save");
    defer popGroup(saved_group);
    const path = pending_transfer orelse return;
    var fw = promptWindow(@src(), 18, 640, 175) orelse return;
    defer fw.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(12) });
    defer body.deinit();
    dvui.label(@src(), "A save of {s} did not finish", .{std.fs.path.basename(path)}, .{ .font = dvui.Font.theme(.heading) });
    dvui.labelNoFmt(@src(), "It was kept whole in the work folder, but writing it to the file stopped part way.", .{}, .{ .margin = .{ .y = 6 } });
    dvui.labelNoFmt(@src(), "Finish writing it there, save it somewhere else, or discard it and open the file as it is.", .{}, .{});
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 10 } });
    defer row.deinit();
    keyButton(@src(), "discard-it", 0, .{});
    keyButton(@src(), "save-elsewhere", 0, .{});
    keyButton(@src(), "finish-saving", 0, .{});
}

/// Opens a pending save's staged copy as an untitled part, then asks
/// where to save it.
fn openPendingElsewhere(path: []const u8) void {
    const gpa = doc.state.gpa;
    const staged = staged_save.pendingFor(gpa, path) orelse return;
    defer gpa.free(staged);
    var opened = history.openFile(gpa, staged) catch {
        tell("The kept save could not be opened. ");
        return;
    };
    install(&opened, path);
    setFilePath(null);
    doc.hist.read_only = false;
    // Unsaved until it is saved somewhere: a step marks it changed.
    doc.hist.saved = null;
    saveAs();
}

/// Another run (or program) wrote to the file since this one did.
fn contentionPrompt() void {
    const saved_group = pushGroup("dialog.contention");
    defer popGroup(saved_group);
    var fw = promptWindow(@src(), 15, 640, 175) orelse return;
    defer fw.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(12) });
    defer body.deinit();
    dvui.label(@src(), "{s} was changed elsewhere", .{doc.state.file_name}, .{ .font = dvui.Font.theme(.heading) });
    dvui.labelNoFmt(@src(), "Another Graven session, or another program, has written to it", .{}, .{ .margin = .{ .y = 6 } });
    dvui.labelNoFmt(@src(), "since this one did, so nothing was written. Your changes are still here.", .{}, .{});
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 10 } });
    defer row.deinit();
    if (doc.file_path == null) {
        contention = null;
        return;
    }
    keyButton(@src(), "not-now", 0, .{});
    keyButton(@src(), "load-theirs", 0, .{});
    keyButton(@src(), "save-mine-as", 0, .{});
    keyButton(@src(), "overwrite-with-mine", 0, .{});
}

/// Asks for a file to open, import, save or export as: the system's file
/// dialog where there is one, else Graven's own prompt for a typed name.
pub fn askForFile(kind: FilePromptKind) void {
    file_prompt = kind;
    file_prompt_new = true;
    file_prompt_system = systemFileDialog();
}

/// Whether the file prompt now open is to be the system's dialog (shown by
/// the prompt's next frame).
var file_prompt_system = false;
/// Frames still to draw before the system's file dialog opens, so what
/// asked for it (a menu) has gone from the screen while it holds the frame.
pub var system_dialog_wait: u8 = 0;

/// Whether the system has a file dialog to show: Windows' and macOS's own;
/// on Linux, one of the programs tinyfiledialogs runs (zenity, kdialog …)
/// on the path. Never under the GUI's tests.
pub fn systemFileDialog() bool {
    if (comptime builtin.is_test or !dvui.useTinyFileDialogs) return false;
    if (comptime builtin.os.tag != .linux) return true;
    const cached = struct {
        var known: ?bool = null;
    };
    if (cached.known) |k| return k;
    const path = platform.env("PATH") orelse "";
    var found = false;
    var it = std.mem.splitScalar(u8, path, ':');
    outer: while (it.next()) |dir| {
        if (dir.len == 0) continue;
        for ([_][]const u8{ "zenity", "kdialog", "qarma", "matedialog", "yad" }) |prog| {
            var buf: [std.fs.max_path_bytes]u8 = undefined;
            const full = std.fmt.bufPrint(&buf, "{s}/{s}", .{ dir, prog }) catch continue;
            std.Io.Dir.cwd().access(dvui.io, full, .{}) catch continue;
            found = true;
            break :outer;
        }
    }
    cached.known = found;
    return found;
}

/// The system's file dialog for `kind`: to open or import, the file types
/// it reads; to save or export, a name to write. Null when cancelled.
fn systemFileChoice(a: std.mem.Allocator, kind: FilePromptKind) ?[:0]const u8 {
    return switch (kind) {
        .install_extension => dvui.dialogNativeFileOpen(a, .{ .title = "Install an extension from its .zip", .filters = &.{"*.zip"}, .filter_description = "Graven extensions" }) catch null,
        .open_project => dvui.dialogNativeFileOpen(a, .{ .title = "Open a project", .filters = &.{graven_project.file_name}, .filter_description = "Graven projects" }) catch null,
        .save_project => if (dvui.dialogNativeFolderSelect(a, .{ .title = "Save the project in a folder" }) catch null) |d| (a.dupeSentinel(u8, d, 0) catch null) else null,
        .load_part, .reference_part => dvui.dialogNativeFileOpen(a, .{ .title = if (kind == .load_part) "Load a part into the project" else "Refer to a part where it is", .filters = &.{"*" ++ doc_ext}, .filter_description = "Graven parts" }) catch null,
        .add_file => dvui.dialogNativeFileOpen(a, .{ .title = "Add a file to the project" }) catch null,
        // A web address: typed, in Graven's prompt.
        .add_link => null,
        .open => dvui.dialogNativeFileOpen(a, .{ .title = "Open a part or a project", .filters = &.{ "*" ++ doc_ext, graven_project.file_name }, .filter_description = "Graven parts and projects" }) catch null,
        .import_text => dvui.dialogNativeFileOpen(a, .{ .title = "Import text", .filters = &.{ "*.rtf", "*.txt" }, .filter_description = "RTF or plain text" }) catch null,
        .import_sheet => dvui.dialogNativeFileOpen(a, .{ .title = "Import a sheet", .filters = &.{ "*.csv", "*.tsv", "*.txt", "*.xlsx" }, .filter_description = "CSV tables or Excel workbooks" }) catch null,
        .import_colours => dvui.dialogNativeFileOpen(a, .{ .title = i18n.text("Import colors"), .filters = &.{ "*.ase", "*.gpl", "*.csv", "*.txt" }, .filter_description = "Palettes (Adobe swatch exchange, GIMP, CSV)" }) catch null,
        .import_figure => dvui.dialogNativeFileOpen(a, .{ .title = "Import a figure", .filters = &.{"*.svg"}, .filter_description = "SVG drawings" }) catch null,
        .import_model => dvui.dialogNativeFileOpen(a, .{ .title = "Import a 3D model", .filters = &.{ "*.step", "*.stp", "*.stl", "*.3mf" }, .filter_description = "STEP (or STL, 3MF) files" }) catch null,
        .replace_figure => dvui.dialogNativeFileOpen(a, .{ .title = "Replace the figure's drawing", .filters = &.{"*.svg"}, .filter_description = "SVG drawings" }) catch null,
        .open_profile => dvui.dialogNativeFileOpen(a, .{ .title = i18n.text("The screen's color profile"), .filters = &.{ "*.icc", "*.icm" }, .filter_description = "ICC profiles" }) catch null,
        .save_as => dvui.dialogNativeFileSave(a, .{ .title = "Save the document as", .path = saveAsName(), .filters = &.{"*" ++ doc_ext}, .filter_description = "Graven documents" }) catch null,
        .export_part => dvui.dialogNativeFileSave(a, .{ .title = "Export the part, self-contained", .path = selfContainedName(), .filters = &.{"*" ++ doc_ext}, .filter_description = "Graven parts" }) catch null,
        .export_sheet => dvui.dialogNativeFileSave(a, .{ .title = "Export the sheet", .path = sheet_view.sheetExportName(), .filters = &.{ "*.csv", "*.xlsx" }, .filter_description = "CSV (this sheet) or Excel workbook (every sheet)" }) catch null,
        .export_3mf => dvui.dialogNativeFileSave(a, .{ .title = "Export the panel as 3MF", .path = threeMfName(), .filters = &.{"*.3mf"}, .filter_description = "3MF files" }) catch null,
        .export_mesh => dvui.dialogNativeFileSave(a, .{ .title = "Export the 3D view as glTF or OBJ", .path = meshExportName(), .filters = &.{ "*.glb", "*.gltf", "*.obj" }, .filter_description = "glTF (.glb, .gltf) or OBJ" }) catch null,
        .export_drawing => dvui.dialogNativeFileSave(a, .{ .title = i18n.text("Export the drawing as SVG (centerlines)"), .path = drawingSvgName(), .filters = &.{"*.svg"}, .filter_description = "SVG drawings" }) catch null,
        .export_drawing_outlined => dvui.dialogNativeFileSave(a, .{ .title = "Export the drawing as SVG (strokes outlined)", .path = drawingSvgName(), .filters = &.{"*.svg"}, .filter_description = "SVG drawings" }) catch null,
    };
}

/// What the file prompt does with the file chosen.
fn fileChosen(kind: FilePromptKind, path: []const u8) void {
    switch (kind) {
        .install_extension => settings_view.installFrom(path),
        .open_project => openProject(path),
        .save_project => saveProjectTo(path),
        .export_part => exportSelfContained(path),
        // Loaded: brought into the project (openDocument copies a part
        // from outside its folder in); referred to: left where it is.
        .load_part => openDocument(path),
        .reference_part => {
            open_in_place = true;
            defer open_in_place = false;
            openDocument(path);
        },
        .add_file => addProjectFile(path),
        .add_link => addProjectLink(path),
        .open => openFile(path),
        .import_text => importText(path),
        .import_sheet => sheet_view.importSheet(path),
        .import_colours => importColours(path),
        .import_figure => figure_props.importFigure(path),
        .import_model => refs3d.addReference3d(path),
        .replace_figure => figure_props.replaceFigureFrom(path),
        .open_profile => {
            screen_profile.set(.file, path);
            reloadScreenProfile();
        },
        .export_sheet => {
            makeFolderFor(path);
            sheet_view.exportSheet(path);
        },
        .export_3mf => {
            makeFolderFor(path);
            exportThreeMf(path);
        },
        .export_mesh => {
            makeFolderFor(path);
            exportMesh(path);
        },
        .export_drawing, .export_drawing_outlined => {
            makeFolderFor(path);
            exportDrawingSvg(path, kind == .export_drawing_outlined);
        },
        .save_as => {
            // A name without an extension takes Graven's.
            const full = if (std.fs.path.extension(path).len == 0) (std.mem.concat(dvui.currentWindow().arena(), u8, &.{ path, doc_ext }) catch path) else path;
            if (!writeDocument(full)) after_save = null;
        },
    }
}

/// The file prompt: a name to open or save as; Enter or the button does
/// it, Esc or Cancel closes it.
fn filePrompt(kind: FilePromptKind) void {
    if (file_prompt_system) {
        // The system's dialog, in place of Graven's prompt; it holds the
        // frame while open, so a frame is drawn first (the menu closed).
        if (file_prompt_new) {
            file_prompt_new = false;
            system_dialog_wait = 3;
        }
        if (system_dialog_wait > 0) {
            system_dialog_wait -= 1;
            dvui.refresh(null, @src(), null);
            return;
        }
        file_prompt_system = false;
        file_prompt = null;
        dvui.refresh(null, @src(), null);
        const chosen = systemFileChoice(dvui.currentWindow().arena(), kind) orelse {
            after_save = null;
            return;
        };
        fileChosen(kind, chosen);
        return;
    }
    const saved_group = pushGroup("dialog.file");
    defer popGroup(saved_group);
    const c = region_rect;
    if (c.w <= 0 or c.h <= 0) return;
    const w: f32 = 460;
    const h: f32 = 185;
    var r: dvui.Rect = .{ .x = c.x + (c.w - w) / 2, .y = c.y + (c.h - h) / 2, .w = w, .h = h };
    var fw = dvui.floatingWindow(@src(), .{ .rect = &r, .resize = .none }, overlayOptions(12));
    defer fw.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(12) });
    defer body.deinit();
    dvui.labelNoFmt(@src(), switch (kind) {
        .install_extension => "Install an extension (its .zip)",
        .open_project => "Open a project (its folder, or its graven-project.toml)",
        .save_project => "Save the project in a folder",
        .export_part => "Export the part, self-contained (its images and STEP files in it), to share",
        .load_part => "Load a part into the project (copied in when the project is saved)",
        .reference_part => "Refer to a part where it is",
        .add_file => "Add a file to the project (a font, an image …)",
        .add_link => "Link a file not shipped with the project (its web address)",
        .open => "Open a part or a project (a .gnf, a project's folder or its graven-project.toml)",
        .save_as => "Save the document as",
        .import_text => importTitle(),
        .import_sheet => sheet_view.sheetImportTitle(),
        .import_colours => i18n.text("Import colors: a palette (Adobe .ase, GIMP .gpl, or a CSV of names and colors)"),
        .import_figure => "Import a figure from an SVG file",
        .import_model => "Import a 3D model from a STEP file",
        .replace_figure => "Replace the figure's drawing from an SVG file",
        .open_profile => i18n.text("The screen's color profile (an ICC file)"),
        .export_sheet => "Export the sheet as CSV, or every sheet as Excel (.xlsx)",
        .export_3mf => "Export the panel as 3MF (its fabrication layers)",
        .export_mesh => "Export the 3D view as glTF (.glb, .gltf) or OBJ, in its colors",
        .export_drawing => i18n.text("Export the drawing as SVG (centerlines)"),
        .export_drawing_outlined => "Export the drawing as SVG (strokes outlined)",
    }, .{}, .{ .font = dvui.Font.theme(.heading) });
    var go = false;
    var cancel = false;
    for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("dialog")) orelse continue;
        switch (inv.action) {
            kact("dialog.confirm") => go = true,
            kact("dialog.cancel") => cancel = true,
            else => continue,
        }
        e.handle(@src(), fw.data());
    }
    var path: []const u8 = "";
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        defer row.deinit();
        propName("File");
        const initial = switch (kind) {
            .save_as => saveAsName(),
            .save_project => project_dir orelse "",
            .export_part => selfContainedName(),
            .export_sheet => sheet_view.sheetExportName(),
            .export_3mf => threeMfName(),
            .export_mesh => meshExportName(),
            .export_drawing, .export_drawing_outlined => drawingSvgName(),
            else => "",
        };
        var te = dvui.textEntry(@src(), .{ .text_initial = initial }, .{ .expand = .horizontal, .id_extra = @backingInt(kind) });
        defer te.deinit();
        if (file_prompt_new) {
            // The prompt's window takes the keys, so Enter and Esc reach it.
            dvui.focusSubwindow(fw.data().id, null);
            dvui.focusWidget(te.data().id, fw.data().id, null);
            file_prompt_new = false;
        }
        if (te.enter_pressed) go = true;
        path = dvui.currentWindow().arena().dupe(u8, std.mem.trim(u8, te.textGet(), " ")) catch "";
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 8 } });
        defer row.deinit();
        keyButton(@src(), "cancel", 0, .{});
        keyButton(@src(), switch (kind) {
            .open, .open_project, .load_part, .reference_part => "open",
            .save_project => "save",
            .add_file, .add_link, .install_extension => "use",
            .save_as => "save",
            .import_text, .import_sheet, .import_figure, .import_model, .replace_figure, .import_colours => "import",
            .open_profile => "use",
            .export_sheet, .export_3mf, .export_mesh, .export_drawing, .export_drawing_outlined, .export_part => "export",
        }, 0, .{});
        // Its buttons as Enter and Esc: the answer pressed.
        if (dialogAnswered(kact("dialog.confirm"))) go = true;
        if (dialogAnswered(kact("dialog.cancel"))) cancel = true;
    }
    if (cancel) {
        file_prompt = null;
        after_save = null;
        dvui.refresh(null, @src(), null);
        return;
    }
    if (!go or path.len == 0) return;
    file_prompt = null;
    dvui.refresh(null, @src(), null);
    fileChosen(kind, path);
}

/// Unsaved changes: Save (then go on), Don't save, or Cancel.
fn leavePrompt(p: Pending) void {
    const saved_group = pushGroup("dialog.leave");
    defer popGroup(saved_group);
    const c = region_rect;
    if (c.w <= 0 or c.h <= 0) return;
    const w: f32 = 460;
    const h: f32 = 150;
    var r: dvui.Rect = .{ .x = c.x + (c.w - w) / 2, .y = c.y + (c.h - h) / 2, .w = w, .h = h };
    var fw = dvui.floatingWindow(@src(), .{ .rect = &r, .resize = .none, .modal = true }, overlayOptions(13));
    defer fw.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(12) });
    defer body.deinit();
    dvui.label(@src(), "{s} has unsaved changes", .{doc.state.file_name}, .{ .font = dvui.Font.theme(.heading) });
    const doing = switch (p) {
        .new_canvas => "starting a new project",
        .open => "opening another document",
        .close_part => "closing the project",
        .quit => "quitting",
        .example => "opening the example",
        .switch_project => "opening another project",
        .open_path => "opening another project",
    };
    dvui.label(@src(), "Save them before {s}?", .{doing}, .{ .margin = .{ .y = 6 } });
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 10 } });
    defer row.deinit();
    keyButton(@src(), "cancel", 0, .{});
    keyButton(@src(), "don-t-save", 0, .{});
    keyButton(@src(), "save", 0, .{});
}

// Undo -------------------------------------------------------------------------
//
// Every change to the model is an action, done through `act` (or `actV`
// for those that cannot fail, `actM` for runs that undo as one step) and
// logged by the history: undo restores its checkpoint and replays the
// steps before the last; redo applies undone steps again.

pub fn act(comptime tag: history.Tag, args: history.Args(@tagName(tag))) history.Error!history.Result(@tagName(tag)) {
    const before = Abandoned.now();
    const r = try doc.hist.do(&doc.state.model, tag, args);
    before.dropNew();
    return r;
}

/// The constraints abandoned (`constrain.abandoned`: an object they name
/// removed) before a change.
const Abandoned = struct {
    ids: [64]layout.model.ObjectId = undefined,
    n: usize = 0,

    fn now() Abandoned {
        var r: Abandoned = .{};
        for (doc.state.model.constraints.items) |c| if (r.n < r.ids.len and constrain.abandoned(&doc.state.model, c)) {
            r.ids[r.n] = c.id;
            r.n += 1;
        };
        return r;
    }

    /// The constraints the change abandoned (an equal size left with one
    /// object among them) removed in the same step (the owner,
    /// 2026-11-24). Those abandoned before it are left to be chosen and
    /// deleted (the Constraints list).
    fn dropNew(before: Abandoned) void {
        const m = &doc.state.model;
        if (m.constraints.items.len == 0) return;
        const after = now();
        for (after.ids[0..after.n]) |id| {
            if (std.mem.indexOfScalar(layout.model.ObjectId, before.ids[0..before.n], id) != null) continue;
            _ = doc.hist.join(m, .removeConstraint, .{id}) catch {};
        }
    }
};

/// An action that cannot fail but for memory to log it.
pub fn actV(comptime tag: history.Tag, args: history.Args(@tagName(tag))) void {
    const before = Abandoned.now();
    doc.hist.do(&doc.state.model, tag, args) catch {
        tell("That change could not be recorded. ");
        return;
    };
    before.dropNew();
}

/// The logical group of a context's elements (elements.zig).
fn contextGroup(c: Context) []const u8 {
    return switch (c) {
        .region => "track",
        .sketch => "sketch-inset",
        .view => "inset",
        .sketch_def => "sketch",
        .figure_def => "figure",
        else => @tagName(c),
    };
}

/// The Browser's context for an object reached by name.
pub fn contextOfRef(ref: layout.model.Model.Ref) ?Context {
    return switch (ref) {
        .space => |si| .{ .space = si },
        .panel => |pi| .{ .panel = pi },
        .region => |r| .{ .region = .{ .parent = r.parent, .region = r.region } },
        .grid => |g| .{ .grid = .{ .parent = g.parent, .index = g.index } },
        .art => |a| .{ .art = .{ .panel = a.panel, .index = a.index } },
        .tile => |t| .{ .tile = t },
        .collection => |c| switch (c) {
            .styles => .styles,
            .prototypes => .prototypes,
            .flows => .flows,
            .sheets => .sheets,
            .sketches => .sketches,
            .figures => .figures,
            .processes => .processes,
            .materials => .materials,
            .plans => .plans,
            .references3d => .references3d,
            .paragraph_styles => null,
        },
        .style => |id| .{ .style = id },
        .prototype => |id| .{ .prototype = id },
        .flow => |id| .{ .flow = id },
        .sheet => |id| .{ .sheet = id },
        .sketch => |i| .{ .sketch_def = i },
        .figure => |i| .{ .figure_def = i },
        .process => |id| .{ .process = id },
        .material => |id| .{ .material = id },
        .plan => |id| .{ .plan = id },
        .reference3d => |i| .{ .reference3d = i },
        .paragraph_style => null,
    };
}

/// Asked for by the tests: the keyboard leaves its field this frame.
pub var leave_field = false;

/// A field's accepted value is a step of its own, never merged into the
/// step before (an earlier accept in the same field included).
fn newFieldStep() void {
    doc.hist.merge_key = null;
}

/// An action that joins the step before when that had the same `key`: a
/// run of nudges, or typing, undone as one.
pub fn actM(key: u64, comptime tag: history.Tag, args: history.Args(@tagName(tag))) history.Error!history.Result(@tagName(tag)) {
    const before = Abandoned.now();
    const r = try doc.hist.doMerged(&doc.state.model, key, tag, args);
    before.dropNew();
    return r;
}

/// Text typed on tile `tile`'s slot `track` (merged by `key` with the
/// typing before, when given). A slot an expression naming one cell
/// drives edits that cell (Mnemopyx, 2026-12-14); a workbook's is edited
/// in the workbook (`typeIntoWorkbook`).
pub fn setSlotText(key: ?u64, tile: layout.model.TileId, track: layout.model.ObjectId, text: []const u8) history.Error!void {
    const done = if (key) |k| actM(k, .setTileTrackText, .{ tile, track, text }) else act(.setTileTrackText, .{ tile, track, text });
    done catch |err| switch (err) {
        error.InWorkbook => {
            const bc = doc.state.model.slotCell(tile, track) orelse return err;
            return typeIntoWorkbook(bc, text);
        },
        else => return err,
    };
}

/// `text` typed into cell `bc` of a workbook (`Model.workbookSheetOf`):
/// the workbook opened if it is not (a tab of its own), the cell edited
/// there, in its history, and this part made current again.
fn typeIntoWorkbook(bc: layout.model.Model.BoundCell, text: []const u8) history.Error!void {
    const wsi = doc.state.model.workbookSheetOf(bc.sheet) orelse return error.Sealed;
    const back = doc.curPartId();
    const pt = for (project.parts.items) |pt| {
        if (pt.number == wsi.number) break pt;
    } else {
        tell("That cell's workbook is not in the project. ");
        return error.Sealed;
    };
    const stem = std.fs.path.stem(pt.file);
    const find = struct {
        fn f(want: []const u8) ?usize {
            for (doc.open_parts.items, 0..) |_, j| if (partStem(j)) |s| if (std.mem.eql(u8, s, want)) return j;
            return null;
        }
    }.f;
    if (find(stem) == null) {
        const dir = project_dir orelse return error.Sealed;
        const path = std.fs.path.join(dvui.currentWindow().arena(), &.{ dir, pt.file }) catch return error.OutOfMemory;
        openDocument(path);
    }
    const j = find(stem) orelse {
        tell("That cell's workbook could not be opened. ");
        return error.Sealed;
    };
    doc.switchPart(j);
    const edits = [_]layout.model.sheet_block_.Edit{.{ .cell = .{ .row = bc.row, .col = bc.col, .text = text } }};
    const r = act(.applySheetBlock, .{ wsi.local, &edits });
    if (doc.partIndex(back)) |i| doc.switchPart(i);
    _ = r catch |err| return err;
    tell("Changed in the workbook. ");
    activatePart(back);
}

pub fn mergeKey(parts: anytype) u64 {
    var h: std.hash.Wyhash = .init(0);
    std.hash.autoHashStrat(&h, parts, .Deep);
    return h.final();
}

/// The app's own keys (mode `global`): undo and redo (Ctrl+Z, Ctrl+Shift+Z,
/// and Ctrl+Y off macOS; held, they repeat), save, save as, open, new. Cmd
/// on macOS.
fn historyKeys(wd: *dvui.WidgetData) void {
    if (file_prompt != null or leave_prompt != null) return;
    for (dvui.events()) |*e| {
        if (keymap.shadowed(e, kmode("global"))) continue;
        const inv = keymap.match1(e, kmode("global")) orelse continue;
        // Taken even where it does nothing (Ctrl+S with no document).
        _ = runAction(inv);
        e.handle(@src(), wd);
        dvui.refresh(null, @src(), null);
    }
}

/// Runs an action of the app's own (`file.*`, `edit.*`) or of the view
/// (`view.*`): for keys and menus alike. Whether it was one of those and
/// could be done now.
pub fn runAction(inv: keymap.Invocation) bool {
    // Unfinished, outside developer mode: nothing runs it.
    if (maturity.hidden(keymap.R.actionName(inv.action))) return false;
    guideHeard(keymap.R.actionName(inv.action));
    gen_objects.extHeard(keymap.R.actionName(inv.action));
    switch (inv.action) {
        kact("tools.wasm-widgets") => {
            showExtension(wasm_widgets.chosen);
            dvui.refresh(null, @src(), null);
            return true;
        },
        kact("tools.developer-mode") => {
            browser_pane.setDeveloperMode(!maturity.on);
            return true;
        },
        kact("tools.inspector") => {
            inspector.open = !inspector.open;
            return true;
        },
        kact("help.guide") => {
            toggleGuide();
            dvui.refresh(null, @src(), null);
            return true;
        },
        kact("panes.toggle-auto") => toggleAutoPanes(),
        kact("view.scrolling") => {
            canvas_navigate.scroll_mode = switch (inv.arg) {
                1 => .zoom,
                2 => .pan,
                else => .auto,
            };
            doc.state.status = switch (canvas_navigate.scroll_mode) {
                .auto => "Scrolling: a trackpad pans, a mouse wheel zooms; Ctrl and scrolling zooms. ",
                .zoom => "Scrolling zooms; Shift and scrolling pans across. ",
                .pan => "Scrolling pans; Ctrl and scrolling zooms. ",
            };
        },
        kact("views.split-across"), kact("views.split-down"), kact("views.close"), kact("views.maximize"), kact("views.next"), kact("views.tab-next"), kact("views.move-tab") => {
            if (canvas_prompt) return false;
            switch (inv.action) {
                kact("views.tab-next") => {
                    const to = vl.tabAlong(vl.active, if (inv.arg < 0) -1 else 1);
                    if (to != vl.active) activateView(to);
                },
                kact("views.move-tab") => {
                    // After the views are drawn: they are being drawn now.
                    tab_move_key = inv.arg == 1;
                },
                kact("views.split-across") => splitView(.across),
                kact("views.split-down") => splitView(.down),
                kact("views.close") => if (vl.open[vl.active]) closeView(vl.active),
                kact("views.maximize") => vl.toggleMaximize(vl.active),
                else => {
                    // The next open view (Shift: the one before), in order.
                    var k: usize = vl.active;
                    for (0..docviews.max_views) |_| {
                        k = if (inv.arg == 1) (k + docviews.max_views - 1) % docviews.max_views else (k + 1) % docviews.max_views;
                        if (vl.open[k]) break;
                    }
                    if (k != vl.active) activateView(@intCast(k));
                },
            }
            dvui.refresh(null, @src(), null);
        },
        kact("panes.layout-next") => nextLayout(),
        kact("panes.layout-save-as") => {
            layout_prompt = true;
            layout_prompt_new = true;
        },
        kact("panes.layout-reset") => resetLayout(),
        kact("file.new") => leave(.new_canvas),
        kact("file.new-drawing") => sketch_session.newDrawing(),
        kact("file.new-sheet") => if (!canvas_prompt) sheet_view.newWorksheet(),
        kact("file.open") => leave(.open),
        kact("file.close-part") => if (!canvas_prompt) leave(.close_part),
        kact("file.open-project") => askForFile(.open_project),
        kact("file.save-project") => if (!canvas_prompt) saveProject(),
        kact("file.save"), kact("file.save-as"), kact("edit.undo"), kact("edit.redo") => {
            if (canvas_prompt) return false;
            switch (inv.action) {
                kact("file.save") => save(),
                kact("file.save-as") => saveAs(),
                kact("edit.undo") => undo(),
                else => redo(),
            }
        },
        kact("fab.check") => {
            if (canvas_prompt) return false;
            // In a manufacturing view: its plan's operations.
            if (activeKind() == .manufacture) {
                manufacture_view.runPlanChecks(@fromBackingInt(@intCast(vl.views[vl.active].target)));
            } else runChecks(checkTarget());
            return true;
        },
        kact("tool.pad") => {
            if (canvas_prompt) return false;
            part_design.partPad();
            return true;
        },
        kact("tool.pocket") => {
            if (canvas_prompt) return false;
            part_design.partPocket(inv.arg == 1);
            return true;
        },
        kact("tool.round-edges") => {
            if (canvas_prompt) return false;
            part_design.partRoundEdges(inv.arg == 1);
            return true;
        },
        kact("view.depth") => {
            // A canvas view: its other loop, in place (2D to 3D, animated,
            // and back); a plan's view: its other viewport beside.
            if (vl.views[vl.active].kind == .canvas) {
                if (camera3d.cam_moves[vl.active] != null) return true;
                camera3d.switchDepth(vl.active);
                return true;
            }
            return part_design.otherViewport(true);
        },
        kact("view.depth-beside") => return part_design.otherViewport(true),
        kact("view.reference-plane") => {
            if (!vl.views[vl.active].solid) return false;
            if (!(openCanvas() and doc.shown_space < doc.state.model.spaces.items.len)) return false;
            ref_planes.toggle(vl.active, doc.shown_space);
            dvui.refresh(null, @src(), null);
            return true;
        },
        kact("view.project-plane") => {
            if (!vl.views[vl.active].solid) return false;
            ref_planes.tool = null;
            if (project_tool.proj_tool != null) {
                project_tool.proj_tool = null;
                tell("Project plane onto surface: off. ");
            } else if (project_tool.projSketch() == null) {
                tell("Draw a sketch first: it is what goes onto the surface. ");
            } else {
                project_tool.proj_tool = vl.active;
                tell("Project plane onto surface: click a face of an object; the sketch goes on the plane touching it there and is cut through the object. 5 or Esc stops. ");
            }
            dvui.refresh(null, @src(), null);
            return true;
        },
        kact("view.cut-plane") => {
            if (!vl.views[vl.active].solid) return false;
            const c = &cut_view.view_cuts[vl.active];
            const now: i64 = if (c.axis) |ax| @as(i64, @backingInt(ax)) + 1 else 0;
            const next: i64 = if (inv.arg < 0) @mod(now + 1, 4) else @min(inv.arg, 3);
            c.axis = if (next == 0) null else @fromBackingInt(@intCast(next - 1));
            c.placed = false;
            if (c.axis) |ax| tell(switch (ax) {
                .x => "Cut across x: its section in the inset. Ctrl+wheel moves the plane; 4 the next. ",
                .y => "Cut across y: its section in the inset. Ctrl+wheel moves the plane; 4 the next. ",
                .z => "Cut level in z: its section in the inset. Ctrl+wheel moves the plane; 4 off. ",
            }) else tell("No cut plane. ");
            dvui.refresh(null, @src(), null);
            return true;
        },
        kact("view.canvas-theme") => setCanvasTheme(if (inv.arg < 0 or inv.arg >= canvas_theme.all.len) canvas_theme.current.next() else @fromBackingInt(@intCast(inv.arg))),
        kact("view.snap-objects") => {
            canvas_snap.snap_objects = !canvas_snap.snap_objects;
            tell(if (canvas_snap.snap_objects) "Drags snap to other objects' edges and centers and to construction lines (hold Alt for free). " else "Drags no longer snap to other objects (hold Alt to snap). ");
            return true;
        },
        kact("view.snap-grid") => {
            canvas_snap.toggleSnapGrid();
            return true;
        },
        kact("view.rulers") => {
            canvas_rulers.setRulers(inv.arg);
            return true;
        },
        kact("view.reveal") => {
            if (canvas_prompt) return false;
            revealContext();
        },
        kact("browser.reveal") => {
            if (canvas_prompt) return false;
            browser_pane.revealInBrowser();
        },
        kact("browser.collapse") => {
            if (canvas_prompt) return false;
            browser_pane.collapseBrowser();
        },
        kact("view.zoom-fit"), kact("view.zoom-all"), kact("view.zoom-selection"), kact("view.centre"), kact("view.zoom-to"), kact("view.zoom-in"), kact("view.zoom-out"), kact("view.frame-edit") => {
            if (canvas_prompt or !(doc.state.view.ppm > 0)) return false;
            switch (inv.action) {
                kact("view.zoom-fit") => zoomToFit(),
                kact("view.zoom-selection") => zoomToContext(),
                kact("view.centre") => centreContent(),
                kact("view.zoom-all") => doc.state.view.fit = contentExtents(),
                kact("view.zoom-to") => zoomToPercent(@floatFromInt(inv.arg)),
                kact("view.frame-edit") => frameEdit(),
                kact("view.zoom-in") => zoomToPercent(display.nextZoom(zoomPercent(), true)),
                else => zoomToPercent(display.nextZoom(zoomPercent(), false)),
            }
        },
        // A button's action given a key: its handler, on the context.
        else => {
            // The flow cursor's actions, from a menu: at the cursor.
            if (doc.track_cursor != null and flow_view.flowAction(inv)) {
                dvui.refresh(null, @src(), null);
                return true;
            }
            for (button_handlers) |h| if (h.action == inv.action) {
                h.run(inv.arg);
                dvui.refresh(null, @src(), null);
                return true;
            };
            // Buttons handled by name (Text › New flow is Flows' button).
            for (switch_handled) |name| if (std.mem.eql(u8, name, keymap.R.actionName(inv.action))) {
                const ran = runButtonAction(inv);
                dvui.refresh(null, @src(), null);
                return ran;
            };
            return false;
        },
    }
    dvui.refresh(null, @src(), null);
    return true;
}

fn undo() void {
    // Undo and redo do not reveal (the selection is not in the history).
    no_step_reveal = true;
    const done = doc.hist.undo(&doc.state.model) catch {
        tell("Undo failed. ");
        return;
    };
    tell(if (done) "" else "Nothing to undo. ");
    afterHistory();
}

fn redo() void {
    no_step_reveal = true;
    const done = doc.hist.redoStep(&doc.state.model) catch {
        tell("Redo failed. ");
        return;
    };
    tell(if (done) "" else "Nothing to redo. ");
    afterHistory();
}

/// After undo or redo, what pointed into the model may point at nothing:
/// the context, the selection and the flow cursor fall back to what still
/// exists.
fn afterHistory() void {
    sketch_select.skPruneSelection();
    doc.selection.clearRetainingCapacity();
    doc.track_cursor = null;
    doc.state.moving = null;
    if (!contextValid(doc.state.context)) {
        if (doc.shown_space >= doc.state.model.spaces.items.len) doc.shown_space = 0;
        doc.state.context = workspaceContext();
    }
    if (doc.shown_space >= doc.state.model.spaces.items.len) doc.shown_space = 0;
}

fn contextValid(c: Context) bool {
    const m = &doc.state.model;
    const np = m.panels.items.len;
    return switch (c) {
        .file, .worksheet, .prototypes, .selection => true,
        .space => |si| si < m.spaces.items.len,
        .panel => |pi| pi < np,
        .region => |r| m.hasParent(r.parent) and r.region < m.regionsIn(r.parent).len,
        .row => |r| m.hasParent(r.parent) and r.region < m.regionsIn(r.parent).len and r.row < flow_view.segmentCount(r.parent, r.region),
        .tile => |id| m.tileIndex(id) != null and !m.tileConst(id).removed,
        .art => |l| l.panel < np and l.index < m.panels.items[l.panel].art.items.len,
        .group => |g| m.group(g) != null,
        .view => |v| v.space < m.spaces.items.len and v.index < m.spaces.items[v.space].views.items.len,
        .layer => |l| l.space < m.spaces.items.len and l.index < m.spaces.items[l.space].layers.items.len,
        .image => |im| im.space < m.spaces.items.len and im.index < m.spaces.items[im.space].images.items.len,
        .unhandled => |u| u.space < m.spaces.items.len and m.logic.s.kindOf(u.id) == .unhandled,
        .figure_place => |fc| fc.space < m.spaces.items.len and fc.index < m.spaces.items[fc.space].figure_places.items.len,
        .guide => |g| g.space < m.spaces.items.len and g.index < m.spaces.items[g.space].guides.items.len,
        .sketch => |sc| sc.space < m.spaces.items.len and sc.index < m.spaces.items[sc.space].sketch_views.items.len,
        .sketches => true,
        .sketch_def => |i| i < m.sketches.items.len,
        .figures => true,
        .figure_def => |i| i < m.figures.items.len,
        .image_files => true,
        .image_file => |i| i < m.image_files.items.len,
        .references3d => true,
        .reference3d => |i| i < m.references3d.items.len,
        .generated => |id| m.generatedPtr(id) != null,
        .placed_model => |id| m.placedModelPtr(id) != null,
        .face => |f| switch (f.owner) {
            .panel => |id| m.panelIndex(id) != null,
            .generated => |id| m.generatedPtr(id) != null,
            .model => |id| m.placedModelPtr(id) != null,
            .reference => |r| m.reference3dIndex(r.reference) != null and m.tileIndex(r.tile) != null,
            .plane => true,
        },
        .ref_plane => |id| m.refPlanePtr(id) != null,
        .grid => |g| m.hasParent(g.parent) and g.index < m.gridsIn(g.parent).len,
        .table => |t| m.hasParent(t.parent) and for (m.tablesIn(t.parent)) |ct| {
            if (ct.id == t.id) break true;
        } else false,
        .prototype => |id| m.protoIndex(id) != null,
        .flows => true,
        .flow => |id| m.flowIndex(id) != null,
        .sheets => true,
        .sheet => |id| m.sheetIndex(id) != null,
        .styles => true,
        .style => |id| m.styleIndex(id) != null,
        .templates => true,
        .template => |id| m.styleTemplate(id) != null,
        .processes => true,
        .process => |id| m.processIndex(id) != null,
        .plans, .materials => true,
        .plan => |id| m.planIndex(id) != null,
        .material => |id| m.materialIndex(id) != null,
        .constraints => true,
        .constraint => |id| canvas_dims.constraintById(id) != null,
        .extensions, .canvases, .definitions => true,
        .extension => |i| i < wasm_widgets.exts.len,
    };
}

// Settings --------------------------------------------------------------------
//
// Preferences are read from the config files at start (see settings.zig:
// shared.toml, then local.toml over it) and written back when they change.
// Shared (how the user likes to work): the units a new canvas starts in,
// text construction, hot edges. Local (this machine's layout): each pane's
// mode, where the right edge's panes meet.

pub var prefs_store: ?settings_file.Store = null;

const Prefs = struct {
    units: layout.model.Units,
    show_construction: bool,
    grid: bg_grid.Mode,
    snap_grid: bool,
    snap_objects: bool,
    rulers: bool,
    developer: bool,
    sk_auto: sketch_place.SkAuto,
    boundary_mode: bool,
    canvas_theme: canvas_theme.Theme,
    construction: construction_style.Style,
    scroll: canvas_navigate.ScrollMode,
    ribbon: RibbonSize,
    display: display.Correction,
    /// The screen profile chosen (`screen_profile.configValue`), hashed.
    profile: u64,
    px_per_mm: ?f32,
    /// The pane layout in use: its name and how the panes are now.
    layout_name: [40]u8,
    layout_name_len: usize,
    layout: layouts.Layout,

    pub fn eql(a: Prefs, b: Prefs) bool {
        return std.meta.eql(a, b);
    }
};

/// The keys of each pane's mode before layouts (read once, to carry a
/// machine's arrangement over), in `all_panes` order.
const pane_keys = [all_panes.len][]const u8{ "panes.tree.mode", "panes.tools.mode", "panes.properties.mode", "panes.bottom.mode", "panes.log.mode" };

var saved_prefs: ?Prefs = null;

fn currentPrefs() Prefs {
    var name: [40]u8 = @splat(0);
    @memcpy(name[0..layout_name.len], layout_name);
    return .{ .units = last_units, .show_construction = canvas_paint.show_construction, .grid = canvas_grids.grid_mode, .snap_grid = canvas_snap.snap_grid, .snap_objects = canvas_snap.snap_objects, .rulers = canvas_rulers.show_rulers, .developer = maturity.on, .sk_auto = sketch_place.sk_auto, .boundary_mode = canvas_snap.boundary_mode, .canvas_theme = canvas_theme.current, .construction = construction_style.style, .scroll = canvas_navigate.scroll_mode, .ribbon = ribbon_size, .display = display.get(), .profile = std.hash.Wyhash.hash(0, screen_profile.configValue()), .px_per_mm = display.measuredPxPerMm(), .layout_name = name, .layout_name_len = layout_name.len, .layout = currentLayout() };
}

/// Reads the config files and applies what they set; what they leave out
/// keeps its default.
fn tomlFloat(v: settings_file.Value) ?f32 {
    return switch (v) {
        .float => |f| @floatCast(f),
        .integer => |i| @floatFromInt(i),
        else => null,
    };
}

fn loadPrefs() void {
    var ps = settings_file.load(doc.state.gpa, dvui.io);
    loadLocale(&ps);
    // How often unsaved work goes to the file, in minutes (0: never).
    if (ps.get("files.projects_folder")) |v| if (v == .string) {
        projects_folder_pref = doc.state.gpa.dupe(u8, v.string) catch null;
    };
    if (ps.get("files.work_folder")) |v| if (v == .string) settings_work_folder.load(v.string);
    if (ps.get("files.recovery_seconds")) |v| if (v == .integer) {
        recovery_log.every_seconds = @intCast(std.math.clamp(v.integer, 0, 600));
    };
    if (ps.get("canvas.units")) |v| if (v == .string) if (std.meta.stringToEnum(layout.model.Units, v.string)) |u| {
        last_units = u;
    };
    if (ps.get("view.grid")) |v| if (v == .string) if (std.meta.stringToEnum(bg_grid.Mode, v.string)) |g| {
        // How grids are drawn; "none" (whether there is one is now the
        // document's) reads as lines.
        canvas_grids.grid_mode = if (g == .none) .lines else g;
    };
    if (ps.get("view.snap_grid")) |v| if (v == .boolean) {
        canvas_snap.snap_grid = v.boolean;
    };
    if (ps.get("view.snap_objects")) |v| if (v == .boolean) {
        canvas_snap.snap_objects = v.boolean;
    };
    if (ps.get("view.rulers")) |v| if (v == .boolean) {
        canvas_rulers.show_rulers = v.boolean;
    };
    // Developer mode (maturity.zig), unless GRAVEN_DEV forces it.
    if (platform.env("GRAVEN_DEV")) |v| if (v.len > 0 and !std.mem.eql(u8, v, "0")) {
        maturity.forced = true;
        maturity.on = true;
    };
    // GRAVEN_WASM=1: the Wasm widgets window open from the start.
    // Installed extensions (zips in the extensions folder), before
    // anything names one.
    schema_form.pick_source = gen_objects.pickChoices;
    // Graven as extensions reach it (graven_app): from the start, as an
    // extension can be called outside its own view (a required one adding
    // sheets for a pick in Properties).
    wasm_widgets.app = app_host;
    wasm_widgets.loadInstalled();
    if (platform.env("GRAVEN_WASM")) |v| if (v.len > 0 and !std.mem.eql(u8, v, "0")) {
        ext_open_pending = true;
        // GRAVEN_WASM=gridfinity: the example extension shown.
        if (wasm_widgets.indexOf(v)) |k| wasm_widgets.chosen = k;
    };
    // The auto-load list (`extensions.autoload`, ids): loaded at start, in
    // its order; the others wait until chosen.
    if (ps.get("extensions.autoload")) |v| if (v == .array) for (v.array) |e| {
        if (e != .string) continue;
        if (wasm_widgets.indexOf(e.string)) |k| _ = wasm_widgets.ready(k) else std.log.warn("auto-load: no extension {s}", .{e.string});
    };
    if (!maturity.forced) if (ps.get("tools.developer_mode")) |v| if (v == .boolean) {
        maturity.on = v.boolean;
    };
    if (ps.get("sketch.auto_coincide")) |v| if (v == .boolean) {
        sketch_place.sk_auto.coincide = v.boolean;
    };
    if (ps.get("sketch.auto_on_curve")) |v| if (v == .boolean) {
        sketch_place.sk_auto.on_curve = v.boolean;
    };
    if (ps.get("sketch.auto_level")) |v| if (v == .boolean) {
        sketch_place.sk_auto.level = v.boolean;
    };
    if (ps.get("sketch.auto_level_percent")) |v| if (tomlFloat(v)) |f| {
        sketch_place.sk_auto.level_pct = std.math.clamp(f, 0, 50);
    };
    if (ps.get("flow_editor.face")) |v| if (v == .string) if (v.string.len > 0 and v.string.len <= flow_view.view.flow_editor_face_buf.len) {
        @memcpy(flow_view.view.flow_editor_face_buf[0..v.string.len], v.string);
        flow_view.view.flow_editor_face = flow_view.view.flow_editor_face_buf[0..v.string.len];
    };
    if (ps.get("flow_editor.size_pt")) |v| if (tomlFloat(v)) |f| {
        flow_view.view.flow_editor_pt = std.math.clamp(f, 6, 48);
    };
    if (ps.get("flow_editor.markup")) |v| if (v == .string) if (std.meta.stringToEnum(layout.model.Markup, v.string)) |k| {
        flow_view.view.flow_editor_markup = k;
    };
    if (ps.get("ribbon.size")) |v| if (v == .string) if (std.meta.stringToEnum(RibbonSize, v.string)) |z| {
        ribbon_size = z;
    };
    if (ps.get("view.boundary_mode")) |v| if (v == .boolean) {
        canvas_snap.boundary_mode = v.boolean;
    };
    if (ps.get("view.canvas_theme")) |v| if (v == .string) if (std.meta.stringToEnum(canvas_theme.Theme, v.string)) |t| {
        canvas_theme.current = t;
        setPalette();
    };
    // How scrolling acts: the machine's, as its pointing devices are.
    if (ps.get("view.scrolling")) |v| if (v == .string) if (std.meta.stringToEnum(canvas_navigate.ScrollMode, v.string)) |m| {
        canvas_navigate.scroll_mode = m;
    };
    {
        var dc: display.Correction = .{};
        if (ps.get("display.gamma")) |v| if (tomlFloat(v)) |f| {
            dc.gamma = f;
        };
        if (ps.get("display.white")) |v| if (tomlFloat(v)) |f| {
            dc.white = f;
        };
        if (platform.env("GRAVEN_DISPLAY")) |e| if (display.Correction.parse(e)) |c| {
            dc = c;
        };
        display.set(dc);
        if (ps.get("display.px_per_mm")) |v| display.setPxPerMm(tomlFloat(v));
        // The screen's profile: "system", "none" or a file; GRAVEN_ICC
        // overrides it for a run.
        if (ps.get("display.profile")) |v| if (v == .string) screen_profile.fromConfig(v.string);
        if (platform.env("GRAVEN_ICC")) |e| screen_profile.fromConfig(e);
    }
    if (ps.get("view.show_text_construction")) |v| if (v == .boolean) {
        canvas_paint.show_construction = v.boolean;
    };
    // The construction style: a colour (a hue's name, "theme" or
    // #rrggbb), a line pattern and a point mark; GRAVEN_CONSTRUCTION
    // ("dotted,ring,#0080ff", any of them) overrides it for a run.
    if (ps.get("view.construction_color")) |v| if (v == .string) {
        _ = construction_style.setColourName(v.string);
    };
    if (ps.get("view.construction_pattern")) |v| if (v == .string) if (std.meta.stringToEnum(construction_style.Pattern, v.string)) |x| {
        construction_style.style.pattern = x;
    };
    if (ps.get("view.construction_points")) |v| if (v == .string) if (std.meta.stringToEnum(construction_style.Mark, v.string)) |x| {
        construction_style.style.mark = x;
    };
    if (platform.env("GRAVEN_CONSTRUCTION")) |e| construction_style.parse(e);
    setPalette();
    // Hot corners: an action's name each, or "" for nothing.
    for ([_][]const u8{ "top_left", "top_right", "bottom_left", "bottom_right" }, 0..) |name, i| {
        var kb: [48]u8 = undefined;
        const key = std.fmt.bufPrint(&kb, "panes.hot_corners.{s}", .{name}) catch continue;
        if (ps.get(key)) |v| if (v == .string) {
            if (v.string.len == 0) {
                corner_actions[i] = null;
            } else if (keymap.R.actionByName(v.string)) |a| {
                corner_actions[i] = a;
            } else tell("A hot corner names an action Graven does not have. ");
        };
    }
    // The pane layout in use (local.toml), as the config has it.
    if (ps.get("panes.layout")) |v| if (v == .string) if (layouts.validName(v.string)) setLayoutName(v.string);
    applyLayout(layouts.read(&ps, layout_name));
    // From before layouts: the panes' modes and the split, carried over
    // into the layout (written back as this machine's overrides).
    if (ps.get("panes.layout") == null) {
        for (all_panes, pane_keys) |p, key| if (ps.get(key)) |v| if (v == .string) if (modeByName(v.string)) |m| {
            p.mode = if (m == .hidden) .hidden else .auto;
            p.pinned = m == .pinned;
            p.active = p.pinned;
        };
        if (ps.get("panes.tools_height")) |v| if (tomlFloat(v)) |f| {
            tools_height = f;
        };
    }
    if (ps.problem()) |msg| tell(msg);
    loadRecent(&ps);
    loadDigraphs(&ps);
    loadLabels(&ps);
    prefs_store = ps;
    saved_prefs = currentPrefs();
}

// Locale ----------------------------------------------------------------------
//
// The user's languages and measurement system: from `[locale]` in the
// config files when set there, else from the system (see locale.zig). The
// measurement system picks a new canvas's units (mm or inches) until the
// user has chosen units (`canvas.units`). The languages are kept for the
// interface text to come.

/// Preferred languages, most preferred first.
pub var languages: []const locale.Locale = &.{};

/// The interface's language (i18n.zig): its catalogues and chain.
pub var ui_lang: i18n.Set = undefined;
var ui_lang_ready = false;
/// The language chosen (`[interface] language`, a tag); "" for the
/// system's.
pub var ui_lang_choice: [24]u8 = undefined;
pub var ui_lang_choice_len: usize = 0;

/// The language the interface speaks: the one chosen, else
/// `GRAVEN_LANGUAGE`, else the system's first, else US English.
fn uiLanguageTag(buf: []u8) []const u8 {
    if (ui_lang_choice_len > 0) return ui_lang_choice[0..ui_lang_choice_len];
    if (platform.env("GRAVEN_LANGUAGE")) |v| if (v.len > 0) return v;
    if (languages.len > 0) return languages[0].tag(buf);
    return "en-US";
}

/// Puts the language chosen (or the system's) in use, at once: every
/// label is looked up each frame.
fn applyLanguage() void {
    if (!ui_lang_ready) {
        ui_lang = i18n.Set.init(doc.state.gpa);
        ui_lang.addBuiltins();
        ui_lang_ready = true;
    }
    var buf: [24]u8 = undefined;
    ui_lang.setLanguage(uiLanguageTag(&buf));
    i18n.current = &ui_lang;
}

/// Chooses language `tag` ("" for the system's), keeps it in the config,
/// and fetches the news in it.
pub fn chooseLanguage(tag: []const u8) void {
    const n = @min(tag.len, ui_lang_choice.len);
    @memcpy(ui_lang_choice[0..n], tag[0..n]);
    ui_lang_choice_len = n;
    applyLanguage();
    doc.label_store.setLanguage(if (n > 0) tag else null) catch {};
    if (prefs_store) |*ps| {
        ps.put("interface.language", .{ .string = tag }, .shared);
        if (ps.save(dvui.io)) |msg| tell(msg);
    }
    motd.deinit();
    startMotd();
}
pub var measurement: locale.Measurement = .metric;
pub var measurement_source: locale.Source = .default;

/// The system's preferred languages, as SDL reports them.
fn systemLanguages(gpa: std.mem.Allocator) []const locale.Locale {
    if (dvui.backend.kind != .sdl3) return &.{};
    const c = dvui.backend.c;
    var n_locales: c_int = 0;
    const list = c.SDL_GetPreferredLocales(&n_locales) orelse return &.{};
    defer c.SDL_free(@ptrCast(list));
    const out = gpa.alloc(locale.Locale, @intCast(n_locales)) catch return &.{};
    var n: usize = 0;
    for (0..@intCast(n_locales)) |i| {
        const l = list[i] orelse continue;
        const lang = l.*.language orelse continue;
        out[n] = .{
            .language = gpa.dupe(u8, std.mem.span(lang)) catch continue,
            .country = if (l.*.country) |ct| gpa.dupe(u8, std.mem.span(ct)) catch null else null,
        };
        n += 1;
    }
    return out[0..n];
}

/// Reads `[locale]` from the config files and the system's locale, and
/// sets the languages, the measurement system and from it the default
/// units of a new canvas.
fn loadLocale(ps: *const settings_file.Store) void {
    const gpa = doc.state.gpa;
    languages = systemLanguages(gpa);
    // `languages = ["en-GB", "de"]` (or one tag) in the config wins.
    if (ps.get("locale.languages")) |v| {
        var list: std.ArrayList(locale.Locale) = .empty;
        const tags: []const settings_file.Value = switch (v) {
            .array => |xs| xs,
            .string => &.{v},
            else => &.{},
        };
        for (tags) |t| if (t == .string) if (locale.parseTag(t.string)) |l| {
            list.append(gpa, .{ .language = gpa.dupe(u8, l.language) catch continue, .country = if (l.country) |ct| gpa.dupe(u8, ct) catch null else null }) catch {};
        };
        if (list.items.len > 0) languages = list.items;
    }
    const from_config: ?locale.Measurement = if (ps.get("locale.measurement")) |v| (if (v == .string) std.meta.stringToEnum(locale.Measurement, v.string) else null) else null;
    const d = locale.decide(from_config, locale.systemMeasurement(), languages);
    measurement = d.measurement;
    measurement_source = d.source;
    last_units = if (measurement == .imperial) .inch else .mm;
}

/// Writes the preferences back when one has changed since they were last
/// read or written.
pub fn roundTo(v: f32, k: f64) f64 {
    return @round(@as(f64, v) * k) / k;
}

fn savePrefsIfChanged() void {
    const ps = &(prefs_store orelse return);
    const now = currentPrefs();
    if (saved_prefs) |old| if (old.eql(now)) return;
    // A split being dragged is written once it rests.
    if (split_dragging) return;
    saved_prefs = now;
    ps.put("canvas.units", .{ .string = @tagName(now.units) }, .shared);
    ps.put("view.show_text_construction", .{ .boolean = now.show_construction }, .shared);
    ps.put("view.grid", .{ .string = @tagName(now.grid) }, .shared);
    ps.put("view.snap_grid", .{ .boolean = now.snap_grid }, .shared);
    ps.put("view.snap_objects", .{ .boolean = now.snap_objects }, .shared);
    ps.put("view.rulers", .{ .boolean = now.rulers }, .shared);
    if (!maturity.forced) ps.put("tools.developer_mode", .{ .boolean = now.developer }, .shared);
    ps.put("sketch.auto_coincide", .{ .boolean = now.sk_auto.coincide }, .shared);
    ps.put("sketch.auto_on_curve", .{ .boolean = now.sk_auto.on_curve }, .shared);
    ps.put("sketch.auto_level", .{ .boolean = now.sk_auto.level }, .shared);
    ps.put("sketch.auto_level_percent", .{ .float = now.sk_auto.level_pct }, .shared);
    ps.put("view.boundary_mode", .{ .boolean = now.boundary_mode }, .shared);
    ps.put("view.canvas_theme", .{ .string = @tagName(now.canvas_theme) }, .shared);
    var cb: [8]u8 = undefined;
    ps.put("view.construction_color", .{ .string = construction_style.colourName(&cb) }, .shared);
    ps.put("view.construction_pattern", .{ .string = @tagName(now.construction.pattern) }, .shared);
    ps.put("view.construction_points", .{ .string = @tagName(now.construction.mark) }, .shared);
    ps.put("view.scrolling", .{ .string = @tagName(now.scroll) }, .local);
    // The ribbon's key size: this machine's (its screen).
    ps.put("ribbon.size", .{ .string = @tagName(now.ribbon) }, .local);
    // The screen's correction belongs to this machine.
    ps.put("display.gamma", .{ .float = roundTo(now.display.gamma, 100) }, .local);
    ps.put("display.white", .{ .float = roundTo(now.display.white, 100) }, .local);
    ps.put("display.profile", .{ .string = screen_profile.configValue() }, .local);
    // Measured, else the estimate (written as 0: not measured).
    ps.put("display.px_per_mm", .{ .float = if (now.px_per_mm) |v| roundTo(v, 10000) else 0 }, .local);
    // The layout in use is this machine's; what has been changed by hand
    // goes in as this machine's overrides of it.
    ps.put("panes.layout", .{ .string = layout_name }, .local);
    writeLayout(ps, layout_name, now.layout, .local, false);
    if (ps.save(dvui.io)) |msg| tell(msg);
}

/// Hot edges: holding the pointer on a ghost pane's tab activates it.

// Pane layouts ----------------------------------------------------------------
//
// Named arrangements of the panes (layouts.zig): each pane's mode, size
// and text scale. One is in use; View › Pane layout switches, saves the
// arrangement as a new one, or drops this machine's changes to it.

var layout_name_buf: [40]u8 = undefined;
pub var layout_name: []const u8 = "standard";

fn setLayoutName(n: []const u8) void {
    const k = @min(n.len, layout_name_buf.len);
    std.mem.copyForwards(u8, layout_name_buf[0..k], n[0..k]);
    layout_name = layout_name_buf[0..k];
}

/// A pane's state as a layout keeps it: hidden, pinned in, or auto-hide.
fn toLayoutMode(p: *const ghost_pane.Pane) layouts.Mode {
    if (p.chosen() == .hidden) return .hidden;
    return if (p.pinned) .pinned else .auto;
}

/// Sets the panes as layout `l` has them.
fn applyLayout(l: layouts.Layout) void {
    for (all_panes, l.panes) |p, set| {
        p.mode = if (set.mode == .hidden) .hidden else .auto;
        p.forced = null;
        p.view_hidden = null;
        p.pinned = set.mode == .pinned;
        p.active = p.pinned;
        p.hot = .{};
        if (set.size > 0) p.size = set.size;
        p.text_scale = set.text_scale;
    }
    tools_height = l.tools_height;
}

/// The panes as they are, as a layout (each pane's own mode, not one a
/// narrow window forced).
fn currentLayout() layouts.Layout {
    var l: layouts.Layout = .{ .panes = undefined, .tools_height = @round(tools_height) };
    for (all_panes, &l.panes) |p, *set| set.* = .{
        .mode = toLayoutMode(p),
        .size = if (p == &bottom_pane) 0 else @round(p.size),
        .text_scale = p.text_scale,
    };
    return l;
}

/// Writes layout `l` under `name` into `home`: every key (`all`), or only
/// those that differ from what the config already gives.
fn writeLayout(ps: *settings_file.Store, name: []const u8, l: layouts.Layout, home: anytype, all: bool) void {
    const was = layouts.read(ps, name);
    var kb: [160]u8 = undefined;
    for (std.enums.values(layouts.PaneId), l.panes, was.panes) |pid, set, old| {
        if (all or set.mode != old.mode) ps.put(layouts.key(&kb, name, pid, "mode"), .{ .string = @tagName(set.mode) }, home);
        // The column's width is the properties' to keep.
        if (pid != .@"expression-bar" and pid != .tools and (all or set.size != old.size)) ps.put(layouts.key(&kb, name, pid, "size"), .{ .integer = @intFromFloat(set.size) }, home);
        if (all or set.text_scale != old.text_scale) ps.put(layouts.key(&kb, name, pid, "text_scale"), .{ .float = roundTo(set.text_scale, 100) }, home);
    }
    if (all or l.tools_height != was.tools_height) ps.put(layouts.key(&kb, name, .tools, "height"), .{ .integer = @intFromFloat(l.tools_height) }, home);
}

/// The names of the layouts there are: the built-ins, then the config's.
pub fn layoutNames() []const []const u8 {
    const a = dvui.currentWindow().arena();
    const ps = &(prefs_store orelse return &.{});
    const keys = ps.keys(a) catch return &.{};
    return layouts.names(a, keys) catch &.{};
}

/// Puts layout `name` in use, as the config has it.
pub fn useLayout(name: []const u8) void {
    const ps = &(prefs_store orelse return);
    setLayoutName(name);
    applyLayout(layouts.read(ps, layout_name));
    doc.state.status = "";
    dvui.refresh(null, @src(), null);
}

/// `panes.layout-next`: the next layout in the list.
fn nextLayout() void {
    const ns = layoutNames();
    if (ns.len == 0) return;
    var i: usize = 0;
    for (ns, 0..) |n, k| {
        if (std.mem.eql(u8, n, layout_name)) i = k;
    }
    const name = ns[(i + 1) % ns.len];
    useLayout(name);
    tell(std.fmt.bufPrint(&layout_status, "Pane layout: {s}. ", .{name}) catch "");
}

var layout_status: [96]u8 = undefined;

/// Saves the panes as they are as layout `raw_name` (cleaned to a bare
/// key) in the shared settings, and puts it in use.
fn saveLayoutAs(raw_name: []const u8) void {
    const ps = &(prefs_store orelse return);
    var nb: [64]u8 = undefined;
    const name = layouts.cleanName(&nb, raw_name);
    if (!layouts.validName(name)) {
        tell("A layout's name needs letters or digits. ");
        return;
    }
    const now = currentLayout();
    writeLayout(ps, name, now, .shared, true);
    setLayoutName(name);
    applyLayout(layouts.read(ps, layout_name));
    if (ps.save(dvui.io)) |msg| doc.state.status = msg else {
        tell(std.fmt.bufPrint(&layout_status, "Saved the pane layout \"{s}\". ", .{layout_name}) catch "");
    }
}

/// Drops this machine's changes to the layout in use, back to the shared
/// settings' (or the built-in's) arrangement.
fn resetLayout() void {
    const ps = &(prefs_store orelse return);
    var kb: [80]u8 = undefined;
    _ = ps.dropLocal(layouts.prefix(&kb, layout_name));
    applyLayout(layouts.read(ps, layout_name));
    saved_prefs = currentPrefs();
    if (ps.save(dvui.io)) |msg| tell(msg);
    dvui.refresh(null, @src(), null);
}

/// GRAVEN_WASM: an extension's tabs to open once a part is.
var ext_open_pending = false;
/// GRAVEN_SETTINGS: the Settings section to open once the window is up.
var settings_pending: ?settings_view.Section = null;

/// Whether an extension space's viewport is open.
pub fn extensionOpen() bool {
    for (0..docviews.max_views) |k| if (vl.open[k] and vl.views[k].kind == .extension) return true;
    return false;
}

/// Tools › Wasm widgets: built-in extension `index`. One that makes
/// geometry (declared operations) places a new generated object on the
/// part's canvas and selects it: its parameters are in Properties (the
/// owner, 2026-12-06: the parameterised interface belongs in the
/// Properties pane of the view of the part it is made in). One that draws
/// its own widgets opens in an extension space's tab.
pub fn showExtension(index: usize) void {
    if (doc.open_parts.items.len == 0 or vl.isEmpty()) {
        tell("Open or make a part first. ");
        return;
    }
    if (wasm_widgets.makesGeometry(index)) return placeGenerated(index);
    var buf: [docviews.max_views]u8 = undefined;
    const target: u32 = @intCast(index);
    for (vl.viewsOf(doc.curPartId(), .extension, target, &buf)) |v| {
        vl.select(v);
        return;
    }
    const leaf = vl.leafOf(vl.active) orelse return;
    const nv = vl.addTab(vl.currentOf(leaf), .{ .kind = .extension, .target = target, .part = doc.curPartId() }) orelse {
        tell("No more viewports fit. ");
        return;
    };
    vl.select(nv);
}

/// A new generated object from extension `index`'s first operation, its
/// parameters at their defaults, placed on the canvas right of the others
/// (else at the view's centre) and chosen.
fn placeGenerated(index: usize) void {
    const op = wasm_widgets.operation(index, 0) orelse {
        tell("The extension could not be started: see the log. ");
        return;
    };
    const ci = doc.state.model.canvasIndex() orelse {
        tell("This part has no canvas to place it on. ");
        return;
    };
    wasm_widgets.resetParams(op);
    var buf: [2048]u8 = undefined;
    const args = wasm_widgets.currentArgs(&buf, index, 0) orelse return;
    var right: ?f64 = null;
    for (doc.state.model.spaces.items[ci].generated.items) |g| if (gen_objects.genCache(g)) |gc| {
        right = @max(right orelse -std.math.inf(f64), g.at.x + gc.box.x1);
    };
    const x = &wasm_widgets.exts[index];
    const id = act(.addGenerated, .{ ci, op.title, x.id, op.name, args, geom.Point{ .x = doc.state.view.cx, .y = doc.state.view.cy } }) catch {
        tell("It could not be placed. ");
        return;
    };
    if (right) |r| if (doc.state.model.generatedPtr(id)) |g| if (gen_objects.genCache(g.*)) |gc| {
        _ = doc.hist.join(&doc.state.model, .moveGenerated, .{ id, geom.Point{ .x = r + 10 - gc.box.x0, .y = 0 } }) catch {};
    };
    doc.state.context = .{ .generated = id };
    // The part's canvas brought forward, where it now stands.
    for (0..docviews.max_views) |k| if (vl.open[k] and vl.views[k].kind == .canvas and !vl.views[k].solid and vl.views[k].part == doc.curPartId() and viewSpace(@intCast(k)) == ci) {
        vl.select(@intCast(k));
        break;
    };
    dvui.refresh(null, @src(), null);
}

/// Extension space viewport `v`: an extension drawing its own widgets.
fn extensionView(v: u8) void {
    const saved_group = pushGroup("extension");
    defer popGroup(saved_group);
    const index = vl.views[v].target;
    var scroll = dvui.scrollArea(@src(), .{}, .{ .expand = .both, .id_extra = v, .background = true, .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) } });
    defer scroll.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .max_size_content = .{ .w = 560, .h = dvui.max_float_safe }, .padding = .{ .x = 24, .y = 18, .w = 24, .h = 18 } });
    defer body.deinit();
    // Which extension it shows is chosen from the ribbon's Extensions
    // key (its pull-down), not here (the owner, 2026-12-07).
    wasm_widgets.app = app_host;
    wasm_widgets.bodyOf(@intCast(index), tell, gen_objects.extMade, null);
}

/// Moves the chosen generated object the way an arrow points, by the
/// nudge step.
pub fn moveGeneratedKey(code: dvui.enums.Key) bool {
    const id = switch (doc.state.context) {
        .generated => |id| id,
        else => return false,
    };
    const g = doc.state.model.generatedPtr(id) orelse return false;
    const d: geom.Point = switch (code) {
        .up => .{ .x = 0, .y = canvas_events.nudge_mm },
        .down => .{ .x = 0, .y = -canvas_events.nudge_mm },
        .left => .{ .x = -canvas_events.nudge_mm, .y = 0 },
        .right => .{ .x = canvas_events.nudge_mm, .y = 0 },
        else => return false,
    };
    _ = actM(mergeKey(.{ "moveGeneratedKey", @backingInt(id) }), .moveGenerated, .{ id, geom.Point{ .x = g.at.x + d.x, .y = g.at.y + d.y } }) catch return false;
    return true;
}

pub fn optEql(a: ?f64, b: ?f64) bool {
    return if (a) |x| (if (b) |y| x == y else false) else b == null;
}

pub fn dropGenCache(id: ObjectId) void {
    if (gen_objects.gen_cache.getPtr(id)) |gc| {
        if (gc.solid) |s| occt3d.freeSolid(s);
        gc.arena.deinit();
        _ = gen_objects.gen_cache.remove(id);
    }
}

pub const KeptPiece = struct { solid: *occt3d.Solid, colour: layout.model.FabColour };

/// The last key worked out per space, at a revision of the model.
pub var space_keys: [8]struct { si: usize = std.math.maxInt(usize), rev: u64 = 0, key: u64 = 0 } = @splat(.{});

/// Space `space`'s generated objects, seen from above where they stand;
/// the chosen one marked.
pub fn drawGenerated(area: dvui.Rect.Physical, space: usize) void {
    for (doc.state.model.spaces.items[space].generated.items) |g| {
        const gc = gen_objects.genCache(g) orelse continue;
        manufacture_view.drawMeshTop(area, gc.top, g.at, 0, gc.colour.color);
        const sel = switch (doc.state.context) {
            .generated => |id| id == g.id,
            else => false,
        };
        if (sel) canvas_tracks.marchingBox(area, gen_objects.genBox(g, gc), colors.select, 2 * dvui.windowNaturalScale());
    }
}

/// View › Pane layout › Save layout as… is asking for a name.
var layout_prompt = false;
var layout_prompt_new = false;

fn layoutPrompt() void {
    const saved_group = pushGroup("dialog.layout");
    defer popGroup(saved_group);
    const c = region_rect;
    if (c.w <= 0 or c.h <= 0) return;
    const w: f32 = 420;
    const h: f32 = 170;
    var r: dvui.Rect = .{ .x = c.x + (c.w - w) / 2, .y = c.y + (c.h - h) / 2, .w = w, .h = h };
    var fw = dvui.floatingWindow(@src(), .{ .rect = &r, .resize = .none }, overlayOptions(16).override(.{ .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) } }));
    defer fw.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(12) });
    defer body.deinit();
    dvui.labelNoFmt(@src(), "Save the pane layout as", .{}, .{ .font = dvui.Font.theme(.heading) });
    var go = false;
    var cancel = false;
    for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("dialog")) orelse continue;
        switch (inv.action) {
            kact("dialog.confirm") => go = true,
            kact("dialog.cancel") => cancel = true,
            else => continue,
        }
        e.handle(@src(), fw.data());
    }
    var name: []const u8 = "";
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        defer row.deinit();
        propName("Name");
        var te = dvui.textEntry(@src(), .{ .text_initial = layout_name }, .{ .expand = .horizontal });
        defer te.deinit();
        if (layout_prompt_new) {
            dvui.focusSubwindow(fw.data().id, null);
            dvui.focusWidget(te.data().id, fw.data().id, null);
            layout_prompt_new = false;
        }
        if (te.enter_pressed) go = true;
        name = dvui.currentWindow().arena().dupe(u8, te.textGet()) catch "";
    }
    dvui.labelNoFmt(@src(), "Kept in the shared settings; letters, digits, - and _.", .{}, .{ .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.6) } });
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 8 } });
        defer row.deinit();
        keyButton(@src(), "cancel", 0, .{});
        keyButton(@src(), "save", 0, .{ .style = .highlight });
        // Its buttons as Enter and Esc: the answer pressed.
        if (dialogAnswered(kact("dialog.confirm"))) go = true;
        if (dialogAnswered(kact("dialog.cancel"))) cancel = true;
    }
    if (cancel) {
        layout_prompt = false;
        dvui.refresh(null, @src(), null);
        return;
    }
    if (!go) return;
    layout_prompt = false;
    saveLayoutAs(name);
    dvui.refresh(null, @src(), null);
}

/// Text › New flow is asking for the new flow's entry style.
var new_flow_prompt = false;
var new_flow_markup: layout.model.Markup = .latex;

/// A new first-order flow written in entry style `markup`, chosen and
/// opened in its workspace to be written.
fn makeFlow(markup: layout.model.Markup) void {
    var nb: [32]u8 = undefined;
    const name = doc.state.model.freshName(&nb, .flows, "Flow");
    if (act(.addFlow, .{name})) |id| {
        doc.state.context = .{ .flow = id };
        // Its entry style, in the same step: fixed from here on.
        if (markup != .latex) doc.hist.join(&doc.state.model, .setFlowMarkup, .{ id, markup }) catch {};
        flow_view.view.open_flow_pending = id;
        dvui.refresh(null, @src(), null);
    } else |_| tell("The flow was not made. ");
}

fn newFlowPrompt() void {
    const saved_group = pushGroup("dialog.new-flow");
    defer popGroup(saved_group);
    const c = region_rect;
    if (c.w <= 0 or c.h <= 0) return;
    const w: f32 = 440;
    const h: f32 = 190;
    var r: dvui.Rect = .{ .x = c.x + (c.w - w) / 2, .y = c.y + (c.h - h) / 2, .w = w, .h = h };
    var fw = dvui.floatingWindow(@src(), .{ .rect = &r, .resize = .none }, overlayOptions(16).override(.{ .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) } }));
    defer fw.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .padding = .all(12) });
    defer body.deinit();
    dvui.labelNoFmt(@src(), "New flow", .{}, .{ .font = dvui.Font.theme(.heading) });
    var go = false;
    var cancel = false;
    for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("dialog")) orelse continue;
        switch (inv.action) {
            kact("dialog.confirm") => go = true,
            kact("dialog.cancel") => cancel = true,
            else => continue,
        }
        e.handle(@src(), fw.data());
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        defer row.deinit();
        propName(asElement("dialog.new-flow.entry-style"));
        if (flow_view.props.markupChoice(@src(), new_flow_markup, 0)) |k| new_flow_markup = k;
    }
    dvui.labelNoFmt(@src(), "How its text is written. It stays with the flow once written.", .{}, .{ .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.6) } });
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 1, .margin = .{ .y = 8 } });
        defer row.deinit();
        keyButton(@src(), "cancel", 0, .{});
        keyButton(@src(), "make", 0, .{ .style = .highlight });
        if (dialogAnswered(kact("dialog.confirm"))) go = true;
        if (dialogAnswered(kact("dialog.cancel"))) cancel = true;
    }
    if (cancel) {
        new_flow_prompt = false;
        dvui.refresh(null, @src(), null);
        return;
    }
    if (!go) return;
    new_flow_prompt = false;
    makeFlow(new_flow_markup);
}

/// Where the body (all below the title bar) is, device pixels: its corners
/// are the hot corners.
var body_px: dvui.Rect.Physical = .{};

pub const Corner = enum { top_left, top_right, bottom_left, bottom_right };

/// What each hot corner does: an action, by name in the config
/// (`[panes.hot_corners]`, `bottom_right = "panes.toggle-auto"`), or
/// nothing. Bottom right shows or hides the auto-hide panes by default.
var corner_actions: [4]?keymap.ActionId = .{ null, null, null, kact("panes.toggle-auto") };
var corner_state: [4]struct { since: ?i128 = null, fired: bool = false } = @splat(.{});

/// How long the pointer must rest in a corner, ns.
const corner_delay_ns: i128 = 300 * std.time.ns_per_ms;

/// Hot corners, once a frame: the pointer resting in a corner of the body
/// (a tab's width square) runs that corner's action, once until it leaves.
fn hotCorners(timer_id: dvui.Id) void {
    if (canvas_prompt or body_px.w <= 0) return;
    const now = dvui.frameTimeNS();
    const m = dvui.currentWindow().mouse_pt;
    const t: f32 = tab_size * dvui.windowNaturalScale();
    const b = body_px;
    const squares = [4]dvui.Rect.Physical{
        .{ .x = b.x, .y = b.y, .w = t, .h = t },
        .{ .x = b.x + b.w - t, .y = b.y, .w = t, .h = t },
        .{ .x = b.x, .y = b.y + b.h - t, .w = t, .h = t },
        .{ .x = b.x + b.w - t, .y = b.y + b.h - t, .w = t, .h = t },
    };
    for (squares, &corner_state, corner_actions) |square, *st, act_id| {
        const a = act_id orelse continue;
        if (!square.contains(m)) {
            st.* = .{};
            continue;
        }
        if (st.fired) continue;
        const since = st.since orelse now;
        st.since = since;
        if (now - since >= corner_delay_ns) {
            st.fired = true;
            _ = runAction(.{ .action = a, .arg = 0 });
        } else {
            const us: i32 = @intCast(@divTrunc(since + corner_delay_ns - now, 1000) + 1);
            dvui.timer(timer_id, us);
        }
    }
}

/// `panes.toggle-auto`: brings every auto-hide pane in (and keeps it in,
/// as a click on its tab would), or, when all are in, lets them all go.
fn toggleAutoPanes() void {
    var any_out = false;
    for (all_panes) |p| if (p.mode == .auto and !p.active) {
        any_out = true;
    };
    for (all_panes) |p| {
        if (p.mode != .auto) continue;
        p.hot.clicked();
        if (any_out) p.active = true else ghost_pane.deactivate(p);
    }
    dvui.refresh(null, @src(), null);
}

/// The strips along the window's edges that hold the panes' tabs, logical
/// pixels.
const tab_size = 18;

/// The panes' sizes as Graven first opens (a layout sets them: see
/// layouts.zig).
const default_tree_width = 240;
const default_properties_width = 320;
/// The bottom area: the expression line above the status line, at the
/// interface's own text size (scaled with the bar's text).
const expression_line_height = 38;
const status_line_height = 32;
const default_status_height = expression_line_height + status_line_height;
/// The log pane's height as Graven first opens, logical pixels.
const default_log_height = 200;
/// Between the bottom bar's tab and the log's.
const log_tab_gap = 4;

/// The log pane's width over a region `w` wide: a share of it, within
/// bounds.
fn logWidth(w: f32) f32 {
    return @max(0, @min(w, std.math.clamp(w * 0.42, 360, 760)));
}

/// Where the log lies across region `c` (only `x` and `w` are its): at
/// the right, clear of the side panes pinned in, so they never cover it.
fn logRect(c: dvui.Rect) dvui.Rect {
    const g: f32 = overlay_gap;
    const right = c.x + c.w - (if (props_pane.pinned and props_pane.drawn()) props_pane.size + g else 0);
    const left = c.x + (if ((tree_pane.pinned or tree_pane.held) and tree_pane.drawn()) tree_pane.size + g else 0);
    const w = @max(120, @min(logWidth(c.w), right - left));
    return .{ .x = right - w, .y = c.y, .w = w, .h = c.h };
}

fn expressionHeight() f32 {
    return @round(expression_line_height * bottom_pane.text_scale);
}

fn statusHeight() f32 {
    return @round(default_status_height * bottom_pane.text_scale);
}
/// Space between the key palette and the panes beside it.
const overlay_gap = 6;
/// How opaque an overlay's background is.
const overlay_alpha = 0.84;

/// The views' whole region below the top tabs (logical): what the ghost
/// panes lie over and prompts centre on, whatever the splits.
pub var region_rect: dvui.Rect = .{};

/// A side edge's strip, holding its pane's tab as tall as the pane.
fn sideStrip(p: *ghost_pane.Pane, h: f32, id: usize) void {
    var strip = dvui.box(@src(), .{ .dir = .vertical }, .{
        .id_extra = id,
        .min_size_content = .{ .w = tab_size },
        .max_size_content = .width(tab_size),
        .expand = .vertical,
        .background = true,
        .color_fill = .{ .color = colors.titlebar },
    });
    defer strip.deinit();
    barEnd(strip.data());
    applyTab(p, ghost_pane.tab(p, .{ .x = 0, .y = tab_strip_h, .w = tab_size, .h = @max(0, h - tab_strip_h) }, id));
}

/// The tab bar runs the window's width: what lies beside the views (the
/// edges' strips, docked panes) starts below it, the bar's colour and its
/// bottom line drawn across their tops.
fn barEnd(wd: *dvui.WidgetData) void {
    const r = wd.borderRectScale();
    const s = r.s;
    const bar: dvui.Rect.Physical = .{ .x = r.r.x, .y = r.r.y, .w = r.r.w, .h = tab_strip_h * s };
    bar.fill(.{}, .{ .color = .{ .color = colors.titlebar } });
    (dvui.Rect.Physical{ .x = r.r.x, .y = r.r.y + (tab_strip_h - 1) * s, .w = r.r.w, .h = s }).fill(.{}, .{ .color = .{ .color = colors.edge.opacity(0.4) } });
}

/// Whether the right edge's column is laid out beside the canvas: either of
/// its panes is docked.
/// The tool palette's height for a right edge `h` tall, kept so both panes
/// keep some room.
fn toolsHeight(h: f32) f32 {
    return std.math.clamp(tools_height, min_pane_height, @max(min_pane_height, h - split_grip - min_pane_height));
}

/// The right edge's strip: the properties pane's tab. (The Tools pane is
/// retired, 2026-11-22: its tools are the ribbon's, its palettes its drop
/// panels.)
fn rightStrip(h: f32) void {
    var strip = dvui.box(@src(), .{ .dir = .vertical }, .{
        .min_size_content = .{ .w = tab_size },
        .max_size_content = .width(tab_size),
        .expand = .vertical,
        .background = true,
        .color_fill = .{ .color = colors.titlebar },
    });
    defer strip.deinit();
    barEnd(strip.data());
    const bh: f32 = tab_strip_h;
    applyTab(&props_pane, ghost_pane.tab(&props_pane, .{ .x = 0, .y = bh, .w = tab_size, .h = @max(0, h - bh) }, 4));
}

/// The grip between the right edge's tabs: dragged, it moves where the
/// tool palette ends and the properties begin.
fn splitGrip(strip: *dvui.WidgetData, at: f32) void {
    var grip = dvui.box(@src(), .{}, .{
        .rect = .{ .x = 0, .y = at, .w = tab_size, .h = split_grip },
        .background = true,
        .color_fill = .{ .color = colors.titlebar },
    });
    defer grip.deinit();
    const r = grip.data().contentRectScale().r;
    const ns = dvui.windowNaturalScale();
    // Three dots, to say it can be gripped.
    const mid: dvui.Point.Physical = .{ .x = r.x + r.w / 2, .y = r.y + r.h / 2 };
    for ([_]f32{ -4, 0, 4 }) |dx| {
        const d: dvui.Rect.Physical = .{ .x = mid.x + dx * ns - ns, .y = mid.y - ns, .w = 2 * ns, .h = 2 * ns };
        d.fill(.square, .{ .color = .{ .color = colors.panel_edge } });
    }
    const top = strip.contentRectScale().r.y;
    split_dragging = dvui.captured(grip.data().id);
    for (dvui.events()) |*e| {
        if (!dvui.eventMatchSimple(e, grip.data())) continue;
        if (e.evt != .mouse) continue;
        const me = e.evt.mouse;
        switch (me.action) {
            .press => if (me.button.pointer()) {
                e.handle(@src(), grip.data());
                dvui.captureMouse(grip.data(), e.num);
                dvui.dragPreStart(me.button, me.p, .{ .cursor = .arrow_n_s });
            },
            .release => if (dvui.captured(grip.data().id)) {
                e.handle(@src(), grip.data());
                dvui.captureMouse(null, e.num);
                dvui.dragEnd(me.button);
                split_dragging = false;
            },
            .motion => if (dvui.captured(grip.data().id)) {
                e.handle(@src(), grip.data());
                tools_height = (me.p.y - top) / ns - split_grip / 2;
                dvui.refresh(null, @src(), grip.data().id);
            },
            .position => dvui.cursorSet(.arrow_n_s),
            else => {},
        }
    }
}

/// What a tab asked for, done; the canvas takes the keyboard back from a
/// pane that stops taking events.
pub fn applyTab(p: *ghost_pane.Pane, r: ghost_pane.TabResult) void {
    if (r == .none) return;
    const had = p.interactive();
    ghost_pane.apply(&all_panes, p, r);
    if (had and !p.interactive()) if (flow_view.caret.canvas_id) |id| dvui.focusWidget(id, null, null);
    dvui.refresh(null, @src(), null);
}

/// How much of each canvas edge pinned panes cover, logical pixels, so
/// fitting a view keeps its subject clear of them.
pub fn overlayInsets() struct { left: f32, right: f32, bottom: f32 } {
    // The side panes pinned in take their width out of the central area
    // (`sideInsets`), so only the bottom ones lie over the views.
    return .{
        .left = 0,
        .right = 0,
        .bottom = (if (bottom_pane.pinned and bottom_pane.mode == .auto) statusHeight() + overlay_gap else 0) + (if (log_pane.pinned and log_pane.mode == .auto) log_pane.size + overlay_gap else 0),
    };
}

pub fn overlayOptions(id: usize) dvui.Options {
    return .{
        .id_extra = id,
        .background = true,
        .color_fill = .{ .color = dvui.themeGet().color(.window, .fill).opacity(overlay_alpha) },
        .border = .all(1),
        .color_border = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.12) },
        .corners = .all(8),
        .box_shadow = null,
    };
}

/// A pane mode by name, as a layout keeps it ("ghost" and "docked", gone,
/// are auto-hide and pinned).
fn modeByName(name: []const u8) ?layouts.Mode {
    return layouts.Mode.parse(name);
}

/// The panes over the canvas, attached to its edges, then the key
/// palette and any prompt.
/// The prompts the start screen can show: opening a file (and what it
/// asks), recovered work, a file changed elsewhere.
fn startPrompts() void {
    if (file_prompt) |kind| filePrompt(kind);
    if (leave_prompt) |p| leavePrompt(p);
    if (no_project_part != null and file_prompt == null) noProjectPrompt();
    if (recovery != null) recoveryPrompt();
    if (pending_transfer != null) pendingPrompt();
    if (contention != null) contentionPrompt();
    if (read_only_notice > 0 and recovery == null and contention == null) readOnlyPrompt() else if (canvas_images.image_problems.items.len > 0 and recovery == null and contention == null) canvas_images.imageProblemsPrompt();
}

fn overlays() !void {
    for (all_panes) |p| {
        if (!p.drawn()) {
            p.rect_px = .{};
            p.sub_id = null;
        }
    }
    const c = region_rect;
    if (c.w <= 0 or c.h <= 0) return;
    const g: f32 = overlay_gap;
    // The side panes stop above the bottom bar while it is in.
    const bottom: f32 = if (bottom_pane.drawn()) statusHeight() else 0;
    if (tree_pane.drawn()) {
        var o = ghost_pane.begin(&tree_pane, tree_pane.slid(.{ .x = c.x, .y = c.y, .w = tree_pane.size, .h = @max(60, c.h - bottom) }), 1);
        defer o.end();
        browser_pane.browserModes();
        if (inspector.open and !canvas_prompt) inspector.tree(title_bar.inspectorHost(), doc.state.gpa) else browser_pane.treeContent();
    }
    {
        // The right edge's pane, over the canvas's right side.
        const x = c.x + c.w - props_pane.size;
        const h = @max(2 * min_pane_height, c.h - bottom);
        if (props_pane.drawn()) {
            var o = ghost_pane.begin(&props_pane, props_pane.slid(.{ .x = x, .y = c.y, .w = props_pane.size, .h = h }), 4);
            defer o.end();
            if (inspector.open and !canvas_prompt) inspector.details(title_bar.inspectorHost(), doc.state.gpa) else try propertiesBody();
        }
    }
    if (bottom_pane.drawn()) {
        var o = ghost_pane.begin(&bottom_pane, bottom_pane.slid(.{ .x = c.x, .y = c.y + c.h - statusHeight(), .w = c.w, .h = statusHeight() }), 3);
        defer o.end();
        try bottomContent();
    }
    if (log_pane.drawn()) {
        // At the right, above the bar while it is in (the bar's pinned
        // place, so it does not jump as the bar slides).
        const lr = logRect(c);
        const h = @min(log_pane.size, @max(60, c.h - bottom - g));
        var o = ghost_pane.begin(&log_pane, log_pane.slid(.{ .x = lr.x, .y = c.y + c.h - bottom - h, .w = lr.w, .h = h }), 5);
        defer o.end();
        logContent();
    }
    if (export_prompt) exportPrompt();
    if (layout_prompt) layoutPrompt();
    if (new_flow_prompt) newFlowPrompt();
    if (ext_open_pending and doc.open_parts.items.len > 0 and !doc.state.model.isEmptyPart()) {
        ext_open_pending = false;
        showExtension(wasm_widgets.chosen);
        // GRAVEN_PROJECT=1: a sketch projected into the placed object.
        if (platform.env("GRAVEN_PROJECT")) |v| if (v.len > 0 and !std.mem.eql(u8, v, "0")) samples.projectionSample(v);
    }
    if (settings_pending) |sec| if (env_sheet_frames >= 5) {
        settings_pending = null;
        settings_view.show(sec, false);
    };
    if (canvas_images.image_prompt) canvas_images.imagePrompt();
    if (file_prompt) |kind| filePrompt(kind);
    if (doc.constrain_prompt != null) canvas_pointer.constrainPromptWindow();
    if (leave_prompt) |p| leavePrompt(p);
    if (no_project_part != null and file_prompt == null) noProjectPrompt();
    if (recovery != null) recoveryPrompt();
    if (pending_transfer != null) pendingPrompt();
    if (contention != null) contentionPrompt();
    if (read_only_notice > 0 and recovery == null and contention == null) readOnlyPrompt() else if (canvas_images.image_problems.items.len > 0 and recovery == null and contention == null) canvas_images.imageProblemsPrompt();
    if (problem_menu != null and problem_menu_frame != dvui.frameTimeNS()) problemMenu();
}

/// The bottom area: the expression line, then the status line.
fn bottomContent() !void {
    {
        var line = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .min_size_content = .{ .h = expressionHeight() - 2 } });
        defer line.deinit();
        try expressionLine();
    }
    _ = dvui.separator(@src(), .{ .expand = .horizontal });
    var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer bar.deinit();
    statusContent();
}

// The expression line -----------------------------------------------------
//
// Shows and edits the selected label's markup as typed. Whatever is typed
// is stored, valid or not; the canvas draws it from glyphic's lenient
// parse (placeholders for what is still to come, unfinished commands
// faint), and the first problem shows at the line's end. Braces pair as in
// a code editor, so partial input stays renderable.

/// What the expression line edits.
pub const ExprTarget = union(enum) {
    /// A tile's content in one of its prototype's tracks, as text (a
    /// newline for each hard break).
    tile_track: struct { tile: TileId, track: layout.model.ObjectId },
    /// A run of markup (text, an equation) in a track's flow.
    run: struct { parent: Parent, region: usize, item: usize },

    pub fn content(t: ExprTarget) []const u8 {
        return switch (t) {
            .tile_track => |tt| doc.state.model.tileTrackText(dvui.currentWindow().arena(), tt.tile, tt.track) catch "",
            .run => |r| doc.state.model.flowItems(r.parent, r.region)[r.item].what.run.content,
        };
    }

    pub fn store(t: ExprTarget, text: []const u8) !void {
        switch (t) {
            .tile_track => |tt| try setSlotText(mergeKey(.{ "tile track", tt.tile, tt.track }), tt.tile, tt.track, text),
            .run => |r| try actM(mergeKey(.{ "run", r.parent, r.region, r.item }), .setRunContent, .{ r.parent, r.region, r.item, text }),
        }
    }

    /// Whether it is all math (an equation run), rather than a legend.
    pub fn isMath(t: ExprTarget) bool {
        return switch (t) {
            .tile_track => false,
            .run => |r| doc.state.model.flowItems(r.parent, r.region)[r.item].what.run.equation,
        };
    }

    /// Whether its text is plain (a Native or None flow's run, not an
    /// equation): no braces paired, no commands completed.
    pub fn isPlain(t: ExprTarget) bool {
        return switch (t) {
            .tile_track => false,
            .run => |r| !t.isMath() and doc.state.model.markupOf(r.parent, r.region).isPlain(),
        };
    }

    pub fn key(t: ExprTarget) u64 {
        var h: std.hash.Wyhash = .init(7);
        std.hash.autoHash(&h, t);
        return h.final();
    }
};

pub fn exprTarget() ?ExprTarget {
    // In a sheet view: the selected cell, through its key's slot.
    if (activeKind() == .sheet) return sheet_view.sheetCellTarget();
    if (doc.canvas_eq) |q| if (eq_edit.eqContent(q) != null) return q.target;
    if (eq_edit.equationEdited()) |e| return .{ .run = .{ .parent = e.parent, .region = e.region, .item = e.item } };
    return switch (doc.state.context) {
        .tile => |id| if (exprTrackOf(id)) |tr| .{ .tile_track = .{ .tile = id, .track = tr } } else null,
        .region => if (flow_view.runAtCursor()) |r| .{ .run = .{ .parent = r.parent, .region = r.region, .item = r.item } } else null,
        else => null,
    };
}

pub fn exprTrackOf(id: TileId) ?layout.model.ObjectId {
    const tracks = doc.state.model.prototypeOf(id).tracks;
    if (tracks.len == 0) return null;
    for (tracks) |tt| if (tt.id == doc.expr_track) return tt.id;
    for (tracks) |tt| if (doc.state.model.tileFlow(id, tt.id)) |f| if (f.items.items.len > 0) return tt.id;
    return tracks[0].id;
}

/// The line's text before this frame's edits, for the pairing rules.
var expr_prev: std.ArrayList(u8) = .empty;
var expr_prev_key: u64 = 0;

/// Command completion: the list shown while a command is being typed, the
/// highlighted entry, and a pending acceptance or dismissal.
var expr_entry_id: ?dvui.Id = null;
var comp: std.ArrayList(glyphic.symbols.Completion) = .empty;
var comp_index: usize = 0;
var comp_accept: ?usize = null;
/// The cursor position at which Esc dismissed the list, until it moves.
var comp_dismissed_at: ?usize = null;
const comp_max = 8;

/// Where the expression line's cursor last was, for the inspector, which
/// keeps showing the object there after the line loses focus.
pub var expr_inspect: ?struct { key: u64, offset: usize } = null;

/// While the expression line has focus: what it edits and where its cursor
/// is, so the canvas draws the cursor in the rendered label too.
pub var expr_caret: ?struct { target: ExprTarget, offset: usize } = null;

/// The command name being typed just before the cursor: the backslash's
/// offset and the letters after it.
fn partialCommand(text: []const u8, cur: usize) ?struct { at: usize, prefix: []const u8 } {
    var i = @min(cur, text.len);
    while (i > 0 and std.ascii.isAlphabetic(text[i - 1])) i -= 1;
    if (i == 0 or text[i - 1] != '\\') return null;
    // An escaped backslash (\\) is a line break, not a command.
    if (i >= 2 and text[i - 2] == '\\') return null;
    return .{ .at = i - 1, .prefix = text[i..@min(cur, text.len)] };
}

/// Replaces the partial command before the cursor with a completion, and
/// leaves the cursor inside its first argument, or after it.
fn acceptCompletion(te: *dvui.TextEntryWidget, c: glyphic.symbols.Completion) void {
    const cur = te.textLayout.selection.cursor;
    const part = partialCommand(te.textGet(), cur) orelse return;
    setCursor(te, part.at + 1);
    te.textLayout.selection.end = cur;
    var buf: [96]u8 = undefined;
    const insert = std.fmt.bufPrint(&buf, "{s}{s}", .{ c.name, c.args }) catch return;
    te.textTyped(insert, false);
    const after_name = part.at + 1 + c.name.len;
    setCursor(te, if (c.args.len > 0) after_name + 1 else after_name);
}

fn expressionLine() !void {
    const muted: dvui.Options = .{ .gravity_y = 0.5, .padding = .{ .x = 8, .w = 6 }, .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.65) } };
    dvui.labelNoFmt(@src(), "Expression", .{}, muted);
    const target = exprTarget() orelse {
        dvui.labelNoFmt(@src(), "Select a tile or put the cursor in a flow to edit its expression.", .{}, muted.override(.{ .expand = .horizontal, .font = dvui.Font.theme(.body).withStyle(.italic) }));
        return;
    };
    const key = target.key();
    const content = target.content();
    if (key != expr_prev_key) {
        expr_prev.clearRetainingCapacity();
        try expr_prev.appendSlice(doc.state.gpa, content);
        expr_prev_key = key;
    }

    // While the completion list shows, its keys are taken before the entry
    // sees them: Up and Down move, Tab or Enter accepts, Esc dismisses.
    const was_focused = expr_entry_id != null and expr_entry_id.? == dvui.focusedWidgetId();
    if (was_focused and comp.items.len > 0) for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("expression-line.completion")) orelse continue;
        switch (inv.action) {
            kact("expression-line.completion.previous") => comp_index = if (comp_index == 0) comp.items.len - 1 else comp_index - 1,
            kact("expression-line.completion.next") => comp_index = (comp_index + 1) % comp.items.len,
            kact("expression-line.completion.accept") => comp_accept = comp_index,
            kact("expression-line.completion.dismiss") => comp_dismissed_at = std.math.maxInt(usize),
            else => continue,
        }
        e.handle(@src(), dvui.currentWindow().data());
    };

    // In a run of a track's flow, Enter or Esc ends the run, and Ctrl+\
    // ends equation mode: the keyboard goes back to the canvas and its
    // flow cursor (after the equation), where Enter is a hard break.
    var back_to_flow = false;
    if (was_focused and target == .run) for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("expression-line.run")) orelse continue;
        if (inv.action != kact("expression-line.run.leave")) continue;
        e.handle(@src(), dvui.currentWindow().data());
        back_to_flow = true;
    };
    if (back_to_flow) {
        eq_edit.leaveEquation(true);
        if (flow_view.caret.canvas_id) |id| dvui.focusWidget(id, null, null);
        dvui.refresh(null, @src(), null);
        return;
    }

    // Otherwise Tab moves to the next stop (Shift+Tab the one before), in
    // the expression's field order, taken before the entry sees it, as the
    // entry would move focus.
    var next_slot: ?bool = null;
    if (was_focused) for (dvui.events()) |*e| {
        const inv = keymap.match1(e, kmode("expression-line")) orelse continue;
        if (inv.action == kact("expression-line.tab")) {
            e.handle(@src(), dvui.currentWindow().data());
            next_slot = inv.arg == 1;
        }
    };
    var te = dvui.textEntry(@src(), .{ .text_initial = content }, .{
        .expand = .horizontal,
        .gravity_y = 0.5,
        .font = .theme(.mono),
        .id_extra = @truncate(key),
    });
    // A run just put in a track takes the keyboard at once.
    if (eq_edit.focus_expression) {
        eq_edit.focus_expression = false;
        // Its window first: the palette over the canvas may hold the
        // keyboard.
        dvui.focusSubwindow(null, null);
        dvui.focusWidget(te.data().id, null, null);
        // The new run takes the place in the flow of the item the cursor
        // was before, so the line may still hold that item's text: it
        // starts from the new run's own.
        if (!std.mem.eql(u8, te.textGet(), content)) te.textSet(content, false);
        expr_prev.clearRetainingCapacity();
        try expr_prev.appendSlice(doc.state.gpa, content);
        if (eq_edit.focus_expression_at) |at| setCursor(te, @min(at, te.textGet().len));
        eq_edit.focus_expression_at = null;
    }
    const focused = te.data().id == dvui.focusedWidgetId();
    // Equation mode ends when the keyboard goes elsewhere (a click on the
    // canvas, another field).
    if (doc.equation_edit) |*eq| {
        if (focused) eq.shown = true else if (eq.shown) {
            te.deinit();
            eq_edit.leaveEquation(false);
            return;
        }
    }
    if (next_slot) |back| nextSlot(te, target.isMath(), back);
    // Kept in step with edits made elsewhere (the Text property).
    if (!focused and !std.mem.eql(u8, te.textGet(), content)) te.textSet(content, false);
    expr_entry_id = te.data().id;
    const plain_text = target.isPlain();
    if (!plain_text and te.text_changed and !std.mem.eql(u8, te.textGet(), expr_prev.items)) pairBraces(te, expr_prev.items);
    if (comp_accept) |i| {
        if (i < comp.items.len) acceptCompletion(te, comp.items[i]);
        comp_accept = null;
    }
    // The list for the command being typed, unless dismissed here.
    const cursor = te.textLayout.selection.cursor;
    if (comp_dismissed_at) |d| {
        if (d == std.math.maxInt(usize)) comp_dismissed_at = cursor else if (d != cursor) comp_dismissed_at = null;
    }
    comp.clearRetainingCapacity();
    if (focused and !plain_text and comp_dismissed_at == null) if (partialCommand(te.textGet(), cursor)) |part| {
        try glyphic.symbols.completions(doc.state.gpa, part.prefix, &comp);
        if (comp.items.len > comp_max) comp.shrinkRetainingCapacity(comp_max);
        // Nothing to offer once the name is complete and alone.
        if (comp.items.len == 1 and std.mem.eql(u8, comp.items[0].name, part.prefix)) comp.clearRetainingCapacity();
    };
    if (comp_index >= comp.items.len) comp_index = 0;
    const entry_rect = te.data().borderRectScale().r;
    // The canvas caret follows; redraw when it moves.
    const caret: @TypeOf(expr_caret) = if (focused) .{ .target = target, .offset = te.textLayout.selection.cursor } else null;
    if (!std.meta.eql(caret, expr_caret)) dvui.refresh(null, @src(), null);
    expr_caret = caret;
    if (caret) |c| expr_inspect = .{ .key = c.target.key(), .offset = c.offset };
    const text = te.textGet();
    const changed = !std.mem.eql(u8, text, content);
    if (changed) try target.store(text);
    expr_prev.clearRetainingCapacity();
    try expr_prev.appendSlice(doc.state.gpa, text);
    te.deinit();

    if (comp.items.len > 0) completionList(entry_rect);

    // The first problem, if any, at the line's end.
    if (firstSyntaxProblem(target)) |d| {
        var buf: [96]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, "{s} (at {d})", .{ d.kind.message(), d.offset }) catch "";
        dvui.labelNoFmt(@src(), msg, .{}, .{ .gravity_y = 0.5, .padding = .{ .x = 8, .w = 8 }, .color_text = .{ .color = colors.overflow } });
    }
}

/// The completion list, floating just above the expression line.
fn completionList(entry: dvui.Rect.Physical) void {
    const ns = dvui.windowNaturalScale();
    const font = dvui.Font.theme(.mono);
    const row_pad: f32 = 3;
    const row_h: f32 = font.textHeight() + 2 * row_pad;
    const h = row_h * @as(f32, @floatFromInt(comp.items.len)) + 10;
    var fw: dvui.FloatingWidget = undefined;
    fw.init(@src(), .{}, .{
        .rect = .{ .x = entry.x / ns + 8, .y = entry.y / ns - h - 4, .w = 360, .h = h },
        .background = true,
        .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) },
        .border = .all(1),
        .corners = .all(6),
        .padding = .all(4),
    });
    defer fw.deinit();
    for (comp.items, 0..) |c, i| {
        var buf: [96]u8 = undefined;
        var cp_buf: [4]u8 = undefined;
        // The character with its code point: the interface font may lack it.
        var code_buf: [16]u8 = undefined;
        const glyph = if (c.cp) |cp| cp_buf[0 .. std.unicode.utf8Encode(cp, &cp_buf) catch 0] else "";
        const code = if (c.cp) |cp| std.fmt.bufPrint(&code_buf, "  U+{X:0>4}", .{cp}) catch "" else "";
        const line = std.fmt.bufPrint(&buf, "\\{s}{s}    {s}{s}{s}", .{ c.name, c.args, glyph, code, c.note }) catch c.name;
        const selected = i == comp_index;
        if (dvui.labelClick(@src(), "{s}", .{line}, .{}, .{
            .id_extra = i,
            .expand = .horizontal,
            .font = font,
            .padding = .{ .x = 6, .w = 6, .y = row_pad, .h = row_pad },
            .background = selected,
            .color_fill = if (selected) .{ .color = dvui.themeGet().focus.opacity(0.3) } else null,
        })) {
            comp_index = i;
            comp_accept = i;
        }
    }
}

fn firstSyntaxProblem(target: ExprTarget) ?layout.render.Syntax {
    for (doc.state.solved.items, 0..) |*p, pk| for (p.issues) |i| {
        const pi = doc.state.model.parentAt(pk);
        if (i.kind != .markup_error) continue;
        const hit = switch (target) {
            .tile_track => |tt| i.tile == tt.tile and i.slot != null and if (doc.state.model.tileTrackIndex(tt.tile, tt.track)) |k| i.slot.? == k else false,
            .run => |r| r.parent.eql(pi) and i.region == r.region and i.item == r.item,
        };
        if (hit) return i.syntax;
    };
    return null;
}

/// The pairing rules, applied after the entry has taken a keystroke:
/// typing '{' adds its '}' (after \frac, "{}{}"), with the cursor inside;
/// typing '}' where the text has one too many steps over the next '}';
/// deleting the '{' of an empty "{}" deletes both.
fn pairBraces(te: *dvui.TextEntryWidget, prev: []const u8) void {
    const text = te.textGet();
    const sel = te.textLayout.selection;
    const cur = sel.cursor;
    if (text.len == prev.len + 1 and cur > 0 and cur <= text.len) {
        const typed = text[cur - 1];
        if (typed == '{') {
            const two = std.mem.endsWith(u8, text[0 .. cur - 1], "\\frac") or std.mem.endsWith(u8, text[0 .. cur - 1], "\\dfrac") or std.mem.endsWith(u8, text[0 .. cur - 1], "\\tfrac");
            te.textTyped(if (two) "}{}" else "}", false);
            setCursor(te, cur);
        } else if (typed == '}' and cur < text.len and text[cur] == '}' and count(text, '}') > count(text, '{')) {
            // Remove the '}' just typed: the cursor steps over the next one.
            setCursor(te, cur - 1);
            te.textLayout.selection.end = cur;
            te.textTyped("", false);
            setCursor(te, cur);
        }
    } else if (text.len + 1 == prev.len and cur < prev.len and prev[cur] == '{' and cur + 1 < prev.len and prev[cur + 1] == '}' and
        std.mem.eql(u8, text[0..cur], prev[0..cur]) and std.mem.eql(u8, text[cur..], prev[cur + 1 ..]))
    {
        // The '{' of an empty pair was deleted: take its '}' too.
        setCursor(te, cur);
        te.textLayout.selection.end = cur + 1;
        te.textTyped("", false);
        setCursor(te, cur);
    }
}

fn count(text: []const u8, c: u8) usize {
    return std.mem.count(u8, text, &.{c});
}

fn setCursor(te: *dvui.TextEntryWidget, at: usize) void {
    te.textLayout.selection.cursor = at;
    te.textLayout.selection.start = at;
    te.textLayout.selection.end = at;
}

/// Tab: the cursor goes just inside the next '{' after it, or to the end.
/// Moves the cursor to the next stop of the expression (the one before
/// when `back`), in its field order: a structure's head, then its fields
/// (an empty one between its braces), as glyphic parses the line.
fn nextSlot(te: *dvui.TextEntryWidget, math: bool, back: bool) void {
    const gpa = doc.state.gpa;
    const text = te.textGet();
    const cur = te.textLayout.selection.cursor;
    var e = glyphic.Expr.init(gpa) catch return;
    defer e.deinit();
    var spans: glyphic.entry.Spans = .{};
    defer spans.deinit(gpa);
    glyphic.latex.parse(&e, &spans, text, if (math) .math else .legend) catch return;
    var g = glyphic.Engine.init(gpa);
    defer g.deinit();
    const r = glyphic.Resolver.init(&g, &e, &.{});
    const to = glyphic.stops.tab(gpa, &r, spans, cur, back) catch return;
    if (to) |at| setCursor(te, @min(at, text.len));
}

// The title bar -----------------------------------------------------------
//
// Like a GTK header bar: the window has no native frame, and Graven draws
// one bar holding its menus, the title, and at the right end the window
// controls in a plain native style. SDL's hit test tells the window manager
// which parts of the bar drag the window and which window edges resize it.

/// Whether a placed tile on panel `pi` belongs to the context, for canvas
/// highlighting.
pub fn inContext(pi: Parent, t: layout.place.PlacedTile) bool {
    return inContextOf(doc.state.context, pi, t);
}

/// Whether context `ctx` takes in placed tile `t` (on `pi`).
fn inContextOf(ctx: Context, pi: Parent, t: layout.place.PlacedTile) bool {
    return switch (ctx) {
        .tile => |id| t.id == id,
        .row => |r| r.parent.eql(pi) and t.region == r.region and t.row == r.row,
        .region => |r| r.parent.eql(pi) and t.region == r.region,
        // Every tile made from the prototype.
        .prototype => |p| doc.state.model.tileConst(t.id).prototype == p,
        // Every instance bound to the grid.
        .grid => |g| g.parent.eql(pi) and t.grid != null and if (doc.state.model.gridInstanceOf(t.id)) |at| at.grid == g.index else false,
        // A flow's tiles: those in its tracks.
        .flow => |id| if (doc.state.model.trackFlow(pi, t.region)) |f| f.id == id else false,
        // A sheet's keys: those of its rows.
        .sheet => |id| sheet_view.sheetCovers(id, t.id),
        .file, .worksheet, .space, .panel, .art, .group, .selection, .view, .layer, .image, .unhandled, .guide, .sketch, .sketches, .sketch_def, .prototypes, .flows, .sheets, .styles, .style, .templates, .template, .processes, .process, .plans, .plan, .materials, .material, .figures, .figure_def, .image_files, .image_file, .references3d, .reference3d, .generated, .placed_model, .face, .ref_plane, .figure_place, .constraints, .constraint, .table, .extensions, .extension, .canvases, .definitions => false,
    };
}

/// The context's extents on the worksheet, mm.
fn contextExtents() geom.Box {
    switch (doc.state.context) {
        .file, .worksheet, .prototypes => return if (openCanvas()) contentExtents() else doc.state.model.sheet.box(),
        .space => return contentExtents(),
        .panel => |pi| return doc.state.model.panels.items[pi].box(doc.state.model.posOf(doc.state.model.panels.items[pi])),
        .art => |l| return sheet_view.onSheet(.{ .panel = l.panel }, doc.state.model.panels.items[l.panel].art.items[l.index].box()),
        .view => |v| if (canvas_insets.insetAt(v.space, v.index)) |sv| {
            const b = canvas_insets.insetBox(sv);
            if (!b.isEmpty()) return canvas_insets.withNameRoom(b);
        },
        .image => |im| if (canvas_images.imageAt(im.space, im.index)) |image| return image.box(doc.state.model.posOf(image)),
        // A sketch placed in a space, a figure placed, a group, a track,
        // a definition (its uses in the shown space): what Reveal shows.
        .sketch, .figure_place, .group, .region, .sketch_def, .figure_def => if (revealBox()) |b| return b,
        // A flow: its tracks in the shown space.
        .flow => |id| if (doc.state.model.flowIndex(id)) |fi| {
            var fb: geom.Box = .empty;
            for (doc.state.model.flows.items[fi].tracks.items) |tid| if (doc.state.model.trackById(tid)) |t| {
                if (doc.state.model.spaceOfParent(t.parent) != doc.shown_space) continue;
                for (canvas_tracks.trackOutline(t.parent, t.region)) |q| fb = fb.join(.{ .x0 = q.x, .y0 = q.y, .x1 = q.x, .y1 = q.y });
            };
            if (!fb.isEmpty()) return fb;
        },
        else => {},
    }
    var b: geom.Box = .empty;
    for (doc.state.solved.items, 0..) |*p, k| for (p.tiles) |t| {
        const pi = doc.state.model.parentAt(k);
        if (inContext(pi, t)) b = b.join(sheet_view.onSheet(pi, t.pitch_box));
    };
    return if (b.isEmpty()) doc.state.model.sheet.box() else b;
}

/// What the canvas holds, on the worksheet frame: every panel's solved
/// content, or the canvas's first view when it holds nothing.
pub fn contentExtents() geom.Box {
    var b = canvas_view.spaceExtents();
    if (doc.state.model.spaces.items.len > doc.shown_space) if (doc.state.model.spaces.items[doc.shown_space].bound) |fb| {
        b = b.join(fb);
    };
    return if (b.isEmpty()) canvas_default_box else b;
}

/// The zoom (device pixels per mm) at which box `b` fills the clear part
/// of the canvas, room left for the rulers.
pub fn fitPpm(b: geom.Box) f64 {
    const cf = doc.canvas_free orelse return doc.state.view.ppm;
    // Where the overlays leave too little (a narrow window), into the
    // whole canvas instead.
    const w = @max(cf.free.w - 2.5 * cf.rw, 0.5 * cf.area.w);
    const h = @max(cf.free.h - 2.5 * cf.rw, 0.5 * cf.area.h);
    const z = 0.96 * @min(w / @max(b.width(), 1e-6), h / @max(b.height(), 1e-6));
    return if (std.math.isFinite(z) and z > 0) z else doc.state.view.ppm;
}

/// Puts worksheet point `p` at the centre of the clear part of the canvas.
pub fn centreOn(p: geom.Point) void {
    const cf = doc.canvas_free orelse return;
    const dx = (cf.free.x + cf.free.w / 2) - (cf.area.x + cf.area.w / 2);
    const dy = (cf.free.y + cf.free.h / 2) - (cf.area.y + cf.area.h / 2);
    doc.state.view.cx = p.x - dx / doc.state.view.ppm;
    doc.state.view.cy = p.y + dy / doc.state.view.ppm;
}

/// Text is legible on screen when its x-height there is at least this,
/// mm (about that of 10 pt text), measured with the screen's calibration.
const legible_x_height_mm = 1.5;
/// The x-height of text, from its cap height (the renders keep only
/// that): about seven tenths of it in most faces.
const x_per_cap = 0.7;

/// View › Frame the edit (Ctrl+9): what is being edited, legible, with as
/// much around it as the canvas can show legibly. Of the units round the
/// edit (the segment, its track, the panel, the page or canvas; or a tile,
/// its panel, the page), the largest that fits the clear part of the
/// canvas with the edited text legible is shown whole; when none does,
/// the view zooms to the legible size, centred on the edit. Measured
/// against the window as it is now. Without an edit, the context.
fn frameEdit() void {
    var units: [6]geom.Box = undefined;
    var n: usize = 0;
    var cap: ?f64 = null;
    var focus: ?geom.Point = null;
    var pi_edit: ?Parent = null;
    const add = struct {
        fn f(buf: *[6]geom.Box, len: *usize, b: geom.Box) void {
            if (b.isEmpty() or len.* >= buf.len) return;
            buf[len.*] = b;
            len.* += 1;
        }
    }.f;
    const tile_id: ?layout.model.TileId = if (doc.canvas_eq) |q| switch (q.target) {
        .tile_track => |tt| tt.tile,
        else => null,
    } else if (doc.track_cursor == null and doc.state.context == .tile) doc.state.context.tile else null;
    if (tile_id) |id| {
        for (doc.state.solved.items, 0..) |*pl, k| for (pl.tiles) |t| if (t.id == id) {
            const pi = doc.state.model.parentAt(k);
            const b = sheet_view.onSheet(pi, t.pitch_box);
            add(&units, &n, b);
            focus = .{ .x = (b.x0 + b.x1) / 2, .y = (b.y0 + b.y1) / 2 };
            pi_edit = pi;
            for (pl.labels) |l| if (l.tile != null and l.tile.? == id) {
                cap = @max(cap orelse 0, mainCap(l.render));
            };
        };
    } else if (doc.track_cursor) |c| {
        const stops = flow_view.flowStops(c.parent, c.region);
        const at: ?struct { parent: Parent, segment: usize, along: f64 } = if (flow_view.stopAt(stops, c.index, c.offset)) |k|
            .{ .parent = stops[k].parent, .segment = stops[k].segment, .along = stops[k].along }
        else if (flow_view.cursorPlace(c)) |cp| .{ .parent = c.parent, .segment = cp.segment, .along = cp.along } else null;
        if (at) |a| if (placedOf(a.parent)) |pl| {
            var track: geom.Box = .empty;
            for (pl.tracks) |t| {
                if (!t.flow_parent.eql(c.parent) or t.region != c.region) continue;
                const b = sheet_view.onSheet(a.parent, t.box);
                track = track.join(b);
                if (t.track == a.segment) {
                    add(&units, &n, b);
                    focus = if (t.major == .row) .{ .x = b.x0 + a.along, .y = (b.y0 + b.y1) / 2 } else .{ .x = (b.x0 + b.x1) / 2, .y = b.y1 - a.along };
                    // An empty track: its text will be about half its pitch.
                    if (cap == null) cap = 0.5 * @min(b.width(), b.height());
                }
            }
            add(&units, &n, track);
            pi_edit = a.parent;
            var found: ?f64 = null;
            for (pl.labels) |l| if (l.run) |r| if (r.parent.eql(c.parent) and r.region == c.region) {
                found = @max(found orelse 0, mainCap(l.render));
            };
            if (found) |f| if (f > 0) {
                cap = f;
            };
        };
    }
    const fc = focus orelse {
        zoomToContext();
        return;
    };
    if (pi_edit) |pi| if (pi.panelIndex()) |i| add(&units, &n, panelBox(i));
    add(&units, &n, if (openCanvas()) contentExtents() else doc.state.model.sheet.box());
    const c = cap orelse 0;
    if (!(c > 0)) {
        zoomToContext();
        return;
    }
    // The zoom at which the edited text's x-height is legible.
    const legible = display.pxPerMm(dvui.windowNaturalScale()) * legible_x_height_mm / (x_per_cap * c);
    var k = n;
    while (k > 0) : (k -= 1) {
        const u = units[k - 1];
        const z = fitPpm(u);
        if (z < legible) continue;
        if (k == n) {
            // The page (or all of the canvas) fits: shown whole.
            doc.state.view.fit = u;
            tell("Framed: all of it, legible. ");
        } else {
            // A smaller unit: shown whole, but zoomed in no further than a
            // little past legible, so what is round it shows too.
            doc.state.view.fit = null;
            doc.state.view.ppm = @min(z, 1.25 * legible);
            centreOn(.{ .x = (u.x0 + u.x1) / 2, .y = (u.y0 + u.y1) / 2 });
            tell("Framed: as much as shows legibly. ");
        }
        dvui.refresh(null, @src(), null);
        return;
    }
    doc.state.view.fit = null;
    doc.state.view.ppm = legible;
    centreOn(fc);
    tell("Framed: the text at a legible size (the window shows less than all of it). ");
    dvui.refresh(null, @src(), null);
}

/// The cap height of a render's own text, mm: of its level-0 elements,
/// else (a legend that is all one equation) of any; 0 when it has none.
fn mainCap(r: *const layout.Render) f64 {
    var own: f64 = 0;
    var any: f64 = 0;
    for (r.elements) |el| {
        if (el.level == 0) own = @max(own, el.cap_height);
        any = @max(any, el.cap_height);
    }
    return if (own > 0) own else any;
}

/// Centres the context in the canvas and zooms it to fill the canvas.
fn zoomToContext() void {
    doc.state.view.fit = contextExtents();
}

/// View › Zoom to fit (0): the workspace's own content fills the view,
/// whatever is selected (the owner, 2026-12-05: actions on a workspace
/// are on the workspace). With nothing in it, as entering it anew: the
/// axis origin centred at actual size (the owner, 2026-12-07).
fn zoomToFit() void {
    if (canvas_view.spaceExtents().isEmpty()) {
        doc.state.view.fit = null;
        doc.state.view.ppm = display.pxPerMm(dvui.windowNaturalScale());
        centreOn(.{ .x = 0, .y = 0 });
        return;
    }
    doc.state.view.fit = workspaceContent();
}

/// View › Centre the content: the workspace's content centred in the view,
/// at the zoom it has.
fn centreContent() void {
    const b = workspaceContent();
    if (b.isEmpty()) return;
    doc.state.view.fit = null;
    centreOn(.{ .x = (b.x0 + b.x1) / 2, .y = (b.y0 + b.y1) / 2 });
}

/// What the shown workspace holds: its content (panels, sketches, figures,
/// images, insets), else its bound, else the canvas's first view.
pub fn workspaceContent() geom.Box {
    const b = canvas_view.spaceExtents();
    return if (b.isEmpty()) contentExtents() else b;
}

// Reveal ----------------------------------------------------------------------
//
// View › Reveal the context (`view.reveal`, no key yet; the owner,
// 2026-11-22): the context brought into view without disturbing it. If it
// already lies inside the canvas's clear part (what pinned panes leave)
// less a margin, nothing moves. Otherwise the view pans the least that
// brings it inside; only if it cannot fit at this zoom does the view zoom
// out, just enough. Choosing an object in the Browser does this, after
// bringing up the context that shows it (`bringUpContext`).

/// The margin a revealed context keeps from the view's edges: this share
/// of the clear part's smaller side.
const reveal_margin = 0.08;

/// What the context occupies on the canvas, when it is a thing of its own
/// there (not the whole canvas or document, nor a thing without a place).
pub fn revealBox() ?geom.Box {
    switch (doc.state.context) {
        .panel => |pi| {
            if (pi >= doc.state.model.panels.items.len) return null;
            return doc.state.model.panels.items[pi].box(doc.state.model.posOf(doc.state.model.panels.items[pi]));
        },
        .art, .view, .image, .flow => {
            const b = contextExtents();
            return if (b.isEmpty()) null else b;
        },
        .region => |rg| {
            // A track: its outline.
            var b: geom.Box = .empty;
            for (canvas_tracks.trackOutline(rg.parent, rg.region)) |q| b = b.join(.{ .x0 = q.x, .y0 = q.y, .x1 = q.x, .y1 = q.y });
            return if (b.isEmpty()) null else b;
        },
        .figure_place => |f| return if (canvas_figures.figurePlaceAt(f.space, f.index)) |fp| fp.box(doc.state.model.posOf(fp)) else null,
        .sketch => |sv| {
            if (sv.space >= doc.state.model.spaces.items.len) return null;
            const views = doc.state.model.spaces.items[sv.space].sketch_views.items;
            if (sv.index >= views.len) return null;
            const v = views[sv.index];
            const si = doc.state.model.sketchIndex(v.sketch) orelse return null;
            return sketchUseBox(si, doc.state.model.posOf(v));
        },
        .group => |g| {
            const b = canvas_groups.idBox(g);
            return if (b.isEmpty()) null else b;
        },
        // Tiles: those in the shown space.
        .row, .tile, .grid, .prototype => {
            var b: geom.Box = .empty;
            for (doc.state.solved.items, 0..) |*p, k| for (p.tiles) |t| {
                const pi = doc.state.model.parentAt(k);
                if (doc.state.model.spaces.items.len > 0 and doc.state.model.spaceOfParent(pi) != doc.shown_space) continue;
                if (inContext(pi, t)) b = b.join(sheet_view.onSheet(pi, t.pitch_box));
            };
            return if (b.isEmpty()) null else b;
        },
        // A definition: its uses in the shown space.
        .sketch_def, .figure_def => {
            var b: geom.Box = .empty;
            for (usesOf(dvui.currentWindow().arena(), doc.state.context)) |u| {
                if (u.space == doc.shown_space) b = b.join(u.box);
            }
            return if (b.isEmpty()) null else b;
        },
        else => return null,
    }
}

/// What sketch `si` drawn with its origin at `at` occupies (a sketch with
/// nothing drawn: its origin).
pub fn sketchUseBox(si: usize, at: geom.Point) geom.Box {
    const it = sketch_session.SkPlace.of(si, at) orelse return canvas_grids.pointBox(at);
    return sketch_on_canvas.sketchBox(it) orelse canvas_grids.pointBox(at);
}

/// A use of a definition in a space, and what it occupies there.
const Use = struct { space: usize, box: geom.Box };

/// Where a definition shows (a sketch: its views, its own space among
/// them, panels made from it, grid instances it draws; a figure: its placements and, made from a sketch, that sketch's
/// views; a tile prototype: the tiles made from it), one entry a space,
/// the boxes of its uses there joined.
fn usesOf(a: std.mem.Allocator, ctx: Context) []Use {
    var list: std.ArrayList(Use) = .empty;
    const m = &doc.state.model;
    const add = struct {
        fn f(al: std.mem.Allocator, l: *std.ArrayList(Use), space: usize, b: geom.Box) void {
            for (l.items) |*u| if (u.space == space) {
                u.box = u.box.join(b);
                return;
            };
            l.append(al, .{ .space = space, .box = b }) catch {};
        }
    }.f;
    var sketch: ?usize = null;
    switch (ctx) {
        .sketch_def => |si| sketch = si,
        .figure_def => |fi| if (fi < m.figures.items.len) {
            const fid = m.figures.items[fi].id;
            for (m.spaces.items, 0..) |sp, s| for (sp.figure_places.items) |fp| {
                if (fp.figure == fid) add(a, &list, s, fp.box(doc.state.model.posOf(fp)));
            };
            sketch = m.sketchIndex(m.figures.items[fi].sketch);
        },
        .prototype => {
            for (doc.state.solved.items, 0..) |*p, k| for (p.tiles) |t| {
                const pi = m.parentAt(k);
                if (!m.hasParent(pi) or !inContextOf(ctx, pi, t)) continue;
                add(a, &list, if (m.spaces.items.len > 0) m.spaceOfParent(pi) else 0, sheet_view.onSheet(pi, t.pitch_box));
            };
        },
        else => {},
    }
    if (sketch) |si| if (si < m.sketches.items.len) {
        const id = m.sketches.items[si].id;
        for (m.spaces.items, 0..) |sp, s| for (sp.sketch_views.items) |v| {
            if (v.sketch == id) add(a, &list, s, sketchUseBox(si, doc.state.model.posOf(v)));
        };
        // Panels made from it.
        for (m.panels.items, 0..) |p, pi| if (p.sketch == id) add(a, &list, m.spaceOf(pi), p.box(doc.state.model.posOf(p)));
        // Grid instances drawn from it (a stamp's shape), or every
        // instance of a grid whose points it gives.
        for (doc.state.solved.items, 0..) |*placed, k| {
            const pi = m.parentAt(k);
            if (!m.hasParent(pi)) continue;
            for (m.gridsIn(pi)) |g| {
                const whole = g.sketch == id;
                for (g.instances.items) |inst| {
                    const drawn = for (g.stamps.items) |st| {
                        if (st.id == inst.stamp) break st.sketch == id;
                    } else false;
                    if (!whole and !drawn) continue;
                    for (placed.tiles) |t| if (t.id == inst.tile) {
                        add(a, &list, if (m.spaces.items.len > 0) m.spaceOfParent(pi) else 0, sheet_view.onSheet(pi, t.pitch_box));
                    };
                }
            }
        }
    };
    return list.items;
}

// Stepping by keys ------------------------------------------------------------
//
// When a key (not a modifier alone) moves the context or the flow cursor,
// what it moved to is revealed in the active canvas: Tab hunting a
// selection, Ctrl+< and Ctrl+> through the levels, the flow cursor moved
// by the caret keys (through a flow's keys and tracks) or carried on by
// typing. A frame whose keys
// left both where they were reveals nothing, nor a context a key
// changed by changing the document (Delete); nor do undo and redo (the
// owner, 2026-11-22: the selection is not in the undo history). Pointing
// never reveals: what is pointed at is in view.

/// The context and the flow cursor, as one value to compare.
const StepSig = struct { ctx: u64, cursor: ?flow_view.TrackCursor, steps: usize };

fn stepSignature() StepSig {
    return .{ .ctx = doc.state.context.key(), .cursor = doc.track_cursor, .steps = doc.hist.stepCount() };
}

/// Set by undo and redo: this frame's moves are not steps.
var no_step_reveal = false;

/// Whether this frame had a key pressed (or repeating) that is not a
/// modifier alone.
fn keyThisFrame() bool {
    for (dvui.events()) |*e| {
        if (e.evt != .key) continue;
        const k = e.evt.key;
        if (k.action != .down and k.action != .repeat) continue;
        switch (k.code) {
            .left_shift, .right_shift, .left_control, .right_control, .left_alt, .right_alt, .left_command, .right_command, .menu, .caps_lock => {},
            else => return true,
        }
    }
    return false;
}

/// At the frame's end: a step by keys revealed.
fn revealStep(from: StepSig) void {
    defer no_step_reveal = false;
    if (no_step_reveal or canvas_prompt or !keyThisFrame()) return;
    const now = stepSignature();
    const moved_cursor = if (now.cursor) |c| if (from.cursor) |f| !std.meta.eql(c, f) else true else false;
    if (now.ctx == from.ctx and !moved_cursor) return;
    if (vl.views[vl.active].kind != .canvas) return;
    if (doc.track_cursor) |c| {
        doc.reveal_pending = cursorBox(c) orelse return;
        dvui.refresh(null, @src(), null);
    } else if (now.steps == from.steps) {
        // A key that changed the document (Delete) leaves the context
        // where it falls back to; only steps reveal.
        revealContext();
    }
}

/// The flow cursor's place on the worksheet: the bar across its segment,
/// with a little room either side, as drawn by `drawCursor`.
pub fn cursorBox(c: flow_view.TrackCursor) ?geom.Box {
    const stops = flow_view.flowStops(c.parent, c.region);
    var stop_panel: ?Parent = null;
    const at: struct { segment: usize, along: f64 } = if (flow_view.stopAt(stops, c.index, c.offset)) |k| blk: {
        stop_panel = stops[k].parent;
        break :blk .{ .segment = stops[k].segment, .along = stops[k].along };
    } else blk: {
        const p = flow_view.cursorPlace(c) orelse return null;
        break :blk .{ .segment = p.segment, .along = p.along };
    };
    for (doc.state.solved.items, 0..) |*placed, k| {
        const pi = doc.state.model.parentAt(k);
        if (stop_panel) |sp| if (!sp.eql(pi)) continue;
        for (placed.tracks) |t| {
            if (!t.flow_parent.eql(c.parent) or t.region != c.region or t.track != at.segment) continue;
            const b = sheet_view.onSheet(pi, t.box);
            // The bar, and a few mm of what follows it.
            const room = 3.0;
            return if (t.major == .row)
                .{ .x0 = b.x0 + at.along - room, .y0 = b.y0, .x1 = b.x0 + at.along + room, .y1 = b.y1 }
            else
                .{ .x0 = b.x0, .y0 = b.y1 - at.along - room, .x1 = b.x1, .y1 = b.y1 - at.along + room };
        }
    }
    return null;
}

/// `view.reveal`: the context into the active canvas view, at its next
/// frame.
fn revealContext() void {
    if (vl.views[vl.active].kind != .canvas) return;
    doc.reveal_pending = revealBox() orelse return;
    dvui.refresh(null, @src(), null);
}

/// Box `b` (worksheet mm) into the canvas `area` now shows, as `reveal`
/// says.
pub fn revealNow(b: geom.Box, area: dvui.Rect.Physical) void {
    const cf = doc.canvas_free orelse return;
    if (revealIn(&doc.state.view, b, area, centralArea(cf.free))) dvui.refresh(null, @src(), null);
}

/// A view's central area: its clear part (what pinned panes leave) less a
/// margin, `reveal_margin` of its smaller side. One definition, shared:
/// a reveal moves the view only when the context lies outside it, and the
/// rulers keep inside it as they follow the pointer.
pub fn centralArea(clear: dvui.Rect.Physical) dvui.Rect.Physical {
    const m = reveal_margin * @min(clear.w, clear.h);
    return .{ .x = clear.x + m, .y = clear.y + m, .w = @max(0, clear.w - 2 * m), .h = @max(0, clear.h - 2 * m) };
}

/// Box `b` (worksheet mm) brought inside `central` (physical pixels,
/// within `area`: `centralArea`) by view `look`: nothing when it is inside
/// already; else the least pan, zooming out only when it cannot fit, just
/// enough. Whether the view moved. Shared by canvas views and
/// manufacturing views (both look at worksheet mm).
pub fn revealIn(look: *View, b: geom.Box, area: dvui.Rect.Physical, central: dvui.Rect.Physical) bool {
    if (!(look.ppm > 0)) return false;
    const x0: f64 = central.x;
    const y0: f64 = central.y;
    const x1: f64 = central.x + central.w;
    const y1: f64 = central.y + central.h;
    if (x1 <= x0 or y1 <= y0) return false;
    // Too big at this zoom: out just enough.
    const need = @min((x1 - x0) / @max(b.width(), 1e-9), (y1 - y0) / @max(b.height(), 1e-9));
    const zoomed = need < look.ppm;
    if (zoomed) look.ppm = need;
    const r = look.rect(area, b);
    const rx0: f64 = r.x;
    const ry0: f64 = r.y;
    const rx1: f64 = r.x + r.w;
    const ry1: f64 = r.y + r.h;
    // The least shift, in pixels, that brings it inside.
    // Within half a pixel counts as inside (what a reveal left at the
    // margin, rounded).
    const sx: f64 = if (rx0 < x0 - 0.5) x0 - rx0 else if (rx1 > x1 + 0.5) x1 - rx1 else 0;
    const sy: f64 = if (ry0 < y0 - 0.5) y0 - ry0 else if (ry1 > y1 + 0.5) y1 - ry1 else 0;
    if (sx == 0 and sy == 0 and !zoomed) return false;
    // A fit still in force would undo it next frame.
    look.fit = null;
    look.cx -= sx / look.ppm;
    look.cy += sy / look.ppm;
    return true;
}

/// A reveal waiting for a manufacturing view's next frame: the view, and
/// what (worksheet mm).
pub var mfg_reveal: ?struct { view: u8, box: geom.Box } = null;

/// The space a context lives in, when it lives in one.
pub fn spaceOfContext(ctx: Context) ?usize {
    if (doc.state.model.spaces.items.len == 0) return null;
    const pi: ?Parent = switch (ctx) {
        .space => |si| .{ .space = si },
        .panel => |pi| .{ .panel = pi },
        .art => |l| .{ .panel = l.panel },
        .region => |r| r.parent,
        .row => |r| r.parent,
        .grid => |g| g.parent,
        .tile => |id| if (findTile(id)) |f| f.parent else null,
        .group => |g| return doc.state.model.spaceOfId(g),
        .view => |v| return v.space,
        .layer => |l| return l.space,
        .image => |im| return im.space,
        .guide => |g| return g.space,
        .sketch => |sk| return sk.space,
        .figure_place => |f| return f.space,
        else => null,
    };
    const p = pi orelse return null;
    if (!doc.state.model.hasParent(p)) return null;
    return doc.state.model.spaceOfParent(p);
}

/// A context chosen in the Browser, brought up in the active window: the
/// view that shows it (a canvas of its space, its sheet, its plan) made
/// current there, its tab forwarded if the window has one, else opened as
/// a preview tab; then revealed in it. A context with no view of its own
/// (a flow, a style) is revealed in the active view if that is a canvas.
pub fn bringUpContext(ctx: Context) void {
    const leaf = vl.leafOf(vl.active) orelse return;
    // A manufacturing view that shows it stays, and reveals it there.
    if (if (vl.open[vl.active]) manufacture_view.planShows(vl.active, ctx) else null) |b| {
        mfg_reveal = .{ .view = vl.active, .box = b };
        dvui.refresh(null, @src(), null);
        return;
    }
    switch (ctx) {
        .sketch_def, .figure_def, .prototype => if (bringUpUse(leaf, ctx)) return,
        else => {},
    }
    const want: ?struct { view: docviews.View, space: usize } = switch (ctx) {
        .sheet => |id| .{ .view = .{ .kind = .sheet, .target = @backingInt(id) }, .space = 0 },
        .plan => |id| .{ .view = .{ .kind = .manufacture, .target = @backingInt(id) }, .space = 0 },
        else => if (spaceOfContext(ctx)) |sp| .{ .view = .{ .target = spaceTarget(sp) }, .space = sp } else if (doc.state.model.spaces.items.len == 0 and revealBox() != null) .{ .view = .{}, .space = 0 } else null,
    };
    if (want) |w| {
        const cur = vl.views[vl.active];
        // With every view closed, nothing is here: a new tab opens.
        const here = vl.open[vl.active] and cur.kind == w.view.kind and (if (w.view.kind == .canvas) viewSpace(vl.active) == w.space else cur.target == w.view.target);
        if (!here) {
            _ = openInWindow(leaf, w.view, w.space, true);
            // A new tab opens framed (its content, or a sheet or galley
            // from its start); one brought forward keeps its place, the
            // chosen thing pulled into the central area if it lies out.
            if (opened_new) return;
        }
    }
    revealContext();
}

/// A definition (a sketch, a figure, a tile prototype) chosen in the
/// Browser, brought up where it is used: in the active view if that shows
/// a use of it; else in a tab of the active window that does; else a
/// sketch (or the sketch a figure is drawn over) in its own space, or the
/// first space using it, as a preview tab. What it occupies there is
/// revealed. Whether it has a use to show.
fn bringUpUse(leaf: u8, ctx: Context) bool {
    const uses = usesOf(dvui.currentWindow().arena(), ctx);
    if (uses.len == 0) return false;
    const flat = struct {
        fn f(v: u8) bool {
            return vl.views[v].kind == .canvas and !vl.views[v].solid;
        }
    }.f;
    const useIn = struct {
        fn f(us: []const Use, space: usize) ?Use {
            for (us) |u| if (u.space == space) return u;
            return null;
        }
    }.f;
    const show = struct {
        fn f(b: geom.Box) bool {
            doc.reveal_pending = b;
            dvui.refresh(null, @src(), null);
            return true;
        }
    }.f;
    if (vl.open[vl.active] and flat(vl.active)) if (useIn(uses, viewSpace(vl.active))) |u| return show(u.box);
    for (vl.nodes[leaf].tabList()) |t| {
        if (!doc.partView(t) or !flat(t)) continue;
        const u = useIn(uses, viewSpace(t)) orelse continue;
        activateView(t);
        return show(u.box);
    }
    const m = &doc.state.model;
    const sketch: ?usize = switch (ctx) {
        .sketch_def => |si| si,
        .figure_def => |fi| if (fi < m.figures.items.len) m.sketchIndex(m.figures.items[fi].sketch) else null,
        else => null,
    };
    const home: ?usize = if (sketch) |si| if (si < m.sketches.items.len) m.homeOf(m.sketches.items[si].id) else null else null;
    const u = (if (home) |h| useIn(uses, h) else null) orelse uses[0];
    _ = openInWindow(leaf, .{ .target = spaceTarget(u.space) }, u.space, true) orelse return false;
    if (opened_new) return true;
    return show(u.box);
}

/// Graven's own colours. The artwork (sheet, tiles, legends) keeps light
/// paper colours in either scheme, as drawing apps do; the chrome around it
/// (desk, rulers, title bar) follows the desktop's dark or light setting.
const Palette = struct {
    desk: dvui.Color,
    paper: dvui.Color = .{ .r = 0xfb, .g = 0xfa, .b = 0xf7 },
    panel_edge: dvui.Color = .{ .r = 0x5c, .g = 0x5a, .b = 0x55 },
    margin: dvui.Color = .{ .r = 0x9c, .g = 0x8a, .b = 0x6e },
    ruler: dvui.Color,
    titlebar: dvui.Color,
    ruler_ink: dvui.Color,
    body: dvui.Color = .{ .r = 0xe4, .g = 0xe2, .b = 0xdc },
    edge: dvui.Color = .{ .r = 0x9a, .g = 0x97, .b = 0x8f },
    face: dvui.Color = .{ .r = 0xf6, .g = 0xf5, .b = 0xf1 },
    ink: dvui.Color = .{ .r = 0x1d, .g = 0x1d, .b = 0x1b },
    /// Compliance flags take one hot hue, between red-hot and flame orange
    /// (OKLCH hue 38): no annotation or pane uses it. This is its light
    /// tint, behind a tile missing a glyph.
    missing: dvui.Color = .{ .r = 0xff, .g = 0xdd, .b = 0xd0 },
    /// Annotations that are not content: guides (margins, boundaries, view
    /// outlines, axes, track bands, break marks) and names, in one green
    /// hue (OKLCH 145), told apart by lightness, weight and line style.
    guide: dvui.Color = .{ .r = 0x2f, .g = 0x8a, .b = 0x4e },
    /// The active selection, the flow cursor and shapes being drawn: their
    /// own blue (OKLCH 255), and they move (marching dashes, a pulse).
    select: dvui.Color = .{ .r = 0x1f, .g = 0x6f, .b = 0xe0 },
    /// Construction: construction lines and geometry, and every drawing
    /// assist (snap guides, handles, a tool's clicks), never output. The
    /// construction style (construction.zig) may choose another colour.
    construction: dvui.Color = .{ .r = 0x8a, .g = 0x4f, .b = 0xd8 },
    /// Sketch geometry held fully by its constraints (the owner,
    /// 2026-11-29): a deep teal (OKLCH 215), apart from the guides' green
    /// its constraint marks are drawn in.
    fixed: dvui.Color = .{ .r = 0x0f, .g = 0x6f, .b = 0x80 },
    /// Sketch curves on a closed path whose joins are held (`enclosed`):
    /// the area they bound can be filled and can hold other objects. An
    /// amber (OKLCH 70); held fully as well, a dark umber of it.
    enclosed: dvui.Color = .{ .r = 0xb8, .g = 0x76, .b = 0x0a },
    enclosed_fixed: dvui.Color = .{ .r = 0x7a, .g = 0x4a, .b = 0x00 },
    /// What fails a check: overflow, past an edge, ink in a margin.
    overflow: dvui.Color = .{ .r = 0xf3, .g = 0x46, .b = 0x00 },
    /// The background grid's ink: a cool neutral, laid on at low opacity
    /// (grid.zig); its major lines at `grid_major`, minor ones fading.
    grid: dvui.Color = .{ .r = 0x3c, .g = 0x4a, .b = 0x5c },
    grid_major: f32 = 0.26,
    /// A ribbon key's drop tab (its ▾ corner): the icons' ink (Style B,
    /// `INK` in scripts/icons.py) as its ground, the ▾ in their light ink
    /// on dark panes (`DARK_INK`), so it reads over any icon (the owner,
    /// 2026-12-02: darker ground, light arrow).
    drop_tab: dvui.Color = .{ .r = 0x2a, .g = 0x25, .b = 0x30 },
    drop_mark: dvui.Color = .{ .r = 0xec, .g = 0xe6, .b = 0xf2 },
    /// The chrome's one accent, copper (the owner, 2026-12-05): what is
    /// "this one" in the interface (the active view's tab, a chosen row, a
    /// tool that is on, the primary button), never used on the canvas.
    accent: dvui.Color = .{ .r = 0x7b, .g = 0x68, .b = 0xee },
    /// The accent's tint, the ground under what it marks.
    accent_tint: dvui.Color = .{ .r = 0xe4, .g = 0xe0, .b = 0xfb },
    /// Raised surfaces in the chrome: a shown tab, fields, panes.
    surface: dvui.Color = .{ .r = 0xfa, .g = 0xfb, .b = 0xfc },
    /// The chrome's hairlines, between bars, tabs, fields and sections.
    hairline: dvui.Color = .{ .r = 0xc8, .g = 0xce, .b = 0xd6 },
    /// The chrome's ink, and its quieter ink (labels, faint tabs).
    chrome_ink: dvui.Color = .{ .r = 0x25, .g = 0x30, .b = 0x3c },
    chrome_muted: dvui.Color = .{ .r = 0x61, .g = 0x6d, .b = 0x7a },
};

const light_palette: Palette = .{
    .desk = .{ .r = 0xd9, .g = 0xd7, .b = 0xd2 },
    .ruler = .{ .r = 0xe9, .g = 0xe7, .b = 0xe2 },
    .titlebar = .{ .r = 0xe3, .g = 0xe6, .b = 0xea },
    .ruler_ink = .{ .r = 0x4a, .g = 0x48, .b = 0x44 },
};

const dark_palette: Palette = .{
    .desk = .{ .r = 0x2b, .g = 0x2b, .b = 0x2d },
    .ruler = .{ .r = 0x38, .g = 0x38, .b = 0x3b },
    .titlebar = .{ .r = 0x30, .g = 0x30, .b = 0x33 },
    .ruler_ink = .{ .r = 0xc8, .g = 0xc6, .b = 0xc2 },
    .edge = .{ .r = 0x6a, .g = 0x68, .b = 0x64 },
    .grid = .{ .r = 0xb8, .g = 0xc4, .b = 0xd4 },
    .grid_major = 0.16,
    // Darker than the dark keys, still the icons' ink hue.
    .drop_tab = .{ .r = 0x14, .g = 0x11, .b = 0x18 },
    .accent = .{ .r = 0x95, .g = 0x87, .b = 0xf2 },
    .accent_tint = .{ .r = 0x33, .g = 0x2d, .b = 0x52 },
    .surface = .{ .r = 0x26, .g = 0x2a, .b = 0x30 },
    .hairline = .{ .r = 0x3c, .g = 0x43, .b = 0x4c },
    .chrome_ink = .{ .r = 0xe4, .g = 0xe7, .b = 0xeb },
    .chrome_muted = .{ .r = 0x9a, .g = 0xa4, .b = 0xaf },
};

pub var colors: Palette = light_palette;

/// The desktop settings in effect, for the title bar's button layout.
pub var desk: desktop.Settings = .{};

/// The interface's fonts: DejaVu Sans and DejaVu Sans Mono 2.37, built in
/// (uifont/README.md), in place of DVUI's Bitstream Vera. DejaVu is Vera
/// extended: the same shapes, with the characters legends use (Greek,
/// arrows, mathematical operators), so a key's name or a legend shows
/// wherever the interface writes it.
const ui_fonts: []const dvui.Font.Source = &.{
    // Graven UI: Manrope with DejaVu's characters where it has none
    // (scripts/uifont-merge.py; the owner, 2026-12-05); its italics
    // DejaVu's, Manrope having none.
    .{ .family = dvui.Font.array("Graven UI"), .bytes = @embedFile("uifont/GravenUI-Regular.ttf") },
    .{ .family = dvui.Font.array("Graven UI"), .weight = .bold, .bytes = @embedFile("uifont/GravenUI-Bold.ttf") },
    .{ .family = dvui.Font.array("Graven UI"), .style = .italic, .bytes = @embedFile("uifont/DejaVuSans-Oblique.ttf") },
    .{ .family = dvui.Font.array("Graven UI"), .weight = .bold, .style = .italic, .bytes = @embedFile("uifont/DejaVuSans-BoldOblique.ttf") },
    .{ .family = dvui.Font.array("DejaVu Sans"), .bytes = @embedFile("uifont/DejaVuSans.ttf") },
    .{ .family = dvui.Font.array("DejaVu Sans"), .weight = .bold, .bytes = @embedFile("uifont/DejaVuSans-Bold.ttf") },
    .{ .family = dvui.Font.array("DejaVu Sans"), .style = .italic, .bytes = @embedFile("uifont/DejaVuSans-Oblique.ttf") },
    .{ .family = dvui.Font.array("DejaVu Sans"), .weight = .bold, .style = .italic, .bytes = @embedFile("uifont/DejaVuSans-BoldOblique.ttf") },
    .{ .family = dvui.Font.array("DejaVu Sans Mono"), .bytes = @embedFile("uifont/DejaVuSansMono.ttf") },
    .{ .family = dvui.Font.array("DejaVu Sans Mono"), .weight = .bold, .bytes = @embedFile("uifont/DejaVuSansMono-Bold.ttf") },
};

/// The flow editor's built-in face for DVUI (Source Serif 4), from the
/// faces the build embeds: regular, italic, bold, bold italic.
pub const editor_face_family = "Source Serif 4";
const editor_dvui_fonts: []const dvui.Font.Source = blk: {
    var out: []const dvui.Font.Source = &.{};
    for (editor_fonts.files) |f| {
        const w: dvui.Font.Weight = if (std.mem.indexOf(u8, f.name, "-Bold") != null) .bold else .normal;
        const st: dvui.Font.Style = if (std.mem.endsWith(u8, f.name, "It.ttf")) .italic else .normal;
        if (std.mem.indexOf(u8, f.name, "Semibold") != null) continue;
        out = out ++ [_]dvui.Font.Source{.{ .family = dvui.Font.array(editor_face_family), .weight = w, .style = st, .bytes = f.bytes }};
    }
    break :blk out;
};

/// The interface's and the editor's fonts, each given a legacy `kern`
/// table from its GPOS kerning where it has none: DVUI kerns through
/// FreeType's FT_Get_Kerning, which reads only that table, and Graven UI
/// (Manrope) and Source Serif 4 keep their kerning in GPOS alone, so
/// without it their text set unkerned (uneven: "To", "AV", "r."). Made
/// once, at the first theme.
var kerned_fonts: ?[]const dvui.Font.Source = null;

fn kernedFonts() []const dvui.Font.Source {
    if (kerned_fonts) |k| return k;
    const all = ui_fonts ++ editor_dvui_fonts;
    const out = std.heap.c_allocator.dupe(dvui.Font.Source, all) catch return all;
    const t0 = platform.monotonicNs();
    for (out) |*f| {
        if (std.mem.indexOf(u8, &f.family, "Mono") != null) continue; // fixed pitch: nothing to kern
        if (kernCached(f.bytes)) |k| f.bytes = k;
    }
    if (platform.env("GRAVEN_FRAME_LOG") != null) std.log.info("fonts kerned for the interface in {d} ms", .{@divTrunc(platform.monotonicNs() - t0, std.time.ns_per_ms)});
    kerned_fonts = out;
    return out;
}

/// `bytes` with a `kern` table (`legacy_kern`), kept in Graven's cache
/// folder by the font's hash, as measuring a face's pairs takes a large
/// part of a second; null when it needs none.
fn kernCached(bytes: []const u8) ?[]const u8 {
    const gpa = std.heap.c_allocator;
    var nb: [48]u8 = undefined;
    const name = std.fmt.bufPrint(&nb, "kerned/{x:0>16}-1.ttf", .{std.hash.Wyhash.hash(0, bytes)}) catch return null;
    const path = platform.appFile(gpa, .cache, name) catch null;
    defer if (path) |p| gpa.free(p);
    if (path) |p| if (std.Io.Dir.cwd().readFileAlloc(dvui.io, p, gpa, .limited(64 << 20))) |got| return got else |_| {};
    const k = layout.font.legacy_kern.withKern(gpa, bytes) orelse return null;
    if (path) |p| {
        if (std.fs.path.dirname(p)) |d| std.Io.Dir.cwd().createDirPath(dvui.io, d) catch {};
        std.Io.Dir.cwd().writeFile(dvui.io, .{ .sub_path = p, .data = k }) catch {};
    }
    return k;
}

/// `theme` with the interface's fonts (`ui_fonts`), its sizes kept.
fn withUiFonts(theme: dvui.Theme) dvui.Theme {
    var t = theme;
    t.embedded_fonts = kernedFonts();
    t.font_body = t.font_body.withFamily("Graven UI");
    t.font_heading = t.font_heading.withFamily("Graven UI");
    t.font_title = t.font_title.withFamily("Graven UI");
    t.font_mono = t.font_mono.withFamily("DejaVu Sans Mono");
    return t;
}

/// Matches the desktop: DVUI's Adwaita theme in the desktop's scheme with
/// its accent as the focus colour, and Graven's palette to suit; the
/// interface's own fonts.
fn applyDesktop(win: *dvui.Window, s: desktop.Settings) void {
    desk = s;
    const dark = s.scheme == .dark;
    // Graven's own look (chrome.zig), in the desktop's scheme; its copper
    // accent rather than the desktop's (the owner, 2026-12-05).
    var theme = chrome.theme(withUiFonts(if (dark) dvui.Theme.builtin.adwaita_dark else dvui.Theme.builtin.adwaita_light), .window);
    // Every colour through the display correction (display.zig).
    display.fixAll(dvui.Color, &theme);
    win.themeSet(theme);
    setPalette();
    // The interface's text colours on its surfaces, assessed (both schemes).
    contrast_review.checkInterface(theme.font_body.size, nowSeconds());
}

/// Graven's palette for the desktop's scheme, its canvas colours as the
/// canvas theme lights them (canvas_theme.zig), through the display
/// correction.
pub fn setPalette() void {
    colors = if (desk.scheme == .dark) dark_palette else light_palette;
    {
        const sc = chrome.scheme(desk.scheme == .dark);
        colors.titlebar = sc.bar;
        colors.accent = sc.accent;
        colors.accent_tint = sc.accent_tint;
        colors.surface = sc.surface;
        colors.hairline = sc.hairline;
        colors.chrome_ink = sc.ink;
        colors.chrome_muted = sc.muted;
        colors.drop_tab = sc.muted;
        colors.drop_mark = sc.surface;
    }
    if (canvas_theme.current == .black_light_table) {
        const ct = canvas_theme;
        colors.desk = .{ .r = ct.uv_dark.r, .g = ct.uv_dark.g, .b = ct.uv_dark.b };
        inline for (.{ "paper", "panel_edge", "margin", "body", "face", "ink", "grid" }) |f| @field(colors, f) = ct.uv(@field(colors, f));
        colors.grid_major = 0.4;
        colors.select = .{ .r = ct.fluor_select.r, .g = ct.fluor_select.g, .b = ct.fluor_select.b };
        colors.guide = .{ .r = ct.fluor_guide.r, .g = ct.fluor_guide.g, .b = ct.fluor_guide.b };
        colors.construction = .{ .r = ct.fluor_construction.r, .g = ct.fluor_construction.g, .b = ct.fluor_construction.b };
        colors.overflow = .{ .r = ct.fluor_overflow.r, .g = ct.fluor_overflow.g, .b = ct.fluor_overflow.b };
        colors.missing = .{ .r = ct.fluor_missing.r, .g = ct.fluor_missing.g, .b = ct.fluor_missing.b };
        colors.fixed = .{ .r = ct.fluor_fixed.r, .g = ct.fluor_fixed.g, .b = ct.fluor_fixed.b };
        colors.enclosed = .{ .r = ct.fluor_enclosed.r, .g = ct.fluor_enclosed.g, .b = ct.fluor_enclosed.b };
        colors.enclosed_fixed = .{ .r = ct.fluor_enclosed_fixed.r, .g = ct.fluor_enclosed_fixed.g, .b = ct.fluor_enclosed_fixed.b };
    }
    // The construction style's colour, if one is chosen over the theme's.
    colors.construction = construction_style.colour(colors.construction);
    display.fixAll(dvui.Color, &colors);
}

/// Whether `c` is one of the fluorescent pigments the canvas theme draws
/// emphasis in (whatever its opacity), so it glows.
pub fn fluorescent(c: dvui.Color) bool {
    if (!canvas_theme.glows()) return false;
    for ([_]dvui.Color{ colors.select, colors.guide, colors.construction, colors.overflow }) |f| {
        if (c.r == f.r and c.g == f.g and c.b == f.b) return true;
    }
    return false;
}

/// The halo of a fluorescent stroke: wider, fainter strokes under it (the
/// pigment's glow), on the Black Light Table only.
pub fn glowUnder(pts: []const dvui.Point.Physical, closed: bool, width: f32, c: dvui.Color) void {
    if (!fluorescent(c)) return;
    const a: f32 = @as(f32, @floatFromInt(c.a)) / 255;
    const ns = dvui.windowNaturalScale();
    for ([_]f32{ 7, 4 }, [_]f32{ 0.10, 0.18 }) |grow, k| {
        dvui.Path.stroke(.{ .points = pts }, .{ .thickness = width + grow * ns, .color = .{ .color = c.opacity(a * k) }, .closed = closed });
    }
}

/// `glowUnder` for a rectangle's outline, its corners rounded by `radius`.
pub fn glowRect(r: dvui.Rect.Physical, radius: f32, width: f32, c: dvui.Color) void {
    if (!fluorescent(c)) return;
    const a: f32 = @as(f32, @floatFromInt(c.a)) / 255;
    const ns = dvui.windowNaturalScale();
    for ([_]f32{ 7, 4 }, [_]f32{ 0.10, 0.18 }) |grow, k| {
        r.stroke(.round(radius), .{ .thickness = width + grow * ns, .color = .{ .color = c.opacity(a * k) } });
    }
}

/// A document's own colour on the canvas: lit by the canvas theme, then
/// through the display correction.
pub fn docColor(c: dvui.Color) dvui.Color {
    return display.fix(canvas_theme.lit(c));
}

pub fn setCanvasTheme(t: canvas_theme.Theme) void {
    canvas_theme.current = t;
    setPalette();
    doc.state.status = switch (t) {
        .light_table => "Canvas theme: Light Table (white light under the layers). ",
        .black_light_table => "Canvas theme: Black Light Table (near-UV light; emphasis fluoresces). ",
    };
}

var main_window: ?*dvui.Window = null;

fn wakeGui() void {
    if (main_window) |w| dvui.refresh(w, @src(), null);
}

// Views -----------------------------------------------------------------------
//
// The central region: the document's views (views.zig), split side by
// side or stacked, each split's views as tabs. The active view uses the
// canvas's state as it always has (the view, the shown space, the outline
// cache); each other canvas view keeps its own in a slot, swapped in only
// while it is drawn, and takes no input but a press, which makes it the
// active one. The layout goes with the file.

pub var vl: docviews.Layout = docviews.Layout.init(.{});

const ViewSlot = struct {
    view: View = .{},
    space: usize = 0,
    flat: ?Flat = null,
    rect: dvui.Rect = .{},
    free: @TypeOf(doc.canvas_free) = null,
    px: ?dvui.Rect.Physical = null,
};

/// Each canvas view's state while the canvas's state is another's.
pub var view_slots: [docviews.max_views]ViewSlot = @splat(.{});

/// A press in an inactive view, taken at the end of the frame.
pub var view_to_activate: ?u8 = null;

pub fn activeKind() docviews.Kind {
    return vl.views[vl.active].kind;
}

/// Exchanges the canvas's state with view `i`'s slot (twice: as it was).
pub fn swapView(i: u8) void {
    const sl = &view_slots[i];
    if (sl.flat == null) sl.flat = .{ .arena = .init(doc.state.gpa) };
    std.mem.swap(View, &doc.state.view, &sl.view);
    std.mem.swap(usize, &doc.shown_space, &sl.space);
    std.mem.swap(Flat, &doc.state.flat, &sl.flat.?);
    std.mem.swap(dvui.Rect, &doc.canvas_rect, &sl.rect);
    std.mem.swap(@TypeOf(doc.canvas_free), &doc.canvas_free, &sl.free);
    std.mem.swap(?dvui.Rect.Physical, &doc.canvas_px, &sl.px);
}

/// Makes canvas view `to` the owner of the canvas's state; the one before
/// keeps its own in its slot.
pub fn takeCanvas(to: u8) void {
    const from = doc.canvas_owner;
    if (to == from) return;
    if (from == docviews.none or !vl.open[from]) {
        // Nothing to keep: the canvas's state is the new owner's.
        swapView(to);
        if (view_slots[to].flat) |*f| f.arena.deinit();
        view_slots[to] = .{};
    } else {
        swapView(to);
        if (view_slots[from].flat) |*f| f.arena.deinit();
        view_slots[from] = view_slots[to];
        view_slots[to] = .{};
    }
    doc.canvas_owner = to;
    if (doc.shown_space >= @max(1, doc.state.model.spaces.items.len)) doc.shown_space = 0;
}

/// Makes view `to` the active one (a canvas view takes the canvas's
/// state too).
pub fn activateView(to: u8) void {
    // Its part the current one.
    _ = doc.enterViewPart(to);
    // A 3D view draws no flat canvas: the canvas's state stays with the
    // 2D view that has it (a 3D view looks at its space through its slot).
    if (vl.views[to].kind == .canvas and !vl.views[to].solid) {
        takeCanvas(to);
        // A context in another space (a flow's galley, a caption in a
        // sketch's space) would take the view back to it: the context is
        // the view's space.
        const want = doc.shown_space;
        followContext();
        if (doc.shown_space != want) {
            doc.shown_space = want;
            doc.track_cursor = null;
            doc.state.context = workspaceContext();
        }
    }
    vl.select(to);
    // Keys go to the view now active.
    if (vl.views[to].kind == .canvas) {
        if (flow_view.caret.canvas_id) |cid| dvui.focusWidget(cid, null, null);
    }
}

/// The views back to one canvas view, as a document starts.
pub fn resetViews() void {
    for (&view_slots) |*sl| {
        if (sl.flat) |*f| f.arena.deinit();
        sl.* = .{};
    }
    vl = docviews.Layout.init(.{ .part = doc.curPartId() });
    doc.canvas_owner = 0;
    view_to_activate = null;
    view_preview = @splat(false);
}

/// Preview tabs: a tab opened from the Browser or elsewhere is a preview
/// (its label italic) until it is worked in (a change to the document
/// while it is the active view) or double-clicked; the next context opened
/// in its window takes its place. At most one a window.
pub var view_preview: [docviews.max_views]bool = @splat(false);
/// A tab just opened, to be fitted to what its space holds when it is
/// first drawn.
pub var fit_content: [docviews.max_views]bool = @splat(false);
/// The preview tab of window `leaf`, if it has one.
fn previewIn(leaf: u8) ?u8 {
    for (vl.nodes[leaf].tabList()) |t| if (view_preview[t]) return t;
    return null;
}

/// Work in the active view makes it permanent.
fn keepWorkedPreview() void {
    const n = doc.hist.stepCount();
    if (n != doc.preview_steps) {
        doc.preview_steps = n;
        if (vl.active < docviews.max_views) view_preview[vl.active] = false;
    }
}

/// Shows `view` (a canvas's: of space `space`) in window `leaf`: its tab
/// there if it has one, else a new tab, made active. `preview`: the new
/// tab is a preview, in the place of the window's preview if it has one;
/// otherwise permanent (and a tab already there becomes permanent too).
/// The last `openInWindow` made a new tab (rather than bringing one
/// forward): it opens fitted, so nothing in it needs revealing.
var opened_new = false;

pub fn openInWindow(leaf: u8, view: docviews.View, space: usize, preview: bool) ?u8 {
    opened_new = false;
    for (vl.nodes[leaf].tabList()) |t| {
        if (vl.views[t].kind != view.kind or vl.views[t].solid != view.solid or !doc.partView(t)) continue;
        if (if (view.kind == .canvas) viewSpace(t) == space else vl.views[t].target == view.target) {
            if (!preview) view_preview[t] = false;
            activateView(t);
            return t;
        }
    }
    const old = if (preview) previewIn(leaf) else null;
    const from = vl.active;
    const nv = vl.addTab(vl.currentOf(leaf), view) orelse {
        tell("No more viewports fit. ");
        return null;
    };
    vl.views[nv].part = doc.curPartId();
    vl.active = from;
    // A flow's galley opens on its first lines, its width across.
    const gw = layout.model.Model.galley_width;
    const galley_fit: geom.Box = .{ .x0 = -8, .y0 = -gw * 0.62, .x1 = gw + 8, .y1 = 8 };
    const galley = space < doc.state.model.spaces.items.len and doc.state.model.spaces.items[space].galley != .none;
    // A canvas or a sketch's own space opens on its origin at actual size
    // (the owner, 2026-12-07; from 2026-12-05 it opened with what it held
    // fitted); a galley on its first lines; any other space (a frame, a
    // page) with what it holds fitted, measured when it is first drawn.
    const at_origin = !galley and (doc.state.model.isCanvas(space) or doc.state.model.isHome(space));
    if (view.kind == .canvas) view_slots[nv] = .{ .view = if (at_origin) originView() else .{ .fit = if (galley) galley_fit else null }, .space = space };
    fit_content[nv] = view.kind == .canvas and !galley and !at_origin;
    opened_new = true;
    view_preview[nv] = preview;
    // What was done to open it is not work in it.
    doc.preview_steps = doc.hist.stepCount();
    activateView(nv);
    if (old) |o| {
        vl.placeTab(nv, o);
        closeView(o);
    }
    return nv;
}

/// A space's ID as a view's target, and back.
pub fn spaceTarget(space: usize) u128 {
    if (space >= doc.state.model.spaces.items.len) return 0;
    return @backingInt(doc.state.model.spaces.items[space].id);
}

fn targetSpace(target: u128) usize {
    for (doc.state.model.spaces.items, 0..) |sp, i| if (@backingInt(sp.id) == target) return i;
    return 0;
}

/// The space canvas view `i` shows.
pub fn viewSpace(i: u8) usize {
    return if (i == doc.canvas_owner) doc.shown_space else view_slots[i].space;
}

/// The layout with where each canvas view looks now, for writing.
fn syncViews() void {
    for (0..docviews.max_views) |k| {
        const i: u8 = @intCast(k);
        if (!doc.partView(i) or vl.views[i].kind != .canvas) continue;
        const v: View = if (i == doc.canvas_owner) doc.state.view else view_slots[i].view;
        vl.views[i] = .{ .kind = .canvas, .target = spaceTarget(viewSpace(i)), .cx = v.cx, .cy = v.cy, .ppm = v.ppm, .part = doc.curPartId() };
    }
}

var views_bytes: []u8 = &.{};

/// The layout encoded, for the file (owned here until the next write).
fn encodeViews() []const u8 {
    syncViews();
    doc.state.gpa.free(views_bytes);
    var l = partLayout();
    // The Browser's folds go with them.
    var folds: std.ArrayList(docviews.Fold) = .empty;
    defer folds.deinit(doc.state.gpa);
    var it = doc.state.expanded.iterator();
    while (it.next()) |kv| folds.append(doc.state.gpa, .{ .key = kv.key_ptr.*, .open = kv.value_ptr.open, .at = kv.value_ptr.at, .branch_open = kv.value_ptr.branch_open, .branch_at = kv.value_ptr.branch_at }) catch {};
    l.folds = folds.items;
    l.device = this_run.device;
    views_bytes = layout.native.encodeValue(doc.state.gpa, docviews.Layout, l) catch &.{};
    return views_bytes;
}

/// The views of the current part, as its file keeps them: the layout as
/// it is when every view is its, else its views as tabs of one window.
fn partLayout() docviews.Layout {
    var others = false;
    for (0..docviews.max_views) |k| {
        if (vl.open[k] and !doc.partView(k)) others = true;
    }
    if (!others) return vl;
    var out: ?docviews.Layout = null;
    for (0..docviews.max_views) |k| {
        if (!doc.partView(k)) continue;
        if (out) |*l| {
            _ = l.addTab(l.active, vl.views[k]);
        } else out = .init(vl.views[k]);
    }
    return out orelse .init(.{ .target = spaceTarget(doc.shown_space), .part = doc.curPartId() });
}

/// Whether a part other than the current one has a view open.
fn otherPartsShown() bool {
    for (0..docviews.max_views) |k| {
        if (vl.open[k] and !doc.partView(k)) return true;
    }
    return false;
}

/// The layout a file kept, if it is sound: each view where it looked. A
/// sheet view whose sheet is gone shows the canvas instead.
fn loadViews(bytes: []const u8) void {
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const decoded: ?docviews.Layout = if (bytes.len == 0) null else layout.native.decodeValue(arena.allocator(), docviews.Layout, bytes) catch null;
    // The Browser as it was left.
    doc.state.expanded.clearRetainingCapacity();
    if (decoded) |d| for (d.folds) |f| {
        doc.state.expanded.put(doc.state.gpa, f.key, .{ .open = f.open, .at = f.at, .branch_open = f.branch_open, .branch_at = f.branch_at }) catch {};
        browser_pane.fold_clock = @max(browser_pane.fold_clock, @max(f.at, f.branch_at));
    };
    // Beside other parts: it shows in the tab it was given (`install`).
    if (otherPartsShown()) return;
    resetViews();
    // No layout kept (or one this version cannot read): the canvas fitted
    // to its content when first drawn, as Ctrl+0 does.
    const fitted = struct {
        fn f() void {
            doc.state.view = .{};
            fit_content[0] = true;
        }
    }.f;
    var got = decoded orelse return fitted();
    got.folds = &.{};
    // Where the views looked holds only on the computer that wrote them.
    const here = got.device.len > 0 and std.mem.eql(u8, got.device, this_run.device);
    got.device = "";
    if (!got.valid()) return fitted();
    vl = got;
    // Its views are its own, whatever part they were before.
    for (&vl.views) |*v| v.part = doc.curPartId();
    doc.canvas_owner = docviews.none;
    // The canvas's state goes to the active view if it is a canvas, else
    // the first canvas view.
    var owner: u8 = docviews.none;
    for (0..docviews.max_views) |k| {
        const i: u8 = @intCast(k);
        if (!vl.open[i]) continue;
        if (vl.views[i].kind == .sheet and doc.state.model.sheetIndex(@fromBackingInt(@intCast(vl.views[i].target))) == null) vl.views[i] = .{ .part = doc.curPartId() };
        if (vl.views[i].kind == .manufacture and doc.state.model.planIndex(@fromBackingInt(@intCast(vl.views[i].target))) == null) vl.views[i] = .{ .part = doc.curPartId() };
        if (vl.views[i].kind == .canvas and (owner == docviews.none or i == vl.active)) owner = i;
    }
    for (0..docviews.max_views) |k| {
        const i: u8 = @intCast(k);
        if (!vl.open[i] or vl.views[i].kind != .canvas) continue;
        const v = vl.views[i];
        // Elsewhere: fitted to its content when first drawn (as Ctrl+0).
        const look: View = if (!here) .{} else if (v.ppm > 0) .{ .cx = v.cx, .cy = v.cy, .ppm = v.ppm } else originView();
        if (!here) fit_content[i] = true;
        if (i == owner) {
            doc.state.view = look;
            doc.shown_space = targetSpace(v.target);
        } else view_slots[i] = .{ .view = look, .space = targetSpace(v.target) };
    }
    doc.canvas_owner = owner;
}

/// A view's tab label: its space's or sheet's name (numbered when two
/// show one).
fn viewLabel(buf: []u8, i: u8) []const u8 {
    const was = doc.cur_part;
    _ = doc.enterViewPart(i);
    defer doc.switchPart(was);
    var own: [96]u8 = undefined;
    const label = viewLabelOwn(&own, i);
    // Several parts open: whose view it is.
    if (doc.open_parts.items.len < 2 or vl.views[i].kind == .home or vl.views[i].kind == .settings) return std.fmt.bufPrint(buf, "{s}", .{label}) catch label;
    return std.fmt.bufPrint(buf, "{s} · {s}", .{ doc.state.file_name, label }) catch label;
}

fn viewLabelOwn(buf: []u8, i: u8) []const u8 {
    // The kind of space is the tab's icon (the owner, 2026-12-09): the name alone.
    if (vl.views[i].kind == .home) return std.fmt.bufPrint(buf, "{s}", .{projectName()}) catch "Project";
    if (vl.views[i].kind == .settings) return i18n.text("Settings");
    if (vl.views[i].kind == .extension) {
        const name = wasm_widgets.exts[@min(vl.views[i].target, wasm_widgets.exts.len - 1)].name;
        if (!vl.views[i].solid) return name;
        return std.fmt.bufPrint(buf, "Result: {s}", .{name}) catch name;
    }
    if (doc.state.model.isEmptyPart()) return "Start";
    if (vl.views[i].kind == .manufacture) {
        const pi = doc.state.model.planIndex(@fromBackingInt(@intCast(vl.views[i].target))) orelse return "Plan";
        return std.fmt.bufPrint(buf, "{s}{s}", .{ doc.state.model.plans.items[pi].name, if (vl.views[i].solid) " · 3D" else "" }) catch "Plan";
    }
    if (vl.views[i].kind == .sheet) {
        const si = doc.state.model.sheetIndex(@fromBackingInt(@intCast(vl.views[i].target))) orelse return "Sheet";
        return doc.state.model.sheets.items[si].name;
    }
    const space = viewSpace(i);
    var name: []const u8 = "Canvas";
    if (space < doc.state.model.spaces.items.len) name = if (doc.state.model.isCanvas(space)) "Canvas" else doc.state.model.nameOf(doc.state.model.spaces.items[space]);
    // A sketch's own space: the sketch's name.
    if (space < doc.state.model.spaces.items.len) if (doc.state.model.sketchIndex(doc.state.model.spaces.items[space].home)) |ski| {
        return doc.state.model.nameOf(doc.state.model.sketches.items[ski]);
    };
    if (doc.state.model.spaces.items.len == 0) name = "Worksheet";
    // Its number among the views of the same space.
    var nth: usize = 0;
    var alike: usize = 0;
    for (0..docviews.max_views) |k| {
        const j: u8 = @intCast(k);
        if (!doc.partView(j) or vl.views[j].kind != .canvas or vl.views[j].solid != vl.views[i].solid) continue;
        if (viewSpace(j) != space) continue;
        alike += 1;
        if (j == i) nth = alike;
    }
    const d3 = if (vl.views[i].solid) " · 3D" else "";
    if (alike <= 1) return std.fmt.bufPrint(buf, "{s}{s}", .{ name, d3 }) catch name;
    return std.fmt.bufPrint(buf, "{s} ({d}){s}", .{ name, nth, d3 }) catch name;
}

/// The panes the active view's kind wants: a sheet view no tools.
fn panesForView() void {
    const want_tools = activeKind() == .canvas;
    if (!want_tools) {
        if (tools_pane.view_hidden == null and tools_pane.mode != .hidden) {
            tools_pane.view_hidden = tools_pane.mode;
            tools_pane.mode = .hidden;
            ghost_pane.deactivate(&tools_pane);
        }
    } else if (tools_pane.view_hidden) |m| {
        tools_pane.mode = m;
        tools_pane.view_hidden = null;
    }
}

/// The central region: the views as laid out, or the one maximized.
/// The widths the side panes pinned in take from the central area
/// (Mnemopyx, 2026-12-15: an always-shown pane narrows the viewports, as
/// the Browser did for sheets); an auto-hide pane slides in over them.
fn sideInsets() struct { left: f32, right: f32 } {
    return .{
        .left = if (tree_pane.pinned and tree_pane.mode == .auto and tree_pane.drawn()) tree_pane.size + overlay_gap else 0,
        .right = if (props_pane.pinned and props_pane.mode == .auto and props_pane.drawn()) props_pane.size + overlay_gap else 0,
    };
}

fn viewArea(max_w: f32) void {
    keepWorkedPreview();
    // The whole central region (the panes are placed in it), then the
    // views' part of it, narrowed by the side panes pinned in.
    var outer = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .max_size_content = .{ .w = max_w, .h = dvui.max_float_safe } });
    defer outer.deinit();
    {
        const ns = dvui.windowNaturalScale();
        const r = outer.data().contentRectScale().r;
        region_rect = .{ .x = r.x / ns, .y = r.y / ns + tab_strip_h, .w = r.w / ns, .h = @max(0, r.h / ns - tab_strip_h) };
    }
    const side = sideInsets();
    var box = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .margin = .{ .x = side.left, .w = side.right } });
    defer box.deinit();
    tab_hit_n = 0;
    leaf_drawn = @splat(false);
    if (vl.isEmpty()) return emptyViews();
    if (vl.maximized != docviews.none) {
        if (vl.leafOf(vl.maximized)) |leaf| viewLeaf(leaf, vl.maximized);
    } else viewNode(vl.root);
    tabDrag();
    if (tab_move_key) |back| {
        tab_move_key = null;
        const v = vl.active;
        if (vl.moveToNextWindow(v, back)) movedView(v);
        dvui.refresh(null, @src(), null);
    }
    if (view_to_activate) |v| {
        view_to_activate = null;
        if (v < docviews.max_views and vl.open[v]) activateView(v);
    }
}

/// The central region with every view closed (the owner, 2026-12-05:
/// content lives in the document, not in views): a quiet note pointing to
/// the Browser, held in beside it, centred in the room it leaves.
fn emptyViews() void {
    var room = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .background = true, .color_fill = .{ .color = colors.titlebar }, .margin = .{ .x = if (tree_pane.drawn() and sideInsets().left == 0) tree_pane.size + overlay_gap else 0 } });
    defer room.deinit();
    // The splash, the background behind every viewport (Mnemopyx,
    // 2026-12-15), and a line pointing to the Browser.
    var note = dvui.box(@src(), .{ .dir = .vertical }, .{ .gravity_x = 0.5, .gravity_y = 0.45 });
    defer note.deinit();
    splashMark();
    dvui.labelNoFmt(@src(), "Choose something in the Browser to show it here.", .{}, .{ .color_text = .{ .color = colors.chrome_muted }, .gravity_x = 0.5, .margin = .{ .y = 10 } });
}

/// A tab as drawn this frame: its view, its window (a leaf), where.
const TabHit = struct { view: u8, leaf: u8, r: dvui.Rect.Physical };
var tab_hits: [docviews.max_views]TabHit = undefined;
var tab_hit_n: usize = 0;
/// Each window drawn this frame: its tab strip and its body.
var leaf_drawn: [docviews.max_nodes]bool = @splat(false);
var leaf_strip: [docviews.max_nodes]dvui.Rect.Physical = @splat(.{});
var leaf_body: [docviews.max_nodes]dvui.Rect.Physical = @splat(.{});

fn tabHit(v: u8, leaf: u8, r: dvui.Rect.Physical) void {
    if (tab_hit_n == tab_hits.len) return;
    tab_hits[tab_hit_n] = .{ .view = v, .leaf = leaf, .r = r };
    tab_hit_n += 1;
}

/// A tab pressed, and once it has moved far enough, dragged: its view,
/// where the press was, where the pointer is.
var tab_drag: struct { view: u8 = docviews.none, start: dvui.Point.Physical = .{}, at: dvui.Point.Physical = .{}, moving: bool = false } = .{};

/// Where a dragged tab would go: among a window's tabs (before `before`,
/// or last), or to one side of a window, splitting it.
const TabDrop = union(enum) {
    tabs: struct { leaf: u8, before: u8 },
    side: struct { leaf: u8, dir: docviews.Dir, first: bool },

    fn leafOf(d: TabDrop) u8 {
        return switch (d) {
            inline else => |x| x.leaf,
        };
    }
};

/// The drop for a tab let go at `p`: over a strip, among its tabs; over
/// a window's body, its outer quarter by the nearest edge a split, its
/// middle among its tabs. Null outside every window, and where nothing
/// would change.
fn tabDropAt(p: dvui.Point.Physical, v: u8) ?TabDrop {
    const src = vl.leafOf(v) orelse return null;
    for (0..docviews.max_nodes) |k| {
        if (!leaf_drawn[k]) continue;
        const leaf: u8 = @intCast(k);
        if (leaf_strip[k].contains(p)) {
            var before: u8 = docviews.none;
            for (tab_hits[0..tab_hit_n]) |h| if (h.leaf == leaf and h.r.contains(p)) {
                before = h.view;
            };
            if (before == v) return null;
            return .{ .tabs = .{ .leaf = leaf, .before = before } };
        }
        const b = leaf_body[k];
        if (!b.contains(p) or b.w <= 0 or b.h <= 0) continue;
        const fx = (p.x - b.x) / b.w;
        const fy = (p.y - b.y) / b.h;
        const edge = @min(@min(fx, 1 - fx), @min(fy, 1 - fy));
        if (edge < 0.25 and !(leaf == src and vl.nodes[leaf].tab_count == 1)) {
            if (edge == fx) return .{ .side = .{ .leaf = leaf, .dir = .across, .first = true } };
            if (edge == 1 - fx) return .{ .side = .{ .leaf = leaf, .dir = .across, .first = false } };
            if (edge == fy) return .{ .side = .{ .leaf = leaf, .dir = .down, .first = true } };
            return .{ .side = .{ .leaf = leaf, .dir = .down, .first = false } };
        }
        if (leaf == src) return null;
        return .{ .tabs = .{ .leaf = leaf, .before = docviews.none } };
    }
    return null;
}

/// Where a drop would land, to show it: a window's body, or its half.
fn tabDropRect(d: TabDrop) dvui.Rect.Physical {
    const k = d.leafOf();
    const b = leaf_body[k];
    return switch (d) {
        .tabs => |t| blk: {
            // Over the strip: a bar where the tab goes.
            const s = dvui.windowNaturalScale();
            const st = leaf_strip[k];
            if (t.before != docviews.none) for (tab_hits[0..tab_hit_n]) |h| if (h.view == t.before) break :blk .{ .x = h.r.x - 2 * s, .y = st.y, .w = 3 * s, .h = st.h };
            if (leaf_strip[k].contains(tab_drag.at)) {
                var right = st.x;
                for (tab_hits[0..tab_hit_n]) |h| if (h.leaf == k) {
                    right = @max(right, h.r.x + h.r.w);
                };
                break :blk .{ .x = right + 2 * s, .y = st.y, .w = 3 * s, .h = st.h };
            }
            break :blk b;
        },
        .side => |sd| if (sd.dir == .across)
            .{ .x = if (sd.first) b.x else b.x + b.w / 2, .y = b.y, .w = b.w / 2, .h = b.h }
        else
            .{ .x = b.x, .y = if (sd.first) b.y else b.y + b.h / 2, .w = b.w, .h = b.h / 2 },
    };
}

/// Moves view `v` as drop `d` says, and makes it active.
fn dropTab(v: u8, d: TabDrop) void {
    const at = vl.currentOf(d.leafOf());
    const moved = switch (d) {
        .tabs => |t| vl.moveTab(v, at, t.before),
        .side => |sd| vl.moveToSplit(v, at, sd.dir, sd.first),
    };
    if (moved) movedView(v);
}

/// After view `v` has moved to another window: kept (no longer a
/// preview), active, and the keys its (the canvas's widget is made anew
/// there, so focused when next drawn).
fn movedView(v: u8) void {
    view_preview[v] = false;
    activateView(v);
    if (vl.views[v].kind == .canvas) canvas_focus_next = true else dvui.focusWidget(null, null, null);
}

/// The canvas takes the keys when next drawn.
pub var canvas_focus_next = false;
/// The active view's tab to go to the next window (false) or the one
/// before (true), once the views are drawn (Shift+] and Shift+[).
var tab_move_key: ?bool = null;

/// A tab dragged: pressed on its label and moved, to another window's
/// tabs, or to a window's side to split it there (Escape: left where it
/// was). Drawn over the views: where it would go, and the tab's name by
/// the pointer.
fn tabDrag() void {
    const s = dvui.windowNaturalScale();
    for (dvui.events()) |*e| switch (e.evt) {
        .mouse => |m| switch (m.action) {
            .press => if (m.button.pointer()) {
                tab_drag = .{};
                for (tab_hits[0..tab_hit_n]) |h| if (h.r.contains(m.p)) {
                    tab_drag = .{ .view = h.view, .start = m.p, .at = m.p };
                };
            },
            .motion => if (tab_drag.view != docviews.none) {
                tab_drag.at = m.p;
                if (!tab_drag.moving and @abs(m.p.x - tab_drag.start.x) + @abs(m.p.y - tab_drag.start.y) > 6 * s) tab_drag.moving = true;
            },
            .release => if (m.button.pointer() and tab_drag.view != docviews.none) {
                const v = tab_drag.view;
                const was_moving = tab_drag.moving;
                tab_drag = .{};
                if (was_moving and v < docviews.max_views and vl.open[v]) {
                    if (tabDropAt(m.p, v)) |d| dropTab(v, d);
                    e.handle(@src(), dvui.currentWindow().data());
                }
            },
            else => {},
        },
        .key => |ke| if (tab_drag.moving and ke.code == .escape and ke.action == .down) {
            tab_drag = .{};
            e.handle(@src(), dvui.currentWindow().data());
        },
        else => {},
    };
    if (!tab_drag.moving) return;
    const v = tab_drag.view;
    if (v >= docviews.max_views or !vl.open[v]) {
        tab_drag = .{};
        return;
    }
    dvui.cursorSet(.hand);
    const prev_clip = dvui.clipGet();
    dvui.clipSet(dvui.windowRectPixels());
    defer dvui.clipSet(prev_clip);
    if (tabDropAt(tab_drag.at, v)) |d| {
        const r = tabDropRect(d);
        r.fill(.all(3 * s), .{ .color = .{ .color = colors.select.opacity(0.18) } });
        r.stroke(.all(3 * s), .{ .thickness = 1.5 * s, .color = .{ .color = colors.select.opacity(0.8) } });
    }
    // The tab's name by the pointer.
    var lb: [96]u8 = undefined;
    const label = viewLabel(&lb, v);
    const font = dvui.Font.theme(.body).larger(-2);
    const size = font.textSize(label);
    const box: dvui.Rect.Physical = .{ .x = tab_drag.at.x + 12 * s, .y = tab_drag.at.y + 8 * s, .w = (size.w + 12) * s, .h = (size.h + 6) * s };
    box.fill(.all(4 * s), .{ .color = .{ .color = colors.titlebar.opacity(0.95) } });
    box.stroke(.all(4 * s), .{ .thickness = s, .color = .{ .color = colors.edge.opacity(0.6) } });
    dvui.renderText(.{ .font = font, .text = label, .rs = .{ .r = box, .s = s }, .p = .{ .x = box.x + 6 * s, .y = box.y + 3 * s }, .color = dvui.themeGet().color(.window, .text) }) catch {};
    dvui.refresh(null, @src(), null);
}

fn viewNode(n: u8) void {
    const node = vl.nodes[n];
    if (!node.split) return viewLeaf(n, vl.currentOf(n));
    var paned = dvui.paned(@src(), .{
        .direction = if (node.dir == .across) .horizontal else .vertical,
        .collapsed_size = 0,
        .split_ratio = &vl.nodes[n].ratio,
        .handle_size = 5,
    }, .{ .expand = .both, .id_extra = n });
    defer paned.deinit();
    // A press on the divider twice in a row: its parts evened out.
    // The divider pressed (dvui's paned takes the press, its handle 5
    // wide); let go without moving: the split's options (the grip lies
    // over the divider); pressed twice in a row: its parts evened out.
    {
        const rs = paned.data().contentRectScale();
        const across = node.dir == .across;
        const len = if (across) rs.r.w else rs.r.h;
        const line = (if (across) rs.r.x else rs.r.y) + (len - 5 * rs.s) * vl.nodes[n].ratio + 5 * rs.s;
        for (dvui.events()) |*e| {
            if (e.evt != .mouse or !e.evt.mouse.button.pointer()) continue;
            const m = e.evt.mouse;
            switch (m.action) {
                .press => {
                    const along = if (across) m.p.x else m.p.y;
                    if (!e.handled or !rs.r.contains(m.p) or @abs(along - line) > 2.5 * rs.s + 0.5) continue;
                    const now = std.Io.Clock.awake.now(dvui.io).toMilliseconds();
                    divider_held = n;
                    divider_ratio = vl.nodes[n].ratio;
                    // A press soon after a click (not a drag): a double-click.
                    if (divider_press.node == n and now - divider_press.ms < 400) {
                        vl.evenOut(n);
                        divider_press = .{};
                        divider_menu = null;
                        divider_twice = true;
                    } else divider_twice = false;
                },
                .release => if (divider_held == n) {
                    const clicked = vl.nodes[n].ratio == divider_ratio;
                    if (!divider_twice and clicked) {
                        openDividerMenu(n);
                        divider_press = .{ .node = n, .ms = std.Io.Clock.awake.now(dvui.io).toMilliseconds() };
                    } else divider_press = .{};
                    divider_twice = false;
                    divider_held = null;
                },
                else => {},
            }
        }
    }
    if (paned.showFirst()) viewNode(node.first);
    if (paned.showSecond()) viewNode(node.second);
    dividerGrip(n, paned.data().contentRect());
}

/// The divider a press holds (being dragged), and the last press on one,
/// for double-clicks.
var divider_held: ?u8 = null;
var divider_press: struct { node: u8 = docviews.none, ms: i64 = 0 } = .{};
/// The divider's share when pressed (unchanged at release: a click), and
/// whether the press was a double-click's second.
var divider_ratio: f32 = 0;
var divider_twice = false;
/// The split whose options are shown (the grip's pop-up), and where.
pub var divider_menu: ?u8 = null;
var divider_from: [docviews.max_nodes]dvui.Rect.Natural = @splat(.{});

/// Split `n`'s grip, on its divider: within the tab strips when side by
/// side, at the middle when stacked. A click shows the split's options;
/// the divider itself drags.
fn dividerGrip(n: u8, area: dvui.Rect) void {
    const nd = vl.nodes[n];
    // Where the divider takes a press (dvui's paned, handle 5: its gap
    // shared out by the ratio, then a little on).
    const at = (if (nd.dir == .across) area.w else area.h) - 5;
    const line = at * nd.ratio + 4;
    const r: dvui.Rect = if (nd.dir == .across)
        .{ .x = line - 8, .y = 3, .w = 16, .h = tab_strip_h - 7 }
    else
        .{ .x = area.w / 2 - 14, .y = line - 7, .w = 28, .h = 14 };
    const tag = uniqueTag("views.divider");
    recordDrawn(tag, @as(i32, n) + 1);
    var bw: dvui.ButtonWidget = undefined;
    bw.init(@src(), .{}, .{ .rect = r, .id_extra = n, .tag = tag, .background = true, .padding = .all(0), .margin = .all(0), .color_fill = .{ .color = colors.titlebar }, .border = .all(1), .color_border = .{ .color = colors.edge.opacity(0.5) } });
    bw.processEvents();
    bw.drawBackground();
    dvui.icon(@src(), "Split options", if (nd.dir == .across) dvui.entypo.dots_three_vertical else dvui.entypo.dots_three_horizontal, .{ .fill_color = .{ .color = dvui.themeGet().color(.control, .text).opacity(0.7) } }, .{ .expand = .both, .gravity_x = 0.5, .gravity_y = 0.5, .padding = .all(2) });
    if (bw.clicked()) pushButtonEvent(tag, @as(i32, n) + 1);
    const rs = bw.data().borderRectScale().r;
    divider_from[n] = rs.toNatural();
    dvui.tooltip(@src(), .{ .active_rect = rs }, "{s}", .{ui_labels.tip("views.divider", false)}, .{ .id_extra = n });
    bw.deinit();
    // From the frame after it was asked for: the click that asked would
    // close it (a press outside a pop-up).
    if (divider_menu == n and divider_menu_frame != dvui.frameTimeNS()) dividerMenu(n);
}

/// Shows split `n`'s options (taking the keys: Esc closes them).
fn openDividerMenu(n: ?u8) void {
    divider_menu = n;
    divider_menu_new = n != null;
    divider_menu_frame = dvui.frameTimeNS();
    dvui.refresh(null, @src(), null);
}
var divider_menu_new = false;
var divider_menu_frame: i128 = 0;

fn dividerMenuClosed(_: *anyopaque, _: dvui.MenuWidget.CloseReason) void {
    divider_menu = null;
}

/// Split `n`'s options: swap its sides, even it out, turn it.
fn dividerMenu(n: u8) void {
    const prev_root = dvui.MenuWidget.Root.set(.{ .ptr = @ptrCast(&divider_menu), .close = dividerMenuClosed });
    defer _ = dvui.MenuWidget.Root.set(prev_root);
    var fm = menus.floatingMenu(@src(), .{ .from = divider_from[n], .style = .popup }, .{ .id_extra = n });
    defer fm.deinit();
    if (divider_menu_new) {
        dvui.focusSubwindow(fm.data().id, null);
        divider_menu_new = false;
    }
    const turn_label = if (vl.nodes[n].dir == .across) "Stacked" else "Side by side";
    inline for (.{ "views.swap", "views.even-out", "views.turn" }, 0..) |id, i| {
        const tag = uniqueTag(id);
        recordDrawn(tag, @as(i32, n) + 1);
        var bw: dvui.ButtonWidget = undefined;
        bw.init(@src(), .{}, .{ .expand = .horizontal, .id_extra = i, .tag = tag, .margin = .all(1), .padding = .{ .x = 8, .w = 8, .y = 3, .h = 4 } });
        bw.processEvents();
        bw.drawBackground();
        dvui.labelNoFmt(@src(), if (i == 2) turn_label else comptime elements.get(id).label, .{}, .{ .padding = .all(0), .margin = .all(0) });
        if (bw.clicked()) pushButtonEvent(tag, @as(i32, n) + 1);
        bw.drawFocus();
        bw.deinit();
    }
}

/// The split a button's argument means: split `arg - 1`; 0, the one
/// holding the active view's window.
fn argSplit(arg: i32) ?u8 {
    if (arg > 0) {
        const n: u8 = @intCast(arg - 1);
        return if (n < docviews.max_nodes and vl.nodes[n].split) n else null;
    }
    return vl.splitOf(vl.active);
}

/// A tab strip's height, logical: fixed, so what lies over the views
/// knows it before the strips are drawn.
const tab_strip_h: f32 = 28;

/// A tab's underline: under the tab's box, over the strip's hairline;
/// the accent's, thicker, for the active view's tab, a grey for another
/// view's shown tab (the owner, 2026-12-05).
fn tabUnderline(tab: dvui.Rect.Physical, strip: dvui.Rect.Physical, active: bool) void {
    const s = dvui.windowNaturalScale();
    const h = (if (active) @as(f32, 3) else 2) * s;
    const base = strip.y + strip.h;
    const r: dvui.Rect.Physical = .{ .x = tab.x, .y = base - h, .w = tab.w, .h = h };
    r.fill(.square, .{ .color = .{ .color = if (active) colors.accent else colors.chrome_muted.opacity(0.55) } });
}

/// The icon (in the icon files) of the kind of space view `v` shows:
/// drawn on its tab before its name (the owner, 2026-12-09).
fn spaceIconName(v: u8) []const u8 {
    return switch (vl.views[v].kind) {
        .home => "space-project",
        .extension => "extensions",
        .settings => "space-settings",
        .sheet => "space-sheet",
        .manufacture => "space-manufacture",
        .canvas => blk: {
            const was = doc.cur_part;
            _ = doc.enterViewPart(v);
            defer doc.switchPart(was);
            const space = viewSpace(v);
            const spaces = doc.state.model.spaces.items;
            if (space < spaces.len and doc.state.model.sketchIndex(spaces[space].home) != null) break :blk "space-sketch";
            break :blk "space-canvas";
        },
    };
}

/// View `v`'s space icon, before its name on its tab; `faint` on a tab
/// not shown.
fn tabIcon(v: u8, leaf: u8, faint: bool) void {
    const side: f32 = 16;
    var ic = dvui.box(@src(), .{}, .{ .id_extra = @as(usize, leaf) * 64 + v, .min_size_content = .{ .w = side, .h = side }, .max_size_content = .size(.{ .w = side, .h = side }), .gravity_y = 0.5, .margin = .{ .x = 1, .w = 1 } });
    defer ic.deinit();
    const name = spaceIconName(v);
    const c = iconfile.get(name) orelse return;
    const scheme: iconfile.Scheme = if (dvui.themeGet().dark) .dark else .own;
    const ink = iconfile.schemeInk(c, scheme) orelse colors.chrome_ink;
    const mod = display.fix(dvui.Color.white);
    _ = iconfile.drawIn(name, ic.data().contentRectScale().r, display.fix(ink), if (faint) mod.opacity(0.6) else mod, scheme);
}

/// When and which tab was last clicked, for double-clicks.
var tab_click: struct { view: u8 = docviews.none, ms: i64 = 0 } = .{};

/// A split: its tabs, then the view chosen, `shown`.
fn viewLeaf(leaf: u8, shown: u8) void {
    var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .both, .id_extra = leaf });
    defer col.deinit();
    {
        var strip = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .min_size_content = .{ .h = tab_strip_h - 1 }, .max_size_content = .{ .w = dvui.max_float_safe, .h = tab_strip_h - 1 }, .background = true, .color_fill = .{ .color = colors.titlebar }, .border = .{ .h = 1 }, .color_border = .{ .color = colors.hairline } });
        defer strip.deinit();
        const n = vl.nodes[leaf];
        leaf_strip[leaf] = strip.data().borderRectScale().r;
        leaf_drawn[leaf] = true;
        const at_left = strip.data().rect.x <= 0.5 and @abs(strip.data().borderRectScale().r.x / dvui.windowNaturalScale() - region_rect.x) < 1;
        const tab_font = dvui.Font.theme(.body).larger(-1);
        // The window's tabs in their own order (Mnemopyx, 2026-12-15: the
        // tab chosen stays where it is, never moved to the front): the
        // one shown a surface, the active view's tinted and underlined in
        // the accent, its name, then ▾ for the window's other tabs and the
        // document's contexts (Ctrl+E), then ×; the others faint, where
        // there is room: a click shows one.
        const listed = n.tabList();
        const in_list = for (listed) |v| {
            if (v == shown) break true;
        } else false;
        var order_buf: [docviews.max_views + 1]u8 = undefined;
        var order_n: usize = 0;
        if (!in_list) {
            order_buf[0] = shown;
            order_n = 1;
        }
        for (listed) |v| {
            order_buf[order_n] = v;
            order_n += 1;
        }
        for (order_buf[0..order_n], 0..) |v, k| {
            if (v == shown) {
                {
                    const is_active = vl.open[shown] and shown == vl.active;
                    var tab = dvui.box(@src(), .{ .dir = .horizontal }, .{
                        .expand = .vertical,
                        .margin = .{ .x = if (at_left and k == 0) 0 else 4 },
                        .padding = .{ .x = 4, .w = 4, .y = 0, .h = 0 },
                        .background = vl.open[shown],
                        .color_fill = .{ .color = if (is_active) colors.accent_tint else colors.surface },
                    });
                    defer tab.deinit();
                    tabHit(shown, leaf, tab.data().borderRectScale().r);
                    // × at the left, small, balancing the ▾ at the right (the
                    // owner, 2026-12-05).
                    if (vl.open[shown]) tabClose(shown, leaf, false);
                    if (vl.open[shown]) tabIcon(shown, leaf, false);
                    var lb: [96]u8 = undefined;
                    const label = if (vl.open[shown]) viewLabel(&lb, shown) else "";
                    const shown_font = tab_font.withWeight(.bold);
                    // Room for descenders: no margin, a little padding below.
                    if (dvui.labelClick(@src(), "{s}", .{label}, .{}, .{ .font = if (view_preview[shown]) shown_font.withStyle(.italic) else shown_font, .gravity_y = 0.5, .margin = .all(0), .padding = .{ .x = 2, .w = 2, .y = 1, .h = 3 }, .color_text = .{ .color = colors.chrome_ink } })) {
                        const now = std.Io.Clock.awake.now(dvui.io).toMilliseconds();
                        if (tab_click.view == shown and now - tab_click.ms < 400) {
                            // A preview's: kept; a kept tab's: the region filled.
                            if (view_preview[shown]) view_preview[shown] = false else vl.toggleMaximize(shown);
                            tab_click = .{};
                        } else tab_click = .{ .view = shown, .ms = now };
                        if (shown != vl.active) view_to_activate = shown else vl.select(shown);
                    }
                    stripIcon(@src(), .caret_down, "views.add", @as(i32, shown) + 1, leaf, &tab_add_from[leaf]);
                    if (vl.open[shown]) tabUnderline(tab.data().borderRectScale().r, strip.data().borderRectScale().r, is_active);
                }
                // A paged context: its page, and flipping.
                if (vl.open[shown]) pageControl(shown, leaf);
                continue;
            }
            var lb: [96]u8 = undefined;
            const label = viewLabel(&lb, v);
            const f = if (view_preview[v]) tab_font.withStyle(.italic) else tab_font;
            var other = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = k, .gravity_y = 0.5, .margin = .{ .x = if (at_left and k == 0) 0 else 4 }, .padding = .{ .x = 4, .w = 8 } });
            defer other.deinit();
            tabHit(v, leaf, other.data().borderRectScale().r);
            tabClose(v, leaf, true);
            tabIcon(v, leaf, true);
            if (dvui.labelClick(@src(), "{s}", .{label}, .{}, .{ .font = f, .id_extra = k, .gravity_y = 0.5, .margin = .all(0), .padding = .{ .x = 2, .w = 2, .y = 1, .h = 3 }, .color_text = .{ .color = colors.chrome_muted } })) {
                if (v != vl.active) view_to_activate = v else vl.select(v);
            }
        }
        _ = dvui.spacer(@src(), .{ .expand = .horizontal });
        stripIcon(@src(), .square_split_horizontal, "views.split-across", @as(i32, shown) + 1, leaf, null);
    }
    if (tab_add_leaf == leaf) tabAddPopup(leaf);
    {
        const whole = col.data().borderRectScale().r;
        const top = leaf_strip[leaf].y + leaf_strip[leaf].h;
        leaf_body[leaf] = .{ .x = whole.x, .y = top, .w = whole.w, .h = @max(0, whole.y + whole.h - top) };
    }
    if (!vl.open[shown]) return;
    switch (vl.views[shown].kind) {
        .canvas => canvas_view.canvasView(shown),
        .home => homeView(),
        .extension => extensionView(shown),
        .settings => settings_view.view(shown),
        .sheet, .manufacture => {
            const was = doc.cur_part;
            if (!doc.enterViewPart(shown)) return;
            defer doc.switchPart(was);
            if (vl.views[shown].kind == .sheet) sheet_view.sheetView(shown) else manufacture_view.manufactureView(shown);
        },
    }
}

/// A window's strip button (`id`, an action of the registry), its tooltip
/// saying its key; `rect_out` takes where it was drawn.
fn stripIcon(src: std.builtin.SourceLocation, comptime i: icons.Icon, comptime id: []const u8, arg: i32, leaf: u8, rect_out: ?*dvui.Rect.Natural) void {
    const tip = if ((comptime elements.get(id)).tip.len > 0) ui_labels.tip(id, false) else ui_labels.get(id);
    const tag = uniqueTag(id);
    recordDrawn(tag, arg);
    var tb: [96]u8 = undefined;
    var kb: [48]u8 = undefined;
    const full = if (ribbon_pane.badgeText(&kb, id, 0)) |sc| std.fmt.bufPrint(&tb, "{s} ({s})", .{ tip, sc }) catch tip else tip;
    var alt = false;
    const ink = colors.chrome_ink;
    if (icons.button(src, i, full, .{ .size = 15, .id_extra = leaf, .rect_out = rect_out, .opts = .{ .gravity_y = 0.5, .padding = .all(3), .margin = .{ .x = 2, .w = 2 }, .tag = tag, .color_fill = .{ .color = ink.opacity(0) }, .color_fill_hover = .{ .color = ink.opacity(0.1) }, .color_fill_press = .{ .color = ink.opacity(0.18) }, .border = .all(0) } })) {
        alt = dvui.currentWindow().modifiers.alt();
        // Alt: the other way (a split stacked).
        pushButtonEvent(tag, arg | if (alt) @as(i32, 0x100) else 0);
    }
}

/// A tab's ×: closes view `v` through the registered `views.close` action
/// (its argument the view, plus one). Faint on a faint tab, full under the
/// pointer; drawn beside the label, outside the tab's drag area.
fn tabClose(v: u8, leaf: u8, faint: bool) void {
    const id = "views.close";
    const tag = uniqueTag(id);
    const arg = @as(i32, v) + 1;
    recordDrawn(tag, arg);
    var tb: [96]u8 = undefined;
    var kb: [48]u8 = undefined;
    const tip = ui_labels.get(id);
    const full = if (ribbon_pane.badgeText(&kb, id, 0)) |sc| std.fmt.bufPrint(&tb, "{s} ({s})", .{ tip, sc }) catch tip else tip;
    const text = colors.chrome_ink;
    if (icons.button(@src(), .x, full, .{
        .size = 11,
        .id_extra = @as(usize, leaf) * 64 + v,
        .line = if (faint) text.opacity(0.45) else text.opacity(0.75),
        // No tone at this size: the line alone reads as a ×, not a box.
        .tone = text.opacity(0),
        .opts = .{ .gravity_y = 0.5, .padding = .all(2), .margin = .{ .x = 0, .w = 2 }, .color_fill = .{ .color = text.opacity(0) }, .color_fill_hover = .{ .color = text.opacity(0.12) }, .color_fill_press = .{ .color = text.opacity(0.22) }, .border = .all(0), .tag = tag },
    })) pushButtonEvent(tag, arg);
}

/// How many pages view `v`'s context has: 0 or 1 for one without pages
/// (every context today; paged documents, frames as ordered pages, are to
/// come).
fn pageCount(v: u8) u32 {
    _ = v;
    return 0;
}

/// A paged context's page and its flipping, after the window's tab: ‹ n / m ›.
fn pageControl(v: u8, leaf: u8) void {
    const n_pages = pageCount(v);
    if (n_pages < 2) return;
    const p = @min(vl.views[v].page, n_pages - 1);
    stripIcon(@src(), .caret_down, "views.page-prev", @as(i32, v) + 1, leaf, null);
    dvui.label(@src(), "{d} / {d}", .{ p + 1, n_pages }, .{ .gravity_y = 0.5, .font = dvui.Font.theme(.body).larger(-2), .id_extra = leaf });
    stripIcon(@src(), .caret_down, "views.page-next", @as(i32, v) + 1, leaf, null);
}

/// View `v` flipped `by` pages (to the first or last when `ends`).
fn flipPage(v: u8, forward: bool, ends: bool) void {
    const n_pages = pageCount(v);
    if (n_pages < 2) return;
    const p = &vl.views[v].page;
    if (ends) {
        p.* = if (forward) n_pages - 1 else 0;
    } else if (forward) {
        p.* = @min(p.* + 1, n_pages - 1);
    } else if (p.* > 0) p.* -= 1;
    dvui.refresh(null, @src(), null);
}

/// The + pop-up: the window (a leaf of the split tree) it adds to, or
/// null when it is closed; its filter, typed.
pub var tab_add_leaf: ?u8 = null;
var tab_add_new = false;
var tab_add_filter: [64]u8 = @splat(0);
/// Where each window's + was last drawn: the pop-up hangs from it.
var tab_add_from: [docviews.max_nodes]dvui.Rect.Natural = @splat(.{});

/// A context a view can show: what, its name, and its group in the
/// pop-up (0 canvas and frames, 1 legend sheets, 2 manufacturing plans).
const ViewContext = struct { view: docviews.View, space: usize = 0, name: []const u8, group: u2 };

const context_groups = [_][]const u8{ "Canvas and frames", "Sheets", "Manufacturing plans", "Sketches" };

/// The document's contexts, in the pop-up's order.
fn viewContexts(out: []ViewContext) []ViewContext {
    var n: usize = 0;
    const spaces = doc.state.model.spaces.items;
    if (spaces.len == 0) {
        out[0] = .{ .view = .{}, .name = "Worksheet", .group = 0 };
        n = 1;
    } else for (spaces, 0..) |sp, i| {
        if (n == out.len) break;
        if (sp.own()) continue;
        out[n] = .{ .view = .{ .target = @backingInt(sp.id) }, .space = i, .name = if (i == 0) "Canvas" else doc.state.model.nameOf(sp), .group = 0 };
        n += 1;
    }
    for (doc.state.model.sheets.items) |sh| {
        if (n == out.len) break;
        out[n] = .{ .view = .{ .kind = .sheet, .target = @backingInt(sh.id) }, .name = sh.name, .group = 1 };
        n += 1;
    }
    for (doc.state.model.plans.items) |pl| {
        if (n == out.len) break;
        out[n] = .{ .view = .{ .kind = .manufacture, .target = @backingInt(pl.id) }, .name = pl.name, .group = 2 };
        n += 1;
    }
    // Sketches' own spaces (`Space.home`).
    for (spaces, 0..) |sp, i| {
        if (n == out.len) break;
        const ski = doc.state.model.sketchIndex(sp.home) orelse continue;
        const name = std.fmt.allocPrint(dvui.currentWindow().arena(), "Sketch: {s}", .{doc.state.model.nameOf(doc.state.model.sketches.items[ski])}) catch continue;
        out[n] = .{ .view = .{ .target = @backingInt(sp.id) }, .space = i, .name = name, .group = 3 };
        n += 1;
    }
    return out[0..n];
}

/// The tab of window `leaf` showing context `c`, if it has one.
fn tabShowing(leaf: u8, c: ViewContext) ?u8 {
    for (vl.nodes[leaf].tabList()) |t| {
        if (vl.views[t].kind != c.view.kind) continue;
        if (if (c.view.kind == .canvas) viewSpace(t) == c.space else vl.views[t].target == c.view.target) return t;
    }
    return null;
}

/// Shows context `c` in window `leaf`: its tab there, else a new one.
fn addToWindow(leaf: u8, c: ViewContext) void {
    _ = openInWindow(leaf, c.view, c.space, false);
}

fn tabAddClosed(_: *anyopaque, _: dvui.MenuWidget.CloseReason) void {
    tab_add_leaf = null;
}

/// Whether `name` has `filter` in it, case aside.
fn filterMatches(name: []const u8, filter: []const u8) bool {
    return filter.len == 0 or std.ascii.findIgnoreCase(name, filter) != null;
}

/// The + pop-up of window `leaf`: a filter (Enter: the first match), then
/// the contexts by group, those already in its tabs marked.
fn tabAddPopup(leaf: u8) void {
    const prev_root = dvui.MenuWidget.Root.set(.{ .ptr = @ptrCast(&tab_add_leaf), .close = tabAddClosed });
    defer _ = dvui.MenuWidget.Root.set(prev_root);
    var fm = menus.floatingMenu(@src(), .{ .from = tab_add_from[leaf], .style = .popup }, .{ .min_size_content = .{ .w = 240 } });
    defer fm.deinit();
    var buf: [128]ViewContext = undefined;
    const all = viewContexts(&buf);
    const filter_tag = uniqueTag("views.filter");
    checkElement(filter_tag, .field, "Find a space");
    var te = dvui.textEntry(@src(), .{ .text = .{ .buffer = &tab_add_filter }, .placeholder = "Find a space" }, .{ .expand = .horizontal, .tag = filter_tag });
    if (tab_add_new) {
        dvui.focusSubwindow(fm.data().id, null);
        dvui.focusWidget(te.data().id, fm.data().id, null);
        tab_add_new = false;
    }
    const filter = std.mem.trim(u8, te.textGet(), " ");
    const enter = te.enter_pressed;
    te.deinit();
    // This window's tabs: shown by a click, taken off by ×.
    var first_tab: ?u8 = null;
    {
        const tabs = vl.nodes[leaf].tabList();
        const cur = vl.currentOf(leaf);
        var any = false;
        for (tabs, 0..) |t, k| {
            var lb: [96]u8 = undefined;
            const name = viewLabel(&lb, t);
            if (!filterMatches(name, filter)) continue;
            if (!any) {
                dvui.labelNoFmt(@src(), "This view", .{}, .{ .id_extra = 2000, .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = dvui.themeGet().color(.control, .text).opacity(0.6) }, .margin = .{ .x = 4, .y = 6 } });
                any = true;
            }
            if (first_tab == null and t != cur) first_tab = t;
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 3000 + k });
            defer row.deinit();
            const tag = listTag("views.tabs", name);
            recordDrawn(tag, t);
            var bw: dvui.ButtonWidget = undefined;
            bw.init(@src(), .{}, .{ .expand = .horizontal, .id_extra = k, .tag = tag, .margin = .all(1), .padding = .{ .x = 6, .w = 6, .y = 3, .h = 4 } });
            bw.processEvents();
            bw.drawBackground();
            var tb: [112]u8 = undefined;
            const text = std.fmt.bufPrint(&tb, "{s}{s}{s}", .{ if (t == cur) "•  " else "    ", name, if (view_preview[t]) "  (preview)" else "" }) catch name;
            dvui.labelNoFmt(@src(), text, .{}, .{ .gravity_y = 0.5, .padding = .all(0), .margin = .all(0), .font = if (view_preview[t]) dvui.Font.theme(.body).withStyle(.italic) else null });
            if (bw.clicked()) pushButtonEvent(tag, t);
            bw.drawFocus();
            bw.deinit();
            if (tabs.len > 1 or vl.views[t].kind != .canvas) keyIcon(@src(), "remove-from-tabs", dvui.entypo.cross, @as(i32, t) + 1, .{ .min_size_content = .{ .w = 9, .h = 9 }, .padding = .all(3), .gravity_y = 0.5, .background = false, .border = .all(0), .id_extra = k, .tag = uniqueTag("views.close") });
        }
        if (any) _ = dvui.separator(@src(), .{ .expand = .horizontal, .margin = .{ .y = 4, .h = 2 }, .id_extra = 2001 });
    }
    var first: ?usize = null;
    var group: ?u2 = null;
    for (all, 0..) |c, i| {
        if (!filterMatches(c.name, filter)) continue;
        if (first == null) first = i;
        if (group != c.group) {
            group = c.group;
            dvui.labelNoFmt(@src(), context_groups[c.group], .{}, .{ .id_extra = 1000 + @as(usize, c.group), .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = dvui.themeGet().color(.control, .text).opacity(0.6) }, .margin = .{ .x = 4, .y = 6 } });
        }
        var lb: [96]u8 = undefined;
        const label = std.fmt.bufPrint(&lb, "{s}{s}", .{ if (tabShowing(leaf, c) != null) "•  " else "    ", c.name }) catch c.name;
        // A row, its name from the left (a list, not a button's centre).
        const tag = listTag("views.contexts", c.name);
        recordDrawn(tag, @intCast(i));
        var bw: dvui.ButtonWidget = undefined;
        bw.init(@src(), .{}, .{ .expand = .horizontal, .id_extra = i, .tag = tag, .margin = .all(1), .padding = .{ .x = 6, .w = 6, .y = 3, .h = 4 } });
        bw.processEvents();
        bw.drawBackground();
        dvui.labelNoFmt(@src(), label, .{}, .{ .gravity_y = 0.5, .padding = .all(0), .margin = .all(0) });
        if (bw.clicked()) pushButtonEvent(tag, @intCast(i));
        bw.drawFocus();
        bw.deinit();
    }
    if (first == null) dvui.labelNoFmt(@src(), "Nothing by that name", .{}, .{ .margin = .{ .x = 4, .y = 4 } });
    // The other open parts: one shown here, side by side with this one's
    // views (the owner, 2026-11-28).
    var other_parts = false;
    for (doc.open_parts.items, 0..) |op, j| {
        if (j == doc.cur_part or !filterMatches(partName(j), filter)) continue;
        if (!other_parts) {
            other_parts = true;
            dvui.labelNoFmt(@src(), "Other parts", .{}, .{ .id_extra = 2003, .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = dvui.themeGet().color(.control, .text).opacity(0.6) }, .margin = .{ .x = 4, .y = 6 } });
        }
        const tag = listTag("views.parts", partName(j));
        recordDrawn(tag, @intCast(op.id));
        var bw: dvui.ButtonWidget = undefined;
        bw.init(@src(), .{}, .{ .expand = .horizontal, .id_extra = 4000 + j, .tag = tag, .margin = .all(1), .padding = .{ .x = 6, .w = 6, .y = 3, .h = 4 } });
        bw.processEvents();
        bw.drawBackground();
        var lb: [96]u8 = undefined;
        dvui.labelNoFmt(@src(), std.fmt.bufPrint(&lb, "    {s}", .{partName(j)}) catch "", .{}, .{ .gravity_y = 0.5, .padding = .all(0), .margin = .all(0) });
        if (bw.clicked()) pushButtonEvent(tag, @intCast(op.id));
        bw.drawFocus();
        bw.deinit();
    }
    if (doc.state.model.spaces.items.len > 0) {
        const saved_group = pushGroup("views");
        defer popGroup(saved_group);
        _ = dvui.separator(@src(), .{ .expand = .horizontal, .margin = .{ .y = 4, .h = 2 }, .id_extra = 2002 });
        keyButton(@src(), "new-sketch", 0, .{ .expand = .horizontal });
    }
    if (enter) {
        if (first_tab != null and filter.len > 0) {
            tab_add_leaf = null;
            activateView(first_tab.?);
        } else if (first) |i| {
            tab_add_leaf = null;
            addToWindow(leaf, all[i]);
        }
    }
}

/// A new canvas view beside the active view (`dir`), looking where the
/// canvas looks.
fn splitView(dir: docviews.Dir) void {
    const from = vl.active;
    const look = doc.state.view;
    const space = doc.shown_space;
    const kind = vl.views[from].kind;
    const target = vl.views[from].target;
    // A sheet's: another view of the sheet; a canvas's: of its space.
    const nv = vl.split(from, dir, if (kind == .sheet) .{ .kind = .sheet, .target = target, .part = doc.curPartId() } else .{ .target = spaceTarget(space), .part = doc.curPartId() }) orelse {
        tell("No more viewports fit. ");
        return;
    };
    vl.active = from;
    if (kind == .canvas) {
        view_slots[nv] = .{ .view = look, .space = space };
        view_slots[nv].view.fit = null;
    }
    activateView(nv);
}

/// Opens `view` beside the active view, side by side, and makes it
/// active; or, when one already shows it, makes that one active.
pub fn openBeside(view: docviews.View) void {
    var buf: [docviews.max_views]u8 = undefined;
    const have = vl.viewsOf(doc.curPartId(), view.kind, view.target, &buf);
    if (have.len > 0) {
        activateView(have[0]);
        return;
    }
    // Another window's preview gives way to it; else a new window.
    const here = vl.leafOf(vl.active);
    for (vl.nodes, 0..) |nd, k| {
        const leaf: u8 = @intCast(k);
        if (!nd.used or nd.split or leaf == here) continue;
        if (previewIn(leaf) != null) {
            _ = openInWindow(leaf, view, 0, true);
            return;
        }
    }
    const from = vl.active;
    const nv = vl.split(from, .across, view) orelse {
        tell("No more viewports fit. ");
        return;
    };
    vl.views[nv].part = doc.curPartId();
    vl.active = from;
    view_preview[nv] = true;
    doc.preview_steps = doc.hist.stepCount();
    activateView(nv);
}

pub fn closeView(v: u8) void {
    // In its part's terms: the canvas's state its part's.
    _ = doc.enterViewPart(v);
    // The last may close too (the owner, 2026-12-05: content does not live
    // in views); the region then shows the empty state, the Browser held in.
    // The view taking its place where it was, else any other.
    var next: ?u8 = null;
    if (vl.leafOf(v)) |leaf| {
        for (vl.nodes[leaf].tabList()) |t| if (t != v) {
            next = t;
            break;
        };
    }
    if (next == null) for (0..docviews.max_views) |k| {
        const j: u8 = @intCast(k);
        if (vl.open[j] and j != v) {
            next = j;
            break;
        }
    };
    if (v == doc.canvas_owner) {
        // Its state goes to another canvas view, if there is one.
        var heir: u8 = docviews.none;
        if (next != null and vl.views[next.?].kind == .canvas and doc.partView(next.?)) {
            heir = next.?;
        } else for (0..docviews.max_views) |k| {
            const j: u8 = @intCast(k);
            if (doc.partView(j) and j != v and vl.views[j].kind == .canvas) {
                heir = j;
                break;
            }
        }
        if (heir != docviews.none) takeCanvas(heir) else doc.canvas_owner = docviews.none;
    }
    if (view_slots[v].flat) |*f| f.arena.deinit();
    view_slots[v] = .{};
    view_preview[v] = false;
    const was_active = v == vl.active;
    _ = vl.close(v);
    if (was_active) if (next) |to| activateView(to);
}

/// Shows space `space` in a view filling the region: one already showing
/// it, else a new tab beside the active view. Again: the splits back.
pub fn showSpaceViewport(space: usize) void {
    const target = spaceTarget(space);
    for (0..docviews.max_views) |k| {
        const j: u8 = @intCast(k);
        if (!doc.partView(j) or vl.views[j].kind != .canvas) continue;
        if (viewSpace(j) == space) {
            activateView(j);
            vl.toggleMaximize(j);
            return;
        }
    }
    const leaf = vl.leafOf(vl.active) orelse return;
    const nv = openInWindow(leaf, .{ .target = target }, space, true) orelse return;
    vl.toggleMaximize(nv);
}

/// Whether GRAVEN_SHEET has been looked at (see `frame`).
pub var env_sheet_opened = false;
var env_palette_done = false;
var env_sheet_frames: u8 = 0;
pub var status_name_buf: [64]u8 = undefined;

var track_turn_done = false;
/// New sketch asked for from the canvas: made at the next frame's start.
var new_sketch_pending = false;
/// The panel whose top face the new sketch is drawn on (N with a panel
/// that has depth as the context), if it is on one.
var new_sketch_on: ?usize = null;
/// A sketch to edit, asked for from a view of it: its own space opened
/// at the next frame's start.
pub var open_sketch_pending: ?usize = null;
/// The style for text put in a track that has none: "Label", 3 mm cap
/// height in the legend font, made the first time it is needed.
pub fn labelStyle() !layout.model.StyleId {
    return labelStyleIn(null);
}

/// As `labelStyle`, making the style (when it has to) as part of the step
/// merged under `key`.
pub fn labelStyleIn(key: ?u64) !layout.model.StyleId {
    if (doc.state.label_style) |s| return s;
    const s = if (key) |k| try actM(k, .addStyle, .{ "Label", .{ .cap_height = 3 } }) else try act(.addStyle, .{ "Label", .{ .cap_height = 3 } });
    doc.state.label_style = s;
    return s;
}

/// Ruler depth, logical pixels.
pub const ruler_size = 24;

const manufacture = layout.model.manufacture;
const ObjectId = layout.model.ObjectId;

pub fn opKey(plan: ObjectId, i: usize) u64 {
    return mergeKey(.{ "operation shown", plan, i });
}

pub fn opShown(plan: ObjectId, i: usize) bool {
    return !doc.op_hidden.contains(opKey(plan, i));
}

/// A dropdown row: `label`, then `names`; the entry chosen when it
/// changes.
/// A closed track's Properties (plan 7): where its area is, its path,
/// depth, where its flow starts and which way it runs, which edge its
/// pieces' bottoms are on, and how its pieces fit.
fn closedTrackProperties(parent: Parent, ri: usize, region: layout.model.TileRegion, g: layout.model.Ring) void {
    const key = mergeKey(.{ "closed track", parent, ri });
    propText(asElement("track.kind"), "{s}", .{"closed track: its pieces round its path"}, 130);
    if (canvas_grids.numberProp(asElement("track.origin.across"), doc.state.model.posOf(region).x, -100000, 100000, 2)) |v| actM(mergeKey(.{ "track at", parent, ri }), .moveRegion, .{ parent, ri, geom.Point{ .x = v, .y = doc.state.model.posOf(region).y } }) catch {};
    if (canvas_grids.numberProp(asElement("track.origin.up"), doc.state.model.posOf(region).y, -100000, 100000, 21)) |v| actM(mergeKey(.{ "track at", parent, ri }), .moveRegion, .{ parent, ri, geom.Point{ .x = doc.state.model.posOf(region).x, .y = v } }) catch {};
    if (canvas_grids.numberProp(asElement("track.ring.width"), region.w, 1, 100000, 140)) |v| actM(key, .setRegionSize, .{ parent, ri, v, region.h }) catch tell("Too small for its depth. ");
    if (canvas_grids.numberProp(asElement("track.ring.height"), region.h, 1, 100000, 141)) |v| actM(key, .setRegionSize, .{ parent, ri, region.w, v }) catch tell("Too small for its depth. ");
    var next = g;
    var changed = false;
    const shapes = [_][]const u8{ "Rectangle", "Ellipse", "Path (its points)" };
    if (choiceRow(asElement("track.ring.shape"), if (g.shape == .path) &shapes else shapes[0..2], @backingInt(g.shape), 142)) |c| {
        next.shape = @fromBackingInt(@intCast(c));
        changed = true;
    }
    if (canvas_grids.numberProp(asElement("track.ring.depth"), g.depth, 0.1, 10000, 143)) |v| {
        next.depth = v;
        changed = true;
    }
    if (canvas_grids.numberProp(asElement("track.ring.start"), @floatFromInt(g.start), 0, 1000, 144)) |v| {
        next.start = @intFromFloat(@round(v));
        changed = true;
    }
    const ways = [_][]const u8{ "Clockwise", "Anticlockwise" };
    if (choiceRow(asElement("track.ring.direction"), &ways, if (g.clockwise) 0 else 1, 145)) |c| {
        next.clockwise = c == 0;
        changed = true;
    }
    const faces = [_][]const u8{ "Outer edge (read from outside)", "Inner edge" };
    if (choiceRow(asElement("track.ring.facing"), &faces, @backingInt(g.facing), 146)) |c| {
        next.facing = @fromBackingInt(@intCast(c));
        changed = true;
    }
    if (changed) actM(key, .setRing, .{ parent, ri, next }) catch tell("That ring cannot be used. ");
    propText(asElement("track.items"), "{d}", .{doc.state.model.flowItems(parent, ri).len}, 8);
    if (region.prototype) |pid| if (doc.state.model.protoIndex(pid) != null) propText(asElement("track.prototype"), "{s}", .{doc.state.model.nameOf(doc.state.model.proto(pid))}, 6);
    if (placedOf(parent)) |pl| for (pl.issues) |i| {
        if (i.region != ri) continue;
        if (i.kind == .ring_uneven) propText(asElement("track.ring.issue"), "{d:.0} left over after sharing the sides evenly", .{i.amount}, 147);
        if (i.kind == .ring_short) propText(asElement("track.ring.issue"), "{s}", .{"fewer pieces than corners, or a side too short"}, 148);
    };
}

pub fn choiceRow(label: []const u8, names: []const []const u8, current: usize, n: usize) ?usize {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(label, @intCast(n)) });
    defer row.deinit();
    prop_plain = true;
    propName(label);
    var choice = current;
    if (!tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = title_bar.nameId(label, @intCast(n)) }) or choice == current) return null;
    return choice;
}

pub fn panelNameOf(id: ObjectId) []const u8 {
    const pi = doc.state.model.panelIndex(id) orelse return "(a panel no longer there)";
    return doc.state.model.nameOf(doc.state.model.panels.items[pi]);
}

/// What a warning says.
pub fn warningText(buf: []u8, w: manufacture.Warning) []const u8 {
    const panel = panelNameOf(w.panel);
    const op = (w.operation orelse 0) + 1;
    return switch (w.kind) {
        .no_material => std.fmt.bufPrint(buf, "{s} has no material.", .{panel}),
        .unsuited => std.fmt.bufPrint(buf, "Operation {d} on {s}: {s}.", .{ op, panel, if (w.why.len > 0) w.why else "its process does not suit the material" }),
        .colour_unavailable => return i18n.format(buf, "Operation {d}: {s} cannot be given that color on {s}'s material.", .{ op, w.layer, panel }),
        .mark_after_cut => std.fmt.bufPrint(buf, "Operation {d} marks {s} after it was cut free: it may have moved (mark first).", .{ op, panel }),
        .no_such_target => std.fmt.bufPrint(buf, "Operation {d} names {s}{s}{s}, which is not one of the plan's parts' layers.", .{ op, panel, if (w.layer.len > 0) " · " else "", w.layer }),
        .unmade_layer => std.fmt.bufPrint(buf, "{s} · {s}: no operation makes it.", .{ panel, w.layer }),
        .too_thick => std.fmt.bufPrint(buf, "Operation {d}: {s} is thicker than its process cuts.", .{ op, panel }),
        .few_passes => std.fmt.bufPrint(buf, "Operation {d}: {s} takes {d} passes to cut through; the operation has fewer.", .{ op, panel, w.passes }),
        .no_process => std.fmt.bufPrint(buf, "Operation {d} has no process.", .{op}),
    } catch "";
}

/// The document's 3D references as meshes for a bed (plan 9): z up, mm,
/// read once (`refMesh`); null where a file could not be read.
fn bedRefMeshes(ar: std.mem.Allocator, tol: f64) []const ?layout.threemf.Mesh {
    const m = &doc.state.model;
    const out = ar.alloc(?layout.threemf.Mesh, m.references3d.items.len) catch return &.{};
    for (m.references3d.items, out) |r, *o| {
        o.* = null;
        const path = mesh_jobs.refFile(ar, r);
        while (!mesh_jobs.ref_lock.tryLock()) std.atomic.spinLoopHint();
        const rm = mesh_jobs.refMesh(path, r.up, r.units.mm_per(), tol);
        mesh_jobs.ref_lock.unlock();
        const got = rm orelse continue;
        const vs = ar.alloc([3]f64, got.pos.len) catch continue;
        for (vs, got.pos) |*d, q| d.* = .{ q[0], q[1], q[2] };
        o.* = .{ .vertices = vs, .triangles = got.tris };
    }
    return out;
}

/// Plan `id`'s operation `k`'s bed (plan 9) worked out over the
/// document's current placements (this frame's arena); null when it has
/// none or its process is not an FDM printer.
pub fn bedOfOp(id: ObjectId, k: usize) ?layout.produce.Bed {
    const m = &doc.state.model;
    const pi = m.planIndex(id) orelse return null;
    const p = m.plans.items[pi];
    if (k >= p.operations.len) return null;
    const op = p.operations[k];
    const bl = op.bed orelse return null;
    const pr = m.profileById(op.process) orelse return null;
    const fdm = switch (pr.params) {
        .fdm => |f| f,
        else => return null,
    };
    const ar = dvui.currentWindow().arena();
    var placeds: std.ArrayList(*const layout.place.Placed) = .empty;
    for (0..m.spaces.items.len) |si| if (placedOf(.{ .space = si })) |pl| placeds.append(ar, pl) catch {};
    for (0..m.panels.items.len) |pn| if (placedOf(.{ .panel = pn })) |pl| placeds.append(ar, pl) catch {};
    return layout.produce.bedOf(ar, m, bl, fdm, placeds.items, bedRefMeshes(ar, p.tolerance), p.tolerance) catch null;
}

/// An FDM operation's bed layout (plan 9): the build sheets whose 3D
/// pieces it prints, laid out on the printer's bed, plate by plate.
pub fn bedEditor(id: ObjectId, p: manufacture.Plan, k: usize, n0: usize) void {
    const m = &doc.state.model;
    const ar = dvui.currentWindow().arena();
    const op = p.operations[k];
    var on = op.bed != null;
    if (tcheckbox(@src(), &on, "Lay pieces out on the bed", .{ .id_extra = n0 })) {
        const n = manufacture_view.planCopy(p);
        @constCast(n.operations)[k].bed = if (on) bl: {
            var ids: std.ArrayList(ObjectId) = .empty;
            for (m.sheets.items) |sh| if (sh.build != null) ids.append(ar, sh.id) catch {};
            break :bl manufacture.BedLayout{ .sheets = ids.items };
        } else null;
        act(.setPlan, .{ id, n }) catch {};
        return;
    }
    const bl = op.bed orelse return;
    var next = bl;
    var changed = false;
    for (m.sheets.items, 0..) |sh, j| {
        if (sh.build == null) continue;
        var in = std.mem.indexOfScalar(ObjectId, bl.sheets, sh.id) != null;
        if (tcheckbox(@src(), &in, sh.name, .{ .id_extra = n0 + 1 + j })) {
            var ids: std.ArrayList(ObjectId) = .empty;
            for (bl.sheets) |sid| if (sid != sh.id) ids.append(ar, sid) catch {};
            if (in) ids.append(ar, sh.id) catch {};
            next.sheets = ids.items;
            changed = true;
        }
    }
    if (canvas_grids.numberProp("Edge margin, mm", bl.margin, 0, 50, n0 + 60)) |v| {
        next.margin = v;
        changed = true;
    }
    if (canvas_grids.numberProp("Between copies, mm", bl.spacing, 0, 50, n0 + 61)) |v| {
        next.spacing = v;
        changed = true;
    }
    if (bedOfOp(id, k)) |b| {
        propText("Plates", "{d} for {d} cop{s}", .{ b.plates.len, b.pieces.len, if (b.pieces.len == 1) "y" else "ies" }, n0 + 62);
        propText("Colours", "{d}, at most {d} a plate", .{ b.colours.len, b.settings.slots }, n0 + 63);
        if (b.skipped.len > 0) propText("Too big", "{d} cop{s} fit no plate", .{ b.skipped.len, if (b.skipped.len == 1) "y" else "ies" }, n0 + 64);
    }
    if (changed) {
        const n = manufacture_view.planCopy(p);
        @constCast(n.operations)[k].bed = next;
        actM(mergeKey(.{ "bed", id, k }), .setPlan, .{ id, n }) catch {};
    }
}

/// A plan's parts as made, from above, for drawing: per part, each stackup
/// layer's geometry resolved; rebuilt when the document changes.
const MfgLayer = struct { name: []const u8, cut: bool, own: ?layout.model.FabColour, region: geom.fill.Region };
pub const MfgPart = struct { panel: usize, layers: []const MfgLayer };
pub fn mfgGeometry(plan: manufacture.Plan) []const MfgPart {
    const m = &doc.state.model;
    if (doc.mfg_rev == m.revision and doc.mfg_gen == doc.doc_generation and doc.mfg_plan == plan.id) return doc.mfg_parts;
    if (doc.state.placed_rev != m.revision) return doc.mfg_parts;
    if (doc.mfg_arena) |*ar| ar.deinit();
    doc.mfg_arena = .init(doc.state.gpa);
    const a = doc.mfg_arena.?.allocator();
    var parts: std.ArrayList(MfgPart) = .empty;
    for (plan.parts) |pt| {
        const pi = m.panelIndex(pt.panel) orelse continue;
        const fp = layout.fab.plan(a, m, pi, placedOf(.{ .panel = pi }) orelse continue, faceTable()) catch continue;
        var layers: std.ArrayList(MfgLayer) = .empty;
        for (fp.steps) |st| {
            const l = m.panels.items[pi].fab.layers[st.layer];
            var loops: std.ArrayList([]const geom.Point) = .empty;
            for (st.pieces) |pc| for (pc.wires) |cn| {
                const pts = geom.grow.flatten(a, cn, plan.tolerance) catch continue;
                if (pts.len >= 3) loops.append(a, pts) catch continue;
            };
            const region = geom.fill.nonzero(a, loops.items, 1e-5) catch continue;
            layers.append(a, .{ .name = l.name, .cut = st.op == .subtract, .own = switch (l.op) {
                .add, .inlay => |c| c,
                .subtract => null,
            }, .region = region }) catch continue;
        }
        parts.append(a, .{ .panel = pi, .layers = layers.items }) catch continue;
    }
    doc.mfg_parts = parts.items;
    doc.mfg_rev = m.revision;
    doc.mfg_gen = doc.doc_generation;
    doc.mfg_plan = plan.id;
    return doc.mfg_parts;
}

pub fn finishColor(f: layout.model.FabColour) dvui.Color {
    return display.fix(dvui.Color{ .r = f.color.r, .g = f.color.g, .b = f.color.b });
}

const occt3d = @import("graven_occt3d");

pub var env_cut_done = false;
pub fn isGenerated(c: layout.model.FabColour) bool {
    if (c.name.ptr == gen_objects.gen_colour.name.ptr) return true;
    for (gen_objects.gen_names.items) |p| if (p == c.name.ptr) return true;
    return false;
}
var env_depth_done = false;
var env_part_done = false;
var env_view3d_done = false;
var env_press_done = false;
var env_plan_write_done = false;
var env_plan_check_done = false;

pub const CheckLayer = enum {
    strokes,
    gaps,
    other,
    simulation,

    pub fn label(l: CheckLayer) []const u8 {
        return switch (l) {
            .strokes => "Check: strokes",
            .gaps => "Check: gaps",
            .other => i18n.text("Check: cap height, depths, colors, size"),
            .simulation => "Simulation: FDM walls",
        };
    }
};

pub const Checked = struct {
    panel: usize,
    report: layout.check.Report,
    /// Each finding's area, triangulated for drawing (null: none).
    areas: []const ?geom.fill.Region,
};

pub fn checksCurrent() bool {
    return doc.checks.len > 0 and doc.checks_gen == doc.doc_generation;
}

pub fn checksStale() bool {
    return checksCurrent() and doc.checks_rev != doc.state.model.revision;
}

/// Drops the results (another document, or shutdown).
fn clearChecks() void {
    if (doc.checks_arena) |*ar| ar.deinit();
    doc.checks_arena = null;
    doc.checks = &.{};
    if (doc.check_cache) |*c| c.deinit();
    doc.check_cache = null;
}

/// What C checks: the context's panel when it has something to check (a
/// process profile and fabrication layers), else every panel that has.
pub fn checkTarget() ?usize {
    const pi = switch (doc.state.context) {
        .panel => |p| p,
        else => return null,
    };
    if (pi >= doc.state.model.panels.items.len) return null;
    const p = doc.state.model.panels.items[pi];
    if (doc.state.model.processOf(pi) == null or p.fab.layers.len == 0) return null;
    return pi;
}

/// Runs the checks on panel `only`, else on every panel with a process
/// profile and fabrication layers.
pub fn runChecks(only: ?usize) void {
    if (doc.state.placed_rev != doc.state.model.revision) {
        tell("The panels are still being laid out: check again in a moment. ");
        return;
    }
    if (doc.check_cache != null and doc.check_cache_gen != doc.doc_generation) {
        doc.check_cache.?.deinit();
        doc.check_cache = null;
    }
    if (doc.check_cache == null) {
        doc.check_cache = .init(doc.state.gpa);
        doc.check_cache_gen = doc.doc_generation;
    }
    if (doc.checks_arena) |*ar| ar.deinit();
    doc.checks_arena = .init(doc.state.gpa);
    const a = doc.checks_arena.?.allocator();
    doc.checks = &.{};
    var list: std.ArrayList(Checked) = .empty;
    const t0 = std.Io.Clock.awake.now(dvui.io);
    var skipped: usize = 0;
    for (doc.state.model.panels.items, 0..) |p, pi| {
        if (only) |o| if (o != pi) continue;
        const placed = placedOf(.{ .panel = pi }) orelse continue;
        if (doc.state.model.processOf(pi) == null or p.fab.layers.len == 0) {
            skipped += 1;
            continue;
        }
        const report = layout.check.run(a, &doc.state.model, pi, placed, faceTable(), &doc.check_cache.?) catch {
            tell("The checks could not be run. ");
            return;
        };
        const areas = a.alloc(?geom.fill.Region, report.findings.len) catch return;
        for (report.findings, areas) |f, *r| {
            r.* = null;
            const o = f.area orelse continue;
            var loops: std.ArrayList([]const geom.Point) = .empty;
            for (o.wires) |cn| {
                const pts = geom.grow.flatten(a, cn, report.tolerance) catch continue;
                loops.append(a, pts) catch continue;
            }
            r.* = geom.fill.nonzero(a, loops.items, report.tolerance * 1e-3) catch null;
        }
        list.append(a, .{ .panel = pi, .report = report, .areas = areas }) catch return;
    }
    doc.checks = list.items;
    doc.checks_rev = doc.state.model.revision;
    doc.checks_gen = doc.doc_generation;
    doc.checks_ms = @as(f64, @floatFromInt(t0.durationTo(std.Io.Clock.awake.now(dvui.io)).nanoseconds)) / 1e6;
    if (doc.checks.len == 0) {
        doc.state.status = if (only != null)
            "This panel has no process profile or no fabrication layers (its Fabrication): nothing to check. "
        else
            "No panel has a process profile and fabrication layers (a panel's Fabrication): nothing to check. ";
        return;
    }
    var fails: usize = 0;
    var marginal: usize = 0;
    for (doc.checks) |ck| for (ck.report.findings) |f| switch (f.verdict) {
        .fail => fails += 1,
        .marginal => marginal += 1,
        .pass => {},
    };
    tell(std.fmt.bufPrint(&check_status_buf, "Checked {d} panel{s} in {d:.0} ms: {d} failing, {d} marginal. The results are layers (Layers). ", .{ doc.checks.len, if (doc.checks.len == 1) "" else "s", doc.checks_ms, fails, marginal }) catch "Checked. ");
    dvui.refresh(null, @src(), null);
}
pub var check_status_buf: [160]u8 = undefined;

/// The result layers over the panels of `space` (null: the shown ones).
pub fn drawChecks(area: dvui.Rect.Physical, space: ?usize, only: ?CheckLayer) void {
    if (!checksCurrent()) return;
    const px = dvui.windowNaturalScale();
    const marginal = display.fix(dvui.Color{ .r = 0xe0, .g = 0x00, .b = 0xd0 });
    const failing = display.fix(dvui.Color{ .r = 0xe0, .g = 0x20, .b = 0x1b });
    for (doc.checks) |ck| {
        const pi = ck.panel;
        if (pi >= doc.state.model.panels.items.len) continue;
        if (space) |sp| {
            if (doc.state.model.spaceOf(pi) != sp) continue;
        } else if (!shownPanel(pi)) continue;
        const at = panelOrigin(pi);
        if (canvas_layers.checkShown(doc.state.model.spaceOf(pi), .simulation) and (only == null or only.? == .simulation)) {
            const lifo = dvui.currentWindow().lifo();
            for (ck.report.paths) |path| {
                if (path.points.len < 2) continue;
                const pts = lifo.alloc(dvui.Point.Physical, path.points.len) catch continue;
                defer lifo.free(pts);
                for (path.points, pts) |q, *o| o.* = doc.state.view.toPx(area, .{ .x = q.x + at.x, .y = q.y + at.y });
                const c = path.colour.color;
                // A bead a little narrower than laid, so neighbours part.
                const w: f32 = @max(px, @as(f32, @floatCast(path.width * 0.8 * doc.state.view.ppm)) * px);
                dvui.Path.stroke(.{ .points = pts }, .{ .thickness = w, .color = .{ .color = display.fix(dvui.Color{ .r = c.r, .g = c.g, .b = c.b }).opacity(0.75) }, .closed = true });
            }
        }
        for (ck.report.findings, ck.areas) |f, region| {
            const layer: CheckLayer = switch (f.kind) {
                .stroke => .strokes,
                .gap => .gaps,
                else => .other,
            };
            if (!canvas_layers.checkShown(doc.state.model.spaceOf(pi), layer)) continue;
            if (only) |o| if (o != layer) continue;
            const colour = if (f.verdict == .fail) failing else marginal;
            if (region) |r| {
                canvas_paint.fillRegion(area, r, at, .{ .flat = colour.opacity(0.8) });
            } else {
                doc.state.view.rect(area, sheet_view.onSheet(.{ .panel = pi }, f.box)).stroke(.square, .{ .thickness = 2 * px, .color = .{ .color = colour } });
            }
        }
    }
}

/// How many findings of `layer` the results hold (for `space`), and how
/// many fail.
fn checkCounts(space: usize, layer: CheckLayer) struct { n: usize, fails: usize } {
    var n: usize = 0;
    var fails: usize = 0;
    for (doc.checks) |ck| {
        if (ck.panel >= doc.state.model.panels.items.len or doc.state.model.spaceOf(ck.panel) != space) continue;
        if (layer == .simulation) {
            n += ck.report.paths.len;
            continue;
        }
        for (ck.report.findings) |f| {
            const l: CheckLayer = switch (f.kind) {
                .stroke => .strokes,
                .gap => .gaps,
                else => .other,
            };
            if (l != layer) continue;
            n += 1;
            if (f.verdict == .fail) fails += 1;
        }
    }
    return .{ .n = n, .fails = fails };
}

/// The result layers in a space's Layers: each shown or hidden, with what
/// it holds; Check again, Clear.
pub fn checkLayersList(space: usize) void {
    const saved_group = pushGroup("checks");
    defer popGroup(saved_group);
    if (!checksCurrent()) return;
    const any = for (doc.checks) |ck| {
        if (ck.panel < doc.state.model.panels.items.len and doc.state.model.spaceOf(ck.panel) == space) break true;
    } else false;
    if (!any) return;
    headingAs("checks.results", "{s}", .{if (checksStale()) "Results (out of date)" else "Results"}, 690);
    for (std.enums.values(CheckLayer), 0..) |l, k| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 600 + k });
        defer row.deinit();
        var vis = canvas_layers.checkShown(space, l);
        if (tcheckbox(@src(), &vis, null, .{ .id_extra = 600 + k })) {
            const v: canvas_layers.ViewLayer = switch (l) {
                .strokes => .check_strokes,
                .gaps => .check_gaps,
                .other => .check_other,
                .simulation => .simulation,
            };
            var st = canvas_layers.overlayOf(space, v);
            st.shown = vis;
            canvas_layers.setOverlay(space, v, st);
        }
        const c = checkCounts(space, l);
        var buf: [128]u8 = undefined;
        const text = if (l == .simulation)
            std.fmt.bufPrint(&buf, "{s} · {d} paths", .{ l.label(), c.n }) catch l.label()
        else if (c.n == 0)
            std.fmt.bufPrint(&buf, "{s} · pass", .{l.label()}) catch l.label()
        else
            std.fmt.bufPrint(&buf, "{s} · {d} failing, {d} marginal", .{ l.label(), c.fails, c.n - c.fails }) catch l.label();
        dvui.labelNoFmt(@src(), text, .{}, .{ .id_extra = 600 + k, .expand = .horizontal, .gravity_y = 0.5 });
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 610 });
        defer row.deinit();
        keyButton(@src(), "check-again", 0, .{ .expand = .horizontal, .id_extra = 611 });
        keyButton(@src(), "clear-results", 0, .{ .expand = .horizontal, .id_extra = 612 });
    }
}

/// A panel's checks in its Fabrication: Check this panel, and its last
/// results, check by check.
pub fn panelChecks(pi: usize) void {
    const saved_group = pushGroup("panel.checks");
    defer popGroup(saved_group);
    keyButton(@src(), "check-this-panel", 0, .{ .expand = .horizontal, .id_extra = 420, .margin = .{ .y = 6 } });
    if (!checksCurrent()) return;
    const ck = for (doc.checks) |c| {
        if (c.panel == pi) break c;
    } else return;
    const r = ck.report;
    const pr = r.profile orelse return;
    var buf: [128]u8 = undefined;
    propValue("Checked", checksStale(), "{s}{s}", .{ pr.name, if (checksStale()) " (out of date)" else "" }, 421);
    for (std.enums.values(layout.check.Kind), 0..) |k, i| {
        const fl = r.count(k, .fail);
        const mg = r.count(k, .marginal);
        const v = r.worst.get(k);
        const text = if (fl + mg == 0) "pass" else std.fmt.bufPrint(&buf, "{s}: {d} failing, {d} marginal", .{ @tagName(v), fl, mg }) catch @tagName(v);
        listItem("panel.checks.limit", k.label());
        propText(k.label(), "{s}", .{text}, 422 + i);
    }
    propText("Part", "{d:.1} × {d:.1} × {d:.1} mm, {d} color{s}", .{ r.extent[0], r.extent[1], r.extent[2], r.colours, if (r.colours == 1) "" else "s" }, 430);
}

/// Views nest at most this deep (cycles are refused; this only bounds the
/// drawing).
pub const view_depth = 6;

pub const annotation_pad = 2;

/// The key modes active now, outermost first, from the interface's state
/// (keymap.zig): the major mode, what is nested in it, and a dialog over
/// it. A mode that takes typed text keeps the unchorded printable keys of
/// those it sits in.
fn updateModeStack() void {
    var st: [8]keymap.ModeId = undefined;
    var n: usize = 0;
    const push = struct {
        fn f(buf: *[8]keymap.ModeId, len: *usize, m: keymap.ModeId) void {
            if (len.* < buf.len) {
                buf[len.*] = m;
                len.* += 1;
            }
        }
    }.f;
    push(&st, &n, kmode("global"));
    if (canvas_prompt) {
        push(&st, &n, kmode("start"));
    } else if (activeKind() == .canvas and doc.state.model.isEmptyPart()) {
        push(&st, &n, kmode("part-start"));
    } else if (activeKind() == .sheet) {
        push(&st, &n, kmode("sheet"));
        if (sheet_view.edit.sheet_editing) push(&st, &n, kmode("sheet.edit"));
    } else if (doc.sketch_edit != null) {
        push(&st, &n, kmode("sketch"));
        push(&st, &n, kmode("view"));
        if (sketch_draw.sk_summary) push(&st, &n, kmode("sketch.summary"));
    } else if (doc.panel_edit != null) {
        push(&st, &n, kmode("panel-edit"));
        push(&st, &n, kmode("view"));
    } else {
        push(&st, &n, kmode("canvas"));
        push(&st, &n, kmode("view"));
        if ((canvas_select.engage_n > 0 or doc.engage_lock != null) and canvas_select.engaging()) push(&st, &n, kmode("canvas.engage"));
        if (doc.selection.items.len > 0 and doc.track_cursor == null) push(&st, &n, kmode("canvas.selection"));
        if (constrain_menu != null) push(&st, &n, kmode("canvas.constrain-menu"));
        if (canvas_pointer.constrain_objects_menu) push(&st, &n, kmode("canvas.constrain-objects"));
        if (doc.track_cursor != null) push(&st, &n, kmode("canvas.flow"));
        if (doc.track_cursor != null and flow_view.cases.case_picker) push(&st, &n, kmode("canvas.flow.case-picker"));
        if (doc.canvas_eq) |q| {
            push(&st, &n, kmode("canvas.equation"));
            if (q.head != null) push(&st, &n, kmode("canvas.equation.head"));
        }
        if (expr_entry_id != null and expr_entry_id.? == dvui.focusedWidgetId()) {
            push(&st, &n, kmode("expression-line"));
            if (comp.items.len > 0) push(&st, &n, kmode("expression-line.completion"));
            if (doc.equation_edit != null) push(&st, &n, kmode("expression-line.run"));
        }
    }
    if (filePromptOpen() or export_prompt or layout_prompt or new_flow_prompt or canvas_images.image_prompt or doc.constrain_prompt != null or display_window) {
        push(&st, &n, kmode("dialog"));
    } else if (size_window) push(&st, &n, kmode("dialog.calibrate-size"));
    if (browser_pane.browserFocused()) push(&st, &n, kmode("browser"));
    if (text_wanted != null or dg_entry.active()) push(&st, &n, kmode("text-entry"));
    if (dg_entry.active()) push(&st, &n, kmode("digraph"));
    keymap.setStack(st[0..n]);
}

// Labels -------------------------------------------------------------------
//
// Every label is its element's property (labels.zig): text, or a text
// sheet's cell. The sheets are the open document's.

/// The labels' sheets: the open document's text sheets.
const label_sheets: ui_labels.Sheets = .{ .ctx = undefined, .find = labelSheetFind, .cell = labelSheetCell };

pub fn labelSheetFind(_: *anyopaque, name: []const u8) ?u128 {
    for (doc.state.model.sheets.items) |sh| if (sh.texts and std.mem.eql(u8, sh.name, name)) return @backingInt(sh.id);
    return null;
}

fn labelSheetCell(_: *anyopaque, id: u128, row: []const u8, column: ?[]const u8) ?[]const u8 {
    const si = doc.state.model.sheetIndex(@fromBackingInt(id)) orelse return null;
    const sh = &doc.state.model.sheets.items[si];
    const col: usize = if (column) |c| blk: {
        if (c.len == 0) break :blk 0;
        // A language as the column's name, or its first part ("de" for
        // "de-CH").
        for (0..sh.columnCount()) |k| if (std.ascii.eqlIgnoreCase(sh.title(k), c)) break :blk k;
        const lang = c[0 .. std.mem.indexOfAny(u8, c, "-_") orelse c.len];
        for (0..sh.columnCount()) |k| if (std.ascii.eqlIgnoreCase(sh.title(k), lang)) break :blk k;
        return null;
    } else sh.shown;
    for (0..sh.dataRows().len) |ri| if (std.mem.eql(u8, sh.key(ri), row)) return sh.dataCell(ri, col);
    return null;
}

/// The labels set in the config's `[labels]` table (each key an element
/// id, each value text or `=Sheet!row[!column]`), and `[interface]`'s
/// `sheet` (the sheet every other label is looked for in; `Interface`)
/// and `language` (the column read; else the sheet's shown one).
fn loadLabels(ps: *const settings_file.Store) void {
    doc.label_store.clear();
    ui_labels.store = &doc.label_store;
    ui_labels.reader = label_sheets;
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const keys = ps.keys(arena.allocator()) catch return;
    for (keys) |k| {
        if (!std.mem.startsWith(u8, k, "labels.")) continue;
        const v = ps.get(k) orelse continue;
        if (v == .string) doc.label_store.put(k["labels.".len..], v.string) catch {};
    }
    if (ps.get("interface.sheet")) |v| if (v == .string) doc.label_store.setSheet(v.string) catch {};
    if (ps.get("interface.language")) |v| if (v == .string) {
        if (v.string.len > 0) doc.label_store.setLanguage(v.string) catch {};
        const n = @min(v.string.len, ui_lang_choice.len);
        @memcpy(ui_lang_choice[0..n], v.string[0..n]);
        ui_lang_choice_len = n;
    };
    applyLanguage();
}

/// Whether `key` names an interface element (or a tooltip of one): an
/// interface sheet's row.
pub fn interfaceRow(key: []const u8) bool {
    const base = key[0 .. std.mem.indexOfScalar(u8, key, ':') orelse key.len];
    if (elements.find(base) != null) return true;
    for (elements.groups) |g| if (std.mem.eql(u8, g.id, base)) return true;
    return false;
}

var dg_table: digraphs.Table = .{};
var dg_entry: digraphs.Entry = .{};
/// Where text input was asked for last frame (natural pixels), if it was.
var text_wanted: ?dvui.Rect.Natural = null;
/// Where the digraph's hint shows: the text's place when Ctrl+K was typed.
var dg_rect: dvui.Rect.Natural = .{};
/// The canvas's caret this frame (its bar's box, physical pixels), when it
/// is drawn: the digraph's hint goes by it.
pub var caret_mark: ?dvui.Rect.Physical = null;

pub fn markCaret(a: dvui.Point.Physical, b: dvui.Point.Physical) void {
    caret_mark = .{ .x = @min(a.x, b.x), .y = @min(a.y, b.y), .w = @abs(a.x - b.x), .h = @abs(a.y - b.y) };
}
/// A pair that stood for nothing, shown in the hint for a moment.
var dg_miss: ?digraphs.Pair = null;
var dg_miss_until: i128 = 0;

/// The user's digraphs, from the config's `[digraphs]` table: each key two
/// characters, each value what they stand for ("" takes a built-in away).
fn loadDigraphs(ps: *const settings_file.Store) void {
    dg_table.user.clearRetainingCapacity();
    var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
    defer arena.deinit();
    const keys = ps.keys(arena.allocator()) catch return;
    var bad: usize = 0;
    for (keys) |k| {
        if (!std.mem.startsWith(u8, k, "digraphs.")) continue;
        const v = ps.get(k) orelse continue;
        const pair = digraphs.parseKey(k["digraphs.".len..]) orelse {
            bad += 1;
            continue;
        };
        if (v != .string or !(dg_table.put(doc.state.gpa, pair, v.string) catch false)) bad += 1;
    }
    if (bad > 0) tell("A [digraphs] entry is not two characters standing for some text: it is left out. ");
}

/// Before any widget reads the frame's events: Ctrl+K where text is typed
/// starts a digraph; the characters typed after it are taken, and the
/// second one's text event carries what the pair stands for instead, so
/// whatever has the keyboard types that.
fn digraphEvents() void {
    for (dvui.events()) |*e| {
        if (e.handled) continue;
        if (!dg_entry.active()) {
            if (text_wanted == null) continue;
            if (keymap.takenByEditor(e, kmode("text-entry"))) continue;
            const inv = keymap.match1(e, kmode("text-entry")) orelse continue;
            if (inv.action != kact("text.digraph")) continue;
            e.handled = true;
            dg_entry.start();
            dg_rect = text_wanted.?;
            dg_miss = null;
            continue;
        }
        switch (e.evt) {
            .key => |k| {
                if (keymap.match1(e, kmode("digraph"))) |inv| {
                    if (inv.action == kact("digraph.cancel")) dg_entry.cancel();
                    if (inv.action == kact("digraph.back")) dg_entry.back();
                    e.handled = true;
                    continue;
                }
                if (k.action == .up or k.code.isModifier()) continue;
                // A key that types: its text follows, taken below. Any other
                // key (an arrow, Enter, a chord) ends the digraph and acts.
                const m = k.mod;
                if (keymap.printable(k.code) and !m.control() and !m.alt() and !m.command()) {
                    e.handled = true;
                } else dg_entry.cancel();
            },
            .text => |*t| switch (t.action) {
                .value => |*v| {
                    var it = (std.unicode.Utf8View.init(v.txt) catch {
                        dg_entry.cancel();
                        continue;
                    }).iterator();
                    var out: ?[]const u8 = null;
                    while (dg_entry.active()) {
                        const cp = it.nextCodepoint() orelse break;
                        switch (dg_entry.feed(&dg_table, cp)) {
                            .more => {},
                            .done => |s| out = s,
                            .none => |pair| {
                                dg_miss = pair;
                                dg_miss_until = std.Io.Timestamp.now(dvui.io, .awake).nanoseconds + 2 * std.time.ns_per_s;
                            },
                        }
                    }
                    // What the pair stands for, and anything typed after it.
                    const rest = v.txt[it.i..];
                    const a = dvui.currentWindow().arena();
                    if (std.mem.concat(a, u8, &.{ out orelse "", rest })) |txt| {
                        if (txt.len == 0) e.handled = true else v.txt = txt;
                    } else |_| e.handled = true;
                },
                else => {},
            },
            else => {},
        }
    }
}

/// While a digraph is typed: the pairs the first character starts, by
/// the text being typed; a moment after a pair that stood for nothing,
/// that.
/// A key choice open (`keymap.choice`, G … in a sketch): the keys typed,
/// then what each next key does's list, after Emacs), at the canvas's top left. Read from
/// the keymap each frame.
fn keyChoiceHint() void {
    const S = struct {
        var shown: bool = false;
        var typed_buf: [64]u8 = undefined;
        var typed_len: usize = 0;
    };
    var tb: [64]u8 = undefined;
    const typed = keymap.choiceTyped(&tb);
    // Laid out over two frames: ask for the second when it changes.
    const same = (typed == null and !S.shown) or (typed != null and S.shown and std.mem.eql(u8, typed.?, S.typed_buf[0..S.typed_len]));
    if (!same) dvui.refresh(null, @src(), null);
    S.shown = typed != null;
    if (typed) |t| {
        S.typed_len = @min(t.len, S.typed_buf.len);
        @memcpy(S.typed_buf[0..S.typed_len], t[0..S.typed_len]);
    }
    const t = typed orelse return;
    var ob: [32]keymap.Offer = undefined;
    const offers = keymap.choiceOffers(&ob);
    const font = ghost_pane.fieldFont();
    const line_h = font.textHeight() + 12;
    const cols: usize = if (offers.len > 6) 2 else 1;
    const rows = (offers.len + cols - 1) / cols;
    const col_w: f32 = 190;
    const w: f32 = 16 + col_w * @as(f32, @floatFromInt(cols));
    const h: f32 = 20 + line_h * @as(f32, @floatFromInt(rows + 1));
    // The canvas's lower left corner, over the expression bar (clear of the
    // drops that hang from the ribbon).
    const ca = doc.canvas_rect;
    const foot: f32 = if (bottom_pane.drawn()) statusHeight() else 0;
    const at: dvui.Rect = .{ .x = ca.x + 12, .y = @max(ca.y, ca.y + ca.h - foot - h - 12), .w = w, .h = h };
    var fw: dvui.FloatingWidget = undefined;
    fw.init(@src(), .{ .stay_above_parent = false, .mouse_events = false }, .{
        .rect = at,
        .background = true,
        .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) },
        .color_border = .{ .color = dvui.themeGet().focus },
        .border = .all(1),
        .corners = .all(6),
        .padding = .all(6),
    });
    defer fw.deinit();
    dvui.raiseSubwindow(fw.data().id);
    {
        var hb = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer hb.deinit();
        keyCap(@src(), t, 0, true);
        dvui.labelNoFmt(@src(), "Esc: cancel", .{}, .{ .font = font, .gravity_x = 1, .gravity_y = 0.5, .expand = .horizontal, .color_text = .{ .color = dvui.themeGet().color(.control, .text).opacity(0.6) } });
    }
    var grid = dvui.box(@src(), .{ .dir = .horizontal }, .{});
    defer grid.deinit();
    for (0..cols) |c| {
        var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .id_extra = c, .min_size_content = .{ .w = col_w, .h = 0 } });
        defer col.deinit();
        for (offers[c * rows .. @min(offers.len, (c + 1) * rows)], 0..) |of, i| {
            const id = c * 100 + i;
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = id });
            defer row.deinit();
            var kb: [32]u8 = undefined;
            keyCap(@src(), keymap.chordText(&kb, of.key) orelse "?", id, false);
            var lb: [96]u8 = undefined;
            const label = offerLabel(of.binding);
            const text = if (of.more) std.fmt.bufPrint(&lb, "{s} \u{2026}", .{label}) catch label else label;
            dvui.labelNoFmt(@src(), text, .{}, .{ .font = font, .id_extra = id, .gravity_y = 0.5 });
        }
    }
}

/// A key's name in a small cap (`typed`: the keys typed so far, lit).
fn keyCap(src: std.builtin.SourceLocation, text: []const u8, id_extra: usize, typed: bool) void {
    const focus = dvui.themeGet().focus;
    dvui.labelNoFmt(src, text, .{}, .{
        .id_extra = id_extra,
        .font = ghost_pane.fieldFont().withWeight(.bold),
        .background = true,
        .color_fill = .{ .color = if (typed) focus else focus.opacity(0.18) },
        .color_text = if (typed) .{ .color = dvui.Color.white } else null,
        .corners = .all(4),
        .padding = .{ .x = 6, .y = 1, .w = 6, .h = 1 },
        .margin = .{ .x = 0, .y = 2, .w = 8, .h = 2 },
        .min_size_content = .{ .w = 12, .h = 0 },
        .gravity_y = 0.5,
    });
}

/// What a binding a choice offers does, as the interface names it: the
/// label of a button shown for it (last frame), else its tool's or its
/// action's element's.
fn offerLabel(b: keymap.R.Binding) []const u8 {
    for (drawn_buttons_prev.items) |d| {
        if (d.arg != b.arg) continue;
        if (buttonActionId(d.id) != b.action) continue;
        return ui_labels.of(d.id) orelse d.id;
    }
    if (b.action == kact("sketch.tool.*")) {
        const n: u8 = @intCast(b.arg);
        if (std.enums.fromInt(SkTool, n)) |tl| return sketch_tools.skToolName(tl);
    }
    const name = keymap.R.actionName(b.action);
    // A constraint's key: its kind's label, as on the ribbon.
    inline for (sketch_ribbon.sk_constrain_kinds) |k| if (k.key_action) |ka| if (b.action == kact(ka)) return ui_labels.of(k.id) orelse k.id;
    if (b.action == kact("sketch.constraint.horizontal-vertical")) return ui_labels.get("sketch.constrain.horizontal-vertical");
    if (b.action == kact("sketch.constraint.radius-diameter")) return ui_labels.get("sketch.constrain.radius-diameter");
    return ui_labels.of(name) orelse name;
}

fn digraphHint() void {
    const S = struct {
        var shown: [3]u32 = .{ 0, 0, 0 };
    };
    const now = std.Io.Timestamp.now(dvui.io, .awake).nanoseconds;
    const miss = if (dg_miss != null and now < dg_miss_until) dg_miss else null;
    // A new hint is laid out over two frames: ask for the second.
    const key: [3]u32 = .{ @backingInt(dg_entry.state), dg_entry.first, if (miss) |p| p[0] +% p[1] *% 31 +% 1 else 0 };
    if (!std.mem.eql(u32, &key, &S.shown)) dvui.refresh(null, @src(), null);
    S.shown = key;
    if (!dg_entry.active() and miss == null) return;
    if (miss != null) dvui.refresh(null, @src(), null);
    var buf: [160]digraphs.Candidate = undefined;
    const cands: []const digraphs.Candidate = if (dg_entry.state == .second) dg_table.candidates(dg_entry.first, &buf) else &.{};
    const per_row: usize = 8;
    const rows = (cands.len + per_row - 1) / per_row;
    const font = ghost_pane.fieldFont();
    const line_h = font.textHeight() + 6;
    const w: f32 = if (cands.len > 0) 8 + @as(f32, @floatFromInt(@min(cands.len, per_row))) * 58 else 340;
    const h: f32 = 12 + line_h * @as(f32, @floatFromInt(1 + rows));
    // By the canvas's caret, below it (above when there is no room); over
    // a field, above it; else inside the place's top left corner.
    const ns = dvui.windowNaturalScale();
    const win = dvui.windowRect();
    const at: dvui.Rect.Natural = if (caret_mark) |c| blk: {
        const below = (c.y + c.h) / ns + 8;
        const y = if (below + h > win.h) @max(0, c.y / ns - h - 8) else below;
        break :blk .{ .x = @min(@max(0, c.x / ns - 16), @max(0, win.w - w)), .y = y, .w = w, .h = h };
    } else if (dg_rect.h > 120)
        .{ .x = dg_rect.x + 12, .y = dg_rect.y + 12, .w = w, .h = h }
    else
        .{ .x = dg_rect.x, .y = if (dg_rect.y - h - 4 >= 0) dg_rect.y - h - 4 else dg_rect.y + dg_rect.h + 4, .w = w, .h = h };
    var fw: dvui.FloatingWidget = undefined;
    // Over everything, the panes too; the pointer goes through it.
    fw.init(@src(), .{ .stay_above_parent = false, .mouse_events = false }, .{
        .rect = .{ .x = at.x, .y = at.y, .w = at.w, .h = at.h },
        .background = true,
        .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) },
        .border = .all(1),
        .corners = .all(6),
        .padding = .all(4),
    });
    defer fw.deinit();
    dvui.raiseSubwindow(fw.data().id);
    var tb: [96]u8 = undefined;
    var a8: [4]u8 = undefined;
    var b8: [4]u8 = undefined;
    const title = if (miss) |p|
        std.fmt.bufPrint(&tb, "No digraph for {s}{s}", .{ a8[0 .. std.unicode.utf8Encode(p[0], &a8) catch 0], b8[0 .. std.unicode.utf8Encode(p[1], &b8) catch 0] }) catch ""
    else if (dg_entry.state == .first)
        "Digraph: type two characters  (Esc: cancel)"
    else if (cands.len == 0)
        std.fmt.bufPrint(&tb, "Digraph {s}…  (no pairs start so)", .{a8[0 .. std.unicode.utf8Encode(dg_entry.first, &a8) catch 0]}) catch ""
    else
        std.fmt.bufPrint(&tb, "Digraph {s}…", .{a8[0 .. std.unicode.utf8Encode(dg_entry.first, &a8) catch 0]}) catch "";
    dvui.labelNoFmt(@src(), title, .{}, .{ .font = font, .padding = .{ .x = 4, .y = 2, .w = 4, .h = 2 } });
    for (0..rows) |row| {
        var hb = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = row });
        defer hb.deinit();
        for (cands[row * per_row .. @min(cands.len, (row + 1) * per_row)], 0..) |c, i| {
            var lb: [48]u8 = undefined;
            const second = b8[0 .. std.unicode.utf8Encode(c.second, &b8) catch 0];
            const txt = std.fmt.bufPrint(&lb, "{s} {s}", .{ second, c.out }) catch "";
            dvui.labelNoFmt(@src(), txt, .{}, .{ .id_extra = i, .font = font, .min_size_content = .{ .w = 50 }, .padding = .{ .x = 4, .y = 2, .w = 4, .h = 2 } });
        }
    }
}

/// The context's properties (and the active tool's choices), in whatever
/// holds them.
fn propertiesBody() !void {
    if (canvas_prompt) return;
    var scroll = dvui.scrollArea(@src(), .{ .vertical_bar = .hide, .horizontal_bar = .hide }, .{ .expand = .both, .background = false });
    defer scroll.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .padding = .all(8) });
    defer body.deinit();
    setTagScope("{s}", .{"properties"});
    accepted.u_mm = null;
    if (doc.state.tool == .add_tracks) try canvas_arrays.tracksToolOptions();
    try properties();
}

/// Text tracks snap along to this, mm.
pub const text_track_step = 0.5;

fn lowerKind() []const u8 {
    return switch (doc.state.context) {
        .file => "file",
        .worksheet => "worksheet",
        .space => |si| if (doc.state.model.isCanvas(si)) "canvas" else "frame",
        .panel => "panel",
        .region => "region",
        .row => "row",
        .tile => "tile",
        .art => "line art",
        .group => "group",
        .selection => "selection",
        .view => "inset",
        .layer => "layer",
        .image => "image",
        .guide => "construction line",
        .sketch => "sketch view",
        .sketches => "sketches",
        .sketch_def => "sketch",
        .grid => "grid",
        .prototypes => "tile prototypes",
        .prototype => "tiles of the prototype",
        .flows => "flows",
        .flow => "the flow's tracks",
        .sheets => "sheets",
        .sheet => "the sheet's keys",
        .styles => "text styles",
        .style => "text style",
        .templates => "style templates",
        .template => "style template",
        .processes => "process profiles",
        .process => "process profile",
        .plans => "manufacturing plans",
        .plan => "manufacturing plan",
        .materials => "materials",
        .constraints => "constraints",
        .constraint => "constraint",
        .material => "material",
        .figures => "figures",
        .figure_def => "figure",
        .image_files => "images",
        .image_file => "image file",
        .references3d => "3D models",
        .reference3d => "3D reference",
        .figure_place => "placed figure",
    };
}

/// Property rows lay out as name and value. `n` numbers rows within a pane
/// so each has its own widget id.
pub const label_width = 104;

// Element ids ------------------------------------------------------------------
//
// UI elements have ids (decided 2026-11-20), so tests and scripts act on them
// by name, not by place or wording: "<section>.<key>". A section is a
// properties heading's id, given where its text varies (the context's kind,
// "region", whether it reads Region or Track; a slot "slot.top"; an
// operation "operation.2"), else its text as a lower-camel identifier
// (Fabrication: "fabrication"). A key is given where a label varies
// ("makeTracks"), else the label as one ("Origin across, mm":
// "originAcrossMm"). Menu items are "menu.<label>", tools "tool.<name>",
// Browser nodes "tree/<its path>", content palette buttons "palette/<kind>".
// A repeat in one frame is numbered "#2". Scripts set a field, press a
// button or choose an entry by id (`testing_api`), through the same paths a
// person's input takes. Tags cost a map entry each a frame.

var tag_scope_buf: [96]u8 = undefined;
var tag_scope: []const u8 = "";

pub fn setTagScope(comptime fmt: []const u8, args: anytype) void {
    tag_scope = std.fmt.bufPrint(&tag_scope_buf, fmt, args) catch "";
}

/// `text` as a lower-camel identifier, in the frame's arena ("Origin
/// across, mm": originAcrossMm).
fn lowerCamel(text: []const u8) []const u8 {
    var buf: [128]u8 = undefined;
    const id = layout.names.identifier(&buf, text, "x");
    const out = dvui.currentWindow().arena().dupe(u8, id) catch return "x";
    // A leading capital, or a leading acronym, lowered (FDM: fdm;
    // PCKeyboard: pcKeyboard).
    var k: usize = 0;
    while (k < out.len and std.ascii.isUpper(out[k])) : (k += 1) {}
    const upto = if (k > 1 and k < out.len and std.ascii.isLower(out[k])) k - 1 else @max(k, 1);
    for (out[0..@min(upto, out.len)]) |*c| c.* = std.ascii.toLower(c.*);
    return out;
}

/// A section whose id is its heading's text as an identifier.
fn setTagScopeText(text: []const u8) void {
    const id = lowerCamel(text);
    tag_scope = std.fmt.bufPrint(&tag_scope_buf, "{s}", .{id}) catch "";
}

/// The id of key `key` in the current section, for an element whose label
/// varies: pass it as the element's `.tag`.
fn elementTag(key: []const u8) []const u8 {
    return uniqueTag(std.fmt.allocPrint(dvui.currentWindow().arena(), "{s}.{s}", .{ tag_scope, key }) catch key);
}

/// A button, menu item or checkbox a script presses (by id), next drawn.
pub var scripted_press: ?[]const u8 = null;
pub var scripted_press_buf: [128]u8 = undefined;

// Buttons as virtual keys (decided 2026-11-20): an action button's press is
// an event, named by its id, which is its action's name (elements.zig);
// the actions run at the next
// frame's start, on the context the press was made in, through one
// dispatch (`runButtonAction`), as a key's or a menu item's would.

const ButtonEvent = struct {
    id: [128]u8 = undefined,
    id_len: usize = 0,
    arg: i32 = 0,
    context: Context,
};
var button_events: [16]ButtonEvent = undefined;
var button_events_n: usize = 0;

/// The action buttons drawn last frame and this one, by id, with their
/// arguments: a script presses only what is shown.
const DrawnButton = struct { id: []const u8, arg: i32 };
var drawn_buttons: std.ArrayList(DrawnButton) = .empty;
var drawn_buttons_prev: std.ArrayList(DrawnButton) = .empty;
var drawn_frame: i128 = -1;

pub fn pushButtonEvent(id: []const u8, arg: i32) void {
    if (button_events_n == button_events.len) return;
    var e: ButtonEvent = .{ .arg = arg, .context = doc.state.context };
    e.id_len = @min(id.len, e.id.len);
    @memcpy(e.id[0..e.id_len], id[0..e.id_len]);
    button_events[button_events_n] = e;
    button_events_n += 1;
    dvui.refresh(null, @src(), null);
}

/// A button that is a virtual key: drawn, a click is an event for its
/// action, run next frame. `id` is the element's (elements.zig), its
/// action's name; `label` says more than the registry's when given ("Make
/// tracks of its 6 rows"); `arg` is the action's argument (which of
/// several things it stands for).
pub fn actionButton(src: std.builtin.SourceLocation, comptime id: []const u8, label: ?[]const u8, arg: i32, opts: dvui.Options) void {
    const e = comptime elements.get(id);
    comptime if (e.kind != .button) @compileError(id ++ " is not a button");
    var o = opts;
    const tag = uniqueTag(id);
    o.tag = tag;
    var bw: dvui.WidgetData = undefined;
    o.data_out = &bw;
    if (dvui.button(src, label orelse e.label, .{}, o)) pushButtonEvent(tag, arg);
    // Its key, from the keymap, as a menu item shows its own.
    if (buttonActionId(tag)) |a| {
        var kb: [48]u8 = undefined;
        if (keymap.shortcut(&kb, kmode("canvas"), a, arg)) |sc| dvui.tooltip(src, .{ .active_rect = bw.borderRectScale().r }, "{s}", .{sc}, .{ .id_extra = ribbon_pane.tipExtra(o.id_extra orelse 0) });
    }
    recordDrawn(tag, arg);
}

/// An action button drawn this frame, with its argument: a script may
/// press it.
pub fn recordDrawn(tag: []const u8, arg: i32) void {
    const now = dvui.frameTimeNS();
    if (now != drawn_frame) {
        for (drawn_buttons_prev.items) |b| doc.state.gpa.free(b.id);
        drawn_buttons_prev.clearRetainingCapacity();
        std.mem.swap(std.ArrayList(DrawnButton), &drawn_buttons, &drawn_buttons_prev);
        drawn_frame = now;
    }
    if (buttonActionId(tag) == null) return;
    const keep = doc.state.gpa.dupe(u8, tag) catch return;
    drawn_buttons.append(doc.state.gpa, .{ .id = keep, .arg = arg }) catch {};
}

/// The action button `id` stands for (elements.zig; the keymap has every
/// button's).
pub fn buttonActionId(id: []const u8) ?keymap.ActionId {
    const name = elements.actionName(id) orelse return null;
    for (0..keymap.R.action_count) |k| {
        const a: keymap.ActionId = @intCast(k);
        if (std.mem.eql(u8, keymap.R.actionName(a), name)) return a;
    }
    return null;
}

/// At the frame's start: a script's press of a shown action button joins
/// the events; then each event runs its action.
fn dispatchButtons() void {
    if (scripted_press) |want| found: {
        // Once, though it may be in both frames' lists.
        for ([_][]const DrawnButton{ drawn_buttons.items, drawn_buttons_prev.items }) |list| for (list) |b| {
            if (!std.mem.eql(u8, b.id, want)) continue;
            pushButtonEvent(b.id, b.arg);
            scripted_press = null;
            break :found;
        };
    }
    const n = button_events_n;
    button_events_n = 0;
    for (button_events[0..n]) |e| {
        const id = e.id[0..e.id_len];
        const a = buttonActionId(id) orelse continue;
        doc.state.context = e.context;
        if (!runButtonAction(.{ .action = a, .arg = e.arg })) dvui.log.err("button {s} has no handler", .{id});
    }
}

/// The button actions `runButtonAction` handles in its own switch.
const switch_handled = [_][]const u8{ "track.make-tracks", "track.remove", "track.name-tiles", "panel.name-tiles", "track.flow.show", "track.flow.join-after", "track.flow.take-out", "flows.new", "flow.remove", "flow.open", "flow.make-independent", "flow.export-rtf", "panel.edit", "panel.release", "dialog.confirm", "dialog.cancel", "flow-style.update-style-for-all-flows", "flow-style.clear-overrides", "flow-style.save-as-template" };

/// Whether a button's action has a handler (every one should: a test
/// checks).
pub fn buttonHandled(name: []const u8) bool {
    for (switch_handled) |n| if (std.mem.eql(u8, n, name)) return true;
    for (button_handlers) |h| if (std.mem.eql(u8, keymap.R.actionName(h.action), name)) return true;
    return false;
}

/// The actions buttons stand for, on the context. Whether it was one.
pub fn runButtonAction(inv: keymap.Invocation) bool {
    guideHeard(keymap.R.actionName(inv.action));
    gen_objects.extHeard(keymap.R.actionName(inv.action));
    switch (inv.action) {
        kact("track.make-tracks") => regionMakeTracks(),
        kact("track.remove") => switch (doc.state.context) {
            .region => |r| canvas_arrays.removeRegionOf(r.parent, r.region),
            else => return false,
        },
        kact("track.name-tiles") => regionNameKeys(),
        kact("panel.name-tiles") => panelNameKeys(),
        kact("track.flow.show") => switch (doc.state.context) {
            .region => |r| if (doc.state.model.trackFlow(r.parent, r.region)) |f| {
                doc.state.context = .{ .flow = f.id };
            },
            else => return false,
        },
        kact("track.flow.join-after") => switch (doc.state.context) {
            .region => |r| {
                doc.join_from = .{ .parent = r.parent, .region = r.region };
                doc.state.tool = .join;
            },
            else => return false,
        },
        kact("track.flow.take-out") => trackTakeOut(),
        kact("flows.new") => {
            // Its entry style asked for first: a flow has one from the start.
            new_flow_prompt = true;
            new_flow_markup = flow_view.view.flow_editor_markup;
            dvui.refresh(null, @src(), null);
        },
        kact("flow.remove") => flowRemove(),
        kact("flow.open") => switch (doc.state.context) {
            .flow => |id| {
                flow_view.view.open_flow_pending = id;
                dvui.refresh(null, @src(), null);
            },
            .region => |r| if (doc.state.model.trackFlow(r.parent, r.region)) |f| {
                flow_view.view.open_flow_pending = f.id;
                dvui.refresh(null, @src(), null);
            },
            else => return false,
        },
        kact("flow.make-independent") => if (act(.setFlowFirstOrder, .{ contextFlow() orelse return false, true })) {
            tell("The flow is an object of its own now, under Flows in the Browser: other tracks may run it. ");
        } else |_| tell("The flow was not changed. "),
        kact("flow.export-rtf") => exportFlowRtf(contextFlow() orelse return false),
        kact("panel.edit") => switch (doc.state.context) {
            .panel => |pi| if (doc.panel_edit == null) canvas_panel_edit.enterPanelEdit(pi),
            else => return false,
        },
        kact("panel.release") => panelRelease(),
        kact("flow-style.update-style-for-all-flows") => flow_view.flowStyleUpdateAll(),
        kact("flow-style.clear-overrides") => flow_view.flowStyleClear(),
        kact("flow-style.save-as-template") => flow_view.flowStyleSaveTemplate(),
        kact("dialog.confirm"), kact("dialog.cancel") => dialog_answer = inv.action,
        else => {
            for (button_handlers) |h| if (h.action == inv.action) {
                h.run(inv.arg);
                return true;
            };
            // A button's action without a handler (a test sees there is
            // none) is not run; the app's own actions run as their keys do.
            if (std.mem.indexOfScalar(u8, keymap.R.actionName(inv.action), '.')) |_| {
                for (elements.button_actions) |name| if (std.mem.eql(u8, name, keymap.R.actionName(inv.action))) return false;
            }
            return runAction(inv);
        },
    }
    return true;
}

/// The context region's rows (or columns) made tracks, where they lie.
fn regionMakeTracks() void {
    const r = switch (doc.state.context) {
        .region => |r| r,
        else => return,
    };
    const placed_rows = flow_view.tracksIn(r.parent, r.region);
    if (placed_rows.len == 0) return;
    const a = dvui.currentWindow().arena();
    const origins = a.alloc(geom.Point, placed_rows.len) catch return;
    for (placed_rows, origins) |t, *o| o.* = .{ .x = t.unmapped().x0, .y = t.unmapped().y1 };
    if (act(.splitIntoTracks, .{ r.parent, r.region, origins })) |n| {
        doc.track_cursor = null;
        tell(std.fmt.bufPrint(&import_status_buf, "{d} tracks, its flow running through them. ", .{n}) catch "Made tracks. ");
    } else |_| tell("The tracks were not made. ");
}

/// The prefix keys are named with, in flow order (K1, K2 …).
var key_name_prefix: [16]u8 = .{'K'} ++ @as([15]u8, @splat(0));
var key_name_prefix_len: usize = 1;

/// The context track's flow's keys named in order.
fn regionNameKeys() void {
    const r = switch (doc.state.context) {
        .region => |r| r,
        else => return,
    };
    const prefix = key_name_prefix[0..key_name_prefix_len];
    if (act(.nameKeysInOrder, .{ r.parent, r.region, prefix })) |n| {
        tell(std.fmt.bufPrint(&import_status_buf, "{d} keys named. ", .{n}) catch "Named. ");
    } else |err| tell(if (err == error.DuplicateDesignator) "A name is another key's elsewhere: none renamed. " else "The keys were not named. ");
}

/// The context panel's keys named in order (its tracks in turn, each
/// flow's keys): a keyboard of one flow a row named K1 … through all rows.
fn panelNameKeys() void {
    const pi = switch (doc.state.context) {
        .panel => |pi| pi,
        else => return,
    };
    const prefix = key_name_prefix[0..key_name_prefix_len];
    if (act(.nameKeysInPanel, .{ Parent{ .panel = pi }, prefix })) |n| {
        tell(std.fmt.bufPrint(&import_status_buf, "{d} keys named. ", .{n}) catch "Named. ");
    } else |err| tell(if (err == error.DuplicateDesignator) "A name is another key's elsewhere: none renamed. " else "The keys were not named. ");
}

/// The context track taken out of its flow.
fn trackTakeOut() void {
    const r = switch (doc.state.context) {
        .region => |r| r,
        else => return,
    };
    const f = doc.state.model.trackFlow(r.parent, r.region) orelse return;
    const alone = f.tracks.items.len == 1;
    if (act(.detachTrack, .{ r.parent, r.region })) {
        tell(if (alone) "Taken out: its text is kept in the flow, now unplaced (under Flows in the Browser). " else "Taken out: the flow keeps all its text, on its other tracks. ");
    } else |_| tell("The track was not taken out. ");
}

/// The context's flow removed (its workspace with it); undo brings it
/// back, so it takes one press.
fn flowRemove() void {
    const id = contextFlow() orelse return;
    // Its workspace's tabs closed first: the space goes with the flow.
    if (doc.state.model.galleyOf(id)) |sp| {
        const t = spaceTarget(sp);
        for (0..docviews.max_views) |k| {
            const v: u8 = @intCast(k);
            if (vl.open[v] and vl.views[v].kind == .canvas and vl.views[v].target == t) closeView(v);
        }
    }
    if (act(.removeFlow, .{id})) {
        doc.state.context = .flows;
        tell("Flow removed; its tracks have empty flows of their own (Ctrl+Z brings it back). ");
    } else |_| tell("The flow was not removed. ");
}

/// The context panel released: its outline and contents loose again.
fn panelRelease() void {
    const pi = switch (doc.state.context) {
        .panel => |pi| pi,
        else => return,
    };
    const id = act(.releasePanel, .{pi}) catch {
        tell("The panel could not be released. ");
        return;
    };
    doc.state.context = if (doc.state.model.locate(id)) |loc| switch (loc) {
        .art => |l| .{ .art = .{ .panel = l.panel, .index = l.index } },
        else => .worksheet,
    } else .worksheet;
    tell("Released: its outline and contents are loose again. ");
}

pub fn pressedByScript(tag: ?[]const u8) bool {
    const want = scripted_press orelse return false;
    const t = tag orelse return false;
    if (!std.mem.eql(u8, want, t)) return false;
    scripted_press = null;
    dvui.refresh(null, @src(), null);
    return true;
}

/// The tags given this frame, so a repeat is numbered ("…#2") rather than
/// a duplicate (which DVUI outlines in red).
var tags_given: std.StringHashMapUnmanaged(u16) = .empty;
var tags_frame: i128 = -1;

/// `base`, or `base#n` when this frame already has it.
pub fn uniqueTag(base: []const u8) []const u8 {
    const now = dvui.frameTimeNS();
    if (now != tags_frame) {
        tags_given.clearRetainingCapacity();
        tags_frame = now;
    }
    const e = tags_given.getOrPut(doc.state.gpa, base) catch return base;
    if (!e.found_existing) {
        // The key must outlive the frame's arena entry only for this frame.
        e.value_ptr.* = 1;
        return base;
    }
    e.value_ptr.* += 1;
    return std.fmt.allocPrint(dvui.currentWindow().arena(), "{s}#{d}", .{ base, e.value_ptr.* }) catch base;
}

/// The element (elements.zig) the next row or button drawn is: its id is
/// its tag, whatever section it is in.
pub var next_element: ?[]const u8 = null;

/// The logical group the elements drawn now belong to (elements.zig): set
/// by what they are about (the context's kind; a function drawing one
/// aspect of it), never by the headings or panes around them.
var group_buf: [160]u8 = undefined;
var elem_group: []const u8 = "";
/// The group of the function drawing now (`pushGroup`): a plain heading
/// returns to it, so a section after a loop of named ones (a prototype's
/// slots) is not taken for the last of them.
var base_buf: [160]u8 = undefined;
pub var base_group: []const u8 = "";

const SavedGroup = struct { buf: [160]u8, len: usize, base: [160]u8, base_len: usize };

/// Elements from here on are in group `name` (absolute), until `popGroup`.
pub fn pushGroup(name: []const u8) SavedGroup {
    var saved: SavedGroup = .{ .buf = undefined, .len = elem_group.len, .base = undefined, .base_len = base_group.len };
    @memcpy(saved.buf[0..elem_group.len], elem_group);
    @memcpy(saved.base[0..base_group.len], base_group);
    setGroup("{s}", .{name});
    setBase();
    return saved;
}

pub fn popGroup(saved: SavedGroup) void {
    @memcpy(group_buf[0..saved.len], saved.buf[0..saved.len]);
    elem_group = group_buf[0..saved.len];
    @memcpy(base_buf[0..saved.base_len], saved.base[0..saved.base_len]);
    base_group = base_buf[0..saved.base_len];
}

/// The group now is the function's own.
fn setBase() void {
    @memcpy(base_buf[0..elem_group.len], elem_group);
    base_group = base_buf[0..elem_group.len];
}

pub fn setGroup(comptime fmt: []const u8, args: anytype) void {
    elem_group = std.fmt.bufPrint(&group_buf, fmt, args) catch "";
}

/// `text` as an id part: lower case, words joined by "-", what follows a
/// comma (a unit) left out ("Origin across, mm": origin-across).
fn kebab(text: []const u8) []const u8 {
    const head = if (std.mem.indexOfScalar(u8, text, ',')) |k| text[0..k] else text;
    var out: std.ArrayList(u8) = .empty;
    const a = dvui.currentWindow().arena();
    var dash = false;
    for (head) |c| {
        if (std.ascii.isAlphanumeric(c)) {
            if (dash and out.items.len > 0) out.append(a, '-') catch {};
            dash = false;
            out.append(a, std.ascii.toLower(c)) catch {};
        } else dash = true;
    }
    if (out.items.len == 0 or !std.ascii.isLower(out.items[0])) out.insert(a, 0, 'x') catch {};
    return out.items;
}

/// A name as an id part, all of it (a list item: "Generic FDM, 0.4 mm
/// nozzle": generic-fdm-0-4-mm-nozzle), unlike a label's unit.
fn nameKey(name: []const u8) []const u8 {
    var out: std.ArrayList(u8) = .empty;
    const a = dvui.currentWindow().arena();
    var dash = false;
    for (name) |c| {
        if (std.ascii.isAlphanumeric(c)) {
            if (dash and out.items.len > 0) out.append(a, '-') catch {};
            dash = false;
            out.append(a, std.ascii.toLower(c)) catch {};
        } else dash = true;
    }
    if (out.items.len == 0 or !std.ascii.isLower(out.items[0])) out.insert(a, 0, 'x') catch {};
    return out.items;
}

/// The next element drawn is the item named `name` of list `list` (a
/// group; the registry has `<list>.*`).
pub fn listItem(list: []const u8, name: []const u8) void {
    next_element = std.fmt.allocPrint(dvui.currentWindow().arena(), "{s}.{s}", .{ list, nameKey(name) }) catch null;
}

/// A face's row (its role), as an item of `list`; its label.
pub fn faceItem(list: []const u8, role: []const u8) []const u8 {
    listItem(list, role);
    return role;
}

/// The id of item `name` of list `list`, for a button's `.tag`.
pub fn listTag(list: []const u8, name: []const u8) []const u8 {
    listItem(list, name);
    const id = next_element orelse return list;
    next_element = null;
    checkElement(id, .button, name);
    return uniqueTag(id);
}

/// The kind of the next element tagged, for the registry's check.
var next_kind: elements.Kind = .field;

/// GRAVEN_ELEMENTS_LOG: each element drawn that the registry lacks,
/// appended there ("id kind label"), to fill the registry from.
var elements_log: ?std.Io.File = null;

/// Checks a grouped element's id against the registry; logs one it lacks.
pub fn checkElement(id: []const u8, kind: elements.Kind, label: []const u8) void {
    if (elements.find(id) != null) return;
    dvui.log.err("element {s} ({s}) is not in the registry", .{ id, @tagName(kind) });
    if (elements_log) |f| {
        var buf: [512]u8 = undefined;
        const line = std.fmt.bufPrint(&buf, "{s} {s} {s}\n", .{ id, @tagName(kind), label }) catch return;
        var w = f.writerStreaming(dvui.io, &.{});
        w.interface.writeAll(line) catch {};
    }
}

/// The next row is element `id`, labelled `label` when it says more than
/// the registry's ("Depth, columns").
pub fn elementLabel(comptime id: []const u8, label: ?[]const u8) []const u8 {
    const l = asElement(id);
    return label orelse l;
}

/// The next row or button is element `id`; its label, from the registry.
pub fn asElement(comptime id: []const u8) []const u8 {
    next_element = id;
    return comptime elements.get(id).label;
}

/// "<section>.<label as an identifier>", for this frame; the element's id
/// when one was named (`asElement`).
pub fn tagFor(name: []const u8) []const u8 {
    const kind = next_kind;
    next_kind = .field;
    if (next_element) |id| {
        next_element = null;
        checkElement(id, kind, std.mem.trim(u8, name, " "));
        return uniqueTag(id);
    }
    if (elem_group.len > 0) {
        const id = std.fmt.allocPrint(dvui.currentWindow().arena(), "{s}.{s}", .{ elem_group, kebab(std.mem.trim(u8, name, " ")) }) catch return name;
        checkElement(id, kind, std.mem.trim(u8, name, " "));
        return uniqueTag(id);
    }
    return elementTag(lowerCamel(std.mem.trim(u8, name, " ")));
}

/// Tags the widget being laid out around this point (a property's row)
/// as `name` in the current scope.
pub fn tagParent(name: []const u8) void {
    if (std.mem.trim(u8, name, " ").len == 0) return;
    const wd = dvui.parentGet().data();
    const t = tagFor(name);
    last_row_tag = t;
    accepted.current_id = t;
    dvui.tag(t, .{ .id = wd.id, .rect = wd.rectScale().r, .visible = wd.visible() });
}

/// The last property row tagged: a dropdown in it answers to its tag.
var last_row_tag: []const u8 = "";

/// A choice the GUI's tests ask for: the dropdown in the row tagged `tag`
/// takes the entry `label` as if it had been picked from its list.
pub var test_choice: ?struct { tag: []const u8, label: []const u8 } = null;

/// `dvui.dropdown`, which the tests can make choose (`test_choice`).
pub fn tdropdown(src: std.builtin.SourceLocation, entries: []const []const u8, choice: dvui.DropdownChoice(usize), init_opts: dvui.DropdownInitOptions, opts: dvui.Options) bool {
    _ = init_opts;
    // Shown in the interface's language; picked (and asked for by tests)
    // by the code's own words.
    const shown: []const []const u8 = blk: {
        const out = dvui.currentWindow().arena().alloc([]const u8, entries.len) catch break :blk entries;
        for (entries, out) |e, *o| o.* = i18n.text(e);
        break :blk out;
    };
    const picked = menus.dropdown(src, shown, choice.choice, opts);
    if (test_choice) |want| if (choice == .choice and std.mem.eql(u8, want.tag, last_row_tag)) {
        for (entries, 0..) |e, i| if (std.mem.eql(u8, e, want.label)) {
            test_choice = null;
            if (choice.choice.* == i) return false;
            choice.choice.* = i;
            return true;
        };
    };
    return picked;
}

/// `dvui.checkbox`, tagged by its label in the current scope.
pub fn tcheckbox(src: std.builtin.SourceLocation, target: *bool, label: ?[]const u8, opts: dvui.Options) bool {
    var o = opts;
    if (o.tag == null) if (label) |l| {
        next_kind = .toggle;
        o.tag = tagFor(l);
    };
    const clicked = dvui.checkbox(src, target, if (label) |l| i18n.text(l) else null, o);
    if (!clicked and pressedByScript(o.tag)) {
        target.* = !target.*;
        return true;
    }
    return clicked;
}

/// `dvui.button`, tagged by its label in the current scope.
fn tbutton(src: std.builtin.SourceLocation, label: []const u8, init_opts: dvui.ButtonWidget.InitOptions, opts: dvui.Options) bool {
    var o = opts;
    if (o.tag == null) {
        next_kind = .button;
        o.tag = tagFor(label);
    }
    return virtualKey(dvui.button(src, label, init_opts, o), o.tag.?);
}

/// A button as a virtual key: a click is an event for its action, run at
/// the next frame's start by its handler. A button the registry lacks
/// (interface chrome: a Browser node's chevron, a view tab's close) acts
/// at once, where it is drawn.
fn virtualKey(clicked: bool, tag: []const u8) bool {
    recordDrawn(tag, 0);
    if (clicked) {
        if (buttonActionId(tag) == null) return true;
        pushButtonEvent(tag, 0);
        return false;
    }
    // A script's press of a button not in the registry (interface chrome).
    return pressedByScript(tag);
}

/// A button as a virtual key whose effect is a handler
/// (`button_handlers`): drawn, a click is an event for its action, with
/// `arg` (which of several things it stands for). `name` is its id's last
/// part in the current group (`cancel`; or its whole id, `.tag`); its
/// label is the element's (labels.zig), never written here.
pub fn keyButton(src: std.builtin.SourceLocation, name: []const u8, arg: i32, opts: dvui.Options) void {
    var o = opts;
    if (o.tag == null) {
        next_kind = .button;
        o.tag = tagFor(name);
    }
    keyButtonText(src, ui_labels.of(o.tag.?) orelse name, arg, o);
}

/// A button whose text is a name (a list's item: a grid, a material) or
/// a label with something filled in (`ui_labels.fmt`); tagged by it in
/// the current scope unless `.tag` is given.
pub fn keyButtonText(src: std.builtin.SourceLocation, text: []const u8, arg: i32, opts: dvui.Options) void {
    var o = opts;
    if (o.tag == null) {
        next_kind = .button;
        o.tag = tagFor(text);
    }
    const tag = o.tag.?;
    // Its widget id from its unique name unless the caller gave one.
    if (o.id_extra == null) o.id_extra = title_bar.nameId(tag, arg);
    if (hiddenButton(tag)) {
        // As `keyIcon`: a caller's `data_out` defined all the same.
        if (o.data_out) |out| out.* = dvui.parentGet().data().*;
        return;
    }
    recordDrawn(tag, arg);
    var cb: [48]u8 = undefined;
    const ch = choiceLook(&cb, tag, arg);
    // Offered by a key choice: its keys before its text, ringed.
    var lb: [128]u8 = undefined;
    const shown = if (ch.rest) |r| std.fmt.bufPrint(&lb, "{s}  {s}", .{ r, text }) catch text else text;
    if (ch.rest != null) {
        o.border = .all(2);
        o.color_border = .{ .color = dvui.themeGet().focus };
    }
    if (dvui.button(src, shown, .{}, o)) pushButtonEvent(tag, arg);
}

/// Whether button `tag` is kept out of sight: it, or the action it
/// stands for, unfinished outside developer mode (maturity.zig).
fn hiddenButton(tag: []const u8) bool {
    if (maturity.hidden(tag)) return true;
    if (elements.actionName(tag)) |a| return maturity.hidden(a);
    return false;
}

/// Element `id`'s tooltip over `r` (`alt`: its other one, see
/// `Element.tip_alt`), its key from the keymap after it.
pub fn elementTip(src: std.builtin.SourceLocation, r: dvui.Rect.Physical, comptime id: []const u8, alt: bool, id_extra: usize) void {
    if (hiddenButton(id)) return;
    const text = ui_labels.tip(id, alt);
    var kb: [48]u8 = undefined;
    if (ribbon_pane.badgeText(&kb, id, 0)) |k| {
        dvui.tooltip(src, .{ .active_rect = r }, "{s} ({s})", .{ text, k }, .{ .id_extra = id_extra });
    } else dvui.tooltip(src, .{ .active_rect = r }, "{s}", .{text}, .{ .id_extra = id_extra });
}

/// `elementTip` for an element known only at run time (a ribbon tile's,
/// from its layout's data): `e` is the registry's, found when loaded.
pub fn elementTipFor(src: std.builtin.SourceLocation, r: dvui.Rect.Physical, e: elements.Element, alt: bool, id_extra: usize) void {
    if (hiddenButton(e.id)) return;
    // No tip: its label.
    const text = if (e.tip.len > 0) ui_labels.tipOf(e, alt) else (ui_labels.of(e.id) orelse e.label);
    var kb: [48]u8 = undefined;
    if (ribbon_pane.badgeText(&kb, e.id, 0)) |k| {
        dvui.tooltip(src, .{ .active_rect = r }, "{s} ({s})", .{ text, k }, .{ .id_extra = id_extra });
    } else dvui.tooltip(src, .{ .active_rect = r }, "{s}", .{text}, .{ .id_extra = id_extra });
}

/// An icon button as a virtual key (see `keyButton`): `name` its id's last
/// part (or `.tag`), its label (the icon's name, a ribbon key's text) the
/// element's.
pub fn keyIcon(src: std.builtin.SourceLocation, name_part: []const u8, tvg: []const u8, arg: i32, opts: dvui.Options) void {
    var o = opts;
    if (o.tag == null) {
        next_kind = .button;
        o.tag = if (elem_group.len > 0) tagFor(name_part) else uniqueTag(std.fmt.allocPrint(dvui.currentWindow().arena(), "tool.{s}", .{name_part}) catch "tool");
    }
    const tag = o.tag.?;
    if (o.id_extra == null) o.id_extra = title_bar.nameId(tag, arg);
    // Not drawn (its tooltip, `elementTip`, is not either). A caller's
    // `data_out` still gets defined data (its parent's), since callers
    // read its rect for that tooltip: left undefined, a release build
    // crashed there (hidden caption keys in the sketch ribbon).
    if (hiddenButton(tag)) {
        if (o.data_out) |out| out.* = dvui.parentGet().data().*;
        return;
    }
    const name = ui_labels.of(tag) orelse name_part;
    recordDrawn(tag, arg);
    var wd: dvui.WidgetData = undefined;
    const out = o.data_out;
    o.data_out = &wd;
    // In the ribbon: a larger button, its icon in the upper part, its key
    // in a fade across the bottom. With a key choice open (G …), the keys
    // it offers lit, the keys left to type in their fade, the rest faint.
    var kb: [48]u8 = undefined;
    var cb: [48]u8 = undefined;
    const ch = choiceLook(&cb, tag, arg);
    const badge = if (ch.rest) |r| r else if (ribbon_pane.in_ribbon) (ribbon_pane.ribbon_next_badge orelse ribbon_pane.badgeText(&kb, tag, arg)) else null;
    ribbon_pane.ribbon_next_badge = null;
    const drop = if (ribbon_pane.in_ribbon) ribbon_pane.ribbon_next_drop else null;
    ribbon_pane.ribbon_next_drop = null;
    if (ch.own) o.color_fill = .{ .color = dvui.themeGet().focus.opacity(0.35) };
    const prev_a = if (ch.faint) dvui.alpha(0.35) else dvui.alpha(1);
    if (ribbon_pane.in_ribbon) {
        if (ribbon_pane.ribbonKey(src, name, tvg, o, drop, &wd)) pushButtonEvent(tag, arg);
    } else if (dvui.buttonIcon(src, name, tvg, .{}, .{}, o)) pushButtonEvent(tag, arg);
    dvui.alphaSet(prev_a);
    if (out) |d| d.* = wd;
    const r = wd.borderRectScale().r;
    if (ch.rest != null or ch.own) choiceRing(r);
    if (badge) |b| if (ribbon_pane.in_ribbon) ribbon_pane.keyFade(r, b) else ribbon_pane.keyBadge(r, b);
}

/// How a button looks with a key choice open (`keymap.choice`): one it
/// offers (`rest`: the keys left to type for it), the choice's own key
/// (the mode shown, G P's Polygon), or neither (faint, in the ribbon).
const ChoiceLook = struct { rest: ?[]const u8 = null, own: bool = false, faint: bool = false };
fn choiceLook(buf: *[48]u8, tag: []const u8, arg: i32) ChoiceLook {
    if (keymap.choice == null) return .{};
    const a = buttonActionId(tag) orelse return .{ .faint = ribbon_pane.in_ribbon };
    if (keymap.choiceRest(buf, a, arg)) |r| return .{ .rest = r };
    if (keymap.choiceOwn(a, arg)) return .{ .own = true };
    return .{ .faint = ribbon_pane.in_ribbon };
}

/// A ring round a key a choice offers.
fn choiceRing(r: dvui.Rect.Physical) void {
    const s = dvui.windowNaturalScale();
    r.outset(.all(1 * s)).stroke(.all(4 * s), .{ .thickness = 2 * s, .color = .{ .color = dvui.themeGet().focus } });
}

/// The ribbon's keys: square, side by side at this pitch, logical (64
/// device pixels at 200 %; the owner, 2026-11-22). An icon from an icon
/// file covers the whole key (its drawing inset in it); any other icon is
/// drawn at `ribbon_icon`, centred in the key's upper part.
/// The ribbon's key size (right-click the ribbon to choose; this machine's
/// setting, `ribbon.size`): the pitch in logical pixels. Medium is 64
/// device pixels at 200 % (the owner, 2026-11-22).
pub const RibbonSize = enum {
    small,
    medium,
    large,
    extra_large,

    pub fn pitch(z: RibbonSize) f32 {
        return switch (z) {
            .small => 24,
            .medium => 32,
            .large => 40,
            .extra_large => 48,
        };
    }

    pub fn label(z: RibbonSize) []const u8 {
        return switch (z) {
            .small => "Small keys",
            .medium => "Medium keys",
            .large => "Large keys",
            .extra_large => "Extra large keys",
        };
    }

    pub fn tag(z: RibbonSize) []const u8 {
        return switch (z) {
            .small => "ribbon-size.small",
            .medium => "ribbon-size.medium",
            .large => "ribbon-size.large",
            .extra_large => "ribbon-size.extra-large",
        };
    }
};
pub var ribbon_size: RibbonSize = .medium;

/// The constraint pop-up for a chosen construction line (K with it
/// chosen): which line, where it opened, the frame it was asked in.
pub var constrain_menu: ?struct { space: usize, index: usize } = null;
pub var constrain_menu_from: dvui.Rect.Natural = .{};
pub var constrain_menu_frame: i128 = 0;

fn openConstrainMenu(space: usize, index: usize) void {
    constrain_menu = .{ .space = space, .index = index };
    const m = dvui.currentWindow().mouse_pt;
    const ns = dvui.windowNaturalScale();
    constrain_menu_from = .{ .x = m.x / ns, .y = m.y / ns, .w = 1, .h = 1 };
    constrain_menu_frame = dvui.frameTimeNS();
    dvui.refresh(null, @src(), null);
}

fn constrainMenuClosed(_: *anyopaque, _: dvui.MenuWidget.CloseReason) void {
    closeConstrainMenu();
}

/// The pop-up closed, the keyboard back on the canvas (the menu's
/// subwindow had it).
pub fn closeConstrainMenu() void {
    constrain_menu = null;
    const main_sw = dvui.currentWindow().data().id;
    dvui.focusSubwindow(main_sw, null);
    if (flow_view.caret.canvas_id) |id| dvui.focusWidget(id, main_sw, null);
}

/// The pop-up: Horizontal, Vertical, and Distance from… (a line already
/// horizontal or vertical), each with its key.
pub fn constrainMenu() void {
    const cm = constrain_menu orelse return;
    const prev_root = dvui.MenuWidget.Root.set(.{ .ptr = @ptrCast(&constrain_menu), .close = constrainMenuClosed });
    defer _ = dvui.MenuWidget.Root.set(prev_root);
    var fm = menus.floatingMenu(@src(), .{ .from = constrain_menu_from, .style = .popup }, .{});
    defer fm.deinit();
    const straight = guideFeature(cm.space, cm.index) != null;
    inline for (.{ "constrain-menu.horizontal", "constrain-menu.vertical", "constrain-menu.distance" }, 0..) |id, i| {
        const tag = uniqueTag(id);
        recordDrawn(tag, 0);
        const off = i == 2 and !straight;
        var bw: dvui.ButtonWidget = undefined;
        bw.init(@src(), .{}, .{ .expand = .horizontal, .id_extra = i, .tag = tag, .margin = .all(1), .padding = .{ .x = 8, .w = 8, .y = 3, .h = 4 } });
        bw.processEvents();
        bw.drawBackground();
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
            defer row.deinit();
            const ink = dvui.themeGet().color(.window, .text);
            dvui.labelNoFmt(@src(), comptime elements.get(id).label, .{}, .{ .padding = .all(0), .margin = .all(0), .expand = .horizontal, .color_text = if (off) .{ .color = ink.opacity(0.4) } else null });
            var kb: [24]u8 = undefined;
            if (keymap.shortcut(&kb, kmode("canvas.constrain-menu"), kact(id), 0)) |sc| dvui.labelNoFmt(@src(), sc, .{}, .{ .padding = .{ .x = 16 }, .margin = .all(0), .color_text = .{ .color = ink.opacity(0.55) } });
        }
        if (bw.clicked()) pushButtonEvent(tag, 0);
        bw.drawFocus();
        bw.deinit();
    }
}

/// The construction line the pop-up is for, held horizontal or vertical
/// (turned about its point): one step.
fn holdGuide(lock: layout.model.GuideLock) void {
    const cm = constrain_menu orelse return;
    closeConstrainMenu();
    if (cm.space >= doc.state.model.spaces.items.len) return;
    const list = doc.state.model.spaces.items[cm.space].guides.items;
    if (cm.index >= list.len) return;
    const g = list[cm.index];
    const angle: f64 = if (lock == .horizontal) 0 else 90;
    act(.setGuide, .{ cm.space, cm.index, doc.state.model.placeOf(g.id), angle, lock }) catch return;
    tell(if (lock == .horizontal) "Held horizontal. " else "Held vertical. ");
}

/// A horizontal or vertical construction line as the Constrain tool's
/// first pick (its height or place across, along it); null for a line at
/// another angle.
fn guideFeature(space: usize, index: usize) ?canvas_select.FeatureHit {
    if (space >= doc.state.model.spaces.items.len) return null;
    const list = doc.state.model.spaces.items[space].guides.items;
    if (index >= list.len) return null;
    const g = list[index];
    const r = g.angle * std.math.pi / 180;
    const horizontal = @abs(@sin(r)) < 1e-9;
    if (!horizontal and @abs(@cos(r)) >= 1e-9) return null;
    const far = 1e5;
    const clip: geom.Box = if (doc.canvas_free) |cf| canvas_tracks.guideClipBox(cf.area, space) else .{ .x0 = -far, .x1 = far, .y0 = -far, .y1 = far };
    const seg = g.clip(doc.state.model.placeOf(g.id), clip) orelse return null;
    return .{ .end = .{ .object = g.id, .feature = if (horizontal) .origin_y else .origin_x }, .parent = .{ .space = space }, .p0 = seg[0], .p1 = seg[1] };
}

/// A button's effect, by its action (elements.zig: the button's id),
/// working on the context it was pressed in and its argument.
pub const ButtonHandler = struct { action: keymap.ActionId, run: *const fn (arg: i32) void };

pub fn handler(comptime name: []const u8, f: *const fn (arg: i32) void) ButtonHandler {
    return .{ .action = comptime kact(name), .run = f };
}

/// A button whose action is the app's own (its key's, in `runAction`).
fn keyHandler(comptime name: []const u8) ButtonHandler {
    return handler(name, struct {
        fn f(arg: i32) void {
            _ = runAction(.{ .action = comptime kact(name), .arg = arg });
        }
    }.f);
}

/// The window shell's buttons: views and tabs, the ribbon, dialogs, the project, tools.
const handlers_shell = [_]ButtonHandler{
    // Part Design's tools and the 3D view's planes: their keys' actions.
    keyHandler("tool.pad"),
    keyHandler("tool.pocket"),
    keyHandler("tool.round-edges"),
    keyHandler("view.cut-plane"),
    keyHandler("view.reference-plane"),
    keyHandler("view.project-plane"),
    handler("problem.fix", struct {
        fn f(arg: i32) void {
            const pm = problem_menu orelse return;
            problem_menu = null;
            const p = problemByKey(pm.key) orelse return;
            const fs = fixes(p.kind);
            if (arg >= 0 and arg < fs.len) fs[@intCast(arg)].run(p);
        }
    }.f),
    handler("log.clear", struct {
        fn f(_: i32) void {
            msg_log.clear();
        }
    }.f),
    // The windows' tabs: an argument is a view's index + 1 (0: the active
    // view), meaning that view's window.
    handler("views.add", struct {
        fn f(arg: i32) void {
            const v: u8 = if (arg > 0) @intCast((arg & 0xff) - 1) else vl.active;
            const leaf = vl.leafOf(v) orelse return;
            tab_add_leaf = leaf;
            tab_add_new = true;
            tab_add_filter = @splat(0);
        }
    }.f),
    handler("views.divider", struct {
        fn f(arg: i32) void {
            openDividerMenu(argSplit(arg));
        }
    }.f),
    handler("views.swap", struct {
        fn f(arg: i32) void {
            divider_menu = null;
            vl.swap(argSplit(arg) orelse return);
        }
    }.f),
    handler("views.even-out", struct {
        fn f(arg: i32) void {
            divider_menu = null;
            vl.evenOut(argSplit(arg) orelse return);
        }
    }.f),
    handler("views.turn", struct {
        fn f(arg: i32) void {
            divider_menu = null;
            vl.turn(argSplit(arg) orelse return);
        }
    }.f),
    handler("views.tabs.*", struct {
        fn f(arg: i32) void {
            tab_add_leaf = null;
            if (arg < 0 or arg >= docviews.max_views) return;
            const v: u8 = @intCast(arg);
            if (vl.open[v]) activateView(v);
        }
    }.f),
    handler("views.page-prev", struct {
        fn f(arg: i32) void {
            flipPage(if (arg > 1) @intCast(arg - 1) else vl.active, false, arg == 1);
        }
    }.f),
    handler("views.page-next", struct {
        fn f(arg: i32) void {
            flipPage(if (arg > 1) @intCast(arg - 1) else vl.active, true, arg == 1);
        }
    }.f),
    handler("views.contexts.*", struct {
        fn f(arg: i32) void {
            const leaf = tab_add_leaf orelse vl.leafOf(vl.active) orelse return;
            tab_add_leaf = null;
            var buf: [128]ViewContext = undefined;
            const all = viewContexts(&buf);
            if (arg < 0 or arg >= all.len) return;
            addToWindow(leaf, all[@intCast(arg)]);
        }
    }.f),
    // The project's home page.
    handler("project.new-part", struct {
        fn f(_: i32) void {
            newPart(last_units);
        }
    }.f),
    handler("project.load-part", struct {
        fn f(_: i32) void {
            askForFile(.load_part);
        }
    }.f),
    handler("project.reference-part", struct {
        fn f(_: i32) void {
            askForFile(.reference_part);
        }
    }.f),
    handler("project.add-file", struct {
        fn f(_: i32) void {
            askForFile(.add_file);
        }
    }.f),
    handler("project.add-link", struct {
        fn f(_: i32) void {
            file_prompt = .add_link;
            file_prompt_new = true;
            file_prompt_system = false;
        }
    }.f),
    handler("project.fetch-links", struct {
        fn f(_: i32) void {
            fetchLinks();
        }
    }.f),
    handler("project.save-project", struct {
        fn f(_: i32) void {
            saveProject();
        }
    }.f),
    handler("project.parts.*", struct {
        fn f(arg: i32) void {
            if (arg > 0) activatePart(@intCast(arg));
        }
    }.f),
    handler("project.listed.*", struct {
        fn f(arg: i32) void {
            if (arg < 0 or arg >= project.parts.items.len) return;
            const dir = project_dir orelse return;
            const p = std.fs.path.join(dvui.currentWindow().arena(), &.{ dir, project.parts.items[@intCast(arg)].file }) catch return;
            openDocument(p);
        }
    }.f),
    handler("project.files.*", struct {
        fn f(_: i32) void {}
    }.f),
    handler("project.links.*", struct {
        fn f(_: i32) void {}
    }.f),
    handler("views.parts.*", struct {
        fn f(arg: i32) void {
            const leaf = tab_add_leaf orelse vl.leafOf(vl.active) orelse return;
            tab_add_leaf = null;
            if (arg <= 0) return;
            showPartInWindow(leaf, @intCast(arg));
        }
    }.f),
    handler("views.close", struct {
        fn f(arg: i32) void {
            const v: u8 = if (arg > 0) @intCast(arg - 1) else vl.active;
            if (v < docviews.max_views and vl.open[v]) closeView(v);
        }
    }.f),
    handler("views.split-across", struct {
        fn f(arg: i32) void {
            if (canvas_prompt) return;
            if (arg & 0xff > 0) {
                const v: u8 = @intCast((arg & 0xff) - 1);
                if (v < docviews.max_views and vl.open[v] and v != vl.active) activateView(v);
            }
            splitView(if (arg & 0x100 != 0) .down else .across);
        }
    }.f),
    // The tools.
    // The ribbon's Zoom to context: the view action its key (0) runs.
    handler("view.snap-grid", struct {
        fn f(_: i32) void {
            canvas_snap.toggleSnapGrid();
        }
    }.f),
    handler("view.rulers", struct {
        fn f(arg: i32) void {
            canvas_rulers.setRulers(arg);
        }
    }.f),
    handler("view.zoom-fit", struct {
        fn f(_: i32) void {
            zoomToFit();
        }
    }.f),
    handler("tool.constrain", struct {
        fn f(_: i32) void {
            doc.state.drag = null;
            doc.constrain_first = null;
            // A construction line chosen: the tool is applied to it, its
            // constraints offered (the owner, 2026-11-23).
            if (doc.state.tool != .constrain) if (doc.state.context == .guide) {
                openConstrainMenu(doc.state.context.guide.space, doc.state.context.guide.index);
                return;
            };
            // Objects chosen: their constraints offered (W, H, G, T, B, L, R).
            if (doc.state.tool != .constrain) if (canvas_pointer.openObjectsMenu()) return;
            doc.constrain_batch = null;
            canvas_pointer.constrain_measure = false;
            doc.state.tool = if (doc.state.tool == .constrain) .select else .constrain;
        }
    }.f),
    handler("tool.add-prototype", struct {
        fn f(_: i32) void {
            addPrototype() catch {
                tell("The prototype was not added. ");
            };
        }
    }.f),
    handler("tool.duplicate-prototype", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .prototype => |id| id,
                else => return,
            };
            duplicatePrototype(id) catch {
                tell("The prototype was not duplicated. ");
            };
        }
    }.f),
    handler("tool.delete-prototype", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .prototype => |id| id,
                else => return,
            };
            if (act(.removePrototype, .{id})) {
                doc.state.context = .prototypes;
            } else |err| tell(if (err == error.PrototypeInUse) "Tiles are still made from this prototype: switch them first. " else "The prototype was not deleted. ");
        }
    }.f),
    handler("tool.new-sketch", struct {
        fn f(_: i32) void {
            doc.state.drag = null;
            new_sketch_pending = true;
            // A panel given depth as the context: the sketch on its top
            // face, as Part Design's (the owner, 2026-12-03).
            new_sketch_on = if (contextPanel()) |pi| (if (doc.state.model.panels.items[pi].fab.layers.len > 0) pi else null) else null;
            dvui.refresh(null, @src(), null);
        }
    }.f),
    handler("tool.add-shape", struct {
        fn f(_: i32) void {
            if (!canvas_ribbon.inDrawingContainer() and doc.state.context != .space and doc.state.tool != .add_art) {
                tell("Shapes are drawn on the canvas, a frame or a panel: choose one first. ");
                return;
            }
            doc.state.drag = null;
            doc.state.tool = if (doc.state.tool == .add_art) .select else .add_art;
        }
    }.f),
    handler("tool.layout-column-of-rows", struct {
        fn f(_: i32) void {
            tracksMode(.row, .region);
        }
    }.f),
    handler("tool.layout-row-of-columns", struct {
        fn f(_: i32) void {
            tracksMode(.column, .region);
        }
    }.f),
    handler("tool.layout-single-track", struct {
        fn f(_: i32) void {
            tracksMode(.row, .track);
        }
    }.f),
    handler("tool.layout-single-column", struct {
        fn f(_: i32) void {
            tracksMode(.column, .track);
        }
    }.f),
    handler("tool.fit-to-tiles", struct {
        fn f(_: i32) void {
            const r = switch (doc.state.context) {
                .region => |r| r,
                else => return,
            };
            tell(if (flow_view.fitRegion(r.parent, r.region)) "" else "The tracks already fit their content (or hold none). ");
        }
    }.f),
    handler("tool.construction-line", struct {
        fn f(_: i32) void {
            doc.state.drag = null;
            doc.guide_start = null;
            canvas_tracks.guide_pending = false;
            doc.state.tool = if (doc.state.tool == .construction) .select else .construction;
        }
    }.f),
    handler("guide.remove", struct {
        fn f(_: i32) void {
            switch (doc.state.context) {
                .guide => |g| {
                    act(.removeGuide, .{ g.space, g.index }) catch return;
                    doc.state.context = workspaceContext();
                },
                else => {},
            }
        }
    }.f),
    handler("tool.select-boundaries", struct {
        fn f(_: i32) void {
            if (doc.canvas_eq != null) eq_edit.leaveCanvasEquation();
            canvas_snap.boundary_mode = !canvas_snap.boundary_mode;
            tell(if (canvas_snap.boundary_mode) "Select boundaries on: the nearest boundary is highlighted; a click selects its container (B turns it off). " else "Select boundaries off. ");
        }
    }.f),
    handler("tool.transform", struct {
        fn f(_: i32) void {
            doc.state.drag = null;
            canvas_transform.xf_drag = null;
            doc.state.tool = if (doc.state.tool == .transform) .select else .transform;
            if (doc.state.tool == .transform and canvas_transform.xfTarget() == null) tell("Transform: choose an object first (a track, line art or a placed figure). ");
        }
    }.f),
    handler("tool.transform-mode", struct {
        fn f(_: i32) void {
            canvas_transform.xf_mode = switch (canvas_transform.xf_mode) {
                .rotate => .skew,
                .skew => .scale,
                .scale => .rotate,
            };
        }
    }.f),
    handler("tool.select-area", struct {
        fn f(_: i32) void {
            doc.state.drag = null;
            doc.state.tool = if (doc.state.tool == .select_area) .select else .select_area;
        }
    }.f),
    // The Tools pane's tabs, and the Layers palette (the active view's
    // space; its argument a layer's index, bottom first).
    handler("ribbon.layers", struct {
        fn f(_: i32) void {
            ribbon_pane.openDrop(.layers);
        }
    }.f),
    handler("ribbon-size.*", struct {
        fn f(arg: i32) void {
            const all = std.enums.values(RibbonSize);
            if (arg >= 0 and arg < all.len) ribbon_size = all[@intCast(arg)];
            ribbon_pane.ribbon_size_menu = false;
        }
    }.f),
    handler("ribbon.styles", struct {
        fn f(_: i32) void {
            ribbon_pane.openDrop(.styles);
        }
    }.f),
    handler("ribbon.drop.shape", struct {
        fn f(_: i32) void {
            ribbon_pane.openDrop(.shape);
        }
    }.f),
    handler("ribbon.drop.extensions", struct {
        fn f(_: i32) void {
            ribbon_pane.openDrop(.extensions);
        }
    }.f),
    handler("ribbon.extension.*", struct {
        fn f(arg: i32) void {
            if (arg < 0 or arg >= wasm_widgets.exts.len) return;
            ribbon_pane.drop_open = null;
            wasm_widgets.chosen = @intCast(arg);
            // Chosen: loaded now (its icon joins the ribbon), then used.
            if (!wasm_widgets.ready(wasm_widgets.chosen)) {
                const x = wasm_widgets.exts[wasm_widgets.chosen];
                sayFmt(.warning, "{s} could not be loaded: {s}. ", .{ x.name, x.failed orelse "unknown" });
                return;
            }
            showExtension(wasm_widgets.chosen);
        }
    }.f),
    handler("tool.extensions", struct {
        fn f(_: i32) void {
            ribbon_pane.openDrop(.extensions);
        }
    }.f),
    handler("tool.extension-chosen", struct {
        fn f(arg: i32) void {
            if (arg < 0 or arg >= wasm_widgets.exts.len) return;
            wasm_widgets.chosen = @intCast(arg);
            showExtension(wasm_widgets.chosen);
        }
    }.f),
    handler("ribbon.drop.array", struct {
        fn f(_: i32) void {
            ribbon_pane.openDrop(.array);
        }
    }.f),
    handler("ribbon.drop.sketch-tool", struct {
        fn f(arg: i32) void {
            const g: usize = @intCast(arg);
            if (g >= sketch_tools.sk_geo_tools.len) return;
            // Its ▾ again: shut.
            const same = ribbon_pane.drop_open == .sketch_tool and sketch_ribbon.drop_sk_group == g;
            sketch_ribbon.drop_sk_group = g;
            ribbon_pane.drop_anchor.set(.sketch_tool, sketch_ribbon.sk_key_rects[g]);
            if (same) ribbon_pane.openDrop(.sketch_tool) else {
                ribbon_pane.drop_open = null;
                ribbon_pane.openDrop(.sketch_tool);
            }
        }
    }.f),
    handler("tool.add-array", struct {
        fn f(_: i32) void {
            // On: off. Off: its drop, to choose the counts and Apply.
            if (doc.state.tool == .add_array) {
                doc.state.tool = .select;
                doc.state.drag = null;
                return;
            }
            ribbon_pane.openDrop(.array);
        }
    }.f),
    handler("ribbon.array.*", struct {
        fn f(arg: i32) void {
            if (arg == 0 or arg == 1) array_tool.polar = arg == 1;
        }
    }.f),
    handler("ribbon.drop.tracks", struct {
        fn f(_: i32) void {
            ribbon_pane.openDrop(.tracks);
        }
    }.f),
    handler("ribbon.shape.*", struct {
        fn f(arg: i32) void {
            if (arg < 0 or arg >= ribbon_pane.shape_names.len) return;
            ribbon_pane.drop_open = null;
            if (!canvas_ribbon.inDrawingContainer() and doc.state.context != .space) {
                tell("Shapes are drawn on the canvas, a frame or a panel: choose one first. ");
                return;
            }
            shape_kind = @fromBackingInt(@intCast(arg));
            doc.polygon_pts.clearRetainingCapacity();
            doc.state.drag = null;
            doc.state.tool = .add_art;
            ribbon_pane.drop_open = null;
        }
    }.f),
    handler("ribbon.tracks.*", struct {
        fn f(arg: i32) void {
            ribbon_pane.drop_open = null;
            switch (arg) {
                0 => tracksMode(.row, .region),
                1 => tracksMode(.column, .region),
                2 => tracksMode(.row, .track),
                3 => tracksMode(.column, .track),
                else => {},
            }
        }
    }.f),
    handler("status.*", struct {
        fn f(_: i32) void {
            actualSize();
        }
    }.f),
    // The display and screen-size windows.
    handler("dialog.display.screen-size", struct {
        fn f(_: i32) void {
            display_window = false;
            openSizeWindow();
        }
    }.f),
    handler("dialog.display.reset", struct {
        fn f(_: i32) void {
            display.set(.{});
        }
    }.f),
    handler("dialog.display.close", struct {
        fn f(_: i32) void {
            display_window = false;
        }
    }.f),
    handler("dialog.size.use-estimate", struct {
        fn f(_: i32) void {
            display.setPxPerMm(null);
            size_window = false;
        }
    }.f),
    // Unsaved changes found on opening.
    // Linked images changed on disk: taken as they are now.
    handler("dialog.linked-images.use-the-files-as-they-are-now", struct {
        fn f(_: i32) void {
            canvas_images.acceptChangedImages();
        }
    }.f),
    // A read-only file opened: saved as another file now.
    handler("dialog.no-project.open-a-project", struct {
        fn f(_: i32) void {
            projectForPart(false);
        }
    }.f),
    handler("dialog.read-only.save-as", struct {
        fn f(_: i32) void {
            read_only_notice = 0;
            saveAs();
        }
    }.f),
    handler("dialog.recovery.cancel", struct {
        fn f(_: i32) void {
            const rec = &(recovery orelse return);
            rec.opened.model.deinit();
            rec.opened.history.deinit();
            doc.state.gpa.free(rec.path);
            recovery = null;
        }
    }.f),
    handler("dialog.recovery.discard-them", struct {
        fn f(_: i32) void {
            const rec = &(recovery orelse return);
            var bb: [std.fs.max_path_bytes]u8 = undefined;
            const copy = backup(rec.path, &bb);
            rec.opened.discardUnsaved() catch {
                tell("The saved document could not be rebuilt. ");
                return;
            };
            finishRecovery(rec, .save);
            tell(if (copy) |c| std.fmt.bufPrint(&status_buf, "Opened as last saved. The file as it was is kept as {s}. ", .{std.fs.path.basename(c)}) catch "Opened as last saved. " else "Opened as last saved. A backup copy could not be made. ");
        }
    }.f),
    handler("dialog.recovery.keep-them", struct {
        fn f(_: i32) void {
            const rec = &(recovery orelse return);
            finishRecovery(rec, .autosave);
            tell("Opened with the changes kept; they are not saved yet. ");
        }
    }.f),
    // A save that did not reach its file.
    handler("dialog.pending-save.finish-saving", struct {
        fn f(_: i32) void {
            const path = pending_transfer orelse return;
            pending_transfer = null;
            defer doc.state.gpa.free(path);
            if (!staged_save.finishPending(path)) {
                tell("It still could not be written there: the save stays kept in the work folder. ");
                return;
            }
            openDocument(path);
            tell("The save is finished: the file now holds it. ");
        }
    }.f),
    handler("dialog.pending-save.save-elsewhere", struct {
        fn f(_: i32) void {
            const path = pending_transfer orelse return;
            pending_transfer = null;
            defer doc.state.gpa.free(path);
            openPendingElsewhere(path);
            staged_save.dropPending(path);
        }
    }.f),
    handler("dialog.pending-save.discard-it", struct {
        fn f(_: i32) void {
            const path = pending_transfer orelse return;
            pending_transfer = null;
            defer doc.state.gpa.free(path);
            staged_save.dropPending(path);
            openDocument(path);
        }
    }.f),
    // The file changed elsewhere since this session wrote it.
    handler("dialog.contention.not-now", struct {
        fn f(_: i32) void {
            contention = null;
            after_save = null;
            tell("Not written: the file was changed elsewhere. Your changes are still here, and in the recovery log. ");
        }
    }.f),
    handler("dialog.contention.load-theirs", struct {
        fn f(_: i32) void {
            const path = doc.file_path orelse return;
            contention = null;
            after_save = null;
            // Mine first, as a copy beside it.
            var nb: [std.fs.max_path_bytes]u8 = undefined;
            const mine = sideName(&nb, path, "mine");
            const theirs = doc.state.gpa.dupe(u8, path) catch return;
            defer doc.state.gpa.free(theirs);
            if (!writeTo(mine, .save, true)) return;
            var kept: [std.fs.max_path_bytes]u8 = undefined;
            const kept_name = std.fmt.bufPrint(&kept, "{s}", .{std.fs.path.basename(mine)}) catch "";
            openDocument(theirs);
            if (recovery == null) tell(std.fmt.bufPrint(&status_buf, "Opened theirs. Your version is saved as {s}. ", .{kept_name}) catch "Opened theirs. ");
        }
    }.f),
    handler("dialog.contention.save-mine-as", struct {
        fn f(_: i32) void {
            contention = null;
            saveAs();
        }
    }.f),
    handler("dialog.contention.overwrite-with-mine", struct {
        fn f(_: i32) void {
            const path = doc.file_path orelse return;
            const kind = contention orelse return;
            contention = null;
            var bb: [std.fs.max_path_bytes]u8 = undefined;
            const copy = backup(path, &bb);
            if (writeTo(path, kind, true)) {
                tell(if (copy) |c| std.fmt.bufPrint(&status_buf, "Written over it. Theirs is kept as {s}. ", .{std.fs.path.basename(c)}) catch "Written over it. " else "Written over it. ");
            }
        }
    }.f),
    // Leaving a document with unsaved changes.
    handler("dialog.leave.cancel", struct {
        fn f(_: i32) void {
            leave_prompt = null;
        }
    }.f),
    handler("dialog.leave.don-t-save", struct {
        fn f(_: i32) void {
            const p = leave_prompt orelse return;
            leave_prompt = null;
            recovery_log.dropCurrent();
            proceed(p);
        }
    }.f),
    handler("dialog.leave.save", struct {
        fn f(_: i32) void {
            const p = leave_prompt orelse return;
            leave_prompt = null;
            after_save = p;
            save();
        }
    }.f),
    handler("views.new-sketch", struct {
        fn f(_: i32) void {
            tab_add_leaf = null;
            sketch_session.newSketchInOwnSpace();
        }
    }.f),
    handler("tool.insert-figure", struct {
        fn f(_: i32) void {
            doc.state.drag = null;
            if (doc.state.tool == .insert_figure) {
                doc.state.tool = .select;
                return;
            }
            const fi = switch (doc.state.context) {
                .figure_def => |i| i,
                else => {
                    tell("Choose a figure in the Browser first: it is what is inserted. ");
                    return;
                },
            };
            if (fi >= doc.state.model.figures.items.len) return;
            if (doc.state.model.figures.items[fi].bounds().isEmpty()) {
                tell("That figure has no ink to place. ");
                return;
            }
            doc.insert_figure = doc.state.model.figures.items[fi].id;
            doc.state.tool = .insert_figure;
        }
    }.f),
    // Promote to panel (the owner, 2026-12-02): a shape, or an enclosed
    // sketch's view, becomes a panel, a part its process makes.
    handler("tool.promote-to-panel", struct {
        fn f(_: i32) void {
            switch (doc.state.context) {
                .panel => |pi| {
                    if (doc.state.model.panels.items[pi].promoted) {
                        tell("It is a panel already. ");
                        return;
                    }
                    act(.setPanelPromoted, .{ pi, true }) catch return;
                    tell("Promoted to a panel: a part its process makes; its parameters still drive its outline. ");
                },
                .sketch => |v| {
                    if (act(.makeSketchPanel, .{ v.space, v.index })) |pi| {
                        doc.state.context = .{ .panel = pi };
                        tell("Promoted to a panel, made from the sketch's outlines: it follows the sketch. ");
                    } else |err| doc.state.status = switch (err) {
                        error.NotEnclosed => "Only an enclosed sketch makes a panel: one outermost closed outline. ",
                        else => "The panel was not made. ",
                    };
                },
                else => tell("Choose a shape, or an inset of an enclosed sketch, to promote. "),
            }
        }
    }.f),
};

/// The sketch editor's buttons: constraints, wires, polygons, fills, figures.
const handlers_sketch = [_]ButtonHandler{
    handler("external.face.*", struct {
        fn f(arg: i32) void {
            if (arg >= 0) sketch_external.skAddExternalFace(@intCast(arg));
        }
    }.f),
    handler("constrain-menu.horizontal", struct {
        fn f(_: i32) void {
            holdGuide(.horizontal);
        }
    }.f),
    handler("constrain-menu.vertical", struct {
        fn f(_: i32) void {
            holdGuide(.vertical);
        }
    }.f),
    handler("constrain-menu.distance", struct {
        fn f(_: i32) void {
            const cm = constrain_menu orelse return;
            closeConstrainMenu();
            const hit = guideFeature(cm.space, cm.index) orelse {
                tell("A distance needs the line horizontal or vertical first (H or V). ");
                return;
            };
            doc.state.tool = .constrain;
            doc.constrain_first = hit;
            tell("Distance: click what the line keeps to. ");
        }
    }.f),
    handler("constrain-menu.close", struct {
        fn f(_: i32) void {
            closeConstrainMenu();
        }
    }.f),
    handler("constrain-objects.equal-width", struct {
        fn f(_: i32) void {
            canvas_pointer.equalSizes(false);
        }
    }.f),
    handler("constrain-objects.equal-height", struct {
        fn f(_: i32) void {
            canvas_pointer.equalSizes(true);
        }
    }.f),
    handler("constrain-objects.gap", struct {
        fn f(_: i32) void {
            canvas_pointer.gapsPrompt();
        }
    }.f),
    handler("constrain-objects.top", struct {
        fn f(_: i32) void {
            canvas_pointer.edgesPick(.top);
        }
    }.f),
    handler("constrain-objects.bottom", struct {
        fn f(_: i32) void {
            canvas_pointer.edgesPick(.bottom);
        }
    }.f),
    handler("constrain-objects.left", struct {
        fn f(_: i32) void {
            canvas_pointer.edgesPick(.left);
        }
    }.f),
    handler("constrain-objects.right", struct {
        fn f(_: i32) void {
            canvas_pointer.edgesPick(.right);
        }
    }.f),
    handler("constrain-objects.measure", struct {
        fn f(_: i32) void {
            canvas_pointer.closeObjectsMenu();
            doc.constrain_batch = null;
            doc.state.tool = .constrain;
            doc.constrain_first = null;
            canvas_pointer.constrain_measure = true;
            tell("Measure: pick a feature, then another. The dimension follows them and moves nothing. ");
        }
    }.f),
    handler("constraint.driving-or-reference", struct {
        fn f(_: i32) void {
            const id = doc.picked_constraint orelse return;
            canvas_dims.toggleDriving(id);
        }
    }.f),
    handler("constrain-objects.close", struct {
        fn f(_: i32) void {
            canvas_pointer.closeObjectsMenu();
            doc.constrain_batch = null;
        }
    }.f),
    handler("sketches.make-a-text-sheet", struct {
        fn f(_: i32) void {
            var nb: [96]u8 = undefined;
            const name = doc.state.model.freshName(&nb, .sheets, "Texts");
            if (act(.makeTextSheet, .{ name, @as([]const []const u8, &.{ "de", "fr" }) })) |id| {
                doc.state.context = .{ .sheet = id };
                openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
                tell("Text sheet made, open beside the canvas: a row a caption, its default text, then a column a language (rename them in the sheet). ");
            } else |_| tell("The sheet was not made. ");
        }
    }.f),
    handler("array.apply", struct {
        fn f(_: i32) void {
            ribbon_pane.drop_open = null;
            if (!(doc.state.context == .space or doc.state.context == .panel)) {
                tell("An array goes on a canvas, a frame or a panel: choose one first. ");
                return;
            }
            doc.state.drag = null;
            doc.state.tool = .add_array;
            focusCanvas();
        }
    }.f),
    // Constraints.
    handler("constraint.place-it-as-at-first", struct {
        fn f(_: i32) void {
            const id = doc.picked_constraint orelse return;
            act(.setConstraintPlace, .{ id, .{} }) catch {};
        }
    }.f),
    handler("constraints-list.remove-abandoned", struct {
        fn f(_: i32) void {
            canvas_dims.removeAbandoned();
        }
    }.f),
    handler("constraint.remove", struct {
        fn f(_: i32) void {
            const id = doc.picked_constraint orelse return;
            act(.removeConstraint, .{id}) catch {};
            doc.picked_constraint = null;
        }
    }.f),
    handler("constraints.origin-at.*", struct {
        fn f(arg: i32) void {
            const id = canvas_select.contextObject() orelse return;
            const thirds = [_]layout.model.Third{ .low, .mid, .high };
            const k: usize = @intCast(arg);
            // Rows from the top (high), columns from the left (low).
            const y = thirds[2 - k / 3];
            const x = thirds[k % 3];
            act(.setObjectOrigin, .{ id, layout.model.OriginPoint{ .x = x, .y = y } }) catch {};
        }
    }.f),
    // The sketch editor.
    handler("sketch.summary.accept-and-leave", struct {
        fn f(_: i32) void {
            sketch_session.finishSketch();
        }
    }.f),
    handler("sketch.summary.back-to-sketching", struct {
        fn f(_: i32) void {
            sketch_draw.sk_summary = false;
        }
    }.f),
    handler("wire.hold-length", struct {
        fn f(_: i32) void {
            const w = sketch_paths.skPathToHold() orelse return tell("Hold length: select a path (curves end to end) first. ");
            sketch_paths.skHoldWireLength(w, false);
        }
    }.f),
    handler("path.hold-length", struct {
        fn f(_: i32) void {
            const w = sketch_paths.skPathToHold() orelse return tell("Hold length: select a path (curves end to end) first. ");
            sketch_paths.skHoldWireLength(w, false);
        }
    }.f),
    handler("wire.hold-part-length", struct {
        fn f(_: i32) void {
            const it = sketch_session.skItem() orelse return;
            const w = sketch_paths.skSelectedWire(it.sketch) orelse return;
            sketch_paths.skHoldWireLength(w, true);
        }
    }.f),
    handler("wire.remove-marks", struct {
        fn f(_: i32) void {
            const it = sketch_session.skItem() orelse return;
            const w = sketch_paths.skSelectedWire(it.sketch) orelse return;
            doc.sk_sel.clearRetainingCapacity();
            if (sketch_session.skEdit(.{ .unwire = w }) != null) tell("The marks are off the path. ");
        }
    }.f),
    handler("sketch.palette.select", struct {
        fn f(_: i32) void {
            sketch_tools.sk_tool = .none;
            sketch_ink.sk_ink_tool = .none;
            doc.sk_nclicks = 0;
        }
    }.f),
    handler("sketch.palette.construction", struct {
        fn f(_: i32) void {
            sketch_tools.skToggleConstruction();
        }
    }.f),
    handler("sketch.palette.*", struct {
        fn f(arg: i32) void {
            const g: usize = @intCast(arg);
            if (g >= sketch_tools.sk_geo_tools.len) return;
            const want = sketch_tools.sk_geo_last[g];
            sketch_tools.skChooseTool(if (sketch_tools.skToolAllowed(want)) want else sketch_tools.sk_geo_tools[g][0]);
        }
    }.f),
    handler("tessellate.triangles", struct {
        fn f(arg: i32) void {
            sketch_tools.tess_sides = @intCast(arg);
        }
    }.f),
    handler("tessellate.squares", struct {
        fn f(arg: i32) void {
            sketch_tools.tess_sides = @intCast(arg);
        }
    }.f),
    handler("tessellate.hexagons", struct {
        fn f(arg: i32) void {
            sketch_tools.tess_sides = @intCast(arg);
        }
    }.f),
    handler("polygon.triangle", struct {
        fn f(arg: i32) void {
            if (arg >= 3) sketch_tools.polygon_sides = @intCast(arg);
        }
    }.f),
    handler("polygon.square", struct {
        fn f(arg: i32) void {
            if (arg >= 3) sketch_tools.polygon_sides = @intCast(arg);
        }
    }.f),
    handler("polygon.pentagon", struct {
        fn f(arg: i32) void {
            if (arg >= 3) sketch_tools.polygon_sides = @intCast(arg);
        }
    }.f),
    handler("polygon.hexagon", struct {
        fn f(arg: i32) void {
            if (arg >= 3) sketch_tools.polygon_sides = @intCast(arg);
        }
    }.f),
    handler("polygon.heptagon", struct {
        fn f(arg: i32) void {
            if (arg >= 3) sketch_tools.polygon_sides = @intCast(arg);
        }
    }.f),
    handler("polygon.octagon", struct {
        fn f(arg: i32) void {
            if (arg >= 3) sketch_tools.polygon_sides = @intCast(arg);
        }
    }.f),
    handler("sketch.transform", struct {
        fn f(_: i32) void {
            sketch_tools.skToggleTransform();
        }
    }.f),
    handler("sketch.tool.*", struct {
        fn f(arg: i32) void {
            sketch_tools.skChooseTool(@fromBackingInt(@intCast(@as(u8, @intCast(arg)))));
            // Chosen from its tool's strip: the strip shuts.
            if (ribbon_pane.drop_open == .sketch_tool) ribbon_pane.drop_open = null;
        }
    }.f),
    handler("sketch.constrain.*", struct {
        fn f(arg: i32) void {
            sketch_constrain.skConstrain(@fromBackingInt(@intCast(@as(u8, @intCast(arg)))), sketch_ribbon.canvasArea());
        }
    }.f),
    handler("sketch.show.ink-only", struct {
        fn f(_: i32) void {
            sketch_session.skToggleInkOnly();
        }
    }.f),
    handler("sketch.end.update", struct {
        fn f(_: i32) void {
            if (doc.sketch_edit) |r| sketch_session.skAccept(r.sketch);
        }
    }.f),
    handler("ink.new-drawing", struct {
        fn f(_: i32) void {
            const r = doc.sketch_edit orelse return;
            const it = doc.state.model.sketches.items[r.sketch];
            var nb: [96]u8 = undefined;
            const base = std.fmt.bufPrint(&nb, "{s} drawing", .{doc.state.model.nameOf(it)}) catch "Drawing";
            var buf: [112]u8 = undefined;
            const name = doc.state.model.freshName(&buf, .figures, base);
            _ = act(.addDrawing, .{ r.sketch, name }) catch {
                tell("The drawing was not made. ");
                return;
            };
            tell("A new drawing: ink and fills go into it now. ");
        }
    }.f),
    handler("sketch.end.discard", struct {
        fn f(_: i32) void {
            sketch_session.skDiscard();
        }
    }.f),
    handler("sketch.end.finish", struct {
        fn f(_: i32) void {
            sketch_session.finishSketch();
        }
    }.f),
    handler("sketch-mode.finish-sketch", struct {
        fn f(_: i32) void {
            doc.sk_nclicks = 0;
            sketch_draw.sk_summary = true;
        }
    }.f),
    handler("sketch-mode.*", struct {
        fn f(arg: i32) void {
            const it = sketch_session.skItem() orelse return;
            const ci: usize = @intCast(arg);
            if (ci >= it.sketch.constraints.items.len) return;
            _ = sketch_session.skEdit(.{ .reference = .{ .c = @intCast(ci), .on = it.sketch.constraints.items[ci].driving } });
        }
    }.f),
    handler("constraints.constraint", struct {
        fn f(_: i32) void {}
    }.f),
    handler("constraints.constraint-object", struct {
        fn f(arg: i32) void {
            canvas_dims.layFlashEnd(arg);
        }
    }.f),
    handler("sketch.fill", struct {
        fn f(_: i32) void {
            sketch_ink.skFill();
        }
    }.f),
    handler("fill.new-fill-style", struct {
        fn f(_: i32) void {
            sketch_ink.newFillStyle();
        }
    }.f),
    handler("fill.import-image", struct {
        fn f(_: i32) void {
            // Imported, and the current fill style painted with it.
            const ii = canvas_images.pickImageFile() orelse return;
            const m = &doc.state.model;
            const id = m.currentFill() orelse return;
            var st = m.fill_styles.items[m.fillStyleIndex(id) orelse return];
            if (st.pattern == .image) {
                st.pattern.image.image = m.image_files.items[ii].id;
                _ = act(.setFillStyle, .{ id, st }) catch {};
            }
        }
    }.f),
    handler("sketch.ink", struct {
        fn f(_: i32) void {
            sketch_ink.skInk();
        }
    }.f),
    handler("sketch.stroke-tool", struct {
        fn f(_: i32) void {
            sketch_ink.skStroke();
        }
    }.f),
    handler("sketch.fill-tool", struct {
        fn f(_: i32) void {
            sketch_ink.skToggleInkTool(.fill);
        }
    }.f),
    handler("ink.new-stroke-style", struct {
        fn f(_: i32) void {
            sketch_ink.newStrokeStyle();
        }
    }.f),
    handler("sketch.caption", struct {
        fn f(_: i32) void {
            sketch_captions.skAddCaption();
        }
    }.f),
    handler("sketch.connect", struct {
        fn f(_: i32) void {
            skConnect();
        }
    }.f),
    handler("sketch.divide", struct {
        fn f(_: i32) void {
            sketch_paths.skDividePath();
        }
    }.f),
    handler("sketch-mode.constraint", struct {
        fn f(arg: i32) void {
            sketch_properties.skPickConstraint(@intCast(arg));
        }
    }.f),
    handler("sketch-mode.constraint-object", struct {
        fn f(arg: i32) void {
            sketch_properties.skFlashRef(arg);
        }
    }.f),
    handler("sketch-mode.remove-constraint", struct {
        fn f(arg: i32) void {
            _ = sketch_session.skEdit(.{ .unconstrain = @intCast(arg) });
            doc.sk_sel.clearRetainingCapacity();
        }
    }.f),
    handler("sketch.physical.set", struct {
        fn f(_: i32) void {
            skSetPhysicalWhen();
        }
    }.f),
    handler("sketch.parameters.remove-parameter", struct {
        fn f(arg: i32) void {
            const it = sketch_session.skItem() orelse return;
            const k: usize = @intCast(arg);
            if (k >= it.sketch.params.items.len) return;
            _ = sketch_session.skEdit(.{ .unparam = it.sketch.params.items[k].name });
        }
    }.f),
    handler("sketch.parameters.set", struct {
        fn f(_: i32) void {
            skSetParam();
        }
    }.f),
    // A sketch's view, a sketch, a panel made from one.
    handler("sketch-inset.edit-sketch", struct {
        fn f(_: i32) void {
            const v = switch (doc.state.context) {
                .sketch => |v| v,
                else => return,
            };
            sketch_session.editInOwnSpace(.{ .space = v.space, .index = v.index });
        }
    }.f),
    handler("sketch-inset.make-panel", struct {
        fn f(_: i32) void {
            const v = switch (doc.state.context) {
                .sketch => |v| v,
                else => return,
            };
            if (act(.makeSketchPanel, .{ v.space, v.index })) |pi| {
                doc.state.context = .{ .panel = pi };
                tell("A panel, made from the sketch's outlines: it follows the sketch. ");
            } else |err| doc.state.status = switch (err) {
                error.NotEnclosed => "Only an enclosed sketch makes a panel: one outermost closed outline. ",
                else => "The panel was not made. ",
            };
        }
    }.f),
    handler("sketch.insert-as-a-panel-here", struct {
        fn f(_: i32) void {
            const index = switch (doc.state.context) {
                .sketch_def => |i| i,
                else => return,
            };
            const at: geom.Point = .{ .x = @round(doc.state.view.cx), .y = @round(doc.state.view.cy) };
            if (act(.insertSketchPanel, .{ doc.shown_space, index, at })) |pi| {
                doc.state.context = .{ .panel = pi };
                tell("The sketch inserted as a panel: its edge follows the sketch. ");
            } else |err| doc.state.status = switch (err) {
                error.NotEnclosed => "Only an enclosed sketch makes a panel: one outermost closed outline. ",
                else => "The panel was not made. ",
            };
        }
    }.f),
    handler("sketches.new-sketch", struct {
        fn f(_: i32) void {
            sketch_session.newSketchInOwnSpace();
        }
    }.f),
    handler("sketch.edit-in-its-own-space", struct {
        fn f(_: i32) void {
            const index = switch (doc.state.context) {
                .sketch_def => |i| i,
                else => return,
            };
            const home = act(.homeSpace, .{index}) catch {
                tell("The sketch's own space was not made. ");
                return;
            };
            sketch_session.openHome(home);
        }
    }.f),
    handler("sketch.place-an-inset-here", struct {
        fn f(_: i32) void {
            const index = switch (doc.state.context) {
                .sketch_def => |i| i,
                else => return,
            };
            const at: geom.Point = .{ .x = @round(doc.state.view.cx), .y = @round(doc.state.view.cy) };
            if (act(.addSketchView, .{ doc.shown_space, index, at })) |vi| {
                doc.state.context = .{ .sketch = .{ .space = doc.shown_space, .index = vi } };
            } else |_| tell("The inset was not placed. ");
        }
    }.f),
    handler("figures.import-svg", struct {
        fn f(_: i32) void {
            askForFile(.import_figure);
        }
    }.f),
    handler("figure.replace-from-svg", struct {
        fn f(_: i32) void {
            if (doc.state.context != .figure_def) return;
            askForFile(.replace_figure);
        }
    }.f),
    handler("figure-place.show-figure", struct {
        fn f(_: i32) void {
            const c = switch (doc.state.context) {
                .figure_place => |c| c,
                else => return,
            };
            const fp = canvas_figures.figurePlaceAt(c.space, c.index) orelse return;
            figure_props.showFigure(fp.figure);
        }
    }.f),
    handler("figure-place.apply-border", struct {
        fn f(_: i32) void {
            const c = switch (doc.state.context) {
                .figure_place => |c| c,
                else => return,
            };
            act(.setPlaceBorder, .{ c.space, c.index, doc.border_pending.kind, doc.border_pending.radius }) catch {
                tell("The border could not be made. ");
            };
        }
    }.f),
    handler("art.apply-border", struct {
        fn f(_: i32) void {
            const l = switch (doc.state.context) {
                .art => |l| l,
                else => return,
            };
            act(.setArtBorder, .{ l.panel, l.index, doc.border_pending.kind, doc.border_pending.radius }) catch {
                tell("The border could not be made. ");
            };
        }
    }.f),
    handler("transform.pivot-centre", struct {
        fn f(arg: i32) void {
            if (sketch_session.skItem()) |it| {
                if (skSelectedObject(it)) |obj| _ = sketch_session.skEdit(.{ .object_pivot = .{ .object = obj, .point = null } });
                return;
            }
            switch (doc.state.context) {
                .art => |l| act(.setArtPivot, .{ l.panel, l.index, @as(?geom.Point, null) }) catch {},
                .region => |r| act(.setRegionPivot, .{ r.parent, r.region, @as(?geom.Point, null) }) catch {},
                .grid => |g| {
                    const stamps = doc.state.model.gridsIn(g.parent)[g.index].stamps.items;
                    const si: usize = @intCast(@max(0, arg));
                    if (si >= stamps.len) return;
                    var next = stamps[si];
                    next.pivot = .{ .x = 0, .y = 0 };
                    act(.setStamp, .{ g.parent, g.index, si, next }) catch {};
                },
                else => {},
            }
        }
    }.f),
    handler("transform.reset", struct {
        fn f(arg: i32) void {
            if (sketch_session.skItem()) |it| {
                if (skSelectedObject(it)) |obj| _ = sketch_session.skEdit(.{ .object_transform = .{ .object = obj, .xf = .identity } });
                return;
            }
            switch (doc.state.context) {
                .art => |l| act(.setArtTransform, .{ l.panel, l.index, geom.Transform.identity }) catch {},
                .region => |r| act(.setRegionTransform, .{ r.parent, r.region, geom.Transform.identity }) catch {},
                // A stamp's (its index the argument).
                .grid => |g| {
                    const stamps = doc.state.model.gridsIn(g.parent)[g.index].stamps.items;
                    const si: usize = @intCast(@max(0, arg));
                    if (si >= stamps.len) return;
                    var next = stamps[si];
                    next.xf = .identity;
                    act(.setStamp, .{ g.parent, g.index, si, next }) catch {};
                },
                else => {},
            }
        }
    }.f),
    handler("art.show-figure", struct {
        fn f(_: i32) void {
            const l = switch (doc.state.context) {
                .art => |l| l,
                else => return,
            };
            figure_props.showFigure(doc.state.model.panels.items[l.panel].art.items[l.index].figure);
        }
    }.f),
    handler("figure.remove-figure", struct {
        fn f(_: i32) void {
            const index = switch (doc.state.context) {
                .figure_def => |i| i,
                else => return,
            };
            // Placed: asked first (the status says so; a second press
            // removes it and its placements).
            const uses = doc.state.model.figureUses(index);
            const id = doc.state.model.figures.items[index].id;
            if (uses > 0 and doc.remove_figure_armed != id) {
                doc.remove_figure_armed = id;
                tell(std.fmt.bufPrint(&import_status_buf, "Placed {d} {s}: press Remove figure again to remove it with {s}. ", .{ uses, if (uses == 1) "time" else "times", if (uses == 1) "its placement" else "its placements" }) catch "Placed: press Remove figure again to remove it with its placements. ");
                return;
            }
            doc.remove_figure_armed = .none;
            if (act(.removeFigure, .{index})) {
                doc.state.context = .figures;
            } else |_| tell("The figure was not removed. ");
        }
    }.f),
    handler("sketch.delete-sketch", struct {
        fn f(_: i32) void {
            const index = switch (doc.state.context) {
                .sketch_def => |i| i,
                else => return,
            };
            if (index >= doc.state.model.sketches.items.len) return;
            const id = doc.state.model.sketches.items[index].id;
            for (doc.state.model.panels.items) |pn| if (pn.sketch == id) {
                tell("A panel is made from this sketch: release it first. ");
                return;
            };
            // At the next frame's start: its own space's tabs close first.
            doc.delete_sketch = id;
            dvui.refresh(null, @src(), null);
        }
    }.f),
    handler("sketch-panel.edit-its-sketch", struct {
        fn f(_: i32) void {
            const pi = contextPanel() orelse return;
            const pn = doc.state.model.panels.items[pi];
            const si = doc.state.model.sketchIndex(pn.sketch) orelse return;
            sketch_session.enterSketchAt(si, doc.state.model.spaceOf(pi), pn.sketch_at);
            doc.state.context = .{ .panel = pi };
        }
    }.f),
    handler("figure-place.remove-figure", struct {
        fn f(_: i32) void {
            const c = switch (doc.state.context) {
                .figure_place => |c| c,
                else => return,
            };
            actV(.removeFigurePlace, .{ c.space, c.index });
            doc.selection.clearRetainingCapacity();
            doc.state.context = .{ .space = c.space };
        }
    }.f),
};

/// The buttons' effects (an unknown action fails the build), by area.
const button_handlers = handlers_shell ++ flow_view.edit.handlers ++ handlers_sketch ++ canvas_handlers.handlers_canvas ++ sheet_view.handlers_sheet ++ manufacture_view.handlers_manufacture ++ settings_view.handlers;

/// The context panel (a grid's or an instance's too), if any.
pub fn contextPanel() ?usize {
    return switch (doc.state.context) {
        .panel => |pi| pi,
        .grid => |g| g.parent.panelIndex(),
        .region => |r| r.parent.panelIndex(),
        else => null,
    };
}

/// The context grid.
pub fn contextGrid() ?struct { parent: Parent, index: usize } {
    return switch (doc.state.context) {
        .grid => |g| .{ .parent = g.parent, .index = g.index },
        else => null,
    };
}

/// The grid instance the context tile is.
pub fn contextInstance() ?struct { parent: Parent, grid: usize, index: usize } {
    return switch (doc.state.context) {
        .tile => |id| if (doc.state.model.gridInstanceOf(id)) |at| .{ .parent = at.parent, .grid = at.grid, .index = at.index } else null,
        else => null,
    };
}

/// The context panel's fabrication with its layers changed by `edit`, as
/// one step.
pub fn fabEdit(edit: *const fn (layers: *std.ArrayList(layout.model.FabLayer), pi: usize, arg: i32) bool, arg: i32) void {
    const pi = contextPanel() orelse return;
    const ar = dvui.currentWindow().arena();
    var next = doc.state.model.panels.items[pi].fab;
    var layers: std.ArrayList(layout.model.FabLayer) = .empty;
    layers.appendSlice(ar, next.layers) catch return;
    if (!edit(&layers, pi, arg)) return;
    next.layers = layers.items;
    act(.setPanelFab, .{ pi, next }) catch {
        tell("That is not a size fabrication can use. ");
    };
}

/// A stamp of the context grid added: `kind` its name and role, sized in
/// grid steps.
pub fn addStampKind(name: []const u8, role: layout.model.GridRole, w: f64, h: f64, dy: f64) void {
    const g = contextGrid() orelse return;
    const sh = doc.state.model.gridShape(g.parent, g.index);
    const proto_id = if (doc.state.model.prototypes.items.len == 0) (act(.addPrototype, .{"Key", layout.model.TilePrototype{ .tracks = &.{.{ .name = "top", .alignment = .centre }} }}) catch return) else doc.state.model.prototypes.items[0].id;
    // A second stamp of a kind is numbered ("Legends 2"): each has a name
    // of its own in the grid, to be told apart where it is chosen.
    var nb: [64]u8 = undefined;
    var free = name;
    var k: usize = 2;
    while (for (doc.state.model.gridsIn(g.parent)[g.index].stamps.items) |st| {
        if (std.mem.eql(u8, st.name, free)) break true;
    } else false) : (k += 1) free = std.fmt.bufPrint(&nb, "{s} {d}", .{ name, k }) catch return;
    _ = act(.addStamp, .{ g.parent, g.index, layout.model.Stamp{ .name = free, .prototype = proto_id, .role = role, .w = sh.stepX() * w, .h = sh.stepY() * h, .offset = .{ .x = 0, .y = sh.stepY() * dy } } }) catch {
        tell("The stamp could not be added. ");
    };
}

/// The context prototype's art redrawn as a keycap from its insets.
pub fn redrawPrototypeArt() void {
    const id = switch (doc.state.context) {
        .prototype => |id| id,
        else => return,
    };
    const p = doc.state.model.proto(id).*;
    const art = layout.art.redrawKeycap(dvui.currentWindow().arena(), p, protoUnit(p)) catch return;
    act(.setPrototypeArt, .{ id, art }) catch {};
}

/// The context layer moved up or down among its space's.
pub fn moveLayerOf(up: bool) void {
    const l = switch (doc.state.context) {
        .layer => |l| l,
        else => return,
    };
    doc.state.context = .{ .layer = .{ .space = l.space, .index = act(.moveLayer, .{ l.space, l.index, up }) catch l.index } };
}

/// The legend font stepped to the next or the one before.
pub fn stepFont(next: bool) void {
    if (doc.state.fonts.len == 0) return;
    doc.state.font_choice = if (next) (doc.state.font_choice + 1) % doc.state.fonts.len else (doc.state.font_choice + doc.state.fonts.len - 1) % doc.state.fonts.len;
    doc.state.font_set = true;
}

/// An object id as a button's argument, and back.
/// IDs are 128 bits and a button's argument 32: an ID given as an
/// argument is kept in `id_args` (each once), its place there the argument.
var id_args: std.ArrayList(ObjectId) = .empty;

pub fn idArg(id: ObjectId) i32 {
    if (std.mem.indexOfScalar(ObjectId, id_args.items, id)) |k| return @intCast(k);
    id_args.append(std.heap.page_allocator, id) catch return -1;
    return @intCast(id_args.items.len - 1);
}

pub fn argId(arg: i32) ObjectId {
    if (arg < 0 or arg >= id_args.items.len) return .none;
    return id_args.items[@intCast(arg)];
}

/// The space whose layers the context shows: a frame's, else the canvas.
pub fn contextSpace() usize {
    return switch (doc.state.context) {
        .panel => |pi| doc.state.model.spaceOf(pi),
        else => 0,
    };
}

/// The parameter that turns the selected construction curve's output on
/// set from its field (Enter there, or its Set button).
pub fn skSetPhysicalWhen() void {
    const g = doc.sk_pw_for orelse return;
    const name = std.mem.trim(u8, std.mem.sliceTo(&sketch_properties.sk_pw_text, 0), " ");
    if (name.len > 0 and !skl.expr.validName(name)) {
        tell("Not a parameter name. ");
        return;
    }
    _ = sketch_session.skEdit(.{ .physical_when = .{ .g = g, .param = name } });
}

/// A sketch parameter set from its field, "name = expression" (Enter
/// there, or its Set button).
pub fn skSetParam() void {
    const line = std.mem.sliceTo(&sketch_properties.sk_param_text, 0);
    const eq = std.mem.indexOfScalar(u8, line, '=') orelse {
        tell("Write a parameter as name = expression. ");
        return;
    };
    const name = std.mem.trim(u8, line[0..eq], " ");
    const text = std.mem.trim(u8, line[eq + 1 ..], " ");
    if (!skl.expr.validName(name)) {
        tell("A parameter's name is a letter or _, then letters, digits or _ (not a function's name). ");
        return;
    }
    _ = sketch_session.skEdit(.{ .param = .{ .name = name, .expr = text } });
    @memset(&sketch_properties.sk_param_text, 0);
}

/// The context prototype.
pub fn contextPrototype() ?layout.model.PrototypeId {
    return switch (doc.state.context) {
        .prototype => |id| id,
        else => null,
    };
}

/// The keyboard back to the canvas (after a palette button).
fn focusCanvas() void {
    if (flow_view.caret.canvas_id) |id| dvui.focusWidget(id, null, null);
}

/// The Add rows, Add columns or Add track tool, on or off.
fn tracksMode(major: layout.model.Major, kind: layout.model.TileRegion.Kind) void {
    doc.state.drag = null;
    const on = doc.state.tool == .add_tracks and tracks_tool.kind == kind and tracks_tool.major == major;
    if (on) {
        doc.state.tool = .select;
    } else {
        doc.state.tool = .add_tracks;
        tracks_tool.major = major;
        tracks_tool.kind = kind;
        // No keycap prototype made: tracks are of text unless a prototype
        // is chosen.
        canvas_arrays.validTracksSizeTo();
    }
}

/// A dialog's Confirm or Cancel button pressed (dialog.confirm,
/// dialog.cancel, as Enter and Esc ask): taken by the dialog drawn this
/// frame, as it takes those keys.
var dialog_answer: ?keymap.ActionId = null;

/// Whether the dialog's answer is `a` (taken once).
pub fn dialogAnswered(a: keymap.ActionId) bool {
    if (dialog_answer) |d| if (d == a) {
        dialog_answer = null;
        return true;
    };
    return false;
}

/// `dvui.buttonIcon`, tagged "icon/<name>" unless it has a tag.
pub fn tbuttonIcon(src: std.builtin.SourceLocation, name: []const u8, tvg: []const u8, init_opts: dvui.ButtonWidget.InitOptions, icon_opts: dvui.IconRenderOptions, opts: dvui.Options) bool {
    var o = opts;
    if (o.tag == null) {
        next_kind = .button;
        o.tag = if (elem_group.len > 0) tagFor(name) else uniqueTag(std.fmt.allocPrint(dvui.currentWindow().arena(), "tool.{s}", .{lowerCamel(name)}) catch "tool");
    }
    return virtualKey(dvui.buttonIcon(src, name, tvg, init_opts, icon_opts, o), o.tag.?);
}

/// A menu item that is element (or menu group) `id`, labelled by it
/// (`mark`: see `menuText`).
pub fn tmenuE(src: std.builtin.SourceLocation, comptime id: []const u8, mark: ?bool, init_opts: dvui.MenuItemWidget.InitOptions, opts: dvui.Options) ?dvui.Rect.Natural {
    return tmenuNamed(src, id, title_bar.menuText(ui_labels.any(id), mark), init_opts, opts);
}

/// A menu item that is element `id`, its text `text` (its label with
/// something filled in, or a name).
pub fn tmenuNamed(src: std.builtin.SourceLocation, comptime id: []const u8, text: []const u8, init_opts: dvui.MenuItemWidget.InitOptions, opts: dvui.Options) ?dvui.Rect.Natural {
    if (maturity.hidden(id)) return null;
    var o = opts;
    if (o.tag == null) o.tag = uniqueTag(id);
    const r = dvui.menuItemLabel(src, text, init_opts, o);
    if (r == null and pressedByScript(o.tag)) return dvui.Rect.Natural{};
    return r;
}

/// `dvui.menuItemLabel` for a menu item that is a name (a pane layout's),
/// tagged "menu.<name>" (without its mark).
pub fn tmenu(src: std.builtin.SourceLocation, label: []const u8, init_opts: dvui.MenuItemWidget.InitOptions, opts: dvui.Options) ?dvui.Rect.Natural {
    var o = opts;
    if (o.tag == null) {
        var name = std.mem.trim(u8, label, " ");
        if (std.mem.startsWith(u8, name, "•")) name = std.mem.trim(u8, name["•".len..], " ");
        o.tag = uniqueTag(std.fmt.allocPrint(dvui.currentWindow().arena(), "menu.{s}", .{lowerCamel(name)}) catch "menu");
    }
    const r = dvui.menuItemLabel(src, label, init_opts, o);
    if (r == null and pressedByScript(o.tag)) return dvui.Rect.Natural{};
    return r;
}

/// A properties section's heading: its id is its text as an identifier
/// (see `headingAs` where the text varies).
pub fn heading(comptime fmt: []const u8, args: anytype, n: usize) void {
    var tb: [256]u8 = undefined;
    // Small capitals in the quiet ink over a hairline (the owner,
    // 2026-12-05): a section's name, not a title.
    const text = i18n.format(&tb, fmt, args);
    var ub: [256]u8 = undefined;
    const upper = std.ascii.upperString(ub[0..text.len], text);
    var hb = dvui.box(@src(), .{ .dir = .vertical }, .{ .id_extra = title_bar.nameId(fmt, @intCast(n)), .expand = .horizontal, .margin = .{ .y = 10, .h = 4 }, .border = .{ .h = 1 }, .color_border = .{ .color = colors.hairline } });
    dvui.labelNoFmt(@src(), upper, .{}, .{ .font = dvui.Font.theme(.heading).larger(-2), .color_text = .{ .color = colors.chrome_muted }, .padding = .{ .x = 0, .y = 2, .h = 4 } });
    hb.deinit();
    var buf: [160]u8 = undefined;
    setTagScopeText(std.fmt.bufPrint(&buf, fmt, args) catch "");
    // A heading names nothing: its elements are the function's group's.
    if (elem_group.len > 0) setGroup("{s}", .{base_group});
}

/// "<group>.<name as an id part>", for a section about a named thing.
pub fn scopeId(kind: []const u8, name: []const u8) []const u8 {
    return std.fmt.allocPrint(dvui.currentWindow().arena(), "{s}.{s}", .{ kind, kebab(name) }) catch kind;
}

/// "<kind>.<n>", for a numbered section.
pub fn scopeIdN(kind: []const u8, n: usize) []const u8 {
    return std.fmt.allocPrint(dvui.currentWindow().arena(), "{s}.{d}", .{ kind, n }) catch kind;
}

/// The section about one item of a loop (a slot, a layer) ends: elements
/// after it are the function's own again.
pub fn endSection() void {
    if (elem_group.len > 0) setGroup("{s}", .{base_group});
}

/// A section heading whose elements are in logical group `id`, whatever
/// its text says (`plan.operation.2`, `tile.slot.top`).
pub fn headingAs(id: []const u8, comptime fmt: []const u8, args: anytype, n: usize) void {
    var tb: [256]u8 = undefined;
    dvui.labelNoFmt(@src(), i18n.format(&tb, fmt, args), .{}, .{ .font = dvui.Font.theme(.heading).larger(2), .color_text = .{ .color = colors.chrome_ink }, .id_extra = title_bar.nameId(id, @intCast(n)), .padding = .{ .y = 8, .h = 4 } });
    tag_scope = std.fmt.bufPrint(&tag_scope_buf, "{s}", .{id}) catch "";
    setGroup("{s}", .{id});
}

/// UI style rule: a value the app chose, and the user has not, is italic.
pub fn styled(font: dvui.Font, default: bool) dvui.Font {
    return if (default) font.withStyle(.italic) else font;
}

pub fn propText(name: []const u8, comptime fmt: []const u8, args: anytype, n: usize) void {
    propValue(name, false, fmt, args, n);
}

/// A read-only property; `default` marks a value the app chose.
pub fn propValue(name: []const u8, default: bool, comptime fmt: []const u8, args: anytype, n: usize) void {
    // Told apart by name too: two rows with the same `n` and different
    // names are two rows.
    const id_extra = n +% @as(usize, @truncate(std.hash.Wyhash.hash(0, name)));
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = id_extra });
    defer row.deinit();
    next_kind = .value;
    tagParent(name);
    dvui.labelNoFmt(@src(), i18n.text(name), .{}, .{ .min_size_content = .{ .w = label_width }, .color_text = .{ .color = dvui.themeGet().color(.control, .text).opacity(0.65) } });
    var vb: [1024]u8 = undefined;
    dvui.labelNoFmt(@src(), i18n.format(&vb, fmt, args), .{}, .{ .expand = .horizontal, .font = styled(.theme(.body), default) });
}

/// The left-hand name of a property row.
pub fn propName(name: []const u8) void {
    tagParent(name);
    // The unit its label names, if any: the field drawn next takes any
    // unit of that kind (see `units`, the one path for typed units), and
    // is a measurement with its own unit, shown in a pop-up beside it.
    accepted.label_unit = if (prop_plain) null else layout.units.ofLabel(name);
    prop_plain = false;
    accepted.measure_id = if (accepted.label_unit != null) accepted.current_id else null;
    // Marked as an override (FrameMaker's asterisk): its value differs
    // from the style it overrides.
    const marked = prop_marked;
    prop_marked = false;
    // A measurement's unit is its pop-up's, not its label's.
    const label = i18n.text(if (accepted.measure_id != null) std.mem.trim(u8, name[0 .. std.mem.lastIndexOfScalar(u8, name, ',') orelse name.len], " ") else name);
    const shown = if (marked) std.fmt.allocPrint(dvui.currentWindow().arena(), "{s} *", .{label}) catch label else label;
    const col = if (marked) colors.accent else colors.chrome_ink.opacity(0.85);
    dvui.labelNoFmt(@src(), shown, .{}, .{ .min_size_content = .{ .w = label_width }, .gravity_y = 0.5, .color_text = .{ .color = col } });
}

/// The object whose properties are shown (its measurements' units are
/// kept by its ID); `.none` for what has none.
fn measureOwner() layout.model.ObjectId {
    const m = &doc.state.model;
    const sp = m.spaces.items;
    return switch (doc.state.context) {
        .panel => |pi| if (pi < m.panels.items.len) m.panels.items[pi].id else .none,
        .region => |r| if (m.hasParent(r.parent) and r.region < m.regionsIn(r.parent).len) m.regionsIn(r.parent)[r.region].id else .none,
        .grid => |g| if (m.hasParent(g.parent) and g.index < m.gridsIn(g.parent).len) m.gridsIn(g.parent)[g.index].id else .none,
        .tile, .group, .prototype, .flow, .sheet, .style, .template, .process, .plan, .material, .constraint => |id| id,
        .space => |si| if (si < sp.len) sp[si].id else .none,
        .view => |v| itemId(sp, v.space, "views", v.index),
        .layer => |v| itemId(sp, v.space, "layers", v.index),
        .image => |v| itemId(sp, v.space, "images", v.index),
        .figure_place => |v| itemId(sp, v.space, "figure_places", v.index),
        .guide => |v| itemId(sp, v.space, "guides", v.index),
        .sketch => |v| itemId(sp, v.space, "sketch_views", v.index),
        .art => |l| if (l.panel < m.panels.items.len) idAt(m.panels.items[l.panel].art.items, l.index) else .none,
        .sketch_def => |i| idAt(m.sketches.items, i),
        .figure_def => |i| idAt(m.figures.items, i),
        else => .none,
    };
}

fn itemId(spaces: []const layout.model.Space, si: usize, comptime list: []const u8, i: usize) layout.model.ObjectId {
    if (si >= spaces.len) return .none;
    return idAt(@field(spaces[si], list).items, i);
}

fn idAt(items: anytype, i: usize) layout.model.ObjectId {
    if (i >= items.len) return .none;
    if (!@hasField(@TypeOf(items[0]), "id")) return .none;
    return items[i].id;
}

/// The document's key for measurement `id` (an element id) of the object
/// shown: "<object ID>/<id>", or `id` alone for what has no ID.
fn measureKey(buf: []u8, id: []const u8) []const u8 {
    // A repeat's "#n" is the same measurement.
    const base = if (std.mem.indexOfScalar(u8, id, '#')) |k| id[0..k] else id;
    const owner = measureOwner();
    if (owner == .none) return base;
    return std.fmt.bufPrint(buf, "{d}/{s}", .{ @backingInt(owner), base }) catch base;
}

fn measureUnitGet(id: []const u8) ?layout.units.Unit {
    var buf: [256]u8 = undefined;
    return doc.state.model.measureUnit(measureKey(&buf, id));
}

/// A measurement's unit picked or typed: one undo step of its own.
fn measureUnitSet(id: []const u8, unit: layout.units.Unit) void {
    var buf: [256]u8 = undefined;
    act(.setMeasureUnit, .{ measureKey(&buf, id), unit }) catch {};
}

/// The next `propName` is a plain label, whatever unit it names: what
/// follows is not one measurement (a list of sizes).
pub var prop_plain = false;

/// The next `propName` is marked as an override.
pub var prop_marked = false;

/// The worksheet's editable properties: its name (a short description for
/// reference, separate from the file name), and its sheet as a
/// standard paper and orientation or a custom size.
fn worksheetProperties() !void {
    const saved_group = pushGroup("worksheet");
    defer popGroup(saved_group);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        propName("Name");
        if (accepted.textField(@src(), doc.state.model.sheet.name, .{ .expand = .horizontal, .font = styled(.theme(.body), doc.state.model.sheet.default_name) }, .{}, accepted.nonEmpty)) |text| try act(.nameWorksheet, .{text});
    }

    const sheet = doc.state.model.sheet;
    const papers = layout.model.papers;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        propName("Sheet");
        var names: [papers.len + 1][]const u8 = undefined;
        for (papers, 0..) |p, i| names[i] = p.name;
        names[papers.len] = "Custom";
        var choice: usize = sheet.paper orelse papers.len;
        if (tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .font = styled(.theme(.body), sheet.default_size) })) {
            try act(.setSheet, .{if (choice < papers.len) .standard(choice, sheet.orientation) else .custom(sheet.w, sheet.h)});
            zoomToContext();
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        propName("Orientation");
        const names = [_][]const u8{ "Landscape", "Portrait" };
        var choice: usize = @backingInt(sheet.orientation);
        if (tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .font = styled(.theme(.body), sheet.default_size) })) {
            const o: layout.model.Orientation = @fromBackingInt(@intCast(choice));
            if (o != sheet.orientation) {
                try act(.setSheet, .{if (sheet.paper) |p| .standard(p, o) else .custom(sheet.h, sheet.w)});
                zoomToContext();
            }
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        propName("Units");
        const names = [_][]const u8{ "Millimeters", "Inches" };
        var choice: usize = @backingInt(sheet.units);
        if (tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .font = styled(.theme(.body), sheet.default_units) })) {
            actV(.setUnits, .{@fromBackingInt(@intCast(choice))});
        }
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        propName("Ruler origin");
        const names = [_][]const u8{ "Bottom left", "Top left", "Bottom right", "Top right" };
        var choice: usize = @backingInt(sheet.ruler_origin);
        if (tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .font = styled(.theme(.body), sheet.default_ruler_origin) })) {
            actV(.setRulerOrigin, .{@fromBackingInt(@intCast(choice))});
        }
    }
    if (sheet.paper == null) {
        // A custom sheet takes its size as typed.
        var w = sheet.w;
        var h = sheet.h;
        var changed = false;
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
            defer row.deinit();
            propName("Width, mm");
            if (accepted.numberField(@src(), f64, w, 1, 10000, .{ .expand = .horizontal })) |v| {
                w = v;
                changed = true;
            }
        }
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
            defer row.deinit();
            propName("Height, mm");
            if (accepted.numberField(@src(), f64, h, 1, 10000, .{ .expand = .horizontal })) |v| {
                h = v;
                changed = true;
            }
        }
        if (changed) {
            try act(.setSheet, .{.custom(w, h)});
            zoomToContext();
        }
    } else {
        propValue("Size", sheet.default_size, "{d} × {d} mm", .{ sheet.w, sheet.h }, 50);
    }

    // Margins: ink keep-out bands. Panels may reach into them; their ink
    // may not.
    heading("Margins", .{}, 60);
    setGroup("worksheet.margins", .{});
    var m = sheet.margins;
    var changed = false;
    inline for (.{ .{ "Left, mm", "left" }, .{ "Right, mm", "right" }, .{ "Top, mm", "top" }, .{ "Bottom, mm", "bottom" } }, 0..) |side, i| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 61 + i });
        defer row.deinit();
        propName(side[0]);
        if (accepted.numberField(@src(), f64, @field(m, side[1]), 0, 1000, .{
            .expand = .horizontal,
            .font = styled(.theme(.body), sheet.default_margins),
        })) |v| {
            @field(m, side[1]) = v;
            changed = true;
        }
    }
    if (changed) act(.setMargins, .{m}) catch {};
    if (doc.state.intrusions.len > 0) {
        propValue("Ink in margins", false, "{d} text pieces", .{doc.state.intrusions.len}, 70);
    }
    if (doc.state.panel_issues.len > 0) {
        propValue("Out of compliance", false, "{d} panels", .{doc.state.panel_issues.len}, 71);
    }
}

/// A panel's margins: the ink keep-out bands inside its edges.
fn panelMargins(pi: usize) !void {
    const saved_group = pushGroup("panel.margins");
    defer popGroup(saved_group);
    const panel = doc.state.model.panels.items[pi];
    heading("Margins", .{}, 10);
    var m = panel.margins;
    var changed = false;
    inline for (.{ .{ "Left, mm", "left" }, .{ "Right, mm", "right" }, .{ "Top, mm", "top" }, .{ "Bottom, mm", "bottom" } }, 0..) |side, i| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 11 + i });
        defer row.deinit();
        propName(side[0]);
        if (accepted.numberField(@src(), f64, @field(m, side[1]), 0, 1000, .{
            .expand = .horizontal,
            .font = styled(.theme(.body), panel.default_margins),
            .id_extra = pi,
        })) |v| {
            @field(m, side[1]) = v;
            changed = true;
        }
    }
    if (changed) act(.setPanelMargins, .{ pi, m }) catch {};
}

/// A parameter's label, its element named (`panel.shape.<name>`); null
/// for one not shown.
fn shapeParamLabel(name: []const u8) ?[]const u8 {
    inline for (.{ "w", "h", "r", "a", "b", "angle" }) |n| if (std.mem.eql(u8, name, n)) return asElement("panel.shape." ++ n);
    return null;
}

/// Shaped panels' ink areas, made once a revision of the model (offsetting
/// an outline is not free): by panel index.
var ink_cache: std.AutoHashMapUnmanaged(usize, geom.Region) = .empty;
var ink_cache_rev: u64 = std.math.maxInt(u64);
var ink_cache_gen: @TypeOf(doc.doc_generation) = 0;
var ink_cache_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);

pub fn inkRegionCached(pi: usize) ?geom.Region {
    if (ink_cache_rev != doc.state.model.revision or ink_cache_gen != doc.doc_generation) {
        ink_cache.clearRetainingCapacity();
        _ = ink_cache_arena.reset(.retain_capacity);
        ink_cache_rev = doc.state.model.revision;
        ink_cache_gen = doc.doc_generation;
    }
    if (ink_cache.get(pi)) |o| return o;
    const o = doc.state.model.inkRegion(ink_cache_arena.allocator(), pi, 0.05) catch return null;
    ink_cache.put(doc.state.gpa, pi, o) catch {};
    return o;
}

/// How many panels there are: shapes promoted (a shape not promoted is a
/// container only).
fn promotedPanels() usize {
    var n: usize = 0;
    for (doc.state.model.panels.items) |p| {
        if (p.promoted) n += 1;
    }
    return n;
}

const wrap_names = [_][]const u8{ "Not at all", "Round its bounds", "Round its outline" };

/// A shape's own outline (the owner, 2026-12-02): what it is, its
/// parameters (each change one step, its outline following), whether a
/// process makes it (Promote to panel), and how the text and tiles round
/// it flow round it.
fn shapedContainerProperties(pi: usize) void {
    const saved_group = pushGroup("panel.shape");
    defer popGroup(saved_group);
    const panel = doc.state.model.panels.items[pi];
    const sk = if (panel.construction) |*c| c else return;
    const obj = panel.object orelse return;
    const g = sk.groups.get(obj) catch return;
    const lib = skl.library;
    const kind: []const u8 = if (g.kind == .regular_polygon) "Regular polygon" else if (std.mem.eql(u8, g.type_name, lib.rect_type)) "Rectangle" else if (std.mem.eql(u8, g.type_name, lib.round_rect)) "Round-rect" else if (std.mem.eql(u8, g.type_name, lib.circle_type)) "Circle" else if (std.mem.eql(u8, g.type_name, lib.ellipse_type)) "Ellipse" else g.type_name;
    propText(asElement("panel.shape.kind"), "{s}", .{kind}, 40);
    if (g.kind == .library) {
        for (g.params.items, 0..) |pr, k| {
            const v = lib.value(sk, obj, pr.id) catch continue;
            const angle = pr.dimension == .angle;
            const shown = if (angle) std.math.radiansToDegrees(v) else v;
            const label = shapeParamLabel(pr.name) orelse continue;
            if (canvas_grids.numberProp(label, @round(shown * 1e6) / 1e6, if (angle) -360 else 0.01, 100000, 41 + k)) |nv| {
                if (@abs(nv - shown) > 1e-9) actM(mergeKey(.{ "shape param", pi, k }), .setShapeParam, .{ pi, pr.name, nv }) catch tell("Its shape cannot take that value. ");
            }
        }
    } else if (g.prop("sides")) |n| {
        if (canvas_grids.numberProp(asElement("panel.shape.sides"), n, 3, 64, 49)) |nv| {
            if (@round(nv) != n) act(.setShapeParam, .{ pi, "sides", @round(nv) }) catch tell("A polygon has 3 to 64 sides. ");
        }
    }
    propText(asElement("panel.shape.made-as"), "{s}", .{if (panel.promoted) "a panel: a part its process makes" else "a container only (not made)"}, 50);
    if (panel.promoted)
        actionButton(@src(), "panel.demote", null, 0, .{ .expand = .horizontal, .id_extra = 51 })
    else
        actionButton(@src(), "tool.promote-to-panel", null, 0, .{ .expand = .horizontal, .id_extra = 51 });
    next_element = "panel.shape.wrap";
    if (choiceRow(comptime elements.get("panel.shape.wrap").label, &wrap_names, @backingInt(panel.wrap), 52)) |w| act(.setPanelWrap, .{ pi, @as(layout.model.Wrap, @fromBackingInt(@intCast(w))), panel.clearance }) catch {};
    if (panel.wrap != .none) if (canvas_grids.numberProp(asElement("panel.shape.clearance"), panel.clearance, 0, 1000, 53)) |v| {
        if (v != panel.clearance) actM(mergeKey(.{ "shape clearance", pi }), .setPanelWrap, .{ pi, panel.wrap, v }) catch {};
    };
}

/// The font property: a list of installed fonts, with arrows to step
/// through them. All labels share one face for now; per-style fonts come
/// with the style editor.
pub fn propFont(name: []const u8, n: usize) !void {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
    defer row.deinit();
    dvui.labelNoFmt(@src(), name, .{}, .{ .min_size_content = .{ .w = label_width }, .gravity_y = 0.5, .color_text = .{ .color = dvui.themeGet().color(.control, .text).opacity(0.65) } });
    if (doc.state.fonts.len == 0) {
        dvui.labelNoFmt(@src(), "none found (fc-list)", .{}, .{});
        return;
    }
    const lifo = dvui.currentWindow().lifo();
    const names = try lifo.alloc([]const u8, doc.state.fonts.len);
    defer lifo.free(names);
    for (doc.state.fonts, 0..) |f, i| names[i] = f.name;
    if (tdropdown(@src(), names, .{ .choice = &doc.state.font_choice }, .{}, .{ .expand = .horizontal, .max_size_content = .width(120), .font = styled(.theme(.body), !doc.state.font_set) })) doc.state.font_set = true;
    keyIcon(@src(), "previous-font", dvui.entypo.chevron_left, 0, .{});
    keyIcon(@src(), "next-font", dvui.entypo.chevron_right, 0, .{});
}

fn properties() !void {
    if (activeKind() == .sheet) return sheet_view.sheetViewProperties();
    // A manufacturing view: its plan, unless the plans or materials are
    // what was chosen in the Browser.
    if (activeKind() == .manufacture) switch (doc.state.context) {
        .plans, .plan, .materials, .material => {},
        else => return manufacture_view.planEditor(@fromBackingInt(@intCast(vl.views[vl.active].target))),
    };
    if (doc.sketch_edit != null) return sketch_properties.sketchModeProperties();
    // A constraint chosen in the Browser is the picked one.
    if (doc.state.context == .constraint) doc.picked_constraint = doc.state.context.constraint;
    if (canvas_dims.pickedConstraintProperties()) return;
    if (doc.panel_edit != null) {
        canvas_panel_edit.panelEditHeader();
        if (doc.panel_edit == null) return;
    }
    defer canvas_dims.constraintProperties();
    const on_canvas = doc.state.context == .space;
    const frame_root = switch (doc.state.context) {
        .space => |si| si != 0,
        else => false,
    };
    // An expression edited on the canvas, a tile's slot or a run of a
    // flow: its section first, the same either way; what holds it after.
    const expr_first = doc.canvas_eq != null and exprTarget() != null;
    if (expr_first) try style_props.expressionProperties();
    // Its id is the context's kind, whatever the heading reads (a region
    // reads Track when it is one).
    headingAs(if (frame_root) "frame" else if (on_canvas) "canvas" else @tagName(doc.state.context), "{s}", .{if (frame_root) "Frame" else if (on_canvas) "Canvas" else doc.state.context.kindName()}, 0);
    // What the elements below are about: the context's kind.
    setGroup("{s}", .{if (frame_root) "frame" else if (on_canvas) "canvas" else contextGroup(doc.state.context)});
    setBase();
    switch (doc.state.context) {
        .file => {
            // The file's name is its path, set by saving; it is not a property.
            propValue("Saved", true, "not yet", .{}, 1);
            propText("Engine", "{s}", .{layout.version}, 2);
        },
        .worksheet => {
            try worksheetProperties();
            propText("Panels", "{d}", .{doc.state.model.panels.items.len}, 3);
            propText("Tiles", "{d}", .{doc.state.model.tiles.items.len}, 4);
            try propFont("Legend font", 5);
        },
        .space => |si| if (si < doc.state.model.spaces.items.len) {
            if (doc.state.model.isCanvas(si)) try canvas_properties.canvasProperties() else try canvas_properties.frameProperties(si);
        },
        .table => |t| browser_pane.canvasTableProperties(t.parent, t.id),
        .panel => |pi| {
            const panel = doc.state.model.panels.items[pi];
            if (textProp("Name", doc.state.model.nameOf(panel), 1)) |name| actM(mergeKey(.{ "panel name", pi }), .renamePanel, .{ pi, name }) catch {};
            // Typed exactly: where it sits (bottom left, mm) and, for a
            // rectangle, how big it is.
            if (canvas_grids.numberProp("Origin across, mm", doc.state.model.posOf(panel).x, -100000, 100000, 2)) |v| actM(mergeKey(.{ "panel at", pi }), .movePanel, .{ pi, geom.Point{ .x = v, .y = doc.state.model.posOf(panel).y } }) catch {
                tell("The panel cannot go there. ");
            };
            if (canvas_grids.numberProp("Origin up, mm", doc.state.model.posOf(panel).y, -100000, 100000, 11)) |v| actM(mergeKey(.{ "panel at", pi }), .movePanel, .{ pi, geom.Point{ .x = doc.state.model.posOf(panel).x, .y = v } }) catch {
                tell("The panel cannot go there. ");
            };
            // A shape's size is its parameters' (below).
            if (panel.edge == null and panel.sketch == .none and panel.construction == null) {
                if (canvas_grids.numberProp("Width, mm", panel.w, 0.01, 100000, 3)) |v| actM(mergeKey(.{ "panel size", pi }), .setPanelSize, .{ pi, v, panel.h }) catch {};
                if (canvas_grids.numberProp("Height, mm", panel.h, 0.01, 100000, 12)) |v| actM(mergeKey(.{ "panel size", pi }), .setPanelSize, .{ pi, panel.w, v }) catch {};
            } else if (panel.construction == null) propText("Size", "{d:.2} × {d:.2} mm", .{ panel.w, panel.h }, 3);
            propText("Content layouts", "{d}", .{panel.regions.items.len}, 4);
            if (panel.regions.items.len > 0) {
                // Its keys named in order: its tracks in turn, each flow's
                // keys (one flow a row named as one).
                const prefix = key_name_prefix[0..key_name_prefix_len];
                if (textProp(asElement("panel.key-prefix"), prefix, 30)) |v| {
                    key_name_prefix_len = @min(v.len, key_name_prefix.len);
                    @memcpy(key_name_prefix[0..key_name_prefix_len], v[0..key_name_prefix_len]);
                }
                var lb: [64]u8 = undefined;
                actionButton(@src(), "panel.name-tiles", std.fmt.bufPrint(&lb, "Name tiles in order: {s}1, {s}2 …", .{ prefix, prefix }) catch "Name tiles in order", 0, .{ .expand = .horizontal, .id_extra = 31 });
            }
            actionButton(@src(), "panel.add-closed-track", null, 0, .{ .expand = .horizontal, .id_extra = 32 });
            canvas_panels.panelFoldProps(pi);
            if (panel.sketch != .none) sketch_properties.sketchPanelProperties(pi) else if (panel.construction != null) shapedContainerProperties(pi) else propText("Outline", "{s}", .{if (panel.edge) |e| e.prim.label() else "Rectangle"}, 8);
            if (doc.state.model.spaces.items.len > 0) if (canvas_layers.layerChoice(doc.state.model.spaceOf(pi), canvas_layers.panelLayer(pi), 10)) |l| try act(.setPanelLayer, .{ pi, l });
            var cutouts: usize = 0;
            for (panel.art.items) |pa| {
                if (pa.cutout) cutouts += 1;
            }
            propText("Cutouts", "{d}", .{cutouts}, 9);
            try panelMargins(pi);
            if (canvas_panels.panelIssue(pi)) |i| {
                if (i.off_sheet > 0) propText("Issue", "{d:.2} mm off the sheet", .{i.off_sheet}, 20);
                if (i.ink_outside > 0) propText("Issue", "ink area {d:.2} mm in margin", .{i.ink_outside}, 21);
            }
            try propFont("Legend font", 5);
            if (doc.panel_edit == null) actionButton(@src(), "panel.edit", null, 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
            try canvas_grids.panelGrids(pi);
            try canvas_panels.panelFab(pi);
            if (doc.state.model.has_sheet) return;
            actionButton(@src(), "panel.release", null, 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
        },
        .region => |r| {
            if (doc.state.model.isReading(r.parent, r.region)) {
                flow_view.galleyProperties(r.parent, r.region);
                return;
            }
            const region = doc.state.model.regionsIn(r.parent)[r.region];
            if (textProp(asElement("track.name"), doc.state.model.nameOf(region), 1)) |name| actM(mergeKey(.{ "track name", r.parent, r.region }), .renameRegion, .{ r.parent, r.region, name }) catch {};
            if (region.ring) |g| {
                closedTrackProperties(r.parent, r.region, region, g);
                return;
            }
            // Typed exactly: where it starts (panel mm) and its extent in
            // its pitch (u), along its tracks and across them.
            if (canvas_grids.numberProp(asElement("track.origin.across"), doc.state.model.posOf(region).x, -100000, 100000, 2)) |v| actM(mergeKey(.{ "track at", r.parent, r.region }), .moveRegion, .{ r.parent, r.region, geom.Point{ .x = v, .y = doc.state.model.posOf(region).y } }) catch {};
            if (canvas_grids.numberProp(asElement("track.origin.up"), doc.state.model.posOf(region).y, -100000, 100000, 21)) |v| actM(mergeKey(.{ "track at", r.parent, r.region }), .moveRegion, .{ r.parent, r.region, geom.Point{ .x = doc.state.model.posOf(region).x, .y = v } }) catch {};
            const is_track = region.kind == .track;
            propText(asElement("track.kind"), "{s}", .{if (is_track and region.major() == .column) "single column, laid out in advance" else if (is_track) "single track, laid out in advance" else if (region.major() == .row) "column of rows, added as content needs them" else "row of columns, added as content needs them"}, 130);
            // Which way its baselines run and how content stands on them:
            // rows and columns are two settings of these.
            if (canvas_grids.numberProp(asElement("track.direction"), region.direction, -360, 360, 131)) |v| canvas_arrays.setOrientationOf(r.parent, r.region, v, region.rotation);
            if (canvas_grids.numberProp(asElement("track.rotation"), region.rotation, -360, 360, 132)) |v| canvas_arrays.setOrientationOf(r.parent, r.region, region.direction, v);
            if (!region.supported()) propText(asElement("track.orientation-issue"), "{s}", .{"set as the nearest of rows or columns for now"}, 133);
            // Its transform (the owner, 2026-11-29: track rotation): set as
            // unturned, then turned, skewed or scaled whole.
            if (canvas_transform.transformProps(region.xf, 9800, 0, region.pivot != null)) |xf| actM(mergeKey(.{ "trackTransform", r.parent, r.region }), .setRegionTransform, .{ r.parent, r.region, xf }) catch {
                tell("That transform cannot be used. ");
            };
            {
                const rows = region.major() == .row;
                const along = if (rows) region.w else region.h;
                const across = if (rows) region.h else region.w;
                // Text is measured in mm (the owner, 2026-11-23: text
                // first); tiles in their unit.
                if (region.style != null) {
                    if (canvas_grids.numberProp(elementLabel("track.length", "Length, mm"), @round(along * region.pitch * 1000) / 1000, 0.01, 100000, 3)) |v| actM(mergeKey(.{ "track size", r.parent, r.region }), .setRegionSize, .{ r.parent, r.region, v / region.pitch, across }) catch {};
                } else if (canvas_grids.numberProp(asElement("track.length"), along, 0.01, 100000, 3)) |v| actM(mergeKey(.{ "track size", r.parent, r.region }), .setRegionSize, .{ r.parent, r.region, v, across }) catch {};
                if (!is_track) if (region.style != null) {
                    if (canvas_grids.numberProp(elementLabel("track.depth", "Depth, mm"), @round(across * region.pitch * 1000) / 1000, 0.01, 100000, 22)) |v| actM(mergeKey(.{ "track size", r.parent, r.region }), .setRegionSize, .{ r.parent, r.region, along, v / region.pitch }) catch {};
                } else if (canvas_grids.numberProp(elementLabel("track.depth", if (rows) null else "Depth, columns"), across, 0.01, 100000, 22)) |v| actM(mergeKey(.{ "track size", r.parent, r.region }), .setRegionSize, .{ r.parent, r.region, along, v }) catch {};
                if (region.style != null) propText(asElement("track.size"), "{d:.1} × {d:.1} mm", .{ region.w * region.pitch, region.h * region.pitch }, 23);
            }
            if (region.style != null) {
                if (flow_view.flowStyled(r.parent, r.region) == null) flow_view.leadingProps(r.parent, r.region);
            } else propText(asElement("track.pitch"), "{d:.2} mm", .{region.pitch}, 4);
            if (!is_track) propText(elementLabel("track.rows", if (region.major() == .row) null else "Columns"), "{d}", .{flow_view.tracksIn(r.parent, r.region).len}, 5);
            const head = doc.state.model.threadHead(r.parent, r.region);
            const is_head = head.parent.eql(r.parent) and head.region == r.region;
            propText(asElement("track.items"), "{d}{s}", .{ doc.state.model.flowItems(head.parent, head.region).len, if (!is_head) " in its flow" else "" }, 8);
            if (region.style == null) {
                // Its keys named in flow order: the prefix, then 1, 2 …
                const prefix = key_name_prefix[0..key_name_prefix_len];
                if (textProp(asElement("track.key-prefix"), prefix, 24)) |v| {
                    key_name_prefix_len = @min(v.len, key_name_prefix.len);
                    @memcpy(key_name_prefix[0..key_name_prefix_len], v[0..key_name_prefix_len]);
                }
                var lb: [64]u8 = undefined;
                actionButton(@src(), "track.name-tiles", std.fmt.bufPrint(&lb, "Name tiles in order: {s}1, {s}2 …", .{ prefix, prefix }) catch "Name tiles in order", 0, .{ .expand = .horizontal, .id_extra = 25 });
            }
            if (placedOf(r.parent)) |pl| for (pl.issues) |i| {
                if (i.kind == .region_outside and i.region == r.region) propText(asElement("track.outside-issue"), "{d:.2} mm past the panel", .{i.amount}, 7);
            };
            if (region.prototype) |pid| if (doc.state.model.protoIndex(pid) != null) propText(asElement("track.prototype"), "{s}", .{doc.state.model.nameOf(doc.state.model.proto(pid))}, 6);
            if (region.style) |sid| if (doc.state.model.styleIndex(sid) != null) propText(asElement("track.style"), "{s}, one line ({d:.2} mm)", .{ doc.state.model.nameOf(doc.state.model.textStyle(sid)), region.pitch }, 9);
            // A region's rows (or columns) as tracks of their own, where
            // they are now, its flow running on through them.
            if (!is_track) {
                const placed_rows = flow_view.tracksIn(r.parent, r.region);
                var lb: [48]u8 = undefined;
                const label = std.fmt.bufPrint(&lb, "Make tracks of its {d} {s}", .{ placed_rows.len, if (region.major() == .row) "rows" else "columns" }) catch "Make tracks";
                if (placed_rows.len > 0) actionButton(@src(), "track.make-tracks", label, 0, .{ .expand = .horizontal, .id_extra = 134, .margin = .{ .y = 6 } });
            }
            actionButton(@src(), "track.remove", "Remove content layout", 0, .{ .expand = .horizontal, .id_extra = 135, .margin = .{ .y = 6 } });
            try style_props.trackFlowProperties(r.parent, r.region);
            if (region.caption != .none) captionConnectorProperties(region.caption);
            try flow_view.flowStyleProperties(head.parent, head.region);
            // The flow's paragraphs are its thread's.
            try style_props.paragraphProperties(head.parent, head.region);
            flow_view.threadProperties(r.parent, r.region);
            if (!expr_first) try style_props.expressionProperties();
        },
        .row => |r| {
            const pt = flow_view.placedTrack(r.parent, r.region, r.row);
            const member = if (pt) |x| x.member else r.region;
            const on = if (pt) |x| x.parent else r.parent;
            // A track that no longer exists shows nothing.
            if (!doc.state.model.hasParent(on) or member >= doc.state.model.regionsIn(on).len) return;
            const region = doc.state.model.regionsIn(on)[member];
            propText(canvas_arrays.trackWord(region.major()), "{d} of {d} in {s}", .{ (if (pt) |x| x.local else r.row) + 1, flow_view.tracksIn(on, member).len, doc.state.model.nameOf(region) }, 1);
            var where_buf: [96]u8 = undefined;
            propText("Placed", "{s}", .{canvas_tracks.trackWhere(&where_buf, r.parent, r.region, r.row)}, 2);
            var held: usize = 0;
            for (flow_view.flowItems(r.parent, r.region)) |it| {
                if (it.segment == r.row and !flow_view.isBreak(r.parent, it)) held += 1;
            }
            propText("Items", "{d}", .{held}, 3);
        },
        .tile => |id| {
            try tileProperties(id);
            tile_sketch.tileSketchParams(id);
            if (!expr_first) try style_props.expressionProperties();
        },
        .art => |l| try canvas_properties.artProperties(l.panel, l.index),
        .group => |g| try canvas_groups.groupProperties(g),
        .selection => try canvas_groups.selectionProperties(),
        .view => |v| try canvas_insets.insetProperties(v.space, v.index),
        .layer => |l| try canvas_layers.layerProperties(l.space, l.index),
        .image => |im| try canvas_images.imageProperties(im.space, im.index),
        .unhandled => |u| try canvas_unhandled.properties(u.space, u.id),
        .figure_place => |c| canvas_figures.figurePlaceProperties(c.space, c.index),
        .guide => |g| canvas_tracks.guideProperties(g.space, g.index),
        .sketch => |sc| sketch_properties.sketchProperties(sc.space, sc.index),
        .sketches => sketch_properties.sketchesProperties(),
        .sketch_def => |i| sketch_properties.sketchDefProperties(i),
        .figures => figure_props.figuresProperties(),
        .figure_def => |i| figure_props.figureProperties(i),
        .image_files => figure_props.imageFilesProperties(),
        .image_file => |i| figure_props.imageFileProperties(i),
        .references3d => refs3d.references3dProperties(),
        .reference3d => |i| refs3d.reference3dProperties(i),
        .generated => |id| gen_objects.generatedProperties(id),
        .placed_model => |id| placed_models.properties(id),
        .face => |f| faces3d.faceProperties(f),
        .ref_plane => |id| ref_planes.properties(id),
        .grid => |g| try canvas_grids.gridProperties(g.parent, g.index),
        .prototypes => propText("Prototypes", "{d}", .{doc.state.model.prototypes.items.len}, 1),
        .prototype => |id| {
            try prototypeProperties(id);
            tile_sketch.prototypeSketch(id);
        },
        .flows => flow_view.flowsProperties(),
        .flow => |id| flow_view.flowProperties(id),
        .sheets => sheet_view.sheetsProperties(),
        .styles => try style_props.stylesProperties(),
        .style => |sid| try style_props.styleProperties(sid),
        .templates => propText("Style templates", "{d}", .{doc.state.model.templates.items.len}, 1),
        .template => |id| try flow_view.templateProperties(id),
        .processes => manufacture_view.processesProperties(),
        .process => |id| manufacture_view.processProperties(id),
        .plans => manufacture_view.plansProperties(),
        .plan => |id| manufacture_view.planProperties(id),
        .materials => manufacture_view.materialsProperties(),
        .material => |id| manufacture_view.materialProperties(id),
        .sheet => |id| sheet_view.sheetProperties(id),
        .constraints => canvas_dims.constraintsProperties(),
        // Shown as the picked constraint (`pickedConstraintProperties`).
        .constraint => {},
        .extensions => extensionsProperties(),
        .canvases => propText("Canvases", "{d}", .{doc.state.model.spaces.items.len}, 1),
        .definitions => propText("What the file's spaces share and are made from", "", .{}, 1),
        .extension => |i| extensionProperties(i),
    }
}

/// The extensions: how many, and the packages refused.
fn extensionsProperties() void {
    propText("Extensions", "{d}", .{wasm_widgets.exts.len}, 9700);
    propText("Refused", "{d}", .{wasm_widgets.refused.items.len}, 9701);
    actionButton(@src(), "extensions.manage", null, 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
    for (wasm_widgets.refused.items, 0..) |r, i| {
        dvui.labelNoFmt(@src(), std.fmt.allocPrint(dvui.currentWindow().arena(), "{s}: {s}", .{ std.fs.path.basename(r.path), r.why }) catch r.why, .{}, .{ .id_extra = i, .expand = .horizontal, .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = colors.overflow } });
    }
}

/// One extension, as its extension.toml describes it.
fn extensionProperties(i: usize) void {
    if (i >= wasm_widgets.exts.len) return;
    const x = &wasm_widgets.exts[i];
    propText("Name", "{s}", .{x.name}, 9710);
    propText("Id", "{s}", .{x.id}, 9711);
    propText("Version", "{s}", .{if (x.version.len > 0) x.version else "not given"}, 9712);
    propText("Kind", "{s}", .{x.kind}, 9713);
    propText("Source", "{s}", .{if (x.path.len > 0) x.path else "built in"}, 9714);
    propText("State", "{s}", .{if (!x.started) "not loaded" else if (x.failed) |_| "failed to load" else "loaded"}, 9715);
    if (x.failed) |why| propText("Why", "{s}", .{why}, 9716);
    var auto = settings_view.autoLoadPos(x.id) != null;
    if (dvui.checkbox(@src(), &auto, i18n.text("Load at start"), .{ .tag = "extension.load-at-start", .margin = .{ .y = 4 } }) or pressedByScript("extension.load-at-start")) {
        if (pressedByScript("extension.load-at-start")) auto = settings_view.autoLoadPos(x.id) == null;
        settings_view.setAutoLoad(x.id, auto);
    }
    if (x.description.len > 0) {
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .margin = .{ .y = 6, .h = 6 } });
        defer tl.deinit();
        tl.addText(x.description, .{ .color_text = .{ .color = dvui.themeGet().color(.control, .text).opacity(0.65) } });
    }
}

fn tileProperties(id: TileId) !void {
    const saved_group = pushGroup("tile");
    defer popGroup(saved_group);
    const t = doc.state.model.tileConst(id);
    propText("Designator", "{s}", .{t.designator}, 1);
    // Its sequence number: its place in its track or grid (2026-12-12).
    if (doc.state.model.tileSequence(id)) |seq| propText("Number", "{d} in {s}", .{ seq.n, seq.name }, 3);
    if (t.made) |md| if (doc.state.model.sheetIndex(md.sheet)) |si| {
        // A build sheet's piece: its sheet, row and copy.
        const sh = doc.state.model.sheets.items[si];
        for (sh.dataRows(), 0..) |r, ri| if (r.id == md.row) {
            const n = layout.Model.buildQuantity(&sh, ri);
            propText("Made from", "{s}, row {s} (copy {d} of {d})", .{ sh.name, sh.key(ri), md.copy + 1, n }, 2);
            keyButton(@src(), "show-the-row", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
            break;
        };
    };
    // Its u, for its measurements in u: its prototype's, in its track.
    accepted.u_mm = blk: {
        const pidx = doc.state.model.protoIndex(t.prototype) orelse break :blk null;
        const at = flowPosOf(id) orelse break :blk doc.state.model.prototypes.items[pidx].unit;
        const rs = doc.state.model.regionsIn(at.parent);
        if (at.region >= rs.len) break :blk null;
        break :blk doc.state.model.prototypes.items[pidx].unitIn(rs[at.region].pitch);
    };
    defer accepted.u_mm = null;
    const on_grid = doc.state.model.gridInstanceOf(id);
    if (on_grid) |at| try canvas_grids.instanceProperties(at.parent, at.grid, at.index);
    // A tile placed on a panel by itself (`OnPanel`): where it is there.
    const on_panel = doc.state.model.panelTileOf(id);
    if (on_panel) |pt| {
        const at = doc.state.model.panels.items[pt.panel].tiles.items[pt.index].at;
        propText("On panel", "{s}", .{doc.state.model.nameOf(doc.state.model.panels.items[pt.panel])}, 11);
        if (canvas_grids.numberProp("X, mm", at.x, -100000, 100000, 12)) |v| actM(mergeKey(.{ "panel tile x", id }), .movePanelTile, .{ id, geom.Point{ .x = v, .y = at.y } }) catch {};
        if (canvas_grids.numberProp("Y, mm", at.y, -100000, 100000, 13)) |v| actM(mergeKey(.{ "panel tile y", id }), .movePanelTile, .{ id, geom.Point{ .x = at.x, .y = v } }) catch {};
        keyButton(@src(), "place-another", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
        keyButton(@src(), "explode", 0, .{ .expand = .horizontal });
    }
    if (on_grid == null and on_panel == null) {
        try sizeProperty(id, .horizontal);
        try sizeProperty(id, .vertical);
    }
    const found = if (on_grid == null and on_panel == null) findTile(id) else null;
    if (found) |f| {
        const pt = f.tile;
        propText("Body", "{d:.2} × {d:.2} mm", .{ pt.body.width(), pt.body.height() }, 3);
        propText("Position", "({d:.2}, {d:.2}) mm in panel", .{ pt.body.x0, pt.body.y0 }, 4);
        propText("Row", "{d}", .{pt.row + 1}, 5);
    }
    if (on_grid == null) if (flowPosOf(id)) |at| {
        const gap = doc.state.model.flowItems(at.parent, at.region)[at.index].gap;
        if (canvas_grids.numberProp("Gap before, u", gap, 0, 1000, 8)) |v| actM(mergeKey(.{ "tile gap", id }), .setItemGap, .{ at.parent, at.region, at.index, v }) catch {};
    };

    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 6 });
        defer row.deinit();
        propName("Prototype");
        const lifo = dvui.currentWindow().lifo();
        const names = try lifo.alloc([]const u8, doc.state.model.prototypes.items.len);
        defer lifo.free(names);
        for (doc.state.model.prototypes.items, names) |p, *nm| nm.* = doc.state.model.nameOf(p);
        var choice: usize = protoPos(t.prototype);
        if (tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal }) and doc.state.model.prototypes.items[choice].id != t.prototype) {
            try act(.setTilePrototype, .{ id, doc.state.model.prototypes.items[choice].id });
        }
    }

    for (doc.state.model.prototypeOf(id).tracks, 0..) |tt, k| {
        const n = 3000 + k * 10;
        headingAs(scopeId("tile.slot", tt.name), "Track {s}", .{tt.name}, n);
        const arena = dvui.currentWindow().arena();
        const text = doc.state.model.tileTrackText(arena, id, tt.id) catch "";
        var te = dvui.textEntry(@src(), .{ .text_initial = text, .multiline = true }, .{
            .expand = .horizontal,
            .min_size_content = .{ .h = 40 },
            .id_extra = @as(usize, @truncate(@backingInt(id))) *% 64 +% k,
        });
        // Taken when the field is left (Enter is a line break here).
        const offered = accepted.accept(te, text);
        const focused = te.data().id == dvui.focusedWidgetId();
        te.deinit();
        if (focused) doc.expr_track = tt.id;
        if (offered) |now| try setSlotText(null, id, tt.id, now);
        propText("Runs", "{s}, {s}", .{ if (tt.major == .row) "in rows" else "down columns, a character at a time", @tagName(tt.alignment) }, n + 1);
        if (found) |f| {
            if (placedOf(f.parent)) |pl| for (pl.issues, 0..) |i, q| if (i.tile == id and i.slot == k) {
                propText("Issue", "{s}", .{@tagName(i.kind)}, n + 2 + @min(q, 5));
            };
            for (doc.state.intrusions) |i| if (i.tile == id and i.slot == k) {
                propText("Issue", "ink {d:.2} mm into the sheet margin", .{i.amount}, n + 8);
            };
        }
    }
}

/// Where tile `id` is in a flow: the flow's first track and its index.
fn flowPosOf(id: TileId) ?struct { parent: Parent, region: usize, index: usize } {
    for (0..doc.state.model.parentCount()) |pk| for (0..doc.state.model.regionsIn(doc.state.model.parentAt(pk)).len) |ri| {
        const pi = doc.state.model.parentAt(pk);
        const head = doc.state.model.threadHead(pi, ri);
        if (!head.parent.eql(pi) or head.region != ri) continue;
        for (doc.state.model.flowItems(pi, ri), 0..) |item, k| if (item.tileOf()) |t| {
            if (t == id) return .{ .parent = pi, .region = ri, .index = k };
        };
    };
    return null;
}

/// A tile prototype: what its tiles share, and the parts of it that can be
/// changed here: where its labels go and how its art is painted. Its art's
/// outlines are left as drawn. Every tile made from it is outlined on the
/// canvas.
fn prototypeProperties(id: layout.model.PrototypeId) !void {
    const saved_group = pushGroup("prototype");
    defer popGroup(saved_group);
    const p = doc.state.model.proto(id).*;
    // Whole-prototype changes go through one copy, set once at the end.
    var next_proto = p;
    var proto_changed = false;
    if (textProp("Name", doc.state.model.nameOf(p), 1)) |name| {
        _ = actM(mergeKey(.{ "prototype name", id }), .renameObject, .{ p.id, name }) catch {};
        return;
    }
    propText("Used by", "{d} tiles", .{doc.state.model.prototypeUses(id)}, 2);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 3 });
        defer row.deinit();
        propName("Grows");
        if (tcheckbox(@src(), &next_proto.expand.horizontal, "Wider", .{ .id_extra = 3 })) proto_changed = true;
        if (tcheckbox(@src(), &next_proto.expand.vertical, "Taller", .{ .id_extra = 4 })) proto_changed = true;
    }
    {
        // How its tiles flow: a spacer (a blank, not in output), and
        // whether one is dropped where a soft break leaves it at a row's
        // start (a space between words) or kept (a keyboard's gap).
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 7 });
        defer row.deinit();
        propName("In the flow");
        if (tcheckbox(@src(), &next_proto.spacer, "Spacer", .{ .id_extra = 5 })) proto_changed = true;
        var drop = next_proto.at_soft_break == .drop;
        if (tcheckbox(@src(), &drop, "Dropped at a wrap", .{ .id_extra = 6 })) {
            next_proto.at_soft_break = if (drop) .drop else .keep;
            proto_changed = true;
        }
    }
    {
        // A letter binds to what follows it (an illuminated initial with
        // its word); with a baseline, it sits on the row's text baseline.
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 8 });
        defer row.deinit();
        propName("As a letter");
        if (tcheckbox(@src(), &next_proto.letter, "Binds to its word", .{ .id_extra = 8 })) proto_changed = true;
    }
    {
        var bbuf: [32]u8 = undefined;
        const shown = if (p.baseline) |b| std.fmt.bufPrint(&bbuf, "{d}", .{b}) catch "" else "any";
        if (sizesProp("Baseline, u up", shown, 9)) |list| if (list.len <= 1) {
            next_proto.baseline = if (list.len == 1) list[0] else null;
            proto_changed = true;
        };
    }
    var buf: [160]u8 = undefined;
    {
        // Its u in mm; empty follows the pitch of the track a tile is in.
        var ubuf: [32]u8 = undefined;
        const shown = if (p.unit) |u| std.fmt.bufPrint(&ubuf, "{d}", .{u}) catch "" else "any";
        if (sizesProp("Unit, mm per u", shown, 6)) |list| if (list.len <= 1) {
            next_proto.unit = if (list.len == 1) list[0] else null;
            proto_changed = true;
        };
    }
    if (p.expand.horizontal) if (sizesProp("Widths, u", sizeList(&buf, p.widths), 4)) |list| {
        next_proto.widths = list;
        proto_changed = true;
    };
    if (p.expand.vertical) if (sizesProp("Heights, u", sizeList(&buf, p.heights), 5)) |list| {
        next_proto.heights = list;
        proto_changed = true;
    };
    var insets_changed = false;
    if (sidesEditor("Body margin", p.body_inset, 10)) |s| {
        next_proto.body_inset = s;
        insets_changed = true;
    }
    if (sidesEditor("Face margin", p.face_inset, 20)) |s| {
        next_proto.face_inset = s;
        insets_changed = true;
    }
    if (insets_changed) {
        // A keycap's shape follows its insets; other art keeps its outlines
        // until redrawn.
        if (isKeycap(p.art)) next_proto.art = try layout.art.redrawKeycap(dvui.currentWindow().arena(), next_proto, protoUnit(next_proto));
        proto_changed = true;
    }
    if (proto_changed) {
        try act(.setPrototype, .{ id, next_proto });
        return;
    }

    for (p.tracks, 0..) |tt, k| {
        const n = 800 + k * 20;
        headingAs(scopeId("prototype.slot", tt.name), "Track {s}", .{tt.name}, n);
        var next = tt;
        var changed = false;
        if (textProp("Name", tt.name, n * 8 + 7)) |name| {
            next.name = name;
            changed = true;
        }
        if (tt.cell != null) if (textProp("Fixed text", tt.text, n * 8 + 5)) |text| {
            next.text = text;
            changed = true;
        };
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 1 });
            defer row.deinit();
            propName("Runs");
            const names = [_][]const u8{ "in rows", "down columns" };
            var choice: usize = if (tt.major == .row) 0 else 1;
            if (tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = n + 1 })) {
                next.major = if (choice == 0) .row else .column;
                changed = true;
            }
        }
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 2 });
            defer row.deinit();
            propName("Set from");
            const names = [_][]const u8{ "start", "center", "end" };
            var choice: usize = @backingInt(tt.alignment);
            if (tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = n + 2 })) {
                next.alignment = @fromBackingInt(@intCast(choice));
                changed = true;
            }
        }
        if (style_props.styleChoice(tt.style, null, n + 3)) |c| {
            next.style = c.?;
            changed = true;
        }
        // Its text's colour: the ink, a colour slot's (each piece's), or its own.
        {
            const ar = dvui.currentWindow().arena();
            var names: std.ArrayList([]const u8) = .empty;
            names.append(ar, "the ink") catch return;
            names.append(ar, "its own") catch return;
            for (p.colours) |sl| names.append(ar, std.fmt.allocPrint(ar, "slot: {s}", .{sl.name}) catch sl.name) catch return;
            var choice: usize = if (tt.colour != null) 1 else 0;
            for (p.colours, 0..) |sl, i| if (std.mem.eql(u8, sl.name, tt.colour_slot)) {
                choice = i + 2;
            };
            const was = choice;
            {
                var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 10 });
                defer row.deinit();
                propName(asElement("prototype.slot.*.text-colour"));
                if (tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = n + 10 })) if (choice != was) {
                    next.colour_slot = if (choice >= 2) p.colours[choice - 2].name else "";
                    next.colour = if (choice == 1) tt.colour orelse .{ .r = 0, .g = 0, .b = 0 } else null;
                    changed = true;
                };
            }
            if (choice == 1) {
                var hb: [16]u8 = undefined;
                const c = tt.colour orelse layout.art.Color{ .r = 0, .g = 0, .b = 0 };
                const shown = std.fmt.bufPrint(&hb, "#{x:0>2}{x:0>2}{x:0>2}", .{ c.r, c.g, c.b }) catch "";
                if (textProp("Colour", shown, n * 8 + 6)) |typed| {
                    if (doc.state.model.colourOf(typed)) |col| {
                        next.colour = col;
                        changed = true;
                    } else tell("Not a colour: a CSS name (crimson), #rrggbb, or a document colour's name. ");
                }
            }
        }
        inline for (.{ .{ "Margin left, mm", "left" }, .{ "Margin right, mm", "right" }, .{ "Margin top, mm", "top" }, .{ "Margin bottom, mm", "bottom" } }, 0..) |side, i| {
            if (canvas_grids.numberProp(side[0], @field(tt.place.inset, side[1]), 0, 1000, n + 4 + i)) |v| {
                @field(next.place.inset, side[1]) = v;
                changed = true;
            }
        }
        // Its text from a sheet by each tile's number in its track or
        // grid (2026-12-12): the sheet, tile 1's cell, and which way on.
        {
            const ar = dvui.currentWindow().arena();
            const m = &doc.state.model;
            var names: std.ArrayList([]const u8) = .empty;
            var ids: std.ArrayList(layout.model.ObjectId) = .empty;
            names.append(ar, "the tile") catch return;
            ids.append(ar, .none) catch return;
            for (m.sheets.items) |sh| {
                names.append(ar, std.fmt.allocPrint(ar, "sheet {s} by number", .{sh.name}) catch sh.name) catch return;
                ids.append(ar, sh.id) catch return;
            }
            // The project's workbooks' sheets (sheets live in projects).
            for (m.workbooks) |w| for (w.model.sheets.items) |sh| {
                names.append(ar, std.fmt.allocPrint(ar, "sheet {s} in {s} by number", .{ sh.name, w.name }) catch sh.name) catch return;
                ids.append(ar, sh.id) catch return;
            };
            var choice: usize = 0;
            if (tt.sequence) |sc| for (ids.items, 0..) |x, xi| {
                if (x == sc.sheet and x != .none) choice = xi;
            };
            const was = choice;
            {
                var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 11 });
                defer row.deinit();
                propName("Text from");
                if (tdropdown(@src(), names.items, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = n + 11 })) if (choice != was) {
                    next.sequence = if (choice == 0) null else .{
                        .sheet = ids.items[choice],
                        .row = if (tt.sequence) |sc| sc.row else 1,
                        .col = if (tt.sequence) |sc| sc.col else 1,
                        .advance = if (tt.sequence) |sc| sc.advance else .down,
                    };
                    changed = true;
                };
            }
            if (tt.sequence) |sc| if (choice > 0) {
                const letters = layout.model.Model.columnLetters(ar, sc.col) catch "";
                const addr = std.fmt.allocPrint(ar, "{s}{d}", .{ letters, sc.row + 1 }) catch "";
                if (textProp("Cell for tile 1", addr, n * 8 + 4)) |typed| {
                    var up: [16]u8 = undefined;
                    const t = std.mem.trim(u8, typed, " ");
                    const u = std.ascii.upperString(up[0..@min(t.len, up.len)], t[0..@min(t.len, up.len)]);
                    if (layout.model.sheet_calc_.address(m.sheets.items, 0, u)) |pl| {
                        next.sequence.?.row = pl.r;
                        next.sequence.?.col = pl.c;
                        changed = true;
                    } else tell("Not a cell address: a column's letters, then a row's number (B2). ");
                }
                var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 12 });
                defer row.deinit();
                propName("Next cell");
                const dirs = [_][]const u8{ "below", "to the right" };
                var d: usize = @backingInt(sc.advance);
                if (tdropdown(@src(), &dirs, .{ .choice = &d }, .{}, .{ .expand = .horizontal, .id_extra = n + 12 })) {
                    next.sequence.?.advance = if (d == 0) .down else .right;
                    changed = true;
                }
            };
        }
        // Its text as an expression (a binding), evaluated per tile with
        // `n` its number: `=INDEX(Labels.B:B, n + 1)`, `=n * 10`.
        {
            const m = &doc.state.model;
            const bi = m.bindingOf(.{ .slot = .{ .prototype = id, .track = tt.id } });
            const shown = if (bi) |b| m.bindings.items[b].formula.text else "";
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n + 13 });
            defer row.deinit();
            propName("Expression");
            if (accepted.textField(@src(), shown, .{ .expand = .horizontal, .id_extra = n + 13 }, .{}, accepted.anyText)) |typed| {
                const t = std.mem.trim(u8, typed, " ");
                if (t.len == 0 or (t.len == 1 and t[0] == '=')) {
                    if (bi != null) act(.unbindSlot, .{ id, tt.id }) catch {};
                } else _ = act(.bindSlot, .{ id, tt.id, t }) catch {
                    tell("That expression cannot be read: name cells with their sheet (Labels.B2), and the tile's number as n (=INDEX(Labels.B:B, n + 1)). ");
                };
                return;
            }
        }
        if (changed) actM(mergeKey(.{ "proto track", id, tt.id }), .setPrototypeTrack, .{ id, tt.id, next }) catch {
            tell("That track cannot be set so. ");
        };
        keyButton(@src(), "remove-track", @intCast(k), .{ .id_extra = n + 9, .gravity_x = 1 });
    }
    endSection();
    keyButton(@src(), "add-track", 0, .{ .id_extra = 799, .gravity_x = 1, .margin = .{ .y = 8 } });
    // Its colour slots (plan 3): a build sheet's colour column of each
    // name sets each piece's.
    for (p.colours, 0..) |sl, k| {
        const n = 1700 + k * 4;
        headingAs(scopeId("prototype.colour", sl.name), "Colour slot {s}", .{sl.name}, n);
        const ar = dvui.currentWindow().arena();
        if (textProp("Name", sl.name, n)) |name| {
            const list = ar.dupe(layout.model.ColourSlot, p.colours) catch return;
            list[k].name = name;
            act(.setPrototypeColours, .{ id, list }) catch tell("Colour slots need names of their own. ");
        }
        var hb: [16]u8 = undefined;
        const shown = std.fmt.bufPrint(&hb, "#{x:0>2}{x:0>2}{x:0>2}", .{ sl.color.r, sl.color.g, sl.color.b }) catch "";
        if (textProp("Default colour", shown, n + 1)) |typed| {
            if (doc.state.model.colourOf(typed)) |col| {
                const list = ar.dupe(layout.model.ColourSlot, p.colours) catch return;
                list[k].color = col;
                act(.setPrototypeColours, .{ id, list }) catch {};
            } else tell("Not a colour: a CSS name (crimson), #rrggbb, or a document colour's name. ");
        }
        keyButton(@src(), "remove-colour-slot", @intCast(k), .{ .id_extra = n + 2, .gravity_x = 1 });
    }
    if (p.colours.len > 0) endSection();
    // Its tables (plan 4): each cell a track, filled from the piece's row
    // by the cell's name.
    for (p.tables, 0..) |t, k| {
        const n = 1800 + k * 12;
        headingAs(scopeId("prototype.table", t.name), "Table {s}", .{t.name}, n);
        var next = t;
        var changed = false;
        if (canvas_grids.numberProp("Rows", @floatFromInt(t.rows.len), 1, 200, n + 1)) |v| {
            const rows = dvui.currentWindow().arena().alloc(f64, @intFromFloat(@max(1, @round(v)))) catch return;
            for (rows, 0..) |*r, i| r.* = if (i < t.rows.len) t.rows[i] else 0;
            next.rows = rows;
            changed = true;
        }
        if (browser_pane.tableLayoutProps(&next, n + 2)) changed = true;
        if (changed) actM(mergeKey(.{ "proto table", id, t.id }), .setPrototypeTable, .{ id, t.id, next }) catch tell("That table cannot be set so. ");
        keyButton(@src(), "remove-table", @intCast(k), .{ .id_extra = n + 10, .gravity_x = 1 });
    }
    if (p.tables.len > 0) endSection();
    keyButton(@src(), "add-table", 0, .{ .id_extra = 794, .gravity_x = 1, .margin = .{ .y = 8 } });
    keyButton(@src(), "add-colour-slot", 0, .{ .id_extra = 796, .gravity_x = 1, .margin = .{ .y = 8 } });
    keyButton(@src(), "add-colour-area", 0, .{ .id_extra = 795, .expand = .horizontal, .margin = .{ .y = 8 } });
    keyButton(@src(), "add-picture-slot", 0, .{ .id_extra = 797, .expand = .horizontal, .margin = .{ .y = 8 } });
    keyButton(@src(), "make-pieces-from-a-sheet", 0, .{ .id_extra = 798, .expand = .horizontal, .margin = .{ .y = 8 } });
    if (p.back == .none and p.back_of == .none) keyButton(@src(), "add-a-back-face", 0, .{ .id_extra = 799, .expand = .horizontal, .margin = .{ .y = 8 } });

    refs3d.prototypeSolids(id, p);

    heading("Art", .{}, 600);
    const art = p.art orelse {
        propText("Look", "plain, from the margins", .{}, 601);
        keyButton(@src(), "add-keycap-art", 0, .{ .id_extra = 602, .gravity_x = 1 });
        return;
    };
    for (art.layers, 0..) |layer, li| {
        const n = 700 + li * 20;
        headingAs(scopeId("prototype.art-layer", layer.name), "Layer {s}", .{layer.name}, n);
        if (style_props.paintEditor(layer.paint, n + 1)) |paint| try act(.setLayerPaint, .{ id, li, paint });
    }
    endSection();
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .gravity_x = 1, .id_extra = 690, .margin = .{ .y = 8 } });
        defer row.deinit();
        if (!isKeycap(p.art)) keyButton(@src(), "redraw-from-margins", 0, .{ .id_extra = 691 });
        keyButton(@src(), "remove-art", 0, .{ .id_extra = 692 });
    }
}

/// Whether `art` is a keycap's two layers, body and face, so it can be
/// redrawn from the insets without losing anything.
fn isKeycap(art: ?layout.art.Art) bool {
    const a = art orelse return false;
    return a.layers.len == 2 and std.mem.eql(u8, a.layers[0].name, "body") and std.mem.eql(u8, a.layers[1].name, "face");
}

/// A prototype's unit, mm per u, which its art is drawn for: 19.05 mm (a
/// keyboard's u) when it follows its tracks' pitch.
fn protoUnit(p: layout.model.TilePrototype) f64 {
    return p.unit orelse 19.05;
}

/// How a track holds its content: alignment in each row or column, the
/// indent after hard breaks, and the gap between rows the path makes.
/// A caption's leader: its connection's properties.
fn captionConnectorProperties(caption: ObjectId) void {
    for (doc.state.model.sketches.items, 0..) |it, ski| for (it.captions.items) |sc| {
        if (sc.id == caption) return connectionProperties(ski, sc.connector);
    };
}

/// Connection `ci` of sketch `ski`: its path's kind (converted in place)
/// and its own bend radius and leads; then its connector style's stroke
/// (none: annotation) and end marks, which every connection in that style
/// shares.
pub fn connectionProperties(ski: usize, ci: u32) void {
    const m = &doc.state.model;
    const saved_group = pushGroup("connector");
    defer popGroup(saved_group);
    if (ski >= m.sketches.items.len) return;
    const it = m.sketches.items[ski];
    if (ci >= it.sketch.connectors.items.len) return;
    const c = it.sketch.connectors.items[ci];
    heading("{s}", .{"Connection"}, 959);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 960 });
        defer row.deinit();
        propName(asElement("connector.path"));
        const names = [_][]const u8{ "Joined segments", "Dubins path" };
        var choice: usize = @backingInt(c.kind);
        if (tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 960 }))
            actV(.setConnectorKind, .{ it.id, ci, @as(layout.model.sketch_.connector.Kind, @fromBackingInt(@intCast(choice))) });
    }
    // How it arrives at its end: level, or as its path runs (a caption's
    // leader is always level: its text reads along it).
    const leader = for (it.captions.items) |sc| {
        if (sc.connector == ci) break true;
    } else false;
    if (!leader) {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 968 });
        defer row.deinit();
        propName(asElement("connector.arrive"));
        const names = [_][]const u8{ "As its path runs", "Level" };
        var choice: usize = @intFromBool(c.level);
        if (tdropdown(@src(), &names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 968 }))
            actV(.setConnectorLevel, .{ it.id, ci, choice == 1 });
    }
    if (c.kind == .dubins) {
        if (canvas_grids.numberProp(asElement("connector.radius"), c.radius, 0.05, 1000, 965)) |v| actV(.setConnectorShape, .{ it.id, ci, v, c.lead });
        if (canvas_grids.numberProp(asElement("connector.lead"), c.lead, 0, 1000, 966)) |v| actV(.setConnectorShape, .{ it.id, ci, c.radius, v });
    }
    const sid: ObjectId = @fromBackingInt(@intCast(c.style));
    if (m.connectorStyleIndex(sid) == null) return;
    var cs = m.connectorStyleOf(sid);
    propText(asElement("connector.style"), "{s}", .{doc.state.model.nameOf(cs)}, 961);
    var changed = false;
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 967 });
        defer row.deinit();
        propName(asElement("connector.stroke"));
        const styles = m.stroke_styles.items;
        const a = dvui.currentWindow().arena();
        const names = a.alloc([]const u8, styles.len + 1) catch return;
        names[0] = "None: annotation";
        var choice: usize = 0;
        for (styles, names[1..], 1..) |st, *nm, k| {
            nm.* = doc.state.model.nameOf(st);
            if (cs.stroke == st.id) choice = k;
        }
        if (tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 967 })) {
            cs.stroke = if (choice == 0) .none else styles[choice - 1].id;
            changed = true;
        }
    }
    const marks = [_][]const u8{ "Nothing", "Arrow", "Dot", "Bar" };
    inline for (.{ "start", "end" }, 0..) |f, k| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 962 + k });
        defer row.deinit();
        propName(asElement("connector." ++ f));
        var choice: usize = @backingInt(@field(cs, f));
        if (tdropdown(@src(), &marks, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 962 + k })) {
            @field(cs, f) = @fromBackingInt(@intCast(choice));
            changed = true;
        }
    }
    if (canvas_grids.numberProp(asElement("connector.size"), cs.size, 0.05, 50, 964)) |v| {
        cs.size = v;
        changed = true;
    }
    if (changed) actV(.setConnectorStyle, .{cs});
}

/// The connection the sketch selection is part of (its path, or one of
/// its two points), if any.
/// The composite object (a polygon, an array) a selected piece of the
/// sketch belongs to, if any.
pub fn skSelectedObject(it: sketch_session.SkPlace) ?skl.GroupId {
    for (doc.sk_sel.items) |p| {
        const g: skl.GeomId = switch (p) {
            .curve => |c| c,
            .point => |r| r.geom,
            .constraint => continue,
            .piece => |f| f.geom,
            .crossing, .wire => continue,
        };
        if (skl.composite.objectOf(it.sketch, g)) |o| return o;
    }
    return null;
}

/// A composite object's kind and construction properties: changing one
/// makes it again where it is, one undo step.
pub fn objectProperties(it: sketch_session.SkPlace, obj: skl.GroupId) void {
    const saved_group = pushGroup("object");
    defer popGroup(saved_group);
    const g = it.sketch.groups.get(obj) catch return;
    const kind_name = switch (g.kind) {
        .regular_polygon => "Regular polygon",
        .rect_array => "Rectangular array",
        .polar_array => "Polar array",
        .polar_grid => "Polar grid",
        .dial => "Dial",
        .tessellation => "Tessellation",
        .connection => "Connection",
        .caption => "Caption",
        .plain => "Group",
        .library => "Library object",
        .external => "External geometry",
    };
    propText(asElement("object.kind"), "{s}", .{kind_name}, 9700);
    // Its transform, the same fields as every object's: over its geometry
    // as it is, its own constraints acting before it. Not a fillet's or a
    // chamfer's: the edges it joins place it.
    const placed_by_edges = g.kind == .library and (std.mem.eql(u8, g.type_name, skl.fillet.fillet_type) or std.mem.eql(u8, g.type_name, skl.fillet.chamfer_type));
    if (!placed_by_edges) if (canvas_transform.transformProps(g.xf, 9740, 0, g.pivot != null)) |xf| {
        if (sketch_session.skEdit(.{ .object_transform = .{ .object = obj, .xf = xf } }) == null) tell("A constraint outside the object holds its shape or its turn (a side held level, say): remove it to transform it so. ") else refreshProblems();
    };
    if (g.kind == .library) return libraryProperties(it, obj);
    if (g.kind == .tessellation) return tessellationProperties(it, obj);
    if (g.kind == .dial) return dialProperties(it, obj);
    const Field = struct { id: []const u8, label: []const u8, prop: []const u8, min: f64 };
    const fields = [_]Field{
        .{ .id = "object.sides", .label = comptime elements.get("object.sides").label, .prop = "sides", .min = 3 },
        .{ .id = "object.columns", .label = comptime elements.get("object.columns").label, .prop = "columns", .min = 1 },
        .{ .id = "object.rows", .label = comptime elements.get("object.rows").label, .prop = "rows", .min = 1 },
        .{ .id = "object.rings", .label = comptime elements.get("object.rings").label, .prop = "rings", .min = 1 },
    };
    inline for (fields, 0..) |f, k| {
        if (g.prop(f.prop)) |v| {
            next_element = f.id;
            if (canvas_grids.numberProp(f.label, v, f.min, 256, 9701 + k)) |nv| {
                const n = @round(nv);
                // A macro's count goes no lower than its bindings along
                // that run need (the owner, 2026-11-28): fewer, and some
                // must be removed by hand first.
                const floor: f64 = if (skl.composite.isMacro(g.kind)) @floatFromInt((if (doc.sketch_edit) |r| doc.state.model.objectCountFloor(dvui.currentWindow().arena(), r.sketch, obj, f.prop) else skl.composite.countFloor(it.sketch, dvui.currentWindow().arena(), obj, f.prop, &.{})) catch 1) else f.min;
                const too_few = n != v and n < floor;
                // Told once for the value typed, not every frame it stays.
                const told = sk_floor_told != null and sk_floor_told.?[0] == k and sk_floor_told.?[1] == n;
                if (too_few and !told) {
                    sk_floor_told = .{ k, n };
                    tell(std.fmt.bufPrint(&sk_floor_buf, "Its bindings need at least {d} {s}: remove bindings first to go lower. ", .{ floor, f.prop }) catch "Too few for its bindings. ");
                    sketch_session.sk_note = doc.state.status;
                    sketch_session.sk_note_until = platform.monotonicNs() + 5 * std.time.ns_per_s;
                }
                const set = n != v and !too_few and sketch_session.skEdit(.{ .object_prop = .{ .object = obj, .name = f.prop, .value = n } }) != null;
                // A macro's bind points may have gone (or come back).
                if (!too_few) sk_floor_told = null;
                if (set) refreshProblems();
                // A macro's chosen pieces and bind points name indices that
                // have just moved: they leave the selection.
                if (set and skl.composite.isMacro(g.kind)) if (skl.composite.macroGeometry(it.sketch, obj)) |m| {
                    var k2: usize = doc.sk_sel.items.len;
                    while (k2 > 0) {
                        k2 -= 1;
                        const stale = switch (doc.sk_sel.items[k2]) {
                            .piece => |pf| pf.geom == m,
                            .point => |pr| pr.geom == m and pr.role == .node,
                            else => false,
                        };
                        if (stale) _ = doc.sk_sel.orderedRemove(k2);
                    }
                    // The object stays in Properties.
                    if (doc.sk_sel.items.len == 0) sketch_select.skSelectObject(it.sketch, obj, false, null);
                };
                if (set and !skl.composite.isMacro(g.kind)) {
                    // Made again: its old pieces are gone, so one of its
                    // new ones is chosen, keeping it in Properties.
                    doc.sk_sel.clearRetainingCapacity();
                    if (sketch_session.skItem()) |now| sketch_select.skSelectObject(now.sketch, obj, false, null);
                }
            }
        }
    }
}

/// A library object's properties (the owner, 2026-11-28), through its
/// generic interface alone, whatever its type: the type's name, then each
/// parameter as the geometry measures it now, in a unit field (its unit
/// in a pop-up beside it, kept per object); a value typed is applied, one
/// step, nothing held after. Then Explode.
fn libraryProperties(it: sketch_session.SkPlace, obj: skl.GroupId) void {
    const g = it.sketch.groups.get(obj) catch return;
    propText(asElement("object.type"), "{s}", .{g.type_name}, 9760);
    if (std.mem.eql(u8, g.type_name, skl.library.picture_type)) pictureProperties(it, obj, g);
    const ar = dvui.currentWindow().arena();
    for (g.params.items, 0..) |p, k| {
        const v = skl.library.measure(it.sketch, p.measure) orelse continue;
        const deg = p.dimension == .angle;
        const shown = if (deg) v * 180 / std.math.pi else v;
        const label = std.fmt.allocPrint(ar, "{s}, {s}", .{ p.name, if (deg) "°" else "mm" }) catch continue;
        listItem("object.parameter", p.name);
        const id = p.id;
        if (canvas_grids.numberProp(label, shown, if (deg) -360 else 0.001, if (deg) 360 else 1e6, 9761 + k)) |nv| {
            const want = if (deg) nv * std.math.pi / 180 else nv;
            if (@abs(want - v) > 1e-12) {
                if (sketch_session.skEdit(.{ .param_apply = .{ .object = obj, .param = id, .value = want } }) == null) {
                    tell(std.fmt.bufPrint(&sk_floor_buf, "{s} cannot be {d}: a dimension holds it otherwise, or the shape cannot take it. ", .{ p.name, nv }) catch "That value cannot be applied. ");
                    sketch_session.sk_note = doc.state.status;
                    sketch_session.sk_note_until = platform.monotonicNs() + 5 * std.time.ns_per_s;
                }
                return;
            }
        }
    }
    paramLinks(it, obj, g);
    keyButton(@src(), "explode", 0, .{ .id_extra = 9790, .margin = .{ .y = 6 } });
}

/// Whether prototype `p`'s sketch has a picture named `name`.
pub fn pictureNamed(p: layout.model.TilePrototype, name: []const u8) bool {
    const ps = p.sketch orelse return false;
    for (ps.sketch.picture_links.items) |l| if (std.mem.eql(u8, l.name, name)) return true;
    return false;
}

/// A picture's own properties: its name (a build sheet's column of images
/// of that name gives each piece its own), the image it shows otherwise,
/// and how its frame is held to its window (the quick starts, each only
/// constraints added).
fn pictureProperties(it: sketch_session.SkPlace, obj: skl.GroupId, g: *const skl.group.Group) void {
    const m = &doc.state.model;
    const a = dvui.currentWindow().arena();
    const link = it.sketch.pictureLink(obj);
    const name = if (link) |l| l.name else "";
    const image: layout.model.ObjectId = if (link) |l| @fromBackingInt(@intCast(@as(u32, @intCast(l.image)))) else .none;
    next_element = "object.picture-name";
    if (textProp("Name", name, 9750)) |typed| {
        _ = sketch_session.skEdit(.{ .picture_link = .{ .object = obj, .name = a.dupe(u8, typed) catch return, .image = image } });
    }
    // Its image: one the document keeps, or none.
    const names = a.alloc([]const u8, m.image_files.items.len + 1) catch return;
    names[0] = "none";
    var choice: usize = 0;
    for (m.image_files.items, 0..) |f, k| {
        names[k + 1] = f.name;
        if (f.id == image) choice = k + 1;
    }
    {
        const was = choice;
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9751 });
        defer row.deinit();
        propName("Image");
        if (tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 9751 })) if (choice != was) {
            const f: ?layout.model.ImageFile = if (choice == 0) null else m.image_files.items[choice - 1];
            const aspect: f64 = if (f) |x| @as(f64, @floatFromInt(@max(x.px_w, 1))) / @as(f64, @floatFromInt(@max(x.px_h, 1))) else 1;
            _ = sketch_session.skEdit(.{ .picture_link = .{ .object = obj, .name = name, .image = if (f) |x| x.id else .none, .aspect = aspect } });
        };
    }
    const fits = [_][]const u8{ "free (my constraints)", "cover the window", "fit inside the window", "stretch to the window" };
    var fit: usize = @intFromFloat(@min(3, @max(0, g.prop("fit") orelse 0)));
    {
        const was = fit;
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9752 });
        defer row.deinit();
        propName("Fit");
        if (tdropdown(@src(), &fits, .{ .choice = &fit }, .{}, .{ .expand = .horizontal, .id_extra = 9752 })) if (fit != was) {
            if (sketch_session.skEdit(.{ .picture_fit = .{ .object = obj, .fit = @fromBackingInt(@intCast(@as(u8, @intCast(fit)))) } }) != null) refreshProblems();
        };
    }
}

/// The object a parameter link is being made for (set as its properties
/// are drawn), and the choices made so far: its parameter, the sheet (a
/// data sheet of the document, then the built-ins not in it yet), the row
/// and the column.
pub var plink: struct { sketch: usize = 0, object: u32 = 0, param: usize = 0, sheet: usize = 0, row: usize = 0, column: usize = 0 } = .{};

/// The data sheets a parameter may be linked to, by name, then the
/// built-ins the document has no copy of yet ("Built-in: …"); `ids`
/// gets each one's sheet ID (`.none` for a built-in, `builtin` its id).
fn plinkSheets(ar: std.mem.Allocator, names: *std.ArrayList([]const u8), ids: *std.ArrayList(layout.model.ObjectId), builtins: *std.ArrayList([]const u8)) void {
    const m = &doc.state.model;
    for (m.sheets.items) |sh| if (sh.data) {
        names.append(ar, sh.name) catch return;
        ids.append(ar, sh.id) catch return;
        builtins.append(ar, "") catch return;
    };
    // The project's workbooks' sheets (sheets live in projects).
    for (m.workbooks) |w| for (w.model.sheets.items) |sh| {
        names.append(ar, std.fmt.allocPrint(ar, "{s} (in {s})", .{ sh.name, w.name }) catch return) catch return;
        ids.append(ar, sh.id) catch return;
        builtins.append(ar, "") catch return;
    };
    for (layout.datasheets.builtins) |b| {
        if (b.colours) continue;
        const there = for (m.sheets.items) |sh| {
            if (std.mem.eql(u8, sh.builtin, b.id)) break true;
        } else false;
        if (there) continue;
        names.append(ar, std.fmt.allocPrint(ar, "Built-in: {s}", .{b.name}) catch return) catch return;
        ids.append(ar, .none) catch return;
        builtins.append(ar, b.id) catch return;
    }
}

/// A library object's parameters linked to sheets' cells (the owner,
/// 2026-11-28): each link, how it stands, and Unlink; then the choices
/// to link one (parameter, sheet, row, column) and Link.
fn paramLinks(it: sketch_session.SkPlace, obj: skl.GroupId, g: *const skl.group.Group) void {
    const m = &doc.state.model;
    const index = m.sketchIndex(it.item.id) orelse return;
    const ar = dvui.currentWindow().arena();
    if (plink.sketch != index or plink.object != obj) plink = .{ .sketch = index, .object = obj };
    // Each parameter's expression (a binding, the FreeCAD way): typed, it
    // drives the parameter from sheets' and workbooks' cells by ID
    // (`=Dims.B2 / 2`, `=Mine.M3.Pitch`); emptied, the parameter is free.
    for (g.params.items, 0..) |p, k| {
        const bi = m.bindingOf(.{ .param = .{ .sketch = it.item.id, .object = obj, .param = p.id } });
        const shown = if (bi) |b| m.bindings.items[b].formula.text else "";
        listItem("object.expression", p.name);
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9760 + k });
        defer row.deinit();
        propName(std.fmt.allocPrint(ar, "{s} =", .{p.name}) catch p.name);
        if (accepted.textField(@src(), shown, .{ .expand = .horizontal, .id_extra = 9760 + k }, .{}, accepted.anyText)) |typed| {
            const t = std.mem.trim(u8, typed, " ");
            if (t.len == 0 or (t.len == 1 and t[0] == '=')) {
                if (bi != null) act(.unbindParam, .{ index, obj, p.id }) catch {};
            } else _ = act(.bindParam, .{ index, obj, p.id, t }) catch {
                tell("That expression cannot be read, or gives no number: name a cell with its sheet (Dims.B2) or by its row and column (Mine.M3.Pitch). ");
            };
        }
        if (bi) |b| if (m.bindingFault(b)) |f| {
            tell(std.fmt.allocPrint(ar, "{s}: {s}", .{ p.name, f }) catch f);
        };
    }
    for (g.params.items, 0..) |p, k| {
        const li = m.paramLinkIndex(it.item.id, obj, p.id) orelse continue;
        const l = m.param_links.items[li];
        const sheet_name = if (m.sheetToRead(l.sheet)) |sh| sh.name else "(sheet removed)";
        const how: []const u8 = switch (m.paramLinkState(l)) {
            .holds => "",
            .differs => " \u{2022} differs: moved since",
            .no_value => " \u{2022} no value there",
        };
        listItem("object.sheet-link", p.name);
        propText(std.fmt.allocPrint(ar, "{s} from", .{p.name}) catch p.name, "{s} \u{00b7} {s} \u{00b7} {s}{s}", .{ l.row, l.column, sheet_name, how }, 9800 + k);
        keyButton(@src(), "unlink", @intCast(k), .{ .id_extra = 9820 + k, .margin = .{ .y = 2 } });
    }
    // Making a link.
    if (g.params.items.len == 0) return;
    var pnames: std.ArrayList([]const u8) = .empty;
    for (g.params.items) |p| pnames.append(ar, p.name) catch return;
    plink.param = @min(plink.param, pnames.items.len - 1);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9840 });
        defer row.deinit();
        propName("Link");
        _ = tdropdown(@src(), pnames.items, .{ .choice = &plink.param }, .{}, .{ .expand = .horizontal, .id_extra = 9840 });
    }
    var snames: std.ArrayList([]const u8) = .empty;
    var sids: std.ArrayList(layout.model.ObjectId) = .empty;
    var sbuilt: std.ArrayList([]const u8) = .empty;
    plinkSheets(ar, &snames, &sids, &sbuilt);
    if (snames.items.len == 0) return;
    plink.sheet = @min(plink.sheet, snames.items.len - 1);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9841 });
        defer row.deinit();
        propName("From sheet");
        if (tdropdown(@src(), snames.items, .{ .choice = &plink.sheet }, .{}, .{ .expand = .horizontal, .id_extra = 9841 })) {
            // A built-in chosen: the document takes its copy now.
            if (sids.items[plink.sheet] == .none) {
                const id = act(.addBuiltinSheet, .{sbuilt.items[plink.sheet]}) catch return;
                var k: usize = 0;
                for (m.sheets.items) |sh| if (sh.data) {
                    if (sh.id == id) plink.sheet = k;
                    k += 1;
                };
            }
            plink.row = 0;
            plink.column = 0;
            return;
        }
    }
    const sheet = sids.items[plink.sheet];
    const sh = m.sheetToRead(sheet) orelse return;
    if (sh.dataRows().len == 0) return;
    var rnames: std.ArrayList([]const u8) = .empty;
    for (0..sh.dataRows().len) |r| rnames.append(ar, sh.key(r)) catch return;
    plink.row = @min(plink.row, rnames.items.len - 1);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9842 });
        defer row.deinit();
        propName("Row");
        _ = tdropdown(@src(), rnames.items, .{ .choice = &plink.row }, .{}, .{ .expand = .horizontal, .id_extra = 9842 });
    }
    // Its columns of the parameter's kind (a length, an angle).
    const want: layout.model.ColumnKind = if (g.params.items[plink.param].dimension == .angle) .angle else .length;
    var cnames: std.ArrayList([]const u8) = .empty;
    for (0..sh.columnCount()) |ci| if (sh.measure(ci).kind == want) cnames.append(ar, sh.title(ci)) catch return;
    if (cnames.items.len == 0) return;
    plink.column = @min(plink.column, cnames.items.len - 1);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9843 });
        defer row.deinit();
        propName("Column");
        _ = tdropdown(@src(), cnames.items, .{ .choice = &plink.column }, .{}, .{ .expand = .horizontal, .id_extra = 9843 });
    }
    // Copied: the frame's memory is gone when the button acts.
    const rn = rnames.items[plink.row];
    const cn = cnames.items[plink.column];
    if (rn.len > plink_row.len or cn.len > plink_col.len) return;
    @memcpy(plink_row[0..rn.len], rn);
    @memcpy(plink_col[0..cn.len], cn);
    plink_pick = .{ .param = g.params.items[plink.param].id, .sheet = sheet, .row_len = rn.len, .col_len = cn.len };
    keyButton(@src(), "link-to-sheet", 0, .{ .id_extra = 9844, .margin = .{ .y = 4 } });
}

/// What Link to sheet links, as last drawn.
pub var plink_pick: ?struct { param: u32, sheet: layout.model.ObjectId, row_len: usize, col_len: usize } = null;
pub var plink_row: [128]u8 = undefined;
pub var plink_col: [128]u8 = undefined;

/// The message when a macro's count would go below its bindings (kept, as
/// the sketch's note outlives the frame).
var sk_floor_buf: [160]u8 = undefined;
var sk_floor_told: ?[2]f64 = null;

/// GRAVEN_SAMPLE=deck: a deck of cards from a build sheet. A 63 × 88 mm
/// card prototype with a title and a value, a sheet of seven rows with
/// their quantities (ten cards), the cards in a region on the canvas and
/// the sheet open beside.
/// Starward Estates' face (Travis, 7 Dec 2026): Jost, a geometric sans in
/// the 1930s-to-60s spirit, `weight` its style ("Regular", "Medium",
/// "SemiBold"), SemiBold its bold. From fonts/ (scripts/fetch-fonts.py).
pub fn starwardFace(style: layout.model.StyleId, weight: []const u8) void {
    _ = act(.setStyleFace, .{ style, "text", @as(?layout.model.FontName, .{ .family = "Jost", .style = weight }) }) catch {};
    _ = act(.setStyleFace, .{ style, "bold", @as(?layout.model.FontName, .{ .family = "Jost", .style = "SemiBold" }) }) catch {};
}

/// GRAVEN_SAMPLE=deeds: a deck of title deeds (plan 3, original names):
/// a band across each deed's top in its colour group's colour (a colour
/// slot, "band", set by the build sheet's band column), its title white
/// on it, its rent in the group's colour; the station row a prototype
/// of its own (its band at the foot), named by the sheet's design column.
/// Starward Estates' title deeds (an original game: its own names): 16
/// lots in eight colour groups of two, four launch stations and two
/// utilities (drawn as stations).
const StarwardDeed = struct {
    name: []const u8,
    price: u32,
    band: []const u8,
    station: bool = false,

    /// Its title's colour on its band: dark ink on the light 1960s colours
    /// (pink, yellow, gold, orange, turquoise), white on the deep ones,
    /// whichever reads with more contrast.
    pub fn ink(d: StarwardDeed) []const u8 {
        const dark = [_][]const u8{ "#F4B8C5", "#F2D65A", "#DA9A21", "#E25A1C", "#4FA3A5" };
        for (dark) |c| if (std.mem.eql(u8, c, d.band)) return "#1d1d1b";
        return "#ffffff";
    }

    /// Its rent, then with 1 to 4 domes and a tower (0: none).
    pub fn rents(d: StarwardDeed) [6]u32 {
        if (d.station) return .{ d.price / 8, 0, 0, 0, 0, 0 };
        const r = @max(2, d.price / 15);
        return .{ r, 5 * r, 15 * r, 40 * r, 55 * r, 70 * r };
    }
};

pub const starward_deeds = [_]StarwardDeed{
    .{ .name = "Crater Row", .price = 60, .band = "#F4B8C5" },
    .{ .name = "Dust Basin", .price = 80, .band = "#F4B8C5" },
    .{ .name = "Orbit Avenue", .price = 100, .band = "#F2D65A" },
    .{ .name = "Comet Court", .price = 120, .band = "#F2D65A" },
    .{ .name = "Nebula Drive", .price = 140, .band = "#DA9A21" },
    .{ .name = "Aurora Lane", .price = 160, .band = "#DA9A21" },
    .{ .name = "Starlight Strip", .price = 180, .band = "#E25A1C" },
    .{ .name = "Sunspot Square", .price = 200, .band = "#E25A1C" },
    .{ .name = "Red Giant Road", .price = 220, .band = "#B11E2B" },
    .{ .name = "Mars Gate", .price = 240, .band = "#B11E2B" },
    .{ .name = "Satellite Terrace", .price = 260, .band = "#6B7B2B" },
    .{ .name = "Halo Heights", .price = 280, .band = "#6B7B2B" },
    .{ .name = "Biodome Gardens", .price = 300, .band = "#4FA3A5" },
    .{ .name = "Terraform Park", .price = 320, .band = "#4FA3A5" },
    .{ .name = "Zenith Plaza", .price = 350, .band = "#3D6FA8" },
    .{ .name = "Galaxy Boulevard", .price = 400, .band = "#3D6FA8" },
    .{ .name = "Polar Launch Station", .price = 200, .band = "#1d1d1b", .station = true },
    .{ .name = "Equator Launch Station", .price = 200, .band = "#1d1d1b", .station = true },
    .{ .name = "Lunar Launch Station", .price = 200, .band = "#1d1d1b", .station = true },
    .{ .name = "Deep Space Station", .price = 200, .band = "#1d1d1b", .station = true },
    .{ .name = "Solar Array", .price = 150, .band = "#5a6b7a", .station = true },
    .{ .name = "Ice Mine", .price = 150, .band = "#5a6b7a", .station = true },
};

/// A space of the Starward Estates board: its row name, the deed it
/// names (its title, price and colour read through from the deed's row),
/// or a title of its own, and which kind of space it is.
const BoardSpace = struct { key: []const u8, deed: []const u8 = "", title: []const u8 = "", kind: []const u8 = "Board lot" };

/// The board, clockwise from Launch (the bottom right corner): seven
/// spaces a side between the corners.
pub const starward_board = [_]BoardSpace{
    .{ .key = "Launch", .title = "LAUNCH: collect 200 cr as you pass", .kind = "Board corner" },
    .{ .key = "Crater Row", .deed = "Crater Row" },
    .{ .key = "Transmission 1", .title = "Transmission", .kind = "Board event" },
    .{ .key = "Dust Basin", .deed = "Dust Basin" },
    .{ .key = "Fuel Levy", .title = "Fuel Levy: pay 200 cr", .kind = "Board event" },
    .{ .key = "Polar Launch Station", .deed = "Polar Launch Station", .kind = "Board station" },
    .{ .key = "Orbit Avenue", .deed = "Orbit Avenue" },
    .{ .key = "Comet Court", .deed = "Comet Court" },
    .{ .key = "Quarantine Dock", .title = "QUARANTINE DOCK (just docking)", .kind = "Board corner" },
    .{ .key = "Nebula Drive", .deed = "Nebula Drive" },
    .{ .key = "Solar Array", .deed = "Solar Array", .kind = "Board station" },
    .{ .key = "Aurora Lane", .deed = "Aurora Lane" },
    .{ .key = "Equator Launch Station", .deed = "Equator Launch Station", .kind = "Board station" },
    .{ .key = "Starlight Strip", .deed = "Starlight Strip" },
    .{ .key = "Flight Log 1", .title = "Flight Log", .kind = "Board event" },
    .{ .key = "Sunspot Square", .deed = "Sunspot Square" },
    .{ .key = "Free Orbit", .title = "FREE ORBIT", .kind = "Board corner" },
    .{ .key = "Red Giant Road", .deed = "Red Giant Road" },
    .{ .key = "Transmission 2", .title = "Transmission", .kind = "Board event" },
    .{ .key = "Mars Gate", .deed = "Mars Gate" },
    .{ .key = "Lunar Launch Station", .deed = "Lunar Launch Station", .kind = "Board station" },
    .{ .key = "Satellite Terrace", .deed = "Satellite Terrace" },
    .{ .key = "Ice Mine", .deed = "Ice Mine", .kind = "Board station" },
    .{ .key = "Halo Heights", .deed = "Halo Heights" },
    .{ .key = "To Quarantine", .title = "GO TO QUARANTINE", .kind = "Board corner" },
    .{ .key = "Biodome Gardens", .deed = "Biodome Gardens" },
    .{ .key = "Terraform Park", .deed = "Terraform Park" },
    .{ .key = "Flight Log 2", .title = "Flight Log", .kind = "Board event" },
    .{ .key = "Deep Space Station", .deed = "Deep Space Station", .kind = "Board station" },
    .{ .key = "Zenith Plaza", .deed = "Zenith Plaza" },
    .{ .key = "Docking Fee", .title = "Docking Fee: pay 100 cr", .kind = "Board event" },
    .{ .key = "Galaxy Boulevard", .deed = "Galaxy Boulevard" },
};

/// An original 1960s-style rocket (Starward Estates' player piece) as a
/// binary STL: a turned body and nose on a flared skirt, three swept
/// fins. Made here, so the sample owes nothing to anyone's model.
pub fn rocketStl(a: std.mem.Allocator) ![]u8 {
    var tris: std.ArrayList([3][3]f32) = .empty;
    // The body turned from its profile (radius, height), 40 sides.
    const profile = [_][2]f32{ .{ 0, 0 }, .{ 5.5, 0 }, .{ 6.5, 3 }, .{ 5, 6 }, .{ 5, 26 }, .{ 4.6, 31 }, .{ 3.6, 35 }, .{ 2.2, 38.5 }, .{ 0.8, 40.5 }, .{ 0, 41 } };
    const sides = 40;
    for (0..sides) |i| {
        const t0 = 2 * std.math.pi * @as(f32, @floatFromInt(i)) / sides;
        const t1 = 2 * std.math.pi * @as(f32, @floatFromInt(i + 1)) / sides;
        for (0..profile.len - 1) |k| {
            const p = profile[k];
            const q = profile[k + 1];
            const a0 = [3]f32{ p[0] * @cos(t0), p[0] * @sin(t0), p[1] };
            const a1 = [3]f32{ p[0] * @cos(t1), p[0] * @sin(t1), p[1] };
            const b0 = [3]f32{ q[0] * @cos(t0), q[0] * @sin(t0), q[1] };
            const b1 = [3]f32{ q[0] * @cos(t1), q[0] * @sin(t1), q[1] };
            if (p[0] > 0) try tris.append(a, .{ a0, a1, b1 });
            if (q[0] > 0) try tris.append(a, .{ a0, b1, b0 });
        }
    }
    // Three fins: swept back, 1.6 mm thick, from the skirt to 16 mm up.
    const fin = [_][2]f32{ .{ 4.5, 0 }, .{ 13, 0 }, .{ 13, 4 }, .{ 4.5, 17 } };
    for (0..3) |f| {
        const t = 2 * std.math.pi * @as(f32, @floatFromInt(f)) / 3 + std.math.pi / 2.0;
        const c = @cos(t);
        const sn = @sin(t);
        var top: [4][3]f32 = undefined;
        var bot: [4][3]f32 = undefined;
        for (fin, 0..) |pt, k| {
            // Across the fin: its thickness, either side of its plane.
            top[k] = .{ pt[0] * c - 0.8 * sn, pt[0] * sn + 0.8 * c, pt[1] };
            bot[k] = .{ pt[0] * c + 0.8 * sn, pt[0] * sn - 0.8 * c, pt[1] };
        }
        try tris.append(a, .{ top[0], top[1], top[2] });
        try tris.append(a, .{ top[0], top[2], top[3] });
        try tris.append(a, .{ bot[0], bot[2], bot[1] });
        try tris.append(a, .{ bot[0], bot[3], bot[2] });
        for (0..4) |k| {
            const n = (k + 1) % 4;
            try tris.append(a, .{ top[k], bot[k], bot[n] });
            try tris.append(a, .{ top[k], bot[n], top[n] });
        }
    }
    const out = try a.alloc(u8, 84 + 50 * tris.items.len);
    @memset(out, 0);
    @memcpy(out[0..15], "Starward rocket");
    std.mem.writeInt(u32, out[80..84], @intCast(tris.items.len), .little);
    for (tris.items, 0..) |t, i| {
        const o = 84 + 50 * i + 12;
        for (t, 0..) |v, j| for (v, 0..) |x, k| {
            std.mem.writeInt(u32, out[o + 12 * j + 4 * k ..][0..4], @bitCast(x), .little);
        };
    }
    return out;
}

/// Starward Estates' rules (an original game, its rules in our own
/// words): a heading and its text, section by section.
pub const starward_rules = [_][2][]const u8{
    .{ "The game", "Starward Estates is a game of trading claims on a young star system for two to six players. Each player commands a rocket that travels the ring of the board, buying lots, building domes and orbital towers, and charging rent to anyone who lands on them. The last player with credits left, or the richest when the agreed time runs out, wins." },
    .{ "What is in the box", "The board, 22 title deeds, 16 Transmission cards, 16 Flight Log cards, six rockets, 32 domes, 12 orbital towers, two dice and a bank of credits in five values." },
    .{ "Setting up", "Unfold the board and set the decks face down on their spaces. One player is the Banker. Each player chooses a rocket, puts it on the Launch Pad and takes 1500 credits: two of 500, four of 100, two of 50, six of 20 and five each of 10, 5 and 1. Everything else stays in the bank." },
    .{ "Taking a turn", "Roll both dice and move your rocket that many spaces clockwise round the ring. What happens next depends on the space you land on. If you roll a double, take another turn after this one; roll three doubles in a turn and your rocket is sent to the Quarantine Bay instead." },
    .{ "Unclaimed lots", "When you land on a lot no one owns, you may buy it for the price on its deed. Pay the bank and take the deed. If you decide not to buy it, the Banker auctions it at once to every player, starting at any price." },
    .{ "Paying rent", "When you land on a lot another player owns, pay them the rent printed on its deed. Owning every lot of one colour doubles the rent of those lots while they have no domes. Launch stations and utilities charge more the more of them their owner holds." },
    .{ "Domes and orbital towers", "Once you own every lot of a colour, you may build domes on them on your turn, paying the cost on the deed. Build evenly: no lot may have two domes more than another of its colour. A lot with four domes may trade them in for an orbital tower. Rent rises with every dome, and an orbital tower charges the most." },
    .{ "Transmissions and Flight Log", "Landing on a Transmission or Flight Log space, take the top card of that deck, read it aloud and do what it says, then put it at the bottom of the deck. A card that lets you leave the Quarantine Bay may be kept until it is used, or sold to another player." },
    .{ "The Quarantine Bay", "Your rocket goes to the Quarantine Bay when a card or a space sends it there, or after three doubles. While in quarantine you collect no rent but may still trade. Leave by rolling a double, paying 50 credits, or using a card; after three turns you must pay and move." },
    .{ "Trading and mortgages", "Between turns, players may trade lots, cards and credits on any terms they agree. A lot with no domes may be mortgaged to the bank for half its price; it charges no rent until its owner repays the mortgage and a tenth more." },
    .{ "Running out of credits", "If you owe more than you can pay, sell domes and towers back to the bank at half their cost and mortgage what you can. If that is still not enough, you are out of the game: what you own goes to the player you owe, or to the bank, which auctions it." },
    .{ "Winning", "The last player left in the game wins. For a shorter game, agree on a time before you start; when it runs out, everyone adds up their credits, the prices of their lots and the costs of their buildings, and the richest player wins." },
};

/// A tessellation's properties: its tile and whether only whole tiles are
/// kept, then its driving values (spacing centre to centre, turn, margin,
/// the offset of the tile centred where it was clicked). Each change is a
/// step; nothing is made again (a macro: its tiles follow these).
fn tessellationProperties(it: sketch_session.SkPlace, obj: skl.GroupId) void {
    const m = skl.composite.macroGeometry(it.sketch, obj) orelse return;
    const t = switch (it.sketch.geometry.items[m].kind) {
        .tessellation => |x| x,
        else => return,
    };
    const v = it.sketch.vars.items;
    const Set = struct {
        fn f(o: skl.GroupId, name: []const u8, value: f64) void {
            _ = sketch_session.skEdit(.{ .object_prop = .{ .object = o, .name = name, .value = value } });
        }
    };
    var cur: usize = 2;
    for (sketch_ribbon.tess_tile_sides, 0..) |n, i| if (n == t.sides) {
        cur = i;
    };
    next_element = "object.tile";
    if (choiceRow(comptime elements.get("object.tile").label, &sketch_ribbon.tess_names, cur, 9720)) |k| Set.f(obj, "sides", @floatFromInt(sketch_ribbon.tess_tile_sides[k]));
    var whole = t.whole;
    if (tcheckbox(@src(), &whole, comptime elements.get("object.whole-tiles-only").label, .{ .id_extra = 9721 })) Set.f(obj, "whole", if (whole) 1 else 0);
    // A grid fill: its corners are points that take stamps.
    var grid = t.grid;
    if (tcheckbox(@src(), &grid, comptime elements.get("object.grid-fill").label, .{ .id_extra = 9722 })) Set.f(obj, "grid", if (grid) 1 else 0);
    const Field = struct { id: []const u8, label: []const u8, prop: []const u8, value: f64, min: f64, max: f64, k: f64 };
    const deg = 180.0 / std.math.pi;
    const fields = [_]Field{
        .{ .id = "object.spacing", .label = comptime elements.get("object.spacing").label, .prop = "spacing", .value = v[t.spacing], .min = 0.01, .max = 10_000, .k = 1 },
        .{ .id = "object.turn", .label = comptime elements.get("object.turn").label, .prop = "angle", .value = v[t.angle] * deg, .min = -360, .max = 360, .k = deg },
        .{ .id = "object.margin", .label = comptime elements.get("object.margin").label, .prop = "margin", .value = v[t.margin], .min = 0, .max = 10_000, .k = 1 },
        .{ .id = "object.gap", .label = comptime elements.get("object.gap").label, .prop = "gap", .value = t.gap, .min = 0, .max = 10_000, .k = 1 },
        .{ .id = "object.offset-x", .label = comptime elements.get("object.offset-x").label, .prop = "x", .value = v[t.c.x], .min = -1e6, .max = 1e6, .k = 1 },
        .{ .id = "object.offset-y", .label = comptime elements.get("object.offset-y").label, .prop = "y", .value = v[t.c.y], .min = -1e6, .max = 1e6, .k = 1 },
    };
    inline for (fields, 0..) |f, k| {
        next_element = f.id;
        if (canvas_grids.numberProp(f.label, f.value, f.min, f.max, 9722 + k)) |nv| {
            if (nv != f.value) Set.f(obj, f.prop, nv / f.k);
        }
    }
}

/// A dial's properties (the owner, 2026-11-28): its large intervals and
/// small ticks per large (counts, no lower than its bindings need), which
/// way it runs, and its labels: the sheet column they come from (row k at
/// large tick k), how they stand (upright, or along its tangent turned
/// on), and their size.
fn dialProperties(it: sketch_session.SkPlace, obj: skl.GroupId) void {
    const m = skl.composite.macroGeometry(it.sketch, obj) orelse return;
    const pg = switch (it.sketch.geometry.items[m].kind) {
        .polar_grid => |x| x,
        else => return,
    };
    const dl = pg.dial orelse return;
    const ar = dvui.currentWindow().arena();
    const Counts = struct { id: []const u8, label: []const u8, prop: []const u8, value: u32, min: f64 };
    const counts = [_]Counts{
        .{ .id = "object.large-ticks", .label = comptime elements.get("object.large-ticks").label, .prop = "large", .value = pg.largeCount(), .min = 1 },
        .{ .id = "object.small-ticks", .label = comptime elements.get("object.small-ticks").label, .prop = "small", .value = dl.per, .min = 0 },
    };
    inline for (counts, 0..) |f, k| {
        next_element = f.id;
        const v: f64 = @floatFromInt(f.value);
        if (canvas_grids.numberProp(f.label, v, f.min, 1000, 9740 + k)) |nv| {
            const n = @round(nv);
            const floor: f64 = @floatFromInt((if (doc.sketch_edit) |r| doc.state.model.objectCountFloor(ar, r.sketch, obj, f.prop) else skl.composite.countFloor(it.sketch, ar, obj, f.prop, &.{})) catch 0);
            if (n != v and n < floor) {
                tell(std.fmt.bufPrint(&sk_floor_buf, "Its bindings need at least {d} there: remove bindings first to go lower. ", .{floor}) catch "Too few for its bindings. ");
            } else if (n != v and sketch_session.skEdit(.{ .object_prop = .{ .object = obj, .name = f.prop, .value = n } }) != null) {
                if (k == 0) sketch_make.dial_tool.large = @intFromFloat(n) else sketch_make.dial_tool.small = @intFromFloat(n);
                refreshProblems();
                // Its chosen bind points and pieces name indices that have
                // just moved: the object alone stays chosen.
                doc.sk_sel.clearRetainingCapacity();
                if (sketch_session.skItem()) |now| sketch_select.skSelectObject(now.sketch, obj, false, null);
            }
        }
    }
    var cw = pg.sweep(it.sketch.vars.items) < 0;
    next_element = "object.clockwise";
    if (tcheckbox(@src(), &cw, comptime elements.get("object.clockwise").label, .{ .id_extra = 9743 })) _ = sketch_session.skEdit(.{ .object_prop = .{ .object = obj, .name = "clockwise", .value = if (cw) 1 else 0 } });
    // Its labels: from a sheet's column.
    const index = if (doc.sketch_edit) |r| r.sketch else return;
    const d = doc.state.model.dialOf(index, obj);
    var names: std.ArrayList([]const u8) = .empty;
    const Which = struct { sheet: layout.model.ObjectId, col: usize };
    var which: std.ArrayList(Which) = .empty;
    names.append(ar, "None") catch return;
    which.append(ar, .{ .sheet = .none, .col = 0 }) catch return;
    var cur: usize = 0;
    // This part's sheets, then the project's workbooks' (read only).
    const Src = struct { sheets: []const layout.model.LegendSheet, book: []const u8, number: u32 };
    var srcs: std.ArrayList(Src) = .empty;
    srcs.append(ar, .{ .sheets = doc.state.model.sheets.items, .book = "", .number = 0 }) catch return;
    for (doc.state.model.workbooks) |w| srcs.append(ar, .{ .sheets = w.model.sheets.items, .book = w.name, .number = w.number }) catch return;
    for (srcs.items) |src| for (src.sheets) |sh| for (0..sh.columnCount()) |ci| {
        const col = sh.titleCell(ci);
        const id = sh.id;
        const label = (if (src.number == 0)
            std.fmt.allocPrint(ar, "{s}: {s}", .{ sh.name, col.text })
        else
            std.fmt.allocPrint(ar, "{s}: {s} (in {s})", .{ sh.name, col.text, src.book })) catch continue;
        if (d) |x| if (x.sheet == id and x.col == ci) {
            cur = names.items.len;
        };
        names.append(ar, label) catch continue;
        which.append(ar, .{ .sheet = id, .col = ci }) catch continue;
    };
    next_element = "object.labels-from";
    if (choiceRow(comptime elements.get("object.labels-from").label, names.items, cur, 9744)) |k| {
        const key = mergeKey(.{ "dial labels", index, obj, k });
        const style = if (d) |x| x.style else labelStyleIn(key) catch return;
        const pitch = if (d) |x| x.pitch else canvas_arrays.styleLinePitch(style) orelse canvas_arrays.styleLinePitch(null) orelse 4;
        const sheet = which.items[k].sheet;
        _ = actM(key, .setDialLabels, .{ index, obj, sheet, which.items[k].col, style, pitch, if (d) |x| x.length else 3 * pitch }) catch {
            tell("The dial's labels could not be set. ");
        };
    }
    // Or from an expression of each label's number (a binding).
    {
        const target: layout.model.BindTarget = .{ .dial = .{ .sketch = doc.state.model.sketches.items[index].id, .object = obj } };
        const bi = doc.state.model.bindingOf(target);
        const shown = if (bi) |b| doc.state.model.bindings.items[b].formula.text else "";
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 9745 });
        defer row.deinit();
        propName(asElement("object.labels-expression"));
        if (accepted.textField(@src(), shown, .{ .expand = .horizontal, .id_extra = 9745 }, .{}, accepted.anyText)) |typed| {
            const t = std.mem.trim(u8, typed, " ");
            if (t.len == 0 or (t.len == 1 and t[0] == '=')) {
                if (bi != null) act(.unbind, .{target}) catch {};
            } else {
                const key = mergeKey(.{ "dial expr", index, obj });
                const style = if (d) |x| x.style else labelStyleIn(key) catch return;
                const pitch = if (d) |x| x.pitch else canvas_arrays.styleLinePitch(style) orelse canvas_arrays.styleLinePitch(null) orelse 4;
                _ = act(.bindDial, .{ index, obj, t, style, pitch, if (d) |x| x.length else 3 * pitch }) catch {
                    tell("That expression cannot be read: n is each label's number from 1 (=(n - 1) * 10). ");
                };
            }
        }
    }
    const now = doc.state.model.dialOf(index, obj) orelse return;
    if (now.sheet == .none) return;
    const stands = [_][]const u8{ "Upright", "Along its tangent" };
    next_element = "object.labels";
    if (choiceRow(comptime elements.get("object.labels").label, &stands, if (now.upright) 0 else 1, 9745)) |k| {
        _ = act(.setDialOrientation, .{ index, obj, k == 0, now.offset }) catch {};
    }
    if (!now.upright) {
        next_element = "object.label-turn";
        if (canvas_grids.numberProp(comptime elements.get("object.label-turn").label, now.offset, -360, 360, 9746)) |v| {
            if (v != now.offset) _ = actM(mergeKey(.{ "dial turn", index, obj }), .setDialOrientation, .{ index, obj, false, v }) catch {};
        }
    }
    next_element = "object.label-size";
    if (canvas_grids.numberProp(comptime elements.get("object.label-size").label, now.pitch, 0.5, 200, 9747)) |v| {
        if (v != now.pitch) _ = actM(mergeKey(.{ "dial size", index, obj }), .setDialLabels, .{ index, obj, now.sheet, now.col, now.style, v, 3 * v }) catch {};
    }
}

pub fn skSelectedConnection(it: sketch_session.SkPlace) ?u32 {
    for (doc.sk_sel.items) |p| {
        const g: skl.GeomId = switch (p) {
            .curve => |c| c,
            .point => |r| r.geom,
            .constraint => continue,
            .piece => |f| f.geom,
            .crossing, .wire => continue,
        };
        for (it.sketch.connectors.items, 0..) |c, ci| {
            if (c.start == g or c.end == g or std.mem.indexOfScalar(skl.GeomId, c.path.items, g) != null) return @intCast(ci);
        }
    }
    return null;
}

/// Connect (J): a connection from the first selected point, side or
/// curve (nowhere: from the sketch's origin), reaching the second
/// selected point if there is one.
pub fn skConnect() void {
    const it = sketch_session.skItem() orelse return;
    const ski = doc.sketch_edit.?.sketch;
    const From = layout.model.sketch_.connector.From;
    var from: From = .{ .free = .{ .at = .{ .x = 0, .y = 0 }, .angle = std.math.pi / 4.0 } };
    var to: ?skl.PointRef = null;
    const picks = sketch_select.skEffective(dvui.currentWindow().arena());
    if (picks.len >= 1) {
        switch (picks[0]) {
            .point => |r| from = .{ .point = r },
            .curve => |g| from = .{ .curve = g },
            .constraint => {},
            .piece => |f| from = .{ .curve = f.geom },
            .crossing, .wire => {},
        }
    }
    if (picks.len >= 2) switch (picks[1]) {
        .point => |r| to = r,
        else => {},
    };
    const key = mergeKey(.{ "connect", ski, doc.state.model.revision });
    const ci = actM(key, .addConnection, .{ it.item.id, from, to, layout.model.sketch_.connector.Kind.segments }) catch |err| {
        tell(if (err == error.NotOnACurve) "Connect: from a point, a side, a circle or an arc (or nothing selected: from nowhere). " else "The connection could not be made. ");
        return;
    };
    // The new connection selected: its path's first piece.
    const c = doc.state.model.sketches.items[ski].sketch.connectors.items[ci];
    doc.sk_sel.clearRetainingCapacity();
    if (c.path.items.len > 0) doc.sk_sel.append(doc.state.gpa, .{ .curve = c.path.items[0] }) catch {};
    tell("Connection made: its kind, marks and style in Properties. ");
}

/// A new plain prototype with one track and keycap art, made the context.
fn addPrototype() !void {
    var name_buf: [32]u8 = undefined;
    const name = doc.state.model.freshName(&name_buf, .prototypes, "Prototype");
    var p: layout.model.TilePrototype = .{
        .unit = 19.05,
        .body_inset = .all(0.5),
        .face_inset = .all(2),
        // In the document's first style, as `ensurePrototype` makes one.
        .tracks = &.{.{ .name = "top", .style = if (doc.state.model.styles.items.len > 0) doc.state.model.styles.items[0].id else try labelStyle(), .place = .{ .inset = .all(0.8) } }},
    };
    p.art = try layout.art.redrawKeycap(dvui.currentWindow().arena(), p, protoUnit(p));
    const id = try act(.addPrototype, .{ name, p });
    doc.state.context = .{ .prototype = id };
}

fn duplicatePrototype(id: layout.model.PrototypeId) !void {
    var name_buf: [64]u8 = undefined;
    var ib: [96]u8 = undefined;
    var cb: [100]u8 = undefined;
    const stem = std.fmt.bufPrint(&cb, "{s}Copy", .{layout.names.identifier(&ib, doc.state.model.nameOf(doc.state.model.proto(id)), "Prototype")}) catch "PrototypeCopy";
    const name = doc.state.model.freshOrSame(&name_buf, .prototypes, stem, "PrototypeCopy");
    doc.state.context = .{ .prototype = try act(.duplicatePrototype, .{ id, name }) };
}

pub fn textProp(name: []const u8, value: []const u8, n: usize) ?[]const u8 {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
    defer row.deinit();
    propName(name);
    return accepted.textField(@src(), value, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) }, .{}, accepted.nonEmpty);
}

/// A list of sizes typed as "1, 1.25, 2"; empty allows any. Returns the new
/// list once what is typed reads as one.
pub fn sizesProp(name: []const u8, shown: []const u8, n: usize) ?[]const f64 {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
    defer row.deinit();
    prop_plain = true;
    propName(name);
    // Shown without the unit, as typed.
    const value = if (std.mem.eql(u8, shown, "any")) "" else std.mem.trimEnd(u8, shown, " u");
    var te = dvui.textEntry(@src(), .{ .text_initial = value }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(n)) });
    defer te.deinit();
    const typed = accepted.accept(te, value) orelse return null;
    var list: std.ArrayList(f64) = .empty;
    var it = std.mem.tokenizeAny(u8, typed, ", ");
    while (it.next()) |tok| {
        const v = std.fmt.parseFloat(f64, tok) catch {
            accepted.reject(te);
            return null;
        };
        if (!(v > 0)) {
            accepted.reject(te);
            return null;
        }
        list.append(dvui.currentWindow().arena(), v) catch return null;
    }
    return list.items;
}

/// Four insets, left, right, top and bottom, mm. Returns them when one
/// changes.
fn sidesEditor(name: []const u8, sides: layout.model.Sides, n: usize) ?layout.model.Sides {
    var s = sides;
    var changed = false;
    var label_buf: [4][48]u8 = undefined;
    inline for (.{ "left", "right", "top", "bottom" }, 0..) |side, i| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n * 8 + i });
        defer row.deinit();
        propName(std.fmt.bufPrint(&label_buf[i], "{s} {s}, mm", .{ name, side }) catch name);
        if (accepted.numberField(@src(), f64, @field(s, side), 0, 100, .{ .expand = .horizontal, .id_extra = n * 8 + i })) |v| {
            @field(s, side) = v;
            changed = true;
        }
    }
    return if (changed) s else null;
}

/// "1, 1.25, 2 u", or "any" for an empty list.
fn sizeList(buf: []u8, sizes: []const f64) []const u8 {
    if (sizes.len == 0) return "any";
    var w: std.Io.Writer = .fixed(buf);
    for (sizes, 0..) |s, i| w.print("{s}{d}", .{ if (i > 0) ", " else "", s }) catch break;
    w.writeAll(" u") catch {};
    return w.buffered();
}

const process = layout.model.process;

/// A band's two ends, typed: an override once either is changed.
pub fn bandProps(what: []const u8, own: ?process.Band, derived: process.Band, n: usize) ??process.Band {
    var b = own orelse derived;
    var changed = false;
    var lb: [64]u8 = undefined;
    if (canvas_grids.numberProp(std.fmt.bufPrint(&lb, "{s} passes at, mm", .{what}) catch what, b.pass, 0, 1000, n)) |v| {
        b.pass = v;
        changed = true;
    }
    if (canvas_grids.numberProp(std.fmt.bufPrint(&lb, "{s} fails below, mm", .{what}) catch what, b.fail, 0, 1000, n + 1)) |v| {
        b.fail = v;
        changed = true;
    }
    return if (changed) @as(?process.Band, b) else null;
}

/// A tile's width or height: a choice of the sizes its prototype allows
/// along that axis, a fixed 1 u where it may not grow, or the value alone
/// where any size goes. A size outside the rules stays listed, marked.
fn sizeProperty(id: TileId, axis: enum { horizontal, vertical }) !void {
    const t = doc.state.model.tileConst(id);
    const proto = doc.state.model.prototypeOf(id);
    const horizontal = axis == .horizontal;
    const name = if (horizontal) "Width" else "Height";
    const size = if (horizontal) t.w else t.h;
    const grows = if (horizontal) proto.expand.horizontal else proto.expand.vertical;
    const sizes = if (horizontal) proto.widths else proto.heights;
    const n: usize = if (horizontal) 2 else 7;
    if (grows and sizes.len == 0) {
        // Any size goes: typed.
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n });
        defer row.deinit();
        propName(if (horizontal) "Width, u" else "Height, u");
        if (accepted.numberField(@src(), f64, size, 0.25, 100, .{ .expand = .horizontal, .id_extra = n })) |v| {
            if (horizontal) try act(.setTileSize, .{ id, v, t.h }) else try act(.setTileSize, .{ id, t.w, v });
        }
        return;
    }
    if (!grows or sizes.len > 15) {
        const ok = proto.allows(if (horizontal) size else 1, if (horizontal) 1 else size);
        propText(name, "{d} u{s}", .{ size, if (!grows and ok) " (fixed)" else if (!ok) " (not allowed)" else "" }, n);
        return;
    }
    var bufs: [16][32]u8 = undefined;
    var names: [16][]const u8 = undefined;
    var choice: ?usize = null;
    for (sizes, 0..) |s, i| {
        names[i] = std.fmt.bufPrint(&bufs[i], "{d} u", .{s}) catch "?";
        if (@abs(s - size) <= 1e-9) choice = i;
    }
    var listed = sizes.len;
    if (choice == null) {
        names[listed] = std.fmt.bufPrint(&bufs[listed], "{d} u (not allowed)", .{size}) catch "?";
        choice = listed;
        listed += 1;
    }
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = n });
    defer row.deinit();
    prop_plain = true;
    propName(name);
    var picked = choice.?;
    if (tdropdown(@src(), names[0..listed], .{ .choice = &picked }, .{}, .{ .expand = .horizontal }) and picked < sizes.len) {
        if (horizontal) try act(.setTileSize, .{ id, sizes[picked], t.h }) else try act(.setTileSize, .{ id, t.w, sizes[picked] });
    }
}

const status_green: dvui.Color = .{ .r = 0x55, .g = 0xa2, .b = 0x7f };
const status_amber: dvui.Color = .{ .r = 0xc9, .g = 0x82, .b = 0x2b };
const status_idle: dvui.Color = .{ .r = 0x92, .g = 0x99, .b = 0xa0 };

/// A segment of the status line: a square dot in `dot` (none: no dot),
/// its text, a hairline after it.
fn statusSegment(text: []const u8, dot: ?dvui.Color, id: usize) void {
    var seg = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = id, .gravity_y = 0.5, .expand = .vertical, .border = .{ .w = 1 }, .color_border = .{ .color = colors.hairline }, .padding = .{ .x = 10, .w = 10 } });
    defer seg.deinit();
    if (dot) |c| {
        var d = dvui.box(@src(), .{}, .{ .min_size_content = .{ .w = 6, .h = 6 }, .max_size_content = .size(.{ .w = 6, .h = 6 }), .gravity_y = 0.5, .margin = .{ .w = 7 }, .background = true, .color_fill = .{ .color = display.fix(c) }, .corners = .all(0) });
        d.deinit();
    }
    dvui.labelNoFmt(@src(), text, .{}, .{ .gravity_y = 0.5, .padding = .{ .y = 2, .h = 2 } });
}

/// The status line's fields, each always in the same place so nothing
/// jumps as values come and go: the pointer position (a dash off the
/// sheet), the counts, any tool hint or message, then the font and zoom.
fn statusContent() void {
    const saved_group = pushGroup("status");
    defer popGroup(saved_group);
    var tiles: usize = 0;
    var labels: usize = 0;
    var missing: usize = 0;
    var lacking: usize = 0;
    var overflow: usize = 0;
    for (doc.state.solved.items) |*p| {
        tiles += p.tiles.len;
        labels += p.labels.len;
        for (p.issues) |i| switch (i.kind) {
            .missing_glyph => missing += 1,
            .variant_missing => lacking += 1,
            .label_overflow, .row_overflow, .region_outside => overflow += 1,
            else => {},
        };
    }
    const field: dvui.Options = .{ .gravity_y = 0.5, .padding = .{ .x = 8, .w = 8, .y = 2, .h = 2 } };
    const muted: dvui.Options = .{ .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.65) } };

    var pos_buf: [64]u8 = undefined;
    const u = docUnits();
    const pos = if (doc.state.mouse) |m_sheet| blk: {
        // Shown as the rulers count: from the ruler origin (a canvas's own).
        const m = if (openCanvas()) m_sheet else doc.state.model.sheet.toRuler(m_sheet);
        const k = u.perMm();
        break :blk switch (u) {
            .mm => std.fmt.bufPrint(&pos_buf, "x {d:.2}   y {d:.2} mm", .{ m.x * k, m.y * k }),
            .inch => std.fmt.bufPrint(&pos_buf, "x {d:.3}   y {d:.3} in", .{ m.x * k, m.y * k }),
            .mil => std.fmt.bufPrint(&pos_buf, "x {d:.0}   y {d:.0} mil", .{ m.x * k, m.y * k }),
        } catch "";
    } else std.fmt.bufPrint(&pos_buf, "x –   y – {s}", .{u.symbol()}) catch "";
    dvui.labelNoFmt(@src(), pos, .{}, field.override(.{ .min_size_content = .{ .w = 190 }, .font = .theme(.mono) }));
    {
        // The zoom against actual size; a click goes to actual size.
        var zb: [24]u8 = undefined;
        const pct = zoomPercent();
        const zt = std.fmt.bufPrint(&zb, "{d:.0} %{s}", .{ pct, if (display.measuredPxPerMm() == null) "*" else "" }) catch "";
        var zwd: dvui.WidgetData = undefined;
        keyButtonText(@src(), zt, 0, .{ .gravity_y = 0.5, .padding = .{ .x = 6, .w = 6, .y = 1, .h = 1 }, .margin = .{}, .font = .theme(.mono), .data_out = &zwd });
        dvui.tooltip(@src(), .{ .active_rect = zwd.borderRectScale().r }, "{s}", .{ui_labels.tip("status.zoom", display.measuredPxPerMm() == null)}, .{});
    }

    // The counts as segments, each with a square dot for its state (the
    // owner, 2026-12-05): green all clear, amber to look at, the flags'
    // hue for faults.
    {
        var b1: [80]u8 = undefined;
        const out = doc.state.panel_issues.len;
        statusSegment(std.fmt.bufPrint(&b1, "{d} panels{s}", .{ promotedPanels(), if (out > 0) std.fmt.bufPrint(b1[40..], " · {d} out of compliance", .{out}) catch "" else "" }) catch "", if (out > 0) status_amber else status_green, 1);
        var b2: [64]u8 = undefined;
        statusSegment(std.fmt.bufPrint(&b2, "{d} tiles · {d} text pieces", .{ tiles, labels }) catch "", null, 2);
        var b3: [200]u8 = undefined;
        var flags_buf: [40]u8 = undefined;
        const layer_flags = if (doc.state.layer_issues.len > 0) std.fmt.bufPrint(&flags_buf, " · {d} layer flag{s}", .{ doc.state.layer_issues.len, if (doc.state.layer_issues.len == 1) "" else "s" }) catch "" else "";
        // Only when there are any: bold or italic the font lacks.
        var lack_buf: [48]u8 = undefined;
        const lack = if (lacking > 0) std.fmt.bufPrint(&lack_buf, " · {d} lacking bold/italic", .{lacking}) catch "" else "";
        const faults = missing + overflow + doc.state.intrusions.len + doc.state.layer_issues.len + lacking;
        statusSegment(std.fmt.bufPrint(&b3, "{d} missing glyphs{s} · {d} overflows · {d} in margins{s}{s}", .{
            missing, lack, overflow, doc.state.intrusions.len, layer_flags,
            if (doc.catching_up) " · reflowing flows…" else "",
        }) catch "", if (doc.catching_up) status_idle else if (faults > 0) colors.overflow else status_green, 3);
    }

    const hint = switch (if (sketch_tools.sk_xf and doc.sketch_edit != null) .transform else doc.state.tool) {
        .select => doc.state.status,
        .add_panel => "Add panel: drag out its outline · Esc cancels",
        .add_art => if (shape_kind == .polygon) "Add polygon: click each corner; click the first again, or Enter, to close · Esc cancels" else "Add shape: drag out its box · Esc cancels",
        .select_area => "Select area: drag around the objects to pick · Esc cancels",
        .transform => switch (canvas_transform.xf_mode) {
            .rotate => "Transform, rotate: drag round the object's origin (Shift: 15° steps) · M: skew, scale · Esc ends",
            .skew => "Transform, skew: drag across to lean it along its own x (Shift: 5° steps) · M: scale, rotate · Esc ends",
            .scale => "Transform, scale: drag out or in along its axes (Shift: both alike) · M: rotate, skew · Esc ends",
        },
        .construction => if (canvas_tracks.guide_pending) "Construction line: click its second point (Shift: 15° steps) · Esc cancels" else "Construction line: drag from a point to another, or click both (Shift: 15° steps) · Esc ends",
        .add_tracks => if (tracks_tool.kind == .track and tracks_tool.major == .row) "Layout: single track: drag it out; content runs right along it · Esc cancels" else if (tracks_tool.kind == .track) "Layout: single column: drag it out; content fills down it, upright · Esc cancels" else if (tracks_tool.major == .row) "Layout: column of rows: drag it out; content flows through its rows in order · Esc cancels" else "Layout: row of columns: drag it out; content flows through its columns in order · Esc cancels",
        .join => "Join: click the track the flow goes on into · Esc cancels",
        .add_array => (if (array_tool.polar)
            i18n.allocPrint(dvui.currentWindow().arena(), "Add polar array: drag from its center out to its edge; {d} around, {d} rings · Esc cancels", .{ array_tool.around, array_tool.rings })
        else
            std.fmt.allocPrint(dvui.currentWindow().arena(), "Add array: drag out its {d} × {d} cells · Esc cancels", .{ array_tool.cols, array_tool.rows })) catch "Add array: drag out its cells · Esc cancels",
        .insert_figure => "Insert figure: drag out its size (its proportions kept), or click for its own size · Esc cancels",
        .constrain => if (doc.constrain_first == null) "Constrain: click an edge, center line or origin line of what is to move · Esc cancels" else "Constrain: click what it keeps to (its own, a peer's, or the parent's) · Esc cancels",
    };
    dvui.labelNoFmt(@src(), i18n.text(hint), .{}, field.override(.{ .expand = .horizontal }).override(muted));

    var right_buf: [160]u8 = undefined;
    const font = if (doc.state.fonts.len > 0) doc.state.fonts[doc.state.font_choice].name else "-";
    const right = std.fmt.bufPrint(&right_buf, "{s} · {d:.1} px/mm · solve {d:.1} ms", .{ font, doc.state.view.ppm, doc.state.solve_ms }) catch "";
    dvui.labelNoFmt(@src(), right, .{}, field.override(muted));
}

// The log ------------------------------------------------------------------
//
// Every message said to the user goes into one log (messages.zig): `say`
// puts it on the status line and into the log; a message set on the
// status line directly is taken in at the frame's end (`logStatus`), so
// none is lost. The checks' counts are logged as they change
// (`checkNotices`). The Log pane, at the bottom edge's right, lists them;
// its tab counts the warnings not yet seen.

pub var msg_log: messages.Log = .init(std.heap.smp_allocator);
/// The status message the log last took in: its address, length and a
/// hash of its text (buffers are reused).
pub var logged_status: struct { ptr: usize = 0, len: usize = 0, hash: u64 = 0 } = .{};

pub fn statusKey(text: []const u8) @TypeOf(logged_status) {
    return .{ .ptr = @intFromPtr(text.ptr), .len = text.len, .hash = std.hash.Wyhash.hash(0, text) };
}

/// Says `text` to the user: on the status line, and into the log.
pub fn say(level: messages.Level, us_text: []const u8) void {
    // In the interface's language (a whole message: i18n.zig).
    const text = i18n.text(us_text);
    doc.state.status = text;
    logged_status = statusKey(text);
    msg_log.post(level, text, nowSeconds());
}

/// Says `text` at the level its wording suggests (messages.guessLevel):
/// what most of the app's messages go through.
pub fn tell(text: []const u8) void {
    say(messages.guessLevel(text), text);
}

/// As `say`, formatted (the text kept for the status line).
pub fn sayFmt(level: messages.Level, comptime fmt: []const u8, args: anytype) void {
    const S = struct {
        var buf: [512]u8 = undefined;
    };
    say(level, i18n.format(&S.buf, fmt, args));
}

/// Once a frame: a status message set without `say` goes into the log.
fn logStatus() void {
    if (doc.state.status.len == 0) {
        logged_status = .{};
        return;
    }
    const k = statusKey(doc.state.status);
    if (std.meta.eql(k, logged_status)) return;
    logged_status = k;
    msg_log.post(messages.guessLevel(doc.state.status), doc.state.status, nowSeconds());
}

/// The checks' counts, as last logged.
pub const CheckCounts = struct {
    outside: usize = 0,
    off_sheet: usize = 0,
    missing: usize = 0,
    lacking: usize = 0,
    overflow: usize = 0,
    margins: usize = 0,
    layers: usize = 0,
    markup: usize = 0,
    tiles: usize = 0,
};
/// What each count is, and how much it matters.
const check_notes = [_]struct { field: []const u8, what: []const u8, level: messages.Level }{
    .{ .field = "outside", .what = "Tracks reaching past their panel's outline (what lies past it is clipped when made)", .level = .warning },
    .{ .field = "off_sheet", .what = "Panels out of compliance (past the sheet, or ink past its ink area)", .level = .warning },
    .{ .field = "lacking", .what = "Texts asking for bold or italic their font lacks (set in its regular face)", .level = .info },
    .{ .field = "overflow", .what = "Overflows (content running past its track)", .level = .warning },
    .{ .field = "margins", .what = "Ink in a panel's margins", .level = .warning },
    .{ .field = "layers", .what = "Layer flags (blending a process ignores, images below print resolution)", .level = .warning },
    .{ .field = "markup", .what = "Texts whose markup does not parse", .level = .warning },
    .{ .field = "tiles", .what = "Tiles drawn plain (their art or sketch cannot take their size)", .level = .warning },
};

/// After the checks ran: each count that changed, logged (not put on the
/// status line: it says what the user is doing).
fn checkNotices() void {
    var n: CheckCounts = .{ .off_sheet = doc.state.panel_issues.len, .margins = doc.state.intrusions.len, .layers = doc.state.layer_issues.len };
    for (doc.state.solved.items) |*p| for (p.issues) |i| switch (i.kind) {
        .region_outside => n.outside += 1,
        .missing_glyph => n.missing += 1,
        .variant_missing => n.lacking += 1,
        .label_overflow, .row_overflow => n.overflow += 1,
        .markup_error => n.markup += 1,
        .tile_art, .tile_sketch => n.tiles += 1,
        else => {},
    };
    const now = nowSeconds();
    inline for (check_notes) |c| {
        const was = @field(doc.last_checks, c.field);
        const is = @field(n, c.field);
        if (is != was) {
            if (is == 0)
                msg_log.postFmt(.info, now, "{s}: none now.", .{c.what})
            else
                msg_log.postFmt(if (is > was) c.level else .info, now, "{s}: {d}.", .{ c.what, is });
        }
    }
    doc.last_checks = n;
    refreshProblems();
}

/// On the log's tab: its name, and the warnings not yet seen.
fn logTabLabel(r: dvui.Rect) void {
    var b = dvui.box(@src(), .{ .dir = .horizontal }, .{ .rect = r, .padding = .{ .x = 8, .w = 8 } });
    defer b.deinit();
    const ink = dvui.themeGet().color(.window, .text);
    const small = dvui.Font.theme(.body).larger(-3);
    dvui.labelNoFmt(@src(), "Log", .{}, .{ .gravity_y = 0.5, .padding = .{}, .font = small, .color_text = .{ .color = ink.opacity(0.7) } });
    if (msg_log.unseen > 0 and !log_pane.drawn()) {
        var buf: [32]u8 = undefined;
        const t = std.fmt.bufPrint(&buf, "{d} new {s}{s}", .{ msg_log.unseen, if (msg_log.unseen_level == .@"error") "error" else "warning", if (msg_log.unseen == 1) "" else "s" }) catch "";
        dvui.labelNoFmt(@src(), t, .{}, .{ .gravity_y = 0.5, .gravity_x = 1, .padding = .{}, .font = small, .color_text = .{ .color = if (msg_log.unseen_level == .@"error") dvui.Color{ .r = 0xa8, .g = 0x00, .b = 0x1c } else dvui.Color{ .r = 0x8a, .g = 0x36, .b = 0x00 } } });
    }
}

fn levelColour(l: messages.Level) dvui.Color {
    return switch (l) {
        .info => dvui.themeGet().color(.window, .text).opacity(0.55),
        .warning => .{ .r = 0xf2, .g = 0xb1, .b = 0x3a },
        .@"error" => .{ .r = 0xff, .g = 0x6a, .b = 0x4a },
    };
}

var log_scroll: dvui.ScrollInfo = .{ .vertical = .auto, .horizontal = .none };
/// The log's revision as last drawn, to follow what is added.
var log_drawn_rev: u64 = 0;

/// The Log pane: a line of its own, then the messages, oldest first,
/// following the newest while scrolled to the end.
fn logContent() void {
    const saved_group = pushGroup("log");
    defer popGroup(saved_group);
    msg_log.seen();
    const ink = dvui.themeGet().color(.window, .text);
    {
        var head = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .padding = .{ .x = 10, .w = 6, .y = 4, .h = 2 } });
        defer head.deinit();
        dvui.labelNoFmt(@src(), "Log", .{}, .{ .gravity_y = 0.5, .font = dvui.Font.theme(.heading) });
        var cb: [32]u8 = undefined;
        const n = msg_log.entries.items.len;
        dvui.labelNoFmt(@src(), std.fmt.bufPrint(&cb, "{d} message{s}", .{ n, if (n == 1) "" else "s" }) catch "", .{}, .{ .gravity_y = 0.5, .color_text = .{ .color = ink.opacity(0.55) } });
        keyButton(@src(), "clear", 0, .{ .gravity_x = 1, .gravity_y = 0.5, .padding = .{ .x = 8, .w = 8, .y = 1, .h = 1 }, .tag = uniqueTag("log.clear") });
    }
    _ = dvui.separator(@src(), .{ .expand = .horizontal });
    const at_end = log_scroll.offsetFromMax(.vertical) <= 2;
    {
        var scroll = dvui.scrollArea(@src(), .{ .scroll_info = &log_scroll, .horizontal_bar = .hide }, .{ .expand = .both, .background = false });
        defer scroll.deinit();
        if (msg_log.entries.items.len == 0) {
            dvui.labelNoFmt(@src(), "Nothing said yet: messages, warnings and the checks' notices collect here.", .{}, .{ .padding = .{ .x = 10, .y = 6 }, .color_text = .{ .color = ink.opacity(0.55) } });
        }
        const mono = dvui.Font.theme(.mono).larger(-1);
        for (msg_log.entries.items, 0..) |e, i| {
            var tl = dvui.textLayout(@src(), .{}, .{ .id_extra = i, .expand = .horizontal, .background = false, .padding = .{ .x = 10, .w = 8, .y = 1, .h = 1 } });
            defer tl.deinit();
            var tb: [32]u8 = undefined;
            // HH:MM:SS, UTC as the autosave's message has it.
            const ds = (std.time.epoch.EpochSeconds{ .secs = @intCast(@max(0, e.time)) }).getDaySeconds();
            tl.addText(std.fmt.bufPrint(&tb, "{d:0>2}:{d:0>2}:{d:0>2}  ", .{ ds.getHoursIntoDay(), ds.getMinutesIntoHour(), ds.getSecondsIntoMinute() }) catch "", .{ .font = mono, .color_text = .{ .color = ink.opacity(0.45) } });
            if (e.level != .info) tl.addText(if (e.level == .warning) "Warning  " else "Error  ", .{ .color_text = .{ .color = levelColour(e.level) } });
            tl.addText(e.text, .{ .color_text = .{ .color = if (e.level == .info) ink.opacity(0.85) else ink } });
            if (e.count > 1) {
                var nb: [16]u8 = undefined;
                tl.addText(std.fmt.bufPrint(&nb, "  ×{d}", .{e.count}) catch "", .{ .color_text = .{ .color = ink.opacity(0.5) } });
            }
            // A problem still there: a right-click offers its fixes.
            if (e.problem != 0 and problemByKey(e.problem) != null) {
                tl.addText("  · right-click to fix", .{ .color_text = .{ .color = ink.opacity(0.45) } });
                const r = tl.data().borderRectScale().r;
                for (dvui.events()) |*ev| {
                    if (ev.evt != .mouse or ev.handled) continue;
                    const me = ev.evt.mouse;
                    if (me.action != .press or me.button != .right or !r.contains(me.p)) continue;
                    ev.handle(@src(), tl.data());
                    openProblemMenu(e.problem, me.p);
                }
            }
        }
    }
    // Following the newest: what was added is scrolled to once the area
    // knows its new size.
    if (msg_log.revision != log_drawn_rev) {
        if (at_end or log_drawn_rev == 0) {
            log_scroll.scrollToOffset(.vertical, std.math.floatMax(f32));
            dvui.refresh(null, @src(), null);
        }
        log_drawn_rev = msg_log.revision;
    }
}

// Problems -----------------------------------------------------------------
//
// One primitive for anything a check finds that the user can fix (the
// owner, 2026-11-27): a `Problem` has a kind, a level, what it says, and
// where it is (areas on the sheet). Each shows twice: highlighted on the
// canvas in the checks' warning colour, and as a line in the log. A
// right-click on either pops up its fixes (`fixes`), each opening what
// corrects it. A new check adds a kind, how it is found (in
// `refreshProblems`) and its fixes; drawing, logging and the pop-up are
// shared.

const ProblemKind = enum {
    /// A style's font is not installed: set in another style of its family,
    /// or left out.
    missing_font,
    /// Text has characters no face of its style covers.
    missing_glyph,
    /// A tile's (or a grid's instance's) sketch gives no shape at its size:
    /// it solves inside out, conflicts, is left free, or has an expression
    /// with no value there. Drawn plain; what it says gives the reason.
    sketch_fault,
    /// Two holes on a panel overlap: it is cut by their union.
    holes_overlap,
    /// A closed track's pieces do not share its sides evenly, or do not
    /// fit (fewer than its corners, sides too short).
    ring_fit,
    /// Text on a folding board's crease: in a fold's hinge gap.
    fold_gap,
    /// A constraint on a macro object's bind point that its counts no
    /// longer give (fewer columns or rings): kept, holding nothing until
    /// the count is back or it is removed.
    bind_point_gone,
    /// An instance of a grid fill whose corner has left the fill's area
    /// (its outline drawn in, its margin widened): kept bound where the
    /// pattern puts the corner, back in place should the area grow again.
    grid_point_gone,
    /// A constraint across an object's skew or uneven scale that has no
    /// meaning there (a radius of a skewed circle, a distance to it): left
    /// out of solving until the transform allows it or it is removed.
    skewed_constraint,
    /// A plan's cutting operation has fewer passes than its part's
    /// thickness takes on its blade cutter.
    few_passes,
    /// A panel's manufacturing features (its outline, holes, parts, ink,
    /// text) reach past the boundary of the work area it is placed in.
    outside_work_area,
    /// A tile's text is too close in lightness to the fill under it to
    /// read easily (APCA; logged for `graven mcp` too).
    low_contrast,
};

/// Where a problem shows: a box on the sheet (mm), in a parent's frame
/// moved onto the sheet, and the parent (shown only with it).
const ProblemArea = struct { parent: Parent, box: geom.Box };

pub const Problem = struct {
    kind: ProblemKind,
    /// Its identity across checks (its kind and what it is about): a
    /// problem still there is not logged again.
    key: u64,
    level: messages.Level,
    text: []const u8,
    /// The style it is about, when it is about one.
    style: ?layout.model.StyleId = null,
    /// The tile it is about (the first, for two), and its parent.
    tile: ?TileId = null,
    parent: ?Parent = null,
    /// The grid it is about (index in its parent's grids).
    grid: ?usize = null,
    /// The track it is about (index in its parent's tracks).
    region: ?usize = null,
    /// The document sketch it is about (index in `Model.sketches`).
    sketch: ?usize = null,
    /// The sketch constraint it is about, the object it names, and the
    /// counts that object needs for it to hold again.
    constraint: ?u32 = null,
    object: ?u32 = null,
    need_columns: ?u32 = null,
    need_rings: ?u32 = null,
    /// The manufacturing plan and its operation it is about, and the
    /// passes that operation needs.
    plan: ?ObjectId = null,
    operation: ?usize = null,
    need_passes: ?u32 = null,
    /// The work area (frame: index in `Model.spaces`) it is about.
    space: ?usize = null,
    areas: []const ProblemArea = &.{},
};

/// A way to correct a problem: its label in the pop-up, and what it does.
const Fix = struct { label: []const u8, run: *const fn (p: *const Problem) void };

/// The fixes for a kind of problem, in the order offered.
fn fixes(kind: ProblemKind) []const Fix {
    return switch (kind) {
        .missing_font => &.{
            .{ .label = "Choose another font for the style…", .run = fixChooseFont },
            .{ .label = "Install the font from a file…", .run = fixInstallFont },
        },
        .missing_glyph => &.{
            .{ .label = "Choose a font for the style that has them…", .run = fixChooseFont },
            .{ .label = "Install a font from a file…", .run = fixInstallFont },
        },
        .sketch_fault => &.{
            .{ .label = "Choose the instance: its size and parameters…", .run = fixChooseTile },
            .{ .label = "Choose its array: the stamp's parameters…", .run = fixChooseGrid },
            .{ .label = "Edit the sketch…", .run = fixEditSketch },
        },
        .fold_gap => &.{
            .{ .label = "Choose the panel: its folds…", .run = fixChoosePanel },
        },
        .low_contrast => &.{
            .{ .label = "Choose the tile: its colours…", .run = fixChooseTile },
        },
        .ring_fit => &.{
            .{ .label = "Choose the closed track: its shape and depth…", .run = fixChooseRegion },
        },
        .holes_overlap => &.{
            .{ .label = "Choose their array: its spacing and the holes' size…", .run = fixChooseGrid },
            .{ .label = "Choose the first hole…", .run = fixChooseTile },
        },
        .grid_point_gone => &.{
            .{ .label = "Remove the instance", .run = fixRemoveInstance },
            .{ .label = "Leave it where it is, unbound", .run = fixUnbindInstance },
            .{ .label = "Edit the sketch: the fill's outline or margin…", .run = fixEditSketch },
        },
        .skewed_constraint => &.{
            .{ .label = "Remove the constraint", .run = fixRemoveConstraint },
            .{ .label = "Reset the object's transform", .run = fixResetTransform },
            .{ .label = "Edit the sketch…", .run = fixEditSketch },
        },
        .few_passes => &.{
            .{ .label = "Set the operation's passes to what the part takes", .run = fixSetPasses },
            .{ .label = "Choose the plan…", .run = manufacture_view.fixChoosePlan },
        },
        .outside_work_area => &.{
            .{ .label = "Show where it reaches past", .run = fixShowPast },
            .{ .label = "Choose the panel…", .run = fixChoosePanel },
            .{ .label = "Fit the work area round its contents", .run = fixFitWorkArea },
        },
        .bind_point_gone => &.{
            .{ .label = "Raise its count back, so the point is there again", .run = fixRaiseCount },
            .{ .label = "Remove the constraint", .run = fixRemoveConstraint },
            .{ .label = "Edit the sketch…", .run = fixEditSketch },
        },
    };
}

fn fixSetPasses(p: *const Problem) void {
    const id = p.plan orelse return;
    const k = p.operation orelse return;
    const need = p.need_passes orelse return;
    const pi = doc.state.model.planIndex(id) orelse return;
    const plan = doc.state.model.plans.items[pi];
    if (k >= plan.operations.len) return;
    const n = manufacture_view.planCopy(plan);
    @constCast(n.operations)[k].passes = need;
    act(.setPlan, .{ id, n }) catch return;
    refreshProblems();
}

fn fixShowPast(p: *const Problem) void {
    const si = p.space orelse return;
    var b: geom.Box = .empty;
    for (p.areas) |ar| b = b.join(ar.box);
    if (b.isEmpty()) return;
    doc.shown_space = si;
    doc.state.context = .{ .space = si };
    const m = @max(5.0, 0.25 * @max(b.width(), b.height()));
    doc.state.view.fit = .{ .x0 = b.x0 - m, .y0 = b.y0 - m, .x1 = b.x1 + m, .y1 = b.y1 + m };
}

fn fixChoosePanel(p: *const Problem) void {
    const parent = p.parent orelse return;
    const pi = switch (parent) {
        .panel => |pi| pi,
        .space => return,
    };
    if (doc.sketch_edit != null) sketch_session.leaveSketch();
    doc.state.context = .{ .panel = pi };
    showProperties();
}

fn fixFitWorkArea(p: *const Problem) void {
    const si = p.space orelse return;
    const e = canvas_insets.extentsOf(si, 0);
    if (e.isEmpty()) return;
    const margin = 5.0;
    act(.setFrameBound, .{ si, .{ .x0 = e.x0 - margin, .y0 = e.y0 - margin, .x1 = e.x1 + margin, .y1 = e.y1 + margin } }) catch return;
    refreshProblems();
}

/// Each panel in a work area (a frame with a boundary) whose manufacturing
/// features reach past that boundary: one problem a panel, each feature
/// past it highlighted where it is outside (`layout.workarea`).
fn workAreaProblems(a: std.mem.Allocator, list: *std.ArrayList(Problem)) void {
    const m = &doc.state.model;
    for (m.spaces.items, 0..) |sp, si| {
        if (m.isCanvas(si)) continue;
        const b = sp.bound orelse continue;
        for (m.panels.items, 0..) |pn, pi| {
            if (pn.space != sp.id) continue;
            const placed = placedOf(.{ .panel = pi }) orelse continue;
            const o = doc.state.model.posOf(pn);
            const bound = layout.workarea.boxOutline(a, .{ .x0 = b.x0 - o.x, .y0 = b.y0 - o.y, .x1 = b.x1 - o.x, .y1 = b.y1 - o.y }) catch continue;
            const past = layout.workarea.outside(a, m, pi, placed, faceTable(), bound) catch continue;
            if (past.len == 0) continue;
            var areas: std.ArrayList(ProblemArea) = .empty;
            var counts = std.EnumArray(layout.workarea.Kind, usize).initFill(0);
            var depth: f64 = 0;
            for (past) |x| {
                areas.append(a, .{ .parent = .{ .panel = pi }, .box = .{ .x0 = x.box.x0 + o.x, .y0 = x.box.y0 + o.y, .x1 = x.box.x1 + o.x, .y1 = x.box.y1 + o.y } }) catch {};
                counts.getPtr(x.kind).* += 1;
                depth = @max(depth, x.depth);
            }
            // What reaches past, named: its outline, then counts.
            var what: std.ArrayList(u8) = .empty;
            const names = [_]struct { k: layout.workarea.Kind, one: []const u8, many: []const u8 }{
                .{ .k = .outline, .one = "its outline", .many = "its outline" },
                .{ .k = .hole, .one = "a hole", .many = "holes" },
                .{ .k = .part, .one = "a part", .many = "parts" },
                .{ .k = .ink, .one = "ink", .many = "ink" },
                .{ .k = .text, .one = "text", .many = "text" },
            };
            for (names) |n| {
                const c = counts.get(n.k);
                if (c == 0) continue;
                if (what.items.len > 0) what.appendSlice(a, ", ") catch {};
                if (c == 1 or n.k == .outline or n.k == .ink or n.k == .text) what.appendSlice(a, n.one) catch {} else what.print(a, "{d} {s}", .{ c, n.many }) catch {};
                // A hole or part named by its designator (the first).
                if (n.k == .hole or n.k == .part) for (past) |x| if (x.kind == n.k) if (x.tile) |t| {
                    what.print(a, " ({s}{s})", .{ m.tileConst(t).designator, if (c > 1) ", …" else "" }) catch {};
                    break;
                };
            }
            const text = std.fmt.allocPrint(a, "Panel “{s}” reaches up to {d:.2} mm past work area “{s}”: {s}.", .{ doc.state.model.nameOf(pn), depth, doc.state.model.nameOf(sp), what.items }) catch continue;
            list.append(a, .{ .kind = .outside_work_area, .key = problemKey(.outside_work_area, &.{ @backingInt(pn.id), @backingInt(sp.id) }, ""), .level = .warning, .text = text, .parent = .{ .panel = pi }, .space = si, .areas = areas.items }) catch {};
        }
    }
}

/// Whether a panel in frame `si` reaches past its boundary.
pub fn workAreaPast(si: usize) bool {
    for (doc.problems) |p| if (p.kind == .outside_work_area and p.space == si) return true;
    return false;
}

/// An edit to document sketch `index`: its draft while it is being edited.
fn fixSketchEdit(index: usize, edit: layout.model.SketchEdit) bool {
    const done = if (doc.sketch_edit != null and doc.sketch_edit.?.sketch == index)
        act(.editSketchDraft, .{ index, edit })
    else
        act(.editSketch, .{ index, edit });
    _ = done catch return false;
    refreshProblems();
    return true;
}

fn fixRaiseCount(p: *const Problem) void {
    const index = p.sketch orelse return;
    const obj = p.object orelse return;
    if (p.need_columns) |n| _ = fixSketchEdit(index, .{ .object_prop = .{ .object = obj, .name = "columns", .value = @floatFromInt(n) } });
    if (p.need_rings) |n| _ = fixSketchEdit(index, .{ .object_prop = .{ .object = obj, .name = "rings", .value = @floatFromInt(n) } });
}

fn fixResetTransform(p: *const Problem) void {
    const index = p.sketch orelse return;
    const o = p.object orelse return;
    _ = fixSketchEdit(index, .{ .object_transform = .{ .object = o, .xf = .identity } });
}

fn fixRemoveConstraint(p: *const Problem) void {
    const index = p.sketch orelse return;
    const c = p.constraint orelse return;
    _ = fixSketchEdit(index, .{ .unconstrain = c });
}

/// Properties brought in, showing the context just chosen.
pub fn showProperties() void {
    if (props_pane.mode == .auto) ghost_pane.activate(&all_panes, &props_pane);
}

fn fixChooseRegion(p: *const Problem) void {
    const parent = p.parent orelse return;
    const r = p.region orelse return;
    if (doc.sketch_edit != null) sketch_session.leaveSketch();
    doc.state.context = .{ .region = .{ .parent = parent, .region = r } };
    showProperties();
}

fn fixChooseTile(p: *const Problem) void {
    const t = p.tile orelse return;
    if (doc.sketch_edit != null) sketch_session.leaveSketch();
    doc.state.context = .{ .tile = t };
    showProperties();
}

/// The grid instance of problem `p`'s tile.
fn problemInstance(p: *const Problem) ?struct { parent: Parent, grid: usize, index: usize } {
    const t = p.tile orelse return null;
    const at = doc.state.model.gridInstanceOf(t) orelse return null;
    return .{ .parent = at.parent, .grid = at.grid, .index = at.index };
}

fn fixRemoveInstance(p: *const Problem) void {
    const at = problemInstance(p) orelse return;
    act(.removeInstance, .{ at.parent, at.grid, at.index }) catch return;
    refreshProblems();
}

fn fixUnbindInstance(p: *const Problem) void {
    const at = problemInstance(p) orelse return;
    act(.unbindInstance, .{ at.parent, at.grid, at.index }) catch return;
    refreshProblems();
}

fn fixChooseGrid(p: *const Problem) void {
    const parent = p.parent orelse return;
    const g = p.grid orelse return fixChooseTile(p);
    if (doc.sketch_edit != null) sketch_session.leaveSketch();
    doc.state.context = .{ .grid = .{ .parent = parent, .index = g } };
    showProperties();
}

fn fixEditSketch(p: *const Problem) void {
    const index = p.sketch orelse return;
    const home = act(.homeSpace, .{index}) catch {
        doc.state.status = "The sketch's own space was not made. ";
        return;
    };
    sketch_session.openHome(home);
}

/// The sketch a tile is drawn from, and the grid holding it (if it is an
/// array's instance): the stamp's sketch, else its prototype's.
fn tileSketch(parent: Parent, tile: TileId) struct { sketch: ?usize = null, grid: ?usize = null, params: []const layout.model.TileParam = &.{} } {
    const m = &doc.state.model;
    for (m.gridsIn(parent), 0..) |g, gi| for (g.instances.items) |inst| {
        if (inst.tile != tile) continue;
        const st = g.stamps.items[m.stampIndex(parent, gi, inst.stamp) orelse continue];
        if (st.sketch != .none) return .{ .sketch = m.sketchIndex(st.sketch), .grid = gi, .params = st.params };
        const proto = m.proto(m.tileConst(tile).prototype);
        return .{ .sketch = if (proto.sketch) |ps| m.sketchIndex(ps.from) else null, .grid = gi };
    };
    const proto = m.proto(m.tileConst(tile).prototype);
    return .{ .sketch = if (proto.sketch) |ps| m.sketchIndex(ps.from) else null };
}

/// Why a sketch gives no shape, in words, with what it was solved for.
fn sketchFaultText(a: std.mem.Allocator, fault: ?layout.place.SketchFault, sketch: ?usize, tile: TileId, box: geom.Box, stamp_params: []const layout.model.TileParam) []const u8 {
    const m = &doc.state.model;
    const sk: ?*const layout.model.SketchItem = if (sketch) |i| &m.sketches.items[i] else null;
    const name = if (sk) |x| doc.state.model.nameOf(x) else "?";
    const who = m.tileConst(tile).designator;
    const why: []const u8 = if (fault) |f| switch (f) {
        .turned_over => "it solves inside out: its sides cross, so the shape is not the one drawn (a corner radius over half a side, say)",
        .conflicting => |ci| blk: {
            const c = if (sk) |x| (if (ci < x.sketch.constraints.items.len) x.sketch.constraints.items[ci] else null) else null;
            break :blk if (c) |cc| std.fmt.allocPrint(a, "its constraints cannot all hold (the {s}{s}{s} conflicts)", .{ @tagName(cc.kind), if (cc.expr.len > 0) " = " else "", cc.expr }) catch "its constraints cannot all hold" else "its constraints cannot all hold";
        },
        .not_solved => "it does not solve there",
        .free => |n| std.fmt.allocPrint(a, "it is not fully constrained there ({d} degree{s} of freedom left)", .{ n, if (n == 1) "" else "s" }) catch "it is not fully constrained there",
        .expression => |ci| blk: {
            const c = if (sk) |x| (if (ci < x.sketch.constraints.items.len) x.sketch.constraints.items[ci] else null) else null;
            break :blk if (c) |cc| std.fmt.allocPrint(a, "its dimension {s} has no value there", .{cc.expr}) catch "a dimension has no value there" else "a dimension has no value there";
        },
        .no_profile => "its lines close no shape",
    } else "it does not solve there";
    // What it was solved with: the stamp's parameters, then the tile's.
    var with: std.ArrayList(u8) = .empty;
    for ([_][]const layout.model.TileParam{ stamp_params, m.tileConst(tile).params.items }) |ps| for (ps) |tp| {
        with.print(a, ", {s} {d}", .{ tp.name, tp.value }) catch {};
    };
    return std.fmt.allocPrint(a, "{s}: sketch “{s}” at {d:.2} × {d:.2} mm{s}: {s}. Drawn plain.", .{ who, name, box.width(), box.height(), with.items, why }) catch "A tile's sketch gives no shape.";
}

fn fixChooseFont(p: *const Problem) void {
    const st = p.style orelse return fontwin.openFor(0, false);
    fontwin.openFor(doc.state.model.styleIndex(st) orelse 0, false);
}

fn fixInstallFont(p: *const Problem) void {
    const st = if (p.style) |s| doc.state.model.styleIndex(s) orelse 0 else 0;
    fontwin.openFor(st, true);
}

fn problemKey(kind: ProblemKind, parts: []const u128, name: []const u8) u64 {
    var h = std.hash.Wyhash.init(@as(u64, @backingInt(kind)) + 1);
    h.update(std.mem.sliceAsBytes(parts));
    h.update(name);
    return h.final() | 1;
}

fn problemByKey(key: u64) ?*const Problem {
    for (doc.problems) |*p| if (p.key == key) return p;
    return null;
}

fn styleName(id: layout.model.StyleId) []const u8 {
    const k = doc.state.model.styleIndex(id) orelse return "?";
    return doc.state.model.nameOf(doc.state.model.styles.items[k]);
}

/// Every parent's placed content, with the parent.
fn placedParents(a: std.mem.Allocator) []const struct { parent: Parent, placed: *const layout.place.Placed } {
    const Item = struct { parent: Parent, placed: *const layout.place.Placed };
    var out: std.ArrayList(Item) = .empty;
    for (0..doc.state.model.spaces.items.len) |si| if (placedOf(.{ .space = si })) |pl| out.append(a, .{ .parent = .{ .space = si }, .placed = pl }) catch {};
    for (0..doc.state.model.panels.items.len) |pi| if (placedOf(.{ .panel = pi })) |pl| out.append(a, .{ .parent = .{ .panel = pi }, .placed = pl }) catch {};
    return @ptrCast(out.items);
}

/// Finds the problems again (after placement and the checks ran); logs
/// those that are new.
pub fn refreshProblems() void {
    _ = doc.problems_arena.reset(.retain_capacity);
    const a = doc.problems_arena.allocator();
    var list: std.ArrayList(Problem) = .empty;
    const where = placedParents(a);
    // Fonts not installed, each style's once.
    if (doc.resolved) |*r| for (r.substitutions.items) |sub| {
        var areas: std.ArrayList(ProblemArea) = .empty;
        for (where) |w| for (w.placed.labels) |l| if (l.style == sub.style) areas.append(a, .{ .parent = w.parent, .box = sheet_view.onSheet(w.parent, l.box) }) catch {};
        const text = std.fmt.allocPrint(a, "Font {s} {s} is not installed (style “{s}”): set {s}.", .{ sub.wanted.family, sub.wanted.style, styleName(sub.style), if (sub.got) |g| std.fmt.allocPrint(a, "in {s} {s} instead", .{ g.family, g.style }) catch "in another style" else "in the default face instead" }) catch continue;
        list.append(a, .{ .kind = .missing_font, .key = problemKey(.missing_font, &.{@truncate(@backingInt(sub.style))}, std.fmt.allocPrint(a, "{s}/{s}", .{ sub.wanted.family, sub.wanted.style }) catch ""), .level = .warning, .text = text, .style = sub.style, .areas = areas.items }) catch {};
    };
    // Text with characters no face has: one problem per text.
    for (where) |w| {
        for (w.placed.issues) |iss| {
            if (iss.kind != .missing_glyph) continue;
            var areas: std.ArrayList(ProblemArea) = .empty;
            var style: ?layout.model.StyleId = null;
            for (w.placed.labels) |l| {
                const same = if (iss.tile) |t| (l.tile != null and l.tile.? == t and (iss.slot == null or iss.slot.? == l.slot)) else if (l.run) |run| (iss.item != null and run.item == iss.item.? and (iss.region == null or run.region == iss.region.?)) else false;
                if (!same) continue;
                style = l.style;
                areas.append(a, .{ .parent = w.parent, .box = sheet_view.onSheet(w.parent, l.box) }) catch {};
            }
            const pk: u64 = switch (w.parent) {
                .space => |si| si,
                .panel => |pi| pi + (1 << 32),
            };
            const subject: u64 = if (iss.tile) |t| @truncate(@backingInt(t)) else (iss.item orelse 0) + ((iss.region orelse 0) << 24);
            const text = std.fmt.allocPrint(a, "Characters no font has, in text set in style “{s}”: drawn as boxes.", .{if (style) |s| styleName(s) else "?"}) catch continue;
            list.append(a, .{ .kind = .missing_glyph, .key = problemKey(.missing_glyph, &.{ pk, subject, iss.slot orelse 0 }, ""), .level = .warning, .text = text, .style = style, .areas = areas.items }) catch {};
        }
    }
    // Sketches that give no shape for a tile, and holes that overlap.
    for (where) |w| {
        const pk: u64 = switch (w.parent) {
            .space => |si| si,
            .panel => |pi| pi + (1 << 32),
        };
        for (w.placed.issues) |iss| {
            if (iss.kind != .tile_sketch and iss.kind != .holes_overlap) continue;
            const t = iss.tile orelse continue;
            var areas: std.ArrayList(ProblemArea) = .empty;
            var box: geom.Box = .empty;
            var other: geom.Box = .empty;
            var pitch: geom.Box = .empty;
            for (w.placed.tiles) |pt| {
                if (pt.id == t) pitch = pt.pitch_box;
                if (pt.id == t) box = if (pt.shapes.len > 0) pt.shapes[0].outline.bounds() else pt.pitch_box;
                if (iss.other != null and pt.id == iss.other.?) other = if (pt.shapes.len > 0) pt.shapes[0].outline.bounds() else pt.pitch_box;
            }
            // A failing instance: its box; holes that overlap: where they do.
            const shown: geom.Box = if (iss.kind == .holes_overlap) .{ .x0 = @max(box.x0, other.x0), .y0 = @max(box.y0, other.y0), .x1 = @min(box.x1, other.x1), .y1 = @min(box.y1, other.y1) } else box;
            if (shown.x1 > shown.x0 and shown.y1 > shown.y0) areas.append(a, .{ .parent = w.parent, .box = sheet_view.onSheet(w.parent, shown) }) catch {};
            const ts = tileSketch(w.parent, t);
            if (iss.kind == .tile_sketch) {
                const text = sketchFaultText(a, iss.sketch_fault, ts.sketch, t, pitch, ts.params);
                list.append(a, .{ .kind = .sketch_fault, .key = problemKey(.sketch_fault, &.{ pk, @backingInt(t) }, if (iss.sketch_fault) |f| @tagName(f) else ""), .level = .warning, .text = text, .tile = t, .parent = w.parent, .grid = ts.grid, .sketch = ts.sketch, .areas = areas.items }) catch {};
            } else {
                const o = iss.other.?;
                const text = std.fmt.allocPrint(a, "Holes {s} and {s} overlap ({d:.2} mm² shared): the panel is cut by their union.", .{ doc.state.model.tileConst(t).designator, doc.state.model.tileConst(o).designator, iss.amount }) catch continue;
                list.append(a, .{ .kind = .holes_overlap, .key = problemKey(.holes_overlap, &.{ pk, @backingInt(t), @backingInt(o) }, ""), .level = .warning, .text = text, .tile = t, .parent = w.parent, .grid = ts.grid, .sketch = ts.sketch, .areas = areas.items }) catch {};
            }
        }
    }
    // Closed tracks whose pieces do not share their sides evenly or fit.
    for (where) |w| {
        const pk: u64 = switch (w.parent) {
            .space => |si| si,
            .panel => |pi| pi + (1 << 32),
        };
        for (w.placed.issues) |iss| {
            if (iss.kind == .fold_gap) {
                const pn = switch (w.parent) {
                    .panel => |q| q,
                    .space => continue,
                };
                const panel = doc.state.model.panels.items[pn];
                const fi: usize = @intFromFloat(iss.amount);
                if (fi >= panel.folds.len) continue;
                var areas: std.ArrayList(ProblemArea) = .empty;
                areas.append(a, .{ .parent = w.parent, .box = sheet_view.onSheet(w.parent, iss.box orelse panel.folds[fi].band(panel.w, panel.h)) }) catch {};
                const what = if (iss.tile) |t| doc.state.model.tileConst(t).designator else "a text";
                const text = std.fmt.allocPrint(a, "Text of {s} on panel “{s}” lies in a fold's hinge gap: on a folding board it falls on the crease.", .{ what, doc.state.model.nameOf(panel) }) catch continue;
                const subject: u128 = if (iss.tile) |t| @backingInt(t) else (iss.region orelse 0) + (1 << 40);
                list.append(a, .{ .kind = .fold_gap, .key = problemKey(.fold_gap, &.{ pk, subject, iss.slot orelse 0, fi }, ""), .level = .warning, .text = text, .parent = w.parent, .tile = iss.tile, .areas = areas.items }) catch {};
                continue;
            }
            if (iss.kind != .ring_uneven and iss.kind != .ring_short) continue;
            const ri = iss.region orelse continue;
            const regs = doc.state.model.regionsIn(w.parent);
            if (ri >= regs.len) continue;
            var areas: std.ArrayList(ProblemArea) = .empty;
            for (w.placed.tracks) |tr| if (tr.member == ri and tr.parent.eql(w.parent)) {
                areas.append(a, .{ .parent = w.parent, .box = sheet_view.onSheet(w.parent, tr.box) }) catch {};
            };
            const text = if (iss.kind == .ring_uneven)
                std.fmt.allocPrint(a, "Closed track “{s}”: {d:.0} piece(s) left over after sharing its sides evenly; the first sides take one more.", .{ doc.state.model.nameOf(regs[ri]), iss.amount }) catch continue
            else
                std.fmt.allocPrint(a, "Closed track “{s}”: fewer pieces than corners, or a side too short for its pieces.", .{doc.state.model.nameOf(regs[ri])}) catch continue;
            list.append(a, .{ .kind = .ring_fit, .key = problemKey(.ring_fit, &.{ pk, ri }, @tagName(iss.kind)), .level = .warning, .text = text, .parent = w.parent, .region = ri, .areas = areas.items }) catch {};
        }
    }
    // Grid fills' instances whose corner has left the area.
    {
        var lost: std.ArrayList(layout.model.Model.Stranded) = .empty;
        doc.state.model.strandedInstances(a, &lost) catch {};
        for (lost.items) |x| {
            const g = doc.state.model.gridsIn(x.parent)[x.grid];
            const inst = g.instances.items[x.index];
            var areas: std.ArrayList(ProblemArea) = .empty;
            if (doc.state.model.instanceBox(x.parent, x.grid, x.index)) |b| areas.append(a, .{ .parent = x.parent, .box = sheet_view.onSheet(x.parent, b) }) catch {};
            const text = std.fmt.allocPrint(a, "{s} of {s}: its corner is outside the fill now; it stays where the pattern puts it.", .{ doc.state.model.tileConst(inst.tile).designator, doc.state.model.nameOf(g) }) catch continue;
            list.append(a, .{ .kind = .grid_point_gone, .key = problemKey(.grid_point_gone, &.{ @backingInt(inst.tile), inst.col, inst.row }, ""), .level = .warning, .text = text, .tile = inst.tile, .parent = x.parent, .grid = x.grid, .sketch = doc.state.model.sketchIndex(g.sketch), .areas = areas.items }) catch {};
        }
    }
    // Constraints on bind points a macro object's counts took away.
    for (doc.state.model.sketches.items, 0..) |*item, k| {
        const sk = &item.sketch;
        var lost: std.ArrayList(skl.ConstraintId) = .empty;
        skl.composite.abandoned(sk, a, &lost) catch continue;
        for (lost.items) |ci| {
            const c = sk.constraints.items[ci];
            var rb: [4]skl.Ref = undefined;
            var grid: ?skl.GeomId = null;
            for (skl.refs(c, &rb)) |r| switch (r) {
                .point => |pr| if (pr.role == .node) {
                    grid = pr.geom;
                },
                .geom => {},
            };
            const g = grid orelse continue;
            const obj = skl.composite.objectOf(sk, g);
            // Where it shows: the grid, in every view of the sketch.
            var areas: std.ArrayList(ProblemArea) = .empty;
            var segs: std.ArrayList(geom.Segment) = .empty;
            sk.appendSegments(a, sk.geometry.items[g], &segs) catch {};
            var gb: geom.Box = .empty;
            for (segs.items) |sg| gb = gb.join(sg.bounds());
            if (!gb.isEmpty()) for (doc.state.model.spaces.items, 0..) |sp, si| for (sp.sketch_views.items) |v| {
                if (doc.state.model.sketchIndex(v.sketch) != k) continue;
                areas.append(a, .{ .parent = .{ .space = si }, .box = sheet_view.onSheet(.{ .space = si }, .{ .x0 = gb.x0 + doc.state.model.posOf(v).x, .y0 = gb.y0 + doc.state.model.posOf(v).y, .x1 = gb.x1 + doc.state.model.posOf(v).x, .y1 = gb.y1 + doc.state.model.posOf(v).y }) }) catch {};
            };
            const nc = skl.composite.countNeeded(sk, c, "columns");
            const nr = skl.composite.countNeeded(sk, c, "rings");
            var wb: [64]u8 = undefined;
            const want = if (nc != null and nr != null)
                std.fmt.bufPrint(&wb, "{d} columns and {d} rings", .{ nc.?, nr.? }) catch ""
            else if (nc) |n| std.fmt.bufPrint(&wb, "{d} columns", .{n}) catch "" else if (nr) |n| std.fmt.bufPrint(&wb, "{d} rings", .{n}) catch "" else "more";
            const text = std.fmt.allocPrint(a, "Sketch “{s}”: a {s} constraint is on a bind point its polar grid no longer has (it needs {s}): kept, holding nothing.", .{ doc.state.model.nameOf(item), @tagName(c.kind), want }) catch continue;
            list.append(a, .{ .kind = .bind_point_gone, .key = problemKey(.bind_point_gone, &.{ k, ci }, ""), .level = .warning, .text = text, .sketch = k, .constraint = ci, .object = obj, .need_columns = nc, .need_rings = nr, .areas = areas.items }) catch {};
        }
    }
    // Constraints a transform leaves without meaning (a radius across a
    // skew): flagged, not applied.
    for (doc.state.model.sketches.items, 0..) |*item, k| {
        const sk = &item.sketch;
        if (!sk.groups.transformed) continue;
        const st = sk.store();
        for (sk.constraints.items, 0..) |c, ci| {
            if (!c.driving) continue;
            var l: skl.geometry.Local = .{ .s = st };
            l.setFrame(c) catch {
                var rb: [4]skl.Ref = undefined;
                var obj: ?u32 = null;
                for (skl.refs(c, &rb)) |r| {
                    const g = switch (r) {
                        .geom => |g| g,
                        .point => |pr| pr.geom,
                    };
                    if (g < sk.geometry.items.len) {
                        var at = sk.geometry.items[g].group;
                        while (at != skl.group.none) : (at = sk.groups.parentOf(at)) {
                            const gg = sk.groups.get(at) catch break;
                            if (!gg.xf.isIdentity()) obj = at;
                        }
                    }
                }
                const text = std.fmt.allocPrint(a, "Sketch “{s}”: a {s} constraint is on an object that is skewed or scaled unevenly, where it has no meaning: kept, not applied.", .{ doc.state.model.nameOf(item), @tagName(c.kind) }) catch continue;
                list.append(a, .{ .kind = .skewed_constraint, .key = problemKey(.skewed_constraint, &.{ k, ci }, ""), .level = .warning, .text = text, .sketch = k, .constraint = @intCast(ci), .object = obj }) catch {};
            };
        }
    }
    // Plans' cutting operations with too few passes for the part.
    for (doc.state.model.plans.items) |plan| {
        const ws = manufacture.warnings(a, &doc.state.model, plan) catch continue;
        for (ws) |w| {
            if (w.kind != .few_passes) continue;
            const k = w.operation orelse continue;
            const have = plan.operations[k].passes;
            const text = std.fmt.allocPrint(a, "Plan “{s}”, operation {d} ({s}): {s} takes {d} passes to cut through; it has {d}.", .{ plan.name, k + 1, plan.operations[k].name, panelNameOf(w.panel), w.passes, have }) catch continue;
            list.append(a, .{ .kind = .few_passes, .key = problemKey(.few_passes, &.{ @backingInt(plan.id), k, @backingInt(w.panel), w.passes }, ""), .level = .warning, .text = text, .plan = plan.id, .operation = k, .need_passes = w.passes }) catch {};
        }
    }
    // Tiles' text too close to the fill under it (and the review log).
    lowContrastProblems(a, where, &list);
    // Panels whose manufacture reaches past their work area.
    workAreaProblems(a, &list);
    doc.problems = list.items;
    // Newly found: logged once (a missing font on the status line too, as
    // before); gone: forgotten, so it is logged again should it come back.
    var still: std.AutoHashMapUnmanaged(u64, void) = .empty;
    const now = nowSeconds();
    for (doc.problems) |*p| {
        still.put(std.heap.smp_allocator, p.key, {}) catch {};
        if (doc.problems_logged.contains(p.key)) continue;
        if (p.kind == .missing_font) {
            doc.state.status = p.text;
            logged_status = statusKey(p.text);
        }
        msg_log.postAbout(p.level, p.text, now, p.key);
    }
    doc.problems_logged.deinit(std.heap.smp_allocator);
    doc.problems_logged = still;
    if (problem_menu) |pm| if (problemByKey(pm.key) == null and !pm.gone) {
        problem_menu.?.gone = true;
    };
}

fn rgbKey(c: layout.colour.Color) u64 {
    return (@as(u64, c.r) << 16) | (@as(u64, c.g) << 8) | c.b;
}

/// Tiles' text too close in lightness to the fill under it: a problem
/// each, and the contrast review log's document entries.
fn lowContrastProblems(a: std.mem.Allocator, where: anytype, list: *std.ArrayList(Problem)) void {
    var found: std.ArrayList(contrast_review.Found) = .empty;
    for (where) |w| {
        const pk: u64 = switch (w.parent) {
            .space => |si| si,
            .panel => |pi| pi + (1 << 32),
        };
        const pname = switch (w.parent) {
            .space => |si| doc.state.model.nameOf(doc.state.model.spaces.items[si]),
            .panel => |pi| doc.state.model.nameOf(doc.state.model.panels.items[pi]),
        };
        for (w.placed.issues) |iss| {
            if (iss.kind != .low_contrast) continue;
            const t = iss.tile orelse continue;
            const cs = iss.colours orelse continue;
            var b0: [7]u8 = undefined;
            var b1: [7]u8 = undefined;
            const desig = doc.state.model.tileConst(t).designator;
            const side = if (iss.back) " (its back)" else "";
            const text = std.fmt.allocPrint(a, "Text of {s}{s} on “{s}” is hard to read: {s} on {s} has contrast Lc {d:.0}; text this size needs {d:.0}.", .{ desig, side, pname, cs[0].format(&b0), cs[1].format(&b1), @abs(iss.amount), iss.need }) catch continue;
            var areas: std.ArrayList(ProblemArea) = .empty;
            // A back face is not drawn where its front is: no area.
            if (!iss.back) if (iss.box) |bx| areas.append(a, .{ .parent = w.parent, .box = sheet_view.onSheet(w.parent, bx) }) catch {};
            list.append(a, .{ .kind = .low_contrast, .key = problemKey(.low_contrast, &.{ pk, @backingInt(t), iss.slot orelse 0, @intFromBool(iss.back), rgbKey(cs[0]), rgbKey(cs[1]) }, ""), .level = .warning, .text = text, .tile = t, .parent = w.parent, .areas = areas.items }) catch {};
            const at = std.fmt.allocPrint(a, "“{s}”: tile {s}{s}, track {d}", .{ pname, desig, if (iss.back) " back" else "", (iss.slot orelse 0) + 1 }) catch continue;
            found.append(a, .{ .where = at, .text = cs[0], .ground = cs[1], .px = iss.px }) catch {};
        }
    }
    contrast_review.setDocument(found.items, nowSeconds());
}

/// The problems' highlights over the canvas: each area washed and outlined
/// in the checks' warning colour, with a glow (DRC-style).
pub fn drawProblems(area: dvui.Rect.Physical) void {
    const px = dvui.windowNaturalScale();
    const hot = if (problem_menu) |pm| pm.key else 0;
    for (doc.problems) |p| for (p.areas) |ar| {
        if (!shownIn(ar.parent)) continue;
        const r = doc.state.view.rect(area, ar.box).outsetAll(2 * px);
        const c = colors.overflow;
        r.fill(.round(2 * px), .{ .color = .{ .color = c.opacity(if (p.key == hot) 0.22 else 0.10) } });
        glowRect(r, 2 * px, px, c);
        r.stroke(.round(2 * px), .{ .thickness = (if (p.key == hot) @as(f32, 2) else 1) * px, .color = .{ .color = c.opacity(0.85) } });
    };
}

/// The problem highlighted at `pt` (physical) on the canvas, if any.
pub fn problemAt(area: dvui.Rect.Physical, pt: dvui.Point.Physical) ?u64 {
    const px = dvui.windowNaturalScale();
    for (doc.problems) |p| for (p.areas) |ar| {
        if (!shownIn(ar.parent)) continue;
        if (doc.state.view.rect(area, ar.box).outsetAll(2 * px).contains(pt)) return p.key;
    };
    return null;
}

/// The fixes' pop-up: for which problem, from where (natural), and
/// whether the problem has gone since.
pub var problem_menu: ?struct { key: u64, from: dvui.Rect.Natural, gone: bool = false } = null;
pub var problem_menu_frame: i128 = 0;
var problem_menu_root: bool = false;

pub fn openProblemMenu(key: u64, p: dvui.Point.Physical) void {
    const ns = dvui.windowNaturalScale();
    problem_menu = .{ .key = key, .from = .{ .x = p.x / ns, .y = p.y / ns, .w = 1, .h = 1 } };
    problem_menu_frame = dvui.frameTimeNS();
    dvui.refresh(null, @src(), null);
}

fn problemMenuClosed(_: *anyopaque, _: dvui.MenuWidget.CloseReason) void {
    problem_menu = null;
}

/// The pop-up: what the problem is, then its fixes (or that it has gone).
fn problemMenu() void {
    const pm = problem_menu orelse return;
    const prev_root = dvui.MenuWidget.Root.set(.{ .ptr = @ptrCast(&problem_menu_root), .close = problemMenuClosed });
    defer _ = dvui.MenuWidget.Root.set(prev_root);
    var fm = menus.floatingMenu(@src(), .{ .from = pm.from, .style = .popup }, .{});
    defer fm.deinit();
    const saved_group = pushGroup("problem");
    defer popGroup(saved_group);
    const p = problemByKey(pm.key) orelse {
        dvui.labelNoFmt(@src(), "Fixed: this problem has gone.", .{}, .{ .padding = .{ .x = 8, .w = 8, .y = 4, .h = 4 } });
        return;
    };
    {
        var tl = dvui.textLayout(@src(), .{}, .{ .background = false, .max_size_content = .width(360), .padding = .{ .x = 8, .w = 8, .y = 4, .h = 4 } });
        defer tl.deinit();
        tl.addText(p.text, .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.75) } });
    }
    _ = dvui.separator(@src(), .{ .expand = .horizontal });
    for (fixes(p.kind), 0..) |f, i| {
        const tag = uniqueTag(std.fmt.allocPrint(dvui.currentWindow().arena(), "problem.fix.{d}", .{i}) catch "problem.fix.0");
        recordDrawn(tag, @intCast(i));
        var bw: dvui.ButtonWidget = undefined;
        bw.init(@src(), .{}, .{ .expand = .horizontal, .id_extra = i, .tag = tag, .margin = .all(1), .padding = .{ .x = 8, .w = 8, .y = 3, .h = 4 } });
        bw.processEvents();
        bw.drawBackground();
        dvui.labelNoFmt(@src(), f.label, .{}, .{ .padding = .all(0), .margin = .all(0) });
        if (bw.clicked()) pushButtonEvent(tag, @intCast(i));
        bw.drawFocus();
        bw.deinit();
    }
}

// Populating tracks --------------------------------------------------------
//
// A track is one flow: tiles, blanks, runs of text or equations, and hard
// breaks, poured in order through its rows or columns. With a region as
// the context, a click in its tracks puts the flow cursor between items.
// Things go in at the cursor from the insert palette, or by its keys:
// digits for tiles, the row below them for blanks, A for text or an
// equation (typed in the expression line), Enter for a hard break.
// Backspace removes the item before the cursor, Delete the one after;
// arrows move it along the flow, or to the next row or column.

const constrain = layout.constrain;
const ConstraintEnd = layout.model.ConstraintEnd;
const Feature = layout.model.Feature;

const strokefont = geom.strokefont;

const SkTool = @import("sketch/tools.zig").SkTool;

/// The use case whose steps show, while a part opened from it is shown.
var guide: ?usize = null;
/// Its steps ticked off.
var guide_done: [8]bool = @splat(false);
/// The part the guide was opened with: another part shown hides it.
var guide_part: usize = 0;
fn openUseCase(k: usize) void {
    const uc = use_cases.all[k];
    // The board game is a guide: its own project, its chapters' parts.
    if (uc.starter == .board_game) {
        startGuideChapter(0);
        return;
    }
    // A use case is a project template (the owner, 2026-12-05): a new
    // project named after it, its starter the first part in it.
    if (!createProject(uc.title)) return;
    switch (uc.starter) {
        .front_panel => leave(.{ .example = "examples/eurorack.gnf" }),
        .game_tiles => leave(.{ .example = "examples/hex-tiles.gnf" }),
        .keypad => leave(.{ .example = "examples/hp15c.gnf" }),
        .dial => {
            createCanvas(.mm);
            samples.sample_dial = true;
            samples.keep_part_after_samples = true;
        },
        .nameplate => {
            createCanvas(.mm);
            samples.sample_nameplate = true;
            samples.keep_part_after_samples = true;
        },
        .board_game => {},
    }
    if (canvas_prompt) return;
    guide = k;
    guide_done = @splat(false);
    guide_part = doc.cur_part;
}

/// The use-case cards, three to a row, in the start screen's middle.
fn useCaseCards(width: f32) void {
    dvui.labelNoFmt(@src(), i18n.text("Each starts a new project, ready to change, with the next steps beside it."), .{}, .{ .gravity_x = 0.5, .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = dvui.themeGet().color(.window, .text).opacity(0.65) }, .margin = .{ .h = 10 } });
    const gap: f32 = 14;
    const per_row: usize = if (width >= 3 * 200 + 2 * gap) 3 else 2;
    const card_w = @min(260, (width - gap * @as(f32, @floatFromInt(per_row - 1))) / @as(f32, @floatFromInt(per_row)));
    var chosen: ?usize = null;
    var k: usize = 0;
    var row_n: usize = 0;
    while (k < use_cases.all.len) : (row_n += 1) {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = row_n, .gravity_x = 0.5, .margin = .{ .h = gap } });
        defer row.deinit();
        var j: usize = 0;
        while (j < per_row and k < use_cases.all.len) : ({
            j += 1;
            k += 1;
        }) {
            if (useCaseCard(k, card_w, if (j > 0) gap else 0)) chosen = k;
        }
    }
    if (chosen) |c| openUseCase(c);
}

/// One card: the picture, the title, its line and what makes it. Whether
/// it was chosen.
fn useCaseCard(k: usize, w: f32, left: f32) bool {
    const uc = use_cases.all[k];
    const ink = dvui.themeGet().color(.window, .text);
    var bw: dvui.ButtonWidget = undefined;
    bw.init(@src(), .{}, .{
        .id_extra = k,
        .min_size_content = .{ .w = w, .h = 10 },
        .max_size_content = .{ .w = w, .h = dvui.max_float_safe },
        .margin = .{ .x = left },
        .padding = .all(0),
        .corners = .all(10),
        .border = .all(1),
        .background = true,
        .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) },
        .color_border = .{ .color = ink.opacity(0.14) },
        .label = .{ .text = uc.title },
    });
    bw.processEvents();
    bw.drawBackground();
    {
        var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal });
        defer col.deinit();
        const ph = w * 0.56;
        _ = dvui.image(@src(), .{ .source = .{ .imageFile = .{ .bytes = uc.picture, .name = uc.picture_name } }, .shrink = .ratio }, .{ .gravity_x = 0.5, .min_size_content = .{ .w = w, .h = ph }, .max_size_content = .{ .w = w, .h = ph } });
        var text = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .padding = .{ .x = 12, .w = 12, .y = 8, .h = 10 } });
        defer text.deinit();
        dvui.labelNoFmt(@src(), i18n.text(uc.title), .{}, .{ .font = dvui.Font.theme(.heading).larger(-1), .padding = .{} });
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .padding = .{ .y = 3, .h = 4 } });
        tl.addText(i18n.text(uc.line), .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = ink.opacity(0.8) } });
        tl.deinit();
        dvui.labelNoFmt(@src(), i18n.text(uc.made), .{}, .{ .font = dvui.Font.theme(.body).larger(-3), .padding = .{}, .color_text = .{ .color = colors.accent } });
    }
    const clicked = bw.clicked();
    bw.drawFocus();
    bw.deinit();
    return clicked;
}

/// The chosen use case's next steps, in a card at the view's lower left:
/// each a box to tick, and a × that puts it away.
fn useCaseGuide() void {
    const k = guide orelse return;
    if (canvas_prompt or doc.cur_part != guide_part) return;
    const uc = use_cases.all[k];
    const w: f32 = 330;
    const S = struct {
        var r: dvui.Rect = .{};
    };
    // Kept at the view's lower left, above the expression bar, its
    // height as last drawn.
    S.r.x = region_rect.x + 16;
    S.r.y = @max(region_rect.y, region_rect.y + region_rect.h - S.r.h - 72);
    var fw = dvui.floatingWindow(@src(), .{ .rect = &S.r, .resize = .none }, overlayOptions(31).override(.{ .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) }, .min_size_content = .{ .w = w, .h = 10 }, .max_size_content = .{ .w = w, .h = 600 }, .padding = .all(12) }));
    defer fw.deinit();
    const ink = dvui.themeGet().color(.window, .text);
    {
        var head = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .h = 6 } });
        defer head.deinit();
        var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal });
        dvui.labelNoFmt(@src(), i18n.text("Next steps"), .{}, .{ .font = dvui.Font.theme(.body).larger(-3), .padding = .{}, .color_text = .{ .color = colors.accent } });
        dvui.labelNoFmt(@src(), i18n.text(uc.title), .{}, .{ .font = dvui.Font.theme(.heading).larger(-1), .padding = .{} });
        col.deinit();
        if (dvui.button(@src(), "\u{00d7}", .{}, .{ .gravity_y = 0, .padding = .{ .x = 7, .w = 7, .y = 1, .h = 3 }, .corners = .all(6), .background = false, .border = .{}, .color_text = .{ .color = ink.opacity(0.6) } })) guide = null;
    }
    for (uc.steps, 0..) |s, i| {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = i, .expand = .horizontal, .margin = .{ .y = 3 } });
        defer row.deinit();
        _ = dvui.checkbox(@src(), &guide_done[i], null, .{ .gravity_y = 0, .padding = .{ .x = 0, .w = 4, .y = 2 } });
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .padding = .{ .y = 1 } });
        var nb: [8]u8 = undefined;
        tl.addText(std.fmt.bufPrint(&nb, "{d}. ", .{i + 1}) catch "", .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = ink.opacity(0.55) } });
        tl.addText(i18n.text(s), .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = ink.opacity(if (guide_done[i]) 0.45 else 0.95) } });
        tl.deinit();
    }
}

/// The nameplate use case's starter: a 100 × 32 mm plate with two 4 mm
/// screw holes, a border inked 4 mm in, and a name centred on it in an
/// 8 mm capital height; made as a 3 mm plate, the border and name
/// engraved. The cursor is left at the name's end, so typing goes on it.
fn loadNameplateStarter() void {
    const m = &doc.state.model;
    const index = act(.addShapeSketch, .{layout.model.ShapeSketch.rectangle}) catch return;
    m.sketches.items[index].shape = null;
    m.nameItem(&m.sketches.items[index], "Nameplate") catch {};
    const W: f64 = 100;
    const H: f64 = 32;
    _ = act(.editSketch, .{ index, layout.model.SketchEdit{ .param = .{ .name = "w", .expr = "100" } } }) catch {};
    _ = act(.editSketch, .{ index, layout.model.SketchEdit{ .param = .{ .name = "h", .expr = "32" } } }) catch {};
    // Screw holes, 4 mm, 6 mm in from the ends.
    for ([_]f64{ -W / 2 + 6, W / 2 - 6 }) |x| {
        if (act(.editSketch, .{ index, layout.model.SketchEdit{ .circle = .{ .c = .{ .x = x, .y = 0 }, .r = 2 } } }) catch null) |g|
            _ = act(.setFill, .{ index, @as([]const u32, &.{g}), true, true }) catch {};
    }
    // The border: a round-rect 3 mm in, inside the holes' line it rings.
    if (act(.editSketch, .{ index, layout.model.SketchEdit{ .round_rect = .{ .variant = .corners, .b = .{ .x0 = -W / 2 + 11, .y0 = -H / 2 + 3, .x1 = W / 2 - 11, .y1 = H / 2 - 3 }, .r = 2.5 } } }) catch null) |first| {
        const sk = &m.sketches.items[index].sketch;
        if (skl.composite.objectOf(sk, first)) |obj| {
            if (sk.groups.get(obj)) |grp| {
                var gs: [8]u32 = undefined;
                var n: usize = 0;
                for (grp.geometry.items) |g| {
                    if (n == gs.len) break;
                    if (sk.geometry.items[g].kind == .point) continue;
                    gs[n] = g;
                    n += 1;
                }
                for (gs[0..n]) |g| _ = act(.setInk, .{ index, g, true }) catch {};
            } else |_| {}
        }
    }
    const pi_panel = act(.insertSketchPanel, .{ doc.shown_space, index, geom.Point{ .x = W / 2, .y = H / 2 } }) catch return;
    _ = act(.renamePanel, .{ pi_panel, @as([]const u8, "Nameplate") }) catch {};
    const cap: f64 = 8;
    const style = act(.addStyle, .{ "Name", layout.model.StyleSize{ .cap_height = cap } }) catch return;
    const P = layout.model.Parent{ .panel = pi_panel };
    const tw: f64 = 70;
    const pitch = cap * 1.9;
    const base = H / 2 - cap / 2;
    const r = act(.addTracks, .{ P, .{ .name = "Name", .origin = .{ .x = W / 2 - tw / 2, .y = base + cap * 1.35 }, .style = style, .count = 1, .length = tw / pitch, .pitch = pitch } }) catch return;
    _ = act(.setTrackFlow, .{ P, r, layout.model.Align.centre, @as(f64, 0), @as(f64, 0) }) catch {};
    _ = act(.insertRun, .{ P, r, @as(usize, 0), layout.model.Run{ .style = style, .content = "YOUR NAME" } }) catch {};
    _ = act(.setPanelFab, .{ pi_panel, layout.model.Fab{ .thickness = 3, .layers = &.{
        .{ .name = "Plate", .source = .edge, .surface = .base_bottom, .dir = .up, .depth = 3, .op = .{ .add = .{ .name = "brass", .color = .hex("#c8a24a") } } },
        .{ .name = "Holes", .source = .cutouts, .op = .subtract },
        .{ .name = "Border", .source = .{ .ink = "" }, .depth = 0.3, .op = .subtract },
        .{ .name = "Name", .source = .{ .text = "" }, .depth = 0.3, .op = .subtract },
    } } }) catch {};
    doc.hist.snapshot(m) catch {};
    doc.state.context = .{ .panel = pi_panel };
    doc.state.view.fit = m.panels.items[pi_panel].box(doc.state.model.posOf(m.panels.items[pi_panel]));
}

// The Guide pane (plan 11) ------------------------------------------------
//
// A guide (guide.zig) is followed in one project: each chapter makes a
// part of its own from a starter, its file named by the chapter's key.
// The pane is docked at the views' right, beside the right edge's strip,
// so it never covers the work. Its steps are ticked from the document
// (`guideCheck`) where Graven can see them done; the rest by hand, those
// ticks saved in the project file. "Show me" pulses the element a step
// names where it is drawn, or says where to find it.

/// The Guide pane is shown.
pub var guide_open = false;
/// The chapter shown when the part shown is none of the guide's.
var guide_chapter: usize = 0;
/// A chapter whose starter the samples' step makes this frame.
var guide_starter: ?usize = null;
/// Set while a guide's starter is made: the loaders leave out what the
/// chapter teaches (its plan, its folds).
pub var starter_unfinished = false;
/// The element "Show me" pulses, and since when.
var guide_pulse: ?[]const u8 = null;
var guide_pulse_at: i128 = 0;
const guide_width: f32 = 330;

fn activeGuide() *const guides.Guide {
    if (project_open) if (guides.byKey(project.guide)) |g| return g;
    return &guides.board_game;
}

/// The Guide pane opened (with no part open, the guide's project made and
/// its first chapter started) or put away.
fn toggleGuide() void {
    if (guide_open) {
        guide_open = false;
        return;
    }
    guide_open = true;
    if (doc.open_parts.items.len == 0 and !project_open) {
        startGuideChapter(0);
        return;
    }
    adoptGuide();
    if (guideChapterShown()) |ci| guide_chapter = ci;
}

/// The project follows the guide from now on (saved in its file).
fn adoptGuide() void {
    if (!project_open or project.guide.len > 0) return;
    project.guide = project.own(activeGuide().key) catch return;
    _ = writeProjectFile();
}

/// The file stem of open part `j`.
pub fn partStem(j: usize) ?[]const u8 {
    const f = (if (j == doc.cur_part) doc.file_path else doc.open_parts.items[j].parked.file_path) orelse return null;
    return std.fs.path.stem(f);
}

/// The open part chapter `ci` made, if any.
fn guidePartOpen(ci: usize) ?usize {
    const key = activeGuide().chapters[ci].key;
    for (doc.open_parts.items, 0..) |_, j| if (partStem(j)) |s| if (std.mem.eql(u8, s, key)) return j;
    return null;
}

/// The project's listed part chapter `ci` made, if any.
fn guidePartListed(ci: usize) ?usize {
    if (!project_open) return null;
    const key = activeGuide().chapters[ci].key;
    for (project.parts.items, 0..) |pt, k| if (std.mem.eql(u8, std.fs.path.stem(pt.file), key)) return k;
    return null;
}

/// The chapter whose part is shown, if it is one of the guide's.
fn guideChapterShown() ?usize {
    if (canvas_prompt or doc.open_parts.items.len == 0) return null;
    const s = partStem(doc.cur_part) orelse return null;
    for (activeGuide().chapters, 0..) |c, i| if (std.mem.eql(u8, c.key, s)) return i;
    return null;
}

/// Chapter `ci` shown: its part brought forward, opened from the project,
/// or made from its starter (the guide's project made first when there is
/// none).
fn startGuideChapter(ci: usize) void {
    const g = activeGuide();
    if (ci >= g.chapters.len) return;
    guide_chapter = ci;
    guide_open = true;
    if (doc.open_parts.items.len == 0 and !project_open) {
        if (!createProject(g.project)) return;
    }
    adoptGuide();
    if (guidePartOpen(ci)) |j| {
        activatePart(doc.open_parts.items[j].id);
        return;
    }
    if (guidePartListed(ci)) |k| if (project_dir) |dir| {
        const p = std.fs.path.join(dvui.currentWindow().arena(), &.{ dir, project.parts.items[k].file }) catch return;
        openDocument(p);
        return;
    };
    // The board's lots name the deeds' rows: the deeds' part made first
    // when the project has none, then the board's.
    if (g.chapters[ci].starter == .board) if (guideChapterOf(.deeds)) |di| if (guidePartOpen(di) == null and guidePartListed(di) == null) {
        guide_after = ci;
        createCanvas(.mm);
        if (canvas_prompt) return;
        guide_starter = di;
        return;
    };
    createCanvas(.mm);
    if (canvas_prompt) return;
    guide_starter = ci;
}

/// A chapter to start once the part being made is kept (the board's,
/// after the deeds' it needs).
var guide_after: ?usize = null;

fn guideChapterOf(st: guides.Starter) ?usize {
    for (activeGuide().chapters, 0..) |c, i| if (c.starter == st) return i;
    return null;
}

/// The samples' step: chapter `ci`'s starter made in the new part, kept in
/// the project as `<chapter key>.gnf`, its making not undoable.
fn makeGuideStarter(ci: usize) void {
    const c = activeGuide().chapters[ci];
    starter_unfinished = true;
    defer starter_unfinished = false;
    switch (c.starter) {
        .board => samples.loadBoardSample(),
        .money => samples.loadMoneySample(),
        .cards => samples.loadDeckSample(),
        .deeds => samples.loadDeedsSample(),
        .pieces => samples.loadPiecesSample(),
        .rulebook => samples.loadRulebookSample(),
    }
    doc.hist.reset(&doc.state.model) catch {};
    keepPartInProject(c.key);
    if (guide_after) |n| {
        guide_after = null;
        startGuideChapter(n);
    }
}

/// Whether the document shows step check `c` done; null: no check.
fn guideCheck(c: guides.Check) ?bool {
    const m = &doc.state.model;
    const Plans = struct {
        fn any(mm: *const layout.Model, comptime f: fn (manufacture.Operation) bool) bool {
            for (mm.plans.items) |p| for (p.operations) |op| if (f(op)) return true;
            return false;
        }
    };
    return switch (c) {
        .none => null,
        .folds => for (m.panels.items) |p| {
            if (p.folds.len > 0) break true;
        } else false,
        .tiles_a_panel => Plans.any(m, struct {
            fn f(op: manufacture.Operation) bool {
                return if (op.impose) |imp| imp.panels.len > 0 else false;
            }
        }.f),
        .lays_out_pieces => Plans.any(m, struct {
            fn f(op: manufacture.Operation) bool {
                return if (op.impose) |imp| imp.sheets.len > 0 else false;
            }
        }.f),
        .bed => Plans.any(m, struct {
            fn f(op: manufacture.Operation) bool {
                return op.bed != null;
            }
        }.f),
        .booklet => Plans.any(m, struct {
            fn f(op: manufacture.Operation) bool {
                return if (op.impose) |imp| imp.article != .none else false;
            }
        }.f),
        .back_face => for (m.prototypes.items) |p| {
            if (p.back != .none) break true;
        } else false,
        .sheet_rows => |s| for (m.sheets.items) |sh| {
            if (sh.build != null and std.mem.startsWith(u8, sh.name, s.sheet) and sh.dataRows().len >= s.at_least) break true;
        } else false,
        .pages => |n| for (m.articles.items) |ar| {
            if (ar.pages >= n) break true;
        } else false,
        .filled_track => |name| filledTrack(name),
    };
}

/// The panel named `name`, by index.
fn panelByName(name: []const u8) ?usize {
    for (doc.state.model.panels.items, 0..) |p, k| if (std.mem.eql(u8, doc.state.model.nameOf(p), name)) return k;
    return null;
}

/// The newest open track (not a closed track's ring) on panel `pi`.
fn newestOpenTrack(pi: usize) ?usize {
    const rs = doc.state.model.regionsIn(.{ .panel = pi });
    var k = rs.len;
    while (k > 0) {
        k -= 1;
        if (rs[k].ring == null) return k;
    }
    return null;
}

/// Whether the panel so named has an open track holding content that
/// fits (nothing runs over).
fn filledTrack(name: []const u8) bool {
    const pi = panelByName(name) orelse return false;
    const p: Parent = .{ .panel = pi };
    const rs = doc.state.model.regionsIn(p);
    const placed = placedOf(p);
    for (rs, 0..) |r, k| {
        if (r.ring != null or doc.state.model.flowItems(p, k).len == 0) continue;
        const over = if (placed) |pl| for (pl.issues) |i| {
            if (i.region == k and (i.kind == .row_overflow or i.kind == .label_overflow)) break true;
        } else false else false;
        if (!over) return true;
    }
    return false;
}

// Guided motions (plan 13) ---------------------------------------------------

/// Beats run (the Guide pane's switch).
var guide_motions = true;
/// The step whose beats are latched (chapter, step), and which are.
var guide_latch_for: [2]usize = .{ std.math.maxInt(usize), 0 };
var guide_latched: u32 = 0;
/// The current beat's callout anchor this frame (window pixels), and its
/// words, for the overlay drawn last.
var guide_anchor: ?dvui.Rect.Physical = null;
var guide_say: []const u8 = "";

/// The step whose beats run now: the shown chapter's first step with
/// beats not done.
fn guideCurrent() ?struct { ci: usize, si: usize, step: guides.Step } {
    if (!guide_open or !guide_motions) return null;
    const ci = guideChapterShown() orelse return null;
    const c = activeGuide().chapters[ci];
    var tb: [64]u8 = undefined;
    for (c.steps, 0..) |s, si| {
        const done = guideCheck(s.check) orelse (project_open and project.ticked(guides.tickKey(&tb, c.key, si)));
        // Steps that are only read (no beats) do not hold the motions up.
        if (done or s.beats.len == 0) continue;
        if (guide_latch_for[0] != ci or guide_latch_for[1] != si) {
            guide_latch_for = .{ ci, si };
            guide_latched = 0;
        }
        return .{ .ci = ci, .si = si, .step = s };
    }
    return null;
}

/// Whether beat `b` is seen done in the document or the selection now.
fn beatSeen(b: guides.Beat) bool {
    return switch (b.what) {
        .press => false,
        .pick => |name| switch (doc.state.context) {
            .panel => |pi| pi < doc.state.model.panels.items.len and std.mem.eql(u8, doc.state.model.nameOf(doc.state.model.panels.items[pi]), name),
            else => false,
        },
        .draw => |d| if (panelByName(d.panel)) |pi| newestOpenTrack(pi) != null else false,
        .fill => |f| filledTrack(f.panel),
    };
}

/// The current step's beat to do now (latching what is seen done; one done
/// ahead latches those before it), or null when all are done.
fn currentBeat(s: guides.Step) ?usize {
    var last: ?usize = null;
    for (s.beats, 0..) |b, k| {
        if (guide_latched & (@as(u32, 1) << @intCast(k)) != 0 or beatSeen(b)) last = k;
    }
    if (last) |l| guide_latched |= (@as(u32, 2) << @intCast(l)) - 1;
    const next = if (last) |l| l + 1 else 0;
    return if (next < s.beats.len) next else null;
}

/// An action ran (by key, click or menu): the current press beat naming
/// it is done.
fn guideHeard(name: []const u8) void {
    const cur = guideCurrent() orelse return;
    const bi = currentBeat(cur.step) orelse return;
    switch (cur.step.beats[bi].what) {
        .press => |p| {
            var hit = std.mem.eql(u8, p.element, name);
            for (p.alts) |a| hit = hit or std.mem.eql(u8, a, name);
            if (hit) guide_latched |= @as(u32, 1) << @intCast(bi);
        },
        else => {},
    }
}

/// The current fill beat's ghost, when its track is `p`, `region` and is
/// empty.
fn ghostFor(p: Parent, region: usize) ?[]const u8 {
    const cur = guideCurrent() orelse return null;
    const bi = currentBeat(cur.step) orelse return null;
    const f = switch (cur.step.beats[bi].what) {
        .fill => |f| f,
        else => return null,
    };
    const pi = panelByName(f.panel) orelse return null;
    if (p != .panel or p.panel != pi or newestOpenTrack(pi) != region) return null;
    if (doc.state.model.flowItems(p, region).len != 0) return null;
    return f.ghost;
}

/// Tab in an empty ghosted track: the ghost becomes its content (one undo
/// step; the owner, 2026-12-07).
pub fn guideAcceptGhost(c: flow_view.TrackCursor) bool {
    const text = ghostFor(c.parent, c.region) orelse return false;
    const r = doc.state.model.regionsIn(c.parent)[c.region];
    const style = r.style orelse (labelStyle() catch return false);
    _ = act(.insertRun, .{ c.parent, c.region, @as(usize, 0), layout.model.Run{ .style = style, .content = text } }) catch return false;
    doc.track_cursor.?.index = 0;
    doc.track_cursor.?.offset = @intCast(text.len);
    return true;
}

/// The current beat drawn in the canvas of space `space` (a pick's panel
/// outlined, a draw's zones, a fill's ghost), its callout's anchor kept for
/// the overlay.
pub fn guideSpaceDraw(area: dvui.Rect.Physical, space: usize) void {
    const cur = guideCurrent() orelse return;
    const bi = currentBeat(cur.step) orelse return;
    const b = cur.step.beats[bi];
    const ns = dvui.windowNaturalScale();
    const ar = dvui.currentWindow().arena();
    const panel_name = switch (b.what) {
        .pick => |n| n,
        .draw => |d| d.panel,
        .fill => |f| f.panel,
        .press => return,
    };
    const pi = panelByName(panel_name) orelse return;
    const pn = doc.state.model.panels.items[pi];
    if (doc.state.model.spaceIndex(pn.space) != space) return;
    const o = doc.state.model.posOf(pn);
    const phase: f32 = @floatCast(@as(f64, @floatFromInt(@mod(dvui.frameTimeNS(), 2 * std.time.ns_per_s))) / @as(f64, std.time.ns_per_s));
    const beat_pulse = 0.65 + 0.35 * @sin(phase * std.math.pi);
    dvui.refresh(null, @src(), null);
    switch (b.what) {
        .press => {},
        .pick => {
            const lo = doc.state.view.toPx(area, .{ .x = o.x, .y = o.y });
            const hi = doc.state.view.toPx(area, .{ .x = o.x + pn.w, .y = o.y + pn.h });
            const r: dvui.Rect.Physical = .{ .x = @min(lo.x, hi.x), .y = @min(lo.y, hi.y), .w = @abs(hi.x - lo.x), .h = @abs(hi.y - lo.y) };
            r.outsetAll(6 * ns).stroke(.all(8 * ns), .{ .thickness = 3 * ns, .color = .{ .color = colors.accent.opacity(beat_pulse) } });
            guide_anchor = .{ .x = r.x, .y = r.y, .w = r.w, .h = 0 };
        },
        .draw => |d| {
            const p0 = doc.state.view.toPx(area, .{ .x = o.x + d.from[0], .y = o.y + d.from[1] });
            const p1 = doc.state.view.toPx(area, .{ .x = o.x + d.to[0], .y = o.y + d.to[1] });
            construction_style.line(&.{ p0, p1 }, colors.accent.opacity(0.8), 1.5 * ns);
            const rad = 16 * ns;
            for ([_]dvui.Point.Physical{ p0, p1 }, 0..) |p, k| {
                const zone: dvui.Rect.Physical = .{ .x = p.x - rad, .y = p.y - rad, .w = 2 * rad, .h = 2 * rad };
                zone.fill(.all(rad), .{ .color = .{ .color = colors.accent.opacity(0.16 * beat_pulse) } });
                zone.stroke(.all(rad), .{ .thickness = 2 * ns, .color = .{ .color = colors.accent.opacity(beat_pulse) } });
                const num = if (k == 0) "1" else "2";
                const f = dvui.Font.theme(.heading);
                const sz = f.textSize(num);
                const tr: dvui.Rect.Physical = .{ .x = p.x - sz.w * ns / 2, .y = p.y - sz.h * ns / 2, .w = sz.w * ns, .h = sz.h * ns };
                dvui.renderText(.{ .font = f, .text = num, .rs = .{ .r = tr, .s = ns }, .color = colors.accent }) catch {};
            }
            guide_anchor = .{ .x = p0.x - rad, .y = p0.y - rad - 4 * ns, .w = 2 * rad, .h = 0 };
        },
        .fill => |f| {
            const ri = newestOpenTrack(pi) orelse return;
            const pts = canvas_tracks.trackOutline(.{ .panel = pi }, ri);
            if (pts.len == 0) return;
            var bx = geom.Box.empty;
            for (pts) |q| bx = bx.join(.{ .x0 = q.x, .y0 = q.y, .x1 = q.x, .y1 = q.y });
            const lo = doc.state.view.toPx(area, .{ .x = bx.x0, .y = bx.y0 });
            const hi = doc.state.view.toPx(area, .{ .x = bx.x1, .y = bx.y1 });
            const r: dvui.Rect.Physical = .{ .x = @min(lo.x, hi.x), .y = @min(lo.y, hi.y), .w = @abs(hi.x - lo.x), .h = @abs(hi.y - lo.y) };
            guide_anchor = .{ .x = r.x, .y = r.y, .w = r.w, .h = 0 };
            if (ghostFor(.{ .panel = pi }, ri) == null) return;
            // The ghost: the expected words, faint, about the track's cap
            // height, placed as its alignment places text.
            const base = dvui.Font.theme(.body);
            const want_h = r.h * 0.62;
            const unit = base.textSize(f.ghost);
            const scale = want_h / @max(unit.h, 1);
            const tw = unit.w * scale;
            const al = doc.state.model.regionsIn(.{ .panel = pi })[ri].alignment;
            const x = switch (al) {
                .centre => r.x + (r.w - tw) / 2,
                .end => r.x + r.w - tw,
                else => r.x,
            };
            const tr: dvui.Rect.Physical = .{ .x = x, .y = r.y + (r.h - want_h) / 2, .w = tw, .h = want_h };
            dvui.renderText(.{ .font = base, .text = f.ghost, .rs = .{ .r = tr, .s = scale }, .color = dvui.themeGet().color(.window, .text).opacity(0.28) }) catch {};
        },
    }
    _ = ar;
}

/// The current beat's interface target lit (a press: its key or element,
/// steady with a slow pulse) and its callout, over everything, taking no
/// events. Drawn last in the frame.
fn guideBeatDraw() void {
    defer guide_anchor = null;
    const cur = guideCurrent() orelse return;
    const bi = currentBeat(cur.step) orelse return;
    const b = cur.step.beats[bi];
    const ns = dvui.windowNaturalScale();
    var anchor = guide_anchor;
    const id = dvui.parentGet().extendId(@src(), 0);
    const prev = dvui.subwindowCurrentSet(id, null);
    defer _ = dvui.subwindowCurrentSet(prev.id, prev.rect);
    dvui.subwindowAdd(id, .cast(dvui.windowRect()), dvui.windowRectPixels(), false, null, false);
    const clip = dvui.clipGet();
    defer dvui.clipSet(clip);
    dvui.clipSet(dvui.windowRectPixels());
    const phase: f32 = @floatCast(@as(f64, @floatFromInt(@mod(dvui.frameTimeNS(), 2 * std.time.ns_per_s))) / @as(f64, std.time.ns_per_s));
    const beat_pulse = 0.65 + 0.35 * @sin(phase * std.math.pi);
    switch (b.what) {
        .press => |p| {
            var d = guideFindTag(p.element);
            for (p.alts) |a| {
                if (d != null) break;
                d = guideFindTag(a);
            }
            if (d) |t| {
                t.rect.outsetAll(3 * ns).stroke(.all(7 * ns), .{ .thickness = 3 * ns, .color = .{ .color = colors.accent.opacity(beat_pulse) } });
                anchor = .{ .x = t.rect.x, .y = t.rect.y + t.rect.h + 6 * ns, .w = t.rect.w, .h = 0 };
            }
        },
        else => {},
    }
    dvui.refresh(null, @src(), null);
    const at = anchor orelse return;
    // The callout: a small card in the accent's tint under (or over) the
    // anchor, the beat's words with keys filled in.
    const text = guideText(dvui.currentWindow().arena(), i18n.text(b.say));
    const f = dvui.Font.theme(.body);
    const sz = f.textSize(text);
    const pad = 8 * ns;
    const w = sz.w * ns + 2 * pad;
    const h = sz.h * ns + 2 * pad;
    const win = dvui.windowRectPixels();
    var x = at.x + at.w / 2 - w / 2;
    x = std.math.clamp(x, win.x + 4 * ns, win.x + win.w - w - 4 * ns);
    // Over the anchor when it is a workspace's (its top edge), under a key.
    const over = b.what != .press;
    const y = if (over) at.y - h - 6 * ns else at.y;
    const r: dvui.Rect.Physical = .{ .x = x, .y = y, .w = w, .h = h };
    r.fill(.all(7 * ns), .{ .color = .{ .color = colors.accent } });
    dvui.renderText(.{ .font = f, .text = text, .rs = .{ .r = .{ .x = x + pad, .y = y + pad, .w = sz.w * ns, .h = sz.h * ns }, .s = ns }, .color = dvui.Color.white }) catch {};
}

/// A step's text, `{action:name}` shown as that action's key.
fn guideText(a: std.mem.Allocator, text: []const u8) []const u8 {
    var out: std.ArrayList(u8) = .empty;
    var rest = text;
    while (std.mem.indexOf(u8, rest, "{action:")) |i| {
        out.appendSlice(a, rest[0..i]) catch return text;
        const end = std.mem.indexOfScalarPos(u8, rest, i, '}') orelse break;
        const name = rest[i + 8 .. end];
        var kb: [48]u8 = undefined;
        const key: ?[]const u8 = if (keymap.R.actionByName(name)) |act_id| actionKeyText(&kb, act_id) else null;
        out.appendSlice(a, key orelse name) catch return text;
        rest = rest[end + 1 ..];
    }
    out.appendSlice(a, rest) catch return text;
    return out.items;
}

/// Action `act_id`'s key as shown: in the innermost active mode that
/// binds it, else the canvas's or the app's.
fn actionKeyText(kb: []u8, act_id: keymap.ActionId) ?[]const u8 {
    const st = keymap.stack();
    var k = st.len;
    while (k > 0) {
        k -= 1;
        if (keymap.shortcutPreferring(kb, st[k], act_id, 0, false)) |x| return x;
    }
    return keymap.shortcutPreferring(kb, kmode("canvas"), act_id, 0, false) orelse keymap.shortcutPreferring(kb, kmode("global"), act_id, 0, false);
}

// Extensions' reach into the editor (import module "graven_app",
// wasm_widgets.zig; plan "Tutorials as extensions", stage 1). Generic:
// ops and reads by name through layout.extapi, interface actions by name
// through the keymap's registry.

const app_host: wasm_widgets.App = .{
    .op = appOp,
    .read = appRead,
    .ops = appOps,
    .actions = appActions,
    .action = appAction,
    .events = appEvents,
};

fn appOp(name: []const u8, json: []const u8, key: u64, out: *std.Io.Writer) i32 {
    var arena = std.heap.ArenaAllocator.init(doc.state.gpa);
    defer arena.deinit();
    const before = Abandoned.now();
    const st = layout.extapi.op(&doc.hist, &doc.state.model, key, name, json, arena.allocator(), out);
    if (st == .ok) {
        before.dropNew();
        refreshProblems();
        dvui.refresh(null, @src(), null);
    }
    return @backingInt(st);
}

fn appRead(path: []const u8, out: *std.Io.Writer) i32 {
    return @backingInt(layout.extapi.read(&doc.state.model, path, out));
}

fn appOps(out: *std.Io.Writer) void {
    layout.extapi.listActions(out) catch {};
}

fn appActions(prefix: []const u8, out: *std.Io.Writer) void {
    var s: std.json.Stringify = .{ .writer = out };
    s.beginArray() catch return;
    for (0..keymap.R.action_count) |k| {
        const a: keymap.ActionId = @intCast(k);
        const name = keymap.R.actionName(a);
        if (!std.mem.startsWith(u8, name, prefix) or maturity.hidden(name)) continue;
        var kb: [48]u8 = undefined;
        s.beginObject() catch return;
        s.objectField("name") catch return;
        s.write(name) catch return;
        s.objectField("key") catch return;
        s.write(actionKeyText(&kb, a)) catch return;
        s.endObject() catch return;
    }
    s.endArray() catch {};
}

fn appAction(name: []const u8, arg: i32) bool {
    const a = keymap.R.actionByName(name) orelse return false;
    if (maturity.hidden(name)) return false;
    const inv: keymap.Invocation = .{ .action = a, .arg = arg };
    const n0 = ext_heard_n;
    var ran = runAction(inv);
    if (!ran) {
        // Heard once, from the route that runs it.
        if (ext_heard_n > n0) ext_heard_n -= 1;
        ran = runButtonAction(inv);
    }
    dvui.refresh(null, @src(), null);
    return ran;
}

/// The actions heard since extensions last asked (`appEvents`), by any
/// route: a key, a menu item, a button, a script. Names are the
/// registry's own (static).
pub var ext_heard: [64][]const u8 = undefined;
pub var ext_heard_n: usize = 0;

fn appEvents(out: *std.Io.Writer) void {
    var s: std.json.Stringify = .{ .writer = out };
    s.beginObject() catch return;
    s.objectField("revision") catch return;
    s.write(doc.state.model.revision) catch return;
    s.objectField("context") catch return;
    s.write(@tagName(doc.state.context)) catch return;
    s.objectField("heard") catch return;
    s.write(ext_heard[0..ext_heard_n]) catch return;
    s.endObject() catch {};
    ext_heard_n = 0;
}

/// The shown tag `pattern` names (`*`: any one number, 0 to 19).
fn guideFindTag(pattern: []const u8) ?dvui.TagData {
    const star = std.mem.indexOfScalar(u8, pattern, '*') orelse return shownTag(pattern);
    var buf: [128]u8 = undefined;
    for (0..20) |n| {
        const t = std.fmt.bufPrint(&buf, "{s}{d}{s}", .{ pattern[0..star], n, pattern[star + 1 ..] }) catch return null;
        if (shownTag(t)) |d| return d;
    }
    return null;
}

/// Tag `t` where it is shown: itself, or a second or later drawing of it
/// (`uniqueTag`'s `#2` …: the ribbon and Properties may both draw one).
fn shownTag(t: []const u8) ?dvui.TagData {
    if (dvui.tagGet(t)) |d| if (d.visible and d.rect.w > 0) return d;
    var buf: [136]u8 = undefined;
    for (2..5) |n| {
        const u = std.fmt.bufPrint(&buf, "{s}#{d}", .{ t, n }) catch return null;
        if (dvui.tagGet(u)) |d| if (d.visible and d.rect.w > 0) return d;
    }
    return null;
}

/// Show me: the element pulsed where it is drawn, or where to find it said.
fn guideShowMe(s: guides.Step) void {
    const e = s.element orelse return;
    // The right edge's panes hold most elements: brought in.
    if (props_pane.mode == .auto and !props_pane.pinned) applyTab(&props_pane, .toggle);
    guide_pulse = e;
    guide_pulse_at = dvui.frameTimeNS();
    if (guideFindTag(e) == null and s.where.len > 0) tell(s.where);
    dvui.refresh(null, @src(), null);
}

/// The pulse round the element shown, over everything, taking no events;
/// for three seconds.
fn guidePulseDraw() void {
    const pat = guide_pulse orelse return;
    const t = dvui.frameTimeNS() - guide_pulse_at;
    if (t > 3 * std.time.ns_per_s) {
        guide_pulse = null;
        return;
    }
    dvui.refresh(null, @src(), null);
    const d = guideFindTag(pat) orelse return;
    const id = dvui.parentGet().extendId(@src(), 0);
    const prev = dvui.subwindowCurrentSet(id, null);
    defer _ = dvui.subwindowCurrentSet(prev.id, prev.rect);
    dvui.subwindowAdd(id, .cast(dvui.windowRect()), dvui.windowRectPixels(), false, null, false);
    const clip = dvui.clipGet();
    defer dvui.clipSet(clip);
    dvui.clipSet(dvui.windowRectPixels());
    const ns = dvui.windowNaturalScale();
    const phase: f32 = @floatCast(@as(f64, @floatFromInt(t)) / @as(f64, std.time.ns_per_s));
    const a = 0.55 + 0.45 * @sin(phase * 2 * std.math.pi * 1.4);
    const grow = (4 + 3 * a) * ns;
    d.rect.outsetAll(grow).stroke(.all(7 * ns), .{ .thickness = 3 * ns, .color = .{ .color = colors.accent.opacity(a) } });
}

/// The Guide pane: the guide's chapters, the one shown open with its
/// steps.
fn guidePane(h: f32) void {
    if (!guide_open or canvas_prompt) return;
    const g = activeGuide();
    if (guideChapterShown()) |ci| guide_chapter = ci;
    const ink = dvui.themeGet().color(.window, .text);
    const ar = dvui.currentWindow().arena();
    var pane = dvui.box(@src(), .{ .dir = .vertical }, .{
        .min_size_content = .{ .w = guide_width, .h = h },
        .max_size_content = .{ .w = guide_width, .h = h },
        .expand = .vertical,
        .background = true,
        .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) },
        .border = .{ .x = 1 },
        .color_border = .{ .color = ink.opacity(0.12) },
    });
    defer pane.deinit();
    {
        var head = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .padding = .{ .x = 14, .w = 8, .y = 10, .h = 6 } });
        defer head.deinit();
        var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal });
        dvui.labelNoFmt(@src(), i18n.text("Guide"), .{}, .{ .font = dvui.Font.theme(.body).larger(-3), .padding = .{}, .color_text = .{ .color = colors.accent } });
        dvui.labelNoFmt(@src(), i18n.text(g.title), .{}, .{ .font = dvui.Font.theme(.heading), .padding = .{} });
        dvui.labelNoFmt(@src(), i18n.text(g.project), .{}, .{ .font = dvui.Font.theme(.body).larger(-2), .padding = .{}, .color_text = .{ .color = ink.opacity(0.6) } });
        col.deinit();
        if (dvui.button(@src(), "\u{00d7}", .{}, .{ .tag = "guide.close", .gravity_y = 0, .padding = .{ .x = 7, .w = 7, .y = 1, .h = 3 }, .corners = .all(6), .background = false, .border = .{}, .color_text = .{ .color = ink.opacity(0.6) } }) or pressedByScript("guide.close")) guide_open = false;
    }
    // Guided motions on or off (plan 13).
    if (dvui.checkbox(@src(), &guide_motions, i18n.text("Guided motions"), .{ .tag = "guide.motions", .margin = .{ .x = 14, .h = 4 }, .font = dvui.Font.theme(.body).larger(-2) }) or pressedByScript("guide.motions")) {
        if (pressedByScript("guide.motions")) guide_motions = !guide_motions;
    }
    var scroll = dvui.scrollArea(@src(), .{}, .{ .expand = .both, .background = false });
    defer scroll.deinit();
    var body = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .padding = .{ .x = 10, .w = 10, .h = 12 } });
    defer body.deinit();
    const shown = guideChapterShown();
    const beat_now = guideCurrent();
    for (g.chapters, 0..) |c, ci| {
        const open = ci == guide_chapter;
        const here = shown != null and shown.? == ci;
        // Its progress: checks seen in the document only while its part is
        // shown; hand ticks from the project.
        var done: usize = 0;
        var known = true;
        var tb: [64]u8 = undefined;
        for (c.steps, 0..) |s, si| {
            if (s.check == .none) {
                if (project_open and project.ticked(guides.tickKey(&tb, c.key, si))) done += 1;
            } else if (here) {
                if (guideCheck(s.check) orelse false) done += 1;
            } else known = false;
        }
        var cb: [64]u8 = undefined;
        const ctag = std.fmt.bufPrint(&cb, "guide.chapter.{d}", .{ci + 1}) catch "guide.chapter";
        var bw: dvui.ButtonWidget = undefined;
        bw.init(@src(), .{}, .{
            .id_extra = ci,
            .tag = ar.dupe(u8, ctag) catch null,
            .expand = .horizontal,
            .margin = .{ .y = 4 },
            .padding = .{ .x = 8, .w = 8, .y = 6, .h = 6 },
            .corners = .all(8),
            .background = true,
            .color_fill = .{ .color = if (open) colors.accent.opacity(0.10) else dvui.themeGet().color(.window, .fill) },
            .border = .all(1),
            .color_border = .{ .color = if (open) colors.accent.opacity(0.5) else ink.opacity(0.10) },
        });
        bw.processEvents();
        bw.drawBackground();
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
            defer row.deinit();
            var nb: [8]u8 = undefined;
            dvui.labelNoFmt(@src(), std.fmt.bufPrint(&nb, "{d}", .{ci + 1}) catch "", .{}, .{ .font = dvui.Font.theme(.heading), .padding = .{ .w = 10 }, .color_text = .{ .color = if (done == c.steps.len) colors.accent else ink.opacity(0.45) } });
            var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal });
            dvui.labelNoFmt(@src(), i18n.text(c.title), .{}, .{ .font = dvui.Font.theme(.heading).larger(-2), .padding = .{} });
            var pb: [48]u8 = undefined;
            const prog = if (known) std.fmt.bufPrint(&pb, "{d} of {d} done", .{ done, c.steps.len }) catch "" else if (guidePartOpen(ci) != null or guidePartListed(ci) != null) std.fmt.bufPrint(&pb, "{d} of {d} ticked; open it to see the rest", .{ done, c.steps.len }) catch "" else "not started";
            dvui.labelNoFmt(@src(), prog, .{}, .{ .font = dvui.Font.theme(.body).larger(-3), .padding = .{}, .color_text = .{ .color = ink.opacity(0.55) } });
            col.deinit();
        }
        const clicked = bw.clicked() or pressedByScript(ctag);
        bw.drawFocus();
        bw.deinit();
        if (clicked) guide_chapter = ci;
        if (!open) continue;
        // The chapter open: its line, then its steps or a way into it.
        var tl = dvui.textLayout(@src(), .{}, .{ .id_extra = ci, .expand = .horizontal, .background = false, .padding = .{ .x = 4, .y = 4, .h = 4 } });
        tl.addText(i18n.text(c.line), .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = ink.opacity(0.75) } });
        tl.deinit();
        if (!here) {
            const exists = guidePartOpen(ci) != null or guidePartListed(ci) != null;
            const label = if (exists) "Open its part" else "Start this chapter";
            const tag = if (exists) "guide.open-chapter" else "guide.start-chapter";
            if (dvui.button(@src(), i18n.text(label), .{}, .{ .id_extra = ci, .tag = tag, .expand = .horizontal, .margin = .{ .y = 4, .h = 8 }, .style = .highlight }) or pressedByScript(tag)) startGuideChapter(ci);
            continue;
        }
        var all_done = true;
        for (c.steps, 0..) |s, si| {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = 100 * ci + si, .expand = .horizontal, .margin = .{ .y = 4 } });
            defer row.deinit();
            var sb: [48]u8 = undefined;
            const stag = ar.dupe(u8, std.fmt.bufPrint(&sb, "guide.step.{d}", .{si + 1}) catch "guide.step") catch "guide.step";
            const seen = guideCheck(s.check);
            const key = guides.tickKey(&tb, c.key, si);
            var on = if (seen) |v| v else project_open and project.ticked(key);
            if (!on) all_done = false;
            if (seen != null) {
                // Ticked by the document: shown, not clickable.
                dvui.labelNoFmt(@src(), if (on) "\u{2713}" else "\u{25cb}", .{}, .{ .tag = stag, .gravity_y = 0, .min_size_content = .{ .w = 18 }, .padding = .{ .x = 2, .w = 4, .y = 1 }, .color_text = .{ .color = if (on) colors.accent else ink.opacity(0.45) } });
            } else if (dvui.checkbox(@src(), &on, null, .{ .tag = stag, .gravity_y = 0, .padding = .{ .x = 0, .w = 4, .y = 2 } }) or pressedByScript(stag)) {
                if (project_open) {
                    project.setTicked(key, !project.ticked(key)) catch {};
                    _ = writeProjectFile();
                }
            }
            var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal });
            defer col.deinit();
            var st = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .padding = .{ .y = 1 } });
            var nb: [8]u8 = undefined;
            st.addText(std.fmt.bufPrint(&nb, "{d}. ", .{si + 1}) catch "", .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = ink.opacity(0.55) } });
            st.addText(guideText(ar, i18n.text(s.text)), .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = ink.opacity(if (on) 0.5 else 0.95) } });
            st.deinit();
            // The motion to make now, underlined in the accent.
            if (beat_now) |bn| if (bn.ci == ci and bn.si == si) if (currentBeat(s)) |bi| {
                var nb2: [16]u8 = undefined;
                var bl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .padding = .{ .y = 1 } });
                bl.addText(std.fmt.bufPrint(&nb2, "{d} of {d}  ", .{ bi + 1, s.beats.len }) catch "", .{ .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = ink.opacity(0.55) } });
                bl.addText(guideText(ar, i18n.text(s.beats[bi].say)), .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = colors.accent } });
                bl.deinit();
                const lr = bl.data().contentRectScale().r;
                const ns2 = dvui.windowNaturalScale();
                (dvui.Rect.Physical{ .x = lr.x, .y = lr.y + lr.h - 2 * ns2, .w = lr.w, .h = 2 * ns2 }).fill(.{}, .{ .color = .{ .color = colors.accent.opacity(0.6) } });
            };
            if (s.element != null and !on) {
                var mb: [48]u8 = undefined;
                const mtag = ar.dupe(u8, std.fmt.bufPrint(&mb, "guide.show-me.{d}", .{si + 1}) catch "guide.show-me") catch "guide.show-me";
                if (dvui.labelClick(@src(), "{s}", .{i18n.text("Show me")}, .{}, .{ .tag = mtag, .padding = .{ .y = 1 }, .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = colors.accent } }) or pressedByScript(mtag)) guideShowMe(s);
            }
        }
        if (all_done and ci + 1 < g.chapters.len) {
            if (dvui.button(@src(), i18n.text("Next chapter"), .{}, .{ .tag = "guide.next-chapter", .expand = .horizontal, .margin = .{ .y = 10, .h = 8 }, .style = .highlight }) or pressedByScript("guide.next-chapter")) startGuideChapter(ci + 1);
        }
    }
}

// Workspaces on the start screen -----------------------------------------------
//
// The owner, 2026-12-11: the start screen presents Graven's functions in
// the context of building parts, examples only one category among others.
// Its middle asks "How would you like to start?" over four workspace cards
// (use_cases.workspaces: Sketch S, Text T, Worksheet W, Layout L), each
// saying what it does and how it feeds a part, and each starting a new
// project in that workspace; a line says how they connect. Below, tabs:
// Guided projects (the use cases) and Examples.

/// The start screen's tab: 0 guided projects, 1 examples.
var start_tab: usize = 0;

/// A new project with one part and nothing in it yet: no default canvas
/// (the owner, 2026-12-11: the interface chosen at start becomes the
/// first viewport). Whether it was made.
fn emptyProjectPart() bool {
    if (!project_open and !createProject("Untitled project")) return false;
    newPart(last_units);
    keepPartInProject(null);
    return !canvas_prompt;
}

/// A new project, in workspace `k` (use_cases.workspaces).
fn startWorkspace(k: usize) void {
    switch (k) {
        0 => sketch_session.newDrawing(),
        1 => {
            if (!emptyProjectPart()) return;
            makeFlow(flow_view.view.flow_editor_markup);
        },
        2 => {
            // A workbook in a new project (sheets live in projects).
            if (!project_open and !createProject("Untitled project")) return;
            sheet_view.newWorkbook();
        },
        3 => newProjectWork(last_units),
        else => return,
    }
    dvui.refresh(null, @src(), null);
}

/// "How would you like to start?": the four workspaces, two to a row, and how
/// they go together.
fn workspaceCards(width: f32) void {
    const ink = dvui.themeGet().color(.window, .text);
    dvui.labelNoFmt(@src(), i18n.text("How would you like to start?"), .{}, .{ .gravity_x = 0.5, .font = dvui.Font.theme(.title).larger(2), .margin = .{ .y = 2, .h = 2 } });
    dvui.labelNoFmt(@src(), i18n.text("Each starts a new project in that workspace."), .{}, .{ .gravity_x = 0.5, .font = dvui.Font.theme(.body), .color_text = .{ .color = ink.opacity(0.65) }, .margin = .{ .h = 12 } });
    const gap: f32 = 12;
    const card_w = @min(420, (width - gap) / 2);
    var chosen: ?usize = null;
    var r: usize = 0;
    while (r < 2) : (r += 1) {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = r, .gravity_x = 0.5, .margin = .{ .h = gap } });
        defer row.deinit();
        for (0..2) |c| {
            const k = 2 * r + c;
            if (workspaceCard(k, card_w, if (c > 0) gap else 0)) chosen = k;
        }
    }
    // How they connect.
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .gravity_x = 0.5, .margin = .{ .y = 2, .h = 6 } });
        defer row.deinit();
        const parts = [_]struct { t: []const u8, chip: bool }{
            .{ .t = "Worksheet", .chip = true }, .{ .t = "drives", .chip = false },
            .{ .t = "Sketch", .chip = true },    .{ .t = "shapes", .chip = false },
            .{ .t = "Part", .chip = true },      .{ .t = "carries", .chip = false },
            .{ .t = "Text", .chip = true },      .{ .t = "\u{00b7} placed in a", .chip = false },
            .{ .t = "Layout", .chip = true },    .{ .t = "to make", .chip = false },
        };
        inline for (parts, 0..) |p, i| {
            if (p.chip) {
                dvui.labelNoFmt(@src(), i18n.text(p.t), .{}, .{ .id_extra = i, .font = dvui.Font.theme(.body).larger(-2), .padding = .{ .x = 8, .w = 8, .y = 1, .h = 2 }, .margin = .{ .x = 3, .w = 3 }, .background = true, .corners = .all(9), .color_fill = .{ .color = colors.accent_tint }, .color_text = .{ .color = ink.opacity(0.85) } });
            } else {
                dvui.labelNoFmt(@src(), i18n.text(p.t), .{}, .{ .id_extra = i, .gravity_y = 0.5, .font = dvui.Font.theme(.body).larger(-2), .padding = .{ .x = 2, .w = 2 }, .color_text = .{ .color = ink.opacity(0.6) } });
            }
        }
    }
    if (chosen) |k| startWorkspace(k);
}

fn workspaceCard(k: usize, w: f32, left: f32) bool {
    const ws = use_cases.workspaces[k];
    const ink = dvui.themeGet().color(.window, .text);
    var bw: dvui.ButtonWidget = undefined;
    bw.init(@src(), .{}, .{
        .id_extra = k,
        .min_size_content = .{ .w = w, .h = 96 },
        .max_size_content = .{ .w = w, .h = dvui.max_float_safe },
        .margin = .{ .x = left },
        .padding = .{ .x = 12, .w = 14, .y = 12, .h = 12 },
        .corners = .all(10),
        .border = .all(1),
        .background = true,
        .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) },
        .color_border = .{ .color = ink.opacity(0.14) },
        .label = .{ .text = ws.title },
    });
    bw.processEvents();
    bw.drawBackground();
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        _ = dvui.image(@src(), .{ .source = .{ .imageFile = .{ .bytes = ws.picture, .name = ws.picture_name } }, .shrink = .ratio }, .{ .gravity_y = 0, .min_size_content = .{ .w = 56, .h = 56 }, .max_size_content = .{ .w = 56, .h = 56 }, .margin = .{ .w = 12 } });
        var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal });
        defer col.deinit();
        {
            var head = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
            defer head.deinit();
            dvui.labelNoFmt(@src(), i18n.text(ws.title), .{}, .{ .font = dvui.Font.theme(.heading), .padding = .{} });
            dvui.labelNoFmt(@src(), ws.key, .{}, .{ .gravity_y = 0.5, .font = dvui.Font.theme(.mono).larger(-2), .padding = .{ .x = 6, .w = 6, .y = 0, .h = 1 }, .margin = .{ .x = 8 }, .background = true, .corners = .all(4), .color_fill = .{ .color = ink.opacity(0.08) }, .color_text = .{ .color = ink.opacity(0.7) } });
        }
        var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .padding = .{ .y = 3, .h = 5 } });
        tl.addText(i18n.text(ws.line), .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = ink.opacity(0.8) } });
        tl.deinit();
        var tf = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .padding = .{} });
        tf.addText(i18n.text(ws.feeds), .{ .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = colors.accent } });
        tf.deinit();
    }
    const clicked = bw.clicked();
    bw.drawFocus();
    bw.deinit();
    return clicked;
}

/// The tabs under the workspaces: Guided projects, Examples.
fn startTabs(width: f32) void {
    const ink = dvui.themeGet().color(.window, .text);
    const names = [_][]const u8{"Guided projects"};
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 14, .h = 10 } });
        defer row.deinit();
        for (names, 0..) |n, k| {
            const on = start_tab == k;
            var wd: dvui.WidgetData = undefined;
            if (dvui.button(@src(), i18n.text(n), .{}, .{ .id_extra = k, .data_out = &wd, .padding = .{ .x = 4, .w = 4, .y = 4, .h = 6 }, .margin = .{ .w = 18 }, .background = false, .border = .{}, .corners = .all(0), .font = if (on) dvui.Font.theme(.heading).larger(-2) else dvui.Font.theme(.body), .color_text = .{ .color = ink.opacity(if (on) 1 else 0.65) } })) start_tab = k;
            if (on) {
                const br = wd.borderRectScale().r;
                const ns = dvui.windowNaturalScale();
                (dvui.Rect.Physical{ .x = br.x, .y = br.y + br.h - 2 * ns, .w = br.w, .h = 2 * ns }).fill(.{}, .{ .color = .{ .color = colors.accent } });
            }
        }
    }
    switch (start_tab) {
        0 => useCaseCards(width),
        else => {
            var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .gravity_x = 0.5, .min_size_content = .{ .w = @min(width, 560), .h = 10 }, .max_size_content = .{ .w = @min(width, 560), .h = dvui.max_float_safe } });
            defer col.deinit();
            dvui.labelNoFmt(@src(), i18n.text("Each opens as a new project, a copy you can change."), .{}, .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = ink.opacity(0.65) }, .margin = .{ .h = 6 } });
            startExamples();
        },
    }
}
