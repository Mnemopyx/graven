//! Castle's modules run by WAMR (WebAssembly Micro Runtime).

const std = @import("std");
const c = @import("wamr");
const castle = @import("graven_castle");
const Engine = castle.Engine;
const Frame = castle.Frame;

pub const Prompt = @import("prompt.zig").Prompt;

/// Set before the first formula is compiled: WAMR's interpreter, where it
/// would use its Fast JIT.
pub var interpret = false;

/// WAMR's mode: its Fast JIT where it has one (x86-64), else its classic
/// interpreter.
pub fn mode() c.RunningMode {
    return if (!interpret and c.wasm_runtime_is_running_mode_supported(c.Mode_Fast_JIT)) c.Mode_Fast_JIT else c.Mode_Interp;
}

/// Starts WAMR, or counts one more user of it: it is the program's, shared
/// with whatever else runs Wasm. The thread calling is made one it runs on.
pub fn start() bool {
    if (guarded) {
        while (!starting.tryLock()) std.Thread.yield() catch {};
        defer starting.unlock();
        if (program_handlers == null) {
            program_handlers = undefined;
            for (signals, &program_handlers.?) |s, *h| std.posix.sigaction(s, null, h);
        }
    }
    var args = std.mem.zeroes(c.RuntimeInitArgs);
    args.mem_alloc_type = c.Alloc_With_System_Allocator;
    args.running_mode = mode();
    // Room for the code of every formula compiled, some 1 KB each (10 MB
    // unasked). Only what is used takes memory.
    args.fast_jit_code_cache_size = 256 * 1024 * 1024;
    return c.wasm_runtime_full_init(&args) and enter();
}

/// This thread made one WAMR runs on, if it is not yet.
pub fn enter() bool {
    if (entered) return true;
    if (!guarded) {
        entered = c.wasm_runtime_init_thread_env();
        return entered;
    }
    // WAMR's signal handler hands on what is not Wasm's to the handler
    // it replaced. On a second thread that would be itself: the
    // program's own is put back first.
    while (!starting.tryLock()) std.Thread.yield() catch {};
    defer starting.unlock();
    var wamrs: [signals.len]std.posix.Sigaction = undefined;
    for (signals, &program_handlers.?, &wamrs) |s, *h, *w| std.posix.sigaction(s, h, w);
    defer for (signals, &wamrs) |s, *w| std.posix.sigaction(s, w, null);
    if (!c.wasm_runtime_init_thread_env()) return false;
    // What it does to a thread's stack must be undone when the thread
    // ends: the system may give the stack to another.
    if (thread_key == null) {
        var key: std.c.pthread_key_t = undefined;
        if (std.c.pthread_key_create(&key, leave) != .SUCCESS) return false;
        thread_key = key;
    }
    _ = std.c.pthread_setspecific(thread_key.?, @ptrFromInt(1));
    entered = true;
    return true;
}

fn leave(_: *anyopaque) callconv(.c) void {
    c.wasm_runtime_destroy_thread_env();
}

pub const Runner = struct {
    state: enum { idle, ready, failed } = .idle,

    const Loaded = struct {
        bytes: []u8,
        module: c.wasm_module_t,
        inst: c.wasm_module_inst_t,
        env: c.wasm_exec_env_t,
    };

    const gpa = std.heap.page_allocator;
    const stack = 16 * 1024;

    pub fn engine(r: *Runner) Engine {
        return .{ .ctx = r, .vt = &.{ .load = load, .unload = unload, .func = func, .grow = grow, .call = call } };
    }

    fn ready(r: *Runner) bool {
        if (r.state == .idle) r.state = if (start() and c.wasm_runtime_register_natives_raw("castle", &natives, natives.len)) .ready else .failed;
        return r.state == .ready and enter();
    }

    fn load(ctx: *anyopaque, bytes: []const u8) ?Engine.Module {
        const r: *Runner = @ptrCast(@alignCast(ctx));
        if (!r.ready()) return null;
        const l = gpa.create(Loaded) catch return null;
        l.* = .{ .bytes = &.{}, .module = null, .inst = null, .env = null };
        // WAMR keeps the bytes, and writes in them.
        l.bytes = gpa.dupe(u8, bytes) catch return drop(l);
        var why: [160]u8 = undefined;
        l.module = c.wasm_runtime_load(l.bytes.ptr, @intCast(l.bytes.len), &why, why.len) orelse {
            std.log.warn("castle: module refused: {s}", .{std.mem.sliceTo(&why, 0)});
            return drop(l);
        };
        l.inst = c.wasm_runtime_instantiate(l.module, stack, 0, &why, why.len) orelse {
            std.log.warn("castle: module not started: {s}", .{std.mem.sliceTo(&why, 0)});
            return drop(l);
        };
        l.env = c.wasm_runtime_create_exec_env(l.inst, stack) orelse return drop(l);
        return .{ .handle = l, .mem = memory(l) orelse return drop(l) };
    }

    fn memory(l: *const Loaded) ?[]align(8) u8 {
        const m = c.wasm_runtime_get_default_memory(l.inst) orelse return null;
        const p: [*]align(8) u8 = @ptrCast(@alignCast(c.wasm_memory_get_base_address(m) orelse return null));
        return p[0..@intCast(c.wasm_memory_get_cur_page_count(m) * page)];
    }

    const page = 64 * 1024;

    fn grow(_: *anyopaque, m: *Engine.Module, size: usize) bool {
        const l: *Loaded = @ptrCast(@alignCast(m.handle));
        // At least doubled: a range's texts are put in one by one.
        const want = std.mem.alignForward(usize, @max(size, 2 * m.mem.len), page);
        if (!c.wasm_runtime_enlarge_memory(l.inst, (want - m.mem.len) / page)) return false;
        m.mem = memory(l) orelse return false;
        return m.mem.len >= size;
    }

    fn drop(l: *Loaded) ?Engine.Module {
        if (l.env != null) c.wasm_runtime_destroy_exec_env(l.env);
        if (l.inst != null) c.wasm_runtime_deinstantiate(l.inst);
        if (l.module != null) c.wasm_runtime_unload(l.module);
        if (l.bytes.len > 0) gpa.free(l.bytes);
        gpa.destroy(l);
        return null;
    }

    fn unload(_: *anyopaque, m: Engine.Module) void {
        _ = drop(@ptrCast(@alignCast(m.handle)));
    }

    fn func(_: *anyopaque, m: Engine.Module, f: u32) ?*anyopaque {
        const l: *Loaded = @ptrCast(@alignCast(m.handle));
        var buf: [16]u8 = undefined;
        const name = std.fmt.bufPrintSentinel(&buf, "f{d}", .{f}, 0) catch unreachable;
        return @ptrCast(c.wasm_runtime_lookup_function(l.inst, name));
    }

    fn call(_: *anyopaque, f: *anyopaque, frame: *Frame) bool {
        const l: *Loaded = @ptrCast(@alignCast(frame.module.handle));
        if (!enter()) return false;
        // An extension may be running on this thread, and have changed a
        // sheet: WAMR runs one environment at a time on a thread, so its is
        // put aside.
        const outer = if (guarded) wasm_runtime_get_exec_env_tls() else null;
        if (guarded and outer != null) wasm_runtime_set_exec_env_tls(null);
        defer if (guarded and outer != null) wasm_runtime_set_exec_env_tls(outer);
        const before = running;
        running = frame;
        defer running = before;
        if (c.wasm_runtime_call_wasm(l.env, @ptrCast(f), 0, null)) return true;
        // No room for more code: this module is interpreted from here on.
        if (c.wasm_runtime_get_exception(l.inst)) |x| if (std.mem.indexOf(u8, std.mem.span(x), "failed to compile") != null and c.wasm_runtime_get_running_mode(l.inst) != c.Mode_Interp and c.wasm_runtime_set_running_mode(l.inst, c.Mode_Interp)) {
            c.wasm_runtime_clear_exception(l.inst);
            if (c.wasm_runtime_call_wasm(l.env, @ptrCast(f), 0, null)) return true;
        };
        std.log.warn("castle: a formula did not run: {s}", .{if (c.wasm_runtime_get_exception(l.inst)) |x| std.mem.span(x) else "?"});
        c.wasm_runtime_clear_exception(l.inst);
        return false;
    }
};

/// Where memory is guarded by pages and signals, WAMR knows the environment
/// running on each thread (its own functions, not in its public header).
const guarded = @import("builtin").os.tag != .windows;
extern fn wasm_runtime_get_exec_env_tls() c.wasm_exec_env_t;
extern fn wasm_runtime_set_exec_env_tls(env: c.wasm_exec_env_t) void;

/// The run the host's functions are called from.
/// This thread is one WAMR runs on (`Runner.enter`).
threadlocal var entered = false;
/// Its `leave` runs as a thread that entered ends.
var thread_key: ?std.c.pthread_key_t = null;
var starting: std.atomic.Mutex = .unlocked;
const signals = [_]std.posix.SIG{ .SEGV, .BUS };
/// The program's handlers for `signals`, from before WAMR's.
var program_handlers: ?[2]std.posix.Sigaction = null;

threadlocal var running: *Frame = undefined;

/// The functions Castle imports (`ir.Import`).
var natives = blk: {
    const all = std.enums.values(castle.Import);
    var out: [all.len]c.NativeSymbol = undefined;
    for (all, &out) |i, *n| n.* = .{
        .symbol = @tagName(i),
        .func_ptr = @constCast(@as(*const anyopaque, @ptrCast(&native(i).f))),
        .signature = switch (i.type()) {
            .host1 => "(F)F",
            .host2 => "(FF)F",
            .number => "(F)",
            .grow => "(i)i",
            .lookup => "(iiiiFiF)",
            else => unreachable,
        },
        .attachment = null,
    };
    break :blk out;
};

fn native(comptime i: castle.Import) type {
    return struct {
        fn f(env: c.wasm_exec_env_t, args: [*]u64) callconv(.c) void {
            const ok = switch (comptime i.type()) {
                .host1 => give(args, castle.host.math1(i, float(args[0]))),
                .host2 => give(args, castle.host.math2(i, float(args[0]), float(args[1]))),
                .number => {
                    castle.host.number(running, float(args[0]));
                    return;
                },
                .grow => if (running.room(@as(u32, @bitCast(int(args[0]))))) |at| blk: {
                    args[0] = at;
                    break :blk true;
                } else false,
                .lookup => castle.host.lookup(running, @fromBackingInt(@intCast(int(args[0]))), int(args[1]), int(args[2]), slot(args[3..5]), slot(args[5..7])),
                else => comptime unreachable,
            };
            if (!ok) c.wasm_runtime_set_exception(c.wasm_runtime_get_module_inst(env), "no memory");
        }
        fn give(args: [*]u64, x: f64) bool {
            args[0] = @bitCast(x);
            return true;
        }
        fn float(x: u64) f64 {
            return @bitCast(x);
        }
        fn int(x: u64) i32 {
            return @bitCast(@as(u32, @truncate(x)));
        }
        fn slot(x: *const [2]u64) castle.Slot {
            return .{ .n = .{ .x = float(x[1]) }, .tag = @fromBackingInt(@intCast(int(x[0]))) };
        }
    };
}

test {
    _ = @import("wamr_test.zig");
    _ = @import("prompt_test.zig");
}
