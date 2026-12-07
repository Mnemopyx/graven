//! Appends custom sections to a WebAssembly module, for the build:
//! `wasm-section <in.wasm> <out.wasm> [<name> <payload file>]...`.
//! Graven's extensions carry their resources this way (apps/gui/
//! ext_package.zig: manifest, icon, schema, any other file), so one .wasm
//! file is the whole extension.

const std = @import("std");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 3 or (args.len - 3) % 2 != 0) {
        std.debug.print("usage: wasm-section <in.wasm> <out.wasm> [<name> <payload>]...\n", .{});
        std.process.exit(2);
    }
    const cwd = std.Io.Dir.cwd();
    const module = try cwd.readFileAlloc(io, args[1], gpa, .limited(64 << 20));
    defer gpa.free(module);
    if (module.len < 8 or !std.mem.eql(u8, module[0..4], "\x00asm")) return error.NotWasm;

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try out.appendSlice(gpa, module);
    var k: usize = 3;
    while (k < args.len) : (k += 2) {
        const name = args[k];
        const payload = try cwd.readFileAlloc(io, args[k + 1], gpa, .limited(32 << 20));
        defer gpa.free(payload);
        try out.append(gpa, 0); // custom section
        var body: std.ArrayList(u8) = .empty;
        defer body.deinit(gpa);
        try leb(gpa, &body, name.len);
        try body.appendSlice(gpa, name);
        try body.appendSlice(gpa, payload);
        try leb(gpa, &out, body.items.len);
        try out.appendSlice(gpa, body.items);
    }
    try cwd.writeFile(io, .{ .sub_path = args[2], .data = out.items });
}

fn leb(gpa: std.mem.Allocator, out: *std.ArrayList(u8), v: usize) !void {
    var x = v;
    while (true) {
        const b: u8 = @intCast(x & 0x7f);
        x >>= 7;
        if (x == 0) return out.append(gpa, b);
        try out.append(gpa, b | 0x80);
    }
}
