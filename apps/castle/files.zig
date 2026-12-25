//! Files of AssemblyScript to Wasm modules, from the command line: what
//! `castle <file.ts>` does, and `castle-compile`, which Graven's build runs.

const std = @import("std");
const Allocator = std.mem.Allocator;
const castle = @import("graven_castle");

pub const help =
    \\  castle <file.ts> -o <file.wasm>
    \\                    compiles a file, with those it imports, to one module
    \\      -O                   faster and smaller
    \\      --use <name>=<what>  in every file `name` is what is declared as `what`,
    \\                           for example abort=graven/graven_abort
    \\      --runtime <which>    incremental (the usual), minimal or stub
    \\      --export-runtime     the host may make objects
    \\      --no-assert          `assert` checks nothing
    \\
    \\Files are named from the current folder, as asc does.
    \\
;

/// Files from the current folder.
pub fn reader(io: *const std.Io) castle.Reader {
    return .{ .context = @ptrCast(@constCast(io)), .read = read };
}

fn read(context: ?*anyopaque, a: Allocator, path: []const u8) Allocator.Error!?[]const u8 {
    const io: *const std.Io = @ptrCast(@alignCast(context.?));
    return std.Io.Dir.cwd().readFileAlloc(io.*, path, a, .unlimited) catch |e| switch (e) {
        error.OutOfMemory => error.OutOfMemory,
        else => null,
    };
}

/// Does what `args` (without the program's name) ask for; whether all went
/// well. What did not is told in `out`.
pub fn run(gpa: Allocator, io: std.Io, args: []const []const u8, out: *std.Io.Writer) !bool {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var uses: std.ArrayList(castle.Use) = .empty;
    var options: castle.Options = .{ .reader = reader(&io) };
    var source: ?[]const u8 = null;
    var to: ?[]const u8 = null;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        const flag = std.meta.stringToEnum(enum { @"-o", @"-O", @"--use", @"--runtime", @"--export-runtime", @"--no-assert" }, arg) orelse {
            if (std.mem.startsWith(u8, arg, "-")) return refused(out, "{s}: not an option", .{arg});
            if (source != null) return refused(out, "{s}: one file at a time", .{arg});
            source = arg;
            continue;
        };
        switch (flag) {
            .@"--export-runtime" => options.export_runtime = true,
            .@"-O" => options.optimize = true,
            .@"--no-assert" => options.no_assert = true,
            else => {
                i += 1;
                if (i == args.len) return refused(out, "{s}: of what?", .{arg});
                const x = args[i];
                switch (flag) {
                    .@"-o" => to = x,
                    .@"--runtime" => options.runtime = std.meta.stringToEnum(castle.Runtime, x) orelse
                        return refused(out, "{s}: not a runtime", .{x}),
                    else => {
                        const at = std.mem.indexOfScalar(u8, x, '=') orelse return refused(out, "{s}: not <name>=<what>", .{x});
                        try uses.append(a, .{ .name = x[0..at], .what = x[at + 1 ..] });
                    },
                }
            },
        }
    }
    const path = source orelse return refused(out, "no file to compile", .{});
    const wasm = to orelse return refused(out, "no -o <file.wasm>", .{});
    const cwd = std.Io.Dir.cwd();
    const text = cwd.readFileAlloc(io, path, a, .unlimited) catch |e| return refused(out, "{s}: {t}", .{ path, e });
    options.name = path;
    options.uses = uses.items;
    var made = try castle.compile(gpa, text, options);
    defer made.deinit();
    for (made.problems) |p| {
        for (made.files) |f| {
            if (std.mem.eql(u8, f.name, p.file)) try problem(p, f.tree.source, out);
        }
    }
    const bytes = made.wasm orelse return false;
    cwd.writeFile(io, .{ .sub_path = wasm, .data = bytes }) catch |e| return refused(out, "{s}: {t}", .{ wasm, e });
    return true;
}

fn refused(out: *std.Io.Writer, comptime why: []const u8, args: anytype) !bool {
    try out.print("castle: " ++ why ++ "\n", args);
    return false;
}

/// A problem, with the line it is in, where it is in one: a `--use` that
/// names nothing is not.
fn problem(p: castle.Problem, source: []const u8, out: *std.Io.Writer) !void {
    if (p.at.end == 0) return out.print("castle: {f}\n", .{p});
    const at = @min(p.at.start, source.len);
    const start = if (std.mem.lastIndexOfScalar(u8, source[0..at], '\n')) |n| n + 1 else 0;
    const stop = std.mem.indexOfScalarPos(u8, source, at, '\n') orelse source.len;
    const line = std.mem.trimEnd(u8, source[start..stop], "\r");
    try out.print("{s}:{d}:{d}: {f}\n  {s}\n  ", .{ p.file, std.mem.countScalar(u8, source[0..at], '\n') + 1, at - start + 1, p, line });
    for (source[start..at]) |b| if (b == '\t') try out.writeByte('\t') else if (b & 0xc0 != 0x80) try out.writeByte(' ');
    const end = @max(at + 1, @min(p.at.end, start + line.len));
    for (at..end) |n| if (n >= source.len or source[n] & 0xc0 != 0x80) try out.writeByte('^');
    try out.writeByte('\n');
}
