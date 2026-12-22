//! Castle's modules run by WAMR (WebAssembly Micro Runtime).

const std = @import("std");
const c = @import("wamr");
const castle = @import("graven_castle");
const Engine = castle.Engine;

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
        return .{ .ctx = r, .vt = &.{ .here = here, .load = load, .unload = unload, .func = func, .call = call } };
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
        const mem = c.wasm_runtime_addr_app_to_native(l.inst, 0) orelse return drop(l);
        return .{ .handle = l, .slots = @ptrCast(@alignCast(mem)) };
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

    fn call(_: *anyopaque, m: Engine.Module, f: *anyopaque) bool {
        const l: *Loaded = @ptrCast(@alignCast(m.handle));
        if (c.wasm_runtime_call_wasm(l.env, @ptrCast(f), 0, null)) return true;
        const why = if (c.wasm_runtime_get_exception(l.inst)) |x| std.mem.span(x) else "?";
        // An extension running now changed a sheet: WAMR runs one
        // environment at a time on a thread.
        if (std.mem.indexOf(u8, why, "invalid exec env") == null) std.log.warn("castle: a formula did not run: {s}", .{why});
        c.wasm_runtime_clear_exception(l.inst);
        return false;
    }
};

/// The functions Castle imports (`ir.Import`).
var natives = [_]c.NativeSymbol{
    .{ .symbol = "pow", .func_ptr = @constCast(@as(*const anyopaque, @ptrCast(&pow))), .signature = "(FF)F", .attachment = null },
};

fn pow(_: c.wasm_exec_env_t, args: [*]u64) callconv(.c) void {
    const x: f64 = @bitCast(args[0]);
    const y: f64 = @bitCast(args[1]);
    args[0] = @bitCast(std.math.pow(f64, x, y));
}
