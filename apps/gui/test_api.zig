const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const glyphic = @import("graven_glyphic");
const ghost_pane = @import("ghost.zig");
const fontwin = @import("fontwin.zig");
const docviews = @import("graven_ui").views;
const keymap = @import("keymap.zig");
const accepted = @import("fields.zig");
const elements = @import("elements.zig");
const messages = @import("messages.zig");
const geom = layout.geom;
const Model = layout.Model;
const Parent = layout.model.Parent;
const constrain = layout.constrain;
const app = @import("main.zig");
const sheet_view = @import("sheet/root.zig");
const manufacture_view = @import("manufacture_view.zig");
const eq_edit = @import("eq_edit.zig");
const ribbon_pane = @import("ribbon_pane.zig");
const browser_pane = @import("browser_pane.zig");
const canvas_dims = @import("canvas/dims.zig");
const doc = @import("doc.zig");
const canvas_view = @import("canvas/view.zig");
const writing = @import("writing.zig");
const laying = @import("laying.zig");
const signals = @import("signals.zig");
const following = @import("following.zig");
const saver = @import("saver.zig");
const sketch_run = @import("sketch/run.zig");
const sketch_place = @import("sketch/place.zig");
const sketch_session = @import("sketch/session.zig");
const canvas_tracks = @import("canvas/tracks.zig");
const canvas_select = @import("canvas/select.zig");
const canvas_pointer = @import("canvas/pointer.zig");
const canvas_grids = @import("canvas/grids.zig");
const flow_view = @import("flow/root.zig");
const files = @import("files.zig");
const figure_props = @import("figure_props.zig");
const canvas_snap = @import("canvas/snap.zig");
const canvas_run = @import("canvas/run.zig");
const canvas_levels = @import("canvas/levels.zig");
const canvas_layers = @import("canvas/layers.zig");

/// For the GUI's tests (harness_test.zig), which run Graven's frames under
/// DVUI's testing backend and drive its widgets by tag: the model and
/// history as they stand.
pub const testing_api = struct {
    /// What is chosen.
    pub fn context() app.Context {
        return doc.state.context;
    }

    /// A tool's preview or result, or the canvas's layout, is still being
    /// worked out, a save is under way, or a file being read or written.
    pub fn toolBusy() bool {
        return (doc.sketch_edit != null and sketch_run.busy()) or canvas_run.busy() or laying.behind() or following.busy() or saver.saves() or files.busy();
    }
    /// Plans' files are being written.
    pub fn writingPlanFiles() bool {
        return manufacture_view.writing.items.len > 0;
    }
    /// The highlight of changes on, and whether `id` is lit.
    pub fn highlight(on: bool) void {
        if (signals.shown != on) signals.toggle();
    }
    pub fn lit(id: layout.model.ObjectId) bool {
        return signals.light(id) > 0;
    }
    /// The document as the views that follow a sketch show it, while they
    /// do; and how closely they follow, by the filter's title (none: only
    /// when the sketch is updated).
    pub fn followed() ?*const Model {
        return following.copy();
    }
    pub fn follow(title: ?[]const u8) void {
        for (following.kinds, 0..) |k, i| if (title) |t| if (std.mem.eql(u8, k.title, t)) return following.choose(i);
        following.choose(following.kinds.len);
    }
    pub fn followCounts() following.links.Counts {
        return following.link.counted(following.now());
    }
    /// Sketch `i`'s own space opened in the active window.
    pub fn openSketch(i: usize) void {
        sketch_session.openHome(doc.state.model.homeOf(doc.state.model.sketches.items[i].id).?);
    }
    /// A canvas tool's trial is shown in the document's place.
    pub fn trying() bool {
        return canvas_run.trying();
    }
    /// A save begun by itself, as one that waited for another is.
    pub fn saveNow(path: []const u8) bool {
        return saver.save(.{ .path = path });
    }
    /// The sketch as Properties reads it, a tool's trial with it, and what
    /// is free in it.
    pub fn sketchShown() ?struct { sketch: *const layout.model.sketch_.Sketch, free: ?usize } {
        const it = sketch_session.skShown() orelse return null;
        return .{ .sketch = it.sketch, .free = if (sketch_session.skShownAnalysis()) |x| x.dof else null };
    }
    pub fn sketchBoxActive() bool {
        return sketch_place.sk_entry.chosen;
    }
    pub fn openDimension(ci: u32) void {
        doc.sk_dim = .{ .c = ci, .at = .{ .x = 600, .y = 600 } };
    }
    pub fn dimensionOpen() bool {
        return doc.sk_dim != null;
    }
    pub const Escape = @TypeOf(sketch_run.escape_does);
    /// What escape does part way through a tool.
    pub fn setEscape(how: Escape) void {
        sketch_run.escape_does = how;
    }
    pub fn chooseTool(comptime name: []const u8) void {
        @import("sketch/tools.zig").skChooseTool(@field(@import("sketch/tools.zig").SkTool, name));
    }
    /// Geometry `g` of the sketch edited chosen alone, as a click does it.
    pub fn selectCurve(g: u32) void {
        @import("sketch/select.zig").skClickSelect(.{ .curve = g }, false);
    }
    /// The answers the sketch tool chosen has; whether one is chosen.
    pub fn toolClicks() usize {
        return sketch_run.clicks().len;
    }
    pub fn sketchToolName() []const u8 {
        return @tagName(@import("sketch/tools.zig").sk_tool);
    }
    pub fn toolOn() bool {
        return @import("sketch/tools.zig").sk_tool != .none;
    }
    pub fn model() *Model {
        return &doc.state.model;
    }
    /// Whether the Browser's row for the context is shown, or else which
    /// closed row it marks as holding it (its fold key; null: none).
    pub fn browserMark() ?u64 {
        for (browser_pane.tree_rows.items) |row| if (row.has_children and !row.open and browser_pane.selPathHas(row.fkey)) return row.fkey;
        return null;
    }
    pub fn foldKeyOfPanel(pi: usize) u64 {
        return browser_pane.foldKey(.{ .panel = pi });
    }
    /// The fabrication checks last run: the panels checked (none when
    /// cleared or for another document), and whether out of date.
    pub fn checkedPanels() []const usize {
        if (!app.checksCurrent()) return &.{};
        const out = dvui.currentWindow().arena().alloc(usize, doc.checks.len) catch return &.{};
        for (doc.checks, out) |ck, *o| o.* = ck.panel;
        return out;
    }
    pub fn checkReport(panel: usize) ?layout.check.Report {
        if (!app.checksCurrent()) return null;
        for (doc.checks) |ck| if (ck.panel == panel) return ck.report;
        return null;
    }
    pub fn checksOutOfDate() bool {
        return app.checksStale();
    }
    /// A plan's last checks: per operation and part.
    pub fn planChecks(id: layout.model.ObjectId) []const manufacture_view.OpChecked {
        return if (manufacture_view.planChecksFor(id)) doc.plan_checks else &.{};
    }
    /// How many parts are open, and the current one's name.
    pub fn partCount() usize {
        return @intFromBool(doc.part_open);
    }
    pub fn partName_() []const u8 {
        return doc.state.file_name;
    }
    /// The active view's kind, and what it shows.
    pub fn activeView() docviews.View {
        return app.vl.views[app.vl.active];
    }
    /// Whether the active view shows its plan in 3D, through OCCT.
    pub fn view3dOn() bool {
        return app.vl.views[app.vl.active].solid;
    }
    /// Where point `p` of what the active view shows in 3D is on the screen.
    pub fn toScreen3d(p: [3]f64) dvui.Point.Physical {
        const cam = @import("view3d/camera3d.zig");
        const c = cam.cams[app.vl.active];
        return @import("view3d/beads.zig").screen(p, @import("finishes.zig").last_area, c, cam.camAxes(c));
    }
    /// Its camera turned so.
    pub fn turn3d(yaw: f64, pitch: f64) void {
        const c = &@import("view3d/camera3d.zig").cams[app.vl.active];
        c.yaw = yaw;
        c.pitch = pitch;
    }
    /// The bounds of plan `id`'s mesh, as built; null: not yet.
    pub fn planBox(id: layout.model.ObjectId) ?[2][3]f32 {
        const sl = @import("view3d/mesh_jobs.zig").sourceMesh(.{ .plan = id }, 0.05, null) orelse return null;
        if (sl.failed != null or sl.mesh.pos.len == 0) return null;
        const b = (geom.TriMesh{ .pos = sl.mesh.pos }).bounds();
        return .{ b.lo, b.hi };
    }
    /// The finishes of plan `id` that have no effect.
    pub fn lostFinishes(id: layout.model.ObjectId) []const layout.model.manufacture.Warning {
        return @import("finishes.zig").findLost(dvui.currentWindow().arena(), id) catch &.{};
    }
    /// How many of its plan's operations view `v` shows done (null: all).
    pub fn planStep(v: u8) ?usize {
        return @import("sequence.zig").doneIn(v);
    }
    /// How many things of plan `id` are past a machine's bed or a sheet.
    pub fn planLimits(id: layout.model.ObjectId) usize {
        const m = model();
        const all = @import("beds.zig").findLimits(dvui.currentWindow().arena(), m.plans.items[m.planIndex(id) orelse return 0].*) catch return 0;
        return all.len;
    }
    /// How many windows (splits) the view area has.
    pub fn windowCount() usize {
        var n: usize = 0;
        for (app.vl.nodes) |nd| {
            if (nd.used and !nd.split) n += 1;
        }
        return n;
    }
    /// How many tabs the active view's window has.
    pub fn activeTabs() usize {
        const leaf = app.vl.leafOf(app.vl.active) orelse return 0;
        return app.vl.nodes[leaf].tab_count;
    }
    /// Another legend sheet over the first one's keys, named `name`.
    pub fn makeSheetLikeFirst(name: []const u8) bool {
        if (doc.state.model.sheets.items.len == 0) return false;
        const m = &doc.state.model;
        // Its keys: the first panel's.
        const scope = if (m.panels.items.len > 0) m.panels.items[0].id else return false;
        _ = app.act(.makeSheet, .{ name, scope }) catch return false;
        return true;
    }
    /// An action done as the app does it, so that undo knows it (an edit
    /// made on `model()` itself is lost when undo replays the history).
    pub fn act(comptime tag: layout.history.Tag, args: layout.history.Args(@tagName(tag))) layout.history.Error!layout.history.Result(@tagName(tag)) {
        return app.act(tag, args);
    }
    /// The sheets' formulas: how many are compiled to Wasm (Castle), and
    /// how many times one ran.
    pub fn formulasCompiled() struct { compiled: usize, ran: usize } {
        const f = &doc.state.model.sheetContext().?.calc.compiled;
        return .{ .compiled = f.count(), .ran = f.ran };
    }
    /// What sheet `i`'s formula in grid cell `row`, `col` shows.
    pub fn formulaShown(i: usize, row: usize, col: usize, buf: []u8) ?[]const u8 {
        return doc.state.model.sheetFormulaShown(i, row, col, buf);
    }
    /// `text` put in sheet `i`'s cell (`setSheetCell`'s row and column).
    pub fn setSheetCell(i: usize, row: usize, col: usize, text: []const u8) !void {
        _ = try app.act(.setSheetCell, .{ doc.state.model.sheets.items[i].id, row, col, text });
    }
    /// Sheet `i` opened as from the Browser (a double-click on it).
    pub fn openSheetFromBrowser(i: usize) void {
        sheet_view.showSheetView(doc.state.model.sheets.items[i].id);
    }
    /// The cell chosen in the sheet shown: grid row `row` (0 its titles),
    /// column `col`.
    pub fn chooseSheetCell(row: usize, col: usize) void {
        doc.sheet_sel.row = row;
        doc.sheet_sel.col = col;
        doc.sheet_sel.anchor = null;
    }
    /// How many views show sheet `i`.
    pub fn sheetViews(i: usize) usize {
        var buf: [docviews.max_views]u8 = undefined;
        return app.vl.viewsOf(.sheet, @backingInt(doc.state.model.sheets.items[i].id), &buf).len;
    }
    /// The split holding the active view's window: its direction (0 side
    /// by side, 1 stacked), share, and whether the active view's window is
    /// its first part; null when there is no split.
    pub fn activeSplit() ?struct { dir: u1, ratio: f32, first: bool } {
        const n = app.vl.splitOf(app.vl.active) orelse return null;
        const nd = app.vl.nodes[n];
        return .{ .dir = @intFromBool(nd.dir == .down), .ratio = nd.ratio, .first = nd.first == app.vl.leafOf(app.vl.active).? };
    }
    /// Whether a split's options are shown.
    pub fn dividerMenuOpen() bool {
        return app.divider_menu != null;
    }
    /// The shown space's layers, bottom first.
    pub fn shownLayers() []const *layout.model.Layer {
        if (doc.shown_space >= doc.state.model.spaces.items.len) return &.{};
        return doc.state.model.spaces.items[doc.shown_space].layers.items;
    }
    /// Layer `li` of the shown space's look.
    pub fn shownLayerLook(li: usize) layout.model.LayerLook {
        return doc.state.model.layerLook(doc.shown_space, li);
    }
    /// Whether the view's own layer named `name` (`grid`, `axes`,
    /// `guides` …) is shown, and how many document layers lie below it
    /// (`maxInt(u16)`: above them all).
    pub fn viewLayer(name: []const u8) ?struct { shown: bool, below: u16 } {
        const v = std.meta.stringToEnum(canvas_layers.ViewLayer, name) orelse return null;
        return .{ .shown = v.shown(), .below = canvas_layers.overlayOf(doc.shown_space, v).below };
    }
    /// The ribbon's drop open: "layers", "shape", "tracks", or "".
    pub fn dropRect() dvui.Rect.Physical {
        return ribbon_pane.drop_rect;
    }
    pub fn dropOpen() []const u8 {
        return if (ribbon_pane.drop_open) |d| @tagName(d) else "";
    }
    /// Whether view `v`'s tab is a preview.
    pub fn isPreview(v: u8) bool {
        return app.view_preview[v];
    }
    /// The active view's index.
    /// Every other tab of the active view closed (a new project's empty
    /// part's tab, when an example opened beside it).
    pub fn closeOtherTabs() void {
        const leaf = app.vl.leafOf(app.vl.active) orelse return;
        while (app.vl.nodes[leaf].tab_count > 1) {
            const tabs = app.vl.nodes[leaf].tabList();
            const other = if (tabs[0] != app.vl.active) tabs[0] else tabs[1];
            app.closeView(other);
        }
    }
    /// Where view `v`'s tab was drawn last.
    pub fn tabRect(v: u8) ?dvui.Rect.Physical {
        return @import("tabs.zig").rectOf(v);
    }
    /// Where the window showing view `v` was drawn, under its tabs.
    pub fn viewBody(v: u8) ?dvui.Rect.Physical {
        return @import("tabs.zig").body[app.vl.leafOf(v) orelse return null];
    }
    pub fn activeIndex() u8 {
        return app.vl.active;
    }
    /// Whether a window's + pop-up is open.
    pub fn addingView() bool {
        return app.tab_add_leaf != null;
    }
    /// The dropdown in the row tagged `tag` takes entry `label` next frame.
    /// A measurement's unit pop-up ("panel.width:unit") takes the unit
    /// written `label` ("in").
    pub fn choose(tag: []const u8, label: []const u8) void {
        if (std.mem.endsWith(u8, tag, ":unit")) {
            if (!accepted.setScriptedUnit(tag[0 .. tag.len - 5], label)) app.test_choice = .{ .tag = tag, .label = label };
            return;
        }
        app.test_choice = .{ .tag = tag, .label = label };
    }
    /// Whether a choice asked for is still waiting (its row not drawn, or
    /// no such entry).
    pub fn choicePending() bool {
        return app.test_choice != null or accepted.script_unit != null;
    }
    /// Canvas point `p` (mm) on the screen (physical pixels), while the
    /// canvas is shown.
    pub fn toScreen(p: geom.Point) ?dvui.Point.Physical {
        const area = if (doc.sketch_edit != null) @import("sketch/paths.zig").sk_last_area else doc.canvas_px orelse return null;
        return doc.state.view.toPx(area, p);
    }
    /// Each pane's mode and where it was drawn, for a test's report.
    pub fn describePanes() void {
        for (app.all_panes) |p| std.debug.print("pane {s}: {s}, size {d}, rect {any}\n", .{ p.id, @tagName(p.mode), p.size, p.rect_px });
    }
    /// The middle of the key named `designator` on the screen, as placed
    /// now (its body's centre).
    pub fn tileCenter(designator: []const u8) ?dvui.Point.Physical {
        const id = doc.state.model.findTile(designator) orelse return null;
        const f = app.findTile(id) orelse return null;
        const b = sheet_view.onSheet(f.parent, f.tile.body);
        return toScreen(.{ .x = (b.x0 + b.x1) / 2, .y = (b.y0 + b.y1) / 2 });
    }
    /// While an expression is edited on the canvas: its objects' boxes
    /// (not fields'), in drawing order (parts before what holds them), as
    /// screen rectangles; and the one chosen's kind.
    pub fn eqBoxes(out: []dvui.Rect.Physical) []dvui.Rect.Physical {
        var n: usize = 0;
        for (doc.state.solved, 0..) |placed, k| {
            const pi = doc.state.model.parentAt(k);
            const o = app.parentOrigin(pi);
            for (placed.labels) |l| {
                _ = eq_edit.eqPiece(pi, l) orelse continue;
                for (l.render.boxes) |b| {
                    if (b.kind == .field or n >= out.len) continue;
                    const bb = eq_edit.boxBounds(b);
                    const p0 = toScreen(.{ .x = bb.x0 + l.origin.x + o.x, .y = bb.y1 + l.origin.y + o.y }) orelse continue;
                    const p1 = toScreen(.{ .x = bb.x1 + l.origin.x + o.x, .y = bb.y0 + l.origin.y + o.y }) orelse continue;
                    out[n] = .{ .x = @min(p0.x, p1.x), .y = @min(p0.y, p1.y), .w = @abs(p1.x - p0.x), .h = @abs(p1.y - p0.y) };
                    n += 1;
                }
            }
        }
        return out[0..n];
    }
    pub fn eqChosenKind() ?glyphic.Kind {
        const c = eq_edit.eqChoice(dvui.currentWindow().arena()) orelse return null;
        return c.kind;
    }
    pub fn shownSpace() usize {
        return doc.shown_space;
    }
    pub fn contextIsCanvas() bool {
        return switch (doc.state.context) {
            .space => |si| si < doc.state.model.spaces.items.len,
            else => false,
        };
    }
    pub fn contextTile() ?[]const u8 {
        return switch (doc.state.context) {
            .tile => |id| doc.state.model.tileConst(id).designator,
            else => null,
        };
    }
    /// The last tile in the document not removed: its designator.
    pub fn lastTile() ?[]const u8 {
        var i = doc.state.model.tiles.items.len;
        while (i > 0) {
            i -= 1;
            if (!doc.state.model.tiles.items[i].removed) return doc.state.model.tiles.items[i].designator;
        }
        return null;
    }
    pub fn contextRegionName() ?[]const u8 {
        return switch (doc.state.context) {
            .region => |r| doc.state.model.nameOf(doc.state.model.regionsIn(r.parent)[r.region]),
            else => null,
        };
    }
    pub fn flowCursor() bool {
        return writing.flow() != null;
    }
    pub fn eqEditing() bool {
        return writing.expression() != null;
    }
    pub fn eqPicking() bool {
        const q = writing.expression() orelse return false;
        return q.head != null;
    }
    pub fn eqMeasured() bool {
        const q = writing.expression() orelse return false;
        const m = eq_edit.eq_measure orelse return false;
        return m.of.offset == q.offset and std.meta.eql(m.of.head, q.head) and std.meta.eql(m.of.head_end, q.head_end);
    }
    /// A point just inside tile `designator`'s outline (its left edge's
    /// middle): pointing there selects the tile, not its content.
    pub fn tileEdge(designator: []const u8) ?dvui.Point.Physical {
        const id = doc.state.model.findTile(designator) orelse return null;
        const f = app.findTile(id) orelse return null;
        const b = sheet_view.onSheet(f.parent, f.tile.body);
        return toScreen(.{ .x = b.x0 + 0.3 * canvas_tracks.edgeMm(), .y = (b.y0 + b.y1) / 2 });
    }
    /// The screen box of tile `designator`'s first slot text set.
    pub fn anySlotRect(designator: []const u8) ?dvui.Rect.Physical {
        const id = doc.state.model.findTile(designator) orelse return null;
        for (doc.state.solved, 0..) |placed, pk| for (placed.labels) |l| {
            if (l.tile == null or l.tile.? != id) continue;
            const b = canvas_tracks.labelBox(doc.state.model.parentAt(pk), l);
            const p0 = toScreen(.{ .x = b.x0, .y = b.y1 }) orelse return null;
            const p1 = toScreen(.{ .x = b.x1, .y = b.y0 }) orelse return null;
            return .{ .x = @min(p0.x, p1.x), .y = @min(p0.y, p1.y), .w = @abs(p1.x - p0.x), .h = @abs(p1.y - p0.y) };
        };
        return null;
    }
    /// The screen box of tile `designator`'s slot `slot`'s text.
    pub fn slotRect(designator: []const u8, slot: []const u8) ?dvui.Rect.Physical {
        const id = doc.state.model.findTile(designator) orelse return null;
        const tracks = doc.state.model.prototypeOf(id).tracks.items;
        const k = for (tracks, 0..) |t, i| {
            if (std.mem.eql(u8, t.name, slot)) break i;
        } else return null;
        for (doc.state.solved, 0..) |placed, pk| for (placed.labels) |l| {
            if (l.tile == null or l.tile.? != id or l.slot != k) continue;
            const b = canvas_tracks.labelBox(doc.state.model.parentAt(pk), l);
            const p0 = toScreen(.{ .x = b.x0, .y = b.y1 }) orelse return null;
            const p1 = toScreen(.{ .x = b.x1, .y = b.y0 }) orelse return null;
            return .{ .x = @min(p0.x, p1.x), .y = @min(p0.y, p1.y), .w = @abs(p1.x - p0.x), .h = @abs(p1.y - p0.y) };
        };
        return null;
    }
    pub fn screenOf(x: f64, y: f64) ?dvui.Point.Physical {
        return toScreen(.{ .x = x, .y = y });
    }
    pub fn guides() []const *layout.model.Guide {
        if (doc.shown_space >= doc.state.model.spaces.items.len) return &.{};
        return doc.state.model.spaces.items[doc.shown_space].guides.items;
    }
    /// Construction line `i` of the shown space's position.
    pub fn guideAt(i: usize) geom.Point {
        return doc.state.model.placeOf(guides()[i].id);
    }
    pub fn boundaryMode() bool {
        return canvas_snap.boundary_mode;
    }
    pub fn setBoundaryMode(on: bool) void {
        canvas_snap.boundary_mode = on;
    }
    /// A point just inside panel `name`'s left edge, mid-height.
    pub fn panelEdge(name: []const u8) ?dvui.Point.Physical {
        const pi = panelNamed(name) orelse return null;
        const b = doc.state.model.faceBox(pi);
        return toScreen(.{ .x = b.x0 + 0.3 * canvas_tracks.edgeMm(), .y = (b.y0 + b.y1) / 2 });
    }
    pub fn handleCount() usize {
        var hb: [8]canvas_select.Handle = undefined;
        return canvas_select.resizeHandles(&hb);
    }
    /// The screen x of the left edges of glyphs `from` to `to` (exclusive,
    /// counting from 0 in drawing order) of tile `designator`'s slot `slot`.
    pub fn slotGlyphs(designator: []const u8, slot: []const u8, from: usize, to: usize) ?[3]f32 {
        const id = doc.state.model.findTile(designator) orelse return null;
        const tracks = doc.state.model.prototypeOf(id).tracks.items;
        const k = for (tracks, 0..) |t, i| {
            if (std.mem.eql(u8, t.name, slot)) break i;
        } else return null;
        var out: [3]f32 = undefined;
        for (doc.state.solved, 0..) |placed, pk| for (placed.labels) |l| {
            if (l.tile == null or l.tile.? != id or l.slot != k) continue;
            const o = app.parentOrigin(doc.state.model.parentAt(pk));
            var n: usize = 0;
            for (l.render.items) |it| switch (it) {
                .glyph => |gl| {
                    if (n >= from and n < to and n - from < out.len) {
                        const p = toScreen(.{ .x = gl.transform.e + l.origin.x + o.x, .y = l.origin.y + o.y }) orelse return null;
                        out[n - from] = p.x;
                    }
                    n += 1;
                },
                else => {},
            };
            return out;
        };
        return null;
    }
    pub fn hoverKind() ?[]const u8 {
        return if (doc.hover_target) |t| @tagName(t) else null;
    }
    pub fn eqText() ?[]const u8 {
        const q = writing.expression() orelse return null;
        return eq_edit.eqContent(q);
    }
    pub fn promptOpen() bool {
        return app.filePromptOpen() or app.contention != null or app.leave_prompt != null or app.recovery != null;
    }
    /// As opening a file whose save did not finish does.
    pub fn askPendingSave(path: []const u8) void {
        app.pending_transfer = doc.state.gpa.dupe(u8, path) catch null;
    }
    pub fn askPendingSaveOpen() bool {
        return app.pending_transfer != null;
    }
    /// As opening a read-only file does.
    pub fn sayReadOnly(name: []const u8) void {
        app.noteReadOnly(name);
    }
    pub fn canvasHasKeyboard() bool {
        return if (flow_view.caret.canvas_id) |id| dvui.focusedWidgetId() == id else false;
    }
    pub fn selectionCount() usize {
        return doc.selection.items.len;
    }
    pub fn panelEditing() bool {
        return doc.panel_edit != null;
    }
    pub fn toolName() []const u8 {
        return @tagName(doc.state.tool);
    }
    pub fn canvasRect() ?dvui.Rect.Physical {
        return doc.canvas_px;
    }
    pub fn contextName() []const u8 {
        return @tagName(doc.state.context);
    }
    /// The paragraph rules placed in the parent shown.
    pub fn placedRules() usize {
        const p = app.shownParent() orelse return 0;
        return if (app.placedOf(p)) |pl| pl.rules.len else 0;
    }
    /// The boxes of the labels placed in the parent shown (text in tracks
    /// and on tiles), mm.
    pub fn placedLabelBoxes() []const geom.Box {
        const p = app.shownParent() orelse return &.{};
        const pl = app.placedOf(p) orelse return &.{};
        const out = dvui.currentWindow().arena().alloc(geom.Box, pl.labels.len) catch return &.{};
        for (pl.labels, out) |l, *o| o.* = l.box;
        return out;
    }
    /// The example named `name` opened (`openNamed`).
    pub fn openNamed(name: []const u8) void {
        app.openNamed(name);
    }
    /// A track of three rows on the shown canvas, right of what it holds:
    /// text, an equation and text in the first two, the cursor in it; where
    /// it starts (its first row's top left).
    pub fn addTextTrack() !geom.Point {
        const pi = app.shownParent() orelse return error.NoCanvas;
        const held = canvas_view.spaceExtents();
        const at: geom.Point = if (held.isEmpty()) .{ .x = 0, .y = 30 } else .{ .x = held.x1 + 20, .y = held.y1 };
        const style = try app.labelStyle();
        const pitch = 6;
        const r = try app.act(.addTracks, .{ pi, .{ .name = "Text", .origin = at, .style = style, .count = 3, .length = 60.0 / @as(f64, pitch), .pitch = pitch } });
        const runs = [_]layout.model.Run{
            .{ .content = "A circle of diameter $d$ has area " },
            .{ .content = "A = \\frac{\\pi d^2}{4}", .equation = true },
            .{ .content = " in $\\mathrm{mm}^2$." },
        };
        for (runs, 0..) |piece, k| {
            var of = piece;
            of.style = doc.state.model.refFor(layout.model.TextStyle, style);
            try app.act(.insertRun, .{ pi, r, k, of });
        }
        doc.state.context = .{ .region = .{ .parent = pi, .region = r } };
        writing.put(.{ .parent = pi, .region = r, .index = 1 });
        doc.state.view.fit = .{ .x0 = at.x - 5, .y0 = at.y - 25, .x1 = at.x + 65, .y1 = at.y + 5 };
        return at;
    }
    pub fn objectsMenuOpen() bool {
        return canvas_pointer.constrain_objects_menu;
    }
    pub fn constraintPromptOpen() bool {
        return doc.constrain_prompt != null;
    }
    pub fn pickConstraint(i: usize) void {
        canvas_dims.pickConstraint(doc.state.model.constraints.items[i].id);
    }

    pub fn constraintAt(i: usize) layout.model.Constraint {
        return doc.state.model.constraints.items[i].*;
    }
    pub fn constraintCount() usize {
        return doc.state.model.constraints.items.len;
    }
    /// The box of the object at name path `path`, in its parent's frame.
    pub fn boxAt(path: []const u8) ?geom.Box {
        const ref = doc.state.model.resolve(path) orelse return null;
        return constrain.boxOf(&doc.state.model, canvas_levels.objectOfContext(app.contextOfRef(ref) orelse return null) orelse return null);
    }
    /// Chooses the objects at name paths `paths` together, as Ctrl-clicks
    /// do. False when one has no such name.
    pub fn chooseAll(paths: []const []const u8) bool {
        doc.selection.clearRetainingCapacity();
        for (paths) |path| {
            const ref = doc.state.model.resolve(path) orelse return false;
            const id = canvas_levels.objectOfContext(app.contextOfRef(ref) orelse return false) orelse return false;
            doc.selection.append(doc.state.gpa, id) catch return false;
        }
        writing.leave();
        doc.state.context = .selection;
        dvui.refresh(null, @src(), null);
        return true;
    }
    /// Imports the SVG file at `path` as a figure, as File, Import figure
    /// does; its index, null when nothing was imported.
    /// The document's figures' names, in the Browser's order.
    pub fn figureNames(a: std.mem.Allocator) ![]const []const u8 {
        const out = try a.alloc([]const u8, doc.state.model.figures.items.len);
        for (doc.state.model.figures.items, out) |f, *n| n.* = doc.state.model.nameOf(f);
        return out;
    }
    pub fn importFigureFile(path: []const u8) ?usize {
        const n = doc.state.model.figures.items.len;
        figure_props.importFigure(path);
        files.finish();
        return if (doc.state.model.figures.items.len > n) n else null;
    }
    // Scripting by name (decided 2026-11-20): objects by name path, UI
    // elements by id (see "Element ids"), through the paths a person's
    // input takes. Each takes effect in the next frame.

    /// Makes the object at name path `path` the context, as choosing it in
    /// the Browser does. False when nothing has that name.
    /// The part's fonts and 3D references looked for beside `path` (as an
    /// example opened as untitled: `doc.fonts_from`).
    pub fn besideFile(path: []const u8) void {
        if (doc.fonts_from) |f| doc.state.gpa.free(f);
        doc.fonts_from = doc.state.gpa.dupe(u8, path) catch null;
        doc.doc_fonts_loaded = false;
    }
    pub fn select(path: []const u8) bool {
        const ref = doc.state.model.resolve(path) orelse return false;
        const ctx = app.contextOfRef(ref) orelse return false;
        writing.leave();
        doc.state.context = ctx;
        dvui.refresh(null, @src(), null);
        return true;
    }
    /// Puts the flow cursor at item `index` of the flow of the track (or
    /// the flow) at `path`, the track made the context. False when the
    /// path names neither, or the flow is shorter.
    pub fn cursor(path: []const u8, index: usize) bool {
        const ref = doc.state.model.resolve(path) orelse return false;
        const t: layout.model.TrackRef = switch (ref) {
            .region => |r| .{ .parent = r.parent, .region = r.region },
            .flow => |id| blk: {
                const fi = doc.state.model.flowIndex(id) orelse return false;
                const f = doc.state.model.flows.items[fi];
                if (f.trackCount() == 0) return false;
                const tr = doc.state.model.trackById(f.trackAt(0)) orelse return false;
                break :blk tr;
            },
            else => return false,
        };
        const head = doc.state.model.threadHead(t.parent, t.region);
        if (index > doc.state.model.flowItems(head.parent, head.region).len) return false;
        doc.state.context = .{ .region = .{ .parent = t.parent, .region = t.region } };
        writing.put(.{ .parent = head.parent, .region = head.region, .index = index });
        dvui.refresh(null, @src(), null);
        return true;
    }
    /// One step down the discovery path: the groups and elements directly
    /// in group `group` ("" for the top), each with whether it is on
    /// screen now and where (from the last frame drawn).
    pub const Discovered = struct { child: elements.Child, shown: bool, rect: dvui.Rect.Physical = .{} };
    pub fn discover(group: []const u8, out: []Discovered) []Discovered {
        var buf: [128]elements.Child = undefined;
        const kids = elements.children(group, &buf);
        const n = @min(kids.len, out.len);
        for (kids[0..n], out[0..n]) |c, *f| {
            f.* = .{ .child = c, .shown = false };
            if (c.group) {
                // A group is shown when any element in it is.
                var it = dvui.currentWindow().tags.map.iterator();
                while (it.next()) |e| {
                    if (!std.mem.startsWith(u8, e.key_ptr.*, c.id) or e.key_ptr.len <= c.id.len or e.key_ptr.*[c.id.len] != '.') continue;
                    if (dvui.tagGet(e.key_ptr.*)) |d| if (d.visible) {
                        f.shown = true;
                    };
                }
            } else if (dvui.tagGet(c.id)) |d| {
                f.shown = d.visible;
                f.rect = d.rect;
            }
        }
        return out[0..n];
    }
    /// Gives the field with id `id` the text `text`, as if typed there and
    /// accepted.
    pub fn setField(id: []const u8, text: []const u8) void {
        accepted.setScripted(id, text);
        dvui.refresh(null, @src(), null);
    }
    /// Whether a field is still to take a script's text (it was not drawn).
    pub fn fieldPending() bool {
        return accepted.script != null;
    }
    /// Whether the field given a script's text last refused it.
    pub fn fieldRefused() bool {
        return accepted.script_refused;
    }
    /// Presses the button, menu item, tool or checkbox with id `id`.
    pub fn press(id: []const u8) void {
        const n = @min(id.len, app.scripted_press_buf.len);
        @memcpy(app.scripted_press_buf[0..n], id[0..n]);
        app.scripted_press = app.scripted_press_buf[0..n];
        dvui.refresh(null, @src(), null);
    }
    /// The registry's button actions with no handler (none should be).
    pub fn unhandledButtons(out: [][]const u8) [][]const u8 {
        var n: usize = 0;
        for (elements.button_actions) |name| if (!app.buttonHandled(name)) {
            if (n < out.len) out[n] = name;
            n += 1;
        };
        return out[0..@min(n, out.len)];
    }
    /// A press asked for and not taken, given up.
    pub fn cancelPress() void {
        app.scripted_press = null;
    }
    /// Whether a press asked for is still waiting (nothing with its id was
    /// drawn).
    pub fn pressPending() bool {
        return app.scripted_press != null;
    }
    /// Runs the app's action named `name` (file.save, edit.undo, view.…)
    /// with `arg`, as its menu item or key does. False when no such action
    /// or it cannot be done now.
    pub fn run(name: []const u8, arg: i32) bool {
        for (0..keymap.R.action_count) |k| {
            const a: keymap.ActionId = @intCast(k);
            if (std.mem.eql(u8, keymap.R.actionName(a), name)) return app.runAction(.{ .action = a, .arg = arg });
        }
        return false;
    }

    /// The keyboard leaves whatever field has it, at the next frame's
    /// start, as a click elsewhere or Tab would take it away.
    pub fn leaveField() void {
        app.leave_field = true;
    }
    /// The undo history's length, in steps.
    pub fn undoSteps() usize {
        return doc.hist.log.items.len;
    }
    /// The log's messages, oldest first (messages.zig).
    pub fn logEntries() []const messages.Entry {
        return app.msg_log.entries.items;
    }
    /// The problems found (a check's, with their fixes): their kinds'
    /// names, for tests.
    pub fn problemCount() usize {
        return doc.problems.len;
    }
    /// Opens problem `i`'s fixes pop-up, as a right-click on it does.
    pub fn openProblem(i: usize) void {
        app.problem_menu = .{ .key = doc.problems[i].key, .from = .{ .x = 100, .y = 100, .w = 1, .h = 1 } };
        app.problem_menu_frame = 0;
    }
    pub fn fontsWindowOpen() bool {
        return fontwin.open;
    }
    /// The log pane pinned in (`on`) or sent out.
    pub fn showLog(on: bool) void {
        if (app.log_pane.mode != .auto) app.log_pane.mode = .auto;
        ghost_pane.setPinned(&app.all_panes, &app.log_pane, on);
    }
    /// Grid `gi` of panel `pi`'s point at `col`, `row` on the screen.
    pub fn gridPoint(pi: usize, gi: usize, col: u32, row: u32) ?dvui.Point.Physical {
        const p: Parent = .{ .panel = pi };
        return toScreen(canvas_select.inSpace(p, doc.state.model.gridPoint(p, gi, @floatFromInt(col), @floatFromInt(row))));
    }
    /// Cell `r`, `c` of sheet `id` on the screen, in the active view.
    pub fn cellRect(id: layout.model.ObjectId, r: usize, c: usize) ?dvui.Rect.Physical {
        var arena: std.heap.ArenaAllocator = .init(doc.state.gpa);
        defer arena.deinit();
        return sheet_view.view.cellOnScreen(arena.allocator(), id, r, c);
    }
    pub fn panelNamed(name: []const u8) ?usize {
        for (doc.state.model.panels.items, 0..) |p, i| if (std.mem.eql(u8, doc.state.model.nameOf(p), name)) return i;
        return null;
    }
    /// The view centred on tile `designator`, at `ppm` px/mm.
    pub fn centreOnTile(designator: []const u8, ppm: f64) void {
        const id = doc.state.model.findTile(designator) orelse return;
        const f = app.findTile(id) orelse return;
        const b = sheet_view.onSheet(f.parent, f.tile.body);
        setView((b.x0 + b.x1) / 2, (b.y0 + b.y1) / 2, ppm);
        dvui.refresh(null, @src(), null);
    }
    /// Where the active canvas looks: centre (mm) and zoom (px/mm).
    pub fn viewNow() struct { cx: f64, cy: f64, ppm: f64 } {
        return .{ .cx = doc.state.view.cx, .cy = doc.state.view.cy, .ppm = doc.state.view.ppm };
    }
    /// The canvas's clear part (what pinned panes leave), and the context's
    /// box on screen when it has a place of its own: for checking reveals.
    pub fn canvasClear() ?dvui.Rect.Physical {
        return if (doc.canvas_free) |cf| cf.free else null;
    }
    pub fn contextOnScreen() ?dvui.Rect.Physical {
        const b = app.revealBox() orelse return null;
        const cf = doc.canvas_free orelse return null;
        return doc.state.view.rect(cf.area, b);
    }
    /// The flow editor's last line, as the caret goes by them and as shown.
    pub const flowEditorLines = flow_view.view.galleyLastLines;
    /// The caret's stop in the flow it is in, on the lines shown.
    pub fn caretStop() ?struct { line: usize, along: f64 } {
        const c = writing.flow() orelse return null;
        const sts = flow_view.caret.shownStops(c.parent, c.region);
        const k = flow_view.stopAt(sts, c.index, c.offset) orelse return null;
        return .{ .line = sts[k].segment, .along = sts[k].along };
    }
    /// The flow cursor's box on screen, if there is one.
    pub fn cursorOnScreen() ?dvui.Rect.Physical {
        const c = writing.flow() orelse return null;
        const b = app.cursorBox(c) orelse return null;
        const cf = doc.canvas_free orelse return null;
        return doc.state.view.rect(cf.area, b);
    }
    /// Where the active view (a manufacturing view) looks.
    pub fn setActiveLook(cx: f64, cy: f64, ppm: f64) void {
        app.vl.views[app.vl.active].cx = cx;
        app.vl.views[app.vl.active].cy = cy;
        app.vl.views[app.vl.active].ppm = ppm;
    }
    pub fn setView(cx: f64, cy: f64, ppm: f64) void {
        doc.state.view.cx = cx;
        doc.state.view.cy = cy;
        doc.state.view.ppm = ppm;
        doc.state.view.fit = null;
    }
    pub fn history() *layout.history.History {
        return &doc.hist;
    }
    pub fn partOpen() bool {
        return doc.part_open;
    }
    pub fn statusText() []const u8 {
        return doc.state.status;
    }
};
