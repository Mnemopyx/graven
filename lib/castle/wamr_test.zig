//! AssemblyScript compiled and run.

const std = @import("std");
const c = @import("wamr");
const castle = @import("graven_castle");
const wamr = @import("wamr.zig");

/// The one other file there is.
fn second(_: ?*anyopaque, a: std.mem.Allocator, path: []const u8) std.mem.Allocator.Error!?[]const u8 {
    if (!std.mem.eql(u8, path, "second.ts")) return null;
    return try a.dupe(u8,
        \\import { from } from "./main";
        \\export const scale = 3;
        \\export let times = 0;
        \\export function scaled(x: i32): i32 { times++; return (x - from) * scale; }
    );
}

/// `(x: i32, y: f64): i32`, called as `wamr.zig`'s own are.
fn told(_: c.wasm_exec_env_t, slots: [*]u64) callconv(.c) void {
    const x: i32 = @bitCast(@as(u32, @truncate(slots[0])));
    const y: f64 = @bitCast(slots[1]);
    slots[0] = @as(u32, @bitCast(x + @as(i32, @trunc(y * 10))));
}

/// Calls the export `f` with i32s, for an i32; null: it trapped.
fn run(source: []const u8, args: []const i32) !?i32 {
    const gpa = std.testing.allocator;
    var made = try castle.compile(gpa, source, .{ .reader = .{ .read = second } });
    defer made.deinit();
    for (made.problems) |p| std.debug.print("{f}\n", .{p});
    // WAMR writes in them.
    const bytes = try gpa.dupe(u8, made.wasm orelse return error.Refused);
    defer gpa.free(bytes);
    try std.testing.expect(wamr.start());
    defer c.wasm_runtime_destroy();
    // WAMR keeps them.
    const natives = struct {
        var all = [_]c.NativeSymbol{.{ .symbol = "told", .func_ptr = @ptrCast(@constCast(&told)), .signature = "(iF)i" }};
    };
    try std.testing.expect(c.wasm_runtime_register_natives_raw("host", &natives.all, natives.all.len));
    var why: [160]u8 = undefined;
    const module = c.wasm_runtime_load(bytes.ptr, @intCast(bytes.len), &why, why.len) orelse {
        std.debug.print("{s}\n", .{std.mem.sliceTo(&why, 0)});
        return error.NotLoaded;
    };
    defer c.wasm_runtime_unload(module);
    const inst = c.wasm_runtime_instantiate(module, 512 * 1024, 0, &why, why.len) orelse return error.NotStarted;
    defer c.wasm_runtime_deinstantiate(inst);
    const env = c.wasm_runtime_create_exec_env(inst, 512 * 1024) orelse return error.NotStarted;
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

// asc 0.28.21's values, odd as they are: Castle's are to be the same.
test "a small integer may leave a loop with bits above it" {
    try expect("export function f(a: i32): i32 { let x: u8 = 1; while (true) { x += 255; if (a) break; x = 5; if (!a) break; } return x; }", &.{1}, 256);
}

test "statements after a switch are left out where a case ends in return" {
    try expect("export function f(a: i32): i32 { let r = 0; for (let i = 0; i < 3; i++) { switch (a) { default: if (a > 1) break; continue; } r += 5; } return r; }", &.{2}, 0);
}

test "the last return counts, and operands are looked at after both" {
    try expect("function g(a: i32, x: u8): u8 { if (a) return x + 255; return 5; } export function f(a: i32): i32 { return g(a, 1); }", &.{1}, 256);
    try expect("export function f(a: i32): i32 { let x: u8 = 1; if (a) x += 255; return x / (x = 2); }", &.{1}, 128);
    try expect("export function f(a: i32): i32 { return <u8>(a & -2); }", &.{-1}, -2);
}

test "several files, one module" {
    try expect(
        \\import { scaled, times } from "./second";
        \\export const from = 2;
        \\export function f(x: i32): i32 { return scaled(x) + scaled(5) + times * 100; }
    , &.{4}, 6 + 9 + 200);
}

test "functions of the host" {
    try expect("@external(\"host\", \"told\") declare function tell(x: i32, y: f64): i32; export function f(x: i32): i32 { return tell(x, 2.5); }", &.{4}, 29);
}

test "Math, and memory" {
    try expect("export function f(x: i32): i32 { return <i32>(Math.sin(x) * 1e6) + <i32>Math.pow(x, 10); }", &.{2}, 909297 + 1024);
    try expect("const d = memory.data<u8>([1, 2, 3]); export function f(x: i32): i32 { memory.copy(d + 8, d, 3); memory.fill(d + 9, 7, 1); return load<i32>(d + 8); }", &.{0}, 0x30701);
}

test "classes, and which method answers" {
    try expect(
        \\abstract class Shape { constructor(public scale: i32) {} abstract area(): i32; twice(): i32 { return this.area() * 2 * this.scale; } }
        \\class Square extends Shape { constructor(private side: i32) { super(1); } area(): i32 { return this.side * this.side; } }
        \\class Bar extends Shape { constructor(public w: i32, public h: i32 = 3) { super(10); } area(): i32 { return this.w * this.h; } }
        \\export function f(n: i32): i32 { const s: Shape = n > 5 ? new Square(n) : new Bar(n); return s.twice() + (s instanceof Bar ? 1 : 0); }
    , &.{7}, 98);
    try expect(
        \\class List<T> { next: List<T> | null = null; constructor(public value: T) {} }
        \\export function f(n: i32): i32 { let l = new List<i32>(n); l.next = new List<i32>(n * 2); return l.value + l.next!.value; }
    , &.{4}, 12);
    // Null where there should be a value: it traps.
    try expect(
        \\class List { next: List | null = null; value: i32 = 1; }
        \\export function f(n: i32): i32 { return new List().next!.value; }
    , &.{4}, null);
}

test "strings, arrays and maps, by asc's library" {
    try expect(
        \\export function f(n: i32): i32 { const s = `${n} of ${2.5}`; return s == "12 of 2.5" ? s.length + s.indexOf("of") : -1; }
    , &.{12}, 12);
    try expect(
        \\export function f(n: i32): i32 { const a = [5, 3, 8, n]; a.sort((x, y) => x - y); return a.map<i32>((x) => x * 2).reduce((x, y) => x * 10 + y, 0); }
    , &.{1}, 2 * 1000 + 6 * 100 + 10 * 10 + 16);
    try expect(
        \\const ages = new Map<string, i32>(); ages.set("Ada", 36);
        \\export function f(n: i32): i32 { ages.set("Alan", n); return ages.get("Ada") + ages.get("Alan") * ages.size; }
    , &.{41}, 118);
    // Past its end: it traps.
    try expect("export function f(i: i32): i32 { return [1, 2, 3][i]; }", &.{3}, null);
}

test "memory is freed, but not what is still held" {
    // 20 MB of arrays, in under 1 MB.
    try expect(
        \\class Link { bytes: Uint8Array = new Uint8Array(1000); constructor(public value: i32, public next: Link | null) {} }
        \\let kept: Link | null = null;
        \\function chain(n: i32): Link { return n ? new Link(n, chain(n - 1)) : new Link(0, null); }
        \\export function f(n: i32): i32 {
        \\  const first = chain(9);
        \\  for (let i = 0; i < n; i++) { const l = chain(9); if (i % 100 == 7) kept = l; }
        \\  let sum = 0;
        \\  for (let l: Link | null = first; l; l = l!.next) sum += l!.value;
        \\  for (let l = kept; l; l = l!.next) sum += l!.value;
        \\  return memory.size() < 16 ? sum : -1;
        \\}
    , &.{2000}, 90);
    // Too deep for the stack: it traps.
    try expect("function deep(s: string, n: i32): i32 { return n ? deep(s, n - 1) + 1 : s.length; } export function f(n: i32): i32 { return deep(`${n}`, n); }", &.{100}, 103);
    try expect("function deep(s: string, n: i32): i32 { return n ? deep(s, n - 1) + 1 : s.length; } export function f(n: i32): i32 { return deep(`${n}`, n); }", &.{100000}, null);
}
