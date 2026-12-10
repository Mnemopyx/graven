//! The Gridfinity extension run without a window: WAMR started, Graven's
//! geometry imports (wasm_geom.zig) registered with the widget imports as
//! no-ops, the module's `make` called for a few bins, each checked (a valid
//! solid, a sensible volume, nothing left in the handle table but what it
//! keeps). GRAVEN_EXT_OBJ=prefix writes each bin's mesh as prefix-XxYxH.obj.
//! A module's path as the argument (or GRAVEN_EXT_WASM=file) runs that
//! module instead: one exporting the same `make`, e.g. sdk/assemblyscript's
//! Gridfinity (`zig build ext-test-as`).

const std = @import("std");
const c = @import("wamr");
const occt = @import("occt_shim");
const wasm_geom = @import("wasm_geom");

const ext = @embedFile("gridfinity_wasm");

fn noop() callconv(.c) void {}

fn stub(comptime name: [:0]const u8, comptime sig: [:0]const u8) c.NativeSymbol {
    const T = struct {
        fn call(_: c.wasm_exec_env_t, args: [*]u64) callconv(.c) void {
            args[0] = 0;
        }
    };
    return .{ .symbol = name.ptr, .func_ptr = @constCast(@as(*const anyopaque, @ptrCast(&T.call))), .signature = sig.ptr, .attachment = null };
}

var widgets = [_]c.NativeSymbol{
    stub("label", "(ii)"),       stub("heading", "(ii)"), stub("button", "(ii)i"), stub("checkbox", "(iii)i"),
    stub("slider", "(fff)f"),    stub("row_begin", "()"), stub("row_end", "()"),   stub("gap", "(f)"),
    stub("log", "(ii)"),
};


/// CPU time, microseconds on glibc (CLOCKS_PER_SEC).
extern "c" fn clock() c_long;

pub fn main(init: std.process.Init.Minimal) !void {
    var args = std.mem.zeroes(c.RuntimeInitArgs);
    args.mem_alloc_type = c.Alloc_With_System_Allocator;
    const jit = c.wasm_runtime_is_running_mode_supported(c.Mode_Fast_JIT);
    args.running_mode = if (jit) c.Mode_Fast_JIT else c.Mode_Interp;
    if (!c.wasm_runtime_full_init(&args)) return error.Wamr;
    if (!c.wasm_runtime_register_natives_raw("graven", &widgets, widgets.len)) return error.Wamr;
    if (!wasm_geom.register()) return error.Wamr;
    var err: [256]u8 = undefined;
    // WAMR may write into the bytes it loads, so they are a copy.
    const cli = try init.args.toSlice(std.heap.page_allocator);
    const arg: ?[*:0]const u8 = if (cli.len > 1) cli[1].ptr else std.c.getenv("GRAVEN_EXT_WASM");
    const src: []const u8 = if (arg) |path| try readFile(std.mem.span(path)) else ext;
    const bytes = try std.heap.page_allocator.dupe(u8, src);
    const module = c.wasm_runtime_load(bytes.ptr, @intCast(bytes.len), &err, err.len) orelse {
        std.debug.print("load: {s}\n", .{std.mem.sliceTo(&err, 0)});
        return error.Load;
    };
    const inst = c.wasm_runtime_instantiate(module, 256 * 1024, 0, &err, err.len) orelse {
        std.debug.print("instantiate: {s}\n", .{std.mem.sliceTo(&err, 0)});
        return error.Load;
    };
    const env = c.wasm_runtime_create_exec_env(inst, 256 * 1024) orelse return error.Wamr;
    const make = c.wasm_runtime_lookup_function(inst, "make") orelse return error.NoMake;
    std.debug.print("gridfinity extension: {d} KB, {s}\n", .{ bytes.len / 1024, if (jit) "Fast JIT" else "interpreter" });

    // Each: cells across, deep, height units, lip, and the floor fillet
    // (0: none; the volumes before it was made).
    const cases = [_][4]u32{ .{ 1, 1, 3, 1 }, .{ 2, 1, 6, 1 }, .{ 2, 3, 3, 0 } };
    for ([_]f64{ 0, 2, 3 }) |run| for (cases) |cs| {
        // The third round: fillet 2 and the finger notch.
        const fillet: f64 = @min(run, 2);
        const notch: u32 = @intFromBool(run == 3);
        var host = try wasm_geom.Host.init(std.heap.page_allocator, wasm_geom.interface.exposes);
        defer host.deinit();
        wasm_geom.current = &host;
        const fb: [2]u32 = @bitCast(fillet);
        var argv = [7]u32{ cs[0], cs[1], cs[2], cs[3], fb[0], fb[1], notch };
        const t0 = clock();
        if (!c.wasm_runtime_call_wasm(env, make, 7, &argv)) {
            const ex: ?[*:0]const u8 = c.wasm_runtime_get_exception(inst);
            std.debug.print("trap: {s}\n", .{if (ex) |e| std.mem.span(e) else "?"});
            return error.Trap;
        }
        const t1 = clock();
        const status: i32 = @bitCast(argv[0]);
        const bin = host.take() orelse {
            std.debug.print("bin {d}x{d}x{d}: status {d}, no result\n", .{ cs[0], cs[1], cs[2], status });
            return error.NoResult;
        };
        defer occt.os_solid_free(bin);
        var v: f64 = 0;
        var valid: c_int = 0;
        if (occt.os_solid_props(bin, &v, &valid) != occt.OS_OK) return error.Occt;
        // Bounds of what is sensible: more than its walls, less than its box.
        const w = 42.0 * @as(f64, @floatFromInt(cs[0])) - 0.5;
        const d = 42.0 * @as(f64, @floatFromInt(cs[1])) - 0.5;
        const h = 7.0 * @as(f64, @floatFromInt(cs[2]));
        std.debug.print("bin {d}x{d}x{d}{s}, floor fillet {d}{s}: status {d}, volume {d:.1} mm3 (box {d:.0}), valid {d}, {d} handles left, {d:.2} s\n", .{ cs[0], cs[1], cs[2], if (cs[3] != 0) " with lip" else "", fillet, if (notch != 0) ", notch" else "", status, v, w * d * h, valid, host.live(), @as(f64, @floatFromInt(t1 - t0)) / 1e6 });
        if (status != 0 or valid != 1 or !(v > 0.1 * w * d * h and v < w * d * (h + 4.4))) return error.BadBin;
        if (std.c.getenv("GRAVEN_EXT_OBJ")) |prefix| try writeObj(bin, std.mem.span(prefix), cs);
    };
}

fn writeObj(bin: *occt.os_solid, prefix: []const u8, cs: [4]u32) !void {
    var m: occt.os_mesh = undefined;
    if (occt.os_solid_mesh(bin, 0.02, 0.2, &m) != occt.OS_OK) return error.Occt;
    defer occt.os_mesh_free(&m);
    const a = std.heap.page_allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(a);
    for (0..m.n_verts) |i| try out.print(a, "v {d} {d} {d}\n", .{ m.xyz[3 * i], m.xyz[3 * i + 1], m.xyz[3 * i + 2] });
    for (0..m.n_tris) |i| try out.print(a, "f {d} {d} {d}\n", .{ m.idx[3 * i] + 1, m.idx[3 * i + 1] + 1, m.idx[3 * i + 2] + 1 });
    const path = try std.fmt.allocPrintSentinel(a, "{s}-{d}x{d}x{d}.obj", .{ prefix, cs[0], cs[1], cs[2] }, 0);
    const f = std.c.fopen(path, "wb") orelse return error.Write;
    _ = std.c.fwrite(out.items.ptr, 1, out.items.len, f);
    _ = std.c.fclose(f);
}

fn readFile(path: [:0]const u8) ![]u8 {
    const f = std.c.fopen(path, "rb") orelse return error.Read;
    defer _ = std.c.fclose(f);
    var out: std.ArrayList(u8) = .empty;
    var buf: [65536]u8 = undefined;
    while (true) {
        const n = std.c.fread(&buf, 1, buf.len, f);
        if (n == 0) break;
        try out.appendSlice(std.heap.page_allocator, buf[0..n]);
    }
    return out.items;
}
