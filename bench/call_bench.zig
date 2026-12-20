//! How fast a call crosses between Zig and Wasm (WAMR, as Graven embeds
//! it), against a native call and a zliveval bytecode formula: the timing
//! Mnemopyx asked for (2026-12-20) to decide whether formulas stay
//! interpreted calls into Zig functions. `zig build call-bench` (always
//! ReleaseFast). Each figure is nanoseconds per call, best of 5 runs.

const std = @import("std");
const c = @import("wamr");
const zl = @import("zliveval");

const wasm_bytes = @embedFile("call_wasm");

// The host transform every path calls: y = 2x + 1.
noinline fn transform(x: f64) f64 {
    return 2 * x + 1;
}

fn hostRaw(_: c.wasm_exec_env_t, args: [*]u64) callconv(.c) void {
    const x: f64 = @bitCast(args[0]);
    args[0] = @bitCast(transform(x));
}

// The rendezvous: one slot a waiting caller reads.
const Slot = struct {
    v: f64 = 0,
    full: std.atomic.Value(u32) = .init(0),
};
var slots: [1]Slot = .{.{}};

fn deliverRaw(_: c.wasm_exec_env_t, args: [*]u64) callconv(.c) void {
    const slot: u32 = @truncate(args[0]);
    slots[slot].v = @bitCast(args[1]);
    slots[slot].full.store(1, .release);
    fwake(&slots[slot].full, 1);
}

var natives = [_]c.NativeSymbol{
    .{ .symbol = "host", .func_ptr = @constCast(@as(*const anyopaque, @ptrCast(&hostRaw))), .signature = "(F)F", .attachment = null },
    .{ .symbol = "deliver", .func_ptr = @constCast(@as(*const anyopaque, @ptrCast(&deliverRaw))), .signature = "(iF)", .attachment = null },
};

fn now() u64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec));
}

/// Best of 5 runs of `n` calls of `f(ctx, i)`, ns per call.
fn best(n: usize, ctx: anytype, comptime f: fn (@TypeOf(ctx), usize) void) f64 {
    var b: f64 = std.math.inf(f64);
    for (0..5) |_| {
        const t0 = now();
        for (0..n) |i| f(ctx, i);
        const t = @as(f64, @floatFromInt(now() - t0)) / @as(f64, @floatFromInt(n));
        b = @min(b, t);
    }
    return b;
}

var sink: f64 = 0;

const linux = std.os.linux;
fn fwait(p: *const std.atomic.Value(u32), expect: u32) void {
    _ = linux.futex_4arg(p, .{ .cmd = .WAIT, .private = true }, expect, null);
}
fn fwake(p: *const std.atomic.Value(u32), n: u32) void {
    _ = linux.futex_3arg(p, .{ .cmd = .WAKE, .private = true }, n);
}

const Wasm = struct {
    inst: c.wasm_module_inst_t,
    env: c.wasm_exec_env_t,
    pure: c.wasm_function_inst_t,
    through: c.wasm_function_inst_t,
    many: c.wasm_function_inst_t,
    answer: c.wasm_function_inst_t,

    fn call1(w: *const Wasm, f: c.wasm_function_inst_t, x: f64) f64 {
        var argv: [2]u32 = @bitCast(x);
        if (!c.wasm_runtime_call_wasm(w.env, f, 2, &argv)) @panic("trap");
        return @bitCast(argv);
    }
};

fn load(mode: c.RunningMode) !Wasm {
    var err: [256]u8 = undefined;
    const bytes = try std.heap.page_allocator.dupe(u8, wasm_bytes);
    const module = c.wasm_runtime_load(bytes.ptr, @intCast(bytes.len), &err, err.len) orelse {
        std.debug.print("load: {s}\n", .{std.mem.sliceTo(&err, 0)});
        return error.Load;
    };
    const inst = c.wasm_runtime_instantiate(module, 64 * 1024, 0, &err, err.len) orelse {
        std.debug.print("instantiate: {s}\n", .{std.mem.sliceTo(&err, 0)});
        return error.Load;
    };
    if (!c.wasm_runtime_set_running_mode(inst, mode)) return error.Mode;
    const env = c.wasm_runtime_create_exec_env(inst, 64 * 1024) orelse return error.Wamr;
    return .{
        .inst = inst,
        .env = env,
        .pure = c.wasm_runtime_lookup_function(inst, "pure") orelse return error.Missing,
        .through = c.wasm_runtime_lookup_function(inst, "through") orelse return error.Missing,
        .many = c.wasm_runtime_lookup_function(inst, "many") orelse return error.Missing,
        .answer = c.wasm_runtime_lookup_function(inst, "answer") orelse return error.Missing,
    };
}

// The rendezvous worker: runs `answer` in Wasm for each request posted.
const Worker = struct {
    w: Wasm,
    req: std.atomic.Value(u32) = .init(0),
    x: f64 = 0,
    stop: bool = false,
    spin: bool = false,

    fn run(k: *Worker) void {
        _ = c.wasm_runtime_init_thread_env();
        defer c.wasm_runtime_destroy_thread_env();
        while (true) {
            while (k.req.load(.acquire) == 0) if (k.spin) std.atomic.spinLoopHint() else fwait(&k.req, 0);
            k.req.store(0, .release);
            if (k.stop) return;
            var argv = [3]u32{ 0, 0, 0 };
            const xb: [2]u32 = @bitCast(k.x);
            argv[1] = xb[0];
            argv[2] = xb[1];
            if (!c.wasm_runtime_call_wasm(k.w.env, k.w.answer, 3, &argv)) @panic("trap");
        }
    }

    /// One call through the rendezvous: post, wait for the slot.
    fn call(k: *Worker, x: f64) f64 {
        slots[0].full.store(0, .release);
        k.x = x;
        k.req.store(1, .release);
        if (!k.spin) fwake(&k.req, 1);
        while (slots[0].full.load(.acquire) == 0) if (k.spin) std.atomic.spinLoopHint() else fwait(&slots[0].full, 0);
        return slots[0].v;
    }
};


// A generated module: `chain(x)` applies `n` transforms in turn, each
// x*k+1, every `host_every`-th one a call of the host's transform.
// Encoded here at run time, as a formula's chain would be.
fn leb(out: *std.ArrayList(u8), a: std.mem.Allocator, v: u32) !void {
    var x = v;
    while (true) {
        const byte: u8 = @truncate(x & 0x7f);
        x >>= 7;
        if (x == 0) {
            try out.append(a, byte);
            return;
        }
        try out.append(a, byte | 0x80);
    }
}

fn section(out: *std.ArrayList(u8), a: std.mem.Allocator, id: u8, body: []const u8) !void {
    try out.append(a, id);
    try leb(out, a, @intCast(body.len));
    try out.appendSlice(a, body);
}

fn genChain(a: std.mem.Allocator, n: u32, host_every: u32) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, &.{ 0, 'a', 's', 'm', 1, 0, 0, 0 });
    // Type 0: (f64) -> f64.
    try section(&out, a, 1, &.{ 1, 0x60, 1, 0x7c, 1, 0x7c });
    // Import bench.host: type 0.
    try section(&out, a, 2, &.{ 1, 5, 'b', 'e', 'n', 'c', 'h', 4, 'h', 'o', 's', 't', 0, 0 });
    // One function, type 0.
    try section(&out, a, 3, &.{ 1, 0 });
    // Export "chain" = function 1.
    try section(&out, a, 7, &.{ 1, 5, 'c', 'h', 'a', 'i', 'n', 0, 1 });
    // Its body.
    var body: std.ArrayList(u8) = .empty;
    try body.append(a, 0); // no locals
    try body.appendSlice(a, &.{ 0x20, 0 }); // local.get 0
    for (0..n) |i| {
        const k: f64 = 1.0 + @as(f64, @floatFromInt(i % 7)) * 0.001;
        try body.append(a, 0x44); // f64.const
        try body.appendSlice(a, std.mem.asBytes(&k));
        try body.append(a, 0xa2); // f64.mul
        const one: f64 = 1;
        try body.append(a, 0x44);
        try body.appendSlice(a, std.mem.asBytes(&one));
        try body.append(a, 0xa0); // f64.add
        if (host_every != 0 and i % host_every == 0) try body.appendSlice(a, &.{ 0x10, 0 }); // call host
    }
    try body.append(a, 0x0b);
    var code: std.ArrayList(u8) = .empty;
    try code.append(a, 1);
    try leb(&code, a, @intCast(body.items.len));
    try code.appendSlice(a, body.items);
    try section(&out, a, 10, code.items);
    return out.items;
}

/// Build `chain` of `n` transforms, load, instantiate, first call (the
/// JIT compiles then); then the steady per-call time. Microseconds.
fn chainTimes(mode: c.RunningMode, n: u32, host_every: u32) !struct { gen: f64, load: f64, inst: f64, first: f64, call_ns: f64 } {
    const a = std.heap.page_allocator;
    var err: [256]u8 = undefined;
    const t0 = now();
    const bytes = try genChain(a, n, host_every);
    const t1 = now();
    const module = c.wasm_runtime_load(bytes.ptr, @intCast(bytes.len), &err, err.len) orelse {
        std.debug.print("load: {s}\n", .{std.mem.sliceTo(&err, 0)});
        return error.Load;
    };
    const inst = c.wasm_runtime_instantiate(module, 16 * 1024, 0, &err, err.len) orelse return error.Load;
    if (!c.wasm_runtime_set_running_mode(inst, mode)) return error.Mode;
    const env = c.wasm_runtime_create_exec_env(inst, 16 * 1024) orelse return error.Wamr;
    const f = c.wasm_runtime_lookup_function(inst, "chain") orelse return error.Missing;
    const t2 = now();
    var argv: [2]u32 = @bitCast(@as(f64, 1));
    if (!c.wasm_runtime_call_wasm(env, f, 2, &argv)) @panic("trap");
    const t3 = now();
    const W = struct { env: c.wasm_exec_env_t, f: c.wasm_function_inst_t };
    const calls: usize = if (n >= 1000) 20_000 else 200_000;
    const steady = best(calls, W{ .env = env, .f = f }, struct {
        fn g(w: W, i: usize) void {
            var av: [2]u32 = @bitCast(@as(f64, @floatFromInt(i)));
            if (!c.wasm_runtime_call_wasm(w.env, w.f, 2, &av)) @panic("trap");
            sink += @as(f64, @bitCast(av));
        }
    }.g);
    const ta = now();
    c.wasm_runtime_destroy_exec_env(env);
    c.wasm_runtime_deinstantiate(inst);
    c.wasm_runtime_unload(module);
    _ = ta;
    const us = 1000.0;
    // Load and instantiate measured together (t1..t2).
    return .{ .gen = @as(f64, @floatFromInt(t1 - t0)) / us, .load = @as(f64, @floatFromInt(t2 - t1)) / us, .inst = 0, .first = @as(f64, @floatFromInt(t3 - t2)) / us, .call_ns = steady };
}

pub fn main() !void {
    var args = std.mem.zeroes(c.RuntimeInitArgs);
    args.mem_alloc_type = c.Alloc_With_System_Allocator;
    const jit = c.wasm_runtime_is_running_mode_supported(c.Mode_Fast_JIT);
    args.running_mode = if (jit) c.Mode_Fast_JIT else c.Mode_Interp;
    if (!c.wasm_runtime_full_init(&args)) return error.Wamr;
    if (!c.wasm_runtime_register_natives_raw("bench", &natives, natives.len)) return error.Wamr;

    const n = 2_000_000;
    std.debug.print("ns per call (best of 5, {d} calls each)\n\n", .{n});

    // 1. Native: a Zig call through a function pointer.
    const fp: *const fn (f64) f64 = &transform;
    const t_native = best(n, fp, struct {
        fn f(g: *const fn (f64) f64, i: usize) void {
            sink += g(@floatFromInt(i));
        }
    }.f);
    std.debug.print("native Zig call                         {d:8.1}\n", .{t_native});

    // 2. zliveval: y = 2x + 1 as bytecode; set x, run, read y.
    {
        const gpa = std.heap.page_allocator;
        var b: zl.Builder = .init(gpa);
        defer b.deinit();
        const x = b.number("x");
        const y = b.number("y");
        y.assign(b.add(b.mul(x.value(), 2), 1));
        var p = try b.evaluate(gpa, &.{.{ x, 0 }});
        defer p.deinit();
        const Ctx = struct { p: *zl.Program, x: zl.Param, y: zl.Param };
        const t = best(n, Ctx{ .p = &p, .x = x, .y = y }, struct {
            fn f(cx: Ctx, i: usize) void {
                cx.p.set(cx.x, @floatFromInt(i)) catch unreachable;
                cx.p.run() catch unreachable;
                sink += cx.p.num(cx.y) orelse 0;
            }
        }.f);
        std.debug.print("zliveval formula (set, run, read)       {d:8.1}\n", .{t});
    }

    for ([_]c.RunningMode{ c.Mode_Interp, c.Mode_Fast_JIT }) |mode| {
        if (mode == c.Mode_Fast_JIT and !jit) continue;
        const w = try load(mode);
        const name = if (mode == c.Mode_Fast_JIT) "Fast JIT" else "interpreter";
        std.debug.print("\nWAMR, {s}\n", .{name});
        const tp = best(n, &w, struct {
            fn f(ww: *const Wasm, i: usize) void {
                sink += ww.call1(ww.pure, @floatFromInt(i));
            }
        }.f);
        std.debug.print("  Zig -> Wasm (formula inside)          {d:8.1}\n", .{tp});
        const tt = best(n, &w, struct {
            fn f(ww: *const Wasm, i: usize) void {
                sink += ww.call1(ww.through, @floatFromInt(i));
            }
        }.f);
        std.debug.print("  Zig -> Wasm -> Zig host fn -> back    {d:8.1}\n", .{tt});
        // Inside Wasm: one call of `many` makes m host calls.
        const m: u32 = 1000;
        const tm = best(n / m, &w, struct {
            fn f(ww: *const Wasm, i: usize) void {
                var argv = [3]u32{ 1000, 0, 0 };
                const xb: [2]u32 = @bitCast(@as(f64, @floatFromInt(i)));
                argv[1] = xb[0];
                argv[2] = xb[1];
                if (!c.wasm_runtime_call_wasm(ww.env, ww.many, 3, &argv)) @panic("trap");
                sink += @as(f64, @bitCast(argv[0..2].*));
            }
        }.f) / m;
        std.debug.print("  Wasm -> Zig host fn, inside a loop    {d:8.1}\n", .{tm});

        // Through a rendezvous: another thread runs the Wasm; parked
        // threads (futex), then threads spinning (a busy pool).
        for ([_]bool{ false, true }) |spin| {
        var k = Worker{ .w = try load(mode), .spin = spin };
        const th = try std.Thread.spawn(.{}, Worker.run, .{&k});
        const tr = best(n / 20, &k, struct {
            fn f(kk: *Worker, i: usize) void {
                sink += kk.call(@floatFromInt(i));
            }
        }.f);
        k.stop = true;
        k.req.store(1, .release);
        fwake(&k.req, 1);
        th.join();
        std.debug.print("  rendezvous, {s}: post, Wasm on another thread, host delivers   {d:8.1}\n", .{ if (spin) "spinning" else "parked", tr });
        }
    }
    std.debug.print("\nA generated chain of n transforms (x*k+1, every 10th a host call): build it, load and instantiate, first call (JIT), then per call\n", .{});
    for ([_]c.RunningMode{ c.Mode_Interp, c.Mode_Fast_JIT }) |mode| {
        if (mode == c.Mode_Fast_JIT and !jit) continue;
        std.debug.print("  {s}\n", .{if (mode == c.Mode_Fast_JIT) "Fast JIT" else "interpreter"});
        for ([_]u32{ 1, 10, 100, 1000 }) |len| {
            var bt: @TypeOf(try chainTimes(mode, len, 10)) = undefined;
            var first = true;
            for (0..5) |_| {
                const t = try chainTimes(mode, len, 10);
                if (first or t.gen + t.load + t.first < bt.gen + bt.load + bt.first) bt = t;
                first = false;
            }
            std.debug.print("    n {d:5}: build {d:7.1} us, load+instantiate {d:7.1} us, first call {d:8.1} us, then {d:9.1} ns a call\n", .{ len, bt.gen, bt.load, bt.first, bt.call_ns });
        }
    }
    std.debug.print("\n(sink {d})\n", .{sink});
}
