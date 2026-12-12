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
const canvas_view = @import("view.zig");
const canvas_groups = @import("groups.zig");
const canvas_images = @import("images.zig");
const canvas_insets = @import("insets.zig");
const canvas_pick = @import("pick.zig");
const app = @import("../main.zig");

/// The canvas's buttons: panels, prototypes, grids, layers, styles, insets.
pub const handlers_canvas = [_]app.ButtonHandler{
    // A panel's fabrication: its layers moved, removed, added.
    app.handler("panel.fab.layer.*.later", struct {
        fn f(arg: i32) void {
            app.fabEdit(struct {
                fn e(l: *std.ArrayList(layout.model.FabLayer), _: usize, a: i32) bool {
                    const i: usize = @intCast(a);
                    if (i + 1 >= l.items.len) return false;
                    std.mem.swap(layout.model.FabLayer, &l.items[i], &l.items[i + 1]);
                    return true;
                }
            }.e, arg);
        }
    }.f),
    app.handler("panel.fab.layer.*.earlier", struct {
        fn f(arg: i32) void {
            app.fabEdit(struct {
                fn e(l: *std.ArrayList(layout.model.FabLayer), _: usize, a: i32) bool {
                    const i: usize = @intCast(a);
                    if (i == 0 or i >= l.items.len) return false;
                    std.mem.swap(layout.model.FabLayer, &l.items[i], &l.items[i - 1]);
                    return true;
                }
            }.e, arg);
        }
    }.f),
    app.handler("panel.fab.layer.*.remove-layer", struct {
        fn f(arg: i32) void {
            app.fabEdit(struct {
                fn e(l: *std.ArrayList(layout.model.FabLayer), _: usize, a: i32) bool {
                    const i: usize = @intCast(a);
                    if (i >= l.items.len) return false;
                    _ = l.orderedRemove(i);
                    return true;
                }
            }.e, arg);
        }
    }.f),
    app.handler("panel.fab.make-as-a-pcb", struct {
        fn f(_: i32) void {
            const pi = app.contextPanel() orelse return;
            const plan = manufacture_view.makeAsPcb(pi, "green") orelse {
                app.tell("The panel could not be made a PCB. ");
                return;
            };
            manufacture_view.showManufactureView(plan);
        }
    }.f),
    app.handler("panel.fab.add-layer", struct {
        fn f(arg: i32) void {
            app.fabEdit(struct {
                fn e(l: *std.ArrayList(layout.model.FabLayer), pi: usize, _: i32) bool {
                    const ar = dvui.currentWindow().arena();
                    var nb: [32]u8 = undefined;
                    // The first: the base itself, solid from the bottom up.
                    // After it: every label inlaid, 0.6 mm from the top down.
                    const layer: layout.model.FabLayer = if (l.items.len == 0)
                        .{ .name = "Base", .source = .edge, .surface = .base_bottom, .dir = .up, .depth = doc.state.model.panels.items[pi].fab.thickness, .op = .{ .add = .{ .name = "black", .color = .hex("#1e1e1e") } } }
                    else
                        .{ .name = ar.dupe(u8, doc.state.model.freshName(&nb, .{ .fab = pi }, "Layer")) catch return false, .source = .{ .text = "" }, .surface = .base_top, .dir = .down, .depth = 0.6, .op = .{ .inlay = .{ .name = "white", .color = .hex("#f2f2f2") } } };
                    l.append(ar, layer) catch return false;
                    return true;
                }
            }.e, arg);
        }
    }.f),
    // A panel's grids.
    app.handler("panel.grids.*", struct {
        fn f(arg: i32) void {
            const pi = app.contextPanel() orelse return;
            doc.state.context = .{ .grid = .{ .parent = .{ .panel = pi }, .index = @intCast(arg) } };
        }
    }.f),
    app.handler("panel.grids.add-grid", struct {
        fn f(_: i32) void {
            const pi = app.contextPanel() orelse return;
            const panel = doc.state.model.panels.items[pi];
            // Points 13 mm apart filling the ink area, from its top-left.
            const step: f64 = 13.0;
            const inner_w = panel.w - panel.margins.left - panel.margins.right;
            const inner_h = panel.h - panel.margins.top - panel.margins.bottom;
            const cols: u32 = @intFromFloat(@max(1, @floor(inner_w / step)));
            const rows: u32 = @intFromFloat(@max(1, @floor(inner_h / step)));
            const origin: geom.Point = .{ .x = panel.margins.left + step / 2, .y = panel.h - panel.margins.top - step / 2 };
            const gi = app.act(.addGrid, .{ Parent{ .panel = pi }, origin, layout.model.GridShape{ .cols = cols, .rows = rows, .pitch_x = step, .pitch_y = step } }) catch {
                app.tell("The grid could not be added. ");
                return;
            };
            doc.state.context = .{ .grid = .{ .parent = .{ .panel = pi }, .index = gi } };
        }
    }.f),
    app.handler("grid.make-a-legend-sheet", struct {
        fn f(_: i32) void {
            const g = app.contextGrid() orelse return;
            var nb: [96]u8 = undefined;
            const name = doc.state.model.freshName(&nb, .sheets, "Legends");
            if (app.act(.makeSheet, .{ name, doc.state.model.gridsIn(g.parent)[g.index].id })) |id| {
                doc.state.context = .{ .sheet = id };
                // Beside the canvas, to see its edits.
                app.openBeside(.{ .kind = .sheet, .target = @backingInt(id) });
                app.tell("Sheet made, open beside the canvas: the keys' legends now come from it. ");
            } else |_| app.tell("The sheet was not made. ");
        }
    }.f),
    app.handler("grid.show-the-grid-it-follows", struct {
        fn f(_: i32) void {
            const g = app.contextGrid() orelse return;
            const link = doc.state.model.gridsIn(g.parent)[g.index].link;
            if (doc.state.model.findGrid(link)) |src| doc.state.context = .{ .grid = .{ .parent = src.parent, .index = src.index } };
        }
    }.f),
    app.handler("grid.stamp.*.fill-empty-points", struct {
        fn f(arg: i32) void {
            const g = app.contextGrid() orelse return;
            const made = app.act(.fillGrid, .{ g.parent, g.index, @as(usize, @intCast(arg)) }) catch 0;
            var buf: [64]u8 = undefined;
            app.tell(dvui.currentWindow().arena().dupe(u8, std.fmt.bufPrint(&buf, "{d} placed. ", .{made}) catch "") catch "");
        }
    }.f),
    app.handler("grid.stamp.*.remove-stamp", struct {
        fn f(arg: i32) void {
            const g = app.contextGrid() orelse return;
            app.act(.removeStamp, .{ g.parent, g.index, @as(usize, @intCast(arg)) }) catch {};
        }
    }.f),
    app.handler("grid.add-stamp.parts", struct {
        fn f(_: i32) void {
            app.addStampKind("Parts", .part, 0.75, 0.75, 0);
        }
    }.f),
    app.handler("grid.add-stamp.holes", struct {
        fn f(_: i32) void {
            app.addStampKind("Holes", .hole, 0.85, 0.85, 0);
        }
    }.f),
    app.handler("grid.add-stamp.legends", struct {
        fn f(_: i32) void {
            app.addStampKind("Legends", .legend, 0.8, 0.25, 0.6);
        }
    }.f),
    app.handler("grid.remove-grid", struct {
        fn f(_: i32) void {
            const g = app.contextGrid() orelse return;
            app.act(.removeGrid, .{ g.parent, g.index }) catch return;
            doc.state.context = app.parentContext(g.parent);
        }
    }.f),
    // A tile on a grid.
    app.handler("instance.grid", struct {
        fn f(_: i32) void {
            const at = app.contextInstance() orelse return;
            doc.state.context = .{ .grid = .{ .parent = at.parent, .index = at.grid } };
        }
    }.f),
    app.handler("instance.bind-to-the-nearest-point", struct {
        fn f(_: i32) void {
            const at = app.contextInstance() orelse return;
            const inst = doc.state.model.gridsIn(at.parent)[at.grid].instances.items[at.index];
            const c = inst.loose orelse return;
            const sh = doc.state.model.gridShape(at.parent, at.grid);
            if (sh.fill) {
                const n = doc.state.model.nearestGridNode(at.parent, at.grid, c, std.math.inf(f64)) orelse return app.tell("The grid fill has no points. ");
                app.act(.bindInstance, .{ at.parent, at.grid, at.index, n.col, n.row }) catch app.tell("It does not fit on the grid. ");
                return;
            }
            const o = doc.state.model.gridPoint(at.parent, at.grid, 0, 0);
            const col = @min(@as(f64, @floatFromInt(sh.cols - inst.cols)), @max(0, @round((c.x - o.x) / sh.stepX())));
            const row = @min(@as(f64, @floatFromInt(sh.rows - inst.rows)), @max(0, @round((o.y - c.y) / sh.stepY())));
            app.act(.bindInstance, .{ at.parent, at.grid, at.index, @as(u32, @intFromFloat(col)), @as(u32, @intFromFloat(row)) }) catch {
                app.tell("It does not fit on the grid. ");
            };
        }
    }.f),
    app.handler("instance.remove-from-the-grid", struct {
        fn f(_: i32) void {
            const at = app.contextInstance() orelse return;
            app.act(.removeInstance, .{ at.parent, at.grid, at.index }) catch return;
            doc.state.context = .{ .grid = .{ .parent = at.parent, .index = at.grid } };
        }
    }.f),
    // Panel editing.
    app.handler("panel.editing.grid-settings", struct {
        fn f(_: i32) void {
            const p = doc.panel_edit orelse return;
            doc.state.context = .{ .grid = .{ .parent = .{ .panel = p.panel }, .index = p.grid } };
        }
    }.f),
    app.handler("panel.editing.leave-panel-editing", struct {
        fn f(_: i32) void {
            canvas_grids.leavePanelEdit();
        }
    }.f),
    // The selection.
    app.handler("selection.make-tile", struct {
        fn f(_: i32) void {
            canvas_groups.makeTileFromArea();
        }
    }.f),
    app.handler("group.make-tile", struct {
        fn f(_: i32) void {
            const g = switch (doc.state.context) {
                .group => |g| g,
                else => return,
            };
            var nb: [64]u8 = undefined;
            const gname = if (doc.state.model.group(g)) |gr| gr.name else "Part";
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
            canvas_groups.groupSelection();
        }
    }.f),
    app.handler("selection.move-to-a-new-frame", struct {
        fn f(_: i32) void {
            canvas_groups.transferSelection(null, false);
        }
    }.f),
    app.handler("selection.copy-to-a-new-frame", struct {
        fn f(_: i32) void {
            canvas_groups.transferSelection(null, true);
        }
    }.f),
    app.handler("selection.*", struct {
        fn f(arg: i32) void {
            canvas_groups.transferSelection(@intCast(arg), false);
        }
    }.f),
    // A layer of a space.
    app.handler("layer.move-up", struct {
        fn f(_: i32) void {
            app.moveLayerOf(true);
        }
    }.f),
    app.handler("layer.move-down", struct {
        fn f(_: i32) void {
            app.moveLayerOf(false);
        }
    }.f),
    app.handler("layer.remove", struct {
        fn f(_: i32) void {
            const l = switch (doc.state.context) {
                .layer => |l| l,
                else => return,
            };
            app.act(.removeLayer, .{ l.space, l.index }) catch {
                app.tell("Only an empty layer, other than the space's first, can be removed. ");
                return;
            };
            doc.state.context = .{ .space = l.space };
        }
    }.f),
    // A tile prototype: its slots and art.
    app.handler("prototype.slot.*.remove-track", struct {
        fn f(arg: i32) void {
            const id = switch (doc.state.context) {
                .prototype => |id| id,
                else => return,
            };
            const tracks = doc.state.model.proto(id).tracks;
            const k: usize = @intCast(arg);
            if (k >= tracks.len) return;
            app.act(.removePrototypeTrack, .{ id, tracks[k].id }) catch {};
        }
    }.f),
    app.handler("panel.add-closed-track", struct {
        fn f(_: i32) void {
            const pi = switch (doc.state.context) {
                .panel => |pi| pi,
                else => return,
            };
            const panel = doc.state.model.panels.items[pi];
            // Round the panel, 5 mm in, an eighth of its smaller side
            // deep; its pieces the document's first prototype.
            const inset = 5.0;
            const w = panel.w - 2 * inset;
            const h = panel.h - 2 * inset;
            const proto: ?layout.model.PrototypeId = if (doc.state.model.prototypes.items.len > 0) doc.state.model.prototypes.items[0].id else null;
            const ri = app.act(.addClosedTrack, .{ Parent{ .panel = pi }, "Ring", geom.Point{ .x = inset, .y = panel.h - inset }, w, h, proto, layout.model.Ring{ .depth = @min(w, h) / 8 } }) catch {
                app.tell("The panel is too small for a closed track. ");
                return;
            };
            doc.state.context = .{ .region = .{ .parent = .{ .panel = pi }, .region = ri } };
            app.showProperties();
        }
    }.f),
    app.handler("prototype.add-table", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .prototype => |id| id,
                else => return,
            };
            const p = doc.state.model.proto(id).*;
            var nb: [32]u8 = undefined;
            var name: []const u8 = "Table";
            var k: usize = 2;
            while (for (p.tables) |t| {
                if (std.mem.eql(u8, t.name, name)) break true;
            } else false) : (k += 1) name = std.fmt.bufPrint(&nb, "Table {d}", .{k}) catch return;
            // Over the lower half of its face, two columns (the second
            // 15 mm), three rows, in its first track's style.
            const b = p.body_inset;
            const fi = p.face_inset;
            const ph = (p.unit orelse 19.05) * p.smallest(.row, .across);
            const top = b.top + fi.top + ph / 2;
            const inset: layout.model.Sides = .{ .left = b.left + fi.left + 2, .right = b.right + fi.right + 2, .top = top, .bottom = b.bottom + fi.bottom + 2 };
            const style = if (p.tracks.len > 0) p.tracks[0].style else if (doc.state.model.styles.items.len > 0) doc.state.model.styles.items[0].id else layout.model.StyleId.none;
            _ = app.act(.addPrototypeTable, .{ id, name, inset, @as([]const layout.model.TableColumn, &.{ .{}, .{ .width = 15 } }), @as(u32, 3), style, @as([]const []const u8, &.{}), browser_pane.tablePen() }) catch {
                app.tell("A table cannot be added here. ");
                return;
            };
            doc.state.context = .{ .prototype = id };
            app.tell("A table on its face: each cell a track (named in Slots), so a build sheet's column of that name fills it on each piece. ");
        }
    }.f),
    app.handler("prototype.table.*.remove-table", struct {
        fn f(arg: i32) void {
            const id = switch (doc.state.context) {
                .prototype => |id| id,
                else => return,
            };
            const p = doc.state.model.proto(id).*;
            const k: usize = @intCast(arg);
            if (k >= p.tables.len) return;
            app.act(.removePrototypeTable, .{ id, p.tables[k].id }) catch {};
        }
    }.f),
    app.handler("prototype.add-colour-slot", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .prototype => |id| id,
                else => return,
            };
            const p = doc.state.model.proto(id).*;
            const ar = dvui.currentWindow().arena();
            var nb: [32]u8 = undefined;
            var name: []const u8 = "band";
            var k: usize = 2;
            while (for (p.colours) |sl| {
                if (std.mem.eql(u8, sl.name, name)) break true;
            } else false) : (k += 1) name = std.fmt.bufPrint(&nb, "colour {d}", .{k}) catch return;
            const list = ar.alloc(layout.model.ColourSlot, p.colours.len + 1) catch return;
            @memcpy(list[0..p.colours.len], p.colours);
            list[p.colours.len] = .{ .name = ar.dupe(u8, name) catch return, .color = .{ .r = 0x2a, .g = 0x6f, .b = 0xb5 } };
            app.act(.setPrototypeColours, .{ id, list }) catch return;
            app.tell("A colour slot: fills and tracks can take its colour; a build sheet's colour column of its name sets each piece's. ");
        }
    }.f),
    app.handler("prototype.colour.*.remove-colour-slot", struct {
        fn f(arg: i32) void {
            const id = switch (doc.state.context) {
                .prototype => |id| id,
                else => return,
            };
            const p = doc.state.model.proto(id).*;
            const k: usize = @intCast(arg);
            if (k >= p.colours.len) return;
            const ar = dvui.currentWindow().arena();
            var list: std.ArrayList(layout.model.ColourSlot) = .empty;
            for (p.colours, 0..) |sl, i| if (i != k) list.append(ar, sl) catch return;
            app.act(.setPrototypeColours, .{ id, list.items }) catch {};
        }
    }.f),
    app.handler("prototype.add-colour-area", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .prototype => |id| id,
                else => return,
            };
            const p = doc.state.model.proto(id).*;
            // A band across the top of its face, a fifth of its height, in
            // its first colour slot (or a new one, "band").
            const b = p.body_inset;
            const fi = p.face_inset;
            const ph = (p.unit orelse 19.05) * p.smallest(.row, .across);
            const slot = if (p.colours.len > 0) p.colours[0].name else "band";
            const top = b.top + fi.top;
            const inset: layout.model.Sides = .{ .left = b.left + fi.left, .right = b.right + fi.right, .top = top, .bottom = ph - top - ph / 5 };
            app.act(.addColourArea, .{ id, slot, inset }) catch |err| {
                app.tell(switch (err) {
                    error.NoSuchItem => "Its sketch has no rectangle to hold the area to: draw its outline as a rectangle first. ",
                    error.NoRoom => "Its sketch is being edited: finish it first. ",
                    else => "A colour area cannot be added here. ",
                });
                return;
            };
            doc.state.context = .{ .prototype = id };
            app.tell("A colour area across its face, filled in a colour slot's colour: move or resize it in its face sketch. ");
        }
    }.f),
    app.handler("prototype.add-picture-slot", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .prototype => |id| id,
                else => return,
            };
            const p = doc.state.model.proto(id).*;
            // Its window the face; the first image the document keeps.
            const b = p.body_inset;
            const fi = p.face_inset;
            const inset: layout.model.Sides = .{ .left = b.left + fi.left, .right = b.right + fi.right, .top = b.top + fi.top, .bottom = b.bottom + fi.bottom };
            const image: layout.model.ObjectId = if (doc.state.model.image_files.items.len > 0) doc.state.model.image_files.items[0].id else .none;
            var nb: [32]u8 = undefined;
            var name: []const u8 = "art";
            var k: usize = 2;
            while (app.pictureNamed(p, name)) : (k += 1) name = std.fmt.bufPrint(&nb, "art {d}", .{k}) catch return;
            const before = doc.state.model.spaces.items.len;
            app.act(.addPictureSlot, .{ id, name, image, inset, skl.library.Fit.cover }) catch |err| {
                app.tell(switch (err) {
                    error.NoSuchItem => "Its sketch has no rectangle to hold a picture to: draw its outline as a rectangle first. ",
                    error.NoRoom => "Its sketch is being edited: finish it first. ",
                    else => "A picture slot cannot be added here. ",
                });
                return;
            };
            doc.state.context = .{ .prototype = id };
            if (doc.state.model.spaces.items.len > before) app.tell("A picture slot: its face sketch made (in a space of its own); a build sheet's column of that name gives each piece its image. ") else app.tell("A picture slot in its sketch; a build sheet's column of that name gives each piece its image. ");
        }
    }.f),
    app.handler("prototype.add-a-back-face", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .prototype => |id| id,
                else => return,
            };
            if (app.act(.addBackFace, .{id})) |back| {
                app.tell("A back face: a prototype of its own, on the reverse of every piece of this one. ");
                // Its face sketch has a space of its own: the canvas stays.
                doc.state.context = .{ .prototype = back };
            } else |_| app.tell("That prototype cannot have a back face. ");
        }
    }.f),
    app.handler("prototype.make-pieces-from-a-sheet", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .prototype => |id| id,
                else => return,
            };
            if (sheet_view.startBuildSheet(id, 3) != null) app.tell("A build sheet: each row makes a piece in the new region; its cells fill their slots. ");
        }
    }.f),
    app.handler("prototype.add-track", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .prototype => |id| id,
                else => return,
            };
            const p = doc.state.model.proto(id).*;
            var name_buf: [32]u8 = undefined;
            const name = doc.state.model.freshName(&name_buf, .{ .prototype = id }, "track");
            const style: layout.model.StyleId = if (p.tracks.len > 0) p.tracks[0].style else .none;
            _ = app.act(.addPrototypeTrack, .{ id, layout.model.TileTrack{ .name = name, .style = style, .alignment = .centre, .place = .{ .inset = .all(0.8) } } }) catch {};
        }
    }.f),
    app.handler("prototype.add-keycap-art", struct {
        fn f(_: i32) void {
            app.redrawPrototypeArt();
        }
    }.f),
    app.handler("prototype.redraw-from-margins", struct {
        fn f(_: i32) void {
            app.redrawPrototypeArt();
        }
    }.f),
    app.handler("prototype.remove-art", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .prototype => |id| id,
                else => return,
            };
            app.act(.setPrototypeArt, .{ id, null }) catch {};
        }
    }.f),
    app.handler("object.link-to-sheet", struct {
        fn f(_: i32) void {
            const want = app.plink_pick orelse return;
            const row = app.plink_row[0..want.row_len];
            const col = app.plink_col[0..want.col_len];
            _ = app.act(.linkParam, .{ app.plink.sketch, app.plink.object, want.param, want.sheet, row, col }) catch {
                app.tell("That value cannot be applied: a dimension holds it otherwise, or the shape cannot take it. ");
                return;
            };
        }
    }.f),
    app.handler("object.unlink", struct {
        fn f(arg: i32) void {
            const it = doc.state.model.sketchAt(app.plink.sketch) catch return;
            const g = it.sketch.groups.get(app.plink.object) catch return;
            const k: usize = @intCast(arg);
            if (k >= g.params.items.len) return;
            app.act(.unlinkParam, .{ app.plink.sketch, app.plink.object, g.params.items[k].id }) catch {};
        }
    }.f),
    app.handler("colour.choose", struct {
        fn f(arg: i32) void {
            style_props.colour_pop_for = @intCast(arg);
            style_props.colour_pop_new = true;
            @memset(&style_props.colour_pop_filter, 0);
        }
    }.f),
    app.handler("tile.show-the-row", struct {
        fn f(_: i32) void {
            const t = switch (doc.state.context) {
                .tile => |t| t,
                else => return,
            };
            const md = doc.state.model.tileConst(t).made orelse return;
            const si = doc.state.model.sheetIndex(md.sheet) orelse return;
            const row = for (doc.state.model.sheets.items[si].dataRows(), 0..) |r, k| {
                if (r.id == md.row) break k;
            } else return;
            doc.state.context = .{ .sheet = md.sheet };
            app.openBeside(.{ .kind = .sheet, .target = @backingInt(md.sheet) });
            doc.sheet_sel = .{ .sheet = md.sheet, .row = row + 1, .col = 1 };
        }
    }.f),
    // A style chosen in the Text style panel: new text rows are set in it
    // (arg: its index; -1, the default Label, made now).
    app.handler("styles-palette.*.choose", struct {
        fn f(arg: i32) void {
            const sid: layout.model.StyleId = if (arg < 0)
                (app.labelStyle() catch return)
            else blk: {
                const i: usize = @intCast(arg);
                if (i >= doc.state.model.styles.items.len) return;
                break :blk doc.state.model.styles.items[i].id;
            };
            doc.text_style = sid;
            app.tracks_tool.size_to = .{ .style = sid };
        }
    }.f),
    app.handler("styles-palette.add-style", struct {
        fn f(_: i32) void {
            var buf: [32]u8 = undefined;
            const name = doc.state.model.freshName(&buf, .styles, "Style");
            const sid = app.act(.addStyle, .{ name, layout.model.StyleSize{ .cap_height = 3 } }) catch return;
            doc.text_style = sid;
            app.tracks_tool.size_to = .{ .style = sid };
        }
    }.f),
    app.handler("layers-palette.*.shown", struct {
        fn f(arg: i32) void {
            // The view's own: -1 - its number.
            if (arg < 0) {
                const k: usize = @intCast(-1 - arg);
                if (k < std.enums.values(canvas_grids.ViewLayer).len) std.enums.values(canvas_grids.ViewLayer)[k].toggle();
                return;
            }
            if (doc.shown_space >= doc.state.model.spaces.items.len) return;
            const li: usize = @intCast(arg);
            const list = doc.state.model.spaces.items[doc.shown_space].layers.items;
            if (li >= list.len) return;
            var l = list[li];
            l.visible = !l.visible;
            app.act(.setLayer, .{ doc.shown_space, li, l }) catch {};
        }
    }.f),
    app.handler("layers-palette.*.choose", struct {
        fn f(arg: i32) void {
            // The view's own (-1 - its number): its settings shown; new
            // objects still go on the document layer chosen before.
            if (arg < 0) {
                const k: usize = @intCast(-1 - arg);
                if (k < std.enums.values(canvas_grids.ViewLayer).len) doc.chosen_view_layer = std.enums.values(canvas_grids.ViewLayer)[k];
                return;
            }
            doc.chosen_view_layer = null;
            if (doc.shown_space >= doc.state.model.spaces.items.len) return;
            const li: usize = @intCast(arg);
            const list = doc.state.model.spaces.items[doc.shown_space].layers.items;
            if (li >= list.len) return;
            doc.state.context = .{ .layer = .{ .space = doc.shown_space, .index = li } };
            doc.active_layer = list[li].id;
        }
    }.f),
    app.handler("layers-palette.add-layer", struct {
        fn f(_: i32) void {
            if (doc.shown_space >= doc.state.model.spaces.items.len) return;
            var buf: [32]u8 = undefined;
            const li = app.act(.addLayer, .{ doc.shown_space, doc.state.model.nextLayerName(doc.shown_space, &buf) }) catch return;
            doc.state.context = .{ .layer = .{ .space = doc.shown_space, .index = li } };
            doc.active_layer = doc.state.model.spaces.items[doc.shown_space].layers.items[li].id;
        }
    }.f),
    // A space's layers.
    app.handler("layers.*", struct {
        fn f(arg: i32) void {
            const space = app.contextSpace();
            const li: usize = @intCast(arg);
            if (li >= doc.state.model.spaces.items[space].layers.items.len) return;
            doc.state.context = .{ .layer = .{ .space = space, .index = li } };
            doc.active_layer = doc.state.model.spaces.items[space].layers.items[li].id;
        }
    }.f),
    app.handler("layers.add-layer", struct {
        fn f(_: i32) void {
            const space = app.contextSpace();
            var buf: [32]u8 = undefined;
            const li = app.act(.addLayer, .{ space, doc.state.model.nextLayerName(space, &buf) }) catch return;
            doc.state.context = .{ .layer = .{ .space = space, .index = li } };
            doc.active_layer = doc.state.model.spaces.items[space].layers.items[li].id;
        }
    }.f),
    // A view of another space.
    app.handler("inset.show-its-source", struct {
        fn f(_: i32) void {
            const v = switch (doc.state.context) {
                .view => |v| v,
                else => return,
            };
            const sv = canvas_insets.insetAt(v.space, v.index) orelse return;
            const src_i = doc.state.model.spaceIndex(sv.source) orelse return;
            doc.shown_space = src_i;
            doc.state.context = .{ .space = src_i };
            doc.state.view.fit = app.contentExtents();
        }
    }.f),
    app.handler("inset.remove-inset", struct {
        fn f(_: i32) void {
            const v = switch (doc.state.context) {
                .view => |v| v,
                else => return,
            };
            app.actV(.removeView, .{ v.space, v.index });
            doc.state.context = .{ .space = v.space };
        }
    }.f),
    // The legend font.
    app.handler("panel.previous-font", struct {
        fn f(_: i32) void {
            app.stepFont(false);
        }
    }.f),
    app.handler("panel.next-font", struct {
        fn f(_: i32) void {
            app.stepFont(true);
        }
    }.f),
    app.handler("canvas.previous-font", struct {
        fn f(_: i32) void {
            app.stepFont(false);
        }
    }.f),
    app.handler("canvas.next-font", struct {
        fn f(_: i32) void {
            app.stepFont(true);
        }
    }.f),
    app.handler("worksheet.previous-font", struct {
        fn f(_: i32) void {
            app.stepFont(false);
        }
    }.f),
    app.handler("worksheet.next-font", struct {
        fn f(_: i32) void {
            app.stepFont(true);
        }
    }.f),
    // Styles.
    app.handler("style.rules.add-a-rule", struct {
        fn f(arg: i32) void {
            const sid = app.argId(arg);
            if (doc.state.model.styleIndex(sid) == null) return;
            const st = doc.state.model.textStyle(sid).*;
            // The first parameter it does not set for every object yet.
            const p = for (std.enums.values(glyphic.Param)) |q| {
                const used = for (st.rules.items) |r| {
                    if (r.kind == null and r.param == q) break true;
                } else false;
                if (!used) break q;
            } else return;
            _ = app.act(.setStyleRule, .{ sid, null, p, @as(?glyphic.Value, glyphic.param.def(p).default) }) catch {};
        }
    }.f),
    app.handler("styles.add-a-style", struct {
        fn f(_: i32) void {
            var buf: [32]u8 = undefined;
            const name = doc.state.model.freshName(&buf, .styles, "Style");
            doc.state.context = .{ .style = app.act(.addStyle, .{ name, layout.model.StyleSize{ .cap_height = 3 } }) catch return };
        }
    }.f),
    app.handler("styles.package.*", struct {
        fn f(arg: i32) void {
            const i: usize = @intCast(arg);
            if (i >= layout.fonts.packages.len) return;
            const pkg = layout.fonts.packages[i];
            var lb: [64]u8 = undefined;
            const name = if (style_props.styleNamed(pkg.name) == null) pkg.name else std.fmt.bufPrint(&lb, "{s} {d}", .{ pkg.name, doc.state.model.styles.items.len + 1 }) catch pkg.name;
            // One step: the style and the package's faces and rules on it.
            const key = app.mergeKey(.{ "package style", pkg.name, doc.state.model.styles.items.len });
            const id = app.actM(key, .addStyle, .{ name, layout.model.StyleSize{} }) catch return;
            for (pkg.faces) |fc| _ = app.actM(key, .setStyleFace, .{ id, fc.role, @as(?layout.model.FontName, fc.font) }) catch {};
            for (pkg.rules) |r| _ = app.actM(key, .setStyleRule, .{ id, r.kind, r.param, r.value }) catch {};
            doc.state.context = .{ .style = id };
        }
    }.f),
    app.handler("style.fonts-every-face", struct {
        fn f(_: i32) void {
            fontwin.open = true;
        }
    }.f),
    // A frame, a group, line art.
    app.handler("frame.fit-frame-to-its-contents", struct {
        fn f(_: i32) void {
            const space = app.contextSpace();
            const e = canvas_view.spaceExtents();
            if (e.isEmpty()) {
                app.tell("The frame holds nothing to fit. ");
                return;
            }
            const margin = 5.0;
            app.act(.setFrameBound, .{ space, .{ .x0 = e.x0 - margin, .y0 = e.y0 - margin, .x1 = e.x1 + margin, .y1 = e.y1 + margin } }) catch {};
        }
    }.f),
    app.handler("group.ungroup", struct {
        fn f(_: i32) void {
            const id = switch (doc.state.context) {
                .group => |id| id,
                else => return,
            };
            const parent = doc.state.model.parentGroup(id);
            const space = doc.state.model.spaceOfId(id) orelse doc.shown_space;
            app.act(.ungroup, .{id}) catch return;
            doc.state.context = if (parent) |p| .{ .group = p } else .{ .space = space };
        }
    }.f),
    app.handler("panel.checks.check-this-panel", struct {
        fn f(_: i32) void {
            app.runChecks(app.contextPanel() orelse return);
        }
    }.f),
    app.handler("image.remove-image", struct {
        fn f(_: i32) void {
            const im = switch (doc.state.context) {
                .image => |im| im,
                else => return,
            };
            app.actV(.removeImage, .{ im.space, im.index });
            doc.state.context = .{ .space = im.space };
        }
    }.f),
    app.handler("inset.place-in.*", struct {
        fn f(arg: i32) void {
            canvas_insets.placeInset(app.contextSpace(), @intCast(arg));
        }
    }.f),
    app.handler("object.explode", struct {
        fn f(_: i32) void {
            const it = sketch_session.skItem() orelse return;
            const obj = app.skSelectedObject(it) orelse return;
            if (!skl.library.isObject(it.sketch, obj)) return;
            doc.sk_sel.clearRetainingCapacity();
            if (sketch_session.skEdit(.{ .explode = obj }) != null) app.tell("Exploded: its geometry and constraints are ordinary now, as they were. ");
        }
    }.f),
    app.handler("references3d.add-a-3d-reference", struct {
        fn f(_: i32) void {
            const path = (dvui.dialogNativeFileOpen(dvui.currentWindow().arena(), .{ .title = "Add a 3D reference", .filters = &.{ "*.step", "*.stp", "*.stl", "*.3mf" }, .filter_description = "STEP, STL and 3MF files" }) catch null) orelse return;
            refs3d.addReference3d(path);
        }
    }.f),
    app.handler("reference3d.plane-top", struct {
        fn f(_: i32) void {
            switch (doc.state.context) {
                .reference3d => |i| ref_planes.addFacing(i, .top),
                else => {},
            }
        }
    }.f),
    app.handler("reference3d.plane-front", struct {
        fn f(_: i32) void {
            switch (doc.state.context) {
                .reference3d => |i| ref_planes.addFacing(i, .front),
                else => {},
            }
        }
    }.f),
    app.handler("reference3d.plane-back", struct {
        fn f(_: i32) void {
            switch (doc.state.context) {
                .reference3d => |i| ref_planes.addFacing(i, .back),
                else => {},
            }
        }
    }.f),
    app.handler("reference3d.plane-left", struct {
        fn f(_: i32) void {
            switch (doc.state.context) {
                .reference3d => |i| ref_planes.addFacing(i, .left),
                else => {},
            }
        }
    }.f),
    app.handler("reference3d.plane-right", struct {
        fn f(_: i32) void {
            switch (doc.state.context) {
                .reference3d => |i| ref_planes.addFacing(i, .right),
                else => {},
            }
        }
    }.f),
    app.handler("reference3d.plane-bottom", struct {
        fn f(_: i32) void {
            switch (doc.state.context) {
                .reference3d => |i| ref_planes.addFacing(i, .bottom),
                else => {},
            }
        }
    }.f),
    app.handler("reference3d.remove", struct {
        fn f(_: i32) void {
            const i = switch (doc.state.context) {
                .reference3d => |i| i,
                else => return,
            };
            const m = &doc.state.model;
            if (i >= m.references3d.items.len) return;
            app.act(.removeReference3d, .{m.references3d.items[i].id}) catch {
                app.tell("Tiles carry that 3D reference: choose none for them in their prototype first. ");
                return;
            };
            doc.state.context = .references3d;
        }
    }.f),
    app.handler("images.import-image", struct {
        fn f(_: i32) void {
            if (canvas_images.pickImageFile()) |ii| doc.state.context = .{ .image_file = ii };
        }
    }.f),
    app.handler("grid.edit-its-sketch", struct {
        fn f(_: i32) void {
            _ = canvas_pick.editGridSketch();
        }
    }.f),
    // A prototype drawn from a sketch.
    app.handler("prototype.sketch.apply-again", struct {
        fn f(_: i32) void {
            const id = app.contextPrototype() orelse return;
            const ps = doc.state.model.proto(id).sketch orelse return;
            const fr = doc.state.model.sketchIndex(ps.from) orelse return;
            app.act(.applySketch, .{ id, fr, ps.width_param, ps.height_param, ps.offset }) catch |err| {
                app.tell(tile_sketch.applyError(err));
            };
        }
    }.f),
    app.handler("prototype.sketch.remove", struct {
        fn f(_: i32) void {
            app.actV(.removePrototypeSketch, .{app.contextPrototype() orelse return});
        }
    }.f),
    app.handler("prototype.sketch.apply-sketch-to-this-prototype", struct {
        fn f(_: i32) void {
            const id = app.contextPrototype() orelse return;
            if (tile_sketch.proto_sk_choice >= doc.state.model.sketches.items.len) return;
            const params = doc.state.model.sketches.items[tile_sketch.proto_sk_choice].sketch.params.items;
            // Choice 0 is no parameter: the sketch keeps its one size.
            if (tile_sketch.proto_sk_w > params.len or tile_sketch.proto_sk_h > params.len) return;
            const wn: []const u8 = if (tile_sketch.proto_sk_w == 0) "" else params[tile_sketch.proto_sk_w - 1].name;
            const hn: []const u8 = if (tile_sketch.proto_sk_h == 0) "" else params[tile_sketch.proto_sk_h - 1].name;
            const off: geom.Point = .{ .x = tile_sketch.proto_sk_off[0], .y = tile_sketch.proto_sk_off[1] };
            if (app.act(.applySketch, .{ id, tile_sketch.proto_sk_choice, wn, hn, off })) {
                const now = doc.state.model.proto(id).sketch.?.centred;
                if (now != tile_sketch.proto_sk_centred) app.actV(.setPrototypeSketchCentred, .{ id, tile_sketch.proto_sk_centred });
                app.tell("Applied: the prototype has its own copy of the sketch. ");
            } else |err| app.tell(tile_sketch.applyError(err));
        }
    }.f),
    app.handler("panel.demote", struct {
        fn f(_: i32) void {
            const pi = switch (doc.state.context) {
                .panel => |pi| pi,
                else => return,
            };
            if (doc.state.model.panels.items[pi].construction == null) return;
            app.act(.setPanelPromoted, .{ pi, false }) catch return;
            app.tell("A shape again: a container only, which no plan makes. ");
        }
    }.f),
};
