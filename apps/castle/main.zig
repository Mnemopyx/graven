//! `castle`: AssemblyScript at a prompt, or a file of it compiled
//! (`files.zig`). At the prompt each statement is compiled by Castle and
//! run by WAMR when its last line is there.

const std = @import("std");
const Prompt = @import("graven_castle_wamr").Prompt;
const line = @import("graven_line");
const platform = @import("graven_platform");
const files = @import("files.zig");
const lsp = @import("lsp.zig");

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
    \\A line is edited with linenoise's keys: the arrows, Home, End and Delete,
    \\Ctrl+A E B F (start, end, back, forward), Ctrl+W K U (delete the word
    \\before, to the end, all), Ctrl+T (swap two characters), Ctrl+L (clear the
    \\screen), with Ctrl or Alt by words. Up and Down go through the lines
    \\before, also of other times. Ctrl+C gives up the statement.
    \\
    \\
++ lsp.help ++ files.help;

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var out_buf: [4096]u8 = undefined;
    var writer = std.Io.File.stdout().writerStreaming(init.io, &out_buf);
    const out = &writer.interface;
    if (args.len > 1 and std.mem.eql(u8, args[1], "lsp")) {
        // Editors may add `--stdio`: there is nothing else.
        var buf: [64 * 1024]u8 = undefined;
        var in = std.Io.File.stdin().readerStreaming(init.io, &buf);
        return @intFromBool(!try lsp.run(init.gpa, init.io, &in.interface, out));
    }
    if (args.len > 1) {
        const help_asked = std.mem.eql(u8, args[1], "--help") or std.mem.eql(u8, args[1], "-h");
        const given = try init.arena.allocator().alloc([]const u8, args.len - 1);
        for (args[1..], given) |x, *to| to.* = x;
        const fine = help_asked or try files.run(init.gpa, init.io, given, out);
        if (help_asked) try out.writeAll(help);
        try out.flush();
        return @intFromBool(!fine);
    }
    const input = std.Io.File.stdin();
    var in_buf: [64 * 1024]u8 = undefined;
    var reader = input.readerStreaming(init.io, &in_buf);
    const io = init.io;
    var prompt: Prompt = try .init(init.gpa, init.io, .{ .reader = files.reader(&io) });
    defer prompt.deinit();
    const asks = input.isTty(init.io) catch false;
    if (asks) try out.writeAll("AssemblyScript. .exit ends.\n");
    const plain = if (init.environ_map.get("TERM")) |t| std.mem.eql(u8, t, "dumb") else false;
    if (if (plain) null else line.Terminal.of(input, .stdout())) |terminal| {
        try edited(init, &terminal, &prompt, &reader.interface, out);
    } else {
        try unedited(init.gpa, asks, &prompt, &reader.interface, out);
    }
    try out.flush();
    return 0;
}

fn asked(open: bool) []const u8 {
    return if (open) "… " else "> ";
}

/// At a terminal.
fn edited(init: std.process.Init, terminal: *const line.Terminal, prompt: *Prompt, in: *std.Io.Reader, out: *std.Io.Writer) !void {
    var editor: line.Editor = .{ .gpa = init.gpa, .in = in, .out = out };
    defer editor.deinit();
    const kept: ?Kept = Kept.open(init, &editor.history) catch null;
    defer if (kept) |k| k.file.close(init.io);
    defer terminal.back();
    var open = false;
    while (true) {
        try out.flush();
        if (!terminal.ready()) return error.TerminalLost;
        const read = try editor.read(asked(open), terminal.width());
        // While a statement runs, Ctrl+C stops the program.
        _ = terminal.busy();
        const text = switch (read) {
            .line => |l| l,
            .interrupt => {
                prompt.clear();
                open = false;
                continue;
            },
            .end => return prompt.end(out),
        };
        if (try editor.history.add(init.gpa, text)) if (kept) |k| k.add(init.io, text);
        const with_end = try std.mem.concat(init.gpa, u8, &.{ text, "\n" });
        defer init.gpa.free(with_end);
        open = try does(prompt, with_end, out) orelse return;
    }
}

/// From a file, another program, or a terminal that cannot be edited on.
fn unedited(gpa: std.mem.Allocator, asks: bool, prompt: *Prompt, in: *std.Io.Reader, out: *std.Io.Writer) !void {
    var open = false;
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    while (true) {
        if (asks) try out.writeAll(asked(open));
        try out.flush();
        text.clearRetainingCapacity();
        _ = try in.streamDelimiterEnding(&text.writer, '\n');
        const ended = in.bufferedLen() == 0;
        if (!ended) in.toss(1);
        try text.writer.writeByte('\n');
        open = try does(prompt, text.written(), out) orelse break;
        if (ended) {
            try prompt.end(out);
            break;
        }
    }
    if (asks) try out.writeByte('\n');
}

/// Does what a line says; whether a statement is open then, or null: the
/// end.
fn does(prompt: *Prompt, text: []const u8, out: *std.Io.Writer) !?bool {
    const word = std.mem.trim(u8, text, " \t\r\n");
    if (std.mem.eql(u8, word, ".exit")) return null;
    if (std.mem.eql(u8, word, ".clear")) {
        prompt.clear();
        return false;
    }
    return try prompt.line(text, out);
}

/// The lines entered, in a file of the user's for the next time. Each is
/// added as it is entered: several prompts may be open.
const Kept = struct {
    file: std.Io.File,

    fn open(init: std.process.Init, history: *line.History) !Kept {
        const a = init.arena.allocator();
        const path = try platform.appFile(a, .data, "castle-history");
        const cwd = std.Io.Dir.cwd();
        try cwd.createDirPath(init.io, std.fs.path.dirname(path).?);
        const text = cwd.readFileAlloc(init.io, path, init.gpa, .limited(16 << 20)) catch |e| switch (e) {
            error.FileNotFound => try init.gpa.dupe(u8, ""),
            else => return e,
        };
        defer init.gpa.free(text);
        try history.addAll(init.gpa, text);
        const long = std.mem.countScalar(u8, text, '\n') > 2 * line.History.most;
        const mine: std.Io.File.Permissions = if (@import("builtin").os.tag == .windows) .default_file else .fromMode(0o600);
        const k: Kept = .{ .file = try cwd.createFile(init.io, path, .{ .truncate = long, .permissions = mine }) };
        if (long) for (history.lines.items) |l| k.add(init.io, l);
        return k;
    }

    /// One that cannot be written is not kept.
    fn add(k: Kept, io: std.Io, text: []const u8) void {
        const end = k.file.length(io) catch return;
        var buf: [1024]u8 = undefined;
        var w = k.file.writer(io, &buf);
        w.seekTo(end) catch return;
        w.interface.print("{s}\n", .{text}) catch return;
        w.interface.flush() catch return;
    }
};

test {
    _ = lsp;
}
