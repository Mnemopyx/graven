//! Just enough XML to read Office Open XML parts (SpreadsheetML): a pull
//! reader over a whole document in memory giving start tags (with their
//! attributes as written), end tags and text; entities decoded on demand.
//! No DTDs, no namespaces resolved (prefixes are kept in names: compare
//! with `local`). Only std.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Token = union(enum) {
    /// `<name attrs>` or `<name attrs/>` (then `empty`).
    start: struct { name: []const u8, attrs: []const u8, empty: bool },
    end: []const u8,
    /// Text between tags, entities still in it (`decode`).
    text: []const u8,
};

pub const Reader = struct {
    src: []const u8,
    at: usize = 0,

    pub fn init(src: []const u8) Reader {
        return .{ .src = src };
    }

    /// The next token; null at the end (or where the XML is broken).
    pub fn next(r: *Reader) ?Token {
        const s = r.src;
        while (r.at < s.len) {
            if (s[r.at] != '<') {
                const from = r.at;
                const lt = std.mem.indexOfScalarPos(u8, s, from, '<') orelse s.len;
                r.at = lt;
                return .{ .text = s[from..lt] };
            }
            const rest = s[r.at..];
            if (std.mem.startsWith(u8, rest, "<?")) {
                r.at = skipPast(s, r.at, "?>") orelse return null;
                continue;
            }
            if (std.mem.startsWith(u8, rest, "<!--")) {
                r.at = skipPast(s, r.at, "-->") orelse return null;
                continue;
            }
            if (std.mem.startsWith(u8, rest, "<![CDATA[")) {
                const from = r.at + 9;
                const e = std.mem.indexOfPos(u8, s, from, "]]>") orelse return null;
                r.at = e + 3;
                return .{ .text = s[from..e] };
            }
            if (std.mem.startsWith(u8, rest, "<!")) {
                r.at = skipPast(s, r.at, ">") orelse return null;
                continue;
            }
            // A tag: its end is the first '>' outside quotes.
            var i = r.at + 1;
            var q: u8 = 0;
            while (i < s.len) : (i += 1) {
                const c = s[i];
                if (q != 0) {
                    if (c == q) q = 0;
                } else if (c == '"' or c == '\'') q = c else if (c == '>') break;
            }
            if (i >= s.len) return null;
            const inner = s[r.at + 1 .. i];
            r.at = i + 1;
            if (inner.len > 0 and inner[0] == '/') return .{ .end = std.mem.trim(u8, inner[1..], " \t\r\n") };
            const empty = inner.len > 0 and inner[inner.len - 1] == '/';
            const body = if (empty) inner[0 .. inner.len - 1] else inner;
            var n: usize = 0;
            while (n < body.len and !isSpace(body[n])) n += 1;
            return .{ .start = .{ .name = body[0..n], .attrs = body[n..], .empty = empty } };
        }
        return null;
    }

    /// Skips to just past the end of the element whose start tag was the
    /// last token (not empty).
    pub fn skipElement(r: *Reader) void {
        var depth: usize = 1;
        while (r.next()) |t| switch (t) {
            .start => |st| if (!st.empty) {
                depth += 1;
            },
            .end => {
                depth -= 1;
                if (depth == 0) return;
            },
            .text => {},
        };
    }
};

fn skipPast(s: []const u8, from: usize, end: []const u8) ?usize {
    const e = std.mem.indexOfPos(u8, s, from, end) orelse return null;
    return e + end.len;
}

fn isSpace(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\r' or c == '\n';
}

/// `name` without its namespace prefix (`x:row` → `row`).
pub fn local(name: []const u8) []const u8 {
    return if (std.mem.indexOfScalar(u8, name, ':')) |c| name[c + 1 ..] else name;
}

/// The raw value of attribute `name` in `attrs` (as written, entities
/// still in it), matched on its whole name (prefix included).
pub fn attr(attrs: []const u8, name: []const u8) ?[]const u8 {
    var i: usize = 0;
    while (i < attrs.len) {
        while (i < attrs.len and isSpace(attrs[i])) i += 1;
        const n0 = i;
        while (i < attrs.len and attrs[i] != '=' and !isSpace(attrs[i])) i += 1;
        const n = attrs[n0..i];
        while (i < attrs.len and (isSpace(attrs[i]) or attrs[i] == '=')) i += 1;
        if (i >= attrs.len) return null;
        const q = attrs[i];
        if (q != '"' and q != '\'') return null;
        const v0 = i + 1;
        const v1 = std.mem.indexOfScalarPos(u8, attrs, v0, q) orelse return null;
        i = v1 + 1;
        if (std.mem.eql(u8, n, name)) return attrs[v0..v1];
    }
    return null;
}

/// `text` with its entities (`&amp;` … and `&#n;`, `&#xh;`) decoded, in
/// `a` (or `text` itself when it holds none).
pub fn decode(a: Allocator, text: []const u8) Allocator.Error![]const u8 {
    if (std.mem.indexOfScalar(u8, text, '&') == null) return text;
    var out: std.ArrayList(u8) = try .initCapacity(a, text.len);
    var i: usize = 0;
    while (i < text.len) {
        const c = text[i];
        if (c != '&') {
            try out.append(a, c);
            i += 1;
            continue;
        }
        const semi = std.mem.indexOfScalarPos(u8, text, i, ';') orelse {
            try out.append(a, c);
            i += 1;
            continue;
        };
        const ent = text[i + 1 .. semi];
        const named = [_]struct { []const u8, u8 }{ .{ "amp", '&' }, .{ "lt", '<' }, .{ "gt", '>' }, .{ "quot", '"' }, .{ "apos", '\'' } };
        var done = false;
        for (named) |nm| if (std.mem.eql(u8, ent, nm[0])) {
            try out.append(a, nm[1]);
            done = true;
        };
        if (!done and ent.len > 1 and ent[0] == '#') {
            const cp = if (ent[1] == 'x' or ent[1] == 'X') std.fmt.parseInt(u21, ent[2..], 16) catch null else std.fmt.parseInt(u21, ent[1..], 10) catch null;
            if (cp) |x| {
                var b: [4]u8 = undefined;
                if (std.unicode.utf8Encode(x, &b)) |len| {
                    try out.appendSlice(a, b[0..len]);
                    done = true;
                } else |_| {}
            }
        }
        if (!done) {
            try out.appendSlice(a, text[i .. semi + 1]);
        }
        i = semi + 1;
    }
    return out.toOwnedSlice(a);
}

/// `text` escaped for XML text or a double-quoted attribute, onto `out`.
/// Control characters XML 1.0 cannot hold are dropped.
pub fn escape(a: Allocator, out: *std.ArrayList(u8), text: []const u8) Allocator.Error!void {
    for (text) |c| switch (c) {
        '&' => try out.appendSlice(a, "&amp;"),
        '<' => try out.appendSlice(a, "&lt;"),
        '>' => try out.appendSlice(a, "&gt;"),
        '"' => try out.appendSlice(a, "&quot;"),
        '\t', '\n', '\r' => try out.append(a, c),
        else => if (c >= 0x20) try out.append(a, c),
    };
}

test "xml: tags, attributes, text and entities" {
    const a = std.testing.allocator;
    var r: Reader = .init("<?xml version=\"1.0\"?><!-- x --><a k=\"1&amp;2\" j='>'><b/>t &lt;&#65;&#x42;<![CDATA[<c>]]></a>");
    const s = r.next().?.start;
    try std.testing.expectEqualStrings("a", s.name);
    try std.testing.expectEqualStrings("1&amp;2", attr(s.attrs, "k").?);
    try std.testing.expectEqualStrings(">", attr(s.attrs, "j").?);
    try std.testing.expect(r.next().?.start.empty);
    const t = try decode(a, r.next().?.text);
    defer a.free(t);
    try std.testing.expectEqualStrings("t <AB", t);
    try std.testing.expectEqualStrings("<c>", r.next().?.text);
    try std.testing.expectEqualStrings("a", r.next().?.end);
    try std.testing.expect(r.next() == null);
}
