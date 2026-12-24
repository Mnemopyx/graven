//! What `compile` refuses, and what it notes of the source. That the
//! modules do what they should is tested where they can run
//! (`wamr_test.zig`), and against asc by `zig build castle-asc`.

const std = @import("std");
const castle = @import("root.zig");
const gpa = std.testing.allocator;

fn expectProblems(source: []const u8, expected: []const u8) !void {
    var c = try castle.compile(gpa, source);
    defer c.deinit();
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    for (c.problems) |p| try out.writer.print("{s}: {f}\n", .{ source[p.start..p.end], p });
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
        \\6: Cannot assign to 'x' because it is a constant or a read-only property.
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
    try expectProblems("export function f(): f64 { return Math.sqrt(2); }",
        \\Math.sqrt: Not implemented: Property access
        \\
    );
    try expectProblems("export class A {}",
        \\A: Not implemented: Classes
        \\
    );
}

test "names and types are noted beside the tree" {
    var c = try castle.compile(gpa, "let k: u8 = 3; export function f(a: i32): i32 { return a + k; }");
    defer c.deinit();
    const f = c.tree.root.data.file.statements[1].data.function;
    const sum = f.body.?.data.block.statements[0].data.@"return".value.?;
    try std.testing.expectEqual(.i32, c.notes.get(sum).?.type);
    const a = c.notes.get(sum.data.binary.left).?;
    try std.testing.expectEqualStrings("a", a.refers.local);
    const k = c.notes.get(sum.data.binary.right).?;
    try std.testing.expectEqual(.u8, k.type);
    try std.testing.expectEqual(c.tree.root.data.file.statements[0].data.variables.declarations[0].data.variable.name, k.refers.declared);
}
