//! What a source says about itself. In the sources here `¦` is the place
//! asked about.

const std = @import("std");
const analysis = @import("analysis.zig");
const Analysis = analysis.Analysis;
const gpa = std.testing.allocator;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;

const At = struct {
    arena: std.heap.ArenaAllocator,
    x: *Analysis,
    at: u32,

    fn of(marked: []const u8) !At {
        return make(marked, false);
    }

    /// As text being written.
    fn writing(marked: []const u8) !At {
        return make(marked, true);
    }

    fn make(marked: []const u8, mend: bool) !At {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        errdefer arena.deinit();
        const a = arena.allocator();
        const at = std.mem.indexOf(u8, marked, "¦").?;
        var source: []const u8 = try std.mem.concat(a, u8, &.{ marked[0..at], marked[at + "¦".len ..] });
        if (mend) source = switch (try analysis.mended(gpa, a, source, @intCast(at))) {
            .text => |t| t,
            else => return error.NoNameHere,
        };
        return .{ .arena = arena, .x = try Analysis.make(gpa, source, .{ .reader = .{ .read = shapes } }), .at = @intCast(at) };
    }

    fn deinit(t: *At) void {
        t.x.deinit();
        t.arena.deinit();
    }
};

fn shapes(_: ?*anyopaque, _: std.mem.Allocator, path: []const u8) !?[]const u8 {
    if (!std.mem.eql(u8, path, "shapes.ts")) return null;
    return "/** Of a rectangle. */\nexport function area(w: f64, h: f64): f64 { return w * h; }\nexport class Box { width: f64 = 0; }\nfunction hidden(): void {}";
}

fn expectHover(marked: []const u8, code: []const u8, text: []const u8) !void {
    var t: At = try .of(marked);
    defer t.deinit();
    const h = try t.x.hover(t.x.file, t.at) orelse return error.Nothing;
    try expectEqualStrings(code, h.code);
    try expectEqualStrings(text, h.text);
}

/// `lines`: those the name is on, its declaration first.
fn expectUses(marked: []const u8, lines: []const usize) !void {
    var t: At = try .of(marked);
    defer t.deinit();
    const u = (try t.x.useAt(t.x.file, t.at)).?;
    const place = u.place orelse return error.NoPlace;
    var all: std.ArrayList(analysis.Use) = .empty;
    try t.x.usesOf(t.arena.allocator(), t.x.file, place, &all);
    var got: [20]usize = undefined;
    const source = t.x.file.tree.?.source;
    for (all.items, got[0..all.items.len]) |one, *line| line.* = std.mem.countScalar(u8, source[0..one.node.range.start], '\n') + 1;
    try std.testing.expectEqualSlices(usize, lines, got[0..all.items.len]);
}

fn expectItems(marked: []const u8, wanted: []const []const u8, not: []const []const u8) !void {
    var t: At = try .writing(marked);
    defer t.deinit();
    const items = try t.x.complete(t.x.file, t.at);
    const has = struct {
        fn has(all: []const analysis.Item, name: []const u8) bool {
            for (all) |i| if (std.mem.eql(u8, i.name, name)) return true;
            return false;
        }
    }.has;
    for (wanted) |name| if (!has(items, name)) {
        std.debug.print("no {s} at {s}\n", .{ name, marked });
        return error.Missing;
    };
    for (not) |name| if (has(items, name)) {
        std.debug.print("{s} at {s}\n", .{ name, marked });
        return error.TooMuch;
    };
}

test "problems, also in what is not used" {
    var x = try Analysis.make(gpa,
        \\export function f(a: f64): i32 { return a; }
        \\function g(): i32 { return nothing; }
        \\class K { m(): i32 { return "a"; } }
    , .{});
    defer x.deinit();
    const all = x.problems();
    try expectEqual(3, all.len);
    try expectEqual(.mistake, x.severity(0));
    try expectEqual(.unused_code, x.severity(1));
    try expectEqual(.unused_code, x.severity(2));
}

test "a mistake in the syntax is told alone, and the rest is still known" {
    var t: At = try .of("export function f(: i32 {}\nfunction g(a: i32): i32 { return ¦a; }\nlet x = nothing;");
    defer t.deinit();
    try expectEqual(1, t.x.problems().len);
    try expectEqualStrings("(parameter) a: i32", (try t.x.hover(t.x.file, t.at)).?.code);
}

test "what is under the pointer" {
    try expectHover("/** Twice `x`. */\nexport function twice(x: i32): i32 { return x * 2; }\nexport const y = ¦twice(2);", "function twice(x: i32): i32", "Twice `x`.");
    try expectHover("// First.\n\n// How many\n// there are.\nlet n: u32 = 5; // so\nexport function f(): u32 { return ¦n; }", "let n: u32", "How many\nthere are.");
    try expectHover("export function f(): f64 { const ¦k = 2.5; return k; }", "const k: f64 = 2.5", "");
    try expectHover("class P { /** Across. */ x: f32 = 0; }\nexport function f(p: P): f32 { return p.¦x; }", "P.x: f32", "Across.");
    try expectHover("export function f(s: string): i32 { return s.¦length; }", "get String.length(): i32", "");
    try expectHover("class B<T> { v!: T }\nexport function f(b: B<u8>): u8 { return b.¦v; }", "B.v: T  // u8", "");
    try expectHover("class P { constructor(public readonly x: i32) {} }\nexport function f(p: P): i32 { return p.¦x; }", "readonly P.x: i32", "");
    try expectHover("enum E { A, B = 5 }\nexport const e = E.¦B;", "E.B = 5", "");
    try expectHover("import { area } from \"./shapes\";\nexport const a = ¦area(1, 2);", "function area(w: f64, h: f64): f64", "Of a rectangle.");
}

test "where names are used" {
    try expectUses("export function f(a: i32): i32 {\n  let b = a;\n  { let b = 2; ¦b++; }\n  return b;\n}", &.{ 3, 3 });
    try expectUses("export function f(a: i32): i32 {\n  let b = a;\n  { let b = 2; b++; }\n  return ¦b;\n}", &.{ 2, 4 });
    try expectUses("class S<T> {\n  v: T[] = [];\n  put(x: ¦T): void {\n    this.v.push(x); }\n}", &.{ 1, 2, 3 });
    try expectUses("class S<T> {\n  v: T[] = [];\n  put(x: T): void {\n    this.¦v.push(x); }\n}", &.{ 2, 4 });
    try expectUses("class A {\n  get w(): i32 { return 1; }\n  set w(x: i32) {}\n}\nexport function f(a: A): void { a.w = 2;\n a.¦w; }", &.{ 2, 3, 5, 6 });
    try expectUses("namespace N { export const c = 1; }\nexport const d = N.¦c;", &.{ 1, 2 });
}

test "what a file has" {
    var x = try Analysis.make(gpa, "export class A { b: i32 = 0; c(): void {} }\nconst d = 1, e = 2;\nenum F { G }", .{});
    defer x.deinit();
    const all = try x.outline(x.file);
    try expectEqual(4, all.len);
    try expectEqual(2, all[0].children.len);
    try expectEqualStrings("c", all[0].children[1].name);
    try expectEqual(.constant, all[2].kind);
    try expectEqualStrings("G", all[3].children[0].name);
}

test "names that could be written" {
    try expectItems("export function f(count: i32): i32 { let total = 1; return ¦; }", &.{ "count", "total", "f", "Math", "Array", "i32", "while" }, &.{"__new"});
    try expectItems("export function f(count: i32): i32 { { let total = 1; } return co¦\n}\nlet g = 1;", &.{ "count", "g" }, &.{"total"});
    try expectItems("export function f(s: string): void {\n  s.¦\n  f(s);\n}", &.{ "length", "indexOf" }, &.{ "count", "constructor", "while" });
    try expectItems("export function f(s: string): void {\n  if (s.¦\n", &.{ "length", "indexOf" }, &.{});
    try expectItems("export function f(s: string): void {\n  for (let i = 0; i < s.¦\n}", &.{"length"}, &.{});
    try expectItems("class P { x: i32 = 0; static make(): P { return new P(); } }\nexport function f(): void { P.¦ }", &.{"make"}, &.{"x"});
    try expectItems("class P<T> { x: i32 = 0; go(): void { this.¦ } }", &.{ "x", "go" }, &.{});
    try expectItems("enum E { A, B }\nexport const e = E.¦", &.{ "A", "B" }, &.{"e"});
    try expectItems("import { ¦ } from \"./shapes\";", &.{ "area", "Box" }, &.{ "hidden", "while" });
    try expectItems("export const m = Math.¦;", &.{ "sqrt", "PI" }, &.{"m"});
    try expectItems("export function f(a: i32[]): i32 { return a.map<i32>((v) => v.¦", &.{}, &.{"map"});
    try std.testing.expectError(error.NoNameHere, At.writing("// so ¦"));
    try std.testing.expectError(error.NoNameHere, At.writing("export const a = \"so ¦\";"));
}

fn expectCall(marked: []const u8, code: []const u8, parameter: []const u8) !void {
    var t: At = try .writing(marked);
    defer t.deinit();
    const k = try t.x.call(t.x.file, t.at) orelse return error.NoCall;
    try expectEqualStrings(code, k.code);
    const r = k.parameters[k.active];
    try expectEqualStrings(parameter, k.code[r.start..r.end]);
}

test "what a call takes" {
    const g = "function g(a: i32, b: f64 = 1): void {}\n";
    try expectCall(g ++ "g(¦);", "function g(a: i32, b: f64 = 1): void", "a: i32");
    try expectCall(g ++ "export function f(): void { g(g(1, 2), ¦\n}", "function g(a: i32, b: f64 = 1): void", "b: f64 = 1");
    try expectCall("class P { constructor(public x: i32, y: i32) {} }\nexport const p = new P(1, ¦", "P.constructor(public x: i32, y: i32)", "y: i32");
    try expectCall("export function f(s: string): i32 { return s.indexOf(¦", "String.indexOf(search: String, start: i32 = 0): i32", "search: String");
}
