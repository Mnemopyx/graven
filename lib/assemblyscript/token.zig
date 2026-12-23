//! The tokens of AssemblyScript.
//!
//! Derived from AssemblyScript 0.28.21 (src/tokenizer.ts), Apache-2.0: see
//! LICENSE-asc.txt and NOTICE.md.

const std = @import("std");

/// One whole token: what it is, where it is, and its value. The text
/// between one token and the next is white space and comments only
/// (`trivia.zig` reads it), so the tokens of a source and the source
/// together hold everything in it.
pub const Token = struct {
    kind: Kind,
    /// Bytes of the source.
    start: u32,
    end: u32,
    /// A line break lies between the token before and this one.
    on_new_line: bool = false,
    /// The token was read, but something in it is wrong (an unterminated
    /// string, a bad escape, a misplaced separator).
    malformed: bool = false,
    /// The source ended inside this token, or in a block comment before
    /// it, where more text could still complete it: input being typed, not
    /// yet a mistake. (A quoted string cannot: it ends with its line.)
    unfinished: bool = false,
    value: Value = .none,

    pub const Value = union(enum) {
        none,
        /// A string or a piece of a template, as written: without its
        /// quotes, escapes unread (`Lexer.cook` reads them).
        text: Text,
        integer: u64,
        float: f64,
        regexp: Regexp,
    };

    pub const Text = struct {
        start: u32,
        end: u32,
        /// It holds a backslash, so cooking it gives another text.
        escapes: bool,
        /// A piece of a template that ends at `${`: an expression follows,
        /// then `}`, then the next piece.
        opens: bool = false,
    };

    pub const Regexp = struct {
        pattern_end: u32,
        /// It ends with a `/` (and then its flags).
        closed: bool,
    };

    pub fn slice(token: Token, source: []const u8) []const u8 {
        return source[token.start..token.end];
    }
};

/// How the parser reads the place it is at, given with each request for a
/// token: the same characters are different tokens in different places, and
/// only the grammar knows which. asc asks its tokenizer for the start of a
/// token and reads the rest itself; here the token comes back whole.
pub const Place = struct {
    /// What a word that is also a keyword is.
    words: Words = .keywords,
    /// A value may start here, so `/` begins a regular expression.
    operand: bool = false,
    /// A list of type arguments may close here, so `>` stands alone and
    /// `>>`, `>=` are not read.
    type_close: bool = false,
    /// Right after the `}` that ends an expression in a template: the
    /// template's next piece, up to `${` or the closing backtick.
    in_template: bool = false,
    /// The template has a tag, so bad escapes are kept as written.
    tagged: bool = false,

    pub const Words = enum {
        /// Every keyword is a keyword.
        keywords,
        /// A keyword that may also be a name (`type`, `from`, `get` …) is
        /// an identifier.
        prefer_names,
        /// Every word is an identifier (after a dot).
        names,
    };
};

pub const Kind = enum(u8) {
    // Keywords.
    abstract,
    as,
    async,
    await,
    @"break",
    case,
    @"catch",
    class,
    @"const",
    @"continue",
    constructor,
    debugger,
    declare,
    default,
    delete,
    do,
    @"else",
    @"enum",
    @"export",
    extends,
    false,
    finally,
    @"for",
    from,
    function,
    get,
    @"if",
    implements,
    import,
    in,
    instanceof,
    interface,
    is,
    keyof,
    let,
    module,
    namespace,
    new,
    null,
    of,
    override,
    package,
    private,
    protected,
    public,
    readonly,
    @"return",
    set,
    static,
    super,
    @"switch",
    this,
    throw,
    true,
    @"try",
    type,
    typeof,
    @"var",
    void,
    @"while",
    with,
    yield,

    // Punctuation.
    @"{",
    @"}",
    @"(",
    @")",
    @"[",
    @"]",
    @".",
    @"...",
    @";",
    @",",
    @"<",
    @">",
    @"<=",
    @">=",
    @"==",
    @"!=",
    @"===",
    @"!==",
    @"=>",
    @"+",
    @"-",
    @"**",
    @"*",
    @"/",
    @"%",
    @"++",
    @"--",
    @"<<",
    @">>",
    @">>>",
    @"&",
    @"|",
    @"^",
    @"!",
    @"~",
    @"&&",
    @"||",
    @"?",
    @":",
    @"=",
    @"+=",
    @"-=",
    @"*=",
    @"**=",
    @"/=",
    @"%=",
    @"<<=",
    @">>=",
    @">>>=",
    @"&=",
    @"|=",
    @"^=",
    @"@",

    // Literals and names.
    identifier,
    string,
    integer,
    float,
    /// A whole template without expressions, or its first piece.
    template,
    /// A template's further piece, after an expression's `}`.
    template_piece,
    regexp,

    // The rest.
    /// Characters no token starts with.
    invalid,
    end_of_file,
    /// Only from a lexer that stops at lines (`Lexer.lines`).
    end_of_line,

    pub fn isKeyword(kind: Kind) bool {
        return @backingInt(kind) <= @backingInt(Kind.yield);
    }

    /// A keyword that may also be a name.
    pub fn isAlsoName(kind: Kind) bool {
        return switch (kind) {
            .abstract,
            .as,
            .constructor,
            .declare,
            .delete,
            .from,
            .@"for",
            .get,
            .instanceof,
            .is,
            .keyof,
            .module,
            .namespace,
            .null,
            .readonly,
            .set,
            .type,
            .void,
            => true,
            else => false,
        };
    }

    /// A keyword's or an operator's text; null for the kinds that vary.
    pub fn text(kind: Kind) ?[]const u8 {
        return if (@backingInt(kind) < @backingInt(Kind.identifier)) @tagName(kind) else null;
    }

    /// The keyword a word is, if it is one.
    pub fn ofWord(word: []const u8) ?Kind {
        return keywords.get(word);
    }

    const keywords = blk: {
        const last = @backingInt(Kind.yield);
        var entries: [last + 1]struct { []const u8, Kind } = undefined;
        for (&entries, 0..) |*entry, i| {
            const kind: Kind = @fromBackingInt(@intCast(i));
            entry.* = .{ @tagName(kind), kind };
        }
        @setEvalBranchQuota(20_000);
        break :blk std.StaticStringMap(Kind).initComptime(entries);
    };
};
