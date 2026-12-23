//! What the lexer promises beyond asc's tokens. The tokens themselves are
//! compared with asc's own over its library, tests and compiler sources, and
//! over damaged pieces of them (README.md).

const std = @import("std");
const Lexer = @import("lexer.zig").Lexer;
const Token = @import("token.zig").Token;
const Kind = @import("token.zig").Kind;
const Place = @import("token.zig").Place;
const Problems = @import("diagnostics.zig").Problems;
const Code = @import("diagnostics.zig").Code;
const trivia = @import("trivia.zig");

const gpa = std.testing.allocator;

fn one(source: []const u8, place: Place) Token {
    var lexer: Lexer = .init(source);
    return lexer.next(place, null);
}

fn expectKinds(source: []const u8, place: Place, kinds: []const Kind) !void {
    var lexer: Lexer = .init(source);
    for (kinds) |kind| try std.testing.expectEqual(kind, lexer.next(place, null).kind);
    try std.testing.expectEqual(Kind.end_of_file, lexer.next(place, null).kind);
}

test "the place decides what the characters are" {
    try expectKinds("a>>b", .{}, &.{ .identifier, .@">>", .identifier });
    try expectKinds("a>>b", .{ .type_close = true }, &.{ .identifier, .@">", .@">", .identifier });
    try std.testing.expectEqual(Kind.@"/", one("/a/g", .{}).kind);
    try std.testing.expectEqual(Kind.regexp, one("/a/g", .{ .operand = true }).kind);
    try std.testing.expectEqual(Kind.type, one("type", .{}).kind);
    try std.testing.expectEqual(Kind.identifier, one("type", .{ .words = .prefer_names }).kind);
    try std.testing.expectEqual(Kind.class, one("class", .{ .words = .prefer_names }).kind);
    try std.testing.expectEqual(Kind.identifier, one("class", .{ .words = .names }).kind);
}

test "a copy of the lexer steps back" {
    var lexer: Lexer = .init("a / b");
    _ = lexer.next(.{}, null);
    const before = lexer;
    try std.testing.expectEqual(Kind.@"/", lexer.next(.{}, null).kind);
    lexer = before;
    try std.testing.expectEqual(Kind.regexp, lexer.next(.{ .operand = true }, null).kind);
}

test "a template comes in pieces around its expressions" {
    const source = "`a${ b }c`;";
    var lexer: Lexer = .init(source);
    const head = lexer.next(.{}, null);
    try std.testing.expectEqualStrings("`a${", head.slice(source));
    try std.testing.expect(head.value.text.opens);
    try std.testing.expectEqualStrings("b", lexer.next(.{}, null).slice(source));
    try std.testing.expectEqual(Kind.@"}", lexer.next(.{}, null).kind);
    const tail = lexer.next(.{ .in_template = true }, null);
    try std.testing.expectEqual(Kind.template_piece, tail.kind);
    try std.testing.expectEqualStrings("c`", tail.slice(source));
    try std.testing.expect(!tail.value.text.opens);
    try std.testing.expectEqual(Kind.@";", lexer.next(.{}, null).kind);
}

test "values" {
    try std.testing.expectEqual(255, one("0xf_f", .{}).value.integer);
    try std.testing.expectEqual(std.math.maxInt(u64), one("18446744073709551615", .{}).value.integer);
    try std.testing.expectEqual(1250.0, one("1_0.0_0e2", .{}).value.float + 250.0);
    try std.testing.expectEqual(0.5, one(".5", .{}).value.float);

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    const source =
        \\"\u{1F600} \uD83D\uDE00 \x41\n"
    ;
    try Lexer.cook(source, one(source, .{}).value.text, false, gpa, &out);
    try std.testing.expectEqualStrings("😀 😀 A\n", out.items);
}

test "problems, each once however often the text is read" {
    var problems: Problems = .{ .gpa = gpa };
    defer problems.deinit();
    for (0..2) |_| {
        var lexer: Lexer = .init("1__0 # 'open");
        const number = lexer.next(.{}, &problems);
        try std.testing.expect(number.malformed);
        try std.testing.expectEqual(10, number.value.integer);
        try std.testing.expectEqual(Kind.invalid, lexer.next(.{}, &problems).kind);
        try std.testing.expectEqual(Kind.string, lexer.next(.{}, &problems).kind);
    }
    const codes = [_]Code{
        .multiple_consecutive_numeric_separators_are_not_permitted,
        .invalid_character,
        .unterminated_string_literal,
    };
    try std.testing.expectEqual(codes.len, problems.list.items.len);
    for (codes, problems.list.items) |code, problem| try std.testing.expectEqual(code, problem.code);
}

test "input that more text could finish" {
    try std.testing.expect(one("`abc", .{}).unfinished);
    try std.testing.expect(one("/* abc", .{}).unfinished);
    try std.testing.expect(!one("'abc", .{}).unfinished);
    try std.testing.expect(!one("abc", .{}).unfinished);
}

/// Reads tokens to the end and puts the source together again from them and
/// the trivia between.
fn expectWhole(source: []const u8) !void {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    var lexer: Lexer = .init(source);
    var at: u32 = 0;
    while (true) {
        const token = lexer.next(.{}, null);
        var between: trivia.Iterator = .{ .source = source, .pos = at, .end = token.start };
        while (between.next()) |piece| {
            try std.testing.expect(piece.kind != .other);
            try out.appendSlice(gpa, piece.slice(source));
        }
        try out.appendSlice(gpa, token.slice(source));
        at = token.end;
        if (token.kind == .end_of_file) break;
    }
    try std.testing.expectEqualStrings(source, out.items);
}

test "tokens and trivia hold the whole source" {
    try expectWhole("\u{FEFF}#! run\n  /// <x>\r\n/* a */ let a = 1; // b\n");
    try expectWhole("a \xff\xfe # \u{2028} é 'x\ny /* z");
    try expectWhole("");
    var random: std.Random.DefaultPrng = .init(1);
    var buffer: [64]u8 = undefined;
    for (0..5_000) |_| {
        const text = buffer[0..random.random().uintLessThan(usize, buffer.len)];
        for (text) |*c| {
            const from = "/*\"'`\\$ {}\n\r#!ax0_.e\xe2\x80\xa8\xff";
            c.* = from[random.random().uintLessThan(usize, from.len)];
        }
        try expectWhole(text);
    }
}
