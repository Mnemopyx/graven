//! Calls of what asc's library declares and the compiler itself provides:
//! mostly Wasm's own operations. What of it is not here is reported as not
//! implemented.
//!
//! Derived from AssemblyScript 0.28.21 (src/builtins.ts), Apache-2.0: see
//! ../assemblyscript/LICENSE-asc.txt and ../assemblyscript/NOTICE.md.

const std = @import("std");
const Allocator = std.mem.Allocator;
const as = @import("graven_assemblyscript");
const ir = @import("ir.zig");
const fold = @import("fold.zig");
const convert = @import("convert.zig");
const objects = @import("objects.zig");
const Converter = convert.Converter;
const How = convert.How;
const Element = @import("program.zig").Element;
const Type = @import("types.zig").Type;
const Class = @import("class.zig").Class;
const Node = as.Node;
const Range = as.ast.Range;
const Code = as.diagnostics.Code;
const Expr = ir.Expr;
const E = ir.Make.E;
const Error = Allocator.Error;

const Builtin = enum {
    isBoolean,
    isInteger,
    isSigned,
    isFloat,
    isVector,
    isReference,
    isString,
    isArray,
    isArrayLike,
    isFunction,
    isNullable,
    isManaged,
    isVoid,
    lengthof,
    offsetof,
    nameof,
    idof,
    instantiate,
    call_indirect,
    isDefined,
    isConstant,
    sizeof,
    alignof,
    clz,
    ctz,
    popcnt,
    rotl,
    rotr,
    abs,
    max,
    min,
    ceil,
    floor,
    nearest,
    trunc,
    copysign,
    sqrt,
    reinterpret,
    changetype,
    isNaN,
    isFinite,
    load,
    store,
    add,
    sub,
    mul,
    div,
    rem,
    eq,
    ne,
    select,
    @"unreachable",
    assert,
    unchecked,
    ERROR,
    WARNING,
    INFO,
    @"inline.always",
    __visit_globals,
    __visit_members,
    @"memory.size",
    @"memory.grow",
    @"memory.copy",
    @"memory.fill",
    @"memory.data",
};

/// Compiles a call of `e`, a function marked `@builtin`. `this`: what it
/// is written as a method of.
pub fn call(c: *Converter, e: *const Element, this: ?*const Node, node: *const Node, want: Type) E {
    const s = node.data.call;
    const inside = e.parent.?.what == .namespace;
    const name = if (inside) try std.fmt.allocPrint(c.a, "{s}.{s}", .{ e.parent.?.name, e.name }) else e.name;
    var b: Call = .{ .c = c, .node = node, .args = s.arguments, .want = want, .name = e.name, .of = e };
    if (e.class()) |k| {
        if (std.mem.eql(u8, k.prototype.name, "Function") and std.mem.eql(u8, e.name, "call")) return b.functionCall(k.arguments.?[0], this.?);
        return c.not(node, "String.raw");
    }
    if (s.type_arguments) |given| {
        if (e.what.function.node.type_parameters == null) {
            c.report(.type_is_not_generic, node.range, &.{try e.internalName(c.a)});
            return c.trap();
        }
        // Each that takes types takes one.
        if (given.len > 1) {
            c.report(.expected_type_arguments_but_got, given[0].range.join(given[given.len - 1].range), &.{ "1", try c.count(given.len) });
        } else b.type = try c.typeOf(given[0]);
    }
    if (std.meta.stringToEnum(Builtin, name)) |what| return b.run(what);
    if (!inside) if (Type.named(name)) |t| {
        if (try b.arguments(1, 1)) {
            c.type = t;
            return c.trap();
        }
        return c.expression(b.args[0], t, .{ .explicit = true });
    };
    // `i32.clz` is `clz<i32>`, `i64.load8_u` is `load<u8>` where an i64 is
    // wanted, and so on.
    if (inside) if (std.meta.stringToEnum(ir.Val, e.parent.?.name)) |v| {
        const t = Type.named(@tagName(v)).?;
        const unsigned = std.mem.endsWith(u8, e.name, "_u");
        var base = e.name;
        if (std.mem.endsWith(u8, base, "_s") or unsigned) base = base[0 .. base.len - 2];
        b.type = if (unsigned) (if (v == .i64) .u64 else .u32) else t;
        b.want = b.type.?;
        for ([_]Builtin{ .load, .store }) |what| if (std.mem.startsWith(u8, base, @tagName(what))) {
            const bits = base[@tagName(what).len..];
            b.want = t;
            b.exact = true;
            if (bits.len > 0) b.type = std.meta.stringToEnum(Type, try std.fmt.allocPrint(c.a, "{c}{s}", .{ @as(u8, if (unsigned) 'u' else 'i'), bits })) orelse break;
            return b.run(what);
        };
        if (std.mem.startsWith(u8, base, "reinterpret_")) return b.run(.reinterpret);
        if (std.meta.stringToEnum(Builtin, base)) |what| return b.run(what);
    };
    return c.not(s.callee, name);
}

const Call = struct {
    c: *Converter,
    node: *const Node,
    name: []const u8,
    of: *const Element,
    /// Between `<` and `>`, or what its name says.
    type: ?Type = null,
    args: []const *Node,
    want: Type,
    /// What is stored is of the type wanted, not of `type`.
    exact: bool = false,

    // What it was given; each says whether that is wrong, reported.

    fn typesRange(b: *const Call) Range {
        const s = b.node.data.call;
        const given = s.type_arguments orelse return s.callee.range;
        return given[0].range.join(given[given.len - 1].range);
    }

    fn noType(b: *const Call) Error!bool {
        if (b.type != null) b.c.report(.type_is_not_generic, b.typesRange(), &.{try b.of.internalName(b.c.a)});
        return b.type != null;
    }

    fn typeNeeded(b: *const Call) bool {
        if (b.type == null) b.c.report(.expected_type_arguments_but_got, b.node.range, &.{ "1", "0" });
        return b.type == null;
    }

    fn arguments(b: *const Call, least: usize, most: usize) Error!bool {
        const given = b.args.len;
        if (given >= least and given <= most) return false;
        const code: Code = if (given < least and least < most) .expected_at_least_arguments_but_got else .expected_arguments_but_got;
        b.c.report(code, b.node.range, &.{ try b.c.count(if (given < least) least else most), try b.c.count(given) });
        return true;
    }

    fn unfit(b: *const Call, t: Type) E {
        return b.c.fail(.operation_cannot_be_applied_to_type, b.typesRange(), &.{ b.name, t.text() });
    }

    // Its operands

    /// The first, as the type given or else what `alone` makes of it.
    fn first(b: *const Call, alone: Type, wrap: bool) E {
        return if (b.type) |t|
            b.c.expression(b.args[0], t, .{ .implicit = true, .wrap = wrap })
        else
            b.c.expression(b.args[0], alone, .{ .wrap = wrap });
    }

    const Two = struct { x: *const Expr, y: *const Expr, type: Type };

    /// Both, alike: a number written first takes the type of the second.
    /// Null: they have no value, or `integers` are wanted and they are not.
    fn both(b: *const Call, wrap: bool, integers: bool) Error!union(enum) { two: Two, unfit: Type } {
        const c = b.c;
        var x = try b.first(.auto, wrap);
        var t = c.type;
        if (t == .void or (integers and !t.isInteger())) return .{ .unfit = t };
        const written = b.args[0].data == .integer or b.args[0].data == .float;
        const y = if (b.type == null and written) y: {
            const y = try c.expression(b.args[1], t, .{ .wrap = wrap });
            if (c.type != t) {
                t = c.type;
                x = try c.expression(b.args[0], t, .{ .implicit = true, .wrap = wrap });
            }
            break :y y;
        } else try c.expression(b.args[1], t, .{ .implicit = true, .wrap = wrap });
        if (t == .void or (integers and !t.isInteger())) return .{ .unfit = t };
        return .{ .two = .{ .x = x, .y = y, .type = t } };
    }

    fn un(b: *const Call, comptime name: []const u8, t: Type, x: *const Expr) E {
        return switch (t.val()) {
            inline else => |v| if (comptime @hasField(ir.Op, @tagName(v) ++ "_" ++ name)) b.c.m.un(@field(ir.Op, @tagName(v) ++ "_" ++ name), x) else unreachable,
        };
    }

    fn bin(b: *const Call, comptime name: []const u8, t: Type, x: *const Expr, y: *const Expr) E {
        return switch (t.val()) {
            inline else => |v| if (comptime @hasField(ir.Op, @tagName(v) ++ "_" ++ name)) b.c.m.bin(@field(ir.Op, @tagName(v) ++ "_" ++ name), x, y) else unreachable,
        };
    }

    fn run(b: *const Call, what: Builtin) E {
        const c = b.c;
        const m = c.m;
        switch (what) {
            .isBoolean, .isInteger, .isSigned, .isFloat, .isVector, .isReference, .isString, .isArray, .isArrayLike, .isFunction, .isNullable, .isManaged, .isVoid, .lengthof, .nameof, .idof => {
                return b.ofType(what);
            },
            .@"inline.always" => {
                if (try b.noType() or try b.arguments(1, 1)) return c.trap();
                const flow = c.flow;
                const before = flow.flags.inlines;
                flow.flags.inlines = true;
                defer flow.flags.inlines = before;
                return c.expression(b.args[0], b.want, .{});
            },
            .__visit_globals, .__visit_members => {
                const n: usize = if (what == .__visit_globals) 1 else 2;
                c.type = .void;
                if (try b.noType() or try b.arguments(n, n)) return c.trap();
                const args = try c.a.alloc(*const Expr, n);
                for (args, b.args, 0..) |*x, y, i| x.* = try c.expression(y, if (i + 1 == n) .u32 else .usize, .{ .implicit = true });
                c.type = .void;
                const f = if (n == 1) &c.made.visit_globals else &c.made.visit_members;
                if (f.* == null) f.* = try c.functionless(null);
                return m.e(.{ .call = .{ .f = .{ .func = f.*.? }, .args = args } });
            },
            .ERROR, .WARNING, .INFO => {
                _ = try b.noType();
                const said = if (b.args.len > 0) b.args[0].range else b.node.range;
                if (what != .ERROR) return m.e(.{ .block = .{ .label = c.label(), .code = &.{} } });
                c.report(.user_defined, b.node.range, &.{c.file.tree.?.source[said.start..said.end]});
                return c.trap();
            },
            .isDefined, .isConstant => {
                c.type = .bool;
                if (try b.noType() or try b.arguments(1, 1)) return c.trap();
                if (what == .isDefined) return m.int(@intFromBool(try c.p.resolver.lookup(b.args[0], c.flow, .auto, false) != null));
                const x = try c.expression(b.args[0], .auto, .{});
                c.type = .bool;
                const yes = m.int(@intFromBool(switch (x.*) {
                    .i32, .i64, .f32, .f64 => true,
                    else => false,
                }));
                return b.after(x, try yes);
            },
            .sizeof, .alignof => {
                c.type = .usize;
                const untyped = b.typeNeeded();
                if (try b.arguments(0, 0) or untyped) return c.trap();
                const bytes: i32 = (b.type.?.size() + 7) / 8;
                if (bytes == 0) return b.unfit(b.type.?);
                return b.size(if (what == .sizeof) bytes else @ctz(bytes));
            },
            .offsetof => {
                c.type = .usize;
                const untyped = b.typeNeeded();
                if (try b.arguments(0, 1) or untyped) return c.trap();
                const k = try c.p.resolver.wrapper(b.type.?) orelse return b.unfit(b.type.?);
                if (b.args.len == 0) return b.size(@intCast(k.size));
                if (b.args[0].data != .string) return c.fail(.string_literal_expected, b.args[0].range, &.{});
                const field = b.args[0].data.string;
                if (k.field(field)) |x| if (x.offset) |at| return b.size(@intCast(at));
                return c.fail(.type_has_no_property, b.args[0].range, &.{ try k.self.internalName(c.a), field });
            },
            .instantiate => {
                if (b.typeNeeded()) return c.trap();
                return objects.instantiate(c, b.type.?, b.args, b.node);
            },
            .call_indirect => {
                if (try b.arguments(1, std.math.maxInt(i32))) return c.trap();
                const t = b.type orelse b.want;
                const f = try c.expression(b.args[0], .u32, convert.implicitly);
                const args = try c.a.alloc(*const Expr, b.args.len - 1);
                const params = try c.a.alloc(ir.Val, args.len);
                for (b.args[1..], args, params) |n, *x, *v| {
                    const y = try c.expression(n, .auto, .{});
                    x.* = try c.hold(c.type, y);
                    v.* = c.type.val();
                }
                c.type = t;
                return m.e(.{ .call_indirect = .{ .params = params, .result = Converter.valOf(t), .f = f, .args = args } });
            },
            .clz, .ctz, .popcnt => {
                if (try b.miscounted(1)) return c.trap();
                const x = try b.first(.i32, true);
                if (!c.type.isInteger()) return b.unfit(c.type);
                return m.un(switch (c.type.val()) {
                    .i32 => switch (what) {
                        .clz => .i32_clz,
                        .ctz => .i32_ctz,
                        else => .i32_popcnt,
                    },
                    else => switch (what) {
                        .clz => .i64_clz,
                        .ctz => .i64_ctz,
                        else => .i64_popcnt,
                    },
                }, x);
            },
            .rotl, .rotr => {
                if (try b.miscounted(2)) return c.trap();
                const x = try b.first(.i32, true);
                const t = c.type;
                if (t == .void) return b.unfit(t);
                const y = try c.expression(b.args[1], t, convert.implicitly);
                if (t.isFloat()) return b.unfit(t);
                if (t == .bool) return x;
                const left = what == .rotl;
                if (t.val() == .i64) return m.bin(if (left) .i64_rotl else .i64_rotr, x, y);
                if (!t.isSmall()) return m.bin(if (left) .i32_rotl else .i32_rotr, x, y);
                // One way by so many, the other way by the rest.
                const value = try c.flow.temp(t);
                try c.flow.setLocal(value, .{ .wrapped = true });
                const by = try c.flow.temp(t);
                try c.flow.setLocal(by, .{ .wrapped = true });
                const mask = t.size() - 1;
                const one = try m.bin(.i32_and, try m.e(.{ .tee = .{ .local = by, .x = y } }), try m.int(mask));
                const rest = try m.bin(.i32_and, try m.bin(.i32_sub, try m.int(0), try m.get(by)), try m.int(mask));
                return m.bin(
                    .i32_or,
                    try m.bin(if (left) .i32_shl else .i32_shr_u, try m.e(.{ .tee = .{ .local = value, .x = x } }), one),
                    try m.bin(if (left) .i32_shr_u else .i32_shl, try m.get(value), rest),
                );
            },
            .abs => {
                if (try b.miscounted(1)) return c.trap();
                const x = try b.first(.auto, true);
                const t = c.type;
                if (t == .void) return b.unfit(t);
                if (t.isFloat()) return b.un("abs", t, x);
                if (!t.isSigned()) return x;
                // (x + sign) ^ sign, the sign spread over all bits.
                const held: Type = if (t.isSmall()) .i32 else t;
                const value = try c.flow.temp(held);
                const sign = try c.flow.temp(held);
                const bits = try m.e(if (t.val() == .i64) .{ .i64 = 63 } else .{ .i32 = 31 });
                const spread = try b.bin("shr_s", t, try m.e(.{ .tee = .{ .local = value, .x = x } }), bits);
                const sum = try b.bin("add", t, try m.e(.{ .tee = .{ .local = sign, .x = spread } }), try m.get(value));
                return b.bin("xor", t, sum, try m.get(sign));
            },
            .max, .min => {
                if (try b.miscounted(2)) return c.trap();
                const two = switch (try b.both(true, false)) {
                    .two => |two| two,
                    .unfit => |t| return b.unfit(t),
                };
                const t = two.type;
                if (t.isFloat()) return if (what == .max) b.bin("max", t, two.x, two.y) else b.bin("min", t, two.x, two.y);
                const x = try c.flow.temp(t);
                try c.flow.setLocal(x, .{ .wrapped = true });
                const y = try c.flow.temp(t);
                try c.flow.setLocal(y, .{ .wrapped = true });
                return m.e(.{ .select = .{
                    .x = try m.e(.{ .tee = .{ .local = x, .x = two.x } }),
                    .y = try m.e(.{ .tee = .{ .local = y, .x = two.y } }),
                    .c = try c.compute(if (what == .max) .gt else .lt, try m.get(x), try m.get(y), t),
                } });
            },
            .ceil, .floor, .nearest, .trunc => {
                if (try b.miscounted(1)) return c.trap();
                const x = try b.first(.auto, false);
                const t = c.type;
                if (t == .void) return b.unfit(t);
                if (t.isInteger()) return x;
                return switch (what) {
                    .ceil => b.un("ceil", t, x),
                    .floor => b.un("floor", t, x),
                    .nearest => b.un("nearest", t, x),
                    else => b.un("trunc", t, x),
                };
            },
            .copysign => {
                if (try b.miscounted(2)) return c.trap();
                const x = try b.first(.f64, false);
                const t = c.type;
                if (t == .void) return b.unfit(t);
                const y = try c.expression(b.args[1], t, convert.implicitly);
                return if (t.isFloat()) b.bin("copysign", t, x, y) else b.unfit(t);
            },
            .sqrt => {
                if (try b.miscounted(1)) return c.trap();
                const x = try b.first(.f64, false);
                return if (c.type.isFloat()) b.un("sqrt", c.type, x) else b.unfit(c.type);
            },
            .reinterpret => {
                const untyped = b.typeNeeded();
                if (try b.arguments(1, 1) or untyped) return c.trap();
                const t = b.type.?;
                if (t.isSmall() or t == .void) return b.unfit(t);
                const from: Type = switch (t.val()) {
                    .i32 => .f32,
                    .i64 => .f64,
                    .f32 => .i32,
                    .f64 => .i64,
                };
                const x = try c.expression(b.args[0], from, convert.implicitly);
                c.type = t;
                return m.un(switch (t.val()) {
                    .i32 => .i32_reinterpret_f32,
                    .i64 => .i64_reinterpret_f64,
                    .f32 => .f32_reinterpret_i32,
                    .f64 => .f64_reinterpret_i64,
                }, x);
            },
            .changetype => {
                const untyped = b.typeNeeded();
                if (try b.arguments(1, 1) or untyped) return c.trap();
                const t = b.type.?;
                const x = try c.expression(b.args[0], .auto, .{});
                const from = c.type;
                c.type = t;
                if (from.changeable(t)) return x;
                c.report(.type_cannot_be_changed_to_type, b.node.range, &.{ from.text(), t.text() });
                return c.trap();
            },
            .isNaN, .isFinite => {
                if (try b.arguments(1, 1)) {
                    c.type = .bool;
                    return c.trap();
                }
                const x = try b.first(.auto, false);
                const t = c.type;
                c.type = .bool;
                if (t == .void or t == .bool or t.isReference()) return b.unfit(t);
                if (t.isInteger()) return b.after(x, try m.int(@intFromBool(what == .isFinite)));
                var held = x;
                const again = if (x.* == .get) try m.get(x.get) else again: {
                    const i = try c.flow.temp(t);
                    held = try c.tee(i, x);
                    break :again try m.get(i);
                };
                if (what == .isNaN) return b.bin("ne", t, held, again);
                return b.bin("eq", t, try b.bin("sub", t, held, again), try m.e(t.val().zero()));
            },
            .load => return b.loaded(),
            .store => return b.stored(),
            .add, .sub, .mul, .div, .rem, .eq, .ne => {
                if (try b.miscounted(2)) return c.trap();
                const two = switch (try b.both(false, what == .rem)) {
                    .two => |two| two,
                    .unfit => |t| return b.unfit(t),
                };
                if (what == .eq or what == .ne) c.type = .i32;
                return c.compute(switch (what) {
                    .add => .add,
                    .sub => .sub,
                    .mul => .mul,
                    .div => .div,
                    .rem => .rem,
                    .eq => .eq,
                    else => .ne,
                }, two.x, two.y, two.type);
            },
            .select => {
                if (try b.miscounted(3)) return c.trap();
                const x = try b.first(.auto, false);
                const t = c.type;
                if (t == .void) return b.unfit(t);
                const y = try c.expression(b.args[1], t, convert.implicitly);
                const cond = try c.expression(b.args[2], .bool, .{});
                const true_ = try c.truth(cond, c.type, b.args[2]);
                c.type = t;
                return m.e(.{ .select = .{ .x = x, .y = y, .c = true_ } });
            },
            .@"unreachable" => {
                _ = try b.noType();
                _ = try b.arguments(0, 0);
                return c.trap();
            },
            .assert => {
                if (try b.miscounted(1 + b.args.len - @min(1, b.args.len)) or try b.arguments(1, 2)) return c.trap();
                const x = try b.first(.bool, true);
                const t = c.type;
                c.type = t.nonNull();
                if (c.p.no_assert) return x;
                if (fold.value(x, c.globals.items)) |v| if (switch (v) {
                    .i32 => |i| i != 0,
                    .i64 => |i| i != 0,
                    .f32 => |f| f != 0 and f == f,
                    .f64 => |f| f != 0 and f == f,
                    else => false,
                }) return x;
                var otherwise: ir.Make.List = .empty;
                try objects.abort(c, if (b.args.len == 2) b.args[1] else null, b.node, &otherwise);
                if (b.want == .void) {
                    c.type = .void;
                    if (t == .void) return c.trap();
                    return m.when(try b.isZero(t, x), otherwise.items);
                }
                c.type = t.nonNull();
                if (t == .void) return c.trap();
                const held = try c.flow.temp(t);
                if (t.isSmall()) try c.flow.setLocal(held, .{ .wrapped = true });
                const again = try m.get(held);
                const none = try m.e(.{ .seq = .{ .code = otherwise.items[0 .. otherwise.items.len - 1], .x = otherwise.items[otherwise.items.len - 1] } });
                const tee = try c.tee(held, x);
                if (t.isInteger() and t.val() == .i32 and t != .isize and t != .usize)
                    return m.e(.{ .pick = .{ .type = .i32, .c = tee, .x = again, .y = none } });
                return m.e(.{ .pick = .{ .type = t.val(), .c = try b.isZero(t, tee), .x = none, .y = again } });
            },
            .unchecked => {
                if (try b.noType() or try b.arguments(1, 1)) return c.trap();
                const flags = &c.flow.flags;
                const already = flags.unchecked;
                flags.unchecked = true;
                const x = try c.expression(b.args[0], b.want, .{});
                if (!already) flags.unchecked = false;
                return x;
            },
            .@"memory.size" => {
                c.type = .i32;
                if (try b.noType() or try b.arguments(0, 0)) return c.trap();
                return m.e(.pages);
            },
            .@"memory.grow" => {
                c.type = .i32;
                if (try b.noType() or try b.arguments(1, 1)) return c.trap();
                return m.e(.{ .grow = try c.expression(b.args[0], .i32, convert.implicitly) });
            },
            .@"memory.copy", .@"memory.fill" => {
                c.type = .void;
                if (try b.noType() or try b.arguments(3, 3)) return c.trap();
                const at = try c.expression(b.args[0], .usize, convert.implicitly);
                const x = try c.expression(b.args[1], if (what == .@"memory.copy") .usize else .u8, convert.implicitly);
                const n = try c.expression(b.args[2], .usize, convert.implicitly);
                c.type = .void;
                return m.e(if (what == .@"memory.copy") .{ .copy = .{ .at = at, .x = x, .n = n } } else .{ .fill = .{ .at = at, .x = x, .n = n } });
            },
            .@"memory.data" => return b.data(),
        }
    }

    fn isZero(b: *const Call, t: Type, x: *const Expr) E {
        const m = b.c.m;
        return switch (t.val()) {
            .i32 => m.un(.i32_eqz, x),
            .i64 => m.un(.i64_eqz, x),
            .f32 => m.bin(.f32_eq, x, try m.e(.{ .f32 = 0 })),
            .f64 => m.bin(.f64_eq, x, try m.num(0)),
        };
    }

    /// `f.call(this, …)`, `f` of type `t`.
    fn functionCall(b: *const Call, t: Type, f: *const Node) E {
        const c = b.c;
        const s = t.signature().?;
        if (try b.noType() or try b.arguments(1 + s.required, 1 + s.params.len)) {
            c.type = s.result;
            return c.trap();
        }
        const x = try c.expression(f, t, convert.implicitly);
        const first_ = b.args[0];
        const this = if (s.this) |u|
            try c.expression(first_, u, convert.implicitly)
        else if (first_.data != .null)
            return c.fail(.this_cannot_be_referenced_in_current_location, first_.range, &.{})
        else
            null;
        return c.callIndirect(s, x, b.args[1..], b.node, this, b.want == .void);
    }

    /// Whether it has not `n` arguments.
    fn miscounted(b: *const Call, n: usize) Error!bool {
        if (!try b.arguments(n, n)) return false;
        if (b.type) |t| if (b.node.data.call.type_arguments != null and b.node.data.call.type_arguments.?.len > 1) {
            b.c.type = t;
        };
        return true;
    }

    /// `x` for what it does, if anything, then `y`.
    fn after(b: *const Call, x: *const Expr, y: *const Expr) E {
        if (fold.pure(x)) return y;
        const m = b.c.m;
        return m.e(.{ .seq = .{ .code = try m.list(&.{try m.e(.{ .drop = x })}), .x = y } });
    }

    fn ofType(b: *const Call, what: Builtin) E {
        const c = b.c;
        const s = b.node.data.call;
        var x: ?*const Expr = null;
        const t: ?Type = switch (b.args.len) {
            0 => b.type orelse none: {
                const given = if (s.type_arguments) |g| g.len else 0;
                c.report(.expected_type_arguments_but_got, b.typesRange(), &.{ "1", try c.count(given) });
                break :none null;
            },
            1 => t: {
                x = try b.first(.auto, false);
                break :t c.type;
            },
            else => none: {
                const range = b.args[0].range.join(b.args[b.args.len - 1].range);
                c.report(.expected_arguments_but_got, range, &.{ "1", try c.count(b.args.len) });
                break :none null;
            },
        };
        const r = &c.p.resolver;
        c.type = switch (what) {
            .lengthof => .i32,
            .idof => .u32,
            .nameof => try r.string(),
            else => .bool,
        };
        const known = t orelse return c.trap();
        const class = known.class();
        const yes = switch (what) {
            .lengthof => try c.m.int(@intCast((known.signature() orelse
                return c.fail(.type_has_no_call_signatures, b.node.range, &.{known.text()})).params.len)),
            .idof => try c.m.int(@intCast(if (known.signature()) |f| f.id else id: {
                const k = try r.wrapper(known);
                if (k == null or k.?.unmanaged()) return b.unfit(known);
                break :id k.?.id;
            })),
            .nameof => try objects.staticString(c, if (class) |k| k.self.name else if (known.isReference()) "Function" else known.text()),
            else => try c.m.int(@intFromBool(switch (what) {
                .isBoolean => known == .bool,
                .isInteger => known.isInteger(),
                .isSigned => known.isInteger() and known.isSigned(),
                .isFloat => known.isFloat(),
                .isVoid => known == .void,
                .isReference => known.isReference(),
                .isNullable => known.isNullable(),
                .isManaged => known.isManaged(),
                .isFunction => known.signature() != null,
                .isString => if (class) |k| k.assignable(try r.library("String", null)) else false,
                .isArray => if (class) |k| k.madeOf(try c.p.classNamed("Array")) else false,
                .isArrayLike => if (class) |k| arrayLike(k) else false,
                else => false,
            })),
        };
        const y = x orelse return yes;
        // One without a value is worked out as it is.
        if (known == .void) return c.m.e(.{ .seq = .{ .code = try c.m.list(&.{y}), .x = yes } });
        return b.after(y, yes);
    }

    fn arrayLike(k: *const Class) bool {
        const length = k.self.member("length") orelse return false;
        return length.what == .property and length.what.property.getter != null and
            (k.operator(.@"[]", false) != null or k.operator(.@"{}", false) != null);
    }

    /// A size as the integer wanted, else a usize.
    fn size(b: *const Call, n: i32) E {
        b.c.type = switch (b.want) {
            .i32, .u32, .i64, .u64 => b.want,
            else => .usize,
        };
        return b.c.m.e(if (b.c.type.val() == .i64) .{ .i64 = n } else .{ .i32 = n });
    }

    // Memory

    fn constant(b: *const Call, x: *const Expr) ?Expr {
        return fold.run(x, b.c.globals.items);
    }

    /// An offset or alignment, a constant. Null: it is not, or one that
    /// asc takes for a problem already told.
    fn immediate(b: *const Call, node: *const Node) Error!?u32 {
        const x = try b.c.expression(node, .usize, convert.implicitly);
        const v = b.constant(x) orelse {
            b.c.report(.expression_must_be_a_compile_time_constant, node.range, &.{});
            return null;
        };
        return if (v.i32 < 0) null else @intCast(v.i32);
    }

    fn alignment(b: *const Call, node: *const Node, natural: u32) Error!?u32 {
        const n = try b.immediate(node) orelse return null;
        if (n < 1) {
            b.c.report(.must_be_a_value_between_inclusive, node.range, &.{ "Alignment", "1", try b.c.count(natural) });
        } else if (!std.math.isPowerOfTwo(n)) {
            b.c.report(.must_be_a_power_of_two, node.range, &.{"Alignment"});
        } else return n;
        return null;
    }

    /// The offset and alignment that may be among the arguments from `at`
    /// on; null: something is wrong with them.
    fn offset(b: *const Call, at: usize, natural: u32) Error!?u32 {
        if (b.args.len <= at) return 0;
        const n = try b.immediate(b.args[at]) orelse return null;
        if (b.args.len > at + 1) _ = try b.alignment(b.args[at + 1], natural) orelse return null;
        return n;
    }

    fn loaded(b: *const Call) E {
        const c = b.c;
        const untyped = b.typeNeeded();
        if (try b.arguments(1, 3) or untyped) return c.trap();
        const t = b.type.?;
        const out = if (b.want != .auto and t.isInteger() and b.want.isInteger() and b.want.size() > t.size()) b.want else t;
        if (out == .void) {
            const problem = try b.unfit(out);
            c.type = .void;
            return problem;
        }
        const at = try c.expression(b.args[0], .usize, convert.implicitly);
        const bytes: u8 = (t.size() + 7) / 8;
        const plus = try b.offset(1, bytes);
        c.type = out;
        return c.m.e(.{ .load = .{
            .type = out.val(),
            .at = at,
            .offset = plus orelse return c.trap(),
            .bytes = if (bytes * 8 < Type.size(if (out.val() == .i64) .i64 else .i32) and t.isInteger()) bytes else null,
            .signed = t.isInteger() and t.isSigned(),
        } });
    }

    fn stored(b: *const Call) E {
        const c = b.c;
        c.type = .void;
        const untyped = b.typeNeeded();
        if (try b.arguments(2, 4) or untyped) return c.trap();
        const t = b.type.?;
        const at = try c.expression(b.args[0], .usize, convert.implicitly);
        // Storing takes what is above a small type away.
        var x = if (b.exact)
            try c.expression(b.args[1], b.want, convert.implicitly)
        else
            try c.expression(b.args[1], t, .{ .implicit = !t.isInteger() });
        var from = c.type;
        if (from == .void) {
            const problem = try b.unfit(from);
            c.type = .void;
            return problem;
        }
        if (t.isInteger() and (!from.isInteger() or from.size() < t.size())) {
            x = try c.converted(x, from, t, false, b.args[1]);
            from = t;
        }
        const bytes: u8 = (t.size() + 7) / 8;
        const plus = try b.offset(2, bytes);
        c.type = .void;
        return c.m.e(.{ .store = .{
            .type = from.val(),
            .at = at,
            .offset = plus orelse return c.trap(),
            .x = x,
            .bytes = if (from.isInteger() and bytes * 8 < Type.size(if (from.val() == .i64) .i64 else .i32)) bytes else null,
        } });
    }

    /// `memory.data`: room in the memory, or the numbers of a list in it.
    fn data(b: *const Call) E {
        const c = b.c;
        c.type = .i32;
        if (try b.arguments(1, 2)) return c.trap();
        const node = b.args[0];
        var bytes: []u8 = undefined;
        var natural: u32 = 16;
        if (b.type) |t| {
            defer c.type = .usize;
            if (t == .void or t.isReference()) return b.c.fail(.operation_cannot_be_applied_to_type, b.typesRange(), &.{ "memory.data", t.text() });
            if (node.data != .array) return c.fail(.array_literal_expected, node.range, &.{});
            const elements = node.data.array.elements;
            natural = (t.size() + 7) / 8;
            bytes = try c.a.alloc(u8, elements.len * natural);
            var all = true;
            for (elements, 0..) |n, i| {
                const x = if (n.data == .omitted) t.val().zero() else b.constant(try c.expression(n, t, convert.implicitly)) orelse {
                    all = false;
                    continue;
                };
                objects.putConstant(bytes[i * natural ..][0..natural], x);
            }
            if (!all) return c.fail(.expression_must_be_a_compile_time_constant, node.range, &.{});
        } else {
            const x = try c.expression(node, .i32, convert.implicitly);
            c.type = .usize;
            const n = (b.constant(x) orelse return c.fail(.expression_must_be_a_compile_time_constant, node.range, &.{})).i32;
            if (n < 1) return c.fail(.must_be_a_value_between_inclusive, node.range, &.{ "1", "2147483647" });
            bytes = try c.a.alloc(u8, @intCast(n));
            @memset(bytes, 0);
        }
        const aligned = if (b.args.len == 2) try b.alignment(b.args[1], natural) orelse {
            c.type = .usize;
            return c.trap();
        } else natural;
        c.type = .usize;
        return c.m.int(@intCast(try c.addData(bytes, aligned)));
    }
};
