//! Fastener sheets: screw and nut sizes as sheets (the owner, 2026-12-11:
//! embedded resources belong in extensions; a sheet starts as a CSV file
//! in the extension's zip and the extension's code imports it). Its zip
//! carries `sheets/*.csv`; it lists them (graven_app `files`), reads the
//! one asked for (`file`) and imports it (`import_sheet`): an ordinary,
//! editable sheet whose source is this extension's file.

const std = @import("std");

const graven = struct {
    extern "graven" fn label(p: [*]const u8, len: usize) void;
    extern "graven" fn heading(p: [*]const u8, len: usize) void;
    extern "graven" fn button(p: [*]const u8, len: usize) i32;
    extern "graven" fn gap(h: f32) void;
};

const app = struct {
    extern "graven_app" fn reply(b: [*]u8, bl: usize) i32;
    extern "graven_app" fn file(p: [*]const u8, pl: usize, b: [*]u8, bl: usize) i32;
    extern "graven_app" fn files(p: [*]const u8, pl: usize) i32;
    extern "graven_app" fn import_sheet(n: [*]const u8, nl: usize, c: [*]const u8, cl: usize, p: [*]const u8, pl: usize) i32;
};

fn text(s: []const u8) void {
    graven.label(s.ptr, s.len);
}

/// Its sheets' paths, found once.
var paths_mem: [4096]u8 = undefined;
var paths: [16][]const u8 = undefined;
var path_n: usize = 0;
var listed = false;

fn list() void {
    listed = true;
    const prefix = "sheets/";
    if (app.files(prefix.ptr, prefix.len) != 0) return;
    const n: usize = @intCast(@max(app.reply(&paths_mem, paths_mem.len), 0));
    const json = paths_mem[0..@min(n, paths_mem.len)];
    // A JSON array of strings with no escapes (file names): the parts
    // between quotes.
    var it = std.mem.splitScalar(u8, json, '"');
    var k: usize = 0;
    while (it.next()) |part| : (k += 1) {
        if (k % 2 == 1 and std.mem.endsWith(u8, part, ".csv") and path_n < paths.len) {
            paths[path_n] = part;
            path_n += 1;
        }
    }
}

/// A sheet's name from its file's ("sheets/iso-metric-coarse.csv":
/// "ISO metric coarse").
fn title(buf: []u8, path: []const u8) []const u8 {
    if (std.mem.eql(u8, path, "sheets/iso-metric-coarse.csv")) return "ISO metric coarse";
    if (std.mem.eql(u8, path, "sheets/unified-inch.csv")) return "Unified inch";
    const base = path[(std.mem.lastIndexOfScalar(u8, path, '/') orelse 0) + 1 .. path.len - 4];
    const n = @min(base.len, buf.len);
    for (base[0..n], buf[0..n]) |ch, *o| o.* = if (ch == '-') ' ' else ch;
    return buf[0..n];
}

var csv_mem: [64 * 1024]u8 = undefined;
var status_line: [96]u8 = undefined;
var status_len: usize = 0;

fn import(path: []const u8) void {
    const n = app.file(path.ptr, path.len, &csv_mem, csv_mem.len);
    var tb: [64]u8 = undefined;
    const name = title(&tb, path);
    const st: i32 = if (n < 0 or n > csv_mem.len) -1 else app.import_sheet(name.ptr, name.len, &csv_mem, @intCast(n), path.ptr, path.len);
    const done: []const u8 = std.fmt.bufPrint(&status_line, "{s}: {s}", .{ name, if (st == 0) "added" else "not added" }) catch "";
    status_len = done.len;
}

export fn frame() void {
    if (!listed) list();
    const h = "Fastener sheets";
    graven.heading(h.ptr, h.len);
    text("Add a sheet of sizes to the document (yours to edit):");
    for (paths[0..path_n]) |p| {
        var tb: [64]u8 = undefined;
        const name = title(&tb, p);
        if (graven.button(name.ptr, name.len) != 0) import(p);
    }
    if (path_n == 0) text("This extension's zip holds no sheets.");
    if (status_len > 0) {
        graven.gap(6);
        text(status_line[0..status_len]);
    }
}
