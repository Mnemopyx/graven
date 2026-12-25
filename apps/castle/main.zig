//! `castle`: AssemblyScript at a prompt, or a file of it compiled
//! (`files.zig`). At the prompt each statement is compiled by Castle and
//! run by WAMR when its last line is there.

const std = @import("std");
const Prompt = @import("graven_castle_wamr").Prompt;
const files = @import("files.zig");

const help =
    \\castle: AssemblyScript at a prompt, or compiled to Wasm.
    \\
    \\  castle            asks for statements, each run as soon as it is complete
    \\  castle < file.ts  runs a file's statements one by one
    \\
    \\A statement's value is written under it. One that is not complete goes on
    \\with the next line. Files are imported from the current folder:
    \\import { area } from "./shapes".
    \\
    \\  .clear            gives up the statement that is open
    \\  .exit             ends (so does the end of input: Ctrl+D)
    \\
    \\
++ files.help;

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var out_buf: [4096]u8 = undefined;
    var writer = std.Io.File.stdout().writerStreaming(init.io, &out_buf);
    const out = &writer.interface;
    if (args.len > 1) {
        const asked = std.mem.eql(u8, args[1], "--help") or std.mem.eql(u8, args[1], "-h");
        const given = try init.arena.allocator().alloc([]const u8, args.len - 1);
        for (args[1..], given) |x, *to| to.* = x;
        const fine = asked or try files.run(init.gpa, init.io, given, out);
        if (asked) try out.writeAll(help);
        try out.flush();
        return @intFromBool(!fine);
    }
    const input = std.Io.File.stdin();
    const asks = input.isTty(init.io) catch false;
    var in_buf: [64 * 1024]u8 = undefined;
    var reader = input.readerStreaming(init.io, &in_buf);
    const io = init.io;
    var prompt: Prompt = try .init(init.gpa, init.io, .{ .reader = files.reader(&io) });
    defer prompt.deinit();
    if (asks) try out.writeAll("AssemblyScript. .exit ends.\n");
    var open = false;
    var text: std.Io.Writer.Allocating = .init(init.gpa);
    defer text.deinit();
    while (true) {
        if (asks) try out.writeAll(if (open) "… " else "> ");
        try out.flush();
        text.clearRetainingCapacity();
        _ = try reader.interface.streamDelimiterEnding(&text.writer, '\n');
        const ended = reader.interface.bufferedLen() == 0;
        if (!ended) reader.interface.toss(1);
        const word = std.mem.trim(u8, text.written(), " \t\r");
        if (std.mem.eql(u8, word, ".exit")) break;
        if (std.mem.eql(u8, word, ".clear")) {
            prompt.clear();
            open = false;
            continue;
        }
        try text.writer.writeByte('\n');
        open = try prompt.line(text.written(), out);
        if (ended) {
            try prompt.end(out);
            break;
        }
    }
    if (asks) try out.writeByte('\n');
    try out.flush();
    return 0;
}
