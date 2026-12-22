//! The parser against asc's own parser tests, and what it promises beyond
//! asc: nothing of the source lost, single statements and expressions,
//! statements that go on, statements a line at a time.
//!
//! `testdata/asc`: AssemblyScript 0.28.21's tests/parser (Apache-2.0,
//! NOTICE.md), each with asc's tree and problems as
//! `testdata/asc-trees.mjs` writes them.

const std = @import("std");
const diagnostics = @import("diagnostics.zig");
const dump = @import("dump.zig");
const Kind = @import("token.zig").Kind;
const Lexer = @import("lexer.zig").Lexer;
const Lines = @import("lines.zig").Lines;
const Options = @import("parser.zig").Options;
const Tree = @import("tree.zig").Tree;
const parse = @import("parser.zig").parse;

const gpa = std.testing.allocator;

const asc_tests = [_][]const u8{
    "also-identifier",
    "arrow-functions",
    "asi",
    "call-function-return",
    "calls",
    "class",
    "class-abstract",
    "class-expression",
    "constructor",
    "continue-on-error",
    "decorators",
    "definite-assignment-assertion",
    "do",
    "empty",
    "enum",
    "export-default",
    "export-default-in-namespace",
    "for",
    "forof",
    "function",
    "function-expression",
    "function-type",
    "import",
    "index-declaration",
    "interface",
    "interface-errors",
    "literals",
    "module",
    "namespace",
    "nonNullAssertion",
    "numeric-separators",
    "object-literal",
    "optional-property",
    "optional-typeparameters",
    "parameter-optional",
    "parameter-order",
    "propertyelementaccess",
    "regexp",
    "reserved-keywords",
    "string-binding",
    "trailing-commas",
    "tuple",
    "tuple-errors",
    "type",
    "type-signature",
    "unicode-identifier",
    "union",
    "var",
    "while",
};

test "asc's parser tests give asc's trees and problems" {
    inline for (asc_tests) |name| {
        errdefer std.debug.print("in {s}.ts\n", .{name});
        const source = @embedFile("testdata/asc/" ++ name ++ ".ts");
        var tree = try parse(gpa, source, .{ .tuples = true });
        defer tree.deinit();
        try expectWhole(&tree);

        var out: std.Io.Writer.Allocating = .init(gpa);
        defer out.deinit();
        try dump.write(tree.root, &out.writer);
        const expected = @embedFile("testdata/asc/" ++ name ++ ".ts.tree");
        const nodes = out.written().len;
        try std.testing.expectEqualStrings(expected[0..@min(nodes, expected.len)], out.written());

        // asc finds some problems in another order.
        out.clearRetainingCapacity();
        for (tree.problems) |problem| {
            try out.writer.print("{d} {d} {d} {f}\n", .{ @backingInt(problem.code), problem.start, problem.end, problem });
        }
        try expectSameLines(expected[nodes..], out.written());
    }
}

fn expectSameLines(expected: []const u8, actual: []const u8) !void {
    const a = try sortedLines(expected);
    defer gpa.free(a);
    const b = try sortedLines(actual);
    defer gpa.free(b);
    try std.testing.expectEqualStrings(a, b);
}

fn sortedLines(text: []const u8) ![]u8 {
    var lines: std.ArrayList([]const u8) = .empty;
    defer lines.deinit(gpa);
    var each = std.mem.tokenizeScalar(u8, text, '\n');
    while (each.next()) |line| try lines.append(gpa, line);
    std.mem.sort([]const u8, lines.items, {}, struct {
        fn before(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.before);
    return std.mem.join(gpa, "\n", lines.items);
}

/// The tokens and the trivia between them are the source.
fn expectWhole(tree: *const Tree) !void {
    var back: std.ArrayList(u8) = .empty;
    defer back.deinit(gpa);
    for (0..tree.tokens.len + 1) |i| {
        var before = tree.triviaBefore(i);
        while (before.next()) |piece| try back.appendSlice(gpa, piece.slice(tree.source));
        if (i < tree.tokens.len) try back.appendSlice(gpa, tree.tokens[i].slice(tree.source));
    }
    try std.testing.expectEqualStrings(tree.source, back.items);
}

test "broken code is kept, as nodes of its own" {
    var tree = try parse(gpa, "let a = 1;\nlet = ) 5 /* why */;\nlet b = 2;", .{});
    defer tree.deinit();
    try expectWhole(&tree);
    const statements = tree.root.data.file.statements;
    try std.testing.expectEqual(.variables, std.meta.activeTag(statements[0].data));
    try std.testing.expectEqual(.invalid, std.meta.activeTag(statements[1].data));
    try std.testing.expectEqual(.variables, std.meta.activeTag(statements[statements.len - 1].data));
    try std.testing.expect(tree.problems.len > 0);
}

fn expectOne(what: Options.What, source: []const u8, problems: usize, unfinished: bool) !void {
    errdefer std.debug.print("in {s}\n", .{source});
    var tree = try parse(gpa, source, .{ .what = what });
    defer tree.deinit();
    try expectWhole(&tree);
    try std.testing.expectEqual(unfinished, tree.unfinished);
    try std.testing.expectEqual(problems, tree.problems.len);
}

test "a single statement or expression" {
    try expectOne(.statement, "let x = 1;", 0, false);
    try expectOne(.statement, "let x = 1; let y", 1, false);
    try expectOne(.expression, "a + b * c", 0, false);
    try expectOne(.expression, "a b", 1, false);
    try expectOne(.expression, "a +", 1, true);
}

test "nesting has a limit, short of the stack's" {
    inline for (.{ "(", "[", "{", "-", "if (a) ", "x => ", "a ? ", "f<", "class A { b(): void {" }) |piece| {
        var source: std.ArrayList(u8) = .empty;
        defer source.deinit(gpa);
        for (0..600) |_| try source.appendSlice(gpa, piece);
        var tree = try parse(gpa, source.items, .{});
        defer tree.deinit();
        try expectWhole(&tree);
        try std.testing.expect(tree.problems.len > 0);
    }
}

test "the lexer returns at the end of each line when asked to" {
    var lexer: Lexer = .init("a +\r\n\n/* b\n c */ d // e\nf");
    lexer.lines = true;
    for ([_]Kind{
        .identifier,  .@"+",        .end_of_line,
        .end_of_line, .identifier,  .end_of_line,
        .identifier,  .end_of_file, .end_of_file,
    }) |kind| try std.testing.expectEqual(kind, lexer.next(.{}, null).kind);

    lexer = .init("a /* b\n");
    lexer.lines = true;
    _ = lexer.next(.{}, null);
    try std.testing.expect(lexer.next(.{}, null).unfinished);
}

/// Adds `text` line by line. `marks`, one a line: how many statements were
/// complete at its end, then `+` if one goes on.
fn expectLines(text: []const u8, marks: []const []const u8) !void {
    var lines: Lines = .init(gpa, .{});
    defer lines.deinit();
    var each = std.mem.splitScalar(u8, text, '\n');
    for (marks) |mark| {
        const line = each.next().?;
        errdefer std.debug.print("at {s}\n", .{line});
        try lines.add(line);
        try lines.add("\n");
        var count: u8 = 0;
        const open = while (true) switch (try lines.next()) {
            .statement => |read| {
                var tree = read;
                defer tree.deinit();
                try expectWhole(&tree);
                count += 1;
            },
            .unfinished => break true,
            .nothing => break false,
        };
        var buf: [2]u8 = .{ '0' + count, '+' };
        try std.testing.expectEqualStrings(mark, buf[0..if (open) 2 else 1]);
    }
    try std.testing.expectEqual(null, each.next());
}

test "a statement is complete at the end of a line, or goes on" {
    try expectLines("let a = 1", &.{"1"});
    try expectLines("let a =\n  1 +\n  2;", &.{ "0+", "0+", "1" });
    try expectLines("a; b; c(\n)", &.{ "2+", "1" });
    try expectLines("function f(a: i32): i32 {\n\n  return a;\n}", &.{ "0+", "0+", "0+", "1" });
    try expectLines("function f(): void\n{\n}", &.{ "0+", "0+", "1" });
    try expectLines("class A\n  extends B {\n  c: i32;\n}", &.{ "0+", "0+", "0+", "1" });
    try expectLines("if (a)\n  b();\nc", &.{ "0+", "1", "1" });
    try expectLines("const a: i32\n  = 1", &.{ "0+", "1" });
    try expectLines("`a\n${b\n}c`", &.{ "0+", "0+", "1" });
    try expectLines("/* a\n*/ b", &.{ "0+", "1" });
    try expectLines("a /* b\n*/", &.{ "0+", "1" });
    try expectLines("\n// a\n\na", &.{ "0", "0", "0", "1" });
    // A mistake is told at once.
    try expectLines("let a = )\nb", &.{ "1", "1" });
    try expectLines("}\nb", &.{ "1", "1" });
}

test "lines added together are read together" {
    var lines: Lines = .init(gpa, .{});
    defer lines.deinit();
    try lines.add("if (a) b();\nelse c();\nd\n  .e();\n");
    for (0..2) |_| {
        var tree = (try lines.next()).statement;
        defer tree.deinit();
        try std.testing.expectEqual(0, tree.problems.len);
    }
    try std.testing.expectEqual(.nothing, std.meta.activeTag(try lines.next()));
}

test "at the end of the text an open statement is given as it is" {
    var lines: Lines = .init(gpa, .{});
    defer lines.deinit();
    try lines.add("f(1,");
    try std.testing.expectEqual(.unfinished, std.meta.activeTag(try lines.next()));
    lines.end();
    var tree = (try lines.next()).statement;
    defer tree.deinit();
    try std.testing.expect(tree.unfinished);
    try std.testing.expectEqualStrings("f(1,", tree.source);
}
