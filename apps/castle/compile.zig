//! `castle-compile`: `castle <file.ts> -o <file.wasm>` without the prompt,
//! so without WAMR: Graven's build makes and runs it.

const std = @import("std");
const files = @import("files.zig");

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var buf: [4096]u8 = undefined;
    var writer = std.Io.File.stderr().writerStreaming(init.io, &buf);
    const given = try init.arena.allocator().alloc([]const u8, args.len - 1);
    for (args[1..], given) |x, *to| to.* = x;
    const fine = try files.run(init.gpa, init.io, given, &writer.interface);
    try writer.interface.flush();
    return @intFromBool(!fine);
}
