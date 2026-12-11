//! The Settings space (the owner, 2026-12-07): Graven's preferences as a
//! DVUI widget space, not Graven's vector drawing, shown in one viewport
//! tab (opened again on purpose, a second). It has sections, one per
//! group of configuration, chosen on its left: General, Appearance,
//! Developer and Extensions, the extension manager.
//!
//! The extension manager is where every extension Graven knows is seen:
//! built in or installed, loaded or not, failed or refused (with why). It
//! installs from local .zip files only (the owner, 2026-12-07), loads one
//! now, keeps the auto-load list and its order (the ribbon's order) and
//! removes installed ones. The Browser lists only the loaded ones.
//!
//! A settings view's `target` is its section.

const title_bar = @import("title_bar.zig");
const std = @import("std");
const dvui = @import("dvui");
const app = @import("main.zig");
const docviews = @import("views.zig");
const doc = @import("doc.zig");
const icons = @import("icons.zig");
const iconfile = @import("iconfile.zig");
const display = @import("display.zig");
const ext_icon = @import("ext_icon.zig");
const maturity = @import("maturity.zig");
const canvas_theme = @import("canvas_theme.zig");
const browser_pane = @import("browser_pane.zig");
const wasm_widgets = @import("wasm_widgets.zig");
const config = @import("graven_config");
const layout = @import("graven_layout");
const i18n = @import("i18n.zig");

pub const Section = enum(u8) {
    general,
    appearance,
    developer,
    extensions,

    pub fn label(s: Section) []const u8 {
        return switch (s) {
            .general => "General",
            .appearance => "Appearance",
            .developer => "Developer",
            .extensions => "Extensions",
        };
    }

    fn about(s: Section) []const u8 {
        return switch (s) {
            .general => "Units, saving and where projects go.",
            .appearance => "How the canvas and the chrome around it look.",
            .developer => "Features still being designed or built, and the tools for building Graven.",
            .extensions => "Extensions add operations and widgets to Graven. Every one Graven knows is listed here; the Browser lists those loaded.",
        };
    }
};

const sections = std.enums.values(Section);

fn sectionOf(v: u8) Section {
    const t = app.vl.views[v].target;
    return if (t < sections.len) sections[t] else .general;
}

/// Opens Settings at `section` (else where it was) in the active window:
/// its tab brought forward when one is open, unless `another` asks for a
/// second.
pub fn show(section: ?Section, another: bool) void {
    if (!another) for (0..docviews.max_views) |k| {
        if (app.vl.open[k] and app.vl.views[k].kind == .settings) {
            if (section) |s| app.vl.views[k].target = @backingInt(s);
            app.vl.select(@intCast(k));
            dvui.refresh(null, @src(), null);
            return;
        }
    };
    const target: u32 = @backingInt(section orelse .general);
    if (doc.open_parts.items.len == 0 or app.vl.isEmpty()) {
        if (doc.open_parts.items.len == 0) {
            app.resetViews();
            app.vl.views[0] = .{ .kind = .settings, .target = target };
            app.canvas_prompt = false;
            return;
        }
    }
    const leaf = app.vl.leafOf(app.vl.active) orelse return;
    const nv = app.vl.addTab(app.vl.currentOf(leaf), .{ .kind = .settings, .target = target, .part = doc.curPartId() }) orelse {
        app.tell("No more viewports fit. ");
        return;
    };
    app.vl.select(nv);
    dvui.refresh(null, @src(), null);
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
    para(section.about(), 0, true);
    switch (section) {
        .general => general(),
        .appearance => appearance(),
        .developer => developer(),
        .extensions => extensions(),
    }
}

/// A paragraph, wrapped; `faint` in the muted ink.
fn para(text: []const u8, id: usize, faint: bool) void {
    var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .id_extra = title_bar.nameId(text, @intCast(id)), .margin = .{ .y = 2, .h = 14 }, .padding = .all(0) });
    defer tl.deinit();
    tl.addText(i18n.text(text), .{ .color_text = .{ .color = if (faint) app.colors.chrome_muted else app.colors.chrome_ink } });
}

/// A group's heading, small caps as the panes' are.
fn heading(text: []const u8, id: usize) void {
    dvui.labelNoFmt(@src(), i18n.text(text), .{}, .{ .id_extra = title_bar.nameId(text, @intCast(id)), .font = dvui.Font.theme(.body).larger(-1).withWeight(.bold), .color_text = .{ .color = app.colors.chrome_muted }, .margin = .{ .y = 14, .h = 6 } });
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

/// A setting's row: its name in the left column, then what sets it.
fn rowName(name: []const u8) void {
    app.tagParent(name);
    dvui.labelNoFmt(@src(), i18n.text(name), .{}, .{ .min_size_content = .{ .w = 170 }, .gravity_y = 0.5, .color_text = .{ .color = app.colors.chrome_ink.opacity(0.85) } });
}

/// A setting's note, under its row.
fn note(text: []const u8, id: usize) void {
    var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .id_extra = title_bar.nameId(text, @intCast(id)), .margin = .{ .x = 0, .y = 0, .h = 10 }, .padding = .all(0) });
    defer tl.deinit();
    tl.addText(i18n.text(text), .{ .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = app.colors.chrome_muted } });
}

fn choice(comptime T: type, name: []const u8, value: *T, labels: []const []const u8, id: usize) bool {
    var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = title_bar.nameId(name, @intCast(id)), .margin = .{ .y = 3 } });
    defer row.deinit();
    rowName(name);
    const all = std.enums.values(T);
    var k: usize = 0;
    for (all, 0..) |e, j| if (e == value.*) {
        k = j;
    };
    if (app.tdropdown(@src(), labels, .{ .choice = &k }, .{}, .{ .min_size_content = .{ .w = 220 } }) and k < all.len) {
        value.* = all[k];
        return true;
    }
    return false;
}

// General ---------------------------------------------------------------------

fn general() void {
    heading("New work", 1);
    {
        const names = [_][]const u8{ "Millimetres", "Inches", "Mils (thousandths of an inch)" };
        if (choice(layout.model.Units, "Units for new parts", &app.last_units, &names, 2)) app.tell("New parts start in the units chosen. ");
        note("A part keeps its own units; this is what a new one starts in.", 3);
    }
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 4, .margin = .{ .y = 3 } });
        defer row.deinit();
        rowName("Projects folder");
        dvui.labelNoFmt(@src(), app.projectsFolderShown(dvui.currentWindow().arena()), .{}, .{ .gravity_y = 0.5, .font = dvui.Font.theme(.mono).larger(-1) });
    }
    note("Where a new project's folder is made (files.projects_folder in the shared settings).", 5);
    heading("Saving", 6);
    {
        const steps = [_]u32{ 0, 1, 2, 5, 10, 15, 30 };
        const names = [_][]const u8{ "Never", "Every minute", "Every 2 minutes", "Every 5 minutes", "Every 10 minutes", "Every 15 minutes", "Every 30 minutes" };
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 7, .margin = .{ .y = 3 } });
        defer row.deinit();
        rowName("Autosave");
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
    note("Autosave writes the document itself; Graven keeps no hidden recovery files.", 8);
}

// Appearance ------------------------------------------------------------------

fn appearance() void {
    heading("Canvas", 1);
    {
        var names: [canvas_theme.all.len][]const u8 = undefined;
        for (canvas_theme.all, &names) |t, *n| n.* = t.label();
        var t = canvas_theme.current;
        if (choice(canvas_theme.Theme, "Canvas theme", &t, &names, 2)) app.setCanvasTheme(t);
        note("The light the canvas's layers are seen in. Content keeps its own colours.", 3);
    }
    {
        const names = [_][]const u8{ "Automatic", "Wheel zooms", "Wheel pans" };
        _ = choice(app.ScrollMode, "Scrolling", &app.scroll_mode, &names, 4);
        note("What the mouse wheel does on the canvas. Automatic tells a mouse from a touchpad.", 5);
    }
    heading("Ribbon", 6);
    {
        var names: [std.enums.values(app.RibbonSize).len][]const u8 = undefined;
        for (std.enums.values(app.RibbonSize), &names) |z, *n| n.* = z.label();
        _ = choice(app.RibbonSize, "Key size", &app.ribbon_size, &names, 7);
        note("This machine's: it follows the screen.", 8);
    }
}

// Developer -------------------------------------------------------------------

fn developer() void {
    heading("Unfinished features", 1);
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 2, .margin = .{ .y = 3 } });
        defer row.deinit();
        var on = maturity.on;
        if (app.tcheckbox(@src(), &on, "Developer mode", .{ .gravity_y = 0.5 })) browser_pane.setDeveloperMode(on);
    }
    note("Shows the features still being designed or built, and the developer tools under Tools. Off for testers.", 3);
    heading("Hidden while it is off", 4);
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

/// The extension shown in detail (an index of `wasm_widgets.exts`).
var chosen: usize = 0;

fn extensions() void {
    {
        var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .h = 6 } });
        defer bar.deinit();
        iconButton(@src(), "settings.extensions.install", .download_simple, 0, .{ .gravity_y = 0.5 });
        iconButton(@src(), "settings.extensions.show-folder", .folder_open, 0, .{ .gravity_y = 0.5, .margin = .{ .x = 6 } });
    }
    if (wasm_widgets.extensionsFolder()) |f| note(f, 1);

    heading("Installed and built in", 2);
    const exts = wasm_widgets.exts;
    if (chosen >= exts.len) chosen = 0;
    {
        var list = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .background = true, .color_fill = .{ .color = app.colors.surface }, .border = .all(1), .color_border = .{ .color = app.colors.hairline }, .corners = .all(3) });
        defer list.deinit();
        for (exts, 0..) |*x, i| extensionRow(x, i);
    }

    if (exts.len > 0) details(chosen);

    if (wasm_widgets.refused.items.len > 0) {
        heading("Not loaded", 20);
        note("Packages in the extensions folder that Graven could not take, and why.", 21);
        for (wasm_widgets.refused.items, 0..) |r, k| {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = k, .margin = .{ .y = 2 } });
            defer row.deinit();
            {
                var t = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal });
                defer t.deinit();
                dvui.labelNoFmt(@src(), std.fs.path.basename(r.path), .{}, .{ .font = dvui.Font.theme(.body).withWeight(.bold) });
                dvui.labelNoFmt(@src(), r.why, .{}, .{ .font = dvui.Font.theme(.body).larger(-2), .color_text = .{ .color = app.colors.overflow } });
            }
            iconButton(@src(), "settings.extensions.delete-package", .trash, @intCast(k), .{ .id_extra = k, .gravity_y = 0.5 });
        }
    }
}

/// What extension `x` is doing, in a word.
fn stateOf(x: *const wasm_widgets.Ext) []const u8 {
    if (x.removed) return "Removed";
    if (!x.started) return "Not loaded";
    if (x.failed != null) return "Failed";
    return "Loaded";
}

/// A row of the list: its icon, name and version, its kind and source,
/// its state; a click shows it in detail.
fn extensionRow(x: *const wasm_widgets.Ext, i: usize) void {
    const tag = app.uniqueTag("settings.extensions.extension");
    const on = i == chosen;
    var bw: dvui.ButtonWidget = undefined;
    bw.init(@src(), .{}, .{
        .id_extra = i,
        .expand = .horizontal,
        .tag = tag,
        .label = .{ .text = x.name },
        .margin = .all(0),
        .padding = .{ .x = 10, .y = 7, .w = 12, .h = 7 },
        .corners = .all(0),
        .border = .{ .h = if (i + 1 < wasm_widgets.exts.len) 1 else 0 },
        .color_border = .{ .color = app.colors.hairline.opacity(0.6) },
        .background = true,
        .color_fill = .{ .color = if (on) app.colors.accent_tint else app.colors.surface },
        .color_fill_hover = .{ .color = if (on) app.colors.accent_tint else app.colors.chrome_ink.opacity(0.05) },
        .color_fill_press = .{ .color = app.colors.chrome_ink.opacity(0.1) },
    });
    bw.processEvents();
    bw.drawBackground();
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer row.deinit();
        {
            var ic = dvui.box(@src(), .{}, .{ .min_size_content = .{ .w = 28, .h = 28 }, .max_size_content = .size(.{ .w = 28, .h = 28 }), .gravity_y = 0.5, .margin = .{ .w = 10 } });
            defer ic.deinit();
            if (ext_icon.icon(i)) |tvg| dvui.icon(@src(), x.name, tvg, .{ .fill_color = null, .stroke_color = null }, .{ .expand = .both, .role = .none });
        }
        {
            var t = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .gravity_y = 0.5 });
            defer t.deinit();
            {
                var nr = dvui.box(@src(), .{ .dir = .horizontal }, .{});
                defer nr.deinit();
                dvui.labelNoFmt(@src(), x.name, .{}, .{ .font = dvui.Font.theme(.body).withWeight(.bold), .padding = .all(0) });
                if (x.version.len > 0) dvui.labelNoFmt(@src(), x.version, .{}, .{ .margin = .{ .x = 8 }, .padding = .all(0), .color_text = .{ .color = app.colors.chrome_muted } });
            }
            var sb: [256]u8 = undefined;
            const src = if (x.path.len > 0) std.fs.path.basename(x.path) else "built in";
            dvui.labelNoFmt(@src(), std.fmt.bufPrint(&sb, "{s} · {s}", .{ kindName(x.kind), src }) catch src, .{}, .{ .font = dvui.Font.theme(.body).larger(-2), .padding = .all(0), .color_text = .{ .color = app.colors.chrome_muted } });
        }
        if (autoLoadPos(x.id)) |p| {
            var pb: [32]u8 = undefined;
            chip(std.fmt.bufPrint(&pb, "Starts with Graven · {d}", .{p + 1}) catch "Starts with Graven", false, 1);
        }
        chip(stateOf(x), std.mem.eql(u8, stateOf(x), "Loaded"), 2);
    }
    if (bw.clicked()) app.pushButtonEvent(tag, @intCast(i));
    bw.drawFocus();
    bw.deinit();
    app.recordDrawn(tag, @intCast(i));
}

fn kindName(kind: []const u8) []const u8 {
    if (std.mem.eql(u8, kind, "geometry")) return "Makes geometry";
    if (std.mem.eql(u8, kind, "widgets")) return "Draws its own widgets";
    return kind;
}

/// A small label in a rounded box: `strong` in the accent.
fn chip(text: []const u8, strong: bool, id: usize) void {
    dvui.labelNoFmt(@src(), i18n.text(text), .{}, .{
        .id_extra = id,
        .gravity_y = 0.5,
        .margin = .{ .x = 6 },
        .padding = .{ .x = 7, .y = 2, .w = 7, .h = 2 },
        .font = dvui.Font.theme(.body).larger(-2),
        .background = true,
        .corners = .all(9),
        .color_fill = .{ .color = if (strong) app.colors.accent.opacity(0.14) else app.colors.chrome_ink.opacity(0.07) },
        .color_text = .{ .color = if (strong) app.colors.accent else app.colors.chrome_muted },
    });
}

/// Extension `i` in detail: what it says it is, what it asks of Graven,
/// and what can be done with it.
fn details(i: usize) void {
    const x = &wasm_widgets.exts[i];
    heading(x.name, 10);
    if (x.description.len > 0) para(x.description, 11, false);
    const a = dvui.currentWindow().arena();
    app.propText("Id", "{s}", .{x.id}, 1);
    app.propText("Version", "{s}", .{if (x.version.len > 0) x.version else "not given"}, 2);
    app.propText("Kind", "{s}", .{kindName(x.kind)}, 3);
    app.propText("Source", "{s}", .{if (x.path.len > 0) x.path else "built into Graven"}, 4);
    app.propText("State", "{s}", .{stateOf(x)}, 5);
    if (x.failed) |why| app.propText("Why", "{s}", .{why}, 6);
    app.propText("Module", "{d:.1} KiB", .{@as(f64, @floatFromInt(x.wasm.len)) / 1024}, 7);
    if (x.load_ns > 0) app.propText("Load time", "{d:.1} ms", .{@as(f64, @floatFromInt(x.load_ns)) / 1e6}, 8);
    // What it asks of Graven: its interfaces, as its extension.toml has
    // them (the permissions it would need, shown as browsers show theirs).
    var apis: std.ArrayList(u8) = .empty;
    var res: std.ArrayList(u8) = .empty;
    if (config.toml.parse(a, x.toml, null)) |d| {
        for (d.entries.items) |e| {
            const val = if (e.value == .string) e.value.string else "";
            if (std.mem.startsWith(u8, e.key, "api.")) {
                apis.print(a, "{s}{s} {s}", .{ if (apis.items.len > 0) ", " else "", e.key[4..], val }) catch {};
            } else if (std.mem.startsWith(u8, e.key, "resources.")) {
                res.print(a, "{s}{s}", .{ if (res.items.len > 0) ", " else "", e.key["resources.".len..] }) catch {};
            }
        }
    } else |_| {}
    app.propText("Interfaces", "{s}", .{if (apis.items.len > 0) apis.items else "none"}, 9);
    app.propText("Resources", "{s}", .{if (res.items.len > 0) res.items else "none"}, 10);
    // Other extensions it needs, loaded first. Only id and version are
    // checked, not who signed them (an open item).
    var reqs: std.ArrayList(u8) = .empty;
    for (wasm_widgets.requirements(x)) |r| {
        const have = if (wasm_widgets.indexOf(r.id)) |k| wasm_widgets.exts[k].version else "not installed";
        reqs.print(a, "{s}{s} {s} or later ({s})", .{ if (reqs.items.len > 0) ", " else "", r.id, r.version, have }) catch {};
    }
    app.propText("Requires", "{s}", .{if (reqs.items.len > 0) reqs.items else "nothing"}, 11);

    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 10 } });
        defer row.deinit();
        if (!x.started and !x.removed) iconButton(@src(), "settings.extensions.load", .play, @intCast(i), .{ .margin = .{ .w = 6 } });
        if (!x.removed) {
            var auto = autoLoadPos(x.id) != null;
            if (app.tcheckbox(@src(), &auto, "Load at start", .{ .gravity_y = 0.5, .margin = .{ .w = 10 } })) setAutoLoad(x.id, auto);
        }
        if (autoLoadPos(x.id) != null) {
            iconButton(@src(), "settings.extensions.earlier", .arrow_up, @intCast(i), .{ .margin = .{ .w = 4 } });
            iconButton(@src(), "settings.extensions.later", .arrow_down, @intCast(i), .{ .margin = .{ .w = 6 } });
        }
        _ = dvui.spacer(@src(), .{ .expand = .horizontal });
        if (x.path.len > 0 and !x.removed) iconButton(@src(), "settings.extensions.remove", .trash, @intCast(i), .{});
    }
    if (x.removed and x.started) note("Its package is deleted; it runs until Graven quits.", 12);
    if (autoLoadPos(x.id) != null) note("Extensions loaded at start load in the order shown, which is also the order of their icons in the ribbon.", 13);
}

/// A button with an icon and its label (elements.zig `id`), a virtual key
/// as every button is.
fn iconButton(src: std.builtin.SourceLocation, comptime id: []const u8, comptime icon: icons.Icon, arg: i32, opts: dvui.Options) void {
    const e = comptime @import("elements.zig").get(id);
    const tag = app.uniqueTag(id);
    var bw: dvui.ButtonWidget = undefined;
    const base: dvui.Options = .{ .tag = tag, .label = .{ .text = e.label }, .padding = .{ .x = 10, .y = 5, .w = 12, .h = 5 } };
    bw.init(src, .{}, base.override(opts));
    bw.processEvents();
    bw.drawBackground();
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{});
        defer row.deinit();
        icons.image(@src(), icon, 16, 0, app.colors.accent.opacity(0.4));
        dvui.labelNoFmt(@src(), i18n.text(e.label), .{}, .{ .gravity_y = 0.5, .margin = .{ .x = 6 }, .padding = .all(0) });
    }
    if (bw.clicked()) app.pushButtonEvent(tag, arg);
    bw.drawFocus();
    const r = bw.data().borderRectScale().r;
    bw.deinit();
    if (e.tip.len > 0) dvui.tooltip(src, .{ .active_rect = r }, "{s}", .{i18n.text(e.tip)}, .{ .id_extra = opts.id_extra orelse 0 });
    app.recordDrawn(tag, arg);
}

// The auto-load list ----------------------------------------------------------

/// Where the auto-load list (`extensions.autoload`, ids) has extension
/// `id`, if it does.
pub fn autoLoadPos(id: []const u8) ?usize {
    const ps = &(app.prefs_store orelse return null);
    const v = ps.get("extensions.autoload") orelse return null;
    if (v != .array) return null;
    var n: usize = 0;
    for (v.array) |e| if (e == .string) {
        if (std.mem.eql(u8, e.string, id)) return n;
        n += 1;
    };
    return null;
}

/// The auto-load list's ids, in order.
fn autoLoadList(a: std.mem.Allocator) std.ArrayList(config.toml.Value) {
    var list: std.ArrayList(config.toml.Value) = .empty;
    const ps = &(app.prefs_store orelse return list);
    if (ps.get("extensions.autoload")) |v| if (v == .array) for (v.array) |e| {
        if (e == .string) list.append(a, e) catch {};
    };
    return list;
}

fn putAutoLoad(list: []const config.toml.Value) void {
    const ps = &(app.prefs_store orelse return);
    ps.put("extensions.autoload", .{ .array = list }, .shared);
    if (ps.save(dvui.io)) |msg| app.tell(msg);
}

/// Extension `id` put on (at the end) or taken off the auto-load list, the
/// preferences written at once.
pub fn setAutoLoad(id: []const u8, on: bool) void {
    const a = std.heap.page_allocator;
    var list = autoLoadList(a);
    var k: usize = 0;
    while (k < list.items.len) : (k += 1) if (std.mem.eql(u8, list.items[k].string, id)) {
        _ = list.orderedRemove(k);
        break;
    };
    if (on) list.append(a, .{ .string = a.dupe(u8, id) catch return }) catch return;
    putAutoLoad(list.items);
}

/// Extension `id` moved `by` places along the auto-load list.
fn moveAutoLoad(id: []const u8, by: i32) void {
    const a = std.heap.page_allocator;
    var list = autoLoadList(a);
    const at = autoLoadPos(id) orelse return;
    const to_i = @as(i64, @intCast(at)) + by;
    if (to_i < 0 or to_i >= list.items.len) return;
    const to: usize = @intCast(to_i);
    std.mem.swap(config.toml.Value, &list.items[at], &list.items[to]);
    putAutoLoad(list.items);
}

// Installing ------------------------------------------------------------------

/// The file prompt's answer: zip `path` installed, and shown.
pub fn installFrom(path: []const u8) void {
    if (wasm_widgets.install(path)) |why| {
        var b: [512]u8 = undefined;
        app.tell(std.fmt.bufPrint(&b, "{s} was not installed: {s}. ", .{ std.fs.path.basename(path), why }) catch "The extension was not installed. ");
        return;
    }
    chosen = wasm_widgets.exts.len - 1;
    var b: [256]u8 = undefined;
    app.tell(std.fmt.bufPrint(&b, "Installed {s}: load it now, or at start. ", .{wasm_widgets.exts[chosen].name}) catch "Installed. ");
    show(.extensions, false);
}

/// Opens the extensions folder in the system's file manager.
fn showFolder() void {
    const folder = wasm_widgets.extensionsFolder() orelse return app.tell("There is no extensions folder. ");
    std.Io.Dir.cwd().createDirPath(dvui.io, folder) catch {};
    if (comptime dvui.backend.kind == .sdl3) {
        var b: [std.fs.max_path_bytes + 16]u8 = undefined;
        const url = std.fmt.bufPrintSentinel(&b, "file://{s}", .{folder}, 0) catch return;
        if (dvui.backend.c.SDL_OpenURL(url.ptr)) return;
    }
    var b: [std.fs.max_path_bytes + 64]u8 = undefined;
    app.tell(std.fmt.bufPrint(&b, "The extensions folder is {s}. ", .{folder}) catch "The extensions folder could not be shown. ");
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
            if (arg >= 0 and arg < wasm_widgets.exts.len) chosen = @intCast(arg);
        }
    }.f),
    app.handler("settings.extensions.install", struct {
        fn f(_: i32) void {
            app.askForFile(.install_extension);
        }
    }.f),
    app.handler("settings.extensions.show-folder", struct {
        fn f(_: i32) void {
            showFolder();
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
            if (arg >= 0 and arg < wasm_widgets.exts.len) moveAutoLoad(wasm_widgets.exts[@intCast(arg)].id, -1);
        }
    }.f),
    app.handler("settings.extensions.later", struct {
        fn f(arg: i32) void {
            if (arg >= 0 and arg < wasm_widgets.exts.len) moveAutoLoad(wasm_widgets.exts[@intCast(arg)].id, 1);
        }
    }.f),
    app.handler("settings.extensions.remove", struct {
        fn f(arg: i32) void {
            if (arg < 0 or arg >= wasm_widgets.exts.len) return;
            const x = &wasm_widgets.exts[@intCast(arg)];
            var b: [512]u8 = undefined;
            if (wasm_widgets.remove(@intCast(arg))) |why| return app.tell(std.fmt.bufPrint(&b, "{s} was not removed: {s}. ", .{ x.name, why }) catch "It was not removed. ");
            setAutoLoad(x.id, false);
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
