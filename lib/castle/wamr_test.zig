//! AssemblyScript compiled and run.

const std = @import("std");
const c = @import("wamr");
const castle = @import("graven_castle");
const wamr = @import("wamr.zig");

/// Calls the export `f` with i32s, for an i32; null: it trapped.
fn run(source: []const u8, args: []const i32) !?i32 {
    const gpa = std.testing.allocator;
    var made = try castle.compile(gpa, source);
    defer made.deinit();
    for (made.problems) |p| std.debug.print("{f}\n", .{p});
    // WAMR writes in them.
    const bytes = try gpa.dupe(u8, made.wasm orelse return error.Refused);
    defer gpa.free(bytes);
    try std.testing.expect(wamr.start());
    defer c.wasm_runtime_destroy();
    var why: [160]u8 = undefined;
    const module = c.wasm_runtime_load(bytes.ptr, @intCast(bytes.len), &why, why.len) orelse {
        std.debug.print("{s}\n", .{std.mem.sliceTo(&why, 0)});
        return error.NotLoaded;
    };
    defer c.wasm_runtime_unload(module);
    const inst = c.wasm_runtime_instantiate(module, 16 * 1024, 0, &why, why.len) orelse return error.NotStarted;
    defer c.wasm_runtime_deinstantiate(inst);
    const env = c.wasm_runtime_create_exec_env(inst, 16 * 1024) orelse return error.NotStarted;
    defer c.wasm_runtime_destroy_exec_env(env);
    var cells: [4]u32 = undefined;
    for (args, cells[0..args.len]) |x, *cell| cell.* = @bitCast(x);
    const f = c.wasm_runtime_lookup_function(inst, "f") orelse return error.NotExported;
    return if (c.wasm_runtime_call_wasm(env, f, @intCast(args.len), &cells)) @bitCast(cells[0]) else null;
}

fn expect(source: []const u8, args: []const i32, value: ?i32) !void {
    try std.testing.expectEqual(value, try run(source, args));
}

test "functions, loops, module variables" {
    try expect(
        \\let calls = 0;
        \\function gcd(a: u32, b: u32): u32 { calls++; while (b) { const t = a % b; a = b; b = t; } return a; }
        \\export function f(a: i32, b: i32): i32 { return gcd(a, b) * 10 + calls; }
    , &.{ 12, 18 }, 61);
    try expect(
        \\export function f(n: i32): i32 {
        \\  let sum = 0;
        \\  for (let i = 0; i < n; i++) { switch (i % 3) { case 0: continue; case 1: sum += i; break; default: sum -= 1; } }
        \\  return sum;
        \\}
    , &.{10}, 9);
    try expect("export function f(a: i32): i32 { return 10 / a; }", &.{0}, null);
}

test "small integers wrap, floats convert to the nearest" {
    try expect("export function f(a: u8): i32 { a += 100; return a / 2; }", &.{200}, 22);
    try expect("export function f(a: i32): i32 { return <i32>(<f64>a * 1e9); }", &.{5}, std.math.maxInt(i32));
}

test "arguments left out" {
    try expect("function g(a: i32, b: i32 = a * 2, c: i32 = 7): i32 { return a * 100 + b * 10 + c; } export function f(a: i32): i32 { return g(a) + g(a, 1); }", &.{1}, 127 + 117);
}

// asc 0.28.21 gets each of these wrong.
test "a small local is known at every way out of a loop" {
    try expect("export function f(a: i32): i32 { let x: u8 = 1; while (true) { x += 255; if (a) break; x = 5; if (!a) break; } return x; }", &.{1}, 0);
    try expect("export function f(a: i32): i32 { let x: u8 = 1; for (let i = 0; i < 2; i++) { if (x > 200) return x; x += 255; if (a) continue; x = 5; } return x; }", &.{1}, 255);
}

test "a switch left from inside a case goes on after it" {
    try expect("export function f(a: i32): i32 { switch (a) { default: if (a > 1) break; return 1; } return 5; }", &.{2}, 5);
}

test "every return counts, and the order of operands" {
    try expect("function g(a: i32, x: u8): u8 { if (a) return x + 255; return 5; } export function f(a: i32): i32 { return g(a, 1); }", &.{1}, 0);
    try expect("export function f(a: i32): i32 { let x: u8 = 1; if (a) x += 255; return x / (x = 2); }", &.{1}, 0);
    try expect("export function f(a: i32): i32 { return <u8>(a & -2); }", &.{-1}, 254);
}
