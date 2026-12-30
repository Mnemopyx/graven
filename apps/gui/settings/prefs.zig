const std = @import("std");
const ribbon_pane = @import("../ribbon_pane.zig");
const dvui = @import("dvui");
const i18n = @import("../i18n.zig");
const words = @import("../words.zig");
const app = @import("../main.zig");
const maturity = @import("../maturity.zig");
const canvas_theme = @import("../canvas/theme.zig");
const browser_pane = @import("../browser_pane.zig");
const layout = @import("graven_layout");
const controls = @import("controls.zig");
const title_bar = @import("../title_bar.zig");
const sketch_run = @import("../sketch/run.zig");
const following = @import("../following.zig");
const recovery_log = @import("../recovery_log.zig");
const canvas_navigate = @import("../canvas/navigate.zig");
const accepted = @import("../fields.zig");
const flow_view = @import("../flow/view.zig");
const flow_props = @import("../flow/props.zig");
const settings_file = @import("../settings.zig");
const sketch_place = @import("../sketch/place.zig");
const canvas_grids = @import("../canvas/grids.zig");
const construction_style = @import("../canvas/construction.zig");

pub fn general() void {
    controls.heading("New work", 1);
    // Default units for length and angle (Mnemopyx, 2026-12-21).
    {
        const saved = app.pushGroup("settings.default-units");
        defer app.popGroup(saved);
        const fresh = &layout.model.measure.fresh;
        {
            var labels: [accepted.length_choices.len][]const u8 = undefined;
            var k: usize = 0;
            for (accepted.length_choices, 0..) |c, j| {
                labels[j] = c.label;
                if (c.unit == fresh.length) k = j;
            }
            var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = 2, .margin = .{ .y = 3 } });
            defer row.deinit();
            controls.rowName(app.asElement("settings.default-units.length"));
            if (app.tdropdown(@src(), &labels, .{ .choice = &k }, .{}, .{ .min_size_content = .{ .w = 220 }, .id_extra = 2 })) app.setDefaultLength(accepted.length_choices[k].unit);
        }
        {
            var labels: [accepted.angle_choices.len][]const u8 = undefined;
            var k: usize = 0;
            for (accepted.angle_choices, 0..) |c, j| {
                labels[j] = c.label;
                if (c.unit == fresh.angle) k = j;
            }
            var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = 4, .margin = .{ .y = 3 } });
            defer row.deinit();
            controls.rowName(app.asElement("settings.default-units.angle"));
            if (app.tdropdown(@src(), &labels, .{ .choice = &k }, .{}, .{ .min_size_content = .{ .w = 220 }, .id_extra = 4 })) app.setDefaultAngle(accepted.angle_choices[k].unit);
        }
        controls.note("A new canvas, frame or sketch takes these units: its unit pop-ups start in them and what is made in it is measured in them (a pop-up then changes that space's own). A value keeps the unit it was typed in.", 3);
    }
    // The interface's language: the system's, or one chosen; switched at
    // once (in a canvas's Properties until 2026-12-29).
    {
        controls.heading("Language", 25);
        var names: [i18n.offered.len][]const u8 = undefined;
        var k: usize = 0;
        for (i18n.offered, 0..) |o, j| {
            names[j] = o.name;
            if (std.ascii.eqlIgnoreCase(o.tag, app.ui_lang_choice[0..app.ui_lang_choice_len])) k = j;
        }
        var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = 26, .margin = .{ .y = 3 } });
        defer row.deinit();
        controls.rowName(app.asElement("settings.language"));
        if (app.tdropdown(@src(), &names, .{ .choice = &k }, .{}, .{ .min_size_content = .{ .w = 220 }, .id_extra = 26 })) app.chooseLanguage(i18n.offered[k].tag);
    }
    controls.note(words.fmt("In use: {s}, with {s} measures.", .{ app.ui_lang.tag, @tagName(app.measurement) }), 27);
    // The length units the unit pop-ups offer (Mnemopyx, 2026-12-20). A
    // unit typed in a field is kept whether or not it is listed.
    {
        controls.heading("Length units offered", 30);
        const saved = app.pushGroup("settings.length-units");
        defer app.popGroup(saved);
        var changed = false;
        {
            // A list of its own, about five rows tall, scrolling inside
            // (Mnemopyx, 2026-12-20): the page does not grow with it.
            var list = dvui.scrollArea(@src(), .{ .horizontal = .none }, .{ .id_extra = 30, .min_size_content = .{ .w = 300, .h = 168 }, .max_size_content = .{ .w = 300, .h = 168 }, .margin = .{ .x = controls.indent(), .y = 4 }, .border = dvui.Rect.all(1) });
            defer list.deinit();
            for (&accepted.length_choices, 0..) |*c, k| {
                if (app.tcheckbox(@src(), &c.on, c.label, .{ .id_extra = 31 + k, .margin = .{ .x = 8, .y = 2 } })) changed = true;
            }
        }
        if (changed) if (app.prefs_store) |*ps| {
            const a = dvui.currentWindow().arena();
            const names = accepted.lengthChoiceNames(a) catch &.{};
            if (a.alloc(settings_file.Value, names.len)) |vals| {
                for (names, 0..) |nm, i| vals[i] = .{ .string = nm };
                ps.put("units.lengths", .{ .array = vals }, .shared);
                if (ps.save(dvui.io)) |msg| app.tell(msg);
            } else |_| {}
        };
        controls.note("The units each length's pop-up offers. Any unit can still be typed, and a value keeps the unit it was given.", 50);
    }
    // The flow editor's preferences (Mnemopyx, 2026-12-17: preferences
    // live in Settings, not in a flow's Properties).
    {
        const saved = app.pushGroup("flow-editor");
        defer app.popGroup(saved);
        var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = 11, .margin = .{ .y = 3 } });
        defer row.deinit();
        controls.rowName(app.asElement("flow-editor.markup"));
        var box = dvui.box(@src(), .{}, .{ .min_size_content = .{ .w = 220 }, .gravity_y = controls.rowGravity() });
        defer box.deinit();
        if (flow_props.markupChoice(@src(), flow_view.flow_editor_markup, 11)) |k| flow_view.setFlowEditorMarkup(k);
    }
    controls.note("New flow offers this one first. A flow keeps the entry style it was made with.", 12);
    // The dwell time (Mnemopyx, 2026-12-20, UI style guide).
    controls.heading("Pointer and keys", 60);
    {
        const steps = [_]i64{ 300, 400, 500, 700, 1000 };
        const names = [_][]const u8{ "0.3 seconds", "0.4 seconds", "0.5 seconds", "0.7 seconds", "1 second" };
        var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = 61, .margin = .{ .y = 3 } });
        defer row.deinit();
        controls.rowName("Dwell time");
        var k: usize = 2;
        for (steps, 0..) |m, j| if (m == ribbon_pane.dwell_ms) {
            k = j;
        };
        if (app.tdropdown(@src(), &names, .{ .choice = &k }, .{}, .{ .min_size_content = .{ .w = 220 }, .id_extra = 62 })) {
            ribbon_pane.dwell_ms = steps[k];
            if (app.prefs_store) |*ps| {
                ps.put("ui.dwell_ms", .{ .integer = steps[k] }, .local);
                if (ps.save(dvui.io)) |msg| app.tell(msg);
            }
        }
    }
    controls.note("How long the pointer, a pen, a held key or the keyboard's focus rests on a button before its options open. Its tooltip waits as long, and on a button with options comes after them. A tap or click still runs the button. This computer's setting only.", 63);
    // The menu bar (Mnemopyx, 2026-12-30: hidden, Alt shows it).
    {
        var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = 65, .margin = .{ .y = 3 } });
        defer row.deinit();
        var on = title_bar.menu_bar;
        if (app.tcheckbox(@src(), &on, "Show the menu bar", .{ .gravity_y = 0.5, .tag = app.uniqueTag("settings.menu-bar") })) {
            title_bar.menu_bar = on;
            if (app.prefs_store) |*ps| {
                ps.put("ui.menu_bar", .{ .boolean = on }, .local);
                if (ps.save(dvui.io)) |msg| app.tell(msg);
            }
        }
    }
    controls.note("Every command of the menu bar has a key, a key on the ribbon or the title bar, or a place in the pop-up a right-click or a held touch opens; command search (F3) finds them all. Hidden, Alt shows it until a menu is used. This computer's setting only.", 66);
    // How far from level, upright, parallel or square a line still is, to
    // be offered so.
    {
        const steps = [_]f32{ 1, 2, 5, 10, 20 };
        const names = [_][]const u8{ "1 %", "2 %", "5 %", "10 %", "20 %" };
        var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = 71, .margin = .{ .y = 3 } });
        defer row.deinit();
        controls.rowName("Nearly level");
        var k: usize = 0;
        for (steps, 0..) |m, j| if (m <= sketch_place.sk_auto.level_pct) {
            k = j;
        };
        if (app.tdropdown(@src(), &names, .{ .choice = &k }, .{}, .{ .min_size_content = .{ .w = 220 }, .id_extra = 72 })) sketch_place.sk_auto.level_pct = steps[k];
    }
    controls.note("The slope within which a line being drawn is offered as level or upright, or as parallel or square to another.", 73);
    // What escape does part way through a tool (Mnemopyx, 2026-12-23): one
    // setting for every tool.
    {
        const does = [_]@TypeOf(sketch_run.escape_does){ .back, .cancel, .deselect };
        const names = [_][]const u8{ "Goes back one step", "Starts the tool again", "Puts the tool away" };
        var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = 64, .margin = .{ .y = 3 } });
        defer row.deinit();
        controls.rowName("Escape in a tool");
        var k: usize = std.mem.indexOfScalar(@TypeOf(sketch_run.escape_does), &does, sketch_run.escape_does) orelse 0;
        if (app.tdropdown(@src(), &names, .{ .choice = &k }, .{}, .{ .min_size_content = .{ .w = 220 }, .id_extra = 65 })) {
            sketch_run.escape_does = does[k];
            if (app.prefs_store) |*ps| {
                ps.put("tools.escape", .{ .string = @tagName(does[k]) }, .shared);
                if (ps.save(dvui.io)) |msg| app.tell(msg);
            }
        }
    }
    controls.note("What Escape does part way through a sketch tool: takes back the last click; or drops the clicks, the tool still chosen; or puts the tool away. With no clicks yet, each puts the tool away. A drag let go this way moves nothing.", 66);
    followRows();
    controls.heading("Saving", 6);
    {
        const steps = [_]u32{ 2, 10, 30, 60, 300, 0 };
        const names = [_][]const u8{ "Every 2 seconds", "Every 10 seconds", "Every 30 seconds", "Every minute", "Every 5 minutes", "Never" };
        var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = 7, .margin = .{ .y = 3 } });
        defer row.deinit();
        controls.rowName("Recovery log");
        var k: usize = 0;
        for (steps, 0..) |m, j| if (m == recovery_log.every_seconds) {
            k = j;
        };
        if (app.tdropdown(@src(), &names, .{ .choice = &k }, .{}, .{ .min_size_content = .{ .w = 220 } })) {
            recovery_log.every_seconds = steps[k];
            if (app.prefs_store) |*ps| {
                ps.put("files.recovery_seconds", .{ .integer = steps[k] }, .local);
                if (ps.save(dvui.io)) |msg| app.tell(msg);
            }
        }
    }
    controls.note("A file changes only when you save it. Until then, what you have done is kept in the recovery log in the work folder, on this computer: if Graven ends without saving, your changes are offered back when you open the file again.", 8);
    if (recovery_log.trouble) |t| controls.note(t, 21);
    controls.heading("This computer", 9);
    @import("work_folder.zig").rows(10);
    controls.note("Saves are put together here before they are written where you save them, and the recovery log is kept here. It must be on this computer's own disk, not in memory or across a network, with room for your largest file. This computer's setting only (files.work_folder in its local settings).", 20);
}

/// How closely other views follow a sketch being drawn (Mnemopyx,
/// 2026-12-26): a filter of `following.kinds`, with its times.
fn followRows() void {
    {
        var names: [following.kinds.len + 1][]const u8 = undefined;
        for (following.kinds, names[0..following.kinds.len]) |k, *n| n.* = i18n.text(k.title);
        names[following.kinds.len] = i18n.text("Only when it is updated");
        var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = 70, .margin = .{ .y = 3 } });
        defer row.deinit();
        controls.rowName(app.asElement("settings.follow-sketch"));
        var k = following.choice();
        if (app.tdropdown(@src(), &names, .{ .choice = &k }, .{}, .{ .min_size_content = .{ .w = 220 }, .id_extra = 71 })) {
            following.choose(k);
            following.save();
        }
    }
    var buf: [4]following.Setting = undefined;
    const steps = [_]i64{ 10, 25, 50, 100, 250, 500, 1000 };
    for (following.settings(&buf), 0..) |s, i| {
        var names: [steps.len][]const u8 = undefined;
        const a = dvui.currentWindow().arena();
        // (A time that is not one of these, from the file, stands at the
        // next.)
        var k: usize = steps.len - 1;
        for (steps, &names, 0..) |ms, *n, j| {
            n.* = std.fmt.allocPrint(a, "{d} ms", .{ms}) catch "";
            if (steps[steps.len - 1 - j] * std.time.ns_per_ms >= s.value.*) k = steps.len - 1 - j;
        }
        var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = 72 + i, .margin = .{ .y = 3 } });
        defer row.deinit();
        const name = if (std.mem.eql(u8, s.name, "interval")) "Interval" else if (std.mem.eql(u8, s.name, "quiet")) "Quiet for" else if (std.mem.eql(u8, s.name, "longest")) "Longest wait" else s.name;
        controls.rowName(name);
        if (app.tdropdown(@src(), &names, .{ .choice = &k }, .{}, .{ .min_size_content = .{ .w = 220 }, .id_extra = 80 + i })) {
            s.value.* = steps[k] * std.time.ns_per_ms;
            following.save();
        }
    }
    controls.note("Canvases and 3D views on screen beside a sketch show what is made from it as you draw. Live: each change as it comes. At most every so often: the newest, no more often than the interval. On commit: each step once it is finished, not while it is dragged. Coalescing: steps close together, once you pause. Whatever is chosen, what is made from the sketch changes in the document only when you update it.", 90);
}

// Appearance ------------------------------------------------------------------

pub fn appearance() void {
    controls.heading("Canvas", 1);
    {
        var names: [canvas_theme.all.len][]const u8 = undefined;
        for (canvas_theme.all, &names) |t, *n| n.* = t.label();
        var t = canvas_theme.current;
        if (controls.choice(canvas_theme.Theme, "Canvas theme", &t, &names, 2)) app.setCanvasTheme(t);
        controls.note("The light the canvas's layers are seen in. Content keeps its own colours.", 3);
    }
    {
        const names = [_][]const u8{ "Automatic", "Wheel zooms", "Wheel pans" };
        _ = controls.choice(canvas_navigate.ScrollMode, "Scrolling", &canvas_navigate.scroll_mode, &names, 4);
        controls.note("What the mouse wheel does on the canvas. Automatic tells a mouse from a touchpad.", 5);
    }
    // How grids are drawn, and the construction style: everything drawn
    // to help drawing, in one colour, line pattern and point mark (from
    // the View menu, Mnemopyx, 2026-12-20: preferences live here).
    {
        const names = [_][]const u8{ "Lines", "Dots", "Pluses" };
        var g = canvas_grids.gridLook();
        if (controls.choice(@TypeOf(g), "Grids drawn as", &g, &names, 20)) canvas_grids.grid_mode = g;
        controls.note("How a canvas's or a frame's grid is drawn. Whether it has one is the View menu's Grid.", 21);
    }
    controls.heading("Construction", 22);
    {
        const cs = &construction_style.style;
        var names: [construction_style.hues.len][]const u8 = undefined;
        for (construction_style.hues, &names) |h, *n| n.* = h.label;
        var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = 23, .margin = .{ .y = 3 } });
        defer row.deinit();
        controls.rowName("Construction color");
        var k: usize = construction_style.hueIndex() orelse 0;
        if (app.tdropdown(@src(), &names, .{ .choice = &k }, .{}, .{ .min_size_content = .{ .w = 220 }, .id_extra = 24 }) and k < names.len) {
            cs.rgb = construction_style.hues[k].rgb;
            app.setPalette();
        }
    }
    {
        const cs = &construction_style.style;
        const pv = comptime std.enums.values(construction_style.Pattern);
        var pn: [pv.len][]const u8 = undefined;
        for (pv, &pn) |x, *n| n.* = x.label();
        _ = controls.choice(construction_style.Pattern, "Construction lines", &cs.pattern, &pn, 25);
        const mv = comptime std.enums.values(construction_style.Mark);
        var mn: [mv.len][]const u8 = undefined;
        for (mv, &mn) |x, *n| n.* = x.label();
        _ = controls.choice(construction_style.Mark, "Construction points", &cs.mark, &mn, 26);
        controls.note("Construction lines and points, snapping marks and every other drawing assist, in sketches and on the canvas.", 27);
    }
    controls.heading("Flow editor", 9);
    {
        const saved = app.pushGroup("flow-editor");
        defer app.popGroup(saved);
        var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = 10, .margin = .{ .y = 3 } });
        defer row.deinit();
        controls.rowName(app.asElement("flow-editor.text-size"));
        var box = dvui.box(@src(), .{}, .{ .min_size_content = .{ .w = 220 }, .gravity_y = controls.rowGravity() });
        defer box.deinit();
        if (accepted.numberField(@src(), f64, flow_view.flow_editor_pt, 6, 48, .{ .expand = .horizontal, .id_extra = 10 })) |v| flow_view.setFlowEditorPt(@floatCast(v));
    }
    controls.note("The size text is set in while you write a flow, in real points on this screen. The flow's own styles decide how it looks where it is placed.", 11);
    controls.heading("Ribbon", 6);
    {
        var names: [std.enums.values(app.RibbonSize).len][]const u8 = undefined;
        for (std.enums.values(app.RibbonSize), &names) |z, *n| n.* = z.label();
        _ = controls.choice(app.RibbonSize, "Key size", &app.ribbon_size, &names, 7);
        controls.note("This machine's: it follows the screen.", 8);
    }
}

// Display ---------------------------------------------------------------------

pub fn displaySection() void {
    controls.heading("This screen", 1);
    buttonRow("Color", "settings.display-correction");
    controls.note("Gamma and white point for this screen, and its color profile.", 3);
    buttonRow("Size", "settings.calibrate-screen-size");
    controls.note("Measure a line on the screen with a ruler, so 1:1 on the canvas is true size. This computer's setting only.", 5);
}

fn buttonRow(name: []const u8, id: []const u8) void {
    var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(id, 0), .margin = .{ .y = 3 } });
    defer row.deinit();
    dvui.labelNoFmt(@src(), i18n.text(name), .{}, .{ .min_size_content = .{ .w = 170 }, .gravity_y = 0.5, .color_text = .{ .color = app.colors.chrome_ink.opacity(0.85) } });
    app.keyButton(@src(), id, 0, .{ .tag = id, .gravity_y = 0.5 });
}

// Panes -----------------------------------------------------------------------

pub fn panes() void {
    controls.heading("Layout", 1);
    {
        const names = app.layoutNames();
        var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = 2, .margin = .{ .y = 3 } });
        defer row.deinit();
        controls.rowName("Pane layout");
        var k: usize = 0;
        for (names, 0..) |n, j| if (std.mem.eql(u8, n, app.layout_name)) {
            k = j;
        };
        if (app.tdropdown(@src(), names, .{ .choice = &k }, .{}, .{ .min_size_content = .{ .w = 220 }, .id_extra = 3 }) and k < names.len) app.useLayout(names[k]);
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = 4, .margin = .{ .x = controls.indent(), .y = 3 } });
        defer row.deinit();
        app.keyButton(@src(), "settings.save-pane-layout", 0, .{ .tag = "settings.save-pane-layout", .gravity_y = 0.5 });
        app.keyButton(@src(), "settings.reset-pane-layout", 0, .{ .tag = "settings.reset-pane-layout", .gravity_y = 0.5, .margin = .{ .x = 12, .y = 4, .w = 4, .h = 4 } });
    }
    controls.note("Where the panes sit and how wide they are, saved under a name. The View menu's Next pane layout steps through them.", 5);
    controls.heading("Pinned in", 6);
    for (app.all_panes, 0..) |pane, i| {
        var on = pane.pinned;
        if (app.tcheckbox(@src(), &on, pane.name, .{ .id_extra = 10 + i, .tag = app.uniqueTag("settings.pane-pinned"), .margin = .{ .x = 4, .y = 2 } })) app.applyTab(pane, .toggle);
    }
    controls.note("A pinned pane stays shown and narrows the views beside it; one not pinned slides out when the pointer reaches its tab, over the views. A click on a pane's tab sets it too.", 30);
}

// Developer -------------------------------------------------------------------

pub fn developer() void {
    controls.heading("Unfinished features", 1);
    {
        var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = 2, .margin = .{ .y = 3 } });
        defer row.deinit();
        var on = maturity.on;
        if (app.tcheckbox(@src(), &on, "Developer mode", .{ .gravity_y = 0.5 })) browser_pane.setDeveloperMode(on);
    }
    controls.note("Shows the features still being designed or built, and the developer tools under Tools. Off for testers.", 3);
    // The tools for building Graven (the Tools menu's, as the menu bar
    // goes): shown with developer mode on.
    if (maturity.on) {
        controls.heading("Developer tools", 40);
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = 41, .margin = .{ .x = controls.indent(), .y = 3 } });
        defer row.deinit();
        inline for (.{ "settings.highlight-changes", "settings.links", "settings.wasm-widgets" }, 0..) |id, k| {
            app.keyButton(@src(), id, 0, .{ .tag = id, .gravity_y = 0.5, .id_extra = k, .margin = .{ .x = if (k == 0) 0 else 12, .y = 4, .w = 4, .h = 4 } });
        }
    }
    controls.heading("Hidden while it is off", 4);
    var last: []const u8 = "";
    var n: usize = 0;
    for (maturity.unfinished) |e| {
        if (std.mem.eql(u8, e.what, last)) continue;
        last = e.what;
        dvui.labelNoFmt(@src(), e.what, .{}, .{ .id_extra = n, .margin = .{ .x = 4, .y = 1, .h = 1 }, .color_text = .{ .color = app.colors.chrome_ink.opacity(if (maturity.on) 1 else 0.6) } });
        n += 1;
    }
}

// Extensions ------------------------------------------------------------------
