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
const canvas_panel_edit = @import("panel_edit.zig");
const canvas_images = @import("images.zig");
const canvas_figures = @import("figures.zig");

/// A drag on empty canvas drawing out an area to select (in `state.drag`).
pub var band_drag = false;

/// The container context `c` is, if it is one.
pub fn objectOfContext(c: app.Context) ?layout.model.ObjectId {
    const id = switch (c) {
        .panel => |pi| if (pi < doc.state.model.panels.items.len) doc.state.model.panels.items[pi].id else return null,
        .region => |r| doc.state.model.idAt(.{ .region = .{ .parent = r.parent, .index = r.region } }),
        .row => |r| doc.state.model.idAt(.{ .region = .{ .parent = r.parent, .index = r.region } }),
        .art => |l| doc.state.model.idAt(.{ .art = .{ .panel = l.panel, .index = l.index } }),
        .group => |g| g,
        .image => |im| if (canvas_images.imageAt(im.space, im.index)) |image| image.id else return null,
        .figure_place => |fc| if (canvas_figures.figurePlaceAt(fc.space, fc.index)) |fp| fp.id else return null,
        else => return null,
    };
    return if (id == .none) null else id;
}

/// The context that shows container `id`: the panel holding it, for a
/// panel; else the selection.
pub fn contextOfObject(id: layout.model.ObjectId) app.Context {
    for (doc.state.model.panels.items, 0..) |p, pi| if (p.id == id) return .{ .panel = pi };
    for (doc.state.model.spaces.items, 0..) |sp, si| for (sp.figure_places.items, 0..) |fp, k| if (fp.id == id) return .{ .figure_place = .{ .space = si, .index = k } };
    return .selection;
}

/// The container `id` sits in (a track's or line art's panel), if any.
pub fn parentObject(id: layout.model.ObjectId) ?layout.model.ObjectId {
    if (doc.state.model.group(id) != null) return null;
    const pr = constrain.parentOf(&doc.state.model, id) orelse return null;
    return switch (pr) {
        .panel => |pi| if (pi < doc.state.model.panels.items.len) doc.state.model.panels.items[pi].id else null,
        .space => null,
    };
}

// Levels (decided 2026-11-20): Ctrl+< goes one level out, Ctrl+> one in
// (the keys < and > are on, Shift or not: Ctrl+, and Ctrl+. on a US
// layout). Out from in: an object chosen in an expression; the expression
// typed in (a tile's slot, a run); a track's content (the flow cursor);
// the container itself, a tile, a track, a grid, line art (its size and
// place in the properties); the panel holding it; the canvas. In goes back
// the way it came out, else to the first thing inside.

/// What Ctrl+> goes back into: what each Ctrl+< came out of, the last on
/// top. An entry that no longer fits where one is (something else was
/// chosen since) empties the trail.
pub const LevelBack = union(enum) {
    context: app.Context,
    cursor: flow_view.TrackCursor,
    eq: eq_edit.CanvasEq,
};

fn levelPush(b: LevelBack) void {
    if (doc.level_trail_n == doc.level_trail.len) {
        std.mem.copyForwards(LevelBack, doc.level_trail[0 .. doc.level_trail.len - 1], doc.level_trail[1..]);
        doc.level_trail_n -= 1;
    }
    doc.level_trail[doc.level_trail_n] = b;
    doc.level_trail_n += 1;
}

/// The container holding context `c`'s, one level out; null at the top.
pub fn levelParent(c: app.Context) ?app.Context {
    return switch (c) {
        .tile => |id| blk: {
            if (doc.state.model.gridInstanceOf(id)) |g| break :blk .{ .grid = .{ .parent = g.parent, .index = g.grid } };
            const f = app.findTile(id) orelse break :blk null;
            if (!doc.state.model.hasParent(f.parent)) break :blk null;
            // The track it lies in: the segment of its flow that placed it,
            // which may be a later track of the thread than the flow's first.
            if (app.placedOf(f.parent)) |pl| for (pl.tracks) |tr| {
                if (tr.region == f.tile.region and tr.track == f.tile.row and tr.flow_parent.eql(f.parent)) break :blk .{ .region = .{ .parent = tr.parent, .region = tr.member } };
            };
            if (f.tile.region < doc.state.model.regionsIn(f.parent).len) break :blk .{ .region = .{ .parent = f.parent, .region = f.tile.region } };
            break :blk app.parentContext(f.parent);
        },
        .region => |r| app.parentContext(r.parent),
        .row => |r| .{ .region = .{ .parent = r.parent, .region = r.region } },
        .art => |l| .{ .panel = l.panel },
        .grid => |g| app.parentContext(g.parent),
        .panel => |pi| blk: {
            if (pi >= doc.state.model.panels.items.len or doc.state.model.spaces.items.len == 0) break :blk null;
            break :blk .{ .space = doc.state.model.spaceOf(pi) };
        },
        .space => null,
        .group, .selection, .image, .view, .sketch => blk: {
            const sp: usize = switch (c) {
                .image => |im| im.space,
                .view => |v| v.space,
                .sketch => |k| k.space,
                else => doc.shown_space,
            };
            break :blk if (sp < doc.state.model.spaces.items.len) .{ .space = sp } else null;
        },
        .worksheet => null,
        else => null,
    };
}

/// The first thing inside context `c`, one level in: a canvas's first
/// panel, a panel's first track (else grid, else line art), a grid's first
/// tile; null when there is none (a track goes in to its content, not
/// here).
fn levelFirstChild(c: app.Context) ?app.Context {
    switch (c) {
        .worksheet, .file => {
            if (doc.state.model.panels.items.len > 0) return .{ .panel = 0 };
            return null;
        },
        .space => |si| {
            if (si >= doc.state.model.spaces.items.len) return null;
            for (0..doc.state.model.panels.items.len) |qi| if (doc.state.model.spaceOf(qi) == si) return .{ .panel = qi };
            // Content layouts straight on the workspace.
            const sp = doc.state.model.spaces.items[si];
            if (sp.regions.items.len > 0) return .{ .region = .{ .parent = .{ .space = si }, .region = 0 } };
            if (sp.grids.items.len > 0) return .{ .grid = .{ .parent = .{ .space = si }, .index = 0 } };
            return null;
        },
        .panel => |pi| {
            if (pi >= doc.state.model.panels.items.len) return null;
            const p = doc.state.model.panels.items[pi];
            if (p.regions.items.len > 0) return .{ .region = .{ .parent = .{ .panel = pi }, .region = 0 } };
            if (p.grids.items.len > 0) return .{ .grid = .{ .parent = .{ .panel = pi }, .index = 0 } };
            if (p.art.items.len > 0) return .{ .art = .{ .panel = pi, .index = 0 } };
            return null;
        },
        .grid => |g| {
            if (!doc.state.model.hasParent(g.parent) or g.index >= doc.state.model.gridsIn(g.parent).len) return null;
            for (doc.state.model.gridsIn(g.parent)[g.index].instances.items) |inst| return .{ .tile = inst.tile };
            return null;
        },
        else => return null,
    }
}

pub fn levelSet(c: app.Context) void {
    doc.state.context = c;
    doc.selection.clearRetainingCapacity();
    doc.segment_picks.clearRetainingCapacity();
    canvas_select.hunt_clear();
    doc.last_click = null;
    dvui.refresh(null, @src(), null);
}

/// The status after a level change: where one is now.
pub fn levelStatus() []const u8 {
    if (doc.canvas_eq) |q| return if (q.head != null) "An object chosen: arrows nudge it, Tab the next; ⌃< out, ⌃> in. " else "Its text: type into it; ⌃< out to its container, ⌃> in to an object. ";
    if (doc.track_cursor != null) return "The track's content: the flow cursor; ⌃< out to the track, ⌃> in to the item after the cursor. ";
    return std.fmt.bufPrint(&canvas_select.status_hunt_buf, "{s}: its size and place in the properties; ⌃< out, ⌃> in. ", .{doc.state.context.kindName()}) catch "";
}

/// Ctrl+<: one level out. Whether there was one.
pub fn levelUp() bool {
    if (doc.panel_edit != null) {
        canvas_panel_edit.leavePanelEdit();
        return true;
    }
    if (doc.canvas_eq) |q| {
        if (q.head != null) {
            // An object chosen: what holds it, else back to typing.
            if (!eq_edit.eqOut()) eq_edit.eqRelease();
            return true;
        }
        // Typing: out of the expression, to the tile (or the flow cursor).
        levelPush(.{ .eq = q });
        eq_edit.leaveCanvasEquation();
        if (q.target == .tile_track) levelSet(.{ .tile = q.target.tile_track.tile });
        return true;
    }
    if (doc.track_cursor) |c| {
        // In a track's content: the track itself.
        levelPush(.{ .cursor = c });
        doc.track_cursor = null;
        doc.flow_anchor = null;
        const ctx: app.Context = switch (doc.state.context) {
            .region, .row => doc.state.context,
            else => .{ .region = .{ .parent = c.parent, .region = c.region } },
        };
        levelSet(ctx);
        return true;
    }
    const up = levelParent(doc.state.context) orelse return false;
    levelPush(.{ .context = doc.state.context });
    levelSet(up);
    return true;
}

/// Ctrl+>: one level in. Whether there was one.
pub fn levelDown() bool {
    if (doc.panel_edit != null) return false;
    doc.level_back = if (doc.level_trail_n > 0) doc.level_trail[doc.level_trail_n - 1] else null;
    const taken = levelDownInner();
    // The trail's top used, or no longer fitting: off it (all of it when
    // it did not fit: the way back is lost).
    if (doc.level_trail_n > 0) {
        if (doc.level_back == null) doc.level_trail_n -= 1 else doc.level_trail_n = 0;
    }
    doc.level_back = null;
    return taken;
}

fn levelDownInner() bool {
    if (doc.canvas_eq) |q| {
        // Typing: the object at the caret chosen; chosen: its first part.
        if (q.head == null) return eq_edit.eqChooseAtCaret();
        return eq_edit.eqIn();
    }
    if (doc.track_cursor) |c| {
        // In a track's content: the item after the cursor, a tile chosen
        // or a run's text edited; back where Ctrl+< left, if it left one.
        if (doc.level_back) |b| if (b == .eq) if (b.eq.target == .run) if (b.eq.target.run.parent.eql(c.parent) and b.eq.target.run.region == c.region and eq_edit.eqContent(b.eq) != null) {
            doc.canvas_eq = b.eq;
            eq_edit.canvas_eq_seq += 1;
            doc.level_back = null;
            return true;
        };
        const items = doc.state.model.flowItems(c.parent, c.region);
        if (c.index >= items.len) return false;
        switch (items[c.index].what) {
            .run => |r| {
                doc.flow_anchor = null;
                doc.canvas_eq = .{ .target = .{ .run = .{ .parent = c.parent, .region = c.region, .item = c.index } }, .math = r.equation, .offset = 0 };
                eq_edit.canvas_eq_seq += 1;
                eq_edit.eqMove(@min(c.offset, @as(u32, @intCast(r.content.len))), null);
                return true;
            },
            else => {
                const t = items[c.index].tileOf() orelse return false;
                doc.track_cursor = null;
                levelSet(.{ .tile = t });
                return true;
            },
        }
    }
    // Back the way Ctrl+< came out.
    if (doc.level_back) |b| switch (b) {
        .context => |ctx| if (levelParent(ctx)) |par| if (std.meta.eql(par, doc.state.context)) {
            doc.level_back = null;
            levelSet(ctx);
            return true;
        },
        .cursor => |c| switch (doc.state.context) {
            .region, .row => {
                doc.level_back = null;
                doc.track_cursor = c;
                dvui.refresh(null, @src(), null);
                return true;
            },
            else => {},
        },
        .eq => |q| if (q.target == .tile_track and doc.state.context == .tile and doc.state.context.tile == q.target.tile_track.tile and eq_edit.eqContent(q) != null) {
            doc.level_back = null;
            doc.canvas_eq = q;
            eq_edit.canvas_eq_seq += 1;
            return true;
        },
    };
    switch (doc.state.context) {
        // A tile: its slot's text edited.
        .tile => |id| {
            eq_edit.enterTileTrack(id);
            return doc.canvas_eq != null;
        },
        // A track: its content, the flow cursor at its start.
        .region, .row => {
            const pr: struct { parent: Parent, region: usize } = switch (doc.state.context) {
                .region => |r| .{ .parent = r.parent, .region = r.region },
                .row => |r| .{ .parent = r.parent, .region = r.region },
                else => unreachable,
            };
            const head = doc.state.model.threadHead(pr.parent, pr.region);
            doc.state.context = .{ .region = .{ .parent = pr.parent, .region = pr.region } };
            doc.track_cursor = .{ .parent = head.parent, .region = head.region, .index = 0 };
            dvui.refresh(null, @src(), null);
            return true;
        },
        else => {},
    }
    const down = levelFirstChild(doc.state.context) orelse return false;
    levelSet(down);
    return true;
}
