//! `castle`: AssemblyScript at a prompt. Each statement is compiled by
//! Castle and run by WAMR when its last line is there.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Prompt = @import("graven_castle_wamr").Prompt;

const help =
    \\castle: AssemblyScript at a prompt.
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
;

/// Files from the current folder.
fn read(context: ?*anyopaque, a: Allocator, path: []const u8) Allocator.Error!?[]const u8 {
    const io: *const std.Io = @ptrCast(@alignCast(context.?));
    return std.Io.Dir.cwd().readFileAlloc(io.*, path, a, .unlimited) catch |e| switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        else => null,
    };
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var out_buf: [4096]u8 = undefined;
    var writer = std.Io.File.stdout().writerStreaming(init.io, &out_buf);
    const out = &writer.interface;
    if (args.len > 1) {
        try out.writeAll(help);
        return out.flush();
    }
    const input = std.Io.File.stdin();
    const asks = input.isTty(init.io) catch false;
    var in_buf: [64 * 1024]u8 = undefined;
    var reader = input.readerStreaming(init.io, &in_buf);
    var io = init.io;
    var prompt: Prompt = try .init(init.gpa, init.io, .{ .reader = .{ .context = @ptrCast(&io), .read = read } });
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
}
