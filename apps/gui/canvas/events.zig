const std = @import("std");
const pointer_menu = @import("../pointer_menu.zig");
const builtin = @import("builtin");
const platform = @import("graven_platform");
const dvui = @import("dvui");
const redraw = @import("../redraw.zig");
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
const placed_models = @import("../placed_models.zig");
const sheet_view = @import("../sheet/root.zig");
const manufacture_view = @import("../manufacture_view.zig");
const eq_edit = @import("../eq_edit.zig");
const style_props = @import("../style_props.zig");
const browser_pane = @import("../browser_pane.zig");
const ribbon_pane = @import("../ribbon_pane.zig");
const title_bar = @import("../title_bar.zig");
const doc = @import("../doc.zig");
const writing = @import("../writing.zig");
const canvas_dims = @import("dims.zig");
const canvas_run = @import("run.zig");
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
const canvas_loupe = @import("loupe.zig");
const canvas_values = @import("values.zig");
const canvas_groups = @import("groups.zig");
const canvas_shapes = @import("shapes.zig");
const canvas_transform = @import("transform.zig");
const canvas_images = @import("images.zig");
const canvas_insets = @import("insets.zig");
const canvas_snap = @import("snap.zig");
const canvas_navigate = @import("navigate.zig");
const canvas_levels = @import("levels.zig");
const canvas_pick = @import("pick.zig");
const canvas_arrays = @import("arrays.zig");
const app = @import("../main.zig");
const canvas_unhandled = @import("unhandled.zig");
const canvas_panel_edit = @import("panel_edit.zig");
const canvas_figures = @import("figures.zig");

/// The direction of `canvas.object.nudge` (or `…-far`) if event `e` asks
/// for it, with `nudge_mm` set to the step. A selection takes the arrows
/// itself (`selectionAction`).
fn canvasNudge(e: *const dvui.Event) ?keymap.Direction {
    if (doc.selection.items.len > 0) return null;
    const inv = keymap.match1(e, kmode("canvas")) orelse return null;
    const far = inv.action == kact("canvas.object.nudge-far");
    if (inv.action != kact("canvas.object.nudge") and !far) return null;
    nudge_mm = nudgeStep(far);
    nudge_far = far;
    return inv.dir();
}

/// The step of the nudge being made, mm, and whether it is the far one.
pub var nudge_mm: f64 = 1;

var nudge_far = false;

/// How the document's unit divides on the grid and in nudges: inches in
/// fractions as a ruler has them, the rest in tenths.
pub fn gridScale() bg_grid.Scale {
    return if (app.docUnits() == .inch) .imperial else .decimal;
}

/// A nudge's step, mm: the grid's minor unit at this zoom (its finest
/// lines that show: 0.1, 1, 10 mm …, or 1/16, 1/8 … in), or with Shift
/// its major one (its strongest lines), so a nudge moves by what the paper
/// shows.
pub fn nudgeStep(major: bool) f64 {
    const unit_mm = 1 / app.docUnits().perMm();
    var buf: [8]bg_grid.Level = undefined;
    const lv = canvas_grids.gridLevels(bg_grid.fade_lo, &buf);
    const u = bg_grid.units(lv) orelse return unit_mm;
    return (if (major) u.major else u.minor) * unit_mm;
}

/// A length `mm` in the document's units as a person reads it: inches as
/// a fraction (3/16 in) where it is one, else a decimal.
pub fn lengthText(buf: []u8, mm: f64) []const u8 {
    const u = app.docUnits();
    const v = mm * u.perMm();
    if (u == .inch) {
        var fb: [24]u8 = undefined;
        if (bg_grid.fraction(&fb, v)) |f| return std.fmt.bufPrint(buf, "{s} in", .{f}) catch "";
    }
    return std.fmt.bufPrint(buf, "{d} {s}", .{ @round(v * 1000) / 1000, u.symbol() }) catch "";
}

/// An arrow key's code for direction `d` (what the move functions take).
fn arrowCode(d: keymap.Direction) dvui.enums.Key {
    return switch (d) {
        .left => .left,
        .right => .right,
        .up => .up,
        .down => .down,
    };
}

pub fn canvasEvents(box: *dvui.BoxWidget, area: dvui.Rect.Physical) void {
    // A tool waiting for the canvas: Add panel (a drag) or Add label (a click).
    const drawing = doc.state.tool != .select;
    // The keyboard was the canvas's, and the canvas is another widget now
    // (its window split: E opens the 3D view beside): still the canvas's.
    if (flow_view.caret.canvas_id) |was| {
        if (was != box.data().id and dvui.focusedWidgetId() == was) app.canvas_focus_next = true;
    }
    flow_view.caret.canvas_id = box.data().id;
    if (app.canvas_focus_next) {
        app.canvas_focus_next = false;
        dvui.focusWidget(box.data().id, null, null);
    }
    flow_view.validateCursor();
    style_props.followLeading();
    const in_galley = flow_view.galleyShown();
    for (dvui.events()) |*e| {
        if (beforeCanvas(e, box, area, in_galley)) continue;
        if (objectKeys(e, box, drawing)) continue;
        if (!dvui.eventMatchSimple(e, box.data())) continue;
        if (e.evt == .key) {
            onCanvasKey(e, box);
            continue;
        }
        if (e.evt != .mouse) continue;
        const me = e.evt.mouse;
        switch (me.action) {
            // A press first sends a focus event; taking it gives the canvas
            // keyboard focus, for Delete and the like.
            .focus => {
                e.handle(@src(), box.data());
                dvui.focusWidget(box.data().id, null, e.num);
            },
            .position => onPosition(area, drawing, me),
            .press => if ((me.button.pointer() or me.button == .middle) and area.contains(me.p)) onPress(e, box, area, drawing, me),
            .motion => if (dvui.captured(box.data().id)) onMotion(e, box, area, me),
            .release => if (dvui.captured(box.data().id)) onRelease(e, box, area, me),
            else => {},
        }
    }
}

/// What takes an event before the canvas: the galley, the Browser, a
/// prompt, an open menu, problems, the view's keys and holds, scrolling,
/// pop-ups, levels, the sketch and panel editors. Whether it was taken.
fn beforeCanvas(e: *dvui.Event, box: *dvui.BoxWidget, area: dvui.Rect.Physical, in_galley: bool) bool {
    // In a flow's workspace the pointer and the line keys are the
    // galley's text layout's (drawGalley).
    if (in_galley and !e.handled) {
        if (e.evt == .mouse) return true;
        if (e.evt == .key and flow_view.galleyLineKey(e, box.data())) return true;
    }
    // The Browser's keys while it has the keyboard (it may be drawn
    // after the canvas).
    if (browser_pane.browserKey(e)) {
        e.handle(@src(), box.data());
        return true;
    }
    // While a new canvas's units are asked for, the canvas takes no
    // input but Enter, which makes it (unless an open or save prompt
    // is on top, which takes the Enter).
    if (app.canvas_prompt) {
        if (!app.filePromptOpen() and if (keymap.match1(e, kmode("start"))) |inv| inv.action == kact("start.new-part-last") else false) {
            e.handle(@src(), box.data());
            app.newPart(app.last_units);
        }
        return true;
    }
    // With a menu open, the pointer over the canvas only dismisses it
    // (`menus`): a press gives the canvas the focus and does nothing
    // else (its release finds nothing captured); moving shows no hover.
    // The focus event is left to close the menu.
    if (e.evt == .mouse and !e.handled and menus.open()) {
        const me = e.evt.mouse;
        if (me.floating_win == dvui.subwindowCurrentId() and area.contains(me.p)) switch (me.action) {
            .press => {
                e.handle(@src(), box.data());
                dvui.focusWidget(box.data().id, null, e.num);
                return true;
            },
            .motion, .position, .wheel_x, .wheel_y => return true,
            else => {},
        };
    }
    // A right-click on a problem's highlight: its fixes.
    if (e.evt == .mouse and !e.handled) {
        const me = e.evt.mouse;
        if (me.action == .press and me.button == .right and area.contains(me.p)) if (app.problemAt(area, me.p)) |key| {
            e.handle(@src(), box.data());
            app.openProblemMenu(key, me.p);
            return true;
        };
        // A right-click: the pop-up at the pointer (pointer_menu.zig), on
        // what is under it (picked as a click picks, unless it lands in
        // the text selected, or in a sketch being edited, whose selection
        // it acts on).
        if (me.action == .press and me.button == .right and area.contains(me.p) and !app.canvas_prompt) {
            e.handle(@src(), box.data());
            const at = doc.state.view.toMm(area, me.p);
            if (doc.sketch_edit == null and !(writing.selection() != null and flow_view.cursorAt(at) != null)) canvas_pick.pick(at);
            pointer_menu.open(doc.state.context, me.p, .view, true);
            return true;
        }
        // A touch held still: the same, once held for the dwell.
        if (me.button.touch()) switch (me.action) {
            .press => if (area.contains(me.p)) pointer_menu.holdBegin(me.p),
            .motion => pointer_menu.holdMoved(me.p),
            .release => pointer_menu.holdEnd(),
            else => {},
        };
    }
    // Values typed or stepped for what a tool is placing.
    if (doc.sketch_edit == null and !app.canvas_prompt and valueKeys(e)) {
        e.handle(@src(), box.data());
        return true;
    }
    // The view's keys (zoom), in any mode the canvas is in; an
    // unchorded one only while no text field has the keyboard. The
    // sketch editor's own keys come first (C, U), and every key while a
    // value is typed into its values box (a decimal point there is not
    // Reveal in Browser's).
    const sketch_key = doc.sketch_edit != null and ((e.evt == .key and sketch_place.skTypingTakes(e.evt.key)) or sketch_events.wants(e));
    if (!sketch_key) if (keymap.match1(e, kmode("view"))) |inv| {
        if (inv.action == kact("view.pan-hold")) {
            if (flow_view.cursorKeysReach()) {
                canvas_navigate.space_pan = true;
                canvas_navigate.pan_axis = null;
                dvui.cursorSet(.hand);
                e.handle(@src(), box.data());
                return true;
            }
        } else if (inv.action == kact("view.zoom-hold")) {
            if (flow_view.cursorKeysReach()) {
                // A key repeating while held keeps the hold it began.
                if (canvas_navigate.zoom_hold == null) canvas_navigate.zoom_hold = .{ .out = inv.arg == 1, .since = dvui.frameTimeNS() };
                e.handle(@src(), box.data());
                return true;
            }
        } else if ((inv.chorded or flow_view.cursorKeysReach()) and app.runAction(inv)) {
            e.handle(@src(), box.data());
            return true;
        }
    };
    if (canvas_navigate.space_pan and keymap.released(e, kmode("view")) == kact("view.pan-hold")) {
        canvas_navigate.space_pan = false;
        e.handle(@src(), box.data());
        return true;
    }
    if (ribbon_pane.key_hold) |h| if (keymap.released(e, kmode("canvas")) == h.inv.action) {
        // Tapped: its action; held: the drop stays while the pointer is
        // in it.
        ribbon_pane.key_hold = null;
        e.handle(@src(), box.data());
        if (!h.opened) {
            _ = app.runAction(h.inv);
        } else if (!ribbon_pane.drop_entered) ribbon_pane.drop_open = null;
        return true;
    };
    if (canvas_navigate.zoom_hold != null and keymap.released(e, kmode("view")) == kact("view.zoom-hold")) {
        // Tapped, no drag: a step about the pointer.
        const zh = canvas_navigate.zoom_hold.?;
        canvas_navigate.zoom_hold = null;
        if (zh.used) {
            // A Z-drag zoomed the view.
        } else if (zh.out) {
            // Shift+Z tapped: a zoom step out about the pointer.
            const pct = app.zoomPercent();
            const to = display.nextZoom(pct, false);
            if (pct > 0) canvas_navigate.zoomAbout(area, dvui.currentWindow().mouse_pt, to / pct);
        } else if (dvui.frameTimeNS() - zh.since < canvas_loupe.loupe_hold_ns) {
            // Z tapped: the loupe on or off. (Held, it showed only
            // while held.)
            canvas_loupe.loupe_on = !canvas_loupe.loupe_on;
        }
        e.handle(@src(), box.data());
        return true;
    }
    // Scrolling, pinching and Z-drags, whatever mode the canvas is in.
    if (canvas_navigate.viewNavEvent(e, box, area)) return true;
    // The constraint pop-up's keys (H, V, D, Escape) while it is open.
    if (app.constrain_menu != null) if (keymap.match1(e, kmode("canvas.constrain-menu"))) |inv| {
        e.handle(@src(), box.data());
        _ = app.runAction(inv);
        return true;
    };
    if (canvas_pointer.constrain_objects_menu) if (keymap.match1(e, kmode("canvas.constrain-objects"))) |inv| {
        e.handle(@src(), box.data());
        _ = app.runAction(inv);
        return true;
    };
    if (doc.sketch_edit == null and !app.canvas_prompt and flow_view.cursorKeysReach() and canvas_dims.pickedDimension() != null) if (keymap.match1(e, kmode("canvas.dimension"))) |inv| {
        e.handle(@src(), box.data());
        _ = app.runAction(inv);
        return true;
    };
    // Ctrl+< and Ctrl+>: a level out or in, whatever is being edited.
    if (!app.canvas_prompt and doc.sketch_edit == null and flow_view.cursorKeysReach()) if (keymap.match1(e, kmode("canvas"))) |inv| {
        // The ribbon's tools, each by its key; one with a drop runs on
        // release, its drop opening if the key is held.
        const an = keymap.R.actionName(inv.action);
        if (std.mem.startsWith(u8, an, "tool.") or std.mem.startsWith(u8, an, "ribbon.")) {
            e.handle(@src(), box.data());
            if (ribbon_pane.Drop.heldBy(inv.action) != null) {
                if (ribbon_pane.key_hold == null) ribbon_pane.key_hold = .{ .inv = inv, .t0 = std.Io.Clock.awake.now(dvui.io).toMilliseconds() };
            } else _ = app.runAction(inv);
            return true;
        }
        if (inv.action == kact("level.up") or inv.action == kact("level.down")) {
            e.handle(@src(), box.data());
            const moved = if (inv.action == kact("level.up")) canvas_levels.levelUp() else canvas_levels.levelDown();
            app.tell(if (moved) canvas_levels.levelStatus() else if (inv.action == kact("level.up")) "Nothing further out. " else "Nothing further in. ");
            return true;
        }
    };
    // Sketch mode takes the canvas's events, but for a click on a
    // track: the sketch is accepted and left, and the click is the
    // canvas's own (selects the track, or puts the cursor in its
    // text), as anywhere else.
    if (doc.sketch_edit != null) {
        if (!sketch_events.sketchLetsGo(e, area)) {
            sketch_events.sketchEvent(e, box, area);
            return true;
        }
        sketch_session.leaveSketch();
    }
    if (doc.panel_edit != null) {
        canvas_panel_edit.panelEditEvent(e, box, area);
        return true;
    }
    return false;
}

/// Keys of what a canvas tool is placing: whether event `e` was one.
fn valueKeys(e: *dvui.Event) bool {
    if (e.handled or !flow_view.cursorKeysReach() or canvas_run.placing() == null) return false;
    switch (e.evt) {
        .text => |t| return t.action == .value and canvas_values.text(t.action.value.txt),
        .key => |k| if (canvas_values.key(k)) return true,
        else => return false,
    }
    const inv = keymap.match1(e, kmode("drawing")) orelse return false;
    if (inv.action == kact("drawing.adjust.count")) return canvas_run.count(inv.arg) or canvas_run.given().len > 0;
    if (inv.action == kact("drawing.suggestion.take")) return canvas_run.takeSuggestion();
    if (inv.action == kact("drawing.adjust.size") and canvas_run.resize(inv.arg > 0)) return true;
    if (canvas_run.given().len == 0) return false;
    if (inv.action == kact("drawing.adjust.size"))
        canvas_values.resize(inv.arg > 0, @abs(inv.arg) > 1)
    else
        canvas_values.turn(inv.arg > 0, @abs(inv.arg) > 1);
    return true;
}

/// Keys for what is chosen or being typed into: tracks, equations, the
/// flow cursor, arrows moving objects, a drag or drawing in hand.
/// Whether the event was taken.
fn objectKeys(e: *dvui.Event, box: *dvui.BoxWidget, drawing: bool) bool {
    // A tool chosen, or something held: escape is its, before the
    // selection's.
    const in_use = e.evt == .key and !e.handled and (drawing or canvas_run.holding());
    if (in_use) if (keymap.match1(e, kmode("canvas"))) |inv| if (inv.action == kact("canvas.tool.cancel")) {
        e.handle(@src(), box.data());
        _ = canvas_run.escape();
        return true;
    };
    // A selected track's arrow keys move it, while the canvas or the
    // palette has the keyboard.
    if (writing.flow() == null and doc.state.context == .row and flow_view.cursorKeysReach()) {
        if (canvasNudge(e)) |d| {
            // A track's segment moves by its own step (Shift: four,
            // a whole unit of a quarter-step track).
            for (0..@as(usize, if (nudge_far) 4 else 1)) |_| canvas_tracks.moveTrackArrow(switch (d) {
                .left => .left,
                .right => .right,
                .up => .up,
                .down => .down,
            });
            e.handle(@src(), box.data());
            return true;
        }
    }
    // A tile's text edited on the canvas ends when the tile is no
    // longer the one selected.
    if (writing.expression()) |q| if (q.target == .tile_track) {
        const still = switch (doc.state.context) {
            .tile => |id| id == q.target.tile_track.tile,
            else => false,
        };
        if (!still) writing.leaveExpression();
    };
    // Ctrl+\ on a selected tile: its text edited on the canvas.
    if (writing.expression() == null and !app.canvas_prompt and flow_view.cursorKeysReach() and doc.state.context == .tile) {
        if (if (keymap.match1(e, kmode("canvas"))) |inv| inv.action == kact("canvas.tile.edit-text") else false) {
            e.handle(@src(), box.data());
            eq_edit.enterTileTrack(doc.state.context.tile);
            return true;
        }
    }
    // The caret in a table's cell: its keys and typing first.
    if (writing.cell() != null and !e.handled and !app.canvas_prompt and flow_view.cursorKeysReach()) {
        if (keymap.match(e, &.{kmode("canvas.flow.table")})) |inv| {
            if (flow_view.table.tableAction(inv)) {
                e.handle(@src(), box.data());
                return true;
            }
        }
        if (e.evt == .text) {
            const txt = switch (e.evt.text.action) {
                .value => |v| v.txt,
                else => "",
            };
            if (txt.len > 0 and txt[0] >= ' ') {
                e.handle(@src(), box.data());
                writing.act(.{ .type = txt });
                return true;
            }
        }
    }
    // Editing an equation on the canvas: its keys and its typing first.
    if (writing.expression() != null and !e.handled and !app.canvas_prompt and flow_view.cursorKeysReach()) {
        // The head's keys first (when the caret is on a head), then
        // the equation's.
        const head_modes = [_]keymap.ModeId{ kmode("canvas.equation.head"), kmode("canvas.equation") };
        const in: []const keymap.ModeId = if (writing.expression().?.head != null) &head_modes else head_modes[1..];
        if (keymap.match(e, in)) |inv| {
            if (eq_edit.eqAction(inv)) {
                e.handle(@src(), box.data());
                return true;
            }
        }
        if (e.evt == .text) {
            const txt = switch (e.evt.text.action) {
                .value => |v| v.txt,
                else => "",
            };
            if (txt.len > 0 and txt[0] >= ' ') {
                e.handle(@src(), box.data());
                writing.act(.{ .type = txt });
                return true;
            }
        }
    }
    // Typing at the flow cursor goes into the flow.
    // The text of a key taken by its place (a case picked by digit).
    if (flow_view.edit.swallow_text) switch (e.evt) {
        .text => {
            flow_view.edit.swallow_text = false;
            e.handle(@src(), box.data());
            return true;
        },
        .key => |k| if (k.action == .down and !flow_view.isModifierKey(k.code)) {
            flow_view.edit.swallow_text = false;
        },
        else => {},
    };
    if (e.evt == .text and !e.handled and writing.flow() != null and !flow_view.cases.case_picker and !app.canvas_prompt and flow_view.cursorKeysReach()) {
        const txt = switch (e.evt.text.action) {
            .value => |v| v.txt,
            else => "",
        };
        if (txt.len > 0 and txt[0] >= ' ') {
            e.handle(@src(), box.data());
            if (flow_view.caseSort(txt)) |sort| flow_view.insertSort(sort) else writing.act(.{ .type = txt });
            return true;
        }
    }
    // A selected group: arrow keys move all of it 1 mm.
    if (doc.state.context == .group and flow_view.cursorKeysReach()) {
        if (if (canvasNudge(e)) |d| canvas_groups.moveGroupKey(arrowCode(d)) else false) {
            e.handle(@src(), box.data());
            return true;
        }
    }
    // A chosen object of a kind this Graven does not handle: arrow keys
    // add to its pending move.
    if (doc.state.context == .unhandled and flow_view.cursorKeysReach()) {
        if (if (canvasNudge(e)) |d| canvas_unhandled.moveKey(arrowCode(d)) else false) {
            e.handle(@src(), box.data());
            return true;
        }
    }
    // A selected image: arrow keys move it 1 mm.
    if (doc.state.context == .image and flow_view.cursorKeysReach()) {
        if (if (canvasNudge(e)) |d| canvas_images.moveImageKey(arrowCode(d)) else false) {
            e.handle(@src(), box.data());
            return true;
        }
    }
    // A chosen placed 3D model: arrow keys move it by the nudge step.
    if (doc.state.context == .placed_model and flow_view.cursorKeysReach()) {
        if (if (canvasNudge(e)) |d| placed_models.moveKey(arrowCode(d)) else false) {
            e.handle(@src(), box.data());
            return true;
        }
    }
    // A chosen generated object: arrow keys move it by the nudge step.
    if (doc.state.context == .generated and flow_view.cursorKeysReach()) {
        if (if (canvasNudge(e)) |d| app.moveGeneratedKey(arrowCode(d)) else false) {
            e.handle(@src(), box.data());
            return true;
        }
    }
    // A selected view: arrow keys move it 1 mm.
    if (doc.state.context == .view and flow_view.cursorKeysReach()) {
        if (if (canvasNudge(e)) |d| canvas_insets.moveInsetKey(arrowCode(d)) else false) {
            e.handle(@src(), box.data());
            return true;
        }
    }
    // Selected line art: arrow keys move it 1 mm, and the tracks under
    // it reflow.
    if (doc.state.context == .art and flow_view.cursorKeysReach()) {
        if (if (canvasNudge(e)) |d| canvas_shapes.moveArtKey(arrowCode(d)) else false) {
            e.handle(@src(), box.data());
            return true;
        }
    }
    // The selection's keys: Tab hunts on to the next-nearest container
    // of the last Ctrl-click (Shift+Tab back), Esc empties it, and the
    // arrows move it.
    // Engagement: Tab locks onto the point the pointer engages.
    if ((canvas_select.engage_n > 0 or doc.engage_lock != null) and canvas_select.engaging() and flow_view.cursorKeysReach()) {
        if (if (keymap.match1(e, kmode("canvas.engage"))) |inv| canvas_pointer.engageAction(inv) else false) {
            e.handle(@src(), box.data());
            return true;
        }
    }
    if (doc.selection.items.len > 0 and writing.flow() == null and flow_view.cursorKeysReach()) {
        if (if (keymap.match1(e, kmode("canvas.selection"))) |inv| canvas_select.selectionAction(inv) else false) {
            e.handle(@src(), box.data());
            return true;
        }
    }
    // The flow cursor's keys, while the canvas or the palette has the
    // keyboard: never from a text entry.
    if (writing.flow() != null and flow_view.cursorKeysReach()) {
        // Choosing a case: its keys first; any other key ends it.
        const picker = [_]keymap.ModeId{ kmode("canvas.flow.case-picker"), kmode("canvas.flow") };
        const in: []const keymap.ModeId = if (flow_view.cases.case_picker) &picker else picker[1..];
        const inv = keymap.match(e, in);
        // (A printable key's own key-down is left: its text follows;
        // so are the modifiers.)
        const ends = switch (e.evt) {
            .text => true,
            .key => |k| k.action == .down and !keymap.printable(k.code) and !flow_view.isModifierKey(k.code),
            else => false,
        };
        if (flow_view.cases.case_picker and !e.handled and ends and (inv == null or !keymap.actionUnder(inv.?.action, "canvas.flow.case-picker"))) {
            // Typed characters search the cases' names.
            if (e.evt == .text and inv == null) {
                if (e.evt.text.action == .value) flow_view.caseQueryAdd(e.evt.text.action.value.txt);
                e.handle(@src(), box.data());
                return true;
            }
            flow_view.cases.case_picker = false;
        }
        if (if (inv) |v| flow_view.flowAction(v) else false) {
            e.handle(@src(), box.data());
            return true;
        }
    }
    // (No other key does anything meanwhile.)
    if (in_use) return true;
    return false;
}

/// A key while the canvas has the focus: Delete, Escape and the tools' keys.
fn onCanvasKey(e: *dvui.Event, box: *dvui.BoxWidget) void {
    // Keys reach the canvas only while it has focus.
    // Cut, copy, paste and the rest (clipboard.zig).
    if (keymap.match1(e, kmode("canvas"))) |inv| switch (inv.action) {
        kact("edit.cut"), kact("edit.copy"), kact("edit.paste"), kact("edit.duplicate"), kact("edit.group"), kact("edit.explode") => {
            _ = app.runAction(inv);
            e.handle(@src(), box.data());
            return;
        },
        else => {},
    };
    const del = if (keymap.match1(e, kmode("canvas"))) |inv| inv.action == kact("canvas.object.delete") else false;
    // Esc with an object chosen steps back out (the owner,
    // 2026-11-29, as in the sketch editor): a panel's art to its
    // panel, anything else to nothing chosen.
    const esc = if (keymap.match1(e, kmode("canvas"))) |inv| inv.action == kact("canvas.tool.cancel") else false;
    if (esc and doc.state.tool == .select and writing.flow() == null and !canvas_run.holding() and !std.meta.eql(doc.state.context, app.workspaceContext())) {
        e.handle(@src(), box.data());
        doc.state.context = switch (doc.state.context) {
            .art => |l| .{ .panel = l.panel },
            else => app.workspaceContext(),
        };
        doc.selection.clearRetainingCapacity();
        doc.segment_picks.clearRetainingCapacity();
        doc.picked_constraint = null;
        return;
    }
    if (del and doc.picked_constraint != null) {
        app.act(.removeConstraint, .{doc.picked_constraint.?}) catch {};
        doc.picked_constraint = null;
        e.handle(@src(), box.data());
        return;
    }
    if (del and doc.path_selected != null and canvas_dims.pathRegion() != null) {
        app.act(.removeControlPoint, .{doc.path_selected.?}) catch {};
        doc.path_selected = null;
        e.handle(@src(), box.data());
        return;
    }
    if (del and doc.state.context == .guide) {
        e.handle(@src(), box.data());
        _ = app.runButtonAction(.{ .action = kact("guide.remove"), .arg = 0 });
        return;
    }
    if (del and !canvas_run.holding()) {
        switch (doc.state.context) {
            .panel => |pi| {
                e.handle(@src(), box.data());
                app.actV(.removePanel, .{pi});
                doc.state.context = app.workspaceContext();
            },
            // The same action as its Remove button.
            .region => {
                e.handle(@src(), box.data());
                _ = app.runButtonAction(.{ .action = kact("track.remove"), .arg = 0 });
            },
            .art => |l| {
                e.handle(@src(), box.data());
                app.actV(.removeArt, .{ l.panel, l.index });
                doc.state.context = .{ .panel = l.panel };
            },
            .sketch => |sc| {
                e.handle(@src(), box.data());
                app.actV(.removeSketchView, .{ sc.space, sc.index });
                doc.state.context = .{ .space = sc.space };
            },
            .figure_place => |c| {
                e.handle(@src(), box.data());
                app.actV(.removeFigurePlace, .{ c.space, c.index });
                doc.selection.clearRetainingCapacity();
                doc.state.context = .{ .space = c.space };
            },
            .image => |im| {
                e.handle(@src(), box.data());
                app.actV(.removeImage, .{ im.space, im.index });
                doc.state.context = .{ .space = im.space };
            },
            .view => |v| {
                e.handle(@src(), box.data());
                app.actV(.removeView, .{ v.space, v.index });
                doc.state.context = .{ .space = v.space };
            },
            // A tile leaves its track, which closes up behind it.
            .tile => |id| {
                e.handle(@src(), box.data());
                const found = app.findTile(id);
                app.actV(.removeTile, .{id});
                // Its track, while that still exists (a grid's tile
                // may leave none behind), else its panel.
                doc.state.context = if (found) |f| blk: {
                    if (!doc.state.model.hasParent(f.parent)) break :blk .worksheet;
                    if (f.tile.region >= doc.state.model.regionsIn(f.parent).len) break :blk app.parentContext(f.parent);
                    break :blk .{ .row = .{ .parent = f.parent, .region = f.tile.region, .row = f.tile.row } };
                } else .worksheet;
            },
            else => {},
        }
    }
}

/// Where the pointer is: hover, engagement and the spark.
fn onPosition(area: dvui.Rect.Physical, drawing: bool, me: dvui.Event.Mouse) void {
    // The pointer's worksheet position, for the rulers and readout.
    const at = doc.state.view.toMm(area, me.p);
    doc.state.mouse = if (area.contains(me.p) and (app.openCanvas() or canvas_pick.contains(doc.state.model.sheet.box(), at))) at else null;
    canvas_run.point(if (canvas_run.pressed) at else doc.state.mouse, me.p);
    // Engagement points near the pointer; a lock lets go when
    // the pointer goes well away.
    if (!canvas_run.holding()) {
        // Redrawn only when what is engaged changes (a
        // position event comes every frame).
        const before = canvas_select.engageKey();
        if (area.contains(me.p)) canvas_select.findEngagements(area, at) else canvas_select.engage_n = 0;
        if (doc.engage_lock != null) {
            const lx = me.p.x - canvas_select.engage_lock_px.x;
            const ly = me.p.y - canvas_select.engage_lock_px.y;
            const ns_ = dvui.windowNaturalScale();
            if (lx * lx + ly * ly > 60 * 60 * ns_ * ns_) doc.engage_lock = null;
        }
        // Locked, the spark's offset from the pointer changes as
        // it moves.
        const moved = me.p.x != canvas_select.engage_last_px.x or me.p.y != canvas_select.engage_last_px.y;
        canvas_select.engage_last_px = me.p;
        if (canvas_select.engageKey() != before or (doc.engage_lock != null and moved)) redraw.ask();
    }
    if (doc.state.tool == .constrain) {
        const was = doc.constrain_hover;
        doc.constrain_hover = if (area.contains(me.p)) canvas_select.featureHit(at) else null;
        if (!std.meta.eql(was, doc.constrain_hover)) redraw.ask();
    }
    canvas_select.pointer_mark = null;
    if (doc.state.tool == .select and area.contains(me.p)) if (canvas_select.selectionPointer(at)) |c| {
        // Over the selection: a hand to grab it, a lock where
        // it cannot move, arrows on a resize handle. The hand
        // and the lock are drawn here (no system cursor has
        // them).
        switch (c) {
            .cursor => |sys| dvui.cursorSet(sys),
            else => {
                dvui.cursorSet(.hidden);
                canvas_select.pointer_mark = .{ .mark = c, .p = me.p };
            },
        }
        redraw.ask();
    };
    // The drawn pointer (`drawPointer`), redrawn as the
    // pointer moves.
    if (me.p.x != canvas_pointer.pointer_last_px.x or me.p.y != canvas_pointer.pointer_last_px.y) redraw.ask();
    canvas_pointer.pointer_last_px = me.p;
    if (canvas_select.pointer_mark != null) {
        // Set above.
    } else if (drawing) {
        dvui.cursorSet(.hidden);
    } else if (canvas_run.dragging()) {
        dvui.cursorSet(.arrow_all);
    } else if (canvas_pick.panelToMove(doc.state.view.toMm(area, me.p)) != null) {
        // Over a panel a drag would move, show that it can be.
        dvui.cursorSet(.arrow_all);
    }
}

/// A press on the canvas: picks, starts a drag, or places what a tool draws.
fn onPress(e: *dvui.Event, box: *dvui.BoxWidget, area: dvui.Rect.Physical, drawing: bool, me: dvui.Event.Mouse) void {
    canvas_tracks.press_px = me.p;
    e.handle(@src(), box.data());
    dvui.captureMouse(box.data(), e.num);
    // A plain press lets go of the segment picks.
    if (doc.state.tool == .select and me.button.pointer() and !me.mod.shift()) doc.segment_picks.clearRetainingCapacity();
    if (canvas_navigate.space_pan and me.button.pointer()) {
        // Space held: a drag pans, whatever is under it.
        doc.state.press_at = null;
        dvui.dragPreStart(me.button, me.p, .{ .cursor = .hand });
    } else if (drawing and me.button.pointer()) {
        // An answer to what the tool chosen asks.
        canvas_run.press(doc.state.view.toMm(area, me.p), me.p);
    } else if (doc.state.tool == .select and me.button.pointer() and !me.mod.shift() and !canvas_select.primaryMod(me.mod) and !canvas_select.engagingPoint() and !canvas_tracks.selectionHandleAt(doc.state.view.toMm(area, me.p)) and canvas_tracks.outlinePress(doc.state.view.toMm(area, me.p))) {
        // On the outline of line art (or the like) drawn in a
        // text track: that, not the text.
        doc.state.press_consumed = true;
        doc.last_click = null;
    } else if (doc.state.tool == .select and me.button.pointer() and !canvas_select.primaryMod(me.mod) and !canvas_select.engagingPoint() and !canvas_tracks.selectionHandleAt(doc.state.view.toMm(area, me.p)) and flow_view.textPress(doc.state.view.toMm(area, me.p), me.mod.shift())) {
        // Well inside a used segment of a text track: the text
        // cursor there, typing (see "Clicking into text").
        doc.state.press_consumed = true;
    } else if (doc.state.tool == .select and canvas_snap.boundary_mode and me.button.pointer() and !me.mod.shift() and !canvas_select.primaryMod(me.mod) and !canvas_select.engagingPoint() and !canvas_tracks.selectionHandleAt(doc.state.view.toMm(area, me.p)) and canvas_tracks.nearestBoundary(doc.state.view.toMm(area, me.p)) != null) {
        // Select boundaries: the nearest boundary's container,
        // made the selection (its drag points shown). With no
        // boundary in reach, the press is a plain one: a click
        // on the canvas or frame chooses it.
        _ = canvas_tracks.hoverPress(doc.state.view.toMm(area, me.p));
        doc.state.press_consumed = true;
        doc.last_click = null;
    } else if (doc.state.tool == .select and me.button.pointer() and !me.mod.shift() and !canvas_select.primaryMod(me.mod) and !canvas_select.engagingPoint() and canvas_tracks.hoverPress(doc.state.view.toMm(area, me.p))) {
        // Pointing: a container by its outline, content from
        // inside (see "Pointing").
        doc.state.press_consumed = true;
        doc.last_click = null;
    } else if (doc.state.tool == .select and me.button.pointer() and me.mod.shift() and !canvas_select.primaryMod(me.mod) and !canvas_select.engagingPoint() and canvas_tracks.segmentPress(doc.state.view.toMm(area, me.p))) {
        // Shift+click on a boundary: the segment of its path
        // there (see "Segments of paths").
        doc.state.press_consumed = true;
        doc.last_click = null;
    } else if (me.button.pointer() and canvas_select.primaryMod(me.mod) and !me.mod.shift() and canvas_pick.containerAt(doc.state.view.toMm(area, me.p)) == null) {
        // Ctrl over nothing: an area to select, dragged out.
        canvas_run.holdBox(doc.state.view.toMm(area, me.p), me.p);
    } else if (doc.state.tool == .select and me.button.pointer() and (me.mod.shift() or canvas_select.primaryMod(me.mod))) {
        // Shift-click (or Ctrl-click): the container there in
        // or out of the selection.
        canvas_pick.shiftClick(doc.state.view.toMm(area, me.p));
        doc.state.press_consumed = true;
    } else if (doc.state.tool == .select and me.button.pointer() and canvas_select.engaging() and canvas_select.engagePress(doc.state.view.toMm(area, me.p), me.p)) {
        canvas_select.hunt_clear();
    } else if (doc.state.tool == .select and me.button.pointer() and canvas_select.selectionPress(doc.state.view.toMm(area, me.p), me.p)) {
        canvas_select.hunt_clear();
    } else if (doc.state.tool == .select and me.button.pointer() and canvas_dims.pathPress(doc.state.view.toMm(area, me.p), me.p)) {
        // On the chosen track's path: held.
    } else {
        doc.state.press_at = if (me.button.pointer()) doc.state.view.toMm(area, me.p) else null;
        dvui.dragPreStart(me.button, me.p, .{});
    }
}

/// The pointer moving with the canvas holding it: the drag in hand.
fn onMotion(e: *dvui.Event, box: *dvui.BoxWidget, area: dvui.Rect.Physical, me: dvui.Event.Mouse) void {
    canvas_tracks.noteDrag(me.p);
    const at = doc.state.view.toMm(area, me.p);
    canvas_run.point(at, me.p);
    if (flow_view.caret.text_drag) {
        e.handle(@src(), box.data());
        flow_view.textDragTo(at);
    } else if (canvas_run.pressed) {
        // Followed once a frame (`canvas_run.tick`).
        e.handle(@src(), box.data());
    } else if (dvui.dragging(me, null)) |d| {
        e.handle(@src(), box.data());
        // A drag from a panel moves it; from line art, an
        // image or a group, selects and moves it; from empty
        // canvas, pans the plane (the owner, 2026-12-05), and
        // with Ctrl draws out an area to select (or A, Select
        // area, then a drag). Space held (or the middle
        // button) pans too.
        const from = doc.state.press_at;
        const empty = from != null and canvas_pick.grabbedPanel() == null and canvas_pick.dragTakes(from.?) == null and gen_objects.generatedAt(from.?) == null and placed_models.modelAt(from.?) == null;
        const plane = empty and !(canvas_select.primaryMod(me.mod) and writing.flow() == null);
        if (from == null or canvas_navigate.space_pan or doc.state.tool != .select or plane) {
            doc.state.view.fit = null;
            // Shift: along the axis the drag first went.
            var dx = d.x;
            var dy = d.y;
            if (me.mod.shift()) {
                if (canvas_navigate.pan_axis == null and (@abs(dx) > 0 or @abs(dy) > 0)) canvas_navigate.pan_axis = if (@abs(dx) >= @abs(dy)) .x else .y;
                if (canvas_navigate.pan_axis) |ax| switch (ax) {
                    .x => dy = 0,
                    .y => dx = 0,
                };
            } else canvas_navigate.pan_axis = null;
            doc.state.view.cx -= dx / doc.state.view.ppm;
            doc.state.view.cy += dy / doc.state.view.ppm;
        } else if (canvas_pick.grabbedPanel() != null or (canvas_pick.dragTakes(from.?) != null and canvas_pick.isPanelId(canvas_pick.dragTakes(from.?).?))) {
            if (canvas_pick.grabbedPanel() == null) canvas_pick.clickAt(from.?, me.p);
            if (canvas_pick.grabbedPanel()) |pi| _ = canvas_run.hold(.{ .panel = doc.state.model.panels.items[pi].id }, from.?, canvas_tracks.press_px, app.panelBox(pi));
        } else if (gen_objects.generatedAt(from.?)) |id| {
            // A generated object: chosen, and moved as a whole.
            _ = canvas_tracks.pressTarget(.{ .generated = id });
            if (gen_objects.boxOf(id)) |b| _ = canvas_run.hold(.{ .generated = id }, from.?, canvas_tracks.press_px, b);
        } else if (placed_models.modelAt(from.?)) |id| {
            // A placed 3D model: chosen, and moved as a whole.
            _ = canvas_tracks.pressTarget(.{ .placed_model = id });
            if (placed_models.boxOf(id)) |b| _ = canvas_run.hold(.{ .model = id }, from.?, canvas_tracks.press_px, b);
        } else if (canvas_pick.dragTakes(from.?)) |id| {
            if (canvas_select.selectedAt(id) == null) {
                canvas_pick.pick(from.?);
                doc.selection.clearRetainingCapacity();
                doc.selection.append(doc.state.gpa, id) catch {};
            }
            _ = canvas_select.selectionPress(from.?, canvas_tracks.press_px);
        } else if (writing.flow() == null) canvas_run.holdBox(from.?, canvas_tracks.press_px);
        canvas_run.point(at, me.p);
    }
}

/// A release: ends the drag in hand (a move, a resize, a drawn area or shape).
fn onRelease(e: *dvui.Event, box: *dvui.BoxWidget, area: dvui.Rect.Physical, me: dvui.Event.Mouse) void {
    canvas_tracks.pointer_dragged = false;
    e.handle(@src(), box.data());
    if (canvas_run.pressed) {
        canvas_run.release(doc.state.view.toMm(area, me.p), me.p);
    } else if (doc.state.press_consumed) {
        doc.state.press_consumed = false;
    } else if (dvui.dragging(me, null) == null) {
        canvas_pick.clickAt(doc.state.view.toMm(area, me.p), me.p);
    }
    doc.state.press_at = null;
    dvui.captureMouse(null, e.num);
    dvui.dragEnd(me.button);
}
