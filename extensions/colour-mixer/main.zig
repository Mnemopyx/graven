//! A sample Wasm widget for Graven (wasm_widgets.zig): a colour mixer,
//! written against the host API in import module "graven" and built for
//! wasm32-freestanding. Graven calls `frame()` once a GUI frame; all the
//! state is here, in the module's own memory.

const std = @import("std");

const graven = struct {
    extern "graven" fn label(p: [*]const u8, len: usize) void;
    extern "graven" fn heading(p: [*]const u8, len: usize) void;
    extern "graven" fn button(p: [*]const u8, len: usize) i32;
    extern "graven" fn checkbox(p: [*]const u8, len: usize, on: i32) i32;
    extern "graven" fn slider(value: f32, lo: f32, hi: f32) f32;
    extern "graven" fn swatch(rgba: u32, w: f32, h: f32) void;
    extern "graven" fn row_begin() void;
    extern "graven" fn row_end() void;
    extern "graven" fn gap(h: f32) void;
    extern "graven" fn log(p: [*]const u8, len: usize) void;
};

fn text(s: []const u8) void {
    graven.label(s.ptr, s.len);
}

fn printed(comptime fmt: []const u8, args: anytype) void {
    var buf: [96]u8 = undefined;
    text(std.fmt.bufPrint(&buf, fmt, args) catch "…");
}

fn button(s: []const u8) bool {
    return graven.button(s.ptr, s.len) != 0;
}

var rgb = [3]f32{ 177, 100, 48 }; // Graven's copper
var complement = false;
var mixes: u32 = 0;
var swatches: [6]u32 = @splat(0);

fn pack(c: [3]f32, a: u8) u32 {
    const r: u32 = @intFromFloat(@round(c[0]));
    const g: u32 = @intFromFloat(@round(c[1]));
    const b: u32 = @intFromFloat(@round(c[2]));
    return r << 24 | g << 16 | b << 8 | a;
}

export fn init() void {
    const hello = "Colour mixer: loaded";
    graven.log(hello.ptr, hello.len);
}

export fn frame() void {
    const h = "Colour mixer";
    graven.heading(h.ptr, h.len);
    text("A widget drawn by a Wasm module.");
    graven.gap(6);
    const names = [_][]const u8{ "Red", "Green", "Blue" };
    for (names, 0..) |n, i| {
        graven.row_begin();
        printed("{s} {d:>3}", .{ n, @as(u32, @intFromFloat(@round(rgb[i]))) });
        rgb[i] = graven.slider(rgb[i], 0, 255);
        graven.row_end();
    }
    graven.gap(6);
    graven.row_begin();
    graven.swatch(pack(rgb, 255), 96, 48);
    const comp = [3]f32{ 255 - rgb[0], 255 - rgb[1], 255 - rgb[2] };
    if (complement) graven.swatch(pack(comp, 255), 96, 48);
    graven.row_end();
    printed("#{X:0>8}", .{pack(rgb, 255)});
    const ck = "Show the complement";
    complement = graven.checkbox(ck.ptr, ck.len, @intFromBool(complement)) != 0;
    graven.row_begin();
    if (button("Keep")) {
        std.mem.copyBackwards(u32, swatches[1..], swatches[0 .. swatches.len - 1]);
        swatches[0] = pack(rgb, 255);
        mixes += 1;
        var buf: [48]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, "Colour mixer: kept #{X:0>6}", .{pack(rgb, 255) >> 8}) catch "";
        graven.log(msg.ptr, msg.len);
    }
    if (button("Clear")) {
        swatches = @splat(0);
        mixes = 0;
    }
    graven.row_end();
    graven.row_begin();
    for (swatches) |s| if (s != 0) graven.swatch(s, 28, 28);
    graven.row_end();
    printed("{d} kept", .{mixes});
}
