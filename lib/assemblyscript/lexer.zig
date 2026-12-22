//! The lexer: pulls one whole token at a time out of a source.
//!
//! `Lexer` is the lexing context, a small plain value (the source and a
//! position). Each call of `next` reads one token, its value included, and
//! returns to the caller, who says what place in the grammar it is at
//! (`Place`). Nothing is read ahead or kept: to look ahead, or to step
//! back, copy the lexer.
//!
//!     var lexer: Lexer = .init(source);
//!     const before = lexer;
//!     const token = lexer.next(.{}, &problems);
//!     lexer = before; // the token is unread
//!
//! What is a token, and what is wrong with one, is asc's, its oddities
//! included (each is marked "asc:"); the shape is not: asc's tokenizer
//! returns the start of a literal and the parser calls back to read it.
//!
//! Derived from AssemblyScript 0.28.21 (src/tokenizer.ts), Apache-2.0: see
//! LICENSE-asc.txt and NOTICE.md.

const std = @import("std");
const unicode = @import("unicode.zig");
const diagnostics = @import("diagnostics.zig");
const token_zig = @import("token.zig");

const Code = diagnostics.Code;
const Problems = diagnostics.Problems;
const Token = token_zig.Token;
const Kind = token_zig.Kind;
const Place = token_zig.Place;

pub const Lexer = struct {
    /// UTF-8; bytes that are not are invalid characters, one by one.
    source: []const u8,
    /// Where the next token's leading trivia starts.
    pos: u32 = 0,
    /// Return at the end of each line too, with an `.end_of_line` token
    /// (the line break itself). A comment or template that goes on past the
    /// source's last line comes back `unfinished`: read it again from its
    /// start once there is more. Line breaks inside either end no line.
    lines: bool = false,

    pub fn init(source: []const u8) Lexer {
        std.debug.assert(source.len < std.math.maxInt(u32));
        return .{ .source = source };
    }

    /// The next token, `.end_of_file` from the end on. A character that
    /// starts no token comes back as an `.invalid` token, so nothing is
    /// passed over in silence. Problems go to `problems` when given.
    pub fn next(lexer: *Lexer, place: Place, problems: ?*Problems) Token {
        var s: Scan = .{ .source = lexer.source, .pos = lexer.pos, .problems = problems };
        if (place.in_template) {
            const start = s.pos;
            const text = s.string('`', place.tagged, null);
            return lexer.finish(&s, start, false, .template_piece, .{ .text = text });
        }
        const after_break = lexer.lines and s.pos > 0 and
            (s.source[s.pos - 1] == '\n' or s.source[s.pos - 1] == '\r');
        const on_new_line = s.trivia(lexer.lines) or after_break;
        const start = s.pos;
        // Trivia ends at a line break only when stopping at them.
        if (s.byte(start) == '\n' or s.byte(start) == '\r') {
            s.pos += if (s.byte(start) == '\r' and s.byte(start + 1) == '\n') 2 else 1;
            return lexer.finish(&s, start, on_new_line, .end_of_line, .none);
        }
        const read = s.token(place);
        return lexer.finish(&s, start, on_new_line, read.kind, read.value);
    }

    fn finish(lexer: *Lexer, s: *const Scan, start: u32, on_new_line: bool, kind: Kind, value: Token.Value) Token {
        lexer.pos = s.pos;
        return .{
            .kind = kind,
            .start = start,
            .end = s.pos,
            .on_new_line = on_new_line,
            .malformed = s.malformed,
            .unfinished = s.unfinished,
            .value = value,
        };
    }

    /// A string's or a template piece's text with its escapes read, added
    /// to `out`. Its problems were reported when the token was read. Half
    /// of a surrogate pair on its own is kept as three bytes (WTF-8).
    pub fn cook(
        source: []const u8,
        text: Token.Text,
        tagged: bool,
        gpa: std.mem.Allocator,
        out: *std.ArrayList(u8),
    ) std.mem.Allocator.Error!void {
        if (!text.escapes) return out.appendSlice(gpa, source[text.start..text.end]);
        var s: Scan = .{ .source = source[0..text.end], .pos = text.start };
        var cooked: Cooked = .{ .gpa = gpa, .out = out };
        while (s.pos < text.end) {
            const run = s.pos;
            while (s.pos < text.end and source[s.pos] != '\\') s.pos += 1;
            cooked.bytes(source[run..s.pos]);
            if (s.pos < text.end) s.escape(tagged, &cooked);
        }
        if (cooked.failed) return error.OutOfMemory;
    }
};

const Cooked = struct {
    gpa: std.mem.Allocator,
    out: *std.ArrayList(u8),
    failed: bool = false,

    fn bytes(c: *Cooked, text: []const u8) void {
        c.out.appendSlice(c.gpa, text) catch {
            c.failed = true;
        };
    }

    /// One character, or one half of a surrogate pair: a low half after a
    /// high one makes the pair's character.
    fn point(c: *Cooked, value: u21) void {
        var buf: [4]u8 = undefined;
        if (value >= 0xDC00 and value <= 0xDFFF) {
            const had = c.out.items;
            if (had.len >= 3 and had[had.len - 3] == 0xED and had[had.len - 2] >= 0xA0 and had[had.len - 2] <= 0xAF) {
                const high = 0xD000 | @as(u21, had[had.len - 2] & 0x3F) << 6 | (had[had.len - 1] & 0x3F);
                c.out.items.len -= 3;
                const both = 0x10000 + ((high - 0xD800) << 10) + (value - 0xDC00);
                const n = std.unicode.utf8Encode(both, &buf) catch unreachable;
                return c.bytes(buf[0..n]);
            }
        }
        const n = std.unicode.wtf8Encode(value, &buf) catch return;
        c.bytes(buf[0..n]);
    }
};

/// One token being read.
const Scan = struct {
    source: []const u8,
    pos: u32,
    problems: ?*Problems = null,
    malformed: bool = false,
    unfinished: bool = false,

    fn end(s: *const Scan) u32 {
        return @intCast(s.source.len);
    }

    /// The byte at `at`; 0 past the end (and for a NUL, which no token
    /// holds outside strings).
    fn byte(s: *const Scan, at: u32) u8 {
        return if (at < s.source.len) s.source[at] else 0;
    }

    fn report(s: *Scan, code: Code, from: u32, to: u32, arg: []const u8) void {
        s.malformed = true;
        if (s.problems) |problems| problems.add(.{ .code = code, .start = from, .end = to, .arg = arg });
    }

    const Character = struct { value: u21, len: u3 };

    fn character(s: *const Scan, at: u32) Character {
        const bad: Character = .{ .value = std.unicode.replacement_character, .len = 1 };
        const first = s.source[at];
        if (first < 0x80) return .{ .value = first, .len = 1 };
        const len = std.unicode.utf8ByteSequenceLength(first) catch return bad;
        if (at + len > s.source.len) return bad;
        const value = std.unicode.utf8Decode(s.source[at..][0..len]) catch return bad;
        return .{ .value = value, .len = len };
    }

    /// Passes white space and comments, up to a line break between them if
    /// `lines`; whether a line break was among them.
    fn trivia(s: *Scan, lines: bool) bool {
        if (s.pos == 0) {
            if (std.mem.startsWith(u8, s.source, "\u{FEFF}")) s.pos = 3;
            if (std.mem.startsWith(u8, s.source[s.pos..], "#!")) {
                while (s.pos < s.end() and s.source[s.pos] != '\n') s.pos += 1;
            }
        }
        var broke = false;
        while (s.pos < s.end()) {
            const c = s.character(s.pos);
            // asc: U+2028 and U+2029 break lines in comments and end strings,
            // but between tokens they are invalid characters.
            if (c.value == '\n' or c.value == '\r') {
                if (lines) break;
                broke = true;
                s.pos += c.len;
            } else if (unicode.isWhiteSpace(c.value)) {
                s.pos += c.len;
            } else if (c.value == '/' and s.byte(s.pos + 1) == '/') {
                while (s.pos < s.end() and s.source[s.pos] != '\n') {
                    const inside = s.character(s.pos);
                    if (unicode.isLineBreak(inside.value)) broke = true;
                    s.pos += inside.len;
                }
            } else if (c.value == '/' and s.byte(s.pos + 1) == '*') {
                s.pos += 1;
                while (true) {
                    s.pos += 1;
                    if (s.pos >= s.end()) {
                        s.pos = s.end();
                        const malformed = s.malformed;
                        s.report(.expected, s.pos, s.pos, "*/");
                        s.unfinished = true;
                        s.malformed = malformed; // the comment is, not the token after it
                        break;
                    }
                    if (s.source[s.pos] == '*' and s.byte(s.pos + 1) == '/') {
                        s.pos += 2;
                        break;
                    }
                    // Continuation bytes decode as nothing of note.
                    if (unicode.isLineBreak(s.character(s.pos).value)) broke = true;
                }
            } else break;
        }
        return broke;
    }

    const Read = struct { kind: Kind, value: Token.Value = .none };

    fn token(s: *Scan, place: Place) Read {
        if (s.pos >= s.end()) return .{ .kind = .end_of_file };
        const start = s.pos;
        switch (s.source[s.pos]) {
            '"', '\'' => |quote| {
                s.pos += 1;
                return .{ .kind = .string, .value = .{ .text = s.string(quote, false, null) } };
            },
            '`' => {
                s.pos += 1;
                return .{ .kind = .template, .value = .{ .text = s.string('`', place.tagged, null) } };
            },
            '0'...'9' => return s.number(),
            '.' => if (std.ascii.isDigit(s.byte(s.pos + 1))) {
                return s.number();
            },
            // asc: `/=` is always the operator, also where a value may start.
            '/' => if (place.operand and s.byte(s.pos + 1) != '=') {
                return .{ .kind = .regexp, .value = .{ .regexp = s.regexp() } };
            },
            '>' => if (place.type_close) {
                s.pos += 1;
                return .{ .kind = .@">" };
            },
            else => {},
        }
        if (operator(s.source[s.pos..])) |kind| {
            s.pos += @intCast(@tagName(kind).len);
            return .{ .kind = kind };
        }
        const first = s.character(s.pos);
        if (unicode.isIdentifierStart(first.value)) {
            s.word();
            const text = s.source[start..s.pos];
            if (place.words != .names) if (Kind.ofWord(text)) |kind| {
                if (place.words == .keywords or !kind.isAlsoName()) return .{ .kind = kind };
            };
            return .{ .kind = .identifier };
        }
        s.pos += first.len;
        s.report(.invalid_character, start, s.pos, "");
        return .{ .kind = .invalid };
    }

    fn word(s: *Scan) void {
        while (s.pos < s.end()) {
            const c = s.character(s.pos);
            if (!unicode.isIdentifierPart(c.value)) break;
            s.pos += c.len;
        }
    }

    // Strings

    /// A string's or template's text from after its opening to after its
    /// closing (or `${`).
    fn string(s: *Scan, quote: u8, tagged: bool, cooked: ?*Cooked) Token.Text {
        var text: Token.Text = .{ .start = s.pos, .end = undefined, .escapes = false };
        // Not asc's: it reports from the last escape on.
        const opening = s.pos -| 1;
        while (true) {
            if (s.pos >= s.end()) {
                text.end = s.end();
                s.unfinished = quote == '`';
                s.report(.unterminated_string_literal, opening, s.end(), "");
                break;
            }
            const c = s.source[s.pos];
            if (c == quote) {
                text.end = s.pos;
                s.pos += 1;
                break;
            }
            if (c == '\\') {
                text.escapes = true;
                s.escape(tagged, cooked);
                continue;
            }
            if (quote == '`') {
                if (c == '$' and s.byte(s.pos + 1) == '{') {
                    text.end = s.pos;
                    text.opens = true;
                    s.pos += 2;
                    break;
                }
                s.pos += 1;
                continue;
            }
            const whole = s.character(s.pos);
            if (unicode.isLineBreak(whole.value)) {
                text.end = s.pos;
                s.report(.unterminated_string_literal, opening, s.pos, "");
                break;
            }
            s.pos += whole.len;
        }
        return text;
    }

    /// At `\`: one escape sequence. In a tagged template a bad one is kept
    /// as written and is no problem.
    fn escape(s: *Scan, tagged: bool, cooked: ?*Cooked) void {
        const start = s.pos;
        s.pos += 1;
        if (s.pos >= s.end()) {
            return s.report(.unexpected_end_of_text, s.end(), s.end(), "");
        }
        const c = s.character(s.pos);
        s.pos += c.len;
        const plain: u21 = switch (c.value) {
            '0' => if (tagged and std.ascii.isDigit(s.byte(s.pos))) {
                s.pos += 1;
                return s.asWritten(start, cooked);
            } else 0,
            'b' => 0x08,
            't' => '\t',
            'n' => '\n',
            'v' => 0x0B,
            'f' => 0x0C,
            'r' => '\r',
            'u' => if (s.byte(s.pos) == '{') {
                s.pos += 1;
                return s.extendedEscape(start, tagged, cooked);
            } else return s.hexEscape(4, start, tagged, cooked),
            'x' => return s.hexEscape(2, start, tagged, cooked),
            // A line break after the backslash continues the line.
            '\r' => {
                if (s.byte(s.pos) == '\n') s.pos += 1;
                return;
            },
            '\n', 0x2028, 0x2029 => return,
            else => c.value,
        };
        if (cooked) |out| out.point(plain);
    }

    fn asWritten(s: *const Scan, start: u32, cooked: ?*Cooked) void {
        if (cooked) |out| out.bytes(s.source[start..s.pos]);
    }

    /// `\xDD` and `\uDDDD`, from after the letter.
    fn hexEscape(s: *Scan, length: u3, start: u32, tagged: bool, cooked: ?*Cooked) void {
        var value: u21 = 0;
        for (0..length) |_| {
            if (s.pos >= s.end()) {
                if (tagged) return s.asWritten(start, cooked);
                return s.report(.unexpected_end_of_text, s.pos, s.pos, "");
            }
            const c = s.character(s.pos);
            const digit = if (c.value < 0x80) std.fmt.charToDigit(@intCast(c.value), 16) catch null else null;
            value = value << 4 | (digit orelse {
                if (tagged) return s.asWritten(start, cooked);
                // asc: the character that is no digit is passed too, even
                // the closing quote.
                s.pos += c.len;
                return s.report(.hexadecimal_digit_expected, s.pos - c.len, s.pos, "");
            });
            s.pos += 1;
        }
        if (cooked) |out| out.point(value);
    }

    /// `\u{D…}`, from after the brace.
    fn extendedEscape(s: *Scan, start: u32, tagged: bool, cooked: ?*Cooked) void {
        const from = s.pos;
        const value = s.radix(16);
        var valid = true;
        if (value > 0x10FFFF) {
            if (!tagged) s.report(.an_extended_unicode_escape_value_must_be_between_0x0_and_0x10ffff_inclusive, from, s.pos, "");
            valid = false;
        }
        if (s.pos >= s.end()) {
            if (!tagged) s.report(.unexpected_end_of_text, from, s.end(), "");
            valid = false;
        } else if (s.source[s.pos] == '}') {
            s.pos += 1;
        } else {
            if (!tagged) s.report(.unterminated_unicode_escape_sequence, from, s.pos, "");
            valid = false;
        }
        if (valid) {
            if (cooked) |out| out.point(@intCast(value));
        } else if (tagged) s.asWritten(start, cooked);
    }

    // Regular expressions

    /// At `/`: the pattern, the closing `/` and the flags.
    fn regexp(s: *Scan) Token.Regexp {
        s.pos += 1;
        const start = s.pos;
        // asc: an escaped backslash still escapes the character after it,
        // so `/\\/` is unterminated.
        var escaped = false;
        while (true) {
            if (s.pos >= s.end()) {
                s.report(.unterminated_regular_expression_literal, start, s.end(), "");
                return .{ .pattern_end = s.pos, .closed = false };
            }
            const c = s.character(s.pos);
            if (c.value == '\\') {
                s.pos += 1;
                escaped = true;
                continue;
            }
            if (!escaped and c.value == '/') break;
            if (unicode.isLineBreak(c.value)) {
                s.report(.unterminated_regular_expression_literal, start, s.pos, "");
                return .{ .pattern_end = s.pos, .closed = false };
            }
            s.pos += c.len;
            escaped = false;
        }
        const pattern_end = s.pos;
        s.pos += 1;
        const flags = s.pos;
        s.word();
        var seen: [3]bool = @splat(false);
        for (s.source[flags..s.pos]) |c| {
            const at = std.mem.indexOfScalar(u8, "gim", c);
            if (at != null and !seen[at.?]) {
                seen[at.?] = true;
            } else {
                s.report(.invalid_regular_expression_flags, flags, s.pos, "");
                break;
            }
        }
        return .{ .pattern_end = pattern_end, .closed = true };
    }

    // Numbers

    fn number(s: *Scan) Read {
        const read: Read = if (s.isInteger())
            .{ .kind = .integer, .value = .{ .integer = s.integer() } }
        else
            .{ .kind = .float, .value = .{ .float = s.float() } };
        // asc: looks at one UTF-16 unit, so a letter past U+FFFF goes unseen.
        const after = if (s.pos < s.end()) s.character(s.pos).value else 0;
        if (after <= 0xFFFF and unicode.isIdentifierStart(after)) {
            s.report(.an_identifier_or_keyword_cannot_immediately_follow_a_numeric_literal, s.pos, s.pos, "");
        }
        return read;
    }

    fn isInteger(s: *const Scan) bool {
        // asc: looks for the radix letter one character too far (`0.x` is
        // an integer and then `.x`); a real one ends the digits below.
        if (s.byte(s.pos) == '0' and s.pos + 1 < s.end()) switch (s.byte(s.pos + 2) | 32) {
            'x', 'b', 'o' => return true,
            else => {},
        };
        for (s.source[s.pos..]) |c| switch (c) {
            '.', 'e', 'E' => return false,
            '_', '0'...'9' => {},
            else => return true,
        };
        return true;
    }

    fn integer(s: *Scan) u64 {
        if (s.pos + 2 < s.end() and s.source[s.pos] == '0') {
            const base: ?u8 = switch (s.source[s.pos + 1] | 32) {
                'x' => 16,
                'b' => 2,
                'o' => 8,
                else => null,
            };
            if (base) |b| {
                s.pos += 2;
                return s.radix(b);
            }
            if (s.source[s.pos + 1] >= '0' and s.source[s.pos + 1] <= '7') {
                const start = s.pos;
                s.pos += 1;
                const value = s.radix(8);
                s.report(.octal_literals_are_not_allowed_in_strict_mode, start, s.pos, "");
                return value;
            }
        }
        return s.radix(10);
    }

    /// Digits and separators in a base, from after its prefix.
    fn radix(s: *Scan, base: u8) u64 {
        const start = s.pos;
        // Where a separator would be misplaced: at the start, or after one.
        var separated = start;
        var value: u64 = 0;
        var overflow = false;
        while (s.pos < s.end()) : (s.pos += 1) {
            const c = s.source[s.pos];
            if (c == '_') {
                if (separated == s.pos) {
                    s.report(if (separated == start)
                        .numeric_separators_are_not_allowed_here
                    else
                        .multiple_consecutive_numeric_separators_are_not_permitted, s.pos, s.pos, "");
                } else if (base == 10 and s.pos - 1 == start and s.source[start] == '0') {
                    s.report(.numeric_separators_are_not_allowed_here, s.pos, s.pos, "");
                }
                separated = s.pos + 1;
                continue;
            }
            const digit = std.fmt.charToDigit(c, base) catch break;
            const more = value *% base +% digit;
            // asc: a wrapped value is only seen when it got smaller
            // (compared signed in binary).
            if (if (base == 2) @as(i64, @bitCast(value)) > @as(i64, @bitCast(more)) else value > more) overflow = true;
            value = more;
        }
        const prefix: u32 = if (base == 10) 0 else 2;
        const none = s.pos == start;
        if (none) {
            s.report(switch (base) {
                2 => .binary_digit_expected,
                8 => .octal_digit_expected,
                16 => .hexadecimal_digit_expected,
                else => .digit_expected,
            }, start, start, "");
        } else if (separated == s.pos) {
            s.report(.numeric_separators_are_not_allowed_here, separated - 1, separated - 1, "");
        }
        if (overflow and (base == 16 or (!none and separated != s.pos))) {
            s.report(.literal_does_not_fit_into_i64_or_u64_types, start -| prefix, s.pos, s.source[start -| prefix..s.pos]);
        }
        return value;
    }

    fn float(s: *Scan) f64 {
        const start = s.pos;
        var separators = s.digits(false);
        if (s.byte(s.pos) == '.') {
            s.pos += 1;
            separators += s.digits(true);
        }
        var mantissa_end = s.pos;
        if (s.byte(s.pos) | 32 == 'e') {
            s.pos += 1;
            const sign = s.byte(s.pos);
            if (sign == '-' or (sign == '+' and std.ascii.isDigit(s.byte(s.pos + 1)))) s.pos += 1;
            const from = s.pos;
            separators += s.digits(true);
            if (std.mem.indexOfAny(u8, s.source[from..s.pos], "0123456789") != null) mantissa_end = s.pos;
        }
        // An exponent without digits is not part of the value.
        const text = s.source[start..mantissa_end];
        if (separators == 0) return parse(text);
        var buffer: [256]u8 = undefined;
        if (text.len <= buffer.len) return parse(without(text, &buffer));
        const long = std.heap.page_allocator.alloc(u8, text.len) catch return std.math.nan(f64);
        defer std.heap.page_allocator.free(long);
        return parse(without(text, long));
    }

    fn without(text: []const u8, buffer: []u8) []const u8 {
        var n: usize = 0;
        for (text) |c| if (c != '_') {
            buffer[n] = c;
            n += 1;
        };
        return buffer[0..n];
    }

    fn parse(text: []const u8) f64 {
        return std.fmt.parseFloat(f64, text) catch std.math.nan(f64);
    }

    /// One run of a float's digits; how many separators it holds.
    fn digits(s: *Scan, zero_first: bool) u32 {
        const start = s.pos;
        var separated = start;
        var count: u32 = 0;
        while (s.pos < s.end()) : (s.pos += 1) {
            const c = s.source[s.pos];
            if (c == '_') {
                if (separated == s.pos) {
                    s.report(if (separated == start)
                        .numeric_separators_are_not_allowed_here
                    else
                        .multiple_consecutive_numeric_separators_are_not_permitted, s.pos, s.pos, "");
                } else if (!zero_first and s.pos - 1 == start and s.source[start] == '0') {
                    s.report(.numeric_separators_are_not_allowed_here, s.pos, s.pos, "");
                }
                separated = s.pos + 1;
                count += 1;
            } else if (!std.ascii.isDigit(c)) break;
        }
        if (s.pos != start and separated == s.pos) {
            s.report(.numeric_separators_are_not_allowed_here, separated - 1, separated - 1, "");
        }
        return count;
    }
};

/// The longest operator or bracket `text` starts with.
fn operator(text: []const u8) ?Kind {
    const first = @backingInt(Kind.@"{");
    const last = @backingInt(Kind.@"@");
    var best: ?Kind = null;
    var best_len: usize = 0;
    inline for (first..last + 1) |i| {
        const kind: Kind = @fromBackingInt(@intCast(i));
        const name = @tagName(kind);
        if (name.len > best_len and std.mem.startsWith(u8, text, name)) {
            best = kind;
            best_len = name.len;
        }
    }
    return best;
}
