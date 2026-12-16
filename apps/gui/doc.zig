const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const history = layout.history;
const folders = @import("graven_fonts_folders");
const docviews = @import("views.zig");
const glyphs = @import("glyphs.zig");
const ui_labels = @import("labels.zig");
const manufacture_view = @import("manufacture_view.zig");
const eq_edit = @import("eq_edit.zig");
const geom = layout.geom;
const Parent = layout.model.Parent;
const ObjectId = layout.model.ObjectId;
const constrain = layout.constrain;
const ConstraintEnd = layout.model.ConstraintEnd;
const Feature = layout.model.Feature;
const skl = layout.model.sketch_;
const app = @import("main.zig");
const canvas_tracks = @import("canvas/tracks.zig");
const canvas_select = @import("canvas/select.zig");
const canvas_grids = @import("canvas/grids.zig");
const canvas_dims = @import("canvas/dims.zig");
const flow_view = @import("flow/root.zig");
const sketch_session = @import("sketch/session.zig");
const sketch_pick = @import("sketch/pick.zig");
const sketch_make = @import("sketch/make.zig");
const sketch_select = @import("sketch/select.zig");
const canvas_levels = @import("canvas/levels.zig");
const canvas_panel_edit = @import("canvas/panel_edit.zig");
const canvas_layers = @import("canvas/layers.zig");
const canvas_figures = @import("canvas/figures.zig");

/// The figure Insert figure places (its id), chosen in the Browser.
pub var insert_figure: layout.model.ObjectId = .none;

/// Join: the track a click on another track threads on into.
pub var join_from: ?struct { parent: Parent, region: usize } = null;

/// A polygon's corners so far, on panel `polygon_panel`, worksheet mm.
pub var polygon_pts: std.ArrayList(geom.Point) = .empty;

pub var polygon_panel: usize = 0;

pub var state: app.State = undefined;

// Parts ------------------------------------------------------------------------
//
// Graven holds several parts at once (the owner, 2026-11-28): each a design
// of its own, from its own file, with its own object tree, undo history and
// autosave. The part open in the active view is the one the code works on:
// its state is in the globals below, as when Graven held one document; each
// other part's is parked in its `Part`, and a part is swapped in to be drawn
// in a view of its own, or for the Browser to list it. A file is one part;
// assemblies of parts are to come.

/// The globals that are a part's own, by name (each field is the global
/// of that name). Everything about one document: the model and its
/// history, its file, what is chosen and being edited in it, and the
/// caches worked out from it. What is the app's (the fonts installed, the
/// panes, the views' layout, the tools' settings) stays global.
const Parked = struct {
    state: @TypeOf(state),
    hist: @TypeOf(hist),
    doc_generation: @TypeOf(doc_generation),
    thread_entries: @TypeOf(thread_entries),
    submitted_rev: @TypeOf(submitted_rev),
    catching_up: @TypeOf(catching_up),
    shown_space: @TypeOf(shown_space),
    selection: @TypeOf(selection),
    canvas_owner: @TypeOf(canvas_owner),
    canvas_rect: @TypeOf(canvas_rect),
    canvas_free: @TypeOf(canvas_free),
    canvas_px: @TypeOf(canvas_px),
    file_path: @TypeOf(file_path),
    fonts_from: @TypeOf(fonts_from),
    autosave_paused: @TypeOf(autosave_paused),
    log_base: @TypeOf(log_base),
    log_fresh: @TypeOf(log_fresh),
    logged: @TypeOf(logged),
    log_name: @TypeOf(log_name),
    resolved: @TypeOf(resolved),
    resolved_rev: @TypeOf(resolved_rev),
    resolved_gen: @TypeOf(resolved_gen),
    resolved_hash: @TypeOf(resolved_hash),
    doc_fonts: @TypeOf(doc_fonts),
    doc_fonts_for: @TypeOf(doc_fonts_for),
    doc_fonts_loaded: @TypeOf(doc_fonts_loaded),
    atlas: @TypeOf(atlas),
    label_store: @TypeOf(label_store),
    preview_steps: @TypeOf(preview_steps),
    // What is chosen, typed into or being edited.
    track_cursor: @TypeOf(track_cursor),
    flow_anchor: @TypeOf(flow_anchor),
    sketch_edit: @TypeOf(sketch_edit),
    panel_edit: @TypeOf(panel_edit),
    pe_hover: @TypeOf(pe_hover),
    pe_press: @TypeOf(pe_press),
    canvas_eq: @TypeOf(canvas_eq),
    equation_edit: @TypeOf(equation_edit),
    expr_track: @TypeOf(expr_track),
    active_layer: @TypeOf(active_layer),
    insert_figure: @TypeOf(insert_figure),
    join_from: @TypeOf(join_from),
    polygon_pts: @TypeOf(polygon_pts),
    polygon_panel: @TypeOf(polygon_panel),
    hover_target: @TypeOf(hover_target),
    sk_sel: @TypeOf(sk_sel),
    sk_clicked: @TypeOf(sk_clicked),
    sk_clicks: @TypeOf(sk_clicks),
    sk_nclicks: @TypeOf(sk_nclicks),
    sk_given: @TypeOf(sk_given),
    sk_grid: @TypeOf(sk_grid),
    sk_lock: @TypeOf(sk_lock),
    sk_drag: @TypeOf(sk_drag),
    sk_dim_drag: @TypeOf(sk_dim_drag),
    sk_box: @TypeOf(sk_box),
    sk_dim: @TypeOf(sk_dim),
    sk_last_pick: @TypeOf(sk_last_pick),
    sk_flash: @TypeOf(sk_flash),
    sk_pw_for: @TypeOf(sk_pw_for),
    path_selected: @TypeOf(path_selected),
    picked_constraint: @TypeOf(picked_constraint),
    hunt: @TypeOf(hunt),
    sel_press: @TypeOf(sel_press),
    resize_drag: @TypeOf(resize_drag),
    dim_drag: @TypeOf(dim_drag),
    path_drag: @TypeOf(path_drag),
    engage_lock: @TypeOf(engage_lock),
    engage_drag: @TypeOf(engage_drag),
    engage_at: @TypeOf(engage_at),
    engage_rev: @TypeOf(engage_rev),
    constrain_first: @TypeOf(constrain_first),
    constrain_hover: @TypeOf(constrain_hover),
    constrain_prompt: @TypeOf(constrain_prompt),
    constrain_batch: @TypeOf(constrain_batch),
    last_click: @TypeOf(last_click),
    sample_edit_home: @TypeOf(sample_edit_home),
    close_home: @TypeOf(close_home),
    delete_sketch: @TypeOf(delete_sketch),
    remove_figure_armed: @TypeOf(remove_figure_armed),
    text_style: @TypeOf(text_style),
    chosen_view_layer: @TypeOf(chosen_view_layer),
    open_texts_sheet: @TypeOf(open_texts_sheet),
    sheet_sel: @TypeOf(sheet_sel),
    border_pending: @TypeOf(border_pending),
    lay_flash: @TypeOf(lay_flash),
    level_trail: @TypeOf(level_trail),
    level_trail_n: @TypeOf(level_trail_n),
    level_back: @TypeOf(level_back),
    reveal_pending: @TypeOf(reveal_pending),
    guide_start: @TypeOf(guide_start),
    segment_picks: @TypeOf(segment_picks),
    op_hidden: @TypeOf(op_hidden),
    // Worked out from the part (many keyed by its revision or by object
    // IDs, which parts share).
    sk_an: @TypeOf(sk_an),
    sk_an_arena: @TypeOf(sk_an_arena),
    sk_an_rev: @TypeOf(sk_an_rev),
    free_cache: @TypeOf(free_cache),
    movable_cache: @TypeOf(movable_cache),
    problems: @TypeOf(problems),
    problems_arena: @TypeOf(problems_arena),
    problems_logged: @TypeOf(problems_logged),
    last_checks: @TypeOf(last_checks),
    checks: @TypeOf(checks),
    checks_arena: @TypeOf(checks_arena),
    checks_rev: @TypeOf(checks_rev),
    checks_gen: @TypeOf(checks_gen),
    checks_ms: @TypeOf(checks_ms),
    check_cache: @TypeOf(check_cache),
    check_cache_gen: @TypeOf(check_cache_gen),
    mfg_arena: @TypeOf(mfg_arena),
    mfg_parts: @TypeOf(mfg_parts),
    mfg_rev: @TypeOf(mfg_rev),
    mfg_gen: @TypeOf(mfg_gen),
    mfg_plan: @TypeOf(mfg_plan),
    plan_checks_arena: @TypeOf(plan_checks_arena),
    plan_checks: @TypeOf(plan_checks),
    plan_checks_plan: @TypeOf(plan_checks_plan),
    plan_checks_rev: @TypeOf(plan_checks_rev),
    plan_checks_gen: @TypeOf(plan_checks_gen),
    figure_tris: @TypeOf(figure_tris),
    figure_tris_arena: @TypeOf(figure_tris_arena),
    figure_draft_tris: @TypeOf(figure_draft_tris),
    constraint_issues: @TypeOf(constraint_issues),
    constraint_issues_rev: @TypeOf(constraint_issues_rev),
};

/// An open part: its number for the session (what views name it by) and,
/// while it is not the current one, its state.
pub const Part = struct {
    id: u32,
    parked: Parked,
    /// Loaded into the project from elsewhere: Save project writes a copy
    /// of it into the project's folder (a part referred to stays where it
    /// is).
    copy_in: bool = false,
};

/// The open parts, in the order they were opened or made. Empty: the
/// start screen.
pub var open_parts: std.ArrayList(*Part) = .empty;

/// The part whose state is in the globals.
pub var cur_part: usize = 0;

pub var next_part_id: u32 = 1;

/// The part's own globals as they start, kept from before anything ran:
/// what a new part's are set to.
pub var fresh_globals: Parked = undefined;

var fresh_taken = false;

/// Each document's generation is its own (caches name it): never reused.
var generation_counter: u64 = 0;

pub fn nextGeneration() u64 {
    generation_counter += 1;
    return generation_counter;
}

/// Keeps the part's globals as they start (once, before any is changed).
pub fn takeFreshGlobals() void {
    if (fresh_taken) return;
    fresh_taken = true;
    inline for (@typeInfo(Parked).@"struct".field_names) |name| {
        if (comptime std.mem.eql(u8, name, "state") or std.mem.eql(u8, name, "hist")) continue;
        @field(fresh_globals, name) = @field(@This(), name);
    }
}

/// Exchanges the globals with `p`.
pub fn swapGlobals(p: *Parked) void {
    inline for (@typeInfo(Parked).@"struct".field_names) |name| std.mem.swap(@TypeOf(@field(p, name)), &@field(p, name), &@field(@This(), name));
}

/// The current part's session number; 0 when none is open.
pub fn curPartId() u32 {
    if (cur_part >= open_parts.items.len) return 0;
    return open_parts.items[cur_part].id;
}

pub fn partIndex(id: u32) ?usize {
    for (open_parts.items, 0..) |p, i| if (p.id == id) return i;
    return null;
}

/// Makes part `j` the current one: its state into the globals, the one
/// before's parked. The fonts installed stay the app's.
pub fn switchPart(j: usize) void {
    if (j == cur_part or j >= open_parts.items.len) return;
    const fonts = state.fonts;
    // A parked part keeps no lent sheets (they are the other parts'
    // memory); `syncLinkedSheets` lends them again once it is shown.
    state.model.linked = &.{};
    if (cur_part < open_parts.items.len) swapGlobals(&open_parts.items[cur_part].parked);
    swapGlobals(&open_parts.items[j].parked);
    state.fonts = fonts;
    cur_part = j;
}

/// The part view `v` shows made the current one (for drawing it), if it
/// is open; whether it is.
pub fn enterViewPart(v: u8) bool {
    const j = partIndex(app.vl.views[v].part) orelse return false;
    switchPart(j);
    return true;
}

/// The active view's part current again, after drawing another's.
pub fn backToActivePart() void {
    if (partIndex(app.vl.views[app.vl.active].part)) |j| switchPart(j);
}

/// Whether view `v` is open and shows the current part.
pub fn partView(v: usize) bool {
    return app.vl.open[v] and app.vl.views[v].part == curPartId();
}

/// The globals set as a new part's: nothing in it, nothing chosen.
pub fn freshPartGlobals(gpa: std.mem.Allocator, fonts: []app.Font, choice: usize) void {
    inline for (@typeInfo(Parked).@"struct".field_names) |name| {
        if (comptime std.mem.eql(u8, name, "state") or std.mem.eql(u8, name, "hist")) continue;
        @field(@This(), name) = @field(fresh_globals, name);
    }
    // Lists are the part's own: none shares the start's.
    selection = .empty;
    polygon_pts = .empty;
    sk_sel = .empty;
    sk_clicked = .empty;
    segment_picks = .empty;
    problems_arena = .init(std.heap.smp_allocator);
    problems_logged = .empty;
    figure_tris = .empty;
    figure_draft_tris = .empty;
    op_hidden = .empty;
    label_store = .{ .gpa = std.heap.page_allocator };
    doc_fonts = .init(std.heap.page_allocator);
    state = .{ .gpa = gpa, .fonts = fonts, .font_choice = choice, .model = .init(gpa), .flat = .{ .arena = .init(gpa) } };
    state.model.has_sheet = false;
    state.view = app.originView();
    hist = .init(gpa);
    canvas_owner = docviews.none;
    doc_generation = nextGeneration();
}

/// The space the canvas shows: the canvas itself (0), or a frame.
pub var shown_space: usize = 0;

/// Objects picked together with Select area, all in the shown space.
pub var selection: std.ArrayList(layout.model.ObjectId) = .empty;

pub var thread_entries: []layout.place.Handoff = &.{};

/// Panels downstream are behind an edit: a batch is pending or running.
pub var catching_up = false;

pub var submitted_rev: u64 = std.math.maxInt(u64);

pub var doc_generation: u64 = 0;

/// The document's composed fonts resolved, while it has any.
pub var resolved: ?layout.fonts.Resolved = null;

pub var resolved_rev: u64 = std.math.maxInt(u64);

/// The font index's generation they were resolved against: a scan, an
/// install or a removal makes a new one (see fontwin.generation).
pub var resolved_gen: u32 = 0;

/// What `resolved` says (`Resolved.hash`): a re-resolve that says the same
/// keeps the labels' renders and the glyph atlas.
pub var resolved_hash: u64 = 0;

/// Glyph rasters from distance fields, for drawing text (see glyphs.zig).
/// Keyed by face: cleared whenever the faces change.
pub var atlas: ?glyphs.Atlas = null;

/// The document's font folders' fonts (a fonts folder beside it, then
/// $GRAVEN_FONTS or fonts/), loaded for the folder they are for.
pub var doc_fonts: folders.Folders = .init(std.heap.page_allocator);

pub var doc_fonts_for: ?[]u8 = null;

pub var doc_fonts_loaded = false;

/// Where an example opened as untitled came from: its fonts are beside it.
pub var fonts_from: ?[]u8 = null;

/// The document's file, once saved or opened (owned).
pub var file_path: ?[]u8 = null;

/// Set when a write was refused or put off; cleared by the next save.
pub var autosave_paused = false;

/// The recovery log (`recovery_log.zig`): the SHA-256 of the part's file
/// as last opened or saved, which its log is recorded against.
pub var log_base: ?[32]u8 = null;
/// The history no longer matches the file's bytes (its unsaved steps
/// were recovered): the log holds the whole file.
pub var log_fresh = false;
/// The history as the log last had it.
pub var logged: ?LogState = null;
/// An untitled part's log's name.
pub var log_name: ?[8]u8 = null;

pub const LogState = struct { len: usize, last: u32, redo: usize };

pub var hist: history.History = undefined;

/// The canvas's rectangle in logical pixels, from the last frame: overlays
/// anchor to it.
pub var canvas_rect: dvui.Rect = .{};

/// The tile track the expression line edits, when the context is a tile
/// whose prototype has it; else its first track with text in it; else its
/// first track.
pub var expr_track: layout.model.ObjectId = .none;

/// The canvas area this frame, the part of it the overlays leave clear
/// (device pixels) and the rulers' width.
pub var canvas_free: ?struct { area: dvui.Rect.Physical, free: dvui.Rect.Physical, rw: f32 } = null;

/// A reveal waiting for its canvas to be drawn (a tab just opened has no
/// size yet): applied by `canvas`, to the canvas owner's view.
pub var reveal_pending: ?geom.Box = null;

/// The canvas view whose state the canvas's is: the active view when it
/// is a canvas, else the last canvas view active (a sheet beside it shows
/// its edits there); none when no canvas view is open.
pub var canvas_owner: u8 = 0;

/// The history's step count when last looked at, to see work done.
pub var preview_steps: usize = 0;

/// The cell selected, in which sheet, by grid row and column (A1 = 0, 0,
/// as a spreadsheet counts); `anchor`: the other corner of a block of
/// cells selected (Shift+click, Shift+arrows).
pub var sheet_sel: struct { sheet: layout.model.ObjectId = .none, row: usize = 0, col: usize = 0, anchor: ?[2]usize = null } = .{};

pub var open_texts_sheet: ?layout.model.ObjectId = null;

pub var panel_edit: ?canvas_panel_edit.PanelEdit = null;

pub var pe_hover: ?canvas_panel_edit.GridAt = null;

pub var pe_press: ?canvas_panel_edit.GridAt = null;

/// The layer last chosen; new objects in its space go on it.
pub var active_layer: layout.model.ObjectId = .none;

pub var figure_tris: std.AutoHashMapUnmanaged(layout.model.ObjectId, canvas_figures.FigureTris) = .empty;

pub var figure_tris_arena: ?std.heap.ArenaAllocator = null;

/// `figureTris` for a figure's draft paths (its sketch being edited).
pub var figure_draft_tris: std.AutoHashMapUnmanaged(layout.model.ObjectId, canvas_figures.FigureTris) = .empty;

/// A placed figure's properties: its figure, place, size (its
/// proportions kept), margin, layer; Remove.
/// The border being set in Properties for a figure's placement, until
/// Apply: its kind and least radius (an object's own until changed).
pub var border_pending: struct { obj: layout.model.ObjectId = .none, kind: layout.model.BorderKind = .box, radius: f64 = 3 } = .{};

/// Operations hidden in manufacturing views, by plan and index; for the
/// session.
pub var op_hidden: std.AutoHashMapUnmanaged(u64, void) = .empty;

pub var mfg_arena: ?std.heap.ArenaAllocator = null;

pub var mfg_parts: []const app.MfgPart = &.{};

pub var mfg_rev: u64 = std.math.maxInt(u64);

pub var mfg_gen: u64 = 0;

pub var mfg_plan: ObjectId = .none;

pub var plan_checks_arena: ?std.heap.ArenaAllocator = null;

pub var plan_checks: []const manufacture_view.OpChecked = &.{};

pub var plan_checks_plan: ObjectId = .none;

pub var plan_checks_rev: u64 = 0;

pub var plan_checks_gen: u64 = 0;

pub var checks_arena: ?std.heap.ArenaAllocator = null;

pub var checks: []const app.Checked = &.{};

/// The revision and document they were run on.
pub var checks_rev: u64 = 0;

pub var checks_gen: u64 = 0;

pub var checks_ms: f64 = 0;

/// Shapes measured, kept for the session: a check again is quick.
pub var check_cache: ?layout.check.Cache = null;

pub var check_cache_gen: u64 = 0;

pub var label_store: ui_labels.Store = .{ .gpa = std.heap.page_allocator };

/// Where and what the last plain click selected, to step out from.
pub var last_click: ?struct { px: dvui.Point.Physical, depth: usize } = null;

pub var level_trail: [16]canvas_levels.LevelBack = undefined;

pub var level_trail_n: usize = 0;

pub var level_back: ?canvas_levels.LevelBack = null;

/// The text style chosen in the Text style panel: new text rows (Add rows,
/// columns, a track) are set in it. Null: none chosen yet (the document's
/// first style shows as chosen, or the default Label while it has none).
pub var text_style: ?layout.model.StyleId = null;

/// The view's own layer chosen in the Layers panel, its settings shown
/// beside the list; null: the document layer new objects go on.
pub var chosen_view_layer: ?canvas_layers.ViewLayer = null;

pub var last_checks: app.CheckCounts = .{};

/// The problems as last found, in `problems_arena`.
pub var problems: []const app.Problem = &.{};

pub var problems_arena: std.heap.ArenaAllocator = .init(std.heap.smp_allocator);

/// The keys of the problems logged, so each is logged once while it lasts.
pub var problems_logged: std.AutoHashMapUnmanaged(u64, void) = .empty;

/// The first point of a line being made, and where it was pressed.
pub var guide_start: ?geom.Point = null;

pub var segment_picks: std.ArrayList(canvas_tracks.SegmentPick) = .empty;

/// The hover target as last found (for drawing), and what was found for.
pub var hover_target: ?canvas_tracks.HoverTarget = null;

pub var constrain_hover: ?canvas_select.FeatureHit = null;

pub var constrain_first: ?canvas_select.FeatureHit = null;

pub var constrain_prompt: ?struct {
    a: ConstraintEnd,
    b: ConstraintEnd,
    equal: bool = false,
    /// In the document's units, never negative.
    value: f64,
    /// Which way it runs, as measured (`Constraint.side`).
    side: f64 = 1,
    new: bool = true,
    /// Made for every object of `constrain_batch` (end `a` each one's,
    /// its side as measured), not only end `a`.
    batch: bool = false,
} = null;

/// Several objects constrained at once (K on a selection): their IDs, and
/// what is made: each one's `feature` kept to a feature picked next, or
/// the gaps between neighbours, across or down.
pub var constrain_batch: ?struct {
    ids: [64]layout.model.ObjectId = undefined,
    n: usize = 0,
    kind: enum { edge, gap } = .edge,
    feature: Feature = .left,
    /// For gaps: stacked (gaps down), else across.
    down: bool = false,
} = null;

pub var constraint_issues: []constrain.Issue = &.{};

pub var constraint_issues_rev: u64 = std.math.maxInt(u64);


/// The last Ctrl-click: where, the containers whose edges were near it
/// (nearest first), and which of them it took.
pub var hunt: ?struct { at: geom.Point, ids: []layout.model.ObjectId, k: usize } = null;

/// A press on a selected container's box: once dragged, it moves the
/// selection from where each was (boxes in their parents' frames).
pub var sel_press: ?struct { start: geom.Point, moved: bool, key: u64, ids: []layout.model.ObjectId, boxes: []geom.Box } = null;

pub var resize_drag: ?struct { id: layout.model.ObjectId, edges: canvas_select.Edges, start: geom.Point, box: geom.Box, key: u64 } = null;

/// Which ways the lone selected container may move and resize, worked
/// out once per document revision.
pub var free_cache: ?struct { id: layout.model.ObjectId, rev: u64, f: constrain.Freedom } = null;

/// Whether the selection can move at all: every container in it free
/// along one axis at least. Worked out once per revision and selection.
pub var movable_cache: ?struct { rev: u64, key: u64, movable: bool } = null;

/// The hit Tab locked onto, and the pointer's place then (device pixels).
pub var engage_lock: ?canvas_select.EngageHit = null;

/// Where the pointer was when the points were found (canvas mm), and the
/// model's revision then: a change (an undo, say) finds them again.
pub var engage_at: ?geom.Point = null;

pub var engage_rev: u64 = 0;

/// A drag from an engagement point: the container, what moves, its box at
/// the start (its parent's frame), the frame's offset, where the point was
/// and where the pointer was (canvas mm).
pub var engage_drag: ?struct {
    hit: canvas_select.EngageHit,
    box: geom.Box,
    offset: geom.Point,
    pointer0: geom.Point,
    moved: bool = false,
    key: u64,
    /// The point now (canvas mm), standing in for the pointer.
    now: geom.Point,
} = null;

/// The canvas area last drawn, device pixels.
pub var canvas_px: ?dvui.Rect.Physical = null;

/// The constraint picked by a click on its dimension, while it is.
pub var picked_constraint: ?layout.model.ObjectId = null;

/// A drag of a dimension: which, the part taken, its place at the start,
/// where the pointer was and the dimension's length then (canvas mm).
pub var dim_drag: ?struct {
    id: layout.model.ObjectId,
    kind: canvas_select.EngageKind,
    place: layout.model.ConstraintPlace,
    pointer0: geom.Point,
    /// What it measures (placing it moves nothing).
    g: canvas_dims.DimGeom,
    moved: bool = false,
    key: u64,
} = null;

/// A constraint's end picked in Properties, shown on the canvas while the
/// context object stays the same.
pub var lay_flash: ?struct { context: layout.model.ObjectId, c: layout.model.ObjectId, end: usize } = null;

pub var path_drag: ?struct {
    parent: Parent,
    region: usize,
    id: ?layout.model.ObjectId,
    from_across: f64,
    start: geom.Point,
    at: geom.Point,
} = null;

pub var path_selected: ?layout.model.ObjectId = null;

pub var sketch_edit: ?sketch_session.SkEdit = null;

/// The clicks of the drawing tool so far, in the sketch's frame.
pub var sk_clicks: [4]geom.Point = undefined;

pub var sk_nclicks: usize = 0;

pub var sk_sel: std.ArrayList(sketch_pick.SkPick) = .empty;

/// The hit Tab locked the pointer onto, and where on the screen.
pub var sk_lock: ?sketch_pick.SkHit = null;

/// A point being dragged (`moved` once it has), each drag one undo step.
pub var sk_drag: ?struct { p: skl.PointRef, moved: bool, start: geom.Point } = null;

/// A drag of a dimension's value: the value slides along its line and the
/// line across with it (its placement, saved with it).
pub var sk_dim_drag: ?struct { c: skl.ConstraintId, moved: bool, start: geom.Point, seq: u64 } = null;

/// A selection box being dragged out on empty space.
pub var sk_box: ?struct { start: geom.Point, at: geom.Point, pan: bool = false } = null;

/// A dimension's value being entered.
pub var sk_dim: ?struct { c: skl.ConstraintId, at: dvui.Point.Physical, fresh: bool = true, focus_tries: u8 = 6 } = null;

/// The analysis of the sketch being edited, kept until the model changes.
pub var sk_an: ?skl.solver.Analysis = null;

pub var sk_an_arena: ?std.heap.ArenaAllocator = null;

pub var sk_an_rev: u64 = std.math.maxInt(u64);

/// Double-click: the last pick, when and on which sketch.
pub var sk_last_pick: ?struct { ref: sketch_session.SketchRef, ns: i128 } = null;

/// A sample's sketch space to open and edit at the next frame.
pub var sample_edit_home: ?usize = null;

/// A sketch's own space whose tabs close at the next frame's start.
pub var close_home: ?usize = null;

/// A sketch (its ID) Delete sketch removes at the next frame's start.
pub var delete_sketch: layout.model.ObjectId = .none;

pub var sk_given: [4]sketch_make.SkClickGiven = .{ .{}, .{}, .{}, .{} };

/// The polar grid tool's sweep: how far the pointer has turned about the
/// grid's centre since its first side was placed (signed; at most a turn,
/// and a turn when within a few degrees of one), followed frame by frame
/// so it may go either way, and all the way round. Where the first side
/// was clicked at the centre (radius 0), its angle is the pointer's as it
/// first leaves the centre.
pub var sk_grid: struct { from: ?geom.Point = null, last: ?f64 = null, t0: ?f64 = null, sweep: f64 = 0 } = .{};

pub var sk_clicked: std.ArrayList(sketch_select.SkClicked) = .empty;

/// A primitive a constraint names, picked in Properties to show it on the
/// canvas (drawn highlighted until picked again or the selection changes).
pub var sk_flash: ?skl.Ref = null;

pub var sk_pw_for: ?skl.GeomId = null;

/// Remove figure pressed once on a figure still placed: the figure's id,
/// so a second press removes it and its placements.
pub var remove_figure_armed: layout.model.ObjectId = .none;

// A part's own globals (in Parked), kept here.
pub var track_cursor: ?flow_view.TrackCursor = null;

/// Where a selection in the flow started (Shift with a movement key): it
/// runs from here to the cursor.
pub var flow_anchor: ?struct { index: usize, offset: u32 } = null;

/// The equation the expression line builds while equation mode is on;
/// `shown` once the line has had the keyboard.
pub var equation_edit: ?struct { parent: Parent, region: usize, item: usize, shown: bool = false } = null;

pub var canvas_eq: ?eq_edit.CanvasEq = null;
