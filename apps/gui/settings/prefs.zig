const std = @import("std");
const dvui = @import("dvui");
const app = @import("../main.zig");
const maturity = @import("../maturity.zig");
const canvas_theme = @import("../canvas/theme.zig");
const browser_pane = @import("../browser_pane.zig");
const layout = @import("graven_layout");
const controls = @import("controls.zig");
const canvas_navigate = @import("../canvas/navigate.zig");

pub fn general() void {
    controls.heading("New work", 1);
    {
        const names = [_][]const u8{ "Millimetres", "Inches", "Mils (thousandths of an inch)" };
        if (controls.choice(layout.model.Units, "Units for new parts", &app.last_units, &names, 2)) app.tell("New parts start in the units chosen. ");
        controls.note("A part keeps its own units; this is what a new one starts in.", 3);
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 4, .margin = .{ .y = 3 } });
        defer row.deinit();
        controls.rowName("Projects folder");
        dvui.labelNoFmt(@src(), app.projectsFolderShown(dvui.currentWindow().arena()), .{}, .{ .gravity_y = 0.5, .font = dvui.Font.theme(.mono).larger(-1) });
    }
    controls.note("Where a new project's folder is made (files.projects_folder in the shared settings).", 5);
    controls.heading("Saving", 6);
    {
        const steps = [_]u32{ 0, 1, 2, 5, 10, 15, 30 };
        const names = [_][]const u8{ "Never", "Every minute", "Every 2 minutes", "Every 5 minutes", "Every 10 minutes", "Every 15 minutes", "Every 30 minutes" };
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 7, .margin = .{ .y = 3 } });
        defer row.deinit();
        controls.rowName("Autosave");
        var k: usize = 2;
        for (steps, 0..) |m, j| if (m == app.autosave_minutes) {
            k = j;
        };
        if (app.tdropdown(@src(), &names, .{ .choice = &k }, .{}, .{ .min_size_content = .{ .w = 220 } })) {
            app.autosave_minutes = steps[k];
            if (app.prefs_store) |*ps| {
                ps.put("files.autosave_minutes", .{ .integer = steps[k] }, .shared);
                if (ps.save(dvui.io)) |msg| app.tell(msg);
            }
        }
    }
    controls.note("Autosave writes the document itself; Graven keeps no hidden recovery files.", 8);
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
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 2, .margin = .{ .y = 3 } });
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
