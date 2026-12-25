//! Where the collector finds what a function holds: each object in a local
//! or among a call's arguments is written on a stack in memory too. What
//! may need that is marked when it is converted (`ir.Expr.hold`); here, with
//! the functions done, the marks are replaced by the writing.
//!
//! Derived from AssemblyScript 0.28.21 (src/passes/shadowstack.ts),
//! Apache-2.0: see ../assemblyscript/LICENSE-asc.txt and
//! ../assemblyscript/NOTICE.md.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ir = @import("ir.zig");
const Expr = ir.Expr;
const E = ir.Make.E;
const Error = Allocator.Error;

/// asc's `--stackSize`, where its incremental collector is used.
pub const size = 32768;

pub const Stack = struct {
    m: ir.Make,
    /// The global that says where the top is. The stack grows down.
    pointer: u32,
    /// The function that stops the program where it is full.
    check: u32,

    /// `f` without marks.
    pub fn function(s: Stack, f: ir.Program.Function) Error!ir.Program.Function {
        var w: Walk = .{ .s = s, .m = s.m, .frame = try s.m.a.create(Expr), .first = @intCast(f.params.len + f.locals.len), .result = f.result };
        w.frame.* = .{ .i32 = 0 };
        const code = try w.all(f.code);
        const n: u32 = @intCast(4 * w.slots.count());
        if (n == 0) return .{ .params = f.params, .result = f.result, .locals = f.locals, .code = if (w.marked) code else f.code };
        w.frame.* = .{ .i32 = @intCast(n) };
        var out: ir.Make.List = .empty;
        try s.push(&out, w.frame);
        const m = s.m;
        if (n > 16) {
            try out.append(m.a, try m.e(.{ .fill = .{ .at = try m.e(.{ .get_global = s.pointer }), .x = try m.int(0), .n = w.frame } }));
        } else {
            var at: u32 = 0;
            while (n - at >= 8) : (at += 8) try out.append(m.a, try m.store(.i64, try m.e(.{ .get_global = s.pointer }), at, try m.e(.{ .i64 = 0 })));
            if (n > at) try out.append(m.a, try m.store(.i32, try m.e(.{ .get_global = s.pointer }), at, try m.int(0)));
        }
        try out.appendSlice(m.a, code);
        // One with a result has returned it by now.
        if (f.result == null) try out.append(m.a, try s.pop(w.frame));
        return .{
            .params = f.params,
            .result = f.result,
            .locals = try std.mem.concat(m.a, ir.Val, &.{ f.locals, w.temps.keys() }),
            .code = out.items,
        };
    }

    /// One that calls `f`, exported, with those of its arguments on the
    /// stack that are objects.
    pub fn exported(s: Stack, f: ir.Program.Function, index: u32, objects: []const u32) Error!ir.Program.Function {
        const m = s.m;
        const frame = try m.int(@intCast(4 * objects.len));
        var out: ir.Make.List = .empty;
        try s.push(&out, frame);
        for (objects, 0..) |l, i| try out.append(m.a, try m.store(.i32, try m.e(.{ .get_global = s.pointer }), @intCast(4 * i), try m.get(l)));
        const args = try m.a.alloc(*const Expr, f.params.len);
        for (args, 0..) |*x, i| x.* = try m.get(@intCast(i));
        const x = try m.call(.{ .func = index }, args);
        const held: u32 = @intCast(f.params.len);
        try out.append(m.a, if (f.result == null) x else try m.set(held, x));
        try out.append(m.a, try s.pop(frame));
        if (f.result != null) try out.append(m.a, try m.e(.{ .ret = try m.get(held) }));
        return .{ .params = f.params, .result = f.result, .locals = if (f.result) |v| try m.a.dupe(ir.Val, &.{v}) else &.{}, .code = out.items };
    }

    fn push(s: Stack, out: *ir.Make.List, frame: *const Expr) Error!void {
        const m = s.m;
        try out.append(m.a, try m.e(.{ .set_global = .{ .global = s.pointer, .x = try m.bin(.i32_sub, try m.e(.{ .get_global = s.pointer }), frame) } }));
        try out.append(m.a, try m.call(.{ .func = s.check }, &.{}));
    }

    fn pop(s: Stack, frame: *const Expr) E {
        const m = s.m;
        return m.e(.{ .set_global = .{ .global = s.pointer, .x = try m.bin(.i32_add, try m.e(.{ .get_global = s.pointer }), frame) } });
    }
};

/// Through one function, in the order asc goes, which decides the places.
const Walk = struct {
    s: Stack,
    m: ir.Make,
    marked: bool = false,
    /// Each local's place on the stack; those of arguments come after all
    /// locals, by how many are held around them.
    slots: std.AutoArrayHashMapUnmanaged(u64, void) = .empty,
    held: u32 = 0,
    /// How many bytes, known at the end.
    frame: *Expr,
    /// The first local after the function's own.
    first: u32,
    /// Those needed besides, one for each type.
    temps: std.AutoArrayHashMapUnmanaged(ir.Val, void) = .empty,
    /// What the function gives.
    result: ?ir.Val,

    fn slot(w: *Walk, key: u64) Error!u32 {
        w.marked = true;
        return @intCast(4 * (try w.slots.getOrPut(w.m.a, key)).index);
    }

    fn temp(w: *Walk, v: ir.Val) Error!u32 {
        return w.first + @as(u32, @intCast((try w.temps.getOrPut(w.m.a, v)).index));
    }

    fn all(w: *Walk, xs: []const *const Expr) Error![]const *const Expr {
        const out = try w.m.a.alloc(*const Expr, xs.len);
        for (xs, out) |x, *y| y.* = try w.at(x);
        return out;
    }

    /// What is marked; null: `x` is not. Null objects need no place.
    fn under(w: *Walk, x: *const Expr) ?struct { x: *const Expr, needs: bool } {
        if (x.* != .hold) return null;
        w.marked = true;
        var y = x;
        while (y.* == .hold) y = y.hold;
        return .{ .x = y, .needs = y.* != .i32 or y.i32 != 0 };
    }

    fn arguments(w: *Walk, args: []const *const Expr, first: ?*const Expr) Error!struct { []const *const Expr, ?*const Expr } {
        const out = try w.m.a.alloc(*const Expr, args.len);
        const places = try w.m.a.alloc(?u32, args.len);
        var n: u32 = 0;
        for (args, out, places) |x, *y, *place| {
            y.* = x;
            place.* = null;
            const u = w.under(x) orelse continue;
            y.* = u.x;
            if (!u.needs) continue;
            place.* = try w.slot(@as(u64, 1 << 32) + w.held + n);
            n += 1;
        }
        w.held += n;
        const f = if (first) |x| try w.at(x) else null;
        const m = w.m;
        for (out, places) |*y, place| {
            y.* = try w.at(y.*);
            const p = place orelse continue;
            const t = try w.temp(.i32);
            y.* = try m.e(.{ .seq = .{ .code = try m.list(&.{
                try m.set(t, y.*),
                try m.store(.i32, try m.e(.{ .get_global = w.s.pointer }), p, try m.get(t)),
            }), .x = try m.get(t) } });
        }
        w.held -= n;
        return .{ out, f };
    }

    /// `x` into the local, and on the stack.
    fn local(w: *Walk, l: u32, x: *const Expr) Error!?*const Expr {
        const u = w.under(x) orelse return null;
        const m = w.m;
        const y = try w.at(u.x);
        const tee = try m.e(.{ .tee = .{ .local = l, .x = y } });
        if (!u.needs) return tee;
        return try m.store(.i32, try m.e(.{ .get_global = w.s.pointer }), try w.slot(l), tee);
    }

    fn at(w: *Walk, x: *const Expr) E {
        const m = w.m;
        return switch (x.*) {
            .i32, .i64, .f32, .f64, .get, .get_global, .br, .@"unreachable", .pages => x,
            .hold => |y| w.at(y),
            .set => |s| if (try w.local(s.local, s.x)) |y| (if (y.* == .tee) m.set(s.local, y.tee.x) else y) else m.set(s.local, try w.at(s.x)),
            .tee => |s| if (try w.local(s.local, s.x)) |y| (if (y.* == .tee) y else m.e(.{ .seq = .{ .code = try m.list(&.{y}), .x = try m.get(s.local) } })) else m.e(.{ .tee = .{ .local = s.local, .x = try w.at(s.x) } }),
            .un => |u| m.un(u.op, try w.at(u.x)),
            .bin => |b| both: {
                const l = try w.at(b.x);
                break :both m.bin(b.op, l, try w.at(b.y));
            },
            .load => |l| {
                var y = l;
                if (l.at) |p| y.at = try w.at(p);
                return m.e(.{ .load = y });
            },
            .load_byte => |l| m.e(.{ .load_byte = .{ .at = try w.at(l.at), .offset = l.offset } }),
            .store => |s| {
                var y = s;
                if (s.at) |p| y.at = try w.at(p);
                y.x = try w.at(s.x);
                return m.e(.{ .store = y });
            },
            .set_global => |s| m.e(.{ .set_global = .{ .global = s.global, .x = try w.at(s.x) } }),
            .call => |c| m.e(.{ .call = .{ .f = c.f, .args = (try w.arguments(c.args, null))[0] } }),
            .call_indirect => |c| {
                const args, const f = try w.arguments(c.args, c.f);
                return m.e(.{ .call_indirect = .{ .params = c.params, .result = c.result, .f = f.?, .args = args } });
            },
            .drop => |y| m.e(.{ .drop = try w.at(y) }),
            .seq => |s| {
                const code = try w.all(s.code);
                return m.e(.{ .seq = .{ .code = code, .x = try w.at(s.x) } });
            },
            .pick => |p| {
                const c = try w.at(p.c);
                const y = try w.at(p.x);
                return m.e(.{ .pick = .{ .type = p.type, .c = c, .x = y, .y = try w.at(p.y) } });
            },
            .select => |s| {
                const y = try w.at(s.x);
                const z = try w.at(s.y);
                return m.e(.{ .select = .{ .x = y, .y = z, .c = try w.at(s.c) } });
            },
            .@"if" => |i| {
                const c = try w.at(i.c);
                const then = try w.all(i.then);
                return m.e(.{ .@"if" = .{ .c = c, .then = then, .@"else" = try w.all(i.@"else") } });
            },
            .block => |b| m.e(.{ .block = .{ .label = b.label, .code = try w.all(b.code), .type = b.type } }),
            .loop => |b| m.e(.{ .loop = .{ .label = b.label, .code = try w.all(b.code) } }),
            .br_value => |b| m.e(.{ .br_value = .{ .label = b.label, .x = try w.at(b.x) } }),
            .br_if => |b| m.e(.{ .br_if = .{ .label = b.label, .c = try w.at(b.c) } }),
            .br_table => |b| m.e(.{ .br_table = .{ .labels = b.labels, .other = b.other, .x = try w.at(b.x) } }),
            .ret => |y| w.returned(y),
            .grow => |y| m.e(.{ .grow = try w.at(y) }),
            .copy => |b| m.e(.{ .copy = try w.bytes(b) }),
            .fill => |b| m.e(.{ .fill = try w.bytes(b) }),
        };
    }

    fn bytes(w: *Walk, b: Expr.Bytes) Error!Expr.Bytes {
        const p = try w.at(b.at);
        const x = try w.at(b.x);
        return .{ .at = p, .x = x, .n = try w.at(b.n) };
    }

    /// The stack is as it was before.
    fn returned(w: *Walk, x: ?*const Expr) E {
        const m = w.m;
        const none: ir.Label = @fromBackingInt(std.math.maxInt(u32));
        const y = x orelse return m.block(none, &.{ try w.s.pop(w.frame), try m.e(.{ .ret = null }) });
        if (y.* == .@"unreachable") return m.e(.{ .ret = y });
        const t = try w.temp(w.result.?);
        return m.block(none, &.{ try m.set(t, try w.at(y)), try w.s.pop(w.frame), try m.e(.{ .ret = try m.get(t) }) });
    }
};
