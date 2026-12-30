//! The Gridfinity extension run without a window: with Graven's
//! geometry imports (zparades' script/host.zig) and the widget imports as
//! no-ops, the module's `make` called for a few bins, each checked (a valid
//! solid, a sensible volume, nothing left in the handle table but what it
//! keeps). GRAVEN_EXT_OBJ=prefix writes each bin's mesh as prefix-XxYxH.obj.
//! A module's path as the argument (or GRAVEN_EXT_WASM=file) runs that
//! module instead: one exporting the same `make`, e.g. the AssemblyScript
//! Gridfinity (`zig build ext-test-as`).

const std = @import("std");
const wasmtime = @import("castle_run").wasmtime;
const Store = wasmtime.Store;
const occt = @import("zparades_occt");
const geometry = @import("zparades_script");

const ext = @embedFile("gridfinity_wasm");

fn nothing(_: *Store, slots: [*]u64) void {
    slots[0] = 0;
}
fn stub(comptime name: []const u8, comptime sig: []const u8) wasmtime.Native {
    return .{ .name = name, .f = nothing, .signature = sig };
}

const widgets = [_]wasmtime.Native{
    stub("label", "(ii)"),    stub("heading", "(ii)"), stub("button", "(ii)i"), stub("checkbox", "(iii)i"),
    stub("slider", "(fff)f"), stub("row_begin", "()"), stub("row_end", "()"),   stub("gap", "(f)"),
    stub("log", "(ii)"),
};

/// CPU time, microseconds on glibc (CLOCKS_PER_SEC).
extern "c" fn clock() c_long;

pub fn main(init: std.process.Init.Minimal) !void {
    const cli = try init.args.toSlice(std.heap.page_allocator);
    const arg: ?[*:0]const u8 = if (cli.len > 1) cli[1].ptr else std.c.getenv("GRAVEN_EXT_WASM");
    const src: []const u8 = if (arg) |path| try readFile(std.mem.span(path)) else ext;
    const gpa = std.heap.page_allocator;
    var why: wasmtime.Why = .{};
    const module = wasmtime.Module.load(src, .fast, &why) orelse {
        std.debug.print("load: {s}\n", .{why.told()});
        return error.Load;
    };
    const linker: *wasmtime.Linker = try .init(gpa, .fast, &.{ .{ .module = "graven", .all = &widgets }, geometry.natives("zparades"), geometry.natives("graven_geom") });
    const x: *Store = try .init(gpa, linker);
    if (!x.instantiate(module)) {
        std.debug.print("instantiate: {s}\n", .{x.why()});
        return error.Load;
    }
    const make = x.function("make", "(iiiiFi)i") orelse return error.NoMake;
    std.debug.print("gridfinity extension: {d} KB\n", .{src.len / 1024});

    // Each: cells across, deep, height units, lip, and the floor fillet
    // (0: none; the volumes before it was made).
    const cases = [_][4]u32{ .{ 1, 1, 3, 1 }, .{ 2, 1, 6, 1 }, .{ 2, 3, 3, 0 } };
    for ([_]f64{ 0, 2, 3 }) |run| for (cases) |cs| {
        // The third round: fillet 2 and the finger notch.
        const fillet: f64 = @min(run, 2);
        const notch: u32 = @intFromBool(run == 3);
        var host = try geometry.Host.init(std.heap.page_allocator, geometry.interface.exposes);
        defer host.deinit();
        geometry.current = &host;
        var argv = [6]u64{ cs[0], cs[1], cs[2], cs[3], @bitCast(fillet), notch };
        const t0 = clock();
        if (!x.call(make, &argv)) {
            std.debug.print("trap: {s}\n", .{x.why()});
            return error.Trap;
        }
        const t1 = clock();
        const status: i32 = @bitCast(@as(u32, @truncate(argv[0])));
        const bin = host.take() orelse {
            std.debug.print("bin {d}x{d}x{d}: status {d}, no result\n", .{ cs[0], cs[1], cs[2], status });
            return error.NoResult;
        };
        defer occt.freeHeap(bin);
        const v = try bin.volume();
        const valid: u1 = @intFromBool(try bin.valid());
        // Bounds of what is sensible: more than its walls, less than its box.
        const w = 42.0 * @as(f64, @floatFromInt(cs[0])) - 0.5;
        const d = 42.0 * @as(f64, @floatFromInt(cs[1])) - 0.5;
        const h = 7.0 * @as(f64, @floatFromInt(cs[2]));
        std.debug.print("bin {d}x{d}x{d}{s}, floor fillet {d}{s}: status {d}, volume {d:.1} mm3 (box {d:.0}), valid {d}, {d} handles left, {d:.2} s\n", .{ cs[0], cs[1], cs[2], if (cs[3] != 0) " with lip" else "", fillet, if (notch != 0) ", notch" else "", status, v, w * d * h, valid, host.live(), @as(f64, @floatFromInt(t1 - t0)) / 1e6 });
        if (status != 0 or valid != 1 or !(v > 0.1 * w * d * h and v < w * d * (h + 4.4))) return error.BadBin;
        if (std.c.getenv("GRAVEN_EXT_OBJ")) |prefix| try writeObj(bin, std.mem.span(prefix), cs);
    };
}

fn writeObj(bin: *const occt.Shape, prefix: []const u8, cs: [4]u32) !void {
    const a = std.heap.page_allocator;
    const m = try occt.mesh.mesh(a, bin, 0.02, 0.2);
    defer m.deinit(a);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(a);
    for (0..m.xyz.len / 3) |i| try out.print(a, "v {d} {d} {d}\n", .{ m.xyz[3 * i], m.xyz[3 * i + 1], m.xyz[3 * i + 2] });
    for (0..m.idx.len / 3) |i| try out.print(a, "f {d} {d} {d}\n", .{ m.idx[3 * i] + 1, m.idx[3 * i + 1] + 1, m.idx[3 * i + 2] + 1 });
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
