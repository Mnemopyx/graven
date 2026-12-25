//! Statements typed one after another, and what is written for them.

const std = @import("std");
const Prompt = @import("prompt.zig").Prompt;

fn shapes(_: ?*anyopaque, a: std.mem.Allocator, path: []const u8) std.mem.Allocator.Error!?[]const u8 {
    if (!std.mem.eql(u8, path, "shapes.ts")) return null;
    return try a.dupe(u8, "console.log(\"once\"); export class Ring { constructor(public r: f64) {} } export let made = 1; export function more(): i32 { return ++made; }");
}

/// `typed`: lines, each after `> `, or `… ` where the one before is not
/// complete; then what they are answered with.
fn expect(typed: []const u8) !void {
    const gpa = std.testing.allocator;
    var p: Prompt = try .init(gpa, std.testing.io, .{ .reader = .{ .read = shapes } });
    defer p.deinit();
    var said: std.Io.Writer.Allocating = .init(gpa);
    defer said.deinit();
    var lines = std.mem.splitScalar(u8, typed, '\n');
    var open = false;
    while (lines.next()) |whole| {
        const mark = if (open) "… " else "> ";
        const other = if (open) "> " else "… ";
        if (std.mem.startsWith(u8, whole, other)) {
            std.debug.print("open: {}, before: {s}\n", .{ open, whole });
            return error.NotAsTyped;
        }
        if (!std.mem.startsWith(u8, whole, mark)) continue;
        try said.writer.print("{s}\n", .{whole});
        const line = try std.mem.concat(gpa, u8, &.{ whole[mark.len..], "\n" });
        defer gpa.free(line);
        open = try p.line(line, &said.writer);
    }
    try p.end(&said.writer);
    try std.testing.expectEqualStrings(typed, std.mem.trimEnd(u8, said.written(), "\n"));
}

test "values, variables, functions over several lines" {
    try expect(
        \\> 1 + 2
        \\3
        \\> let x = 5; let s = "x is "
        \\> x *= 2
        \\10
        \\> function told(n: f64): string {
        \\…   return s + n.toString();
        \\… }
        \\> told(x)
        \\"x is 10.0"
        \\> const all = [told(1), "a\n"]
        \\> all.push(told(2)); all
        \\3
        \\["x is 1.0", "a\n", "x is 2.0"]
        \\> for (let i = 0; i < 2; i++) console.log(all[i])
        \\x is 1.0
        \\a
        \\
        \\> const seen = new Map<string, i32[]>()
        \\> seen.set("a", [1]).get("a")
        \\[1]
        \\> x > 30 ? all : []
        \\[]
    );
}

test "a mistake, or a statement that stops, leaves the rest as it was" {
    try expect(
        \\> let a = [1, 2]
        \\> let b: i32 = "no"
        \\  let b: i32 = "no"
        \\               ^^^^
        \\Type '~lib/string/String' is not assignable to type 'i32'.
        \\> b
        \\  b
        \\  ^
        \\Cannot find name 'b'.
        \\> a.push(3); let c = a[7]; a.push(4)
        \\3
        \\Stopped: Index out of range (~lib/array.ts, line 114, column 42)
        \\> c
        \\  c
        \\  ^
        \\Cannot find name 'c'.
        \\> a
        \\[1, 2, 3]
        \\> function deep(s: string): i32 { return deep(s) + 1; }
        \\> deep(a.toString())
        \\Stopped: stack overflow (native.ts, line 1, column 1)
        \\> a.length
        \\3
    );
}

test "a statement still open where the text ends" {
    try expect(
        \\> const a = 1
        \\> if (a) {
        \\  if (a) {
        \\          ^
        \\Unexpected end of text.
        \\  if (a) {
        \\          ^
        \\'}' expected.
    );
}

test "a name declared again, one declared later" {
    try expect(
        \\> function twice(n: i32): i32 { return once(n) * 2; }
        \\> twice(1)
        \\In what was typed before:
        \\  function twice(n: i32): i32 { return once(n) * 2; }
        \\                                       ^^^^
        \\Cannot find name 'once'.
        \\> function once(n: i32): i32 { return n; }
        \\> twice(1)
        \\2
        \\> const kept = twice
        \\> function once(n: i32): i32 { return n + 10; }
        \\> twice(1)
        \\22
        \\> kept(1)
        \\2
        \\> class A { x: i32 = 1; get(): i32 { return this.x; } }
        \\> let a = new A()
        \\> class A { y: string = "new"; }
        \\> new A()
        \\A { y: "new" }
        \\> a.get()
        \\1
        \\> class B extends A { z: f32 = 2.5; }
        \\> let as: A[] = [new A(), new B()]
        \\> as
        \\[A { y: "new" }, B { y: "new", z: 2.5 }]
        \\> let a = "now a string"
        \\> a.length
        \\12
    );
}

test "a method answered by a class declared later" {
    try expect(
        \\> abstract class Shape { abstract area(): f64; text(): string { return this.area().toString(); } }
        \\> class Square extends Shape { constructor(public side: f64) { super(); } area(): f64 { return this.side ** 2; } }
        \\> let s: Shape = new Square(3)
        \\> s.text()
        \\"9.0"
        \\> class Bar extends Shape { area(): f64 { return 0.5; } }
        \\> s = new Bar()
        \\Bar {}
        \\> s.text()
        \\"0.5"
        \\> s instanceof Square
        \\false
    );
}

test "what variables hold is kept by the collector, all else is freed" {
    try expect(
        \\> class Link { bytes: Uint8Array = new Uint8Array(1000); constructor(public value: i32, public next: Link | null) {} }
        \\> let first: Link | null = null
        \\> for (let i = 0; i < 10; i++) first = new Link(i, first)
        \\> function sum(): i32 { let n = 0; for (let l = first; l; l = l!.next) n += l!.value; return n; }
        \\> for (let i = 0; i < 5000; i++) new Link(i, null)
        \\> sum()
        \\45
        \\> class Link { other: string = "" }
        \\> for (let i = 0; i < 100000; i++) new Link()
        \\> sum()
        \\45
        \\> first = null; __collect()
        \\null
        \\> for (let i = 0; i < 5000; i++) new Uint8Array(1000)
        \\> memory.size() < 40
        \\true
    );
}

test "files imported run once" {
    try expect(
        \\> import { Ring, more } from "./shapes"
        \\once
        \\> more() + more()
        \\5
        \\> import * as shapes from "./shapes"
        \\> shapes.made
        \\3
        \\> new Ring(2)
        \\Ring { r: 2.0 }
        \\> import { none } from "./shapes"
        \\  import { none } from "./shapes"
        \\           ^^^^
        \\Module 'shapes' has no exported member 'none'.
        \\> import { a } from "./nowhere"
        \\  import { a } from "./nowhere"
        \\                    ^^^^^^^^^^^
        \\File 'nowhere.ts' not found.
        \\> more()
        \\4
    );
}

test "one memory, which grows in any statement, is there for the next" {
    try expect(
        \\> const a = new Uint8Array(3000000)
        \\> a[2999999] = 7
        \\7
        \\> const b = new Uint8Array(200000000); b[199999999] = a[2999999] + 1
        \\8
        \\> memory.grow(100000)
        \\-1
        \\> const before = memory.size(); memory.grow(2) == before
        \\true
        \\> memory.size() - before
        \\2
        \\> store<i32>(before << 16, 5); unreachable()
        \\Stopped: unreachable
        \\> load<i32>((memory.size() - 2) << 16) + b[199999999]
        \\13
    );
}
