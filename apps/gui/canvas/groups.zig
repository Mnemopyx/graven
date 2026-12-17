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
const canvas_events = @import("events.zig");
const app = @import("../main.zig");

/// A group's properties: what it holds, and how to move or dissolve it.
pub fn groupProperties(id: layout.model.ObjectId) !void {
    const saved_group = app.pushGroup("group");
    defer app.popGroup(saved_group);
    const g = doc.state.model.group(id) orelse return;
    app.propText("Name", "{s}", .{doc.state.model.nameOf(g)}, 1);
    app.propText("Members", "{d}", .{g.members.items.len}, 2);
    if (doc.state.model.parentGroup(id)) |p| if (doc.state.model.group(p)) |pg| app.propText("In group", "{s}", .{doc.state.model.nameOf(pg)}, 3);
    app.propText("Moves", "{s}", .{"arrow keys, 1 mm, all together"}, 4);
    app.keyButton(@src(), "ungroup", 0, .{ .margin = .{ .y = 8 } });
    // On a panel: Make tile promotes it (its contents the prototype, its
    // place the first tile).
    if (groupPanel(id) != null) app.keyButton(@src(), "make-tile", 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
}

/// The panel every member of group `id` is on, if they are all on one.
fn groupPanel(id: layout.model.ObjectId) ?usize {
    var objs: std.ArrayList(layout.model.ObjectId) = .empty;
    doc.state.model.leaves(id, &objs) catch return null;
    var panel: ?usize = null;
    for (objs.items) |oid| {
        const loc = doc.state.model.locate(oid) orelse return null;
        const pi = switch (loc) {
            .art => |l| l.panel,
            .region => |l| l.parent.panelIndex() orelse return null,
            .panel => return null,
        };
        if (panel) |q| if (q != pi) return null;
        panel = pi;
    }
    return panel;
}

/// Objects picked with Select area: how many, and what can be done with
/// them: group them in place, or move or copy them to another space.
pub fn selectionProperties() !void {
    const saved_group = app.pushGroup("selection");
    defer app.popGroup(saved_group);
    app.propText("Objects", "{d}", .{doc.selection.items.len}, 1);
    // An area drawn inside a panel: what is drawn there may become a tile.
    if (selectedArea() != null) app.keyButton(@src(), "make-tile", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
    if (doc.selection.items.len == 0) return;
    if (doc.selection.items.len == 1) app.propText("Object", "{s}", .{canvas_pointer.objectName(doc.selection.items[0])}, 2);
    // Grouping and moving to a frame are for what is directly in a space.
    const in_space = for (doc.selection.items) |id| {
        if (doc.state.model.group(id) != null) continue;
        const parent = constrain.parentOf(&doc.state.model, id) orelse break false;
        if (parent != .space) break false;
    } else true;
    // Tracks and art on one panel may be grouped too.
    const on_one_panel = !in_space and for (doc.selection.items) |id| {
        const loc = doc.state.model.locate(id) orelse break false;
        const pi: ?usize = switch (loc) {
            .art => |l| l.panel,
            .region => |l| l.parent.panelIndex(),
            .panel => null,
        };
        const first = doc.state.model.locate(doc.selection.items[0]) orelse break false;
        const p0: ?usize = switch (first) {
            .art => |l| l.panel,
            .region => |l| l.parent.panelIndex(),
            .panel => null,
        };
        if (pi == null or p0 == null or pi.? != p0.?) break false;
    } else true;
    if (on_one_panel) app.keyButton(@src(), "group", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
    if (!in_space) return;
    app.keyButton(@src(), "group", 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
    app.keyButton(@src(), "move-to-a-new-frame", 0, .{ .expand = .horizontal });
    app.keyButton(@src(), "copy-to-a-new-frame", 0, .{ .expand = .horizontal });
    for (doc.state.model.spaces.items, 0..) |sp, si| {
        if (si == doc.shown_space or sp.own()) continue;
        var buf: [96]u8 = undefined;
        const text = if (doc.state.model.isCanvas(si)) ui_labels.get("selection.move-to-canvas") else ui_labels.fill(&buf, ui_labels.get("selection.move-to-frame"), .{doc.state.model.nameOf(sp)});
        app.keyButtonText(@src(), text, @intCast(si), .{ .expand = .horizontal, .id_extra = si, .tag = app.uniqueTag(if (doc.state.model.isCanvas(si)) "selection.move-to-canvas" else "selection.move-to-frame") });
    }
}

/// Groups the selection where it is, and makes the group the context.
pub fn groupSelection() void {
    if (doc.selection.items.len == 0) return;
    var nb: [32]u8 = undefined;
    var n: usize = 1;
    for (doc.state.model.spaces.items) |sp| n += sp.groups.items.len;
    _ = &n;
    const name = doc.state.model.freshName(&nb, .{ .space = doc.state.model.spaces.items[doc.shown_space].id }, "Group");
    const g = app.act(.makeGroup, .{ doc.selection.items, name }) catch {
        app.tell("They could not be grouped. ");
        return;
    };
    doc.selection.clearRetainingCapacity();
    doc.state.context = .{ .group = g };
    if (flow_view.caret.canvas_id) |id| dvui.focusWidget(id, null, null);
}

/// Moves (or copies) the selection to space `dest` (a new frame, fitted
/// around it, when null), shows that space, and makes the group the
/// objects arrived as the context, so the next move places them all.
pub fn transferSelection(dest: ?usize, copy: bool) void {
    const items = doc.selection.items;
    if (items.len == 0) return;
    const target = dest orelse blk: {
        var nb: [32]u8 = undefined;
        const name = doc.state.model.nextFrameName(&nb, "Frame");
        const e = selectionExtents();
        const margin = 10.0;
        const edge: ?geom.Box = if (e.isEmpty()) null else .{ .x0 = e.x0 - margin, .y0 = e.y0 - margin, .x1 = e.x1 + margin, .y1 = e.y1 + margin };
        const f = app.act(.addFrame, .{ name, edge }) catch return;
        doc.state.model.spaces.items[f].default_name = true;
        break :blk f;
    };
    const constraints_before = doc.state.model.constraints.items.len;
    var group_size: usize = 0;
    for (items) |id| group_size += idLeafCount(id);
    const g = (if (copy) app.act(.copyToSpace, .{ items, target }) else app.act(.moveToSpace, .{ items, target })) catch {
        app.tell("They could not be moved there. ");
        return;
    };
    var arrived_size: usize = 0;
    if (doc.state.model.findGroup(g)) |at| for (doc.state.model.spaces.items[at.space].groups.items[at.index].members.items) |id| {
        arrived_size += idLeafCount(id);
    };
    const dropped = if (copy) 0 else constraints_before -| doc.state.model.constraints.items.len;
    doc.selection.clearRetainingCapacity();
    doc.track_cursor = null;
    doc.shown_space = target;
    doc.state.context = .{ .group = g };
    // The keyboard goes to the canvas, for the arrow keys.
    if (flow_view.caret.canvas_id) |id| dvui.focusWidget(id, null, null);
    const brought = arrived_size -| group_size;
    doc.state.status = std.fmt.bufPrint(&transfer_status_buf, "Arrived as one group{s}{s}: arrow keys move it into place.{s} ", .{
        if (brought > 0) ", with what is constrained to it" else "",
        if (brought > 0) (std.fmt.bufPrint(&transfer_brought_buf, " ({d} more)", .{brought}) catch "") else "",
        if (dropped > 0) (std.fmt.bufPrint(&transfer_dropped_buf, " {d} constraint{s} on what stayed behind dropped (undo brings them back).", .{ dropped, if (dropped == 1) "" else "s" }) catch "") else "",
    }) catch "Arrived as one group. ";
}

var transfer_status_buf: [256]u8 = undefined;

var transfer_brought_buf: [32]u8 = undefined;

var transfer_dropped_buf: [96]u8 = undefined;

/// How many objects `id` is: 1, or a group's, nested.
fn idLeafCount(id: layout.model.ObjectId) usize {
    if (doc.state.model.findGroup(id)) |at| {
        var n: usize = 0;
        for (doc.state.model.spaces.items[at.space].groups.items[at.index].members.items) |mb| n += idLeafCount(mb);
        return n;
    }
    return 1;
}

/// The selection's extents in its space, from the last solve.
fn selectionExtents() geom.Box {
    var b: geom.Box = .empty;
    for (doc.selection.items) |id| b = b.join(idBox(id));
    return b;
}

/// An object's or a group's extents in its space, from the last solve.
pub fn idBox(id: layout.model.ObjectId) geom.Box {
    if (doc.state.model.group(id)) |g| {
        var b: geom.Box = .empty;
        for (g.members.items) |mb| b = b.join(idBox(mb));
        return b;
    }
    const loc = doc.state.model.locate(id) orelse return .empty;
    return memberBox(loc);
}

/// A member's extents in its space: a panel's outline, line art's shapes,
/// a track's segments.
fn memberBox(mb: layout.model.Member) geom.Box {
    switch (mb) {
        .panel => |pi| return doc.state.model.panels.items[pi].box(doc.state.model.posOf(doc.state.model.panels.items[pi])),
        .art => |l| return sheet_view.onSheet(.{ .panel = l.panel }, doc.state.model.panels.items[l.panel].art.items[l.index].box()),
        .region => |l| {
            var b: geom.Box = .empty;
            if (app.placedOf(l.parent)) |pl| for (pl.tracks) |t| {
                if (t.region == l.index) b = b.join(sheet_view.onSheet(l.parent, t.box));
            };
            return b;
        },
    }
}

/// The area last drawn with Select area when it lay inside one panel: that
/// panel and the area in its frame (Make tile works on it).
pub var select_area: ?struct { panel: usize, box: geom.Box, generation: u64 } = null;

/// The area Select area last drew inside a panel, while it is still what
/// is selected.
pub fn selectedArea() ?struct { panel: usize, box: geom.Box } {
    const sa = select_area orelse return null;
    if (doc.state.context != .selection or sa.generation != doc.doc_generation) return null;
    if (sa.panel >= doc.state.model.panels.items.len) return null;
    return .{ .panel = sa.panel, .box = sa.box };
}

/// Make tile: what is drawn in the selected area on its panel becomes a
/// tile (`makePanelTile`), chosen.
pub fn makeTileFromArea() void {
    const sa = selectedArea() orelse return app.tell("Draw an area inside a panel first (Select area). ");
    var nb: [64]u8 = undefined;
    const name = doc.state.model.freshName(&nb, .prototypes, "Part");
    const t = app.act(.makePanelTile, .{ sa.panel, sa.box, name }) catch |e| {
        app.tell(switch (e) {
            error.NoSuchItem => "Nothing is drawn wholly inside that area. ",
            error.Conflict => "Its sketch has changes not yet accepted: accept or discard them first. ",
            else => "A tile could not be made from that area. ",
        });
        return;
    };
    doc.selection.clearRetainingCapacity();
    select_area = null;
    doc.state.context = .{ .tile = t };
}

/// Select area: what lies wholly inside box `b` in the shown space. A
/// grouped object is picked only with its whole outermost group.
pub fn selectArea(b: geom.Box) void {
    defer doc.state.tool = .select;
    doc.selection.clearRetainingCapacity();
    select_area = null;
    var inside: std.ArrayList(layout.model.ObjectId) = .empty;
    defer inside.deinit(doc.state.gpa);
    for (doc.state.model.panels.items, 0..) |p, pi| {
        if (!app.shownPanel(pi)) continue;
        if (layout.model.within(p.box(doc.state.model.posOf(p)), b)) inside.append(doc.state.gpa, p.id) catch {};
    }
    // The content layouts set straight on the shown workspace.
    if (app.shownParent()) |sp| for (0..doc.state.model.regionsIn(sp).len) |i| {
        const loc: layout.model.Member = .{ .region = .{ .parent = sp, .index = i } };
        const mb = memberBox(loc);
        if (!mb.isEmpty() and layout.model.within(mb, b)) inside.append(doc.state.gpa, doc.state.model.idAt(loc)) catch {};
    };
    for (inside.items) |id| {
        const top = doc.state.model.topLevel(id);
        if (std.mem.indexOfScalar(layout.model.ObjectId, doc.selection.items, top) != null) continue;
        if (top != id and !layout.model.within(idBox(top), b)) continue;
        doc.selection.append(doc.state.gpa, top) catch {};
    }
    // Inside one panel: its tracks wholly inside, and the area kept for
    // Make tile.
    if (doc.selection.items.len == 0) for (doc.state.model.panels.items, 0..) |p, pi| {
        if (!app.shownPanel(pi) or !layout.model.within(b, p.box(doc.state.model.posOf(p)))) continue;
        const o = app.panelOrigin(pi);
        select_area = .{ .panel = pi, .box = .{ .x0 = b.x0 - o.x, .x1 = b.x1 - o.x, .y0 = b.y0 - o.y, .y1 = b.y1 - o.y }, .generation = doc.doc_generation };
        const par: Parent = .{ .panel = pi };
        for (0..doc.state.model.regionsIn(par).len) |i| {
            const loc: layout.model.Member = .{ .region = .{ .parent = par, .index = i } };
            const mb = memberBox(loc);
            if (!mb.isEmpty() and layout.model.within(mb, b)) doc.selection.append(doc.state.gpa, doc.state.model.idAt(loc)) catch {};
        }
        doc.state.context = .selection;
        doc.track_cursor = null;
        if (doc.selection.items.len == 0) app.tell("An area on the panel: Make tile (Properties) makes what is drawn in it a tile. ");
        return;
    };
    doc.state.context = if (doc.selection.items.len > 0) .selection else if (app.shownParent() != null) .{ .space = doc.shown_space } else .worksheet;
    doc.track_cursor = null;
    if (doc.selection.items.len == 0) app.tell("Nothing lies wholly inside that area. ");
}

/// The outermost group holding what context `c` names, if it is grouped.
pub fn groupOf(c: app.Context) ?layout.model.ObjectId {
    const loc: layout.model.Member = switch (c) {
        .panel => |pi| .{ .panel = pi },
        .art => |l| .{ .art = .{ .panel = l.panel, .index = l.index } },
        .region => |r| .{ .region = .{ .parent = r.parent, .index = r.region } },
        else => return null,
    };
    const id = doc.state.model.idAt(loc);
    const top = doc.state.model.topLevel(id);
    return if (top == id) null else top;
}

/// Moves the selected group 1 mm the way an arrow points.
pub fn moveGroupKey(code: dvui.enums.Key) bool {
    const g = switch (doc.state.context) {
        .group => |g| g,
        else => return false,
    };
    const d: geom.Point = switch (code) {
        .up => .{ .x = 0, .y = canvas_events.nudge_mm },
        .down => .{ .x = 0, .y = -canvas_events.nudge_mm },
        .left => .{ .x = -canvas_events.nudge_mm, .y = 0 },
        .right => .{ .x = canvas_events.nudge_mm, .y = 0 },
        else => return false,
    };
    app.actM(app.mergeKey(.{ "moveGroupKey", doc.state.context }), .moveGroup, .{ g, d.x, d.y }) catch return false;
    return true;
}

/// Outlines what the selection or the selected group holds.
pub fn drawPicked(area: dvui.Rect.Physical) void {
    switch (doc.state.context) {
        // Drawn whatever the context (see drawSelection).
        .selection => {},
        // Its members, each by its own boundary: no box round the group
        // (the owner, 2026-12-01: nothing is bounded unasked).
        .group => |g| {
            const grp = doc.state.model.group(g) orelse return;
            canvas_pointer.drawGroupMembers(area, grp.members.items, 0);
        },
        else => {},
    }
}

/// This operation's buttons (each an action's effect on the context).
pub const handlers = [_]app.ButtonHandler{
    // The selection.
    app.handler("selection.make-tile", struct {
        fn f(_: i32) void {
            makeTileFromArea();
        }
    }.f),
    app.handler("group.make-tile", struct {
        fn f(_: i32) void {
            const g = switch (doc.state.context) {
                .group => |g| g,
                else => return,
            };
            var nb: [64]u8 = undefined;
            const gname = if (doc.state.model.group(g)) |gr| doc.state.model.nameOf(gr) else "Part";
            const name = doc.state.model.freshOrSame(&nb, .prototypes, gname, "Part");
            const t = app.act(.makeTileFromGroup, .{ g, name }) catch |e| {
                app.tell(switch (e) {
                    error.WrongKind => "Only a group of a panel's own line art and plain tracks, all on one panel, can be made a tile. ",
                    error.BadJoin => "One of its tracks shares its flow with another: unthread it first. ",
                    else => "A tile could not be made from that group. ",
                });
                return;
            };
            doc.state.context = .{ .tile = t };
        }
    }.f),
    app.handler("tile.explode", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .tile => |t| t,
                else => return,
            };
            const g = app.act(.explodePanelTile, .{id}) catch return app.tell("It could not be exploded. ");
            doc.state.context = .{ .group = g };
        }
    }.f),
    app.handler("tile.place-another", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .tile => |t| t,
                else => return,
            };
            const at = doc.state.model.panelTileOf(id) orelse return;
            const pt = doc.state.model.panels.items[at.panel].tiles.items[at.index];
            const proto = doc.state.model.prototypeOf(id);
            const w = if (proto.on_panel) |op| op.box.width() else 10;
            const n = app.act(.placePanelTile, .{ at.panel, proto.id, geom.Point{ .x = pt.at.x + w, .y = pt.at.y } }) catch return app.tell("Another could not be placed. ");
            doc.state.context = .{ .tile = n };
        }
    }.f),
    app.handler("selection.group", struct {
        fn f(_: i32) void {
            groupSelection();
        }
    }.f),
    app.handler("selection.move-to-a-new-frame", struct {
        fn f(_: i32) void {
            transferSelection(null, false);
        }
    }.f),
    app.handler("selection.copy-to-a-new-frame", struct {
        fn f(_: i32) void {
            transferSelection(null, true);
        }
    }.f),
    app.handler("selection.*", struct {
        fn f(arg: i32) void {
            transferSelection(@intCast(arg), false);
        }
    }.f),
};
