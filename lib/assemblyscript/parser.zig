//! The parser: asc's, function for function, over the pull lexer.
//!
//! A `parse…` function returns null when it could not make its node; what is
//! wrong has been reported by then. Which problems are reported, and where
//! reading goes on after one, is asc's. `// at` and `// before` say where
//! the reader stands when a function starts, as in asc.
//!
//! Every token accepted is kept, in order; stepping back drops those read
//! since. So the tokens hold the source also where no node could be made,
//! and an `invalid` node stands there.
//!
//! Derived from AssemblyScript 0.28.21 (src/parser.ts), Apache-2.0: see
//! LICENSE-asc.txt and NOTICE.md.

const std = @import("std");
const ast = @import("ast.zig");
const diagnostics = @import("diagnostics.zig");
const token_zig = @import("token.zig");
const Lexer = @import("lexer.zig").Lexer;
const Tree = @import("tree.zig").Tree;

const Code = diagnostics.Code;
const Flags = ast.Flags;
const Kind = token_zig.Kind;
const Node = ast.Node;
const Place = token_zig.Place;
const Range = ast.Range;
const Token = token_zig.Token;

const Error = std.mem.Allocator.Error;
const Nodes = std.ArrayList(*Node);

pub const Options = struct {
    what: What = .file,
    /// Tuple types, `[a, b]`: asc reads them only with its multi-value
    /// feature on.
    tuples: bool = false,

    pub const What = enum {
        /// Statements to the end.
        file,
        /// One statement, as at the top of a file.
        statement,
        /// One expression.
        expression,
    };
};

/// Reads `source`, which the tree goes on using. Only memory can fail: what
/// is wrong with the source is in the tree.
pub fn parse(gpa: std.mem.Allocator, source: []const u8, options: Options) Error!Tree {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    var p: Parser = .{
        .arena = arena.allocator(),
        .lexer = .init(source),
        .problems = .{ .gpa = arena.allocator() },
        .options = options,
    };
    const root = switch (options.what) {
        .file => try p.parseFile(),
        .statement => (try p.parseTopLevelStatement(null)) orelse try p.leftOver(),
        .expression => (try p.parseExpression(.comma)) orelse try p.leftOver(),
    };
    // What follows a single statement or expression does not belong.
    if (p.peek(.{}).kind != .end_of_file) {
        try p.report(.unexpected_token, p.nextRange(), "");
        while (p.peek(.{}).kind != .end_of_file) _ = try p.next(.{});
    }
    _ = try p.next(.{});
    if (p.problems.failed) return error.OutOfMemory;
    return .{
        .source = source,
        .root = root,
        .tokens = p.tokens.items,
        .problems = p.problems.list.items,
        .unfinished = p.unfinished,
        .arena = arena,
    };
}

/// The first statement of a text, for reading text as it comes (`Lines`).
pub const First = struct {
    /// Its source is the statement with what is before it, and what is after
    /// it to the end of the line if that is only trivia. Null: only trivia.
    tree: ?Tree,
    /// More text is needed: the source ends within the statement, or within
    /// a comment.
    unfinished: bool,
};

/// The tree keeps a copy of the text.
pub fn parseFirst(gpa: std.mem.Allocator, text: []const u8, options: Options) Error!First {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    const source = try arena.allocator().dupe(u8, text);
    var p: Parser = .{
        .arena = arena.allocator(),
        .lexer = .init(source),
        .problems = .{ .gpa = arena.allocator() },
        .options = options,
    };
    if (p.peek(.{}).kind == .end_of_file and !p.ahead.?.flawed) {
        arena.deinit();
        return .{ .tree = null, .unfinished = false };
    }
    const root = (try p.parseTopLevelStatement(null)) orelse invalid: {
        try p.skipStatement();
        if (p.tokens.items.len == 0) _ = try p.next(.{});
        break :invalid try p.madeNothing();
    };

    var rest = p.lexer;
    rest.lines = true;
    const following = rest.next(.{}, null);
    const end = switch (following.kind) {
        .end_of_line, .end_of_file => following.end,
        else => p.pos(),
    };
    if (following.kind == .end_of_file and following.unfinished) {
        const first = p.problems.list.items.len == 0;
        _ = try p.next(.{});
        if (first) p.unfinished = true;
    }
    if (p.problems.failed) return error.OutOfMemory;
    return .{ .unfinished = p.unfinished, .tree = .{
        .source = source[0..end],
        .root = root,
        .tokens = p.tokens.items,
        .problems = p.problems.list.items,
        .unfinished = p.unfinished,
        .arena = arena,
    } };
}

/// From the loosest to the tightest.
const Precedence = enum(u8) {
    none,
    comma,
    spread,
    yield,
    assignment,
    conditional,
    logical_or,
    logical_and,
    bitwise_or,
    bitwise_xor,
    bitwise_and,
    equality,
    relational,
    shift,
    additive,
    multiplicative,
    exponentiated,
    unary_prefix,
    unary_postfix,
    call,
    member_access,
    grouping,

    const after_comma: Precedence = .spread;

    fn tighter(precedence: Precedence) Precedence {
        return @fromBackingInt(@intCast(@backingInt(precedence) + 1));
    }

    fn atLeast(a: Precedence, b: Precedence) bool {
        return @backingInt(a) >= @backingInt(b);
    }

    /// Of a token that does not start an expression.
    fn of(kind: Kind) Precedence {
        return switch (kind) {
            .@"," => .comma,
            .@"=", .@"+=", .@"-=", .@"**=", .@"*=", .@"/=", .@"%=", .@"<<=", .@">>=", .@">>>=", .@"&=", .@"^=", .@"|=" => .assignment,
            .@"?" => .conditional,
            .@"||" => .logical_or,
            .@"&&" => .logical_and,
            .@"|" => .bitwise_or,
            .@"^" => .bitwise_xor,
            .@"&" => .bitwise_and,
            .@"==", .@"!=", .@"===", .@"!==" => .equality,
            .as, .in, .instanceof, .@"<", .@">", .@"<=", .@">=" => .relational,
            .@"<<", .@">>", .@">>>" => .shift,
            .@"+", .@"-" => .additive,
            .@"*", .@"/", .@"%" => .multiplicative,
            .@"**" => .exponentiated,
            .@"++", .@"--" => .unary_postfix,
            .@".", .@"[", .@"!" => .member_access,
            else => .none,
        };
    }
};

const Parser = struct {
    arena: std.mem.Allocator,
    lexer: Lexer,
    problems: diagnostics.Problems,
    options: Options,
    /// Every token accepted.
    tokens: std.ArrayList(Token) = .empty,
    /// The last token accepted.
    token: Token = .{ .kind = .invalid, .start = 0, .end = 0 },
    ahead: ?Ahead = null,
    unfinished: bool = false,
    depth: u32 = 0,

    /// Whether the last `tryParseFunctionType` that made no type had found
    /// a function type all the same (and so reported what is wrong).
    was_function_type: bool = false,
    /// The type of the `this` parameter `parseParameters` read last.
    this_type: ?*Node = null,

    /// How deep statements, expressions and types may nest: asc has the
    /// JavaScript stack's limit, this keeps clear of a thread's.
    const depth_limit = 500;

    // Tokens

    /// The next token as seen from here, not accepted.
    const Ahead = struct {
        pos: u32,
        place: Place,
        token: Token,
        after: Lexer,
        /// Something is wrong with it or before it: accepting it reads it
        /// again to report that.
        flawed: bool,
    };

    /// The next token, not accepted. Invalid characters are passed over
    /// (and kept and reported once it is accepted).
    fn peek(p: *Parser, place: Place) Token {
        if (p.ahead) |ahead| {
            if (ahead.pos == p.lexer.pos and std.meta.eql(ahead.place, place)) return ahead.token;
        }
        var after = p.lexer;
        var flawed = false;
        var on_new_line = false;
        while (true) {
            var token = after.next(place, null);
            on_new_line = on_new_line or token.on_new_line;
            if (token.malformed or token.unfinished) flawed = true;
            if (token.kind == .invalid) {
                // asc breaks lines at these, though they are invalid here.
                const text = p.lexer.source[token.start..token.end];
                if (std.mem.eql(u8, text, "\u{2028}") or std.mem.eql(u8, text, "\u{2029}")) on_new_line = true;
                continue;
            }
            token.on_new_line = on_new_line;
            p.ahead = .{ .pos = p.lexer.pos, .place = place, .token = token, .after = after, .flawed = flawed };
            return token;
        }
    }

    /// Accepts the next token.
    fn next(p: *Parser, place: Place) Error!Token {
        const token = p.peek(place);
        const ahead = p.ahead.?;
        if (ahead.flawed) {
            const first = p.problems.list.items.len == 0;
            while (true) {
                const read = p.lexer.next(place, &p.problems);
                if (read.unfinished and first) p.unfinished = true;
                if (read.kind != .invalid) break;
                try p.tokens.append(p.arena, read);
            }
        }
        p.lexer = ahead.after;
        p.token = token;
        if (token.kind != .end_of_file) try p.tokens.append(p.arena, token);
        return token;
    }

    /// Accepts the next token if it is a `kind`.
    fn skip(p: *Parser, kind: Kind) Error!bool {
        return p.skipIn(kind, .{ .type_close = kind == .@">" });
    }

    fn skipIn(p: *Parser, kind: Kind, place: Place) Error!bool {
        if (p.peek(place).kind != kind) return false;
        _ = try p.next(place);
        return true;
    }

    fn skipName(p: *Parser) Error!bool {
        return p.skipIn(.identifier, .{ .words = .prefer_names });
    }

    fn skipAnyWord(p: *Parser) Error!bool {
        return p.skipIn(.identifier, .{ .words = .names });
    }

    /// Accepts the next token whatever it is, for a caller that reports it
    /// if it is not what it wants. A literal or name that is not stays to be
    /// read next: asc has only looked at its start by then.
    fn nextOr(p: *Parser, wanted: []const Kind) Error!Token {
        const token = try p.next(.{});
        if (std.mem.indexOfScalar(Kind, wanted, token.kind) != null) return token;
        switch (token.kind) {
            .identifier, .string, .integer, .float, .template => {
                _ = p.tokens.pop();
                p.lexer.pos = token.start;
                p.token.end = token.start;
            },
            else => {},
        }
        return token;
    }

    /// Whether a line break comes before the next token.
    fn onNewLine(p: *Parser) bool {
        return p.peek(.{}).on_new_line;
    }

    const Mark = struct { lexer: Lexer, token: Token, tokens: usize };

    fn mark(p: *const Parser) Mark {
        return .{ .lexer = p.lexer, .token = p.token, .tokens = p.tokens.items.len };
    }

    /// Steps back to a mark.
    fn reset(p: *Parser, to: Mark) void {
        p.lexer = to.lexer;
        p.token = to.token;
        p.tokens.shrinkRetainingCapacity(to.tokens);
    }

    // Ranges

    /// The end of the last token.
    fn pos(p: *const Parser) u32 {
        return p.lexer.pos;
    }

    /// The last token.
    fn last(p: *const Parser) Range {
        return .{ .start = p.token.start, .end = p.lexer.pos };
    }

    /// From `start` to the end of the last token.
    fn since(p: *const Parser, start: u32) Range {
        return .{ .start = start, .end = p.lexer.pos };
    }

    /// Right after the last token.
    fn here(p: *const Parser) Range {
        return at(p.lexer.pos);
    }

    fn at(position: u32) Range {
        return .{ .start = position, .end = position };
    }

    /// Right before the next token.
    fn nextRange(p: *Parser) Range {
        return at(p.peek(.{}).start);
    }

    // Problems

    /// Reports something reading goes on after.
    fn report(p: *Parser, code: Code, range: Range, arg: []const u8) Error!void {
        p.problems.add(.{ .code = code, .start = range.start, .end = range.end, .arg = arg });
    }

    /// Reports something the function at hand cannot go on after:
    /// `return p.fail(…)`. When it is the first problem and the source ends
    /// here, more text could have continued it.
    fn fail(p: *Parser, code: Code, range: Range, arg: []const u8) Error!?*Node {
        if (p.problems.list.items.len == 0 and p.peek(.{}).kind == .end_of_file) p.unfinished = true;
        try p.report(code, range, arg);
        return null;
    }

    /// `fail` where the last token accepted is what does not belong: more
    /// text would not help, unless that is the end.
    fn failAtLast(p: *Parser, code: Code, arg: []const u8) Error!?*Node {
        if (p.token.kind == .end_of_file) return p.fail(code, p.last(), arg);
        try p.report(code, p.last(), arg);
        return null;
    }

    /// Reports something missing after the last token. Like `fail`, but the
    /// function at hand goes on.
    fn reportMissing(p: *Parser, code: Code, range: Range, arg: []const u8) Error!void {
        _ = try p.fail(code, range, arg);
    }

    fn failExpected(p: *Parser, what: []const u8) Error!?*Node {
        return p.fail(.expected, p.last(), what);
    }

    // Nodes

    fn node(p: *Parser, range: Range, data: Node.Data) Error!*Node {
        const made = try p.arena.create(Node);
        made.* = .{ .range = range, .data = data };
        return made;
    }

    fn slice(p: *const Parser, range: Range) []const u8 {
        return p.lexer.source[range.start..range.end];
    }

    /// The name just accepted.
    fn name(p: *Parser) Error!*Node {
        return p.node(p.last(), .{ .identifier = .{ .text = p.slice(p.last()) } });
    }

    fn fixedName(p: *Parser, range: Range, text: []const u8) Error!*Node {
        return p.node(range, .{ .identifier = .{ .text = text } });
    }

    /// The string or template piece just accepted, its escapes read.
    fn cooked(p: *Parser, tagged: bool) Error![]const u8 {
        const text = p.token.value.text;
        if (!text.escapes) return p.lexer.source[text.start..text.end];
        var out: std.ArrayList(u8) = .empty;
        try Lexer.cook(p.lexer.source, text, tagged, p.arena, &out);
        return out.items;
    }

    fn string(p: *Parser) Error!*Node {
        return p.node(p.last(), .{ .string = try p.cooked(false) });
    }

    /// The type a keyword or literal names, at the last token.
    fn keywordType(p: *Parser, text: []const u8, range: Range) Error!*Node {
        return p.namedType(range, try p.fixedName(p.last(), text), &.{}, false);
    }

    fn namedType(p: *Parser, range: Range, identifier: *Node, arguments: []const *Node, nullable: bool) Error!*Node {
        const path = try p.arena.dupe(*Node, &.{identifier});
        return p.node(range, .{ .named_type = .{ .name = path, .arguments = arguments, .nullable = nullable } });
    }

    fn omittedType(p: *Parser, range: Range) Error!*Node {
        return p.node(range, .omitted_type);
    }

    /// The tokens from `from` on, which made nothing, as a node of a list.
    fn keepInvalid(p: *Parser, from: usize, list: *Nodes) Error!void {
        if (from >= p.tokens.items.len) return;
        const start = p.tokens.items[from].start;
        try list.append(p.arena, try p.node(p.since(start), .invalid));
    }

    /// The whole source as one, where a single statement or expression was
    /// asked for and could not be made.
    fn leftOver(p: *Parser) Error!*Node {
        while (p.peek(.{}).kind != .end_of_file) _ = try p.next(.{});
        return p.madeNothing();
    }

    /// All tokens read so far as one invalid node.
    fn madeNothing(p: *Parser) Error!*Node {
        const tokens = p.tokens.items;
        const start = if (tokens.len > 0) tokens[0].start else 0;
        return p.node(p.since(start), .invalid);
    }

    fn enter(p: *Parser) Error!bool {
        if (p.depth >= depth_limit) {
            _ = try p.fail(.not_implemented, p.nextRange(), "Nesting this deep");
            return false;
        }
        p.depth += 1;
        return true;
    }

    fn leave(p: *Parser) void {
        p.depth -= 1;
    }

    // Files and top-level statements

    fn parseFile(p: *Parser) Error!*Node {
        var statements: Nodes = .empty;
        while (!try p.skip(.end_of_file)) {
            const from = p.tokens.items.len;
            if (try p.parseTopLevelStatement(null)) |statement| {
                try statements.append(p.arena, statement);
            } else {
                try p.skipStatement();
                try p.keepInvalid(from, &statements);
            }
        }
        const all: Range = .{ .start = 0, .end = @intCast(p.lexer.source.len) };
        return p.node(all, .{ .file = .{ .statements = statements.items } });
    }

    /// `namespace`: the flags of the namespace it is in.
    fn parseTopLevelStatement(p: *Parser, namespace: ?Flags) Error!?*Node {
        const context_is_ambient = if (namespace) |outer| outer.ambient else false;
        var flags: Flags = .{ .ambient = context_is_ambient };
        var start: ?u32 = null;

        var decorators: Nodes = .empty;
        while (try p.skip(.@"@")) {
            if (start == null) start = p.token.start;
            const decorator = (try p.parseDecorator()) orelse {
                try p.skipStatement();
                continue;
            };
            try decorators.append(p.arena, decorator);
        }

        var export_range: ?Range = null;
        var default_range: ?Range = null;
        if (try p.skip(.@"export")) {
            if (start == null) start = p.token.start;
            flags.@"export" = true;
            export_range = p.last();
            if (try p.skip(.default)) default_range = p.last();
        }

        var declare_range: ?Range = null;
        if (try p.skip(.declare)) {
            if (context_is_ambient) {
                try p.report(.a_declare_modifier_cannot_be_used_in_an_already_ambient_context, p.last(), "");
            } else {
                if (start == null) start = p.token.start;
                declare_range = p.since(start.?);
                flags.declare = true;
                flags.ambient = true;
            }
        }

        const first = p.peek(.{});
        const from = start orelse first.start;
        var statement: ?*Node = null;
        // Whether the statement takes the decorators.
        var decorated = false;
        read: switch (first.kind) {
            .@"const" => {
                _ = try p.next(.{});
                flags.@"const" = true;
                decorated = true;
                statement = if (try p.skip(.@"enum"))
                    try p.parseEnum(flags, decorators.items, from)
                else
                    try p.parseVariable(flags, decorators.items, from, false);
            },
            .let, .@"var" => {
                _ = try p.next(.{});
                if (first.kind == .let) flags.let = true;
                decorated = true;
                statement = try p.parseVariable(flags, decorators.items, from, false);
            },
            .@"enum" => {
                _ = try p.next(.{});
                decorated = true;
                statement = try p.parseEnum(flags, decorators.items, from);
            },
            .function => {
                _ = try p.next(.{});
                decorated = true;
                statement = try p.parseFunction(flags, decorators.items, from);
            },
            .abstract, .class, .interface => {
                if (first.kind == .abstract) {
                    const before = p.mark();
                    _ = try p.next(.{});
                    const abstract = p.last();
                    const following = p.peek(.{});
                    if (following.on_new_line or following.kind != .class) {
                        if (!following.on_new_line and following.kind == .interface) {
                            try p.report(.abstract_modifier_can_only_appear_on_a_class_method_or_property_declaration, abstract, "");
                        }
                        p.reset(before);
                        statement = try p.parseStatement(true);
                        break :read;
                    }
                    flags.abstract = true;
                }
                _ = try p.next(.{});
                decorated = true;
                statement = try p.parseClassOrInterface(flags, decorators.items, from);
            },
            // These are names too.
            .namespace, .type => {
                const before = p.mark();
                _ = try p.next(.{});
                if (p.peek(.{ .words = .prefer_names }).kind == .identifier) {
                    decorated = true;
                    statement = if (first.kind == .namespace)
                        try p.parseNamespace(flags, decorators.items, from)
                    else
                        try p.parseTypeDeclaration(flags, decorators.items, from);
                } else {
                    p.reset(before);
                    statement = try p.parseStatement(true);
                }
            },
            .module => {
                const before = p.mark();
                _ = try p.next(.{});
                const following = p.peek(.{});
                if (following.kind == .string and !following.on_new_line) {
                    statement = try p.parseModuleDeclaration(flags);
                } else {
                    p.reset(before);
                    statement = try p.parseStatement(true);
                }
            },
            .import => {
                _ = try p.next(.{});
                flags.import = true;
                statement = if (flags.@"export") try p.parseExportImport(from) else try p.parseImport();
            },
            else => if (flags.@"export") {
                if (default_range != null and try p.skipName()) {
                    if (declare_range) |range| try p.report(.an_export_assignment_cannot_have_modifiers, range, "");
                    statement = try p.parseExportDefaultAlias(from, default_range.?);
                    default_range = null;
                } else {
                    statement = try p.parseExport(from, flags.declare);
                }
            } else {
                if (declare_range) |range| try p.report(.modifier_cannot_be_used_here, range, "declare");
                if (namespace != null) {
                    _ = try p.fail(.namespace_can_only_have_declarations, at(from), "");
                } else {
                    statement = try p.parseStatement(true);
                }
            },
        }

        if (!decorated) for (decorators.items) |decorator| {
            try p.report(.decorators_are_not_valid_here, decorator.range, "");
        };

        if (default_range) |range| if (statement) |declaration| switch (declaration.data) {
            .@"enum", .function, .class, .interface, .namespace => {
                return try p.node(p.since(from), .{ .export_default = .{ .declaration = declaration } });
            },
            else => try p.report(.modifier_cannot_be_used_here, range, "default"),
        };
        return statement;
    }

    // Types

    /// `a.b.c`
    fn parseTypeName(p: *Parser) Error!?[]const *Node {
        // at: Identifier ('.' Identifier)*
        var path: Nodes = .empty;
        try path.append(p.arena, try p.name());
        while (try p.skip(.@".")) {
            if (!try p.skip(.identifier)) {
                _ = try p.fail(.identifier_expected, p.here(), "");
                return null;
            }
            try path.append(p.arena, try p.name());
        }
        return path.items;
    }

    const TypeOptions = struct {
        parenthesized: bool = true,
        /// Trying whether it is a type: say nothing if not.
        quiet: bool = false,
    };

    fn failType(p: *Parser, options: TypeOptions, code: Code, range: Range, arg: []const u8) Error!?*Node {
        return if (options.quiet) null else p.fail(code, range, arg);
    }

    fn parseType(p: *Parser, options: TypeOptions) Error!?*Node {
        // before: Type
        if (!try p.enter()) return null;
        defer p.leave();

        const token = try p.nextOr(&.{ .identifier, .string });
        const start = token.start;
        var made: *Node = undefined;
        switch (token.kind) {
            .@"(" => {
                // '(' FunctionType ')'
                const inner_parenthesis = try p.skip(.@"(");
                if (try p.tryParseFunctionType()) |function| {
                    if (inner_parenthesis and !try p.skip(.@")")) {
                        return p.failType(options, .expected, p.last(), ")");
                    }
                    made = function;
                } else if (inner_parenthesis or p.was_function_type) {
                    return p.failType(options, .unexpected_token, p.last(), "");
                } else if (options.parenthesized) {
                    // '(' Type ')'
                    made = (try p.parseType(.{ .parenthesized = false, .quiet = options.quiet })) orelse return null;
                    if (!try p.skip(.@")")) return p.failType(options, .expected, p.here(), ")");
                    made.range = p.since(start);
                } else {
                    return p.failType(options, .unexpected_token, p.last(), "");
                }
            },
            .readonly => {
                made = (try p.parseType(options)) orelse return null;
                made.range.start = start;
            },
            .@"[" => {
                if (!p.options.tuples) return p.failType(options, .type_expected, p.last(), "");
                made = (try p.parseTupleType(options, start)) orelse return null;
            },
            .void => made = try p.keywordType("void", p.last()),
            .this => made = try p.keywordType("this", p.last()),
            .true, .false => made = try p.keywordType("bool", p.last()),
            .null => made = try p.keywordType("null", p.last()),
            .string => made = try p.keywordType("string", p.last()),
            .identifier => {
                const path = (try p.parseTypeName()) orelse return null;
                var arguments: Nodes = .empty;
                if (!p.onNewLine() and try p.skip(.@"<")) {
                    while (true) {
                        const argument = (try p.parseType(.{ .quiet = options.quiet })) orelse return null;
                        try arguments.append(p.arena, argument);
                        if (!try p.skip(.@",")) break;
                    }
                    if (!try p.skip(.@">")) return p.failType(options, .expected, p.here(), ">");
                }
                made = try p.node(p.since(start), .{ .named_type = .{ .name = path, .arguments = arguments.items } });
            },
            else => return if (options.quiet) null else p.failAtLast(.type_expected, ""),
        }

        // ('|' Type)*, one of them `null`
        while (try p.skip(.@"|")) {
            const other = (try p.parseType(.{})) orelse return null;
            if (isNullType(other)) {
                setNullable(made);
                made.range.end = other.range.end;
            } else if (isNullType(made)) {
                other.range.start = made.range.start;
                setNullable(other);
                made = other;
            } else {
                return p.failType(options, .not_implemented, other.range, "union types");
            }
        }

        // ('[' ']')*
        while (!p.onNewLine() and try p.skip(.@"[")) {
            const bracket = p.token.start;
            if (!try p.skip(.@"]")) return p.failType(options, .expected, p.last(), "]");
            const array = try p.fixedName(p.since(bracket), "Array");
            var nullable = false;
            if (try p.skip(.@"|")) {
                if (!try p.skip(.null)) return p.failType(options, .not_implemented, p.last(), "union types");
                nullable = true;
            }
            const element = try p.arena.dupe(*Node, &.{made});
            made = try p.namedType(p.since(start), array, element, nullable);
            if (nullable) break;
        }
        return made;
    }

    fn parseTupleType(p: *Parser, options: TypeOptions, start: u32) Error!?*Node {
        // at '[': ((Identifier ':')? Type (',' (Identifier ':')? Type)*)? ']'
        var elements: Nodes = .empty;
        var names: std.ArrayList(?*Node) = .empty;
        var named = false;
        if (!try p.skip(.@"]")) {
            while (true) {
                var element_name: ?*Node = null;
                const before = p.mark();
                if (try p.skip(.identifier)) {
                    const word = try p.name();
                    if (try p.skip(.@":")) {
                        element_name = word;
                        named = true;
                    } else p.reset(before);
                }
                const element = (try p.parseType(.{ .quiet = options.quiet })) orelse return null;
                try elements.append(p.arena, element);
                try names.append(p.arena, element_name);
                if (!try p.skip(.@",")) break;
            }
            if (!try p.skip(.@"]")) return p.failType(options, .expected, p.here(), "]");
        }
        return try p.node(p.since(start), .{ .tuple_type = .{
            .elements = elements.items,
            .names = if (named) names.items else null,
        } });
    }

    fn isNullType(made: *const Node) bool {
        return switch (made.data) {
            .named_type => |named| std.mem.eql(u8, named.name[0].data.identifier.text, "null"),
            else => false,
        };
    }

    fn setNullable(made: *Node) void {
        switch (made.data) {
            .named_type => |*named| named.nullable = true,
            .function_type => |*function| function.nullable = true,
            .tuple_type => |*tuple| tuple.nullable = true,
            else => unreachable, // no other node is a type written out
        }
    }

    /// A function type if there is one, else null: then either nothing was
    /// read, or it is certain to be one and what is wrong was reported
    /// (`was_function_type`).
    fn tryParseFunctionType(p: *Parser) Error!?*Node {
        // at '(': ('...'? Identifier '?'? ':' Type (',' …)*)? ')' '=>' Type
        const before = p.mark();
        const start = p.token.start;
        var parameters: Nodes = .empty;
        var this_type: ?*Node = null;
        var certain = false;
        // On '(' Identifier ')' it is not known yet whether this is a type in
        // parentheses, so the missing type is reported once it is.
        var untyped: ?*Node = null;
        var untyped_kind: Node.ParameterKind = .default;

        if (try p.skip(.@")")) {
            certain = true;
        } else {
            while (true) {
                var from: ?u32 = null;
                var kind: Node.ParameterKind = .default;
                if (try p.skip(.@"...")) {
                    from = p.token.start;
                    certain = true;
                    kind = .rest;
                }
                if (try p.skip(.this)) {
                    if (!try p.skip(.@":")) {
                        p.reset(before);
                        p.was_function_type = false;
                        return null;
                    }
                    certain = true;
                    const made = (try p.parseType(.{ .parenthesized = false })) orelse return null;
                    if (made.data != .named_type) {
                        p.was_function_type = true;
                        return p.fail(.identifier_expected, made.range, "");
                    }
                    this_type = made;
                } else if (try p.skipName()) {
                    if (from == null) from = p.token.start;
                    const word = try p.name();
                    if (try p.skip(.@"?")) {
                        certain = true;
                        if (kind == .rest) {
                            try p.report(.a_rest_parameter_cannot_be_optional, p.last(), "");
                        } else {
                            kind = .optional;
                        }
                    }
                    if (try p.skip(.@":")) {
                        certain = true;
                        const made = (try p.parseType(.{})) orelse {
                            p.was_function_type = true;
                            return null;
                        };
                        try parameters.append(p.arena, try p.node(p.since(from.?), .{
                            .parameter = .{ .kind = kind, .name = word, .type = made, .initializer = null },
                        }));
                    } else {
                        if (p.peek(.{}).kind == .@",") certain = true;
                        if (certain) {
                            const none = try p.omittedType(p.here());
                            try parameters.append(p.arena, try p.node(p.since(from.?), .{
                                .parameter = .{ .kind = kind, .name = word, .type = none, .initializer = null },
                            }));
                            try p.report(.type_expected, none.range, "");
                        } else if (parameters.items.len == 0) {
                            untyped = word;
                            untyped_kind = kind;
                        }
                    }
                } else {
                    if (certain) {
                        if (p.peek(.{}).kind == .@")") break; // a trailing comma
                        _ = try p.fail(.identifier_expected, p.last(), "");
                    } else p.reset(before);
                    p.was_function_type = certain;
                    return null;
                }
                if (!try p.skip(.@",")) break;
            }
            if (!try p.skip(.@")")) {
                if (certain) {
                    _ = try p.failExpected(")");
                } else p.reset(before);
                p.was_function_type = certain;
                return null;
            }
        }

        if (!try p.skip(.@"=>")) {
            if (certain) {
                _ = try p.failExpected("=>");
            } else p.reset(before);
            p.was_function_type = certain;
            return null;
        }
        if (!certain) if (untyped) |word| {
            const none = try p.omittedType(word.range.atEnd());
            try parameters.append(p.arena, try p.node(word.range, .{
                .parameter = .{ .kind = untyped_kind, .name = word, .type = none, .initializer = null },
            }));
            try p.report(.type_expected, none.range, "");
        };
        const returns = (try p.parseType(.{})) orelse {
            p.was_function_type = true;
            return null;
        };
        p.was_function_type = true;
        return try p.node(p.since(start), .{ .function_type = .{
            .parameters = parameters.items,
            .returns = returns,
            .this = this_type,
        } });
    }

    // Declarations

    fn parseDecorator(p: *Parser) Error!?*Node {
        // at '@': Identifier ('.' Identifier)* ('(' Arguments)?
        const start = p.token.start;
        if (!try p.skipName()) return p.fail(.identifier_expected, p.last(), "");
        var expression = try p.fixedName(p.since(start), p.slice(p.last()));
        while (try p.skip(.@".")) {
            if (!try p.skipName()) return p.fail(.identifier_expected, p.last(), "");
            const property = try p.name();
            expression = try p.node(p.since(start), .{ .property_access = .{ .expression = expression, .property = property } });
        }
        var arguments: ?[]const *Node = null;
        if (try p.skip(.@"(")) arguments = (try p.parseArguments()) orelse return null;
        return try p.node(p.since(start), .{ .decorator = .{ .name = expression, .arguments = arguments } });
    }

    fn parseVariable(p: *Parser, flags: Flags, decorators: []const *Node, start: u32, in_for: bool) Error!?*Node {
        // at ('const' | 'let' | 'var'): VariableDeclaration (',' VariableDeclaration)* ';'?
        var declarations: Nodes = .empty;
        while (true) {
            const declaration = (try p.parseVariableDeclaration(flags, in_for)) orelse return null;
            try declarations.append(p.arena, declaration);
            if (!try p.skip(.@",")) break;
        }
        const made = try p.node(p.since(start), .{ .variables = .{
            .decorators = decorators,
            .declarations = declarations.items,
        } });
        if (in_for) _ = try p.skip(.@";") else try p.parseSemicolon();
        return made;
    }

    fn parseVariableDeclaration(p: *Parser, parent_flags: Flags, in_for: bool) Error!?*Node {
        // before: Identifier (':' Type)? ('=' Expression)?
        if (!try p.skipName()) return p.fail(.identifier_expected, p.last(), "");
        const identifier = try p.name();
        // Keywords a name may be, but not a variable's.
        for ([_][]const u8{ "delete", "for", "instanceof", "null", "void" }) |word| {
            if (std.mem.eql(u8, identifier.data.identifier.text, word)) try p.report(.identifier_expected, identifier.range, "");
        }
        var flags = parent_flags;
        if (try p.skipBang()) flags.definitely_assigned = true;

        var type_node: ?*Node = null;
        if (try p.skip(.@":")) type_node = try p.parseType(.{});

        var initializer: ?*Node = null;
        if (try p.skip(.@"=")) {
            if (flags.ambient) try p.report(.initializers_are_not_allowed_in_ambient_contexts, p.last(), "");
            initializer = (try p.parseExpression(.after_comma)) orelse return null;
            if (flags.definitely_assigned) {
                try p.report(.declarations_with_initializers_cannot_also_have_definite_assignment_assertions, initializer.?.range, "");
            }
        } else if (!in_for) {
            if (flags.@"const") {
                if (!flags.ambient) try p.reportMissing(.const_declarations_must_be_initialized, identifier.range, "");
            } else if (type_node == null) {
                try p.report(.type_expected, p.here(), "");
            }
        }
        const range = identifier.range.join(p.last());
        if (flags.definitely_assigned and flags.ambient) {
            try p.report(.a_definite_assignment_assertion_is_not_permitted_in_this_context, range, "");
        }
        return try p.node(range, .{ .variable = .{
            .name = identifier,
            .flags = flags,
            .type = type_node,
            .initializer = initializer,
        } });
    }

    /// `!` after a name, on its line.
    fn skipBang(p: *Parser) Error!bool {
        const token = p.peek(.{});
        return token.kind == .@"!" and !token.on_new_line and try p.skip(.@"!");
    }

    fn parseEnum(p: *Parser, flags: Flags, decorators: []const *Node, start: u32) Error!?*Node {
        // at 'enum': Identifier '{' (EnumValue (',' EnumValue)*)? '}' ';'?
        if ((try p.nextOr(&.{.identifier})).kind != .identifier) return p.failAtLast(.identifier_expected, "");
        const identifier = try p.name();
        if ((try p.nextOr(&.{.@"{"})).kind != .@"{") return p.failAtLast(.expected, "{");
        var values: Nodes = .empty;
        while (!try p.skip(.@"}")) {
            try values.append(p.arena, (try p.parseEnumValue()) orelse return null);
            if (!try p.skip(.@",")) {
                if (try p.skip(.@"}")) break;
                return p.failExpected("}");
            }
        }
        const made = try p.node(p.since(start), .{ .@"enum" = .{
            .name = identifier,
            .decorators = decorators,
            .flags = flags,
            .values = values.items,
        } });
        _ = try p.skip(.@";");
        return made;
    }

    fn parseEnumValue(p: *Parser) Error!?*Node {
        // before: Identifier ('=' Expression)?
        if (!try p.skipName()) return p.fail(.identifier_expected, p.last(), "");
        const identifier = try p.name();
        var value: ?*Node = null;
        if (try p.skip(.@"=")) value = (try p.parseExpression(.after_comma)) orelse return null;
        return try p.node(identifier.range.join(p.last()), .{ .enum_value = .{ .name = identifier, .value = value } });
    }

    fn parseTypeParameters(p: *Parser) Error!?[]const *Node {
        // at '<': TypeParameter (',' TypeParameter)* '>'
        const start = p.token.start;
        var parameters: Nodes = .empty;
        var seen_optional = false;
        while (!try p.skip(.@">")) {
            const parameter = (try p.parseTypeParameter()) orelse return null;
            const data = &parameter.data.type_parameter;
            if (data.default != null) {
                seen_optional = true;
            } else if (seen_optional) {
                try p.report(.required_type_parameters_may_not_follow_optional_type_parameters, parameter.range, "");
            }
            try parameters.append(p.arena, parameter);
            if (!try p.skip(.@",")) {
                if (try p.skip(.@">")) break;
                _ = try p.failExpected(">");
                return null;
            }
        }
        if (parameters.items.len == 0) try p.report(.type_parameter_list_cannot_be_empty, p.since(start), "");
        return parameters.items;
    }

    fn parseTypeParameter(p: *Parser) Error!?*Node {
        // before: Identifier ('extends' Type)? ('=' Type)?
        if ((try p.nextOr(&.{.identifier})).kind != .identifier) return p.failAtLast(.identifier_expected, "");
        const identifier = try p.name();
        var extends: ?*Node = null;
        if (try p.skip(.extends)) extends = (try p.parseNamedType()) orelse return null;
        var default: ?*Node = null;
        if (try p.skip(.@"=")) default = (try p.parseNamedType()) orelse return null;
        return try p.node(identifier.range.join(p.last()), .{ .type_parameter = .{
            .name = identifier,
            .extends = extends,
            .default = default,
        } });
    }

    /// A type that may not be a function's or a tuple.
    fn parseNamedType(p: *Parser) Error!?*Node {
        const made = (try p.parseType(.{})) orelse return null;
        if (made.data != .named_type) return p.fail(.identifier_expected, made.range, "");
        return made;
    }

    fn parseParameters(p: *Parser, of_constructor: bool) Error!?[]const *Node {
        // at '(': (Parameter (',' Parameter)*)? ')'
        var parameters: Nodes = .empty;
        var rest: ?*Node = null;
        var rest_reported = false;
        var seen_optional = false;

        p.this_type = null;
        var this_type: ?*Node = null;
        // Defaults and types read below may hold functions of their own.
        defer p.this_type = this_type;
        if (try p.skip(.this)) {
            if (!try p.skip(.@":")) {
                _ = try p.failExpected(":");
                return null;
            }
            const made = (try p.parseType(.{})) orelse return null;
            if (made.data == .named_type) this_type = made else try p.report(.identifier_expected, made.range, "");
            if (!try p.skip(.@",")) {
                if (try p.skip(.@")")) return parameters.items;
                _ = try p.failExpected(")");
                return null;
            }
        }

        while (!try p.skip(.@")")) {
            const parameter = (try p.parseParameter(of_constructor)) orelse return null;
            const data = &parameter.data.parameter;
            if (rest != null and !rest_reported) {
                try p.report(.a_rest_parameter_must_be_last_in_a_parameter_list, rest.?.data.parameter.name.range, "");
                rest_reported = true;
            }
            switch (data.kind) {
                .default => if (seen_optional) {
                    try p.report(.a_required_parameter_cannot_follow_an_optional_parameter, data.name.range, "");
                },
                .optional => seen_optional = true,
                .rest => rest = parameter,
            }
            try parameters.append(p.arena, parameter);
            if (!try p.skip(.@",")) {
                if (try p.skip(.@")")) break;
                _ = try p.failExpected(")");
                return null;
            }
        }
        return parameters.items;
    }

    fn parseParameter(p: *Parser, of_constructor: bool) Error!?*Node {
        // before: ('public' | 'private' | 'protected')? 'readonly'? '...'? Identifier '?'? (':' Type)? ('=' Expression)?
        var is_rest = false;
        var is_optional = false;
        var start: ?Range = null;
        var flags: Flags = .{};
        if (of_constructor) {
            if (try p.skip(.public)) {
                flags.public = true;
            } else if (try p.skip(.protected)) {
                flags.protected = true;
            } else if (try p.skip(.private)) {
                flags.private = true;
            }
            if (flags != Flags{}) start = p.last();
            if (try p.skipReadonly()) {
                if (start == null) start = p.last();
                flags.readonly = true;
            }
        }
        if (try p.skip(.@"...")) {
            if (flags != Flags{}) {
                try p.report(.a_parameter_property_cannot_be_declared_using_a_rest_parameter, p.last(), "");
            } else {
                start = p.last();
            }
            is_rest = true;
        }
        if (!try p.skipName()) return p.fail(.identifier_expected, p.last(), "");
        // asc: the range starts at the name, modifiers left out.
        if (!is_rest) start = p.last();
        const identifier = try p.name();
        if (try p.skip(.@"?")) {
            is_optional = true;
            if (is_rest) try p.report(.a_rest_parameter_cannot_be_optional, identifier.range, "");
        }
        const type_node = if (try p.skip(.@":"))
            (try p.parseType(.{})) orelse return null
        else
            try p.omittedType(p.here());
        var initializer: ?*Node = null;
        if (try p.skip(.@"=")) {
            if (is_rest) try p.report(.a_rest_parameter_cannot_have_an_initializer, identifier.range, "");
            if (is_optional) {
                try p.report(.parameter_cannot_have_question_mark_and_initializer, identifier.range, "");
            } else {
                is_optional = true;
            }
            initializer = (try p.parseExpression(.after_comma)) orelse return null;
        }
        return try p.node(start.?.join(p.last()), .{ .parameter = .{
            .kind = if (is_rest) .rest else if (is_optional) .optional else .default,
            .name = identifier,
            .type = type_node,
            .initializer = initializer,
            .flags = flags,
        } });
    }

    /// `readonly` as a modifier, not a name before `:`.
    fn skipReadonly(p: *Parser) Error!bool {
        if (p.peek(.{}).kind != .readonly) return false;
        const before = p.mark();
        _ = try p.next(.{});
        if (p.peek(.{}).kind != .@":") return true;
        p.reset(before);
        return false;
    }

    fn parseFunction(p: *Parser, parent_flags: Flags, decorators: []const *Node, start: u32) Error!?*Node {
        // at 'function': Identifier ('<' TypeParameters)? '(' Parameters (':' Type)? '{' Statement* '}' ';'?
        var flags = parent_flags;
        if (!try p.skipName()) return p.fail(.identifier_expected, p.here(), "");
        const identifier = try p.name();
        var signature_start: ?u32 = null;
        var type_parameters: ?[]const *Node = null;
        if (try p.skip(.@"<")) {
            signature_start = p.token.start;
            type_parameters = (try p.parseTypeParameters()) orelse return null;
            flags.generic = true;
        }
        if (!try p.skip(.@"(")) return p.fail(.expected, p.here(), "(");
        const from = signature_start orelse p.token.start;
        const parameters = (try p.parseParameters(false)) orelse return null;
        const this_type = p.this_type;

        const returns = if (try p.skip(.@":"))
            (try p.parseType(.{})) orelse return null
        else blk: {
            const none = try p.omittedType(p.here());
            try p.report(.type_expected, none.range, "");
            break :blk none;
        };
        const signature = try p.node(p.since(from), .{ .function_type = .{
            .parameters = parameters,
            .returns = returns,
            .this = this_type,
        } });

        var body: ?*Node = null;
        if (try p.skip(.@"{")) {
            if (flags.ambient) try p.report(.an_implementation_cannot_be_declared_in_ambient_contexts, p.last(), "");
            body = (try p.parseBlock(false)) orelse return null;
        } else if (!flags.ambient) {
            try p.reportMissing(.function_implementation_is_missing_or_not_immediately_following_the_declaration, p.here(), "");
        }
        const made = try p.node(p.since(start), .{ .function = .{
            .name = identifier,
            .decorators = decorators,
            .flags = flags,
            .type_parameters = type_parameters,
            .signature = signature,
            .body = body,
        } });
        if (body != null) _ = try p.skip(.@";") else try p.parseSemicolon();
        return made;
    }

    fn parseFunctionExpression(p: *Parser) Error!?*Node {
        const start = p.token.start;
        var identifier: *Node = undefined;
        var arrow: Node.ArrowKind = .none;
        if (p.token.kind == .function) {
            // at 'function': Identifier? '(' Parameters (':' Type)? Statement
            identifier = if (try p.skipName()) try p.name() else try p.fixedName(p.here(), "");
            if (!try p.skip(.@"(")) return p.fail(.expected, p.here(), "(");
        } else {
            // at '(' of an arrow function: Parameters (':' Type)? '=>' Statement
            std.debug.assert(p.token.kind == .@"(");
            arrow = .parenthesized;
            identifier = try p.fixedName(at(start), "");
        }
        const signature_start = p.pos();
        const parameters = (try p.parseParameters(false)) orelse return null;
        return p.parseFunctionExpressionRest(identifier, parameters, p.this_type, arrow, start, signature_start);
    }

    fn parseFunctionExpressionRest(
        p: *Parser,
        identifier: *Node,
        parameters: []const *Node,
        this_type: ?*Node,
        arrow: Node.ArrowKind,
        start: u32,
        signature_start: u32,
    ) Error!?*Node {
        const returns = if (arrow != .single and try p.skip(.@":"))
            (try p.parseType(.{})) orelse return null
        else
            try p.omittedType(p.here());

        if (arrow != .none) {
            const token = p.peek(.{});
            if (token.kind == .@"=>" and token.on_new_line) return p.fail(.unexpected_token, p.nextRange(), "");
            if (!try p.skip(.@"=>")) return p.fail(.expected, p.here(), "=>");
        }
        const signature = try p.node(p.since(signature_start), .{ .function_type = .{
            .parameters = parameters,
            .returns = returns,
            .this = this_type,
        } });

        const body = blk: {
            if (try p.skip(.@"{")) break :blk (try p.parseBlock(false)) orelse return null;
            if (arrow == .none) return p.fail(.expected, p.here(), "{");
            const expression = (try p.parseExpression(.after_comma)) orelse return null;
            break :blk try p.node(expression.range, .{ .expression_statement = .{ .expression = expression } });
        };
        const declaration = try p.node(p.since(start), .{ .function = .{
            .name = identifier,
            .decorators = &.{},
            .flags = .{},
            .type_parameters = null,
            .signature = signature,
            .body = body,
            .arrow = arrow,
        } });
        return try p.node(declaration.range, .{ .function_expression = .{ .declaration = declaration } });
    }

    /// A name, maybe in parentheses, in an extends or implements clause.
    fn parseHeritageType(p: *Parser) Error!?*Node {
        if (!try p.enter()) return null;
        defer p.leave();
        if (try p.skip(.@"(")) {
            const start = p.token.start;
            const made = (try p.parseHeritageType()) orelse return null;
            if (!try p.skip(.@")")) return p.fail(.expected, p.here(), ")");
            made.range = p.since(start);
            return made;
        }
        if (!try p.skipName()) return p.fail(.identifier_expected, p.last(), "");
        const start = p.token.start;
        const path = (try p.parseTypeName()) orelse return null;
        var arguments: Nodes = .empty;
        if (try p.skip(.@"<")) {
            while (true) {
                try arguments.append(p.arena, (try p.parseType(.{})) orelse return null);
                if (!try p.skip(.@",")) break;
            }
            if (!try p.skip(.@">")) return p.fail(.expected, p.here(), ">");
        }
        return try p.node(p.since(start), .{ .named_type = .{ .name = path, .arguments = arguments.items } });
    }

    fn parseClassOrInterface(p: *Parser, parent_flags: Flags, decorators: []const *Node, start: u32) Error!?*Node {
        // at ('class' | 'interface'): Identifier ('<' TypeParameters)? ('extends' HeritageType)?
        //   ('implements' HeritageType (',' HeritageType)*)? '{' ClassMember* '}'
        const is_interface = p.token.kind == .interface;
        var class: Node.Class = .{
            .name = undefined,
            .decorators = decorators,
            .flags = parent_flags,
            .type_parameters = null,
            .extends = null,
            .implements = null,
            .members = &.{},
        };
        if (!try p.skipName()) return p.fail(.identifier_expected, p.last(), "");
        class.name = try p.name();
        if (try p.skip(.@"<")) {
            class.type_parameters = (try p.parseTypeParameters()) orelse return null;
            class.flags.generic = true;
        }
        if (try p.skip(.extends)) class.extends = (try p.parseHeritageType()) orelse return null;
        if (try p.skip(.implements)) {
            if (is_interface) try p.report(.interface_declaration_cannot_have_implements_clause, p.last(), "");
            var types: Nodes = .empty;
            while (true) {
                try types.append(p.arena, (try p.parseHeritageType()) orelse return null);
                if (!try p.skip(.@",")) break;
            }
            if (!is_interface) class.implements = types.items;
        }
        if (!try p.skip(.@"{")) return p.failExpected("{");
        class.members = (try p.parseClassMembers(&class, is_interface)) orelse return null;
        return try p.node(p.since(start), if (is_interface) .{ .interface = class } else .{ .class = class });
    }

    fn parseClassExpression(p: *Parser) Error!?*Node {
        // at 'class': Identifier? '{' ClassMember* '}'
        const start = p.token.start;
        const identifier = if (try p.skipName()) try p.name() else try p.fixedName(p.here(), "");
        if (!try p.skip(.@"{")) return p.fail(.expected, p.here(), "{");
        var class: Node.Class = .{
            .name = identifier,
            .decorators = &.{},
            .flags = .{},
            .type_parameters = null,
            .extends = null,
            .implements = null,
            .members = &.{},
        };
        class.members = (try p.parseClassMembers(&class, false)) orelse return null;
        const declaration = try p.node(p.since(start), .{ .class = class });
        return try p.node(declaration.range, .{ .class_expression = .{ .declaration = declaration } });
    }

    fn parseClassMembers(p: *Parser, class: *const Node.Class, is_interface: bool) Error!?[]const *Node {
        // at '{': ClassMember* '}'
        var members: Nodes = .empty;
        while (!try p.skip(.@"}")) {
            const from = p.tokens.items.len;
            if (try p.parseClassMember(class, is_interface)) |member| {
                try members.append(p.arena, member);
                continue;
            }
            try p.skipStatement();
            try p.keepInvalid(from, &members);
            if (try p.skip(.end_of_file)) {
                _ = try p.failExpected("}");
                return null;
            }
        }
        return members.items;
    }

    /// Reports a modifier where it cannot be.
    fn misplaced(p: *Parser, range: Range, modifier: []const u8) Error!void {
        try p.report(.modifier_cannot_be_used_here, range, modifier);
    }

    fn parseClassMember(p: *Parser, parent: *const Node.Class, is_interface: bool) Error!?*Node {
        // before: 'declare'? ('public' | 'private' | 'protected')? ('static' | 'abstract')?
        //   'override'? 'readonly'? ('get' | 'set')? Identifier …
        var start: ?u32 = null;
        var decorators: Nodes = .empty;
        if (try p.skip(.@"@")) {
            start = p.token.start;
            while (true) {
                try decorators.append(p.arena, (try p.parseDecorator()) orelse break);
                if (!try p.skip(.@"@")) break;
            }
            if (is_interface and decorators.items.len > 0) {
                try p.report(.decorators_are_not_valid_here, span(decorators.items), "");
            }
        }

        var flags: Flags = .{ .ambient = parent.flags.ambient, .overridden = is_interface };

        var declare: Range = undefined;
        if (try p.skip(.declare)) {
            if (is_interface) {
                try p.misplaced(p.last(), "declare");
            } else if (parent.flags.ambient) {
                try p.report(.a_declare_modifier_cannot_be_used_in_an_already_ambient_context, p.last(), "");
            } else {
                flags.declare = true;
                flags.ambient = true;
                declare = p.last();
            }
            if (start == null) start = p.token.start;
        }

        var access: Range = undefined;
        inline for (.{ "public", "private", "protected" }) |word| {
            if (try p.skip(@field(Kind, word))) {
                if (is_interface) {
                    try p.misplaced(p.last(), word);
                } else {
                    @field(flags, word) = true;
                    access = p.last();
                }
                if (start == null) start = p.token.start;
                break;
            }
        }

        var static: Range = undefined;
        var abstract: Range = undefined;
        if (try p.skip(.static)) {
            if (is_interface) {
                try p.misplaced(p.last(), "static");
            } else {
                flags.static = true;
                static = p.last();
            }
            if (start == null) start = p.token.start;
        } else {
            flags.instance = true;
            if (try p.skip(.abstract)) {
                if (is_interface or !parent.flags.abstract) {
                    try p.misplaced(p.last(), "abstract");
                } else {
                    flags.abstract = true;
                    abstract = p.last();
                }
                if (start == null) start = p.token.start;
            }
            if (parent.flags.generic) flags.generic_context = true;
        }

        var override: Range = undefined;
        if (try p.skip(.override)) {
            if (is_interface or parent.extends == null) {
                try p.misplaced(p.last(), "override");
            } else {
                flags.override = true;
                override = p.last();
            }
            if (start == null) start = p.token.start;
        }

        var readonly: Range = undefined;
        if (try p.skipReadonly()) {
            flags.readonly = true;
            readonly = p.last();
            if (start == null) start = p.token.start;
        }

        // ('get' | 'set') before a name on the same line, or 'constructor'
        if (!is_interface) {
            const before = p.mark();
            const getter = try p.skip(.get);
            if (getter or try p.skip(.set)) {
                const following = p.peek(.{ .words = .prefer_names });
                if (following.kind == .identifier and !following.on_new_line) {
                    if (getter) flags.get = true else flags.set = true;
                    if (start == null) start = p.token.start;
                    if (flags.readonly) try p.misplaced(readonly, "readonly");
                } else p.reset(before);
            } else if (try p.skip(.constructor)) {
                flags.constructor = true;
                if (start == null) start = p.token.start;
                if (flags.static) try p.misplaced(static, "static");
                if (flags.abstract) try p.misplaced(abstract, "abstract");
                if (flags.readonly) try p.misplaced(readonly, "readonly");
            }
        }
        const is_accessor = flags.get or flags.set;

        var identifier: *Node = undefined;
        var identifier_text: []const u8 = "constructor";
        if (flags.constructor) {
            identifier = try p.node(p.last(), .constructor);
        } else {
            if (!is_accessor and try p.skip(.@"[")) {
                if (flags.public) {
                    try p.misplaced(access, "public");
                } else if (flags.protected) {
                    try p.misplaced(access, "protected");
                } else if (flags.private) {
                    try p.misplaced(access, "private");
                }
                if (flags.static) try p.misplaced(static, "static");
                if (flags.override) try p.misplaced(override, "override");
                if (flags.abstract) try p.misplaced(abstract, "abstract");
                const signature = (try p.parseIndexSignature(flags, decorators.items)) orelse {
                    if (flags.readonly) try p.misplaced(readonly, "readonly");
                    return null;
                };
                try p.parseSemicolon();
                return signature;
            }
            if (!try p.skipAnyWord()) return p.fail(.identifier_expected, p.last(), "");
            if (start == null) start = p.token.start;
            identifier = try p.name();
            identifier_text = identifier.data.identifier.text;
        }

        var type_parameters: ?[]const *Node = null;
        if (try p.skip(.@"<")) {
            const from = p.token.start;
            type_parameters = (try p.parseTypeParameters()) orelse return null;
            if (flags.constructor) {
                try p.report(.type_parameters_cannot_appear_on_a_constructor_declaration, p.since(from), "");
            } else if (is_accessor) {
                try p.report(.an_accessor_cannot_have_type_parameters, p.since(from), "");
            } else {
                flags.generic = true;
            }
        }

        if (try p.skip(.@"(")) {
            // '(' Parameters (':' Type)? '{' Statement* '}' ';'?
            if (flags.declare) try p.report(.modifier_cannot_appear_on_class_elements_of_this_kind, declare, "declare");
            const signature_start = p.token.start;
            const parameters = (try p.parseParameters(flags.constructor)) orelse return null;
            const this_type = p.this_type;
            if (flags.constructor) {
                // Fine as they are.
            } else if (flags.get) {
                if (parameters.len > 0) try p.report(.a_get_accessor_cannot_have_parameters, identifier.range, "");
            } else if (flags.set) {
                if (parameters.len != 1) try p.report(.a_set_accessor_must_have_exactly_one_parameter, identifier.range, "");
                if (parameters.len > 0 and parameters[0].data.parameter.initializer != null) {
                    try p.report(.a_set_accessor_parameter_cannot_have_an_initializer, identifier.range, "");
                }
            } else if (std.mem.eql(u8, identifier_text, "constructor")) {
                try p.report(.keyword_cannot_be_used_here, identifier.range, "constructor");
            }

            const returns = if (try p.skip(.@":")) blk: {
                if (flags.constructor) {
                    try p.report(.type_annotation_cannot_appear_on_a_constructor_declaration, p.last(), "");
                } else if (flags.set) {
                    try p.report(.a_set_accessor_cannot_have_a_return_type_annotation, p.last(), "");
                }
                break :blk (try p.parseType(.{ .parenthesized = flags.set or flags.constructor })) orelse return null;
            } else blk: {
                const none = try p.omittedType(p.here());
                if (!flags.set and !flags.constructor) try p.report(.type_expected, none.range, "");
                break :blk none;
            };
            const signature = try p.node(p.since(signature_start), .{ .function_type = .{
                .parameters = parameters,
                .returns = returns,
                .this = this_type,
            } });

            var body: ?*Node = null;
            if (try p.skip(.@"{")) {
                if (flags.ambient) {
                    try p.report(.an_implementation_cannot_be_declared_in_ambient_contexts, p.last(), "");
                } else if (flags.abstract) {
                    try p.report(.method_cannot_have_an_implementation_because_it_is_marked_abstract, p.last(), identifier_text);
                } else if (is_interface) {
                    try p.report(.expected, p.last(), ";");
                }
                body = (try p.parseBlock(false)) orelse return null;
            } else if (!is_interface and !flags.ambient and !flags.abstract) {
                try p.reportMissing(.function_implementation_is_missing_or_not_immediately_following_the_declaration, p.last(), "");
            }
            const method = try p.node(p.since(start.?), .{ .method = .{
                .name = identifier,
                .decorators = decorators.items,
                .flags = flags,
                .type_parameters = type_parameters,
                .signature = signature,
                .body = body,
            } });
            if (!(is_interface and try p.skip(.@","))) {
                if (body != null) _ = try p.skip(.@";") else try p.parseSemicolon();
            }
            return method;
        }
        if (flags.constructor) return p.fail(.constructor_implementation_is_missing, identifier.range, "");
        if (is_accessor) {
            return p.fail(.function_implementation_is_missing_or_not_immediately_following_the_declaration, identifier.range, "");
        }

        // A field: '?'? '!'? (':' Type)? ('=' Expression)? ';'?
        if (flags.declare) try p.report(.not_implemented, declare, "Ambient fields");
        if (flags.abstract) try p.misplaced(abstract, "abstract");
        if (try p.skip(.@"?")) try p.report(.optional_properties_are_not_supported, p.since(start.?), "");
        if (try p.skipBang()) flags.definitely_assigned = true;
        var type_node: ?*Node = null;
        if (try p.skip(.@":")) {
            type_node = (try p.parseType(.{})) orelse return null;
        } else {
            try p.report(.type_expected, p.last(), "");
        }
        var initializer: ?*Node = null;
        if (try p.skip(.@"=")) {
            if (flags.ambient) try p.report(.initializers_are_not_allowed_in_ambient_contexts, p.last(), "");
            initializer = (try p.parseExpression(.comma)) orelse return null;
            if (flags.definitely_assigned) {
                try p.report(.declarations_with_initializers_cannot_also_have_definite_assignment_assertions, identifier.range, "");
            }
        }
        const range = p.since(start.?);
        if (flags.definitely_assigned and (is_interface or flags.ambient)) {
            try p.report(.a_definite_assignment_assertion_is_not_permitted_in_this_context, range, "");
        }
        const field = try p.node(range, .{ .field = .{
            .name = identifier,
            .decorators = decorators.items,
            .flags = flags,
            .type = type_node,
            .initializer = initializer,
        } });
        if (!(is_interface and try p.skip(.@","))) try p.parseSemicolon();
        return field;
    }

    fn span(nodes: []const *Node) Range {
        return nodes[0].range.join(nodes[nodes.len - 1].range);
    }

    fn parseIndexSignature(p: *Parser, flags: Flags, decorators: []const *Node) Error!?*Node {
        // at '[': 'key' ':' Type ']' ':' Type
        if (decorators.len > 0) try p.report(.decorators_are_not_valid_here, span(decorators), "");
        const start = p.token.start;
        if (!try p.skipName()) return p.fail(.identifier_expected, p.last(), "");
        if (!std.mem.eql(u8, p.slice(p.last()), "key")) return p.failExpected("key");
        if (!try p.skip(.@":")) return p.failExpected(":");
        const key = (try p.parseType(.{})) orelse return null;
        if (key.data != .named_type) return p.fail(.type_expected, p.last(), "");
        if (!try p.skip(.@"]")) return p.failExpected("]");
        if (!try p.skip(.@":")) return p.failExpected(":");
        const value = (try p.parseNamedType()) orelse return null;
        return try p.node(p.since(start), .{ .index_signature = .{ .key = key, .value = value, .flags = flags } });
    }

    fn parseNamespace(p: *Parser, flags: Flags, decorators: []const *Node, start: u32) Error!?*Node {
        // at 'namespace': Identifier '{' Statement* '}' ';'?
        if (!try p.enter()) return null;
        defer p.leave();
        if (!try p.skipName()) return p.fail(.identifier_expected, p.last(), "");
        const identifier = try p.name();
        if (!try p.skip(.@"{")) return p.failExpected("{");
        var members: Nodes = .empty;
        while (!try p.skip(.@"}")) {
            const from = p.tokens.items.len;
            if (try p.parseTopLevelStatement(flags)) |member| {
                if (member.data == .@"export") return p.fail(.a_default_export_can_only_be_used_in_a_module, member.range, "");
                try members.append(p.arena, member);
                continue;
            }
            try p.skipStatement();
            try p.keepInvalid(from, &members);
            if (try p.skip(.end_of_file)) return p.failExpected("}");
        }
        const made = try p.node(p.since(start), .{ .namespace = .{
            .name = identifier,
            .decorators = decorators,
            .flags = flags,
            .members = members.items,
        } });
        _ = try p.skip(.@";");
        return made;
    }

    fn parseTypeDeclaration(p: *Parser, parent_flags: Flags, decorators: []const *Node, start: u32) Error!?*Node {
        // at 'type': Identifier ('<' TypeParameters '>')? '=' '|'? Type ';'?
        var flags = parent_flags;
        if (!try p.skipName()) return p.fail(.identifier_expected, p.last(), "");
        const identifier = try p.name();
        var type_parameters: ?[]const *Node = null;
        if (try p.skip(.@"<")) {
            type_parameters = (try p.parseTypeParameters()) orelse return null;
            flags.generic = true;
        }
        if (!try p.skip(.@"=")) return p.failExpected("=");
        _ = try p.skip(.@"|");
        const type_node = (try p.parseType(.{})) orelse return null;
        const text = identifier.data.identifier.text;
        if (refersTo(type_node, text)) return p.fail(.type_alias_circularly_references_itself, identifier.range, text);
        const made = try p.node(p.since(start), .{ .type = .{
            .name = identifier,
            .decorators = decorators,
            .flags = flags,
            .type_parameters = type_parameters,
            .type = type_node,
        } });
        try p.parseSemicolon();
        return made;
    }

    /// Whether a type refers to one of that name.
    fn refersTo(type_node: *const Node, text: []const u8) bool {
        const list = switch (type_node.data) {
            .named_type => |named| blk: {
                if (std.mem.eql(u8, named.name[0].data.identifier.text, text)) return true;
                break :blk named.arguments;
            },
            .function_type => |function| blk: {
                if (refersTo(function.returns, text)) return true;
                for (function.parameters) |parameter| if (refersTo(parameter.data.parameter.type, text)) return true;
                break :blk &.{};
            },
            .tuple_type => |tuple| tuple.elements,
            else => return false,
        };
        for (list) |inner| if (refersTo(inner, text)) return true;
        return false;
    }

    fn parseModuleDeclaration(p: *Parser, flags: Flags) Error!?*Node {
        // at 'module': StringLiteral ';'?
        const start = p.token.start;
        _ = try p.next(.{});
        const made = try p.node(p.since(start), .{ .module = .{ .name = try p.cooked(false), .flags = flags } });
        try p.parseSemicolon();
        return made;
    }

    // Imports and exports

    fn parseExport(p: *Parser, start: u32, declare: bool) Error!?*Node {
        // at 'export': ('{' ExportMember (',' ExportMember)* '}' ('from' StringLiteral)? | '*' 'from' StringLiteral) ';'?
        var members: ?[]const *Node = null;
        var path: ?*Node = null;
        if (try p.skip(.@"{")) {
            var list: Nodes = .empty;
            while (!try p.skip(.@"}")) {
                try list.append(p.arena, (try p.parseMember(.export_member)) orelse return null);
                if (!try p.skip(.@",")) {
                    if (try p.skip(.@"}")) break;
                    return p.failExpected("}");
                }
            }
            members = list.items;
            if (try p.skip(.from)) {
                if (!try p.skip(.string)) return p.fail(.string_literal_expected, p.last(), "");
                path = try p.string();
            }
        } else if (try p.skip(.@"*")) {
            if (!try p.skip(.from)) return p.failExpected("from");
            if (!try p.skip(.string)) return p.fail(.string_literal_expected, p.last(), "");
            path = try p.string();
        } else return p.failExpected("{");
        const made = try p.node(p.since(start), .{ .@"export" = .{ .members = members, .path = path, .declare = declare } });
        try p.parseSemicolon();
        return made;
    }

    /// One name of an import or export list.
    fn parseMember(p: *Parser, comptime what: Node.Tag) Error!?*Node {
        // before: Identifier ('as' Identifier)?
        if (!try p.skipAnyWord()) return p.fail(.identifier_expected, p.last(), "");
        const identifier = try p.name();
        var renamed: ?*Node = null;
        if (try p.skip(.as)) {
            // Exports may take any word, imports make a name of it.
            const found = if (what == .export_member) try p.skipAnyWord() else try p.skipName();
            if (!found) return p.fail(.identifier_expected, p.last(), "");
            renamed = try p.name();
        }
        const range = if (renamed) |other| identifier.range.join(other.range) else identifier.range;
        return try p.node(range, @unionInit(Node.Data, @tagName(what), .{ .name = identifier, .renamed = renamed }));
    }

    fn parseExportDefaultAlias(p: *Parser, start: u32, default: Range) Error!?*Node {
        // at 'export' 'default': the name
        const range = p.last();
        const member = try p.node(range, .{ .export_member = .{
            .name = try p.name(),
            .renamed = try p.fixedName(default, "default"),
        } });
        const members = try p.arena.dupe(*Node, &.{member});
        const made = try p.node(p.since(start), .{ .@"export" = .{ .members = members, .path = null, .declare = false } });
        try p.parseSemicolon();
        return made;
    }

    fn parseImport(p: *Parser) Error!?*Node {
        // at 'import': (('{' ImportMember (',' ImportMember)* '}' | '*' 'as' Identifier | Identifier) 'from')? StringLiteral ';'?
        const start = p.token.start;
        var members: ?[]const *Node = null;
        var namespace: ?*Node = null;
        var from_needed = true;
        if (try p.skip(.@"{")) {
            var list: Nodes = .empty;
            while (!try p.skip(.@"}")) {
                try list.append(p.arena, (try p.parseMember(.import_member)) orelse return null);
                if (!try p.skip(.@",")) {
                    if (try p.skip(.@"}")) break;
                    return p.failExpected("}");
                }
            }
            members = list.items;
        } else if (try p.skip(.@"*")) {
            if (!try p.skip(.as)) return p.failExpected("as");
            if (!try p.skipName()) return p.fail(.identifier_expected, p.last(), "");
            namespace = try p.name();
        } else if (try p.skipName()) {
            const range = p.last();
            const member = try p.node(range, .{ .import_member = .{
                .name = try p.fixedName(range, "default"),
                .renamed = try p.name(),
            } });
            members = try p.arena.dupe(*Node, &.{member});
            if (try p.skip(.@",")) return p.fail(.not_implemented, p.last(), "Mixed default and named imports");
        } else from_needed = false;

        if (from_needed and !try p.skip(.from)) return p.failExpected("from");
        if (!try p.skip(.string)) return p.fail(.string_literal_expected, p.last(), "");
        const path = try p.string();
        const made = try p.node(p.since(start), .{ .import = .{ .members = members, .namespace = namespace, .path = path } });
        try p.parseSemicolon();
        return made;
    }

    fn parseExportImport(p: *Parser, start: u32) Error!?*Node {
        // at 'export' 'import': Identifier '=' Identifier ';'?
        if (!try p.skipName()) return p.fail(.identifier_expected, p.last(), "");
        const external = try p.name();
        if (!try p.skip(.@"=")) return p.failExpected("=");
        if (!try p.skipName()) return p.fail(.identifier_expected, p.last(), "");
        const identifier = try p.name();
        const made = try p.node(p.since(start), .{ .export_import = .{ .name = identifier, .external_name = external } });
        try p.parseSemicolon();
        return made;
    }

    // Statements

    fn parseStatement(p: *Parser, top_level: bool) Error!?*Node {
        // at the token before
        if (!try p.enter()) return null;
        defer p.leave();
        const before = p.mark();
        const statement = (try p.parseStatementAt(top_level, before)) orelse {
            p.reset(before);
            try p.skipStatement();
            return null;
        };
        return statement;
    }

    fn parseStatementAt(p: *Parser, top_level: bool, before: Mark) Error!?*Node {
        const token = try p.next(.{});
        const start = token.start;
        switch (token.kind) {
            .@"break", .@"continue" => {
                // Identifier? ';'?
                var label: ?*Node = null;
                const following = p.peek(.{});
                if (following.kind == .identifier and !following.on_new_line) {
                    _ = try p.next(.{});
                    label = try p.name();
                }
                // asc: with a label, the range is the label's.
                const made = try p.node(p.last(), if (token.kind == .@"break")
                    .{ .@"break" = .{ .label = label } }
                else
                    .{ .@"continue" = .{ .label = label } });
                try p.parseSemicolon();
                return made;
            },
            .@"const" => return p.parseVariable(.{ .@"const" = true }, &.{}, start, false),
            .let => return p.parseVariable(.{ .let = true }, &.{}, start, false),
            .@"var" => return p.parseVariable(.{}, &.{}, start, false),
            .do => return p.parseDo(),
            .@"for" => return p.parseFor(),
            .@"if" => return p.parseIf(),
            .@"while" => return p.parseWhile(),
            .@"switch" => return p.parseSwitch(),
            .@"try" => return p.parseTry(),
            .@"{" => return p.parseBlock(top_level),
            .@"return" => {
                if (top_level) try p.report(.a_return_statement_can_only_be_used_within_a_function_body, p.last(), "");
                return p.parseReturn();
            },
            .@";" => return try p.node(at(start), .empty),
            .throw => {
                // Expression ';'?
                if (p.onNewLine()) return p.fail(.unexpected_token, p.nextRange(), "");
                const value = (try p.parseExpression(.comma)) orelse return null;
                const made = try p.node(p.since(start), .{ .throw = .{ .value = value } });
                try p.parseSemicolon();
                return made;
            },
            .void => {
                // Expression ';'?
                const expression = (try p.parseExpression(.unary_prefix)) orelse return null;
                const made = try p.node(p.since(start), .{ .void = .{ .expression = expression } });
                try p.parseSemicolon();
                return made;
            },
            // A name too.
            .type => if (p.peek(.{ .words = .prefer_names }).kind == .identifier) {
                return p.parseTypeDeclaration(.{}, &.{}, start);
            },
            .function => if (p.peek(.{ .words = .prefer_names }).kind == .identifier) {
                const expression = (try p.parseFunctionExpression()) orelse return null;
                const made = try p.node(expression.range, .{ .expression_statement = .{ .expression = expression } });
                _ = try p.skip(.@";");
                return made;
            },
            else => {},
        }
        p.reset(before);
        return p.parseExpressionStatement(false);
    }

    fn parseBlock(p: *Parser, top_level: bool) Error!?*Node {
        // at '{': Statement* '}' ';'?
        const start = p.token.start;
        var statements: Nodes = .empty;
        while (!try p.skip(.@"}")) {
            const before = p.mark();
            if (try p.parseStatement(top_level)) |statement| {
                try statements.append(p.arena, statement);
                continue;
            }
            if (p.token.kind == .end_of_file) return null;
            p.reset(before);
            try p.skipStatement();
            try p.keepInvalid(before.tokens, &statements);
        }
        const made = try p.node(p.since(start), .{ .block = .{ .statements = statements.items } });
        if (top_level) _ = try p.skip(.@";");
        return made;
    }

    fn parseReturn(p: *Parser) Error!?*Node {
        // at 'return': Expression | (';' | '}' | …'\n')
        const start = p.token.start;
        var value: ?*Node = null;
        const following = p.peek(.{});
        if (following.kind != .@";" and following.kind != .@"}" and !following.on_new_line) {
            value = (try p.parseExpression(.comma)) orelse return null;
        }
        const made = try p.node(p.since(start), .{ .@"return" = .{ .value = value } });
        try p.parseSemicolon();
        return made;
    }

    fn parseDo(p: *Parser) Error!?*Node {
        // at 'do': Statement 'while' '(' Expression ')' ';'?
        const start = p.token.start;
        const body = (try p.parseStatement(false)) orelse return null;
        if (!try p.skip(.@"while")) return p.failExpected("while");
        const condition = (try p.parseCondition()) orelse return null;
        const made = try p.node(p.since(start), .{ .do = .{ .body = body, .condition = condition } });
        _ = try p.skip(.@";");
        return made;
    }

    fn parseCondition(p: *Parser) Error!?*Node {
        // before: '(' Expression ')'
        if (!try p.skip(.@"(")) return p.failExpected("(");
        const condition = (try p.parseExpression(.comma)) orelse return null;
        if (!try p.skip(.@")")) return p.failExpected(")");
        return condition;
    }

    fn parseIf(p: *Parser) Error!?*Node {
        // at 'if': '(' Expression ')' Statement ('else' Statement)?
        const start = p.token.start;
        const condition = (try p.parseCondition()) orelse return null;
        const if_true = (try p.parseStatement(false)) orelse return null;
        var if_false: ?*Node = null;
        if (try p.skip(.@"else")) if_false = (try p.parseStatement(false)) orelse return null;
        return try p.node(p.since(start), .{ .@"if" = .{
            .condition = condition,
            .if_true = if_true,
            .if_false = if_false,
        } });
    }

    fn parseWhile(p: *Parser) Error!?*Node {
        // at 'while': '(' Expression ')' Statement
        const start = p.token.start;
        const condition = (try p.parseCondition()) orelse return null;
        const body = (try p.parseStatement(false)) orelse return null;
        return try p.node(p.since(start), .{ .@"while" = .{ .condition = condition, .body = body } });
    }

    fn parseExpressionStatement(p: *Parser, in_for: bool) Error!?*Node {
        // at the token before
        const expression = (try p.parseExpression(.comma)) orelse return null;
        const made = try p.node(expression.range, .{ .expression_statement = .{ .expression = expression } });
        if (in_for) _ = try p.skip(.@";") else try p.parseSemicolon();
        return made;
    }

    fn parseFor(p: *Parser) Error!?*Node {
        // at 'for': '(' Statement? Expression? ';' Expression? ')' Statement
        const start = p.token.start;
        if (!try p.skip(.@"(")) return p.failExpected("(");
        var initializer: ?*Node = null;
        if (try p.skip(.@"const")) {
            initializer = try p.parseVariable(.{ .@"const" = true }, &.{}, p.token.start, true);
        } else if (try p.skip(.let)) {
            initializer = try p.parseVariable(.{ .let = true }, &.{}, p.token.start, true);
        } else if (try p.skip(.@"var")) {
            initializer = try p.parseVariable(.{}, &.{}, p.token.start, true);
        } else if (!try p.skip(.@";")) {
            initializer = (try p.parseExpressionStatement(true)) orelse return null;
        }

        if (initializer) |first| {
            if (try p.skip(.of)) {
                switch (first.data) {
                    .expression_statement => |statement| if (statement.expression.data != .identifier) {
                        // asc's null, true, this … are identifiers of other kinds
                        return p.fail(.identifier_expected, first.range, "");
                    },
                    .variables => |variables| for (variables.declarations) |declaration| {
                        if (declaration.data.variable.initializer) |value| {
                            try p.report(.the_variable_declaration_of_a_for_of_statement_cannot_have_an_initializer, value.range, "");
                        }
                    },
                    else => unreachable, // nothing else was read above
                }
                return p.parseForOf(start, first);
            }
            // Any other loop's variables need a type or a value.
            if (first.data == .variables) for (first.data.variables.declarations) |declaration| {
                const variable = declaration.data.variable;
                if (variable.initializer != null) continue;
                if (variable.flags.@"const") {
                    try p.reportMissing(.const_declarations_must_be_initialized, variable.name.range, "");
                } else if (variable.type == null) {
                    try p.report(.type_expected, variable.name.range.atEnd(), "");
                }
            };
        }

        if (p.token.kind != .@";") return p.failExpected(";");
        var condition: ?*Node = null;
        if (!try p.skip(.@";")) {
            const statement = (try p.parseExpressionStatement(true)) orelse return null;
            condition = statement.data.expression_statement.expression;
        }
        if (p.token.kind != .@";") return p.failExpected(";");
        var incrementor: ?*Node = null;
        if (!try p.skip(.@")")) {
            incrementor = (try p.parseExpression(.comma)) orelse return null;
            if (!try p.skip(.@")")) return p.failExpected(")");
        }
        const body = (try p.parseStatement(false)) orelse return null;
        return try p.node(p.since(start), .{ .@"for" = .{
            .initializer = initializer,
            .condition = condition,
            .incrementor = incrementor,
            .body = body,
        } });
    }

    fn parseForOf(p: *Parser, start: u32, variable: *Node) Error!?*Node {
        // at 'of': Expression ')' Statement
        const iterable = (try p.parseExpression(.comma)) orelse return null;
        if (!try p.skip(.@")")) return p.failExpected(")");
        const body = (try p.parseStatement(false)) orelse return null;
        return try p.node(p.since(start), .{ .for_of = .{ .variable = variable, .iterable = iterable, .body = body } });
    }

    fn parseSwitch(p: *Parser) Error!?*Node {
        // at 'switch': '(' Expression ')' '{' SwitchCase* '}'
        const start = p.token.start;
        const condition = (try p.parseCondition()) orelse return null;
        if (!try p.skip(.@"{")) return p.failExpected("{");
        var cases: Nodes = .empty;
        while (!try p.skip(.@"}")) {
            try cases.append(p.arena, (try p.parseSwitchCase()) orelse return null);
        }
        return try p.node(p.since(start), .{ .@"switch" = .{ .condition = condition, .cases = cases.items } });
    }

    fn parseSwitchCase(p: *Parser) Error!?*Node {
        // before: ('case' Expression | 'default') ':' Statement*
        // asc: the range starts at the token before.
        const start = p.token.start;
        var label: ?*Node = null;
        if (try p.skip(.case)) {
            label = (try p.parseExpression(.comma)) orelse return null;
        } else if (!try p.skip(.default)) {
            return p.fail(.case_or_default_expected, p.last(), "");
        }
        if (!try p.skip(.@":")) return p.failExpected(":");
        var statements: Nodes = .empty;
        while (true) switch (p.peek(.{}).kind) {
            .case, .default, .@"}" => break,
            else => try statements.append(p.arena, (try p.parseStatement(false)) orelse return null),
        };
        return try p.node(p.since(start), .{ .switch_case = .{ .label = label, .statements = statements.items } });
    }

    fn parseTry(p: *Parser) Error!?*Node {
        // at 'try': '{' Statement* '}' ('catch' '(' Identifier ')' '{' Statement* '}')? ('finally' '{' Statement* '}')?
        const start = p.token.start;
        const body = (try p.parseStatements()) orelse return null;
        var variable: ?*Node = null;
        var catches: ?[]const *Node = null;
        var finally: ?[]const *Node = null;
        if (try p.skip(.@"catch")) {
            if (!try p.skip(.@"(")) return p.failExpected("(");
            if (!try p.skipName()) return p.fail(.identifier_expected, p.last(), "");
            variable = try p.name();
            if (!try p.skip(.@")")) return p.failExpected(")");
            catches = (try p.parseStatements()) orelse return null;
        }
        if (try p.skip(.finally)) finally = (try p.parseStatements()) orelse return null;
        if (catches == null and finally == null) return p.failExpected("catch");
        return try p.node(p.since(start), .{ .@"try" = .{
            .body = body,
            .variable = variable,
            .catches = catches,
            .finally = finally,
        } });
    }

    fn parseStatements(p: *Parser) Error!?[]const *Node {
        // before: '{' Statement* '}'
        if (!try p.skip(.@"{")) {
            _ = try p.failExpected("{");
            return null;
        }
        var statements: Nodes = .empty;
        while (!try p.skip(.@"}")) {
            try statements.append(p.arena, (try p.parseStatement(false)) orelse return null);
        }
        return statements.items;
    }

    // Expressions

    fn parseExpressionStart(p: *Parser) Error!?*Node {
        const token = try p.next(.{ .words = .prefer_names, .operand = true });
        const start = token.start;
        switch (token.kind) {
            // asc reads a spread and a yield as if they were operators.
            .@"...", .yield, .@"!", .@"~", .@"+", .@"-", .typeof, .void, .delete => {
                const operand = (try p.parseExpression(.unary_prefix)) orelse return null;
                return try p.node(p.since(start), .{ .unary_prefix = .{ .operator = token.kind, .operand = operand } });
            },
            .@"++", .@"--" => {
                const operand = (try p.parseExpression(.unary_prefix)) orelse return null;
                try p.checkIncrement(operand);
                return try p.node(p.since(start), .{ .unary_prefix = .{ .operator = token.kind, .operand = operand } });
            },
            .new => {
                if (!try p.skipName()) return p.fail(.identifier_expected, p.last(), "");
                const path = (try p.parseTypeName()) orelse return null;
                var type_arguments: ?[]const *Node = null;
                var arguments: []const *Node = &.{};
                const called = try p.skip(.@"(");
                if (!called) type_arguments = try p.tryParseTypeArguments();
                if (called or type_arguments != null) arguments = (try p.parseArguments()) orelse return null;
                return try p.node(p.since(start), .{ .new = .{
                    .type = path,
                    .type_arguments = type_arguments,
                    .arguments = arguments,
                } });
            },
            .null => return try p.node(p.last(), .null),
            .true => return try p.node(p.last(), .true),
            .false => return try p.node(p.last(), .false),
            .this => return try p.node(p.last(), .this),
            .constructor => return try p.node(p.last(), .constructor),
            .@"(" => {
                if (try p.skip(.@")")) { // () => …
                    const identifier = try p.fixedName(at(start), "");
                    return p.parseFunctionExpressionRest(identifier, &.{}, null, .parenthesized, start, start);
                }
                const before = p.mark();
                const is_function = try p.startsArrowFunction();
                p.reset(before);
                if (is_function) return p.parseFunctionExpression();
                const inner = (try p.parseExpression(.comma)) orelse return null;
                if (!try p.skip(.@")")) return p.failExpected(")");
                const made = try p.node(p.since(start), .{ .parenthesized = .{ .expression = inner } });
                return try p.maybeParseCall(made, false);
            },
            .@"[" => {
                var elements: Nodes = .empty;
                while (!try p.skip(.@"]")) {
                    try elements.append(p.arena, if (p.peek(.{}).kind == .@",")
                        try p.node(p.here(), .omitted)
                    else
                        (try p.parseExpression(.after_comma)) orelse return null);
                    if (!try p.skip(.@",")) {
                        if (try p.skip(.@"]")) break;
                        return p.failExpected("]");
                    }
                }
                return try p.node(p.since(start), .{ .array = .{ .elements = elements.items } });
            },
            .@"{" => return p.parseObject(),
            .@"<" => {
                const type_node = (try p.parseType(.{})) orelse return null;
                if (!try p.skip(.@">")) return p.failExpected(">");
                const expression = (try p.parseExpression(.call)) orelse return null;
                return try p.node(p.since(start), .{ .assertion = .{
                    .kind = .prefix,
                    .expression = expression,
                    .type = type_node,
                } });
            },
            .identifier => {
                if (std.mem.eql(u8, token.slice(p.lexer.source), "null")) return try p.node(p.last(), .null);
                const identifier = try p.name();
                if (try p.skipIn(.template, .{ .tagged = true })) return p.parseTemplate(identifier);
                const following = p.peek(.{});
                if (following.kind == .@"=>" and !following.on_new_line) {
                    const parameter = try p.node(identifier.range, .{ .parameter = .{
                        .kind = .default,
                        .name = identifier,
                        .type = try p.omittedType(identifier.range.atEnd()),
                        .initializer = null,
                    } });
                    const parameters = try p.arena.dupe(*Node, &.{parameter});
                    return p.parseFunctionExpressionRest(try p.fixedName(at(start), ""), parameters, null, .single, start, start);
                }
                return try p.maybeParseCall(identifier, true);
            },
            .super => {
                const following = p.peek(.{}).kind;
                if (following != .@"." and following != .@"(") {
                    try p.report(.super_must_be_followed_by_an_argument_list_or_member_access, p.last(), "");
                }
                return try p.maybeParseCall(try p.node(p.last(), .super), false);
            },
            .string => return try p.string(),
            .template => return p.parseTemplate(null),
            .integer => return try p.node(p.last(), .{ .integer = token.value.integer }),
            .float => return try p.node(p.last(), .{ .float = token.value.float }),
            .regexp => {
                const regexp = token.value.regexp;
                if (!regexp.closed) return p.failExpected("/");
                return try p.node(p.last(), .{ .regexp = .{
                    .pattern = p.lexer.source[start + 1 .. regexp.pattern_end],
                    .flags = p.lexer.source[regexp.pattern_end + 1 .. token.end],
                } });
            },
            .function => {
                const expression = (try p.parseFunctionExpression()) orelse return null;
                return try p.maybeParseCall(expression, false);
            },
            .class => return p.parseClassExpression(),
            .end_of_file => return p.fail(.unexpected_end_of_text, at(start), ""),
            else => return p.failAtLast(.expression_expected, ""),
        }
    }

    /// Whether a function's parameters follow, reading ahead as far as that
    /// takes; the caller steps back.
    fn startsArrowFunction(p: *Parser) Error!bool {
        // at '('
        while (true) {
            switch ((try p.next(.{ .words = .prefer_names })).kind) {
                .@"..." => return true,
                .identifier => switch ((try p.next(.{})).kind) {
                    .@")" => {
                        // `(a): T =>`
                        if (try p.skip(.@":")) {
                            if (try p.parseType(.{ .quiet = true }) == null) return false;
                        }
                        return p.skip(.@"=>");
                    },
                    .@":" => return true,
                    // An optional parameter, or a condition in parentheses.
                    .@"?" => return try p.skip(.@":") or try p.skip(.@",") or try p.skip(.@")"),
                    .@"," => {},
                    else => return false,
                },
                else => return false,
            }
        }
    }

    fn parseObject(p: *Parser) Error!?*Node {
        // at '{': (Name (':' Expression)? (',' …)*)? '}'
        const start = p.token.start;
        var keys: Nodes = .empty;
        var values: Nodes = .empty;
        while (!try p.skip(.@"}")) {
            var key: *Node = undefined;
            const quoted = !try p.skipName();
            if (quoted) {
                if (!try p.skip(.string)) return p.fail(.identifier_expected, p.last(), "");
                key = try p.node(p.last(), .{ .identifier = .{ .text = try p.cooked(false), .quoted = true } });
            } else {
                key = try p.name();
            }
            try keys.append(p.arena, key);
            if (try p.skip(.@":")) {
                try values.append(p.arena, (try p.parseExpression(.after_comma)) orelse return null);
            } else if (!quoted) {
                try values.append(p.arena, key);
            } else return p.failExpected(":");
            if (!try p.skip(.@",")) {
                if (try p.skip(.@"}")) break;
                return p.failExpected("}");
            }
        }
        return try p.node(p.since(start), .{ .object = .{ .names = keys.items, .values = values.items } });
    }

    fn checkIncrement(p: *Parser, operand: *const Node) Error!void {
        switch (operand.data) {
            .identifier, .element_access, .property_access => {},
            else => try p.report(
                .the_operand_of_an_increment_or_decrement_operator_must_be_a_variable_or_a_property_access,
                operand.range,
                "",
            ),
        }
    }

    /// Type arguments, if a call's arguments follow them; else nothing is
    /// read.
    fn tryParseTypeArguments(p: *Parser) Error!?[]const *Node {
        // before: '<' Type (',' Type)* '>' '('
        const before = p.mark();
        if (!try p.skip(.@"<")) return null;
        const start = p.token.start;
        var arguments: Nodes = .empty;
        while (true) {
            if (p.peek(.{ .type_close = true }).kind == .@">") break;
            const argument = (try p.parseType(.{ .quiet = true })) orelse {
                p.reset(before);
                return null;
            };
            try arguments.append(p.arena, argument);
            if (!try p.skip(.@",")) break;
        }
        if (try p.skip(.@">")) {
            const range = p.since(start);
            if (try p.skip(.@"(")) {
                if (arguments.items.len > 0) return arguments.items;
                // asc: the `(` stays read, and no call is made of it.
                try p.report(.type_argument_list_cannot_be_empty, range, "");
                return null;
            }
        }
        p.reset(before);
        return null;
    }

    fn parseArguments(p: *Parser) Error!?[]const *Node {
        // at '(': (Expression (',' Expression)*)? ')'
        var arguments: Nodes = .empty;
        while (!try p.skip(.@")")) {
            try arguments.append(p.arena, (try p.parseExpression(.after_comma)) orelse return null);
            if (!try p.skip(.@",")) {
                if (try p.skip(.@")")) break;
                _ = try p.failExpected(")");
                return null;
            }
        }
        return arguments.items;
    }

    fn parseExpression(p: *Parser, precedence: Precedence) Error!?*Node {
        if (!try p.enter()) return null;
        defer p.leave();
        var expression = (try p.parseExpressionStart()) orelse return null;
        const start = expression.range.start;

        // Precedence climbing.
        while (true) {
            const ahead = p.peek(.{});
            const found: Precedence = .of(ahead.kind);
            if (!found.atLeast(precedence)) break;
            switch (ahead.kind) {
                .@"++", .@"--", .as, .@"!" => if (ahead.on_new_line) break,
                else => {},
            }
            const operator = (try p.next(.{})).kind;
            switch (operator) {
                .as => {
                    const is_const = try p.skip(.@"const");
                    const type_node = if (is_const) null else (try p.parseType(.{})) orelse return null;
                    expression = try p.node(p.since(start), .{ .assertion = .{
                        .kind = if (is_const) .@"const" else .as,
                        .expression = expression,
                        .type = type_node,
                    } });
                },
                .@"!" => {
                    expression = try p.node(p.since(start), .{ .assertion = .{
                        .kind = .non_null,
                        .expression = expression,
                        .type = null,
                    } });
                    expression = try p.maybeParseCall(expression, false);
                },
                .instanceof => {
                    const type_node = (try p.parseType(.{})) orelse return null;
                    expression = try p.node(p.since(start), .{ .instance_of = .{
                        .expression = expression,
                        .type = type_node,
                    } });
                },
                .@"[" => {
                    const element = (try p.parseExpression(.comma)) orelse return null;
                    if (!try p.skip(.@"]")) return p.failExpected("]");
                    expression = try p.node(p.since(start), .{ .element_access = .{
                        .expression = expression,
                        .element = element,
                    } });
                    expression = try p.maybeParseCall(expression, false);
                },
                .@"++", .@"--" => {
                    try p.checkIncrement(expression);
                    expression = try p.node(p.since(start), .{ .unary_postfix = .{
                        .operator = operator,
                        .operand = expression,
                    } });
                },
                .@"?" => {
                    const if_true = (try p.parseExpression(.comma)) orelse return null;
                    if (!try p.skip(.@":")) return p.failExpected(":");
                    const if_false = (try p.parseExpression(if (precedence == .comma) .comma else .after_comma)) orelse return null;
                    expression = try p.node(p.since(start), .{ .ternary = .{
                        .condition = expression,
                        .if_true = if_true,
                        .if_false = if_false,
                    } });
                },
                .@"," => {
                    var expressions: Nodes = .empty;
                    try expressions.append(p.arena, expression);
                    while (true) {
                        try expressions.append(p.arena, (try p.parseExpression(.after_comma)) orelse return null);
                        if (!try p.skip(.@",")) break;
                    }
                    expression = try p.node(p.since(start), .{ .comma = .{ .expressions = expressions.items } });
                },
                .@"." => {
                    if (try p.skipAnyWord()) {
                        const property = try p.name();
                        expression = try p.node(p.since(start), .{ .property_access = .{
                            .expression = expression,
                            .property = property,
                        } });
                    } else {
                        const following = (try p.parseExpression(found.tighter())) orelse return null;
                        if (following.data != .call) return p.fail(.identifier_expected, following.range, "");
                        expression = (try p.joinPropertyCall(start, expression, following)) orelse return null;
                    }
                    if (try p.skipIn(.template, .{ .tagged = true })) {
                        expression = (try p.parseTemplate(expression)) orelse return null;
                    } else {
                        expression = try p.maybeParseCall(expression, true);
                    }
                },
                else => {
                    // Assignments and powers go to the right.
                    const to_the_right = found == .assignment or found == .exponentiated;
                    const right = (try p.parseExpression(if (to_the_right) found else found.tighter())) orelse return null;
                    expression = try p.node(p.since(start), .{ .binary = .{
                        .operator = operator,
                        .left = expression,
                        .right = right,
                    } });
                },
            }
        }
        return expression;
    }

    fn parseTemplate(p: *Parser, tag: ?*Node) Error!?*Node {
        // at the first piece: (Expression '}' piece)*
        const start = if (tag) |before| before.range.start else p.token.start;
        const tagged = tag != null;
        var parts: std.ArrayList([]const u8) = .empty;
        var raw: std.ArrayList([]const u8) = .empty;
        var expressions: Nodes = .empty;
        while (true) {
            const text = p.token.value.text;
            try parts.append(p.arena, try p.cooked(tagged));
            try raw.append(p.arena, p.lexer.source[text.start..text.end]);
            if (!text.opens) break;
            try expressions.append(p.arena, (try p.parseExpression(.comma)) orelse return null);
            if (!try p.skip(.@"}")) return p.failExpected("}");
            _ = try p.next(.{ .in_template = true, .tagged = tagged });
        }
        return try p.node(p.since(start), .{ .template = .{
            .tag = tag,
            .parts = parts.items,
            .raw = raw.items,
            .expressions = expressions.items,
        } });
    }

    fn joinPropertyCall(p: *Parser, start: u32, expression: *Node, call: *Node) Error!?*Node {
        const callee = call.data.call.callee;
        switch (callee.data) {
            .identifier => call.data.call.callee = try p.node(p.since(start), .{ .property_access = .{
                .expression = expression,
                .property = callee,
            } }),
            .call => {
                call.data.call.callee = (try p.joinPropertyCall(start, expression, callee)) orelse return null;
                call.range = p.since(start);
            },
            else => return p.fail(.identifier_expected, call.range, ""),
        }
        return call;
    }

    /// The calls made of an expression, if any follow it.
    fn maybeParseCall(p: *Parser, callee: *Node, may_be_generic: bool) Error!*Node {
        var expression = callee;
        var generic = may_be_generic;
        while (true) {
            var type_arguments: ?[]const *Node = null;
            if (!try p.skip(.@"(")) {
                if (!generic) break;
                type_arguments = (try p.tryParseTypeArguments()) orelse break;
            }
            const arguments = (try p.parseArguments()) orelse break;
            expression = try p.node(p.since(expression.range.start), .{ .call = .{
                .callee = expression,
                .type_arguments = type_arguments,
                .arguments = arguments,
            } });
            generic = false;
        }
        return expression;
    }

    // Ends of statements

    /// A `;`, or a place where one may be left out.
    fn parseSemicolon(p: *Parser) Error!void {
        if (try p.skip(.@";")) return;
        const token = p.peek(.{});
        if (token.kind == .end_of_file or token.kind == .@"}" or token.on_new_line) return;
        try p.report(.unexpected_token, p.nextRange(), "");
    }

    /// Passes over the rest of a statement that could not be read.
    fn skipStatement(p: *Parser) Error!void {
        if (p.onNewLine()) _ = try p.next(.{}); // stepped back to the line before
        while (true) {
            const ahead = p.peek(.{});
            if (ahead.kind == .end_of_file or ahead.kind == .@";") {
                _ = try p.next(.{});
                break;
            }
            if (ahead.on_new_line) break;
            if ((try p.next(.{})).kind == .@"{") try p.skipBlock();
        }
    }

    fn skipBlock(p: *Parser) Error!void {
        // at '{' (or a template's '${'): … '}'
        var depths: std.ArrayList(u32) = .empty; // of the templates around
        var depth: u32 = 1;
        while (true) switch ((try p.next(.{})).kind) {
            .end_of_file => {
                try p.report(.expected, p.last(), "}");
                return;
            },
            .@"{" => depth += 1,
            .@"}" => {
                depth -= 1;
                if (depth > 0) continue;
                const outer = depths.pop() orelse return;
                _ = try p.next(.{ .in_template = true });
                if (p.token.value.text.opens) {
                    try depths.append(p.arena, outer);
                    depth = 1;
                } else depth = outer;
            },
            .template => if (p.token.value.text.opens) {
                try depths.append(p.arena, depth);
                depth = 1;
            },
            else => {},
        };
    }
};
