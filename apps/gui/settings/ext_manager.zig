const std = @import("std");
const dvui = @import("dvui");
const app = @import("../main.zig");
const files = @import("../files.zig");
const icons = @import("../icons.zig");
const ext_icon = @import("../ext_icon.zig");
const wasm_widgets = @import("../wasm_widgets.zig");
const config = @import("graven_config");
const i18n = @import("../i18n.zig");
const controls = @import("controls.zig");
const settings_view = @import("view.zig");

/// The extension shown in detail (an index of `wasm_widgets.exts`).
pub var chosen: usize = 0;

pub fn extensions() void {
    {
        var bar = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .h = 6 } });
        defer bar.deinit();
        iconButton(@src(), "settings.extensions.install", .download_simple, 0, .{ .gravity_y = 0.5 });
        iconButton(@src(), "settings.extensions.show-folder", .folder_open, 0, .{ .gravity_y = 0.5, .margin = .{ .x = 6 } });
    }
    if (wasm_widgets.extensionsFolder()) |f| controls.note(f, 1);

    controls.heading("Installed and built in", 2);
    const exts = wasm_widgets.exts;
    if (chosen >= exts.len) chosen = 0;
    {
        var list = dvui.box(@src(), .{ .dir = .vertical }, .{ .expand = .horizontal, .background = true, .color_fill = .{ .color = app.colors.surface }, .border = .all(1), .color_border = .{ .color = app.colors.hairline }, .corners = .all(3) });
        defer list.deinit();
        for (exts, 0..) |*x, i| extensionRow(x, i);
    }

    if (exts.len > 0) details(chosen);

    if (wasm_widgets.refused.items.len > 0) {
        controls.heading("Not loaded", 20);
        controls.note("Packages in the extensions folder that Graven could not take, and why.", 21);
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
pub fn chip(text: []const u8, strong: bool, id: usize) void {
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
    controls.heading(x.name, 10);
    if (x.description.len > 0) controls.para(x.description, 11, false);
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
    if (x.removed and x.started) controls.note("Its package is deleted; it runs until Graven quits.", 12);
    if (autoLoadPos(x.id) != null) controls.note("Extensions loaded at start load in the order shown, which is also the order of their icons in the ribbon.", 13);
}

/// A button with an icon and its label (elements.zig `id`), a virtual key
/// as every button is.
pub fn iconButton(src: std.builtin.SourceLocation, comptime id: []const u8, comptime icon: icons.Icon, arg: i32, opts: dvui.Options) void {
    const e = comptime @import("../elements.zig").get(id);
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
    if (e.tip.len > 0) dvui.tooltip(src, .{ .active_rect = r }, "{s}", .{i18n.text(e.tip)}, .{ .id_extra = (opts.id_extra orelse 0) + 100_000 });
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
pub fn moveAutoLoad(id: []const u8, by: i32) void {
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

/// The file prompt's answer: zip `path` (the owner, 2026-12-07: local zips
/// only) copied into the extensions folder as `<id>.zip`, listed, not
/// loaded, and shown.
pub fn installFrom(path: []const u8) void {
    files.read(Package, path, .{});
}

fn notInstalled(name: []const u8, why: []const u8) void {
    app.sayFmt(.warning, "{s} was not installed: {s}. ", .{ name, why });
}

const Package = struct {
    pub const Got = struct { id: []const u8, pkg: []const u8 };
    /// It is Graven's, not the open document's.
    pub const any_document = true;

    pub fn read(_: *Package, j: *files.Job) !Got {
        const bytes = try j.bytes(256 << 20);
        try j.t.at("reading an extension");
        var why: []const u8 = "it could not be read";
        const id = wasm_widgets.packagedId(j.a, bytes, &why) orelse return j.refuse(try j.a.dupe(u8, why));
        // (Kept for the run once it is listed.)
        return .{ .id = id, .pkg = try std.heap.page_allocator.dupe(u8, bytes) };
    }

    pub fn refused(_: *Package, j: *files.Job, why: []const u8) void {
        notInstalled(j.base(), std.mem.trimEnd(u8, why, ". "));
    }

    pub fn give(_: *Package, j: *files.Job, got: Got) void {
        const a = std.heap.page_allocator;
        const why = why: {
            if (wasm_widgets.mayInstall(got.id)) |w| break :why w;
            const folder = wasm_widgets.extensionsFolder() orelse break :why "there is no extensions folder";
            const path = std.fmt.allocPrint(a, "{s}{c}{s}.zip", .{ folder, std.fs.path.sep, got.id }) catch break :why "out of memory";
            return files.write(Installing, path, .{ .pkg = got.pkg, .kept = path, .from = j.base() });
        };
        a.free(got.pkg);
        notInstalled(j.base(), why);
    }

    pub fn drop(got: *Got) void {
        std.heap.page_allocator.free(got.pkg);
    }
};

const Installing = struct {
    /// Both of the page allocator, let go unless it is listed.
    pkg: ?[]const u8 = null,
    kept: ?[]const u8 = null,
    from: []const u8,

    pub fn make(w: *Installing, _: *files.Job) ![]const u8 {
        return w.pkg.?;
    }

    pub fn done(w: *Installing, _: *files.Job) void {
        // (Listed or not, `add` may have kept a part of them.)
        const pkg = w.pkg.?;
        const path = w.kept.?;
        w.pkg = null;
        w.kept = null;
        if (wasm_widgets.installWritten(pkg, path)) |why| return notInstalled(w.from, why);
        chosen = wasm_widgets.exts.len - 1;
        app.sayFmt(.info, "Installed {s}: load it now, or at start. ", .{wasm_widgets.exts[chosen].name});
        settings_view.show(.extensions, false);
    }

    pub fn deinit(w: *Installing) void {
        const a = std.heap.page_allocator;
        if (w.pkg) |p| a.free(p);
        if (w.kept) |p| a.free(p);
    }
};

/// Opens the extensions folder in the system's file manager.
pub fn showFolder() void {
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
