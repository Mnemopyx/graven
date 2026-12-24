//! Formulas' typed trees to IR.
//!
//! A value is two locals: its tag and its number. Each operation is a
//! function (`functions`), the same ones first in every module, holding
//! the spreadsheet rules once: the first error is passed on, booleans and
//! texts that write one count as numbers, a plain number takes the other
//! operand's unit, a result that is not finite is `#NUM!`. No formula can
//! trap, but for want of memory.
//!
//! An array is never made on the way: one loop goes over its places, and
//! works out each element there (`Plan`).

const std = @import("std");
const Allocator = std.mem.Allocator;
const ir = @import("ir.zig");
const tree = @import("tree.zig");
const wasm = @import("wasm.zig");
const engine = @import("engine.zig");
const Tag = engine.Tag;
const Slot = engine.Slot;
const Expr = ir.Expr;
const List = ir.Make.List;
const Tree = tree.Tree;

const Function = union(enum) {
    binary: tree.Binary,
    unary: tree.Unary,
    /// A text as the number it writes.
    number,
    /// Two texts compared, big and small letters alike.
    order,
    /// Nothing calls it: a module with memory that nothing in it grows is
    /// one a runtime may keep at its first size, and the host grows it.
    grow,
};

const n_binary: u32 = std.enums.values(tree.Binary).len;
const n_unary: u32 = std.enums.values(tree.Unary).len;

/// How many functions there are: 0 up to this in every module, so a
/// formula's code is the same in any.
pub const op_count = n_binary + n_unary + 3;

fn indexOf(o: Function) u32 {
    return switch (o) {
        .binary => |b| @intFromEnum(b),
        .unary => |u| n_binary + @as(u32, @intFromEnum(u)),
        .number => n_binary + n_unary,
        .order => n_binary + n_unary + 1,
        .grow => n_binary + n_unary + 2,
    };
}

/// The functions' code.
pub fn operations(a: Allocator) Allocator.Error![op_count]ir.Func {
    var out: [op_count]ir.Func = undefined;
    const m: ir.Make = .{ .a = a };
    const put = struct {
        fn f(o: *[op_count]ir.Func, al: Allocator, what: Function, b: ir.Body) Allocator.Error!void {
            o[indexOf(what)] = .{ .type = b.type, .code = try wasm.bodyBytes(al, b) };
        }
    }.f;
    for (std.enums.values(tree.Binary)) |b| try put(&out, a, .{ .binary = b }, try binary(m, b));
    for (std.enums.values(tree.Unary)) |u| try put(&out, a, .{ .unary = u }, try unary(m, u));
    try put(&out, a, .number, try number(m));
    try put(&out, a, .order, try order(m));
    try put(&out, a, .grow, .{ .type = .grow, .locals = &.{}, .code = try m.list(&.{try m.e(.{ .ret = try m.e(.{ .grow = try m.get(0) }) })}) });
    return out;
}

/// Formula `t`'s code (a finished tree), made in `a`.
pub fn formula(a: Allocator, t: *const Tree) Allocator.Error!ir.Body {
    var f: Formula = .{ .m = .{ .a = a }, .t = t };
    const m = f.m;
    var code: List = .empty;
    const root = t.root.?;
    if (t.typeOf(root) == .array) {
        try f.array(&code, root);
    } else {
        const p = try f.takePair();
        try f.value(&code, root, p);
        try f.storePair(&code, null, p);
    }
    return .{ .type = .formula, .locals = f.locals.items, .code = try m.list(code.items) };
}

/// A value's locals.
const Pair = struct { tag: u32, num: u32 };

/// Fields of an array's slot.
const at_addr = @offsetOf(Slot, "n");
const at_rows = at_addr + 4;
const at_tag = @offsetOf(Slot, "tag");
const at_cols = @offsetOf(Slot, "cols");

const Formula = struct {
    m: ir.Make,
    t: *const Tree,
    locals: std.ArrayList(ir.Val) = .empty,
    /// Locals not in use now, by type.
    free: std.EnumArray(ir.Val, std.ArrayList(u32)) = .initFill(.empty),
    labels: u32 = 0,

    fn take(f: *Formula, t: ir.Val) Allocator.Error!u32 {
        if (f.free.getPtr(t).pop()) |l| return l;
        try f.locals.append(f.m.a, t);
        return @intCast(f.locals.items.len - 1);
    }
    fn give(f: *Formula, l: u32) Allocator.Error!void {
        try f.free.getPtr(f.locals.items[l]).append(f.m.a, l);
    }
    fn takePair(f: *Formula) Allocator.Error!Pair {
        return .{ .tag = try f.take(.i32), .num = try f.take(.f64) };
    }
    fn givePair(f: *Formula, p: Pair) Allocator.Error!void {
        try f.give(p.tag);
        try f.give(p.num);
    }
    fn label(f: *Formula) ir.Label {
        f.labels += 1;
        return @enumFromInt(f.labels);
    }

    fn constant(f: *Formula, out: *List, to: Pair, t: Tag, x: f64) Allocator.Error!void {
        try out.appendSlice(f.m.a, &try f.constants(to, t, x));
    }
    fn constants(f: *Formula, to: Pair, t: Tag, x: f64) Allocator.Error![2]*const Expr {
        const m = f.m;
        return .{ try m.set(to.tag, try m.int(@intFromEnum(t))), try m.set(to.num, try m.num(x)) };
    }

    fn copy(f: *Formula, to: Pair, from: Pair) Allocator.Error![2]*const Expr {
        const m = f.m;
        return .{ try m.set(to.tag, try m.get(from.tag)), try m.set(to.num, try m.get(from.num)) };
    }

    /// The slot at `at` (none: 0) plus `offset` into `to`.
    fn loadPair(f: *Formula, out: *List, to: Pair, at: ?*const Expr, offset: u32) Allocator.Error!void {
        const m = f.m;
        try out.append(m.a, try m.set(to.num, try m.load(.f64, at, offset)));
        try out.append(m.a, try m.set(to.tag, try m.load(.i32, at, offset + at_tag)));
    }

    fn storePair(f: *Formula, out: *List, at: ?*const Expr, p: Pair) Allocator.Error!void {
        const m = f.m;
        try out.append(m.a, try m.store(.f64, at, 0, try m.get(p.num)));
        try out.append(m.a, try m.store(.i32, at, at_tag, try m.get(p.tag)));
    }

    /// `f(args)`, a value's function, into `to`.
    fn call(f: *Formula, out: *List, to: Pair, what: Function, args: []const *const Expr) Allocator.Error!void {
        const m = f.m;
        try out.append(m.a, try m.set(to.num, try m.call(.{ .func = indexOf(what) }, args)));
        try out.append(m.a, try m.set(to.tag, try m.e(.{ .get_global = ir.tag })));
    }

    fn unaryOp(f: *Formula, out: *List, to: Pair, op: tree.Unary, x: Pair) Allocator.Error!void {
        try f.call(out, to, .{ .unary = op }, &.{ try f.m.get(x.tag), try f.m.get(x.num) });
    }

    fn binaryOp(f: *Formula, out: *List, to: Pair, op: tree.Binary, x: Pair, y: Pair) Allocator.Error!void {
        const m = f.m;
        try f.call(out, to, .{ .binary = op }, &.{ try m.get(x.tag), try m.get(x.num), try m.get(y.tag), try m.get(y.num) });
    }

    /// IF with its condition in `c`: `yes` or `no` (code leaving their
    /// value in `to`), or an error.
    fn choose(f: *Formula, out: *List, to: Pair, c: Pair, yes: []const *const Expr, no: []const *const Expr) Allocator.Error!void {
        const m = f.m;
        const chosen = try m.whenElse(try m.bin(.f64_ne, try m.get(c.num), try m.num(0)), yes, no);
        // A text is neither true nor false.
        const other = try m.whenElse(try isTag(m, c.tag, .text), &try f.constants(to, .value, 0), &.{chosen});
        try out.append(m.a, try m.whenElse(try isError(m, c.tag), &try f.copy(to, c), &.{other}));
    }

    /// Code leaving node `n`'s value, a single one, in `to`.
    fn value(f: *Formula, out: *List, n: tree.NodeId, to: Pair) Allocator.Error!void {
        const m = f.m;
        const a = m.a;
        switch (f.t.typeOf(n)) {
            // An array read as a value by itself is none, too.
            .invalid, .array => return f.constant(out, to, .value, 0),
            else => {},
        }
        switch (f.t.at(n)) {
            .num => |x| try f.constant(out, to, .num, x),
            .len => |x| try f.constant(out, to, .len, x),
            .ang => |x| try f.constant(out, to, .ang, x),
            .bool => |x| try f.constant(out, to, .bool, if (x) 1 else 0),
            .input => |i| try f.loadPair(out, to, null, inputAt(i.k)),
            .range, .cells => unreachable,
            .unary => |u| {
                try f.value(out, u.x, to);
                try f.unaryOp(out, to, u.op, to);
            },
            .binary => |b| {
                try f.value(out, b.x, to);
                const y = try f.takePair();
                try f.value(out, b.y, y);
                if (unlike(b.op, f.t.typeOf(b.x), f.t.typeOf(b.y))) |tags| {
                    // Constants' kinds, known apart as it is typed, are
                    // compared by their numbers (`TRUE = 1`); cells' are
                    // never equal.
                    const ok = try m.bin(.i32_and, try isTag(m, to.tag, tags[0]), try isTag(m, y.tag, tags[1]));
                    var other: List = .empty;
                    try f.binaryOp(&other, to, b.op, to, y);
                    const same = try m.whenElse(
                        try m.bin(if (b.op == .eq) .f64_eq else .f64_ne, try m.get(to.num), try m.get(y.num)),
                        &.{try m.set(to.num, try m.num(1))},
                        &.{try m.set(to.num, try m.num(0))},
                    );
                    try out.append(a, try m.whenElse(ok, &.{ same, try m.set(to.tag, try m.int(@intFromEnum(Tag.bool))) }, other.items));
                } else try f.binaryOp(out, to, b.op, to, y);
                try f.givePair(y);
            },
            .select => |s| {
                try f.value(out, s.c, to);
                var x: List = .empty;
                var y: List = .empty;
                try f.value(&x, s.a, to);
                try f.value(&y, s.b, to);
                try f.choose(out, to, to, x.items, y.items);
            },
            .reduce => |r| try f.reduce(out, r.op, f.t.items(r), to),
            .lookup => |l| {
                try f.value(out, l.a, to);
                const c = if (l.c != null) try f.takePair() else to;
                if (l.c) |x| try f.value(out, x, c);
                // The arguments written, the base among them.
                const written: i32 = if (l.kind == .indirect) 1 else if (l.c == null) 2 else 3;
                try out.append(a, try m.call(.{ .import = .lookup }, &.{
                    try m.int(@intFromEnum(l.kind)), try m.int(if (l.base) |b| @intCast(b) else -1), try m.int(written),
                    try m.get(to.tag),              try m.get(to.num),                              try m.get(c.tag),
                    try m.get(c.num),
                }));
                try f.loadPair(out, to, null, 0);
                if (l.c != null) try f.givePair(c);
            },
        }
    }

    // ------------------------------------------------------------ arrays

    /// An array's node, ready for a loop over it: its rows and columns in
    /// locals, the single values in it already worked out.
    const Plan = struct {
        rows: u32 = undefined,
        cols: u32 = undefined,
        of: union(enum) {
            single: Pair,
            /// A range's first slot.
            range: u32,
            op: struct { n: tree.Node, kids: []Plan },
        },

        fn isSingle(p: Plan) bool {
            return p.of == .single;
        }
    };

    fn plan(f: *Formula, out: *List, n: tree.NodeId) Allocator.Error!Plan {
        const m = f.m;
        const a = m.a;
        if (f.t.typeOf(n) != .array) {
            const p = try f.takePair();
            try f.value(out, n, p);
            return .{ .of = .{ .single = p } };
        }
        const node = f.t.at(n);
        var p: Plan = .{ .rows = try f.take(.i32), .cols = try f.take(.i32), .of = undefined };
        const kids: []const tree.NodeId = switch (node) {
            .range => |k| {
                p.of = .{ .range = try f.take(.i32) };
                const at = inputAt(k);
                try out.append(a, try m.set(p.of.range, try m.load(.i32, null, at + at_addr)));
                try out.append(a, try m.set(p.rows, try m.load(.i32, null, at + at_rows)));
                try out.append(a, try m.set(p.cols, try m.load(.i32, null, at + at_cols)));
                return p;
            },
            .unary => |u| &.{u.x},
            .binary => |b| &.{ b.x, b.y },
            .select => |s| &.{ s.c, s.a, s.b },
            else => unreachable,
        };
        const plans = try a.alloc(Plan, kids.len);
        for (kids, plans) |k, *q| q.* = try f.plan(out, k);
        // As large as the largest of them each way.
        for ([_]u32{ p.rows, p.cols }, 0..) |to, way| {
            var first = true;
            for (plans) |q| {
                if (q.isSingle()) continue;
                const from = if (way == 0) q.rows else q.cols;
                const set = try m.set(to, try m.get(from));
                try out.append(a, if (first) set else try m.when(try m.bin(.i32_lt_u, try m.get(to), try m.get(from)), &.{set}));
                first = false;
            }
        }
        p.of = .{ .op = .{ .n = node, .kids = plans } };
        return p;
    }

    fn givePlan(f: *Formula, p: Plan) Allocator.Error!void {
        switch (p.of) {
            .single => |x| return f.givePair(x),
            .range => |x| try f.give(x),
            .op => |o| for (o.kids) |k| try f.givePlan(k),
        }
        try f.give(p.rows);
        try f.give(p.cols);
    }

    /// Code leaving `p`'s element at row `r`, column `c` (locals, within
    /// it) in `to`.
    fn element(f: *Formula, out: *List, p: Plan, r: u32, c: u32, to: Pair) Allocator.Error!void {
        const m = f.m;
        switch (p.of) {
            .single => |x| try out.appendSlice(m.a, &try f.copy(to, x)),
            .range => |first| {
                const k = try m.bin(.i32_add, try m.bin(.i32_mul, try m.get(r), try m.get(p.cols)), try m.get(c));
                const at = try m.bin(.i32_add, try m.get(first), try m.bin(.i32_mul, k, try m.int(Slot.size)));
                try f.loadPair(out, to, at, 0);
            },
            .op => |o| {
                var arrays: usize = 0;
                for (o.kids) |k| arrays += @intFromBool(!k.isSingle());
                // One array alone has its operation's shape.
                const alone = arrays == 1;
                switch (o.n) {
                    .unary => |u| {
                        try f.operand(out, o.kids[0], alone, r, c, to);
                        try f.unaryOp(out, to, u.op, to);
                    },
                    .binary => |b| {
                        try f.operand(out, o.kids[0], alone, r, c, to);
                        if (o.kids[1].isSingle()) return f.binaryOp(out, to, b.op, to, o.kids[1].of.single);
                        const y = try f.takePair();
                        try f.operand(out, o.kids[1], alone, r, c, y);
                        try f.binaryOp(out, to, b.op, to, y);
                        try f.givePair(y);
                    },
                    .select => {
                        const q = try f.takePair();
                        try f.operand(out, o.kids[0], alone, r, c, q);
                        var x: List = .empty;
                        var y: List = .empty;
                        try f.operand(&x, o.kids[1], alone, r, c, to);
                        try f.operand(&y, o.kids[2], alone, r, c, to);
                        try f.choose(out, to, q, x.items, y.items);
                        try f.givePair(q);
                    },
                    else => unreachable,
                }
            },
        }
    }

    /// `element` of an operation's operand: a single row or column
    /// repeated, `#N/A` past the end (`alone`: it has the operation's own
    /// shape).
    fn operand(f: *Formula, out: *List, p: Plan, alone: bool, r: u32, c: u32, to: Pair) Allocator.Error!void {
        if (alone or p.isSingle()) return f.element(out, p, r, c, to);
        const m = f.m;
        const rr = try f.take(.i32);
        const cc = try f.take(.i32);
        for ([_][3]u32{ .{ rr, r, p.rows }, .{ cc, c, p.cols } }) |x|
            try out.append(m.a, try m.whenElse(try m.bin(.i32_eq, try m.get(x[2]), try m.int(1)), &.{try m.set(x[0], try m.int(0))}, &.{try m.set(x[0], try m.get(x[1]))}));
        var in: List = .empty;
        try f.element(&in, p, rr, cc, to);
        const within = try m.bin(.i32_and, try m.bin(.i32_lt_u, try m.get(rr), try m.get(p.rows)), try m.bin(.i32_lt_u, try m.get(cc), try m.get(p.cols)));
        try out.append(m.a, try m.whenElse(within, in.items, &try f.constants(to, .na, 0)));
        try f.give(rr);
        try f.give(cc);
    }

    /// `body` for every place of `p`, row by row, with its row and column
    /// in `r` and `c`.
    fn each(f: *Formula, out: *List, p: Plan, r: u32, c: u32, body: []const *const Expr) Allocator.Error!void {
        const m = f.m;
        const rows = f.label();
        const cols = f.label();
        var row: List = .empty;
        try row.appendSlice(m.a, body);
        try row.append(m.a, try m.set(c, try m.bin(.i32_add, try m.get(c), try m.int(1))));
        try row.append(m.a, try m.when(try m.bin(.i32_lt_u, try m.get(c), try m.get(p.cols)), &.{try m.br(cols)}));
        try out.append(m.a, try m.set(r, try m.int(0)));
        try out.append(m.a, try m.loop(rows, &.{
            try m.set(c, try m.int(0)),
            try m.loop(cols, row.items),
            try m.set(r, try m.bin(.i32_add, try m.get(r), try m.int(1))),
            try m.when(try m.bin(.i32_lt_u, try m.get(r), try m.get(p.rows)), &.{try m.br(rows)}),
        }));
    }

    /// The formula is an array: its elements put in memory, slot 0 saying
    /// where.
    fn array(f: *Formula, out: *List, n: tree.NodeId) Allocator.Error!void {
        const m = f.m;
        const a = m.a;
        const p = try f.plan(out, n);
        // Taken before the loop's code is made, which uses others.
        const first = try f.take(.i32);
        const at = try f.take(.i32);
        const bytes = try m.bin(.i32_mul, try m.bin(.i32_mul, try m.get(p.rows), try m.get(p.cols)), try m.int(Slot.size));
        try out.append(a, try m.set(at, try m.call(.{ .import = .room }, &.{bytes})));
        const r = try f.take(.i32);
        const c = try f.take(.i32);
        const v = try f.takePair();
        var body: List = .empty;
        try f.element(&body, p, r, c, v);
        try f.storePair(&body, try m.get(at), v);
        try body.append(a, try m.set(at, try m.bin(.i32_add, try m.get(at), try m.int(Slot.size))));
        try out.append(a, try m.set(first, try m.get(at)));
        try f.each(out, p, r, c, body.items);
        // Last, as the operations use slot 0 on the way.
        try out.append(a, try m.store(.i32, null, at_addr, try m.get(first)));
        try out.append(a, try m.store(.i32, null, at_rows, try m.get(p.rows)));
        try out.append(a, try m.store(.i32, null, at_cols, try m.get(p.cols)));
        try out.append(a, try m.store(.i32, null, at_tag, try m.int(@intFromEnum(Tag.array))));
    }

    /// A reduction: numbers, lengths or angles (of one unit; a plain
    /// number goes with any). Single values first, then ranges, then other
    /// arrays: the first error in that order is the result.
    fn reduce(f: *Formula, out: *List, op: tree.Reduce, items: []const tree.NodeId, to: Pair) Allocator.Error!void {
        const m = f.m;
        const a = m.a;
        var r: Reduction = .{ .f = f, .op = op, .to = to, .acc = try f.take(.f64), .unit = try f.take(.i32), .n = try f.take(.f64), .done = f.label() };
        var code: List = .empty;
        // A range that is gone comes before anything.
        for (items) |i| switch (f.t.at(i)) {
            .cells => |k| try code.append(a, try m.when(try m.bin(.i32_ge_s, try m.load(.i32, null, inputAt(k) + at_tag), try m.int(@intFromEnum(Tag.err))), &(try f.constants(to, .ref, 0) ++ .{try m.br(r.done)}))),
            else => {},
        };
        try code.append(a, try m.set(r.acc, try m.num(switch (op) {
            .product => 1,
            .min => std.math.inf(f64),
            .max => -std.math.inf(f64),
            else => 0,
        })));
        try code.append(a, try m.set(r.unit, try m.int(0)));
        try code.append(a, try m.set(r.n, try m.num(0)));
        const v = try f.takePair();
        for (items) |i| {
            if (f.t.at(i) == .cells or f.t.typeOf(i) == .array) continue;
            try f.value(&code, i, v);
            try r.take(&code, v);
        }
        for (items) |i| switch (f.t.at(i)) {
            .cells => |k| {
                const at = try f.take(.i32);
                const end = try f.take(.i32);
                const again = f.label();
                const past = f.label();
                try code.append(a, try m.set(at, try m.load(.i32, null, inputAt(k) + at_addr)));
                try code.append(a, try m.set(end, try m.bin(.i32_add, try m.get(at), try m.bin(.i32_mul, try m.load(.i32, null, inputAt(k) + at_rows), try m.int(Slot.size)))));
                var body: List = .empty;
                try body.append(a, try m.when(try m.bin(.i32_ge_u, try m.get(at), try m.get(end)), &.{try m.br(past)}));
                try f.loadPair(&body, v, try m.get(at), 0);
                try r.take(&body, v);
                try body.append(a, try m.set(at, try m.bin(.i32_add, try m.get(at), try m.int(Slot.size))));
                try body.append(a, try m.br(again));
                try code.append(a, try m.block(past, &.{try m.loop(again, body.items)}));
                try f.give(at);
                try f.give(end);
            },
            else => {},
        };
        for (items) |i| {
            if (f.t.at(i) == .cells or f.t.typeOf(i) != .array) continue;
            const p = try f.plan(&code, i);
            const row = try f.take(.i32);
            const col = try f.take(.i32);
            var body: List = .empty;
            try f.element(&body, p, row, col, v);
            try r.take(&body, v);
            try f.each(&code, p, row, col, body.items);
            try f.give(row);
            try f.give(col);
            try f.givePlan(p);
        }
        try f.givePair(v);
        try r.finish(&code);
        try out.append(a, try m.block(r.done, code.items));
        try f.give(r.acc);
        try f.give(r.unit);
        try f.give(r.n);
    }
};

/// A reduction being written: its locals, and where to go with its result
/// in `to`.
const Reduction = struct {
    f: *Formula,
    op: tree.Reduce,
    to: Pair,
    acc: u32,
    /// The unit found so far (0: none).
    unit: u32,
    n: u32,
    done: ir.Label,

    /// Takes the value in `v`.
    fn take(r: *Reduction, out: *List, v: Pair) Allocator.Error!void {
        const m = r.f.m;
        const x = try m.get(v.num);
        const acc = try m.get(r.acc);
        const go = try m.br(r.done);
        try out.append(m.a, try m.when(try isError(m, v.tag), &(try r.f.copy(r.to, v) ++ .{go})));
        const other = try m.when(
            try m.bin(.i32_ne, try m.get(r.unit), try m.get(v.tag)),
            &(try r.f.constants(r.to, .value, 0) ++ .{go}),
        );
        const unit = try m.when(try m.get(v.tag), &.{
            try m.whenElse(try m.get(r.unit), &.{other}, &.{try m.set(r.unit, try m.get(v.tag))}),
        });
        var body: List = .empty;
        try body.append(m.a, unit);
        try body.append(m.a, try m.set(r.n, try m.bin(.f64_add, try m.get(r.n), try m.num(1))));
        switch (r.op) {
            .sum, .average => try body.append(m.a, try m.set(r.acc, try m.bin(.f64_add, acc, x))),
            .product => try body.append(m.a, try m.set(r.acc, try m.bin(.f64_mul, acc, x))),
            .min => try body.append(m.a, try m.when(try m.bin(.f64_lt, x, acc), &.{try m.set(r.acc, x)})),
            .max => try body.append(m.a, try m.when(try m.bin(.f64_gt, x, acc), &.{try m.set(r.acc, x)})),
            .count => {},
        }
        // Texts and truths are skipped.
        try out.append(m.a, try m.when(try m.bin(.i32_lt_s, try m.get(v.tag), try m.int(@intFromEnum(Tag.bool))), body.items));
    }

    fn finish(r: *Reduction, out: *List) Allocator.Error!void {
        const m = r.f.m;
        const none = try m.bin(.f64_eq, try m.get(r.n), try m.num(0));
        const go = try m.br(r.done);
        switch (r.op) {
            .count => {
                try out.append(m.a, try m.set(r.to.tag, try m.int(0)));
                return out.append(m.a, try m.set(r.to.num, try m.get(r.n)));
            },
            .product => {
                try out.append(m.a, try m.when(try m.get(r.unit), &(try r.f.constants(r.to, .value, 0) ++ .{go})));
                try out.append(m.a, try m.when(none, &(try r.f.constants(r.to, .num, 0) ++ .{go})));
            },
            .average => {
                try out.append(m.a, try m.when(none, &(try r.f.constants(r.to, .div0, 0) ++ .{go})));
                try out.append(m.a, try m.set(r.acc, try m.bin(.f64_div, try m.get(r.acc), try m.get(r.n))));
            },
            .min, .max => try out.append(m.a, try m.when(none, &(try r.f.constants(r.to, .num, 0) ++ .{go}))),
            .sum => {},
        }
        try out.append(m.a, try m.whenElse(try notFinite(m, r.acc), &try r.f.constants(r.to, .not_finite, 0), &try r.f.copy(r.to, .{ .tag = r.unit, .num = r.acc })));
    }
};

/// The address of input `k`'s slot.
fn inputAt(k: u32) u32 {
    return Slot.size * (k + 1);
}

/// The tags of two kinds compared for equality that are known when it is
/// typed and are never one kind when it runs.
fn unlike(op: tree.Binary, x: tree.Type, y: tree.Type) ?[2]Tag {
    if ((op != .eq and op != .ne) or x == y) return null;
    const tx = tagOf(x) orelse return null;
    const ty = tagOf(y) orelse return null;
    if ((x == .num and y != .bool) or (y == .num and x != .bool)) return null;
    return .{ tx, ty };
}

fn tagOf(t: tree.Type) ?Tag {
    return switch (t) {
        .num => .num,
        .len => .len,
        .ang => .ang,
        .bool => .bool,
        else => null,
    };
}

fn isError(m: ir.Make, tag: u32) ir.Make.E {
    return m.bin(.i32_ge_s, try m.get(tag), try m.int(@intFromEnum(Tag.err)));
}

fn isTag(m: ir.Make, local: u32, t: Tag) ir.Make.E {
    return m.bin(.i32_eq, try m.get(local), try m.int(@intFromEnum(t)));
}

/// Less itself it is not 0.
fn notFinite(m: ir.Make, local: u32) ir.Make.E {
    return m.bin(.f64_ne, try m.bin(.f64_sub, try m.get(local), try m.get(local)), try m.num(0));
}

/// Returns `x` with tag `t`.
fn give(m: ir.Make, t: *const Expr, x: *const Expr) Allocator.Error![2]*const Expr {
    return .{ try m.e(.{ .set_global = .{ .global = ir.tag, .x = t } }), try m.e(.{ .ret = x }) };
}

fn giveError(m: ir.Make, t: Tag) Allocator.Error![2]*const Expr {
    return give(m, try m.int(@intFromEnum(t)), try m.num(0));
}

/// The number in local `local`, or `#NUM!`, returned with tag `t`.
fn giveFinite(m: ir.Make, out: *List, t: *const Expr, local: u32) Allocator.Error!void {
    try out.append(m.a, try m.when(try notFinite(m, local), &try giveError(m, .not_finite)));
    try out.appendSlice(m.a, &try give(m, t, try m.get(local)));
}

/// An error in parameter `tag` returned.
fn passError(m: ir.Make, tag: u32) ir.Make.E {
    return m.when(try isError(m, tag), &try give(m, try m.get(tag), try m.num(0)));
}

/// The value in parameters `tag`, `tag + 1` made a number: a boolean 0 or
/// 1, a text the one it writes; `#VALUE!` returned for any other text.
fn asNumber(m: ir.Make, tag: u32) ir.Make.E {
    const text = try m.when(try isTag(m, tag, .text), &.{
        try m.set(tag + 1, try m.call(.{ .func = indexOf(.number) }, &.{ try m.get(tag), try m.get(tag + 1) })),
        try m.set(tag, try m.e(.{ .get_global = ir.tag })),
        try passError(m, tag),
    });
    return m.when(try m.bin(.i32_ge_s, try m.get(tag), try m.int(@intFromEnum(Tag.bool))), &.{
        try m.whenElse(try isTag(m, tag, .bool), &.{try m.set(tag, try m.int(0))}, &.{text}),
    });
}

fn number(m: ir.Make) Allocator.Error!ir.Body {
    const end = try give(m, try m.load(.i32, null, at_tag), try m.load(.f64, null, 0));
    return .{ .type = .unary, .locals = &.{}, .code = try m.list(&.{ try m.call(.{ .import = .number }, &.{try m.get(1)}), end[0], end[1] }) };
}

/// Parameters: two texts' addresses. Locals: their lengths, the place, a
/// letter of each.
fn order(m: ir.Make) Allocator.Error!ir.Body {
    const again: ir.Label = @enumFromInt(0);
    const past: ir.Label = @enumFromInt(1);
    const less = try m.e(.{ .ret = try m.int(-1) });
    const more = try m.e(.{ .ret = try m.int(1) });
    const same = try m.e(.{ .ret = try m.int(0) });
    var body: List = .empty;
    const i = try m.get(4);
    try body.append(m.a, try m.when(try m.bin(.i32_or, try m.bin(.i32_ge_u, i, try m.get(2)), try m.bin(.i32_ge_u, i, try m.get(3))), &.{try m.br(past)}));
    for (0..2) |k| {
        const l: u32 = @intCast(5 + k);
        try body.append(m.a, try m.set(l, try m.e(.{ .load_byte = .{ .at = try m.bin(.i32_add, try m.get(@intCast(k)), i), .offset = 4 } })));
        // A capital made small.
        try body.append(m.a, try m.when(
            try m.bin(.i32_lt_u, try m.bin(.i32_add, try m.get(l), try m.int(-'A')), try m.int(26)),
            &.{try m.set(l, try m.bin(.i32_add, try m.get(l), try m.int('a' - 'A')))},
        ));
    }
    try body.append(m.a, try m.when(try m.bin(.i32_lt_u, try m.get(5), try m.get(6)), &.{less}));
    try body.append(m.a, try m.when(try m.bin(.i32_lt_u, try m.get(6), try m.get(5)), &.{more}));
    try body.append(m.a, try m.set(4, try m.bin(.i32_add, i, try m.int(1))));
    try body.append(m.a, try m.br(again));
    return .{ .type = .order, .locals = &.{ .i32, .i32, .i32, .i32, .i32 }, .code = try m.list(&.{
        try m.set(2, try m.load(.i32, try m.get(0), 0)),
        try m.set(3, try m.load(.i32, try m.get(1), 0)),
        try m.block(past, &.{try m.loop(again, body.items)}),
        try m.when(try m.bin(.i32_lt_u, try m.get(2), try m.get(3)), &.{less}),
        try m.when(try m.bin(.i32_lt_u, try m.get(3), try m.get(2)), &.{more}),
        same,
    }) };
}

/// Returns TRUE or FALSE.
fn truth(m: ir.Make, x: bool) Allocator.Error![2]*const Expr {
    return give(m, try m.int(@intFromEnum(Tag.bool)), try m.num(if (x) 1 else 0));
}

/// Parameters: the tag 0 and the number 1.
fn unary(m: ir.Make, op: tree.Unary) Allocator.Error!ir.Body {
    var code: List = .empty;
    const a = m.a;
    try code.append(a, try passError(m, 0));
    const x = try m.get(1);
    if (op == .not) {
        try code.append(a, try m.when(try isTag(m, 0, .text), &try giveError(m, .value)));
        try code.append(a, try m.when(try m.bin(.f64_eq, x, try m.num(0)), &try truth(m, true)));
        try code.appendSlice(a, &try truth(m, false));
        return .{ .type = .unary, .locals = &.{}, .code = code.items };
    }
    try code.append(a, try asNumber(m, 0));
    const wrong = try giveError(m, .value);
    const none = try giveError(m, .not_finite);
    // Which kinds it takes, and numbers.
    switch (op) {
        .neg, .abs, .floor, .ceil, .round, .not => {},
        .sqrt, .exp, .ln, .asin, .acos, .atan => try code.append(a, try m.when(try m.get(0), &wrong)),
        .sin, .cos, .tan => try code.append(a, try m.when(try isTag(m, 0, .len), &wrong)),
    }
    switch (op) {
        .sqrt => try code.append(a, try m.when(try m.bin(.f64_lt, x, try m.num(0)), &none)),
        .ln => try code.append(a, try m.when(try m.bin(.f64_le, x, try m.num(0)), &none)),
        .asin, .acos => try code.append(a, try m.when(try m.bin(.f64_gt, try m.un(.f64_abs, x), try m.num(1)), &none)),
        else => {},
    }
    switch (op) {
        inline .neg, .abs, .floor, .ceil, .sqrt => |o| try code.append(a, try m.set(2, try m.un(@field(ir.Op, "f64_" ++ @tagName(o)), x))),
        // Halves away from 0.
        .round => {
            try code.append(a, try m.set(2, try m.un(.f64_trunc, x)));
            try code.append(a, try m.when(
                try m.bin(.f64_ge, try m.un(.f64_abs, try m.bin(.f64_sub, x, try m.get(2))), try m.num(0.5)),
                &.{try m.set(2, try m.bin(.f64_add, try m.get(2), try m.bin(.f64_copysign, try m.num(1), x)))},
            ));
        },
        .not => unreachable,
        inline else => |o| try code.append(a, try m.set(2, try m.call(.{ .import = @field(ir.Import, @tagName(o)) }, &.{x}))),
    }
    try giveFinite(m, &code, switch (op) {
        .asin, .acos, .atan => try m.int(@intFromEnum(Tag.ang)),
        .sin, .cos, .tan => try m.int(0),
        else => try m.get(0),
    }, 2);
    return .{ .type = .unary, .locals = &.{.f64}, .code = code.items };
}

/// Parameters: x's tag 0 and number 1, y's tag 2 and number 3.
fn binary(m: ir.Make, op: tree.Binary) Allocator.Error!ir.Body {
    const a = m.a;
    var code: List = .empty;
    try code.append(a, try passError(m, 0));
    try code.append(a, try passError(m, 2));
    const x = try m.get(1);
    const y = try m.get(3);
    const same = try m.bin(.i32_eq, try m.get(0), try m.get(2));
    const x_plain = try isTag(m, 0, .num);
    const y_plain = try isTag(m, 2, .num);
    switch (op) {
        .eq, .ne, .lt, .le, .gt, .ge => {
            // Comparable: of one kind, or a plain number with a length or
            // an angle. Others are never equal and have no order.
            const three = try m.int(@intFromEnum(Tag.bool));
            const numbers = try m.bin(.i32_and, try m.bin(.i32_lt_s, try m.get(0), three), try m.bin(.i32_lt_s, try m.get(2), three));
            try code.append(a, try m.set(4, try m.bin(.i32_or, same, try m.bin(.i32_and, numbers, try m.bin(.i32_or, x_plain, y_plain)))));
            const otherwise = switch (op) {
                .eq => try truth(m, false),
                .ne => try truth(m, true),
                else => try giveError(m, .value),
            };
            try code.append(a, try m.when(try m.bin(.i32_eq, try m.get(4), try m.int(0)), &otherwise));
            // Texts: their order against 0.
            try code.append(a, try m.when(try isTag(m, 0, .text), &.{
                try m.set(1, try m.un(.f64_convert_i32_s, try m.call(.{ .func = indexOf(.order) }, &.{ try m.un(.i32_trunc_f64_u, x), try m.un(.i32_trunc_f64_u, y) }))),
                try m.set(3, try m.num(0)),
            }));
            const cmp: ir.Op = switch (op) {
                inline .eq, .ne, .lt, .le, .gt, .ge => |o| @field(ir.Op, "f64_" ++ @tagName(o)),
                else => unreachable,
            };
            try code.append(a, try m.when(try m.bin(cmp, x, y), &try truth(m, true)));
            try code.appendSlice(a, &try truth(m, false));
            return .{ .type = .binary, .locals = &.{.i32}, .code = code.items };
        },
        .@"and", .@"or" => {
            const no = try giveError(m, .value);
            try code.append(a, try m.when(try m.bin(.i32_or, try isTag(m, 0, .text), try isTag(m, 2, .text)), &no));
            const zero = try m.num(0);
            const both = try m.bin(if (op == .@"and") .i32_and else .i32_or, try m.bin(.f64_ne, x, zero), try m.bin(.f64_ne, y, zero));
            try code.append(a, try m.when(both, &try truth(m, true)));
            try code.appendSlice(a, &try truth(m, false));
            return .{ .type = .binary, .locals = &.{}, .code = code.items };
        },
        else => {},
    }
    try code.append(a, try asNumber(m, 0));
    try code.append(a, try asNumber(m, 2));
    // The result's tag, into local 4.
    const t_x = try m.set(4, try m.get(0));
    const t_y = try m.set(4, try m.get(2));
    const t_num = try m.set(4, try m.int(0));
    const mismatch = try giveError(m, .value);
    try code.append(a, switch (op) {
        .add, .sub, .min, .max, .mod => try m.whenElse(x_plain, &.{t_y}, &.{
            try m.whenElse(try m.bin(.i32_or, y_plain, same), &.{t_x}, &mismatch),
        }),
        .mul => try m.whenElse(x_plain, &.{t_y}, &.{try m.whenElse(y_plain, &.{t_x}, &mismatch)}),
        .div => try m.whenElse(y_plain, &.{t_x}, &.{try m.whenElse(same, &.{t_num}, &mismatch)}),
        .pow => try m.whenElse(try m.bin(.i32_or, try m.get(0), try m.get(2)), &mismatch, &.{t_num}),
        .atan2 => try m.whenElse(try m.bin(.i32_or, try isTag(m, 0, .ang), try isTag(m, 2, .ang)), &mismatch, &.{try m.set(4, try m.int(@intFromEnum(Tag.ang)))}),
        else => unreachable,
    });
    if (op == .div or op == .mod) try code.append(a, try m.when(try m.bin(.f64_eq, y, try m.num(0)), &try giveError(m, .div0)));
    switch (op) {
        inline .add, .sub, .mul, .div => |o| try code.append(a, try m.set(5, try m.bin(@field(ir.Op, "f64_" ++ @tagName(o)), x, y))),
        inline .pow, .atan2, .mod => |o| try code.append(a, try m.set(5, try m.call(.{ .import = @field(ir.Import, @tagName(o)) }, &.{ x, y }))),
        // The other one where one is no number (the text "nan").
        .min, .max => {
            const y_wins = try m.bin(.i32_or, try m.bin(if (op == .min) .f64_lt else .f64_gt, y, x), try m.bin(.f64_ne, x, x));
            try code.append(a, try m.whenElse(y_wins, &.{try m.set(5, y)}, &.{try m.set(5, x)}));
        },
        else => unreachable,
    }
    try giveFinite(m, &code, try m.get(4), 5);
    return .{ .type = .binary, .locals = &.{ .i32, .f64 }, .code = code.items };
}
