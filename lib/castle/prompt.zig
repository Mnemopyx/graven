//! AssemblyScript a line at a time: each statement compiled (`Session`) and
//! run by WAMR when its last line is there, its value and what it says to
//! the host written as text.
//!
//!     var p: Prompt = try .init(gpa, io, .{});
//!     defer p.deinit();
//!     const more = try p.line("let x = 2;\n", out); // it wants more lines
//!
//! One thread's: WAMR runs on the one that calls.

const std = @import("std");
const Allocator = std.mem.Allocator;
const c = @import("wamr");
const as = @import("graven_assemblyscript");
const castle = @import("graven_castle");
const wamr = @import("wamr.zig");
const Session = castle.Session;
const Writer = std.Io.Writer;

pub const Prompt = struct {
    gpa: Allocator,
    io: std.Io,
    session: Session,
    lines: as.Lines,
    /// The last statement's module, whose memory is the program's.
    last: ?Loaded = null,

    pub const Error = Allocator.Error || Writer.Error || error{NoEngine};

    const Loaded = struct {
        bytes: []u8,
        module: c.wasm_module_t = null,
        inst: c.wasm_module_inst_t = null,
        env: c.wasm_exec_env_t = null,

        fn drop(l: *const Loaded, gpa: Allocator) void {
            if (l.env != null) c.wasm_runtime_destroy_exec_env(l.env);
            if (l.inst != null) c.wasm_runtime_deinstantiate(l.inst);
            if (l.module != null) c.wasm_runtime_unload(l.module);
            gpa.free(l.bytes);
        }

        fn memory(l: *const Loaded) []u8 {
            const m = c.wasm_runtime_get_default_memory(l.inst) orelse return &.{};
            const p: [*]u8 = @ptrCast(c.wasm_memory_get_base_address(m) orelse return &.{});
            return p[0..@intCast(c.wasm_memory_get_cur_page_count(m) * c.wasm_memory_get_bytes_per_page(m))];
        }
    };

    /// WAMR's own, beside the one in memory.
    const stack = 4 * 1024 * 1024;

    pub fn init(gpa: Allocator, io: std.Io, options: Session.Options) Error!Prompt {
        if (!wamr.start()) return error.NoEngine;
        errdefer c.wasm_runtime_destroy();
        if (!c.wasm_runtime_register_natives_raw("env", &natives, natives.len)) return error.NoEngine;
        return .{ .gpa = gpa, .io = io, .session = try .init(gpa, options), .lines = .init(gpa, .{}) };
    }

    pub fn deinit(p: *Prompt) void {
        if (p.last) |*l| l.drop(p.gpa);
        p.session.deinit();
        p.lines.deinit();
        _ = c.wasm_runtime_unregister_natives("env", &natives);
        c.wasm_runtime_destroy();
    }

    /// Runs each statement that `text`, one line or several, completes.
    /// Whether one is still open.
    pub fn line(p: *Prompt, text: []const u8, out: *Writer) Error!bool {
        try p.lines.add(text);
        return p.rest(out);
    }

    fn rest(p: *Prompt, out: *Writer) Error!bool {
        while (true) switch (try p.lines.next()) {
            .statement => |read| {
                var tree = read;
                defer tree.deinit();
                // Those after one that went wrong were typed for what it was
                // to do.
                if (!try p.run(tree.source, out)) {
                    p.lines.clear();
                    return false;
                }
            },
            .unfinished => return true,
            .nothing => return false,
        };
    }

    /// No more lines come.
    pub fn end(p: *Prompt, out: *Writer) Error!void {
        p.lines.end();
        _ = try p.rest(out);
    }

    /// Gives up the statement that is open.
    pub fn clear(p: *Prompt) void {
        p.lines.clear();
    }

    /// One statement, or several as one; whether all went well.
    pub fn run(p: *Prompt, text: []const u8, out: *Writer) Error!bool {
        if (!wamr.enter()) return error.NoEngine;
        const before: []const u8 = if (p.last) |*l| l.memory() else &.{};
        const module = switch (try p.session.add(text, before.len)) {
            .module => |m| m,
            .problems => |all| {
                for (all) |x| try p.problem(x, text, out);
                return false;
            },
        };
        var why: [160]u8 = undefined;
        var l = try p.load(module.wasm, &why) orelse {
            try p.session.stopped();
            try out.print("Not run: {s}\n", .{std.mem.sliceTo(&why, 0)});
            return false;
        };
        const memory = l.memory();
        if (before.len > 0) {
            @memcpy(memory[0..module.keep], before[0..module.keep]);
            @memcpy(memory[Session.heap..before.len], before[Session.heap..]);
        }
        if (p.last) |*old| old.drop(p.gpa);
        p.last = l;

        var call: Call = .{ .io = p.io, .out = out };
        const outer = current;
        current = &call;
        defer current = outer;
        const f = c.wasm_runtime_lookup_function(l.inst, "run").?;
        const fine = c.wasm_runtime_call_wasm(l.env, f, 0, null);
        if (call.failed) return error.WriteFailed;
        if (!fine) {
            try p.session.stopped();
            if (!call.aborted) {
                const exception = c.wasm_runtime_get_exception(l.inst);
                const said: []const u8 = if (exception == null) "" else std.mem.span(@as([*:0]const u8, @ptrCast(exception)));
                const start = "Exception: ";
                try out.print("Stopped: {s}\n", .{if (std.mem.startsWith(u8, said, start)) said[start.len..] else said});
            }
            return false;
        }
        if (module.value) {
            try p.session.show(l.memory(), out);
            try out.writeByte('\n');
        }
        return true;
    }

    fn load(p: *Prompt, wasm: []const u8, why: *[160]u8) Allocator.Error!?Loaded {
        // WAMR keeps the bytes, and writes in them.
        var l: Loaded = .{ .bytes = try p.gpa.dupe(u8, wasm) };
        l.module = c.wasm_runtime_load(l.bytes.ptr, @intCast(l.bytes.len), why, why.len);
        if (l.module != null) l.inst = c.wasm_runtime_instantiate(l.module, stack, 0, why, why.len);
        if (l.inst != null) l.env = c.wasm_runtime_create_exec_env(l.inst, stack);
        if (l.env != null) return l;
        l.drop(p.gpa);
        return null;
    }

    /// A problem, under the line it is in.
    fn problem(p: *Prompt, x: castle.Problem, refused: []const u8, out: *Writer) Error!void {
        var name_buf: [24]u8 = undefined;
        const its_name = std.fmt.bufPrint(&name_buf, "{d}.ts", .{p.session.entries.items.len + 1}) catch unreachable;
        const is_new = std.mem.eql(u8, x.file, its_name);
        const source = if (is_new) refused else p.session.entry(x.file) orelse {
            return out.print("{f} ({s})\n", .{ x, x.file });
        };
        // What is missing at the end is so after the last of the text.
        const at = @min(x.at.start, std.mem.trimEnd(u8, source, " \t\r\n").len);
        const start = if (std.mem.lastIndexOfScalar(u8, source[0..at], '\n')) |i| i + 1 else 0;
        const stop = std.mem.indexOfScalarPos(u8, source, at, '\n') orelse source.len;
        const shown = std.mem.trimEnd(u8, source[start..stop], "\r");
        if (!is_new) try out.writeAll("In what was typed before:\n");
        try out.print("  {s}\n  ", .{shown});
        for (source[start..at]) |b| if (b == '\t') try out.writeByte('\t') else if (b & 0xc0 != 0x80) try out.writeByte(' ');
        const to = @min(@max(x.at.end, at + 1), @max(stop, at + 1));
        for (at..to) |i| if (i >= source.len or source[i] & 0xc0 != 0x80) try out.writeByte('^');
        try out.print("\n{f}\n", .{x});
    }
};

/// What functions of the host need of the statement that is running.
const Call = struct { io: std.Io, out: *Writer, aborted: bool = false, failed: bool = false };
threadlocal var current: *Call = undefined;

var natives = [_]c.NativeSymbol{
    native("abort", abort, "(iiii)"),
    native("trace", trace, "(iiFFFFF)"),
    native("seed", seed, "()F"),
    native("console.log", log, "(i)"),
    native("console.info", log, "(i)"),
    native("console.debug", log, "(i)"),
    native("console.warn", log, "(i)"),
    native("console.error", log, "(i)"),
    native("Date.now", now, "()F"),
    native("performance.now", elapsed, "()F"),
};

fn native(name: [*:0]const u8, f: *const fn (c.wasm_exec_env_t, [*]u64) callconv(.c) void, signature: [*:0]const u8) c.NativeSymbol {
    return .{ .symbol = name, .func_ptr = @ptrCast(@constCast(f)), .signature = signature };
}

fn memoryOf(env: c.wasm_exec_env_t) []const u8 {
    const l: Prompt.Loaded = .{ .bytes = &.{}, .inst = c.wasm_runtime_get_module_inst(env) };
    return l.memory();
}

fn say(env: c.wasm_exec_env_t, at: u64) Writer.Error!void {
    return castle.show.text(.{ .memory = memoryOf(env), .out = current.out }, @truncate(at), false);
}

fn ended(result: Writer.Error!void) void {
    result catch {
        current.failed = true;
    };
}

fn abort(env: c.wasm_exec_env_t, slots: [*]u64) callconv(.c) void {
    current.aborted = true;
    ended(tellAbort(env, slots));
    c.wasm_runtime_set_exception(c.wasm_runtime_get_module_inst(env), "abort");
}
fn tellAbort(env: c.wasm_exec_env_t, slots: [*]u64) Writer.Error!void {
    const out = current.out;
    try out.writeAll("Stopped");
    if (@as(u32, @truncate(slots[0])) != 0) {
        try out.writeAll(": ");
        try say(env, slots[0]);
    }
    if (@as(u32, @truncate(slots[1])) != 0) {
        try out.writeAll(" (");
        try say(env, slots[1]);
        try out.print(", line {d}, column {d})", .{ @as(u32, @truncate(slots[2])), @as(u32, @truncate(slots[3])) });
    }
    try out.writeByte('\n');
}

fn trace(env: c.wasm_exec_env_t, slots: [*]u64) callconv(.c) void {
    ended(tellTrace(env, slots));
}
fn tellTrace(env: c.wasm_exec_env_t, slots: [*]u64) Writer.Error!void {
    try current.out.writeAll("trace: ");
    try say(env, slots[0]);
    const n: u32 = @truncate(slots[1]);
    for (0..@min(n, 5)) |i| try current.out.print("{s}{d}", .{ if (i == 0) " " else ", ", @as(f64, @bitCast(slots[2 + i])) });
    try current.out.writeByte('\n');
}

fn log(env: c.wasm_exec_env_t, slots: [*]u64) callconv(.c) void {
    ended(say(env, slots[0]));
    ended(current.out.writeByte('\n'));
}

fn seed(_: c.wasm_exec_env_t, slots: [*]u64) callconv(.c) void {
    var bytes: [8]u8 = undefined;
    current.io.random(&bytes);
    slots[0] = @bitCast(@as(f64, @floatFromInt(std.mem.readInt(u32, bytes[0..4], .little))));
}

fn now(_: c.wasm_exec_env_t, slots: [*]u64) callconv(.c) void {
    slots[0] = @bitCast(@as(f64, @floatFromInt(std.Io.Clock.real.now(current.io).toMilliseconds())));
}

fn elapsed(_: c.wasm_exec_env_t, slots: [*]u64) callconv(.c) void {
    slots[0] = @bitCast(@as(f64, @floatFromInt(std.Io.Clock.awake.now(current.io).nanoseconds)) / 1e6);
}
