//! A formula read by zliveval's own parser, its graph made Castle's tree:
//! what `castle-check` holds Graven's parser (`lib/sheet/formula.zig`)
//! against, while zliveval is still there.

const std = @import("std");
const castle = @import("graven_castle");
const sheet = @import("graven_sheet");
const live = sheet.compiled.live;
const Allocator = std.mem.Allocator;
const Read = sheet.formula.Read;
const Parsed = sheet.formula.Parsed;

pub const Bridge = struct {
    a: Allocator,
    b: live.Builder,
    t: castle.Tree = .{},
    reads: std.ArrayList(Read) = .empty,
    bases: std.ArrayList(live.Ref) = .empty,

    const Error = castle.tree.Error;

    pub fn parse(a: Allocator, text: []const u8, pv: live.Provider, names: bool) !Parsed {
        var x: Bridge = .{ .a = a, .b = .init(a) };
        x.b.provider = pv;
        const e = try live.text.parse(&x.b, text, .{ .ctx = undefined, .find = if (names) name else noName, .unit = sheet.calc.litUnit }, null);
        try x.t.finish(try x.node(e.id));
        return .{ .tree = x.t, .reads = x.reads.items, .bases = x.bases.items, .unit = x.b.unitOf(e) };
    }

    fn noName(_: *anyopaque, _: *live.Builder, _: []const u8) live.text.Error!?live.Expr {
        return null;
    }

    fn name(_: *anyopaque, b: *live.Builder, s: []const u8) live.text.Error!?live.Expr {
        return Parsed.nameParam(b, std.meta.stringToEnum(sheet.formula.Name, s) orelse return null).value();
    }

    /// Whether node `m` of `x` and node `n` of `y` are the same tree of the
    /// same things.
    pub fn same(x: *const Parsed, m: castle.tree.NodeId, y: *const Parsed, n: castle.tree.NodeId) bool {
        if (x.tree.typeOf(m) != y.tree.typeOf(n)) return false;
        const p = x.tree.at(m);
        const q = y.tree.at(n);
        if (std.meta.activeTag(p) != std.meta.activeTag(q)) return false;
        return switch (p) {
            inline .num, .len, .ang => |v, k| @as(u64, @bitCast(v)) == @as(u64, @bitCast(@field(q, @tagName(k)))),
            .bool => |v| v == q.bool,
            .input => |i| sameRead(x.reads[i.k], y.reads[q.input.k]),
            .range => |k| sameRead(x.reads[k], y.reads[q.range]),
            .cells => |k| sameRead(x.reads[k], y.reads[q.cells]),
            .unary => |u| u.op == q.unary.op and same(x, u.x, y, q.unary.x),
            .binary => |b| b.op == q.binary.op and same(x, b.x, y, q.binary.x) and same(x, b.y, y, q.binary.y),
            .select => |s| same(x, s.c, y, q.select.c) and same(x, s.a, y, q.select.a) and same(x, s.b, y, q.select.b),
            .reduce => |r| {
                const i = x.tree.items(r);
                const j = y.tree.items(q.reduce);
                if (r.op != q.reduce.op or i.len != j.len) return false;
                for (i, j) |v, w| if (!same(x, v, y, w)) return false;
                return true;
            },
            .lookup => |l| {
                const o = q.lookup;
                if (l.kind != o.kind or (l.base == null) != (o.base == null) or (l.c == null) != (o.c == null)) return false;
                if (l.base) |k| if (x.bases[k] != y.bases[o.base.?]) return false;
                return same(x, l.a, y, o.a) and (l.c == null or same(x, l.c.?, y, o.c.?));
            },
        };
    }

    fn sameRead(p: Read, q: Read) bool {
        if (std.meta.activeTag(p) != std.meta.activeTag(q)) return false;
        return switch (p) {
            .text => |t| std.mem.eql(u8, t, q.text),
            inline else => |v, k| v == @field(q, @tagName(k)),
        };
    }

    fn node(x: *Bridge, id: live.NodeId) Error!castle.tree.NodeId {
        const n: castle.tree.Node = switch (x.b.nodes.items[@intFromEnum(id)]) {
            .num => |v| .{ .num = v },
            .len => |v| .{ .len = v },
            .ang => |v| .{ .ang = v },
            .bool => |v| .{ .bool = v },
            .text => |i| .{ .input = .{ .k = try x.input(.{ .text = x.b.texts.items[i] }), .type = .text } },
            .param => |p| .{ .input = .{
                .k = try x.input(if (x.b.refOf(p)) |r| .{ .cell = r } else .{ .name = for (std.enums.values(sheet.formula.Name)) |n| {
                    if (Parsed.nameParam(&x.b, n).id == p) break n;
                } else unreachable }),
                .type = switch (x.b.typeOf(.{ .id = id })) {
                    inline else => |t| @field(castle.tree.Type, @tagName(t)),
                },
            } },
            .range => |r| .{ .range = try x.input(.{ .range = r }) },
            .unary => |u| try x.unary(u.op, u.x),
            .binary => |b| try x.binary(b.op, b.x, b.y),
            .select => |s| try x.select(s.c, s.a, s.b),
            .elem => |e| switch (e.k) {
                .unary => try x.unary(@enumFromInt(e.op), e.x),
                .binary => try x.binary(@enumFromInt(e.op), e.x, e.y),
                .select => try x.select(e.x, e.y, e.z),
            },
            .reduce => |r| {
                const op: castle.tree.Reduce = switch (r.op) {
                    .spill => unreachable,
                    inline else => |o| @field(castle.tree.Reduce, @tagName(o)),
                };
                const items = try x.a.alloc(castle.tree.NodeId, r.len);
                for (x.b.lists.items[r.start..][0..r.len], items) |i, *to| to.* = switch (x.b.nodes.items[@intFromEnum(i)]) {
                    .range => |rr| try x.t.add(x.a, .{ .cells = try x.input(.{ .cells = rr }) }),
                    else => try x.node(i),
                };
                return x.t.reduce(x.a, op, items);
            },
            .lookup => |l| blk: {
                const base: ?u32 = if (l.base) |r| b: {
                    try x.bases.append(x.a, r);
                    break :b @intCast(x.bases.items.len - 1);
                } else null;
                const a = try x.node(l.a);
                break :blk .{ .lookup = .{
                    .kind = switch (l.kind) {
                        inline else => |k| @field(castle.tree.Lookup, @tagName(k)),
                    },
                    .base = base,
                    .a = a,
                    .c = if (l.n == 3) try x.node(l.c) else null,
                } };
            },
        };
        return x.t.add(x.a, n);
    }

    fn unary(x: *Bridge, op: live.Unary, a: live.NodeId) Error!castle.tree.Node {
        return .{ .unary = .{ .op = switch (op) {
            inline else => |o| @field(castle.tree.Unary, @tagName(o)),
        }, .x = try x.node(a) } };
    }

    fn binary(x: *Bridge, op: live.Binary, a: live.NodeId, b: live.NodeId) Error!castle.tree.Node {
        return .{ .binary = .{ .op = switch (op) {
            inline else => |o| @field(castle.tree.Binary, @tagName(o)),
        }, .x = try x.node(a), .y = try x.node(b) } };
    }

    fn select(x: *Bridge, c: live.NodeId, a: live.NodeId, b: live.NodeId) Error!castle.tree.Node {
        return .{ .select = .{ .c = try x.node(c), .a = try x.node(a), .b = try x.node(b) } };
    }

    /// The input for `r`: one for each thing read, however often.
    fn input(x: *Bridge, r: Read) Error!u32 {
        for (x.reads.items, 0..) |have, i| if (switch (r) {
            .text => |t| have == .text and std.mem.eql(u8, t, have.text),
            inline else => |v, k| have == k and @field(have, @tagName(k)) == v,
        }) return @intCast(i);
        try x.reads.append(x.a, r);
        return @intCast(x.reads.items.len - 1);
    }
};
