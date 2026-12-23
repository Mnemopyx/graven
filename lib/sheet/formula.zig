//! Formula text read into Castle's tree (Mnemopyx, 2026-12-22: "Formulas
//! should be parsed by Graven formula support and the resulting AST
//! injected into Castle"). Castle sees no text and no references: a
//! formula's cells, ranges and texts are its tree's numbered inputs
//! (`Read`), what its lookups start from are numbers too (`bases`).
//!
//! The syntax is a spreadsheet's (a leading `=` or none):
//!
//!     numbers       3, 2.5, 1e-3, with a unit: 2in, 5 mm, 30°
//!     text          "big" ("" for a quote)
//!     booleans      TRUE, FALSE
//!     arithmetic    + - * / ^ (right-associative), unary - and +
//!     comparisons   = == <> != < <= > >=   (lower than arithmetic)
//!     references    whatever the provider recognises: A1, $B$2, A1:C9,
//!                   B:D, Sheet.B2, Row.Column
//!     functions     `functions`; names in any case, arguments between
//!                   commas or semicolons
//!     names         a binding's `n`, `u` and `em` (`Options.names`)
//!
//! Angles are degrees. Nothing is worked out while parsing. A formula's
//! text is printed again from its references' places in it (`calc.zig`),
//! never from the tree.

const std = @import("std");
const castle = @import("graven_castle");
const live = @import("zparades").zliveval;
const Allocator = std.mem.Allocator;
const NodeId = castle.tree.NodeId;
const Node = castle.tree.Node;

/// What the formula's tree has as its input `k`: `Parsed.reads[k]`.
/// References are the provider's (`live.Ref`); a kept formula's, indices
/// into its targets (`Parsed.mapped`).
pub const Read = union(enum) {
    cell: live.Ref,
    /// A text written in the formula.
    text: []const u8,
    /// A range: every cell of it, or only those with something in them.
    range: live.Ref,
    cells: live.Ref,
    name: Name,
};

/// The names a binding's formula may read: the number of the tile it is
/// worked out for; a length its owner names so (a track's pitch); its
/// owner's text size.
pub const Name = enum {
    n,
    u,
    em,

    fn typeOf(n: Name) castle.tree.Type {
        return if (n == .n) .num else .len;
    }
};

pub const Parsed = struct {
    tree: castle.Tree,
    /// The tree's inputs, in order.
    reads: []const Read,
    /// What its lookups start from: their `base`.
    bases: []const live.Ref,
    /// The unit its result is shown in, where it keeps one (Mnemopyx,
    /// 2026-12-21: values keep the unit they were given): a literal's own;
    /// a sum's, difference's, min's or max's left operand's (else its
    /// right's); a product's or quotient's operand that is a length or an
    /// angle (by a plain number); an IF's first branch's; a reduction's
    /// first item's; a cell's formula's. Null: mm or degrees, or a plain
    /// value.
    unit: ?live.LitUnit,

    /// A copy in `a`, nothing shared.
    pub fn copy(p: *const Parsed, a: Allocator) Allocator.Error!Parsed {
        const reads = try a.dupe(Read, p.reads);
        for (reads) |*r| if (r.* == .text) {
            r.text = try a.dupe(u8, r.text);
        };
        return .{ .tree = try p.tree.clone(a), .reads = reads, .bases = try a.dupe(live.Ref, p.bases), .unit = p.unit };
    }

    /// The same tree, its reads and bases copied to `a`.
    pub fn copyReads(p: *const Parsed, a: Allocator) Allocator.Error!Parsed {
        // The texts are the formula's own: they last as long as its tree.
        return .{ .tree = p.tree, .reads = try a.dupe(Read, p.reads), .bases = try a.dupe(live.Ref, p.bases), .unit = p.unit };
    }

    /// Whether it can have a value: not when the kinds in it never go
    /// together (a length plus an angle).
    pub fn hasValue(p: *const Parsed) bool {
        return p.tree.typeOf(p.tree.root.?) != .invalid;
    }

    /// Whether anything in it works element by element (`A1:A3*2`).
    pub fn hasArrays(p: *const Parsed) bool {
        for (p.tree.nodes.items(.node), p.tree.nodes.items(.type)) |n, t| switch (n) {
            .unary, .binary, .select => if (t == .array) return true,
            else => {},
        };
        return false;
    }

    /// It made a graph in `b`, for zliveval to run where no Wasm engine is
    /// (`calc.Snippet`).
    pub fn graph(p: *const Parsed, b: *live.Builder) Allocator.Error!live.Expr {
        const made = try b.gpa.alloc(live.Expr, p.tree.nodes.len);
        defer b.gpa.free(made);
        const of = struct {
            fn f(m: []const live.Expr, n: NodeId) live.Expr {
                return m[@intFromEnum(n)];
            }
        }.f;
        // Operands come before what uses them.
        for (p.tree.nodes.items(.node), made) |n, *e| e.* = switch (n) {
            .num => |x| b.num(x),
            .len => |x| b.len(x),
            .ang => |x| b.deg(x),
            .bool => |x| b.boolean(x),
            .input => |i| switch (p.reads[i.k]) {
                .cell => |r| b.refValue(r, .{}),
                .text => |t| b.text(t),
                .name => |name| nameParam(b, name).value(),
                .range, .cells => unreachable,
            },
            .range, .cells => |k| switch (p.reads[k]) {
                .range, .cells => |r| b.range(r, .{}),
                else => unreachable,
            },
            .unary => |u| switch (u.op) {
                inline else => |op| @field(live.Builder, @tagName(op))(b, of(made, u.x)),
            },
            .binary => |o| switch (o.op) {
                .@"and" => b.and_(of(made, o.x), of(made, o.y)),
                .@"or" => b.or_(of(made, o.x), of(made, o.y)),
                inline else => |op| @field(live.Builder, @tagName(op))(b, of(made, o.x), of(made, o.y)),
            },
            .select => |s| b.cond(of(made, s.c), of(made, s.a), of(made, s.b)),
            .reduce => |r| blk: {
                const ids = p.tree.items(r);
                const items = try b.gpa.alloc(live.Expr, ids.len);
                defer b.gpa.free(items);
                for (ids, items) |id, *x| x.* = of(made, id);
                break :blk b.reduce(switch (r.op) {
                    inline else => |op| @field(live.Reduce, @tagName(op)),
                }, items);
            },
            .lookup => |l| blk: {
                const a = of(made, l.a);
                // Something that is no cell: `#REF!`.
                const from = if (l.base) |k| (if (b.provider.?.isRange(p.bases[k])) b.range(p.bases[k], .{}) else b.refValue(p.bases[k], .{})) else b.num(0);
                break :blk switch (l.kind) {
                    .index => if (l.c) |c| b.index(from, a, of(made, c)) else b.index(from, a, null),
                    .offset => b.offset(from, a, of(made, l.c.?)),
                    .indirect => b.indirect(a),
                };
            },
        };
        if (b.failure()) |err| if (err == error.OutOfMemory) return error.OutOfMemory;
        return of(made, p.tree.root.?);
    }

    /// The parameter a name is read as in a `graph` (a name no reference
    /// can have).
    pub fn nameParam(b: *live.Builder, n: Name) live.Param {
        return switch (n) {
            .n => b.number("#n"),
            .u => b.length("#u"),
            .em => b.length("#em"),
        };
    }

    /// The same with each reference `r` made `map.of(r)`, the lists copied
    /// to `a` (the tree and texts shared).
    pub fn mapped(p: *const Parsed, a: Allocator, map: anytype) Allocator.Error!Parsed {
        const reads = try a.dupe(Read, p.reads);
        for (reads) |*r| switch (r.*) {
            .cell, .range, .cells => |*x| x.* = try map.of(x.*),
            .text, .name => {},
        };
        const bases = try a.dupe(live.Ref, p.bases);
        for (bases) |*x| x.* = try map.of(x.*);
        return .{ .tree = p.tree, .reads = reads, .bases = bases, .unit = p.unit };
    }
};

pub const Error = Allocator.Error || error{
    /// Text that is not a formula.
    Syntax,
    /// A name that is nothing here, or a function that does not exist (or
    /// not with that many arguments).
    UnknownName,
    /// More than Castle takes.
    TooLarge,
};

pub const Options = struct {
    /// What references mean.
    provider: live.Provider,
    /// The unit a symbol after a number is, or null.
    unit: *const fn (symbol: []const u8) ?live.LitUnit,
    /// Whether a binding's names mean something (`Name`).
    names: bool = false,
};

/// Reads `text`, everything made in `a` (an arena: nothing is freed on an
/// error).
pub fn parse(a: Allocator, text: []const u8, o: Options) Error!Parsed {
    var p: Parser = .{ .a = a, .s = text, .o = o };
    p.space();
    _ = p.eat("=");
    const v = try p.compare();
    p.space();
    if (p.i != p.s.len) return error.Syntax;
    const root = try p.node(v);
    p.t.finish(root) catch unreachable;
    return .{ .tree = p.t, .reads = p.reads.items, .bases = p.bases.items, .unit = p.unitOf(root) };
}

const ops1 = std.StaticStringMapWithEql(castle.tree.Unary, std.static_string_map.eqlAsciiIgnoreCase).initComptime(.{
    .{ "sqrt", .sqrt },   .{ "abs", .abs },   .{ "sin", .sin },     .{ "cos", .cos },   .{ "tan", .tan },
    .{ "asin", .asin },   .{ "acos", .acos }, .{ "atan", .atan },   .{ "exp", .exp },   .{ "ln", .ln },
    .{ "floor", .floor }, .{ "ceil", .ceil }, .{ "round", .round }, .{ "not", .not },
});
const ops2 = std.StaticStringMapWithEql(castle.tree.Binary, std.static_string_map.eqlAsciiIgnoreCase).initComptime(.{
    .{ "atan2", .atan2 }, .{ "pow", .pow }, .{ "mod", .mod },
});
/// Joined left to right, two or more.
const joins = std.StaticStringMapWithEql(castle.tree.Binary, std.static_string_map.eqlAsciiIgnoreCase).initComptime(.{
    .{ "and", .@"and" }, .{ "or", .@"or" },
});
const reductions = std.StaticStringMapWithEql(castle.tree.Reduce, std.static_string_map.eqlAsciiIgnoreCase).initComptime(.{
    .{ "sum", .sum }, .{ "product", .product }, .{ "average", .average }, .{ "count", .count }, .{ "min", .min }, .{ "max", .max },
});
const others = [_][]const u8{ "if", "index", "offset", "indirect", "sumproduct" };

/// The functions a formula may call (for completion while typing).
pub const functions = ops1.keys() ++ ops2.keys() ++ joins.keys() ++ reductions.keys() ++ others;

/// Whether `s[i]` continues a name: a letter, digit or underscore, or a
/// '.' followed by a letter or underscore (dotted names).
fn nameChar(s: []const u8, i: usize) bool {
    const c = s[i];
    if (std.ascii.isAlphanumeric(c) or c == '_') return true;
    return c == '.' and i + 1 < s.len and (std.ascii.isAlphabetic(s[i + 1]) or s[i + 1] == '_');
}

/// Whether `s[i]` may stand in a unit's symbol: a letter, `°`, `µ`, `μ`,
/// `′`, `″` (their UTF-8 bytes) or a `/` or digit after the first
/// (`mm/min`, `mm2`).
fn unitChar(s: []const u8, i: usize, first: bool) bool {
    const c = s[i];
    if (std.ascii.isAlphabetic(c) or c >= 0x80) return true;
    return !first and (std.ascii.isDigit(c) or c == '/');
}

fn is(name: []const u8, want: []const u8) bool {
    return std.ascii.eqlIgnoreCase(name, want);
}

/// How deep brackets, calls and signs may nest.
const max_nesting = 256;

const Parser = struct {
    a: Allocator,
    s: []const u8,
    i: usize = 0,
    o: Options,
    nested: u32 = 0,
    t: castle.Tree = .{},
    /// Each node's unit (`Parsed.unit`).
    units: std.ArrayList(?live.LitUnit) = .empty,
    reads: std.ArrayList(Read) = .empty,
    bases: std.ArrayList(live.Ref) = .empty,

    /// What a piece of text gave: a reference alone is no node yet, as a
    /// reduction and a lookup take it as it is.
    const Val = union(enum) { node: NodeId, cell: live.Ref, range: live.Ref };

    // -------------------------------------------------------------- tree

    fn put(p: *Parser, n: Node, unit: ?live.LitUnit) Error!Val {
        return p.made(p.t.add(p.a, n), unit);
    }

    fn made(p: *Parser, got: castle.tree.Error!NodeId, unit: ?live.LitUnit) Error!Val {
        const id = got catch |err| switch (err) {
            error.BadTree => unreachable,
            else => |e| return e,
        };
        try p.units.append(p.a, unit);
        return .{ .node = id };
    }

    /// `v` as an operand.
    fn node(p: *Parser, v: Val) Error!NodeId {
        return switch (v) {
            .node => |n| n,
            .cell => |r| (try p.put(.{ .input = .{ .k = try p.input(.{ .cell = r }) } }, p.o.provider.unitOf(r))).node,
            .range => |r| (try p.put(.{ .range = try p.input(.{ .range = r }) }, null)).node,
        };
    }

    /// The input for `r`: one for each thing read, however often.
    fn input(p: *Parser, r: Read) Error!u32 {
        for (p.reads.items, 0..) |have, i| if (switch (r) {
            .text => |t| have == .text and std.mem.eql(u8, t, have.text),
            inline else => |v, k| have == k and @field(have, @tagName(k)) == v,
        }) return @intCast(i);
        try p.reads.append(p.a, r);
        return @intCast(p.reads.items.len - 1);
    }

    fn unitOf(p: *const Parser, n: NodeId) ?live.LitUnit {
        return p.units.items[@intFromEnum(n)];
    }

    fn measured(p: *const Parser, n: NodeId) bool {
        const t = p.t.typeOf(n);
        return t == .len or t == .ang;
    }

    fn isArray(p: *const Parser, v: Val) bool {
        return switch (v) {
            .node => |n| p.t.typeOf(n) == .array,
            .cell => false,
            .range => true,
        };
    }

    fn unary1(p: *Parser, op: castle.tree.Unary, v: Val) Error!Val {
        const x = try p.node(v);
        return p.put(.{ .unary = .{ .op = op, .x = x } }, switch (op) {
            .neg, .abs, .floor, .ceil, .round => p.unitOf(x),
            else => null,
        });
    }

    fn binary(p: *Parser, op: castle.tree.Binary, v: Val, w: Val) Error!Val {
        const x = try p.node(v);
        const y = try p.node(w);
        const ux = p.unitOf(x);
        const uy = p.unitOf(y);
        return p.put(.{ .binary = .{ .op = op, .x = x, .y = y } }, switch (op) {
            .add, .sub, .min, .max, .mod => ux orelse uy,
            // By a plain number (a length times a length is no length: no
            // unit kept).
            .mul => if (ux != null and uy != null) null else if (ux != null and !p.measured(y)) ux else if (uy != null and !p.measured(x)) uy else null,
            .div => if (uy == null and !p.measured(y)) ux else null,
            else => null,
        });
    }

    fn reduce(p: *Parser, op: castle.tree.Reduce, of: []const Val) Error!Val {
        const items = try p.a.alloc(NodeId, of.len);
        var unit: ?live.LitUnit = null;
        for (of, items) |v, *n| {
            n.* = switch (v) {
                .range => |r| (try p.put(.{ .cells = try p.input(.{ .cells = r }) }, null)).node,
                else => try p.node(v),
            };
            if (unit == null) unit = p.unitOf(n.*);
        }
        return p.made(p.t.reduce(p.a, op, items), if (op == .product or op == .count) null else unit);
    }

    fn lookup(p: *Parser, kind: castle.tree.Lookup, from: ?Val, x: Val, y: ?Val) Error!Val {
        const ref: ?live.Ref = if (from) |v| switch (v) {
            .cell => |r| r,
            .range => |r| if (kind == .index) r else null,
            .node => null,
        } else null;
        const base: ?u32 = if (ref) |r| b: {
            try p.bases.append(p.a, r);
            break :b @intCast(p.bases.items.len - 1);
        } else null;
        const a = try p.node(x);
        return p.put(.{ .lookup = .{ .kind = kind, .base = base, .a = a, .c = if (y) |v| try p.node(v) else null } }, null);
    }

    // -------------------------------------------------------------- text

    fn space(p: *Parser) void {
        while (p.i < p.s.len and (p.s[p.i] == ' ' or p.s[p.i] == '\t')) p.i += 1;
    }

    fn eat(p: *Parser, tok: []const u8) bool {
        p.space();
        if (!std.mem.startsWith(u8, p.s[p.i..], tok)) return false;
        p.i += tok.len;
        return true;
    }

    fn nest(p: *Parser) Error!void {
        if (p.nested == max_nesting) return error.TooLarge;
        p.nested += 1;
    }

    fn compare(p: *Parser) Error!Val {
        const x = try p.sum();
        // Longest first.
        const signs = [_]struct { []const u8, castle.tree.Binary }{
            .{ "<=", .le }, .{ ">=", .ge }, .{ "<>", .ne }, .{ "!=", .ne }, .{ "==", .eq },
            .{ "<", .lt },  .{ ">", .gt },  .{ "=", .eq },
        };
        for (signs) |o| if (p.eat(o[0])) return p.binary(o[1], x, try p.sum());
        return x;
    }

    fn sum(p: *Parser) Error!Val {
        var x = try p.product();
        while (true) {
            if (p.eat("+")) {
                x = try p.binary(.add, x, try p.product());
            } else if (p.eat("-")) {
                x = try p.binary(.sub, x, try p.product());
            } else return x;
        }
    }

    fn product(p: *Parser) Error!Val {
        var x = try p.power();
        while (true) {
            if (p.eat("*")) {
                x = try p.binary(.mul, x, try p.power());
            } else if (p.eat("/")) {
                x = try p.binary(.div, x, try p.power());
            } else return x;
        }
    }

    fn power(p: *Parser) Error!Val {
        const x = try p.signed();
        if (!p.eat("^")) return x;
        try p.nest();
        defer p.nested -= 1;
        return p.binary(.pow, x, try p.power());
    }

    fn signed(p: *Parser) Error!Val {
        const minus = p.eat("-");
        if (!minus and !p.eat("+")) return p.atom();
        try p.nest();
        defer p.nested -= 1;
        const x = try p.signed();
        // `+x` is `x`.
        return if (minus) p.unary1(.neg, x) else x;
    }

    fn atom(p: *Parser) Error!Val {
        if (p.eat("(")) {
            try p.nest();
            defer p.nested -= 1;
            const x = try p.compare();
            return if (p.eat(")")) x else error.Syntax;
        }
        if (p.i >= p.s.len) return error.Syntax;
        const c = p.s[p.i];
        if (std.ascii.isDigit(c) or c == '.') return p.number();
        if (c == '"') return p.string();
        if (!std.ascii.isAlphabetic(c) and c != '$' and c != '_') return error.Syntax;

        // A function's call, TRUE and FALSE come before references.
        var end = p.i;
        while (end < p.s.len and nameChar(p.s, end)) end += 1;
        const name = p.s[p.i..end];
        const start = p.i;
        p.i = end;
        if (name.len > 0 and p.eat("(")) return p.call(name);
        p.i = end;
        if (is(name, "true")) return p.put(.{ .bool = true }, null);
        if (is(name, "false")) return p.put(.{ .bool = false }, null);
        if (c != '_') if (p.o.provider.resolve(p.s[start..])) |f| {
            p.i = start + f.len;
            return if (p.o.provider.isRange(f.ref)) .{ .range = f.ref } else .{ .cell = f.ref };
        };
        if (name.len == 0) return error.Syntax;
        if (p.o.names) if (std.meta.stringToEnum(Name, name)) |n| {
            return p.put(.{ .input = .{ .k = try p.input(.{ .name = n }), .type = n.typeOf() } }, null);
        };
        return error.UnknownName;
    }

    fn number(p: *Parser) Error!Val {
        const s = p.s;
        const start = p.i;
        while (p.i < s.len and (std.ascii.isDigit(s[p.i]) or s[p.i] == '.')) p.i += 1;
        if (p.i < s.len and (s[p.i] == 'e' or s[p.i] == 'E')) {
            p.i += 1;
            if (p.i < s.len and (s[p.i] == '-' or s[p.i] == '+')) p.i += 1;
            while (p.i < s.len and std.ascii.isDigit(s[p.i])) p.i += 1;
        }
        const v = std.fmt.parseFloat(f64, s[start..p.i]) catch return error.Syntax;
        // A unit after it, spaced or not (`2in`, `5 mm`).
        var j = p.i;
        while (j < s.len and s[j] == ' ') j += 1;
        var k = j;
        while (k < s.len and unitChar(s, k, k == j)) k += 1;
        if (k > j and !(k < s.len and s[k] == '(')) {
            if (p.o.unit(s[j..k])) |u| {
                p.i = k;
                return p.put(if (u.angle) .{ .ang = v * u.base } else .{ .len = v * u.base }, u);
            }
            // Written right after the number: a unit or nothing.
            if (j == p.i) return error.UnknownName;
        }
        return p.put(.{ .num = v }, null);
    }

    fn string(p: *Parser) Error!Val {
        p.i += 1;
        var text: std.ArrayList(u8) = .empty;
        while (true) {
            const q = std.mem.indexOfScalarPos(u8, p.s, p.i, '"') orelse return error.Syntax;
            try text.appendSlice(p.a, p.s[p.i..q]);
            p.i = q + 1;
            if (p.i == p.s.len or p.s[p.i] != '"') break;
            try text.append(p.a, '"');
            p.i += 1;
        }
        return p.put(.{ .input = .{ .k = try p.input(.{ .text = text.items }), .type = .text } }, null);
    }

    /// Function `name`, its `(` read.
    fn call(p: *Parser, name: []const u8) Error!Val {
        try p.nest();
        defer p.nested -= 1;
        var args: std.ArrayList(Val) = .empty;
        if (!p.eat(")")) while (true) {
            try args.append(p.a, try p.compare());
            if (p.eat(")")) break;
            if (!p.eat(",") and !p.eat(";")) return error.Syntax;
        };
        const a = args.items;
        if (a.len == 1) {
            if (ops1.get(name)) |op| return p.unary1(op, a[0]);
            if (is(name, "indirect")) return p.lookup(.indirect, null, a[0], null);
        }
        if (a.len == 2) {
            if (ops2.get(name)) |op| return p.binary(op, a[0], a[1]);
            if (is(name, "index")) return p.lookup(.index, a[0], a[1], null);
            // Of two values; of a range or an array, a reduction (Excel:
            // one number).
            if (!p.isArray(a[0]) and !p.isArray(a[1])) {
                if (is(name, "min")) return p.binary(.min, a[0], a[1]);
                if (is(name, "max")) return p.binary(.max, a[0], a[1]);
            }
        }
        if (a.len == 3) {
            if (is(name, "if")) {
                const c = try p.node(a[0]);
                const x = try p.node(a[1]);
                const y = try p.node(a[2]);
                return p.put(.{ .select = .{ .c = c, .a = x, .b = y } }, p.unitOf(x) orelse p.unitOf(y));
            }
            if (is(name, "index")) return p.lookup(.index, a[0], a[1], a[2]);
            if (is(name, "offset")) return p.lookup(.offset, a[0], a[1], a[2]);
        }
        if (a.len >= 2) if (joins.get(name)) |op| {
            var x = a[0];
            for (a[1..]) |y| x = try p.binary(op, x, y);
            return x;
        };
        if (a.len >= 1) {
            if (reductions.get(name)) |op| return p.reduce(op, a);
            if (is(name, "sumproduct")) {
                // The sum of the arrays' products, element by element.
                var x = a[0];
                for (a[1..]) |y| x = try p.binary(.mul, x, y);
                return p.reduce(.sum, &.{x});
            }
        }
        return error.UnknownName;
    }
};
