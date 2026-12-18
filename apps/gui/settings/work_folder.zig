//! The work folder (Mnemopyx, 2026-12-13): fast, local, persistent storage
//! where saves are staged and the recovery log is kept. A machine-local
//! setting (`files.work_folder` in the local settings), else
//! `platform.workFolder`. Changed in Settings › General, and checked
//! there: writable, on a local disk, not in memory, with room; what fails
//! is warned of, and the folder is still used as chosen.

const std = @import("std");
const dvui = @import("dvui");
const platform = @import("graven_platform");
const app = @import("../main.zig");
const i18n = @import("../i18n.zig");
const controls = @import("controls.zig");
const doc = @import("../doc.zig");
const title_bar = @import("../title_bar.zig");

/// The folder the settings name; owned. Null: the default.
pub var chosen: ?[]u8 = null;

/// The last check, and the folder it was of (owned).
var check: platform.WorkCheck = .{};
var checked_path: ?[]u8 = null;

/// The work folder in use: `GRAVEN_WORK` for the run, else the settings',
/// else the platform's default. From `a`.
pub fn path(a: std.mem.Allocator) []const u8 {
    if (platform.env("GRAVEN_WORK")) |p| return p;
    if (chosen) |p| return platform.expandHome(a, p);
    return platform.workFolder(a) catch "";
}

/// Reads the setting (`loadPrefs`).
pub fn load(v: []const u8) void {
    if (v.len == 0) return;
    chosen = doc.state.gpa.dupe(u8, v) catch null;
}

/// Sets the folder (`text` empty: the default), saved in this machine's
/// settings, and checks it again.
pub fn set(text: []const u8) void {
    if (chosen) |c| doc.state.gpa.free(c);
    chosen = if (text.len == 0) null else doc.state.gpa.dupe(u8, text) catch null;
    if (app.prefs_store) |*ps| {
        ps.put("files.work_folder", .{ .string = chosen orelse "" }, .local);
        if (ps.save(dvui.io)) |msg| app.tell(msg);
    }
    recheck();
}

/// Checks the folder in use now, whatever was checked before.
pub fn recheck() void {
    if (checked_path) |c| doc.state.gpa.free(c);
    checked_path = null;
}

/// The check of the folder in use, made when it has changed.
pub fn current() platform.WorkCheck {
    const ar = dvui.currentWindow().arena();
    const p = path(ar);
    if (checked_path == null or !std.mem.eql(u8, checked_path.?, p)) {
        check = platform.checkWorkFolder(dvui.io, p);
        if (checked_path) |c| doc.state.gpa.free(c);
        checked_path = doc.state.gpa.dupe(u8, p) catch null;
    }
    return check;
}

/// What each problem says, for the warning under the row.
pub fn problemText(p: platform.WorkProblem) []const u8 {
    return switch (p) {
        .not_writable => "Graven cannot make this folder or write a file in it.",
        .in_memory => "This folder is in memory (tmpfs or a RAM disk): what is kept there is lost at a restart, and a large save uses memory it needs.",
        .on_network => "This folder is across a network: slow, and a dropped connection could lose the recovery log. Choose a folder on this computer's own disk.",
        .little_room => "Less than 1 GB is free there: a large save may not fit while it is staged.",
        .unknown_storage => "Graven could not tell what this folder is stored on; it is used as chosen.",
    };
}

/// Shows the folder in the file manager.
pub fn show() void {
    const ar = dvui.currentWindow().arena();
    const folder = path(ar);
    std.Io.Dir.cwd().createDirPath(dvui.io, folder) catch {};
    if (comptime dvui.backend.kind == .sdl3) {
        var b: [std.fs.max_path_bytes + 16]u8 = undefined;
        const url = std.fmt.bufPrintSentinel(&b, "file://{s}", .{folder}, 0) catch return;
        if (dvui.backend.c.SDL_OpenURL(url.ptr)) return;
    }
    const S = struct {
        var b: [std.fs.max_path_bytes + 64]u8 = undefined;
    };
    app.tell(std.fmt.bufPrint(&S.b, "The work folder is {s}. ", .{folder}) catch "The work folder could not be shown. ");
}

/// The field last typed in.
var focus: ?dvui.Id = null;

/// Its rows in Settings › General, from id `id` on.
pub fn rows(id: usize) void {
    const ar = dvui.currentWindow().arena();
    const now = path(ar);
    {
        var row = dvui.box(@src(), .{ .dir = controls.rowDir() }, .{ .expand = .horizontal, .id_extra = id, .margin = .{ .y = 3 } });
        defer row.deinit();
        controls.rowName("Work folder");
        var te = dvui.textEntry(@src(), .{ .text_initial = now }, .{ .expand = .horizontal, .font = dvui.Font.theme(.mono).larger(-1) });
        defer te.deinit();
        const focused = dvui.focusedWidgetId() == te.data().id;
        if (focused) focus = te.data().id;
        const left = !focused and focus == te.data().id;
        if (left) focus = null;
        const typed = te.textGet();
        if ((te.enter_pressed or left) and !std.mem.eql(u8, typed, now)) {
            set(std.mem.trim(u8, typed, " "));
        } else if (!focused and !std.mem.eql(u8, typed, now)) te.textSet(now, false);
    }
    {
        // Its buttons wrap where the page is narrow.
        var row = dvui.flexbox(@src(), .{ .justify_content = .start }, .{ .expand = .horizontal, .id_extra = id + 1, .margin = .{ .x = controls.indent(), .y = 2 } });
        defer row.deinit();
        const ext = @import("ext_manager.zig");
        ext.iconButton(@src(), "settings.show-work-folder", .folder_open, 0, .{ .gravity_y = 0.5 });
        ext.iconButton(@src(), "settings.check-work-folder", .folder_open, 0, .{ .gravity_y = 0.5, .margin = .{ .x = 6 } });
        if (chosen != null) ext.iconButton(@src(), "settings.default-work-folder", .folder_open, 0, .{ .gravity_y = 0.5, .margin = .{ .x = 6 } });
    }
    const c = current();
    if (c.fit() and !c.problems.contains(.unknown_storage)) {
        var b: [160]u8 = undefined;
        const free_gb: f64 = if (c.storage.free) |f| @as(f64, @floatFromInt(f)) / (1 << 30) else 0;
        const msg = std.fmt.bufPrint(&b, "On this computer's own disk, {d:.0} GB free. Saves are staged here and the recovery log kept.", .{free_gb}) catch "";
        controls.note(msg, id + 2);
    } else {
        var it = c.problems.iterator();
        var k: usize = 0;
        while (it.next()) |p| : (k += 1) warn(problemText(p), id + 3 + k);
    }
}

fn warn(text: []const u8, id: usize) void {
    var tl = dvui.textLayout(@src(), .{}, .{ .expand = .horizontal, .background = false, .id_extra = title_bar.nameId(text, @intCast(id)), .margin = .{ .x = 170, .y = 2, .h = 4 }, .padding = .all(0) });
    defer tl.deinit();
    tl.addText(i18n.text(text), .{ .font = dvui.Font.theme(.body).larger(-1), .color_text = .{ .color = app.colors.overflow } });
}
