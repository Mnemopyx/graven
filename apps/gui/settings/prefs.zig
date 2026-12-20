const std = @import("std");
const ribbon_pane = @import("../ribbon_pane.zig");
const dvui = @import("dvui");
const app = @import("../main.zig");
const maturity = @import("../maturity.zig");
const canvas_theme = @import("../canvas/theme.zig");
const browser_pane = @import("../browser_pane.zig");
const layout = @import("graven_layout");
const controls = @import("controls.zig");
const recovery_log = @import("../recovery_log.zig");
const canvas_navigate = @import("../canvas/navigate.zig");
const accepted = @import("../fields.zig");
const flow_view = @import("../flow/view.zig");
const flow_props = @import("../flow/props.zig");
const settings_file = @import("../settings.zig");

pub fn general() void {
    controls.heading("New work", 1);
    {
        const names = [_][]const u8{ "Millimetres", "Inches", "Mils (thousandths of an inch)" };
        if (controls.choice(layout.model.Units, "Units for new parts", &app.last_units, &names, 2)) app.tell("New parts start in the units chosen. ");
        controls.note("A part keeps its own units; this is what a new one starts in.", 3);
    }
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
    controls.note("How long the pointer, a pen, a held key or the keyboard's focus rests on a button before its options open, beside its tooltip. A tap or click still runs the button. This computer's setting only.", 63);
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
