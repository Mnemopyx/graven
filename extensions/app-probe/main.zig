//! The extension API probe (plan "Tutorials as extensions", stage 1): a
//! built-in extension that exercises import module "graven_app" (see
//! wasm_widgets.zig) from inside Wasm. It makes a panel through an
//! op-log action named in JSON, reads it back by its name path, runs an
//! interface action by name, and shows what the editor heard (actions,
//! by any route, and the document's revision). Its own widgets come from
//! module "graven", as any extension's do.

const std = @import("std");

const graven = struct {
    extern "graven" fn label(p: [*]const u8, len: usize) void;
    extern "graven" fn heading(p: [*]const u8, len: usize) void;
    extern "graven" fn button(p: [*]const u8, len: usize) i32;
    extern "graven" fn gap(h: f32) void;
};

const app = struct {
    extern "graven_app" fn op(n: [*]const u8, nl: usize, j: [*]const u8, jl: usize) i32;
    extern "graven_app" fn read(p: [*]const u8, pl: usize) i32;
    extern "graven_app" fn ops() i32;
    extern "graven_app" fn actions(p: [*]const u8, pl: usize) i32;
    extern "graven_app" fn action(n: [*]const u8, nl: usize, arg: i32) i32;
    extern "graven_app" fn events() i32;
    extern "graven_app" fn reply(b: [*]u8, bl: usize) i32;
    extern "graven_app" fn resource(n: [*]const u8, nl: usize, b: [*]u8, bl: usize) i32;
};

fn text(s: []const u8) void {
    graven.label(s.ptr, s.len);
}

fn printed(comptime fmt: []const u8, args: anytype) void {
    var buf: [256]u8 = undefined;
    text(std.fmt.bufPrint(&buf, fmt, args) catch "…");
}

fn button(s: []const u8) bool {
    return graven.button(s.ptr, s.len) != 0;
}

/// The last call's reply, in a buffer of the module's own.
var reply_mem: [64 * 1024]u8 = undefined;
fn reply() []const u8 {
    const n: usize = @intCast(@max(app.reply(&reply_mem, reply_mem.len), 0));
    return reply_mem[0..@min(n, reply_mem.len)];
}

var fba_mem: [256 * 1024]u8 = undefined;

/// How many JSON array members a reply holds at its top level.
fn count(json: []const u8) usize {
    var fba = std.heap.FixedBufferAllocator.init(&fba_mem);
    const v = std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), json, .{}) catch return 0;
    return if (v == .array) v.array.items.len else 0;
}

var op_count: usize = 0;
var action_count: usize = 0;
var made: u32 = 0;
var last_status: i32 = -1;
var last_reply: [200]u8 = undefined;
var last_reply_len: usize = 0;
var read_line: [400]u8 = undefined;
var read_len: usize = 0;
var revision: i64 = 0;
var context: [48]u8 = undefined;
var context_len: usize = 0;
var heard: [6][48]u8 = undefined;
var heard_len: [6]usize = @splat(0);
var heard_n: usize = 0;
var started = false;
var version: [32]u8 = undefined;
var version_len: usize = 0;
var manifest_len: i32 = -1;

fn keep(dst: []u8, src: []const u8) usize {
    const n = @min(dst.len, src.len);
    @memcpy(dst[0..n], src[0..n]);
    return n;
}

/// The editor's news since the last frame: the revision, the context,
/// and every action it ran (kept, newest last).
fn listen() void {
    if (app.events() != 0) return;
    var fba = std.heap.FixedBufferAllocator.init(&fba_mem);
    const v = std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), reply(), .{}) catch return;
    if (v != .object) return;
    if (v.object.get("revision")) |r| if (r == .integer) {
        revision = r.integer;
    };
    if (v.object.get("context")) |cx| if (cx == .string) {
        context_len = keep(&context, cx.string);
    };
    if (v.object.get("heard")) |h| if (h == .array) for (h.array.items) |it| if (it == .string) {
        if (heard_n == heard.len) {
            for (0..heard.len - 1) |k| {
                heard[k] = heard[k + 1];
                heard_len[k] = heard_len[k + 1];
            }
            heard_n -= 1;
        }
        heard_len[heard_n] = keep(&heard[heard_n], it.string);
        heard_n += 1;
    };
}

export fn frame() void {
    if (!started) {
        started = true;
        if (app.ops() == 0) op_count = count(reply());
        if (app.actions("", 0) == 0) action_count = count(reply());
        // Its own manifest, packaged with it (extensions/app-probe/).
        var mb: [1024]u8 = undefined;
        manifest_len = app.resource("manifest", 8, &mb, mb.len);
        if (manifest_len > 0) {
            var fba = std.heap.FixedBufferAllocator.init(&fba_mem);
            const n: usize = @min(@as(usize, @intCast(manifest_len)), mb.len);
            if (std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), mb[0..n], .{})) |v| {
                if (v.object.get("version")) |ver| if (ver == .string) {
                    version_len = keep(&version, ver.string);
                };
            } else |_| {}
        }
    }
    listen();
    graven.heading("Extension API probe", 19);
    printed("{d} op-log actions and {d} interface actions reachable by name.", .{ op_count, action_count });
    printed("Document revision {d}; context: {s}", .{ revision, context[0..context_len] });
    printed("Its own manifest (extension.toml, packaged): {d} bytes, version {s}", .{ manifest_len, version[0..version_len] });
    graven.gap(6);

    if (button("Make a panel (op placePanel)")) {
        made += 1;
        var args: [200]u8 = undefined;
        const json = std.fmt.bufPrint(&args, "[{{\"name\": \"Probe {d}\", \"w\": 60, \"h\": 30, \"origin\": {{\"x\": {d}, \"y\": 20}}}}]", .{ made, 20 + 70 * (made - 1) }) catch "[]";
        last_status = app.op("placePanel", 10, json.ptr, json.len);
        last_reply_len = keep(&last_reply, reply());
    }
    if (last_status >= 0) printed("placePanel: status {d}, reply {s}", .{ last_status, last_reply[0..last_reply_len] });

    if (button("Read it back (by name path)")) {
        var pb: [32]u8 = undefined;
        const path = std.fmt.bufPrint(&pb, "\"Probe {d}\"", .{@max(made, 1)}) catch "";
        const st = app.read(path.ptr, path.len);
        if (st == 0) {
            var fba = std.heap.FixedBufferAllocator.init(&fba_mem);
            const v = std.json.parseFromSliceLeaky(std.json.Value, fba.allocator(), reply(), .{}) catch null;
            if (v) |val| {
                const o = val.object;
                const obj = o.get("object").?.object;
                const bx = o.get("box");
                var bb: [96]u8 = undefined;
                const btxt: []const u8 = if (bx) |b| (std.fmt.bufPrint(&bb, "box {d:.0},{d:.0} to {d:.0},{d:.0}", .{ num(b.array.items[0]), num(b.array.items[1]), num(b.array.items[2]), num(b.array.items[3]) }) catch "") else "no box";
                read_len = (std.fmt.bufPrint(&read_line, "{s} {s}: id {d}, {d:.0} x {d:.0} mm, {s}, {d} tracks", .{ o.get("kind").?.string, obj.get("name").?.string, o.get("id").?.integer, num(obj.get("w").?), num(obj.get("h").?), btxt, obj.get("regions").?.array.items.len }) catch @as([]const u8, "")).len;
            }
        } else {
            read_len = (std.fmt.bufPrint(&read_line, "read: status {d} (nothing has that name yet)", .{st}) catch @as([]const u8, "")).len;
        }
    }
    if (read_len > 0) text(read_line[0..read_len]);

    if (button("Zoom to fit (action view.zoom-fit)")) _ = app.action("view.zoom-fit", 13, 0);
    graven.gap(6);
    text("Heard, newest last:");
    for (0..heard_n) |k| printed("  {s}", .{heard[k][0..heard_len[k]]});
}

fn num(v: std.json.Value) f64 {
    return switch (v) {
        .integer => |i| @floatFromInt(i),
        .float => |f| f,
        else => 0,
    };
}
