//! The Settings space (the owner, 2026-12-07): Graven's preferences as a
//! DVUI widget space, not Graven's vector drawing, shown in one viewport
//! tab (opened again on purpose, a second). It has sections, one per
//! group of configuration, chosen on its left: General, Appearance,
//! Styles (the project's, stored with the file), Developer and Extensions,
//! the extension manager.
//!
//! The extension manager is where every extension Graven knows is seen:
//! built in or installed, loaded or not, failed or refused (with why). It
//! installs from local .zip files only (the owner, 2026-12-07), loads one
//! now, keeps the auto-load list and its order (the ribbon's order) and
//! removes installed ones. The Browser lists only the loaded ones.
//!
//! A settings view's `target` is its section.

const title_bar = @import("../title_bar.zig");
const std = @import("std");
const dvui = @import("dvui");
const redraw = @import("../redraw.zig");
const app = @import("../main.zig");
const tabs = @import("../tabs.zig");
const prompts = @import("../prompts.zig");
const docviews = @import("graven_ui").views;
const doc = @import("../doc.zig");
const icons = @import("../icons.zig");
const iconfile = @import("../iconfile.zig");
const display = @import("../display.zig");
const ext_icon = @import("../ext_icon.zig");
const maturity = @import("../maturity.zig");
const canvas_theme = @import("../canvas/theme.zig");
const browser_pane = @import("../browser_pane.zig");
const wasm_widgets = @import("../wasm_widgets.zig");
const config = @import("graven_config");
const layout = @import("graven_layout");
const i18n = @import("../i18n.zig");
const controls = @import("controls.zig");
const ext_manager = @import("ext_manager.zig");
const work_folder = @import("work_folder.zig");
const prefs = @import("prefs.zig");
const keymap = @import("../keymap.zig");
const styles_section = @import("styles.zig");

pub const Section = enum(u8) {
    general,
    appearance,
    display,
    panes,
    project,
    styles,
    developer,
    extensions,

    pub fn label(s: Section) []const u8 {
        return switch (s) {
            .general => "General",
            .appearance => "Appearance",
            .display => "Display",
            .panes => "Panes",
            .project => "Project",
            .styles => "Styles",
            .developer => "Developer",
            .extensions => "Extensions",
        };
    }

    fn about(s: Section) []const u8 {
        return switch (s) {
            .general => "Units and entry styles for new work, saving, and this computer's work folder.",
            .appearance => "How the canvas, its grids and construction, the flow editor and the chrome around them look.",
            .display => "This screen's color and size, so what is drawn looks and measures true.",
            .panes => "Where the panes sit, and which stay pinned in.",
            .project => "What this document says about itself: its title, authors, licence and keywords, and when it was saved. 3MF exports carry them.",
            .styles => "This project's styles: made, copied, renamed and edited here, stored with the file. Choosing a style for something stays in its Properties.",
            .developer => "Features still being designed or built, and the tools for building Graven.",
            .extensions => "Extensions add operations and widgets to Graven. Every one Graven knows is listed here; the Browser lists those loaded.",
        };
    }
};

const sections = std.enums.values(Section);

fn sectionOf(v: u8) Section {
    const t = app.vl.views[v].target;
    return if (t < sections.len) sections[@intCast(t)] else .general;
}

/// Opens Settings at `section` (else where it was) in the active window:
/// its tab brought forward when one is open, unless `another` asks for a
/// second.
pub fn show(section: ?Section, another: bool) void {
    if (!another) for (0..docviews.max_views) |k| {
        if (app.vl.open[k] and app.vl.views[k].kind == .settings) {
            if (section) |s| app.vl.views[k].target = @backingInt(s);
            tabs.choose(@intCast(k));
            redraw.ask();
            return;
        }
    };
    const target: u32 = @backingInt(section orelse .general);
    if (!doc.part_open or app.vl.isEmpty()) {
        if (!doc.part_open) {
            app.resetViews();
            app.vl.views[0] = .{ .kind = .settings, .target = target };
            app.canvas_prompt = false;
            return;
        }
    }
    const leaf = app.vl.leafOf(app.vl.active) orelse return;
    const nv = app.vl.addTab(app.vl.currentOf(leaf), .{ .kind = .settings, .target = target }) orelse {
        app.tell("No more viewports fit. ");
        return;
    };
    tabs.choose(nv);
    redraw.ask();
}

/// Settings viewport `v`: its sections on the left, the chosen one's
/// settings beside them.
pub fn view(v: u8) void {
    const saved_group = app.pushGroup("settings");
    defer app.popGroup(saved_group);
    const section = sectionOf(v);
    var whole = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .both, .id_extra = v, .background = true, .color_fill = .{ .color = app.colors.surface } });
    defer whole.deinit();
    nav(v, section);
    var scroll = dvui.scrollArea(@src(), .{ .horizontal = .none }, .{ .expand = .both, .background = true, .color_fill = .{ .color = app.colors.desk } });
    defer scroll.deinit();
    var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .max_size_content = .width(760), .padding = .{ .x = 32, .y = 24, .w = 32, .h = 140 } });
    defer col.deinit();
    dvui.labelNoFmt(@src(), i18n.text(section.label()), .{}, .{ .font = dvui.Font.theme(.title).larger(4), .margin = .{ .h = 2 } });
    controls.para(section.about(), 0, true);
    switch (section) {
        .general => prefs.general(),
        .appearance => prefs.appearance(),
        .display => prefs.displaySection(),
        .panes => prefs.panes(),
        .project => @import("project.zig").project(),
        .styles => styles_section.styles(),
        .developer => prefs.developer(),
        .extensions => ext_manager.extensions(),
    }
}

/// The sections, a column on the left: each its icon and name, the shown
/// one tinted and marked in the accent.
fn nav(v: u8, shown: Section) void {
    var col = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .vertical, .min_size_content = .{ .w = 196 }, .padding = .{ .y = 18, .x = 8, .w = 8 }, .border = .{ .w = 1 }, .color_border = .{ .color = app.colors.hairline } });
    defer col.deinit();
    dvui.labelNoFmt(@src(), i18n.text("Settings"), .{}, .{ .font = dvui.Font.theme(.body).withWeight(.bold), .color_text = .{ .color = app.colors.chrome_ink }, .margin = .{ .x = 10, .h = 10 } });
    for (sections, 0..) |s, i| {
        const tag = app.uniqueTag("settings.section");
        const arg: i32 = @as(i32, v) * 16 + @as(i32, @intCast(i));
        const on = s == shown;
        var bw: dvui.ButtonWidget = undefined;
        bw.init(@src(), .{}, .{
            .id_extra = i,
            .expand = .horizontal,
            .tag = tag,
            .label = .{ .text = s.label() },
            .margin = .{ .y = 1, .h = 1 },
            .padding = .{ .x = 10, .y = 6, .w = 10, .h = 6 },
            .corners = .all(3),
            .border = .all(0),
            .background = true,
            .color_fill = .{ .color = if (on) app.colors.accent_tint else app.colors.surface.opacity(0) },
            .color_fill_hover = .{ .color = if (on) app.colors.accent_tint else app.colors.chrome_ink.opacity(0.06) },
            .color_fill_press = .{ .color = app.colors.chrome_ink.opacity(0.12) },
        });
        bw.processEvents();
        bw.drawBackground();
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
            defer row.deinit();
            sectionIcon(s, i);
            dvui.labelNoFmt(@src(), i18n.text(s.label()), .{}, .{ .gravity_y = 0.5, .margin = .{ .x = 8 }, .padding = .all(0), .font = if (on) dvui.Font.theme(.body).withWeight(.bold) else dvui.Font.theme(.body), .color_text = .{ .color = app.colors.chrome_ink } });
        }
        if (on) {
            const r = bw.data().borderRectScale().r;
            const sc = dvui.windowNaturalScale();
            (dvui.Rect.Physical{ .x = r.x, .y = r.y + 4 * sc, .w = 3 * sc, .h = r.h - 8 * sc }).fill(.all(1), .{ .color = .{ .color = app.colors.accent } });
        }
        if (bw.clicked()) app.pushButtonEvent(tag, arg);
        bw.drawFocus();
        bw.deinit();
        app.recordDrawn(tag, arg);
    }
}

fn sectionIcon(s: Section, i: usize) void {
    const side: f32 = 18;
    switch (s) {
        .general => icons.image(@src(), .sliders_horizontal, side, i, app.colors.accent.opacity(0.4)),
        .appearance => icons.image(@src(), .palette, side, i, app.colors.accent.opacity(0.4)),
        .display => icons.image(@src(), .monitor, side, i, app.colors.accent.opacity(0.4)),
        .panes => icons.image(@src(), .sliders_horizontal, side, i, app.colors.accent.opacity(0.4)),
        .project => icons.image(@src(), .file, side, i, app.colors.accent.opacity(0.4)),
        .styles => icons.image(@src(), .text_aa, side, i, app.colors.accent.opacity(0.4)),
        .developer => icons.image(@src(), .code, side, i, app.colors.accent.opacity(0.4)),
        .extensions => {
            var ic = dvui.box(@src(), .{}, .{ .id_extra = i, .min_size_content = .{ .w = side, .h = side }, .max_size_content = .size(.{ .w = side, .h = side }), .gravity_y = 0.5 });
            defer ic.deinit();
            const c = iconfile.get("extensions") orelse return;
            const scheme: iconfile.Scheme = if (dvui.themeGet().dark) .dark else .own;
            const ink = iconfile.schemeInk(c, scheme) orelse app.colors.chrome_ink;
            _ = iconfile.drawIn("extensions", ic.data().contentRectScale().r, display.fix(ink), display.fix(dvui.Color.white), scheme);
        },
    }
}

pub const handlers = [_]app.ButtonHandler{
    app.handler("settings.open", struct {
        fn f(_: i32) void {
            show(null, false);
        }
    }.f),
    app.handler("settings.open-another", struct {
        fn f(_: i32) void {
            show(null, true);
        }
    }.f),
    app.handler("extensions.manage", struct {
        fn f(_: i32) void {
            show(.extensions, false);
        }
    }.f),
    app.handler("settings.section", struct {
        fn f(arg: i32) void {
            if (arg < 0) return;
            const v: usize = @intCast(@divTrunc(arg, 16));
            const s: u32 = @intCast(@mod(arg, 16));
            if (v < docviews.max_views and app.vl.open[v] and app.vl.views[v].kind == .settings and s < sections.len) app.vl.views[v].target = s;
        }
    }.f),
    app.handler("settings.extensions.extension", struct {
        fn f(arg: i32) void {
            if (arg >= 0 and arg < wasm_widgets.exts.len) ext_manager.chosen = @intCast(arg);
        }
    }.f),
    app.handler("settings.extensions.install", struct {
        fn f(_: i32) void {
            prompts.ask(.install_extension);
        }
    }.f),
    app.handler("settings.display-correction", struct {
        fn f(_: i32) void {
            _ = app.runAction(.{ .action = keymap.act("view.display-correction"), .arg = 0 });
        }
    }.f),
    app.handler("settings.calibrate-screen-size", struct {
        fn f(_: i32) void {
            _ = app.runAction(.{ .action = keymap.act("view.calibrate-screen-size"), .arg = 0 });
        }
    }.f),
    app.handler("settings.save-pane-layout", struct {
        fn f(_: i32) void {
            _ = app.runAction(.{ .action = keymap.act("panes.layout-save-as"), .arg = 0 });
        }
    }.f),
    app.handler("settings.reset-pane-layout", struct {
        fn f(_: i32) void {
            _ = app.runAction(.{ .action = keymap.act("panes.layout-reset"), .arg = 0 });
        }
    }.f),
    app.handler("settings.show-work-folder", struct {
        fn f(_: i32) void {
            work_folder.show();
        }
    }.f),
    app.handler("settings.check-work-folder", struct {
        fn f(_: i32) void {
            work_folder.recheck();
        }
    }.f),
    app.handler("settings.default-work-folder", struct {
        fn f(_: i32) void {
            work_folder.set("");
        }
    }.f),
    app.handler("settings.extensions.show-folder", struct {
        fn f(_: i32) void {
            ext_manager.showFolder();
        }
    }.f),
    app.handler("settings.extensions.load", struct {
        fn f(arg: i32) void {
            if (arg < 0 or arg >= wasm_widgets.exts.len) return;
            const x = &wasm_widgets.exts[@intCast(arg)];
            var b: [512]u8 = undefined;
            if (wasm_widgets.ready(@intCast(arg))) {
                app.tell(std.fmt.bufPrint(&b, "Loaded {s}. ", .{x.name}) catch "Loaded. ");
            } else app.tell(std.fmt.bufPrint(&b, "{s} failed to load: {s}. ", .{ x.name, x.failed orelse "see the log" }) catch "It failed to load. ");
        }
    }.f),
    app.handler("settings.extensions.earlier", struct {
        fn f(arg: i32) void {
            if (arg >= 0 and arg < wasm_widgets.exts.len) ext_manager.moveAutoLoad(wasm_widgets.exts[@intCast(arg)].id, -1);
        }
    }.f),
    app.handler("settings.extensions.later", struct {
        fn f(arg: i32) void {
            if (arg >= 0 and arg < wasm_widgets.exts.len) ext_manager.moveAutoLoad(wasm_widgets.exts[@intCast(arg)].id, 1);
        }
    }.f),
    app.handler("settings.extensions.remove", struct {
        fn f(arg: i32) void {
            if (arg < 0 or arg >= wasm_widgets.exts.len) return;
            const x = &wasm_widgets.exts[@intCast(arg)];
            var b: [512]u8 = undefined;
            if (wasm_widgets.remove(@intCast(arg))) |why| return app.tell(std.fmt.bufPrint(&b, "{s} was not removed: {s}. ", .{ x.name, why }) catch "It was not removed. ");
            ext_manager.setAutoLoad(x.id, false);
            app.tell(std.fmt.bufPrint(&b, "Removed {s}{s}. ", .{ x.name, if (x.started) " (it runs until Graven quits)" else "" }) catch "Removed. ");
        }
    }.f),
    app.handler("settings.extensions.delete-package", struct {
        fn f(arg: i32) void {
            if (arg < 0) return;
            if (wasm_widgets.removeRefused(@intCast(arg))) |why| app.tell(why);
        }
    }.f),
};
