//! Castle's modules run by WAMR (WebAssembly Micro Runtime).

const std = @import("std");
const c = @import("wamr");
const castle = @import("graven_castle");
const Engine = castle.Engine;
const Frame = castle.Frame;

/// Starts WAMR if it has not been (it is the program's, shared with
/// whatever else runs Wasm): false when it cannot.
pub const Start = *const fn () bool;

pub const Runner = struct {
    start: Start,
    state: enum { idle, ready, failed } = .idle,
    /// WAMR's calls stay on the thread that started it.
    thread: std.Thread.Id = undefined,

    const Loaded = struct {
        bytes: []u8,
        module: c.wasm_module_t,
        inst: c.wasm_module_inst_t,
        env: c.wasm_exec_env_t,
    };

    const gpa = std.heap.page_allocator;
    const stack = 16 * 1024;

    pub fn engine(r: *Runner) Engine {
        return .{ .ctx = r, .vt = &.{ .here = here, .load = load, .unload = unload, .func = func, .grow = grow, .call = call } };
    }

    /// Made for the thread calling it.
    pub fn init(start: Start) Runner {
        return .{ .start = start, .thread = std.Thread.getCurrentId() };
    }

    fn here(ctx: *anyopaque) bool {
        const r: *Runner = @ptrCast(@alignCast(ctx));
        return std.Thread.getCurrentId() == r.thread;
    }

    fn ready(r: *Runner) bool {
        if (r.state == .idle) r.state = if (r.start() and c.wasm_runtime_register_natives_raw("castle", &natives, natives.len)) .ready else .failed;
        return r.state == .ready;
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
        const before = running;
        running = frame;
        defer running = before;
        if (c.wasm_runtime_call_wasm(l.env, @ptrCast(f), 0, null)) return true;
        const why = if (c.wasm_runtime_get_exception(l.inst)) |x| std.mem.span(x) else "?";
        // An extension running now changed a sheet: WAMR runs one
        // environment at a time on a thread.
        if (std.mem.indexOf(u8, why, "invalid exec env") == null) std.log.warn("castle: a formula did not run: {s}", .{why});
        c.wasm_runtime_clear_exception(l.inst);
        return false;
    }
};

/// The run the host's functions are called from.
threadlocal var running: *Frame = undefined;

/// The functions Castle imports (`ir.Import`).
var natives = blk: {
    const all = std.enums.values(castle.ir.Import);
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

fn native(comptime i: castle.ir.Import) type {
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
                .lookup => castle.host.lookup(running, @enumFromInt(int(args[0])), int(args[1]), int(args[2]), slot(args[3..5]), slot(args[5..7])),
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
            return .{ .n = .{ .x = float(x[1]) }, .tag = @enumFromInt(int(x[0])) };
        }
    };
}
