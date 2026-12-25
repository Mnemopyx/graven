//! What `compile` refuses, and what it notes of the source. That the
//! modules do what they should is tested where they can run
//! (`wamr_test.zig`), and against asc by `zig build castle-asc`.

const std = @import("std");
const castle = @import("root.zig");
const gpa = std.testing.allocator;

fn expectProblems(source: []const u8, expected: []const u8) !void {
    var c = try castle.compile(gpa, source, .{});
    defer c.deinit();
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    for (c.problems) |p| try out.writer.print("{s}: {f}\n", .{ source[p.at.start..p.at.end], p });
    try std.testing.expectEqualStrings(expected, out.written());
    try std.testing.expectEqual(expected.len > 0, c.wasm == null);
}

test "problems are asc's, at the same places" {
    try expectProblems("export function f(a: i32): i32 { return a; }", "");
    try expectProblems("export function f(a: f64): i32 { return a; }",
        \\a: Conversion from type 'f64' to 'i32' requires an explicit cast.
        \\
    );
    try expectProblems("export function f(): i32 { const x = 5; x = 6; return y; }",
        \\6: Cannot assign to 'main/f~x' because it is a constant or a read-only property.
        \\y: Cannot find name 'y'.
        \\
    );
    try expectProblems("function g(a: i32): void {} export function f(a: i32): i32 { if (a) return g(); }",
        \\g(): Expected 1 arguments, but got 0.
        \\g(): Type 'void' is not assignable to type 'i32'.
        \\i32: A function whose declared type is not 'void' must return a value.
        \\
    );
    try expectProblems("export function f(a: i32): i32 { let b: i32; if (a) b = 1; return b; }",
        \\b: Variable 'b' is used before being assigned.
        \\
    );
}

test "a mistake in the syntax is the parser's, and only that is told" {
    try expectProblems("export function f(: i32 { return nothing; }",
        \\(: Identifier expected.
        \\
    );
}

test "what no one calls is not looked at" {
    try expectProblems("function f(): i32 { return nothing; } export const x = 1;", "");
}

test "what is not implemented says so" {
    try expectProblems("export function f(): i32 { let a = 1; const g = (): i32 => a; return g(); }",
        \\a: Variable 'a' is used before being assigned.
        \\a: Not implemented: Closures
        \\
    );
}

test "classes" {
    try expectProblems("class A { x: A; } export function f(): A { return new A(); }",
        \\x: Property 'main/A#x' has no initializer and is not assigned in the constructor before 'this' is used or returned.
        \\
    );
    try expectProblems("abstract class A {} class B extends A { private n: i32 = 1; } export function f(): A { return new A(); }",
        \\A: Cannot create an instance of an abstract class.
        \\
    );
    try expectProblems("class A { next: A | null = null; } export function f(a: A): A { return a.next; }",
        \\a.next: Type 'main/A | null' is not assignable to type 'main/A'.
        \\
    );
}

test "names and types are noted beside the tree" {
    var c = try castle.compile(gpa, "let k: u8 = 3; export function f(a: i32): i32 { return a + k; }", .{});
    defer c.deinit();
    const f = c.files[0].tree.root.data.file.statements[1].data.function;
    const sum = f.body.?.data.block.statements[0].data.@"return".value.?;
    try std.testing.expectEqual(.i32, c.notes.get(sum).?.type);
    const a = c.notes.get(sum.data.binary.left).?;
    try std.testing.expectEqualStrings("a", a.refers.local);
    const k = c.notes.get(sum.data.binary.right).?;
    try std.testing.expectEqual(.u8, k.type);
    try std.testing.expectEqual(c.files[0].tree.root.data.file.statements[0].data.variables.declarations[0].data.variable.name, k.refers.declared);
}

/// Files by path; the first is the source.
const Files = struct {
    all: []const [2][]const u8,

    fn read(context: ?*anyopaque, a: std.mem.Allocator, path: []const u8) std.mem.Allocator.Error!?[]const u8 {
        const f: *const Files = @ptrCast(@alignCast(context.?));
        for (f.all) |file| if (std.mem.eql(u8, file[0], path)) return try a.dupe(u8, file[1]);
        return null;
    }
};

test "a problem says which file it is in" {
    var files: Files = .{ .all = &.{.{ "shapes/area.ts", "export function area(r: f64): f64 { return Math.PI * q; }" }} };
    var c = try castle.compile(gpa,
        \\import { area } from "./shapes/area";
        \\import { none } from "./shapes/none";
        \\export function f(r: f64): f64 { return area(r); }
    , .{ .reader = .{ .context = &files, .read = Files.read } });
    defer c.deinit();
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    for (c.problems) |p| try out.writer.print("{s}: {f}\n", .{ p.file, p });
    try std.testing.expectEqualStrings(
        \\main.ts: File 'shapes/none.ts' not found.
        \\
    , out.written());
}

test "nothing is leaked where memory runs out" {
    const source = "declare function t(x: f64): void; export function f(x: f64): void { t(Math.sin(x) + 2 ** x); }";
    var whole = try castle.compile(gpa, source, .{});
    defer whole.deinit();
    var at: usize = 0;
    while (true) : (at += 1) {
        var failing: std.testing.FailingAllocator = .init(gpa, .{ .fail_index = at });
        // An arena may find room another way.
        var c = castle.compile(failing.allocator(), source, .{}) catch |e| {
            try std.testing.expectEqual(error.OutOfMemory, e);
            continue;
        };
        defer c.deinit();
        try std.testing.expectEqualSlices(u8, whole.wasm.?, c.wasm.?);
        if (!failing.has_induced_failure) break;
    }
}

test "names that stand for something else" {
    const source =
        \\function told(m: string | null, f: string | null, l: u32, c: u32): void { unreachable(); }
        \\export function f(x: i32): i32 { assert(x > SEVEN); return x; }
    ;
    for ([_]struct { []const castle.Use, ?bool }{
        .{ &.{.{ .name = "SEVEN", .what = "7" }}, true },
        .{ &.{ .{ .name = "SEVEN", .what = "7" }, .{ .name = "abort", .what = "main/told" } }, false },
        .{ &.{ .{ .name = "SEVEN", .what = "7" }, .{ .name = "abort", .what = "" } }, false },
        .{ &.{ .{ .name = "SEVEN", .what = "7" }, .{ .name = "abort", .what = "main/other" } }, null },
    }) |case| {
        var c = try castle.compile(gpa, source, .{ .uses = case[0] });
        defer c.deinit();
        const wasm = c.wasm orelse {
            try std.testing.expectEqual(null, case[1]);
            continue;
        };
        try std.testing.expectEqual(case[1], std.mem.indexOf(u8, wasm, "abort") != null);
    }
}

test "optimized, what is only used here is gone" {
    const source =
        \\class Plate { width: f64 = 50; get half(): f64 { return this.width / 2; } }
        \\const plate = new Plate();
        \\export function f(): f64 { let s: f64 = 0; for (let i = 0; i < 9; i++) s += plate.half; return s; }
    ;
    var sizes: [2]usize = undefined;
    for (&sizes, [_]bool{ false, true }) |*size, optimize| {
        var c = try castle.compile(gpa, source, .{ .optimize = optimize });
        defer c.deinit();
        size.* = c.wasm.?.len;
    }
    try std.testing.expect(sizes[1] < sizes[0] * 9 / 10);
}
