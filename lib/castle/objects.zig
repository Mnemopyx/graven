//! What is made of classes: objects and their fields, constructors, `new`,
//! literals of strings, arrays and objects, functions as values,
//! `instanceof`, checks for null, and methods chosen by what `this` is.
//!
//! Derived from AssemblyScript 0.28.21 (src/compiler.ts, src/program.ts,
//! src/builtins.ts), Apache-2.0: see ../assemblyscript/LICENSE-asc.txt and
//! ../assemblyscript/NOTICE.md.

const std = @import("std");
const as = @import("graven_assemblyscript");
const ir = @import("ir.zig");
const fold = @import("fold.zig");
const stacks = @import("stack.zig");
const flows = @import("flow.zig");
const program = @import("program.zig");
const convert = @import("convert.zig");
const classes = @import("class.zig");
const Type = @import("types.zig").Type;
const Class = classes.Class;
const Signature = classes.Signature;
const Converter = convert.Converter;
const How = convert.How;
const implicitly = convert.implicitly;
const Element = program.Element;
const Function = program.Function;
const Property = program.Property;
const Flow = flows.Flow;
const Node = as.Node;
const Range = as.ast.Range;
const Expr = ir.Expr;
const List = ir.Make.List;
const Error = std.mem.Allocator.Error;
const E = ir.Make.E;

/// What was made for the module besides what the source declares.
pub const Made = struct {
    /// Texts in the module's data, by what they say.
    strings: std.StringHashMapUnmanaged(u32) = .empty,
    /// Where these are.
    texts: std.AutoHashMapUnmanaged(u32, void) = .empty,
    /// Methods called by way of what `this` is.
    choosers: std.ArrayList(*Function) = .empty,
    /// Functions that tell whether an object is of a class, by the class,
    /// or by the prototype for any made of it.
    checks: std.AutoArrayHashMapUnmanaged(*const Element, u32) = .empty,
    /// Functions that give the name of an enum's value.
    names: std.AutoHashMapUnmanaged(*const Element, u32) = .empty,
    /// Functions used as values, in the order of the table.
    table: std.ArrayList(Used) = .empty,
    /// Functions without a name at the top of files.
    anonymous: u32 = 0,
    /// The global that says where what is known of classes at run time is.
    /// Functions that hand the collector what is in the module's variables,
    /// and what an object points to.
    visit_globals: ?u32 = null,
    visit_members: ?u32 = null,
    /// By class, those for what it adds.
    visits: std.AutoHashMapUnmanaged(*const Class, u32) = .empty,
    rtti: ?u32 = null,
    uses_rtti: bool = false,
    /// So many classes are in what was written of them last.
    typed: ?usize = null,

    /// `kept`: what it was compiled to, where what it is made of has changed
    /// since (`Session`).
    const Used = struct { f: *Function, kept: ?ir.Callee = null };
};

// The module's data

/// What is before an object in memory: its block's size, two numbers of the
/// memory manager's, its class's ID and its own size.
const overhead = 20;
const id_at = 12;

fn blockStart(at: u64) u64 {
    return std.mem.alignForward(u64, at + 4, 16) - 4;
}

/// An object in the module's data: its address.
fn stored(c: *Converter, id: u32, payload: []const u8, gc: u32) Error!u32 {
    const size: u32 = @intCast(@max(12, blockStart(payload.len + 16)));
    const bytes = try c.a.alloc(u8, 4 + size);
    @memset(bytes, 0);
    for ([_]u32{ size, gc, 0, id, @intCast(payload.len) }, 0..) |v, i| std.mem.writeInt(u32, bytes[4 * i ..][0..4], v, .little);
    @memcpy(bytes[overhead..][0..payload.len], payload);
    const at = blockStart(c.memory);
    try c.data.append(c.a, .{ .at = @intCast(at), .bytes = bytes });
    c.memory = at + bytes.len;
    return @intCast(at + overhead);
}

fn putField(k: *const Class, payload: []u8, name: []const u8, v: u32) void {
    std.mem.writeInt(u32, payload[k.field(name).?.offset.?..][0..4], v, .little);
}

/// A constant's lowest bytes.
pub fn putConstant(to: []u8, x: Expr) void {
    var all: [8]u8 = undefined;
    std.mem.writeInt(u64, &all, switch (x) {
        .i32 => |v| @as(u32, @bitCast(v)),
        .i64 => |v| @bitCast(v),
        .f32 => |v| @as(u32, @bitCast(v)),
        .f64 => |v| @bitCast(v),
        else => unreachable,
    }, .little);
    @memcpy(to, all[0..to.len]);
}

fn storedValues(c: *Converter, t: Type, values: []const Expr, id: u32, gc: u32) Error!u32 {
    const n = t.bytes();
    const payload = try c.a.alloc(u8, values.len * n);
    for (values, 0..) |v, i| putConstant(payload[i * n ..][0..n], v);
    return stored(c, id, payload, gc);
}

/// The address of a text. It is WTF-8: half a surrogate pair may stand
/// alone.
fn stringAt(c: *Converter, text: []const u8) Error!u32 {
    const got = try c.made.strings.getOrPut(c.a, text);
    if (!got.found_existing) {
        const units = std.unicode.wtf8ToWtf16LeAlloc(c.a, text) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            error.InvalidWtf8 => unreachable,
        };
        got.value_ptr.* = try stored(c, (try c.p.resolver.library("String", null)).id, std.mem.sliceAsBytes(units), 0);
        try c.made.texts.put(c.a, got.value_ptr.*, {});
    }
    return got.value_ptr.*;
}

pub fn staticString(c: *Converter, text: []const u8) E {
    const at = try stringAt(c, text);
    c.type = try c.p.resolver.string();
    return c.m.int(@intCast(at));
}

/// The object a function used as a value is.
pub fn functionObject(c: *Converter, f: *Function) Error!i32 {
    if (f.object == null) {
        try c.made.table.append(c.a, .{ .f = f });
        const k = try c.p.resolver.library("Function", &.{f.signature.asType()});
        const payload = try c.a.alloc(u8, k.size);
        @memset(payload, 0);
        putField(k, payload, "_index", @intCast(c.made.table.items.len));
        f.object = try stored(c, k.id, payload, 0);
    }
    return @intCast(f.object.?);
}

// asc's library

/// A function of asc's library, to be called.
pub fn library(c: *Converter, name: []const u8) Error!*Function {
    const f = (try c.p.resolver.function((try c.p.global(name)).?, null, .empty, true)).?;
    _ = try c.function(f);
    return f;
}

/// Whether there is an `abort` to tell of what went wrong: `uses` may leave
/// none.
fn tells(c: *Converter) Error!bool {
    const e = try c.p.global("abort") orelse return false;
    return e.what == .function;
}

/// Tells the host, which does not come back. `message`: a string's
/// address.
fn abortWith(c: *Converter, message: *const Expr, node: *const Node) Error![]const *const Expr {
    const f = try library(c, "abort");
    const source = c.file.tree.?.source;
    const at = node.range.start;
    const start = if (std.mem.lastIndexOfScalar(u8, source[0..at], '\n')) |i| i + 1 else 0;
    const line = std.mem.countScalar(u8, source[0..at], '\n') + 1;
    // In UTF-16 units, as asc counts.
    var column: i32 = 1;
    for (source[start..at]) |b| column += switch (b) {
        0x80...0xbf => 0,
        0xf0...0xff => 2,
        else => 1,
    };
    const m = c.m;
    return m.list(&.{
        try m.call(f.callee(), &.{ message, try staticString(c, c.file.name), try m.int(@intCast(line)), try m.int(column) }),
        try c.trap(),
    });
}

pub fn abort(c: *Converter, message: ?*const Node, node: *const Node, out: *List) Error!void {
    if (!try tells(c)) return out.append(c.a, try c.trap());
    const x = if (message) |n| try c.expression(n, try c.p.resolver.string(), implicitly) else try c.m.int(0);
    try out.appendSlice(c.a, try abortWith(c, x, node));
}

/// The same where a value is wanted.
fn abortValue(c: *Converter, text: []const u8, node: *const Node) E {
    const message = try staticString(c, text);
    if (!try tells(c)) return c.trap();
    const code = try abortWith(c, message, node);
    return c.m.e(.{ .seq = .{ .code = code[0..1], .x = code[1] } });
}

/// `x`, of type `t`, unless it is null.
pub fn nonnull(c: *Converter, x: *const Expr, t: Type, node: *const Node) E {
    const m = c.m;
    const held = try c.flow.temp(t);
    try c.flow.setLocal(held, .{ .wrapped = !c.canOverflow(x, t), .nonnull = true });
    const otherwise = try abortValue(c, "Unexpected 'null' (not assigned or failed cast)", node);
    c.type = t.nonNull();
    return m.e(.{ .pick = .{ .type = .i32, .c = try c.tee(held, x), .x = try m.get(held), .y = otherwise } });
}

/// `x`, of type `t`, unless it is not of the class of `to`.
pub fn downcast(c: *Converter, x: *const Expr, t: Type, to: Type, node: *const Node) E {
    const m = c.m;
    const held = try c.flow.temp(t);
    const otherwise = try abortValue(c, "invalid downcast", node);
    const tee = try c.tee(held, x);
    const check: ir.Callee = .{ .func = try checkOf(c, &to.class().?.self) };
    c.type = to;
    if (!to.isNullable() or c.flow.isNonnull(x, t))
        return m.e(.{ .pick = .{ .type = .i32, .c = try m.call(check, &.{tee}), .x = try m.get(held), .y = otherwise } });
    const if_any = try m.e(.{ .pick = .{ .type = .i32, .c = try m.call(check, &.{try m.get(held)}), .x = try m.get(held), .y = otherwise } });
    return m.e(.{ .pick = .{ .type = .i32, .c = try m.un(.i32_eqz, tee), .x = try m.int(0), .y = if_any } });
}

// instanceof

fn checkOf(c: *Converter, of: *const Element) Error!u32 {
    const got = try c.made.checks.getOrPut(c.a, of);
    if (!got.found_existing) got.value_ptr.* = try c.functionless(null);
    return got.value_ptr.*;
}

pub fn instanceOf(c: *Converter, node: *const Node, s: @FieldType(Node.Data, "instance_of")) E {
    const m = c.m;
    const source = c.flow.source;
    if (s.type.data == .named_type) {
        const n = s.type.data.named_type;
        if (!n.nullable and n.arguments.len == 0) if (try c.p.resolver.typeName(n.name, c.flow, source.scope, c.file, false)) |e|
            if (e.what == .class and e.what.class.generic()) return instanceOfAny(c, s.expression, e);
    }
    const to = try c.typeOf(s.type) orelse {
        c.type = .bool;
        return c.trap();
    };
    const x = try c.expression(s.expression, to, .{});
    const t = c.type;
    c.type = .bool;
    if (!to.isReference()) return known(c, x, t == to);
    if (!t.isReference()) return known(c, x, false);
    const maybe_null = t.isNullable() and !to.isNullable();
    if ((if (maybe_null) t.nonNull() else t).assignable(to, false))
        return if (maybe_null) m.bin(.i32_ne, x, try m.int(0)) else known(c, x, true);
    if (t.below(to)) {
        if (!t.isUnmanaged() and !to.isUnmanaged()) return checked(c, x, t, &to.class().?.self);
        c.report(.operator_cannot_be_applied_to_types_and, node.range, &.{ "instanceof", t.text(), to.text() });
    }
    return known(c, x, false);
}

fn known(c: *Converter, x: *const Expr, yes: bool) E {
    const m = c.m;
    const y = try m.int(@intFromBool(yes));
    if (fold.pure(x)) return y;
    return m.e(.{ .seq = .{ .code = try m.list(&.{try m.e(.{ .drop = x })}), .x = y } });
}

/// Not null, and of the class, found out when it runs.
fn checked(c: *Converter, x: *const Expr, t: Type, of: *const Element) E {
    const m = c.m;
    const held = try c.flow.temp(t);
    const none = try m.un(.i32_eqz, try c.tee(held, x));
    const check = try m.call(.{ .func = try checkOf(c, of) }, &.{try m.get(held)});
    return m.e(.{ .pick = .{ .type = .i32, .c = none, .x = try m.int(0), .y = check } });
}

/// Of a class made of `e` for any type arguments.
fn instanceOfAny(c: *Converter, node: *const Node, e: *Element) E {
    const x = try c.expression(node, .auto, .{});
    const t = c.type;
    c.type = .bool;
    if (t.class()) |k| {
        if (k.madeOf(e)) return if (t.isNullable()) c.m.bin(.i32_ne, x, try c.m.int(0)) else known(c, x, true);
        var at = e.what.class.base;
        while (at) |b| : (at = b.what.class.base) if (b == k.prototype) return checked(c, x, t, e);
    }
    return known(c, x, false);
}

fn finishChecks(c: *Converter) Error!void {
    const m = c.m;
    for (c.made.checks.keys(), c.made.checks.values()) |e, index| {
        var all: classes.Classes = .empty;
        const instances: []const *Class = if (e.what == .instance) &.{e.what.instance} else e.what.class.instances.values();
        for (instances) |k| {
            if (!k.isInterface()) try all.put(c.a, k, {});
            for ((if (k.isInterface()) k.implementers else k.extenders).keys()) |x| try all.put(c.a, x, {});
        }
        const yes = c.label();
        var code: List = .empty;
        try code.append(c.a, try m.set(1, try m.load(.i32, try m.bin(.i32_sub, try m.get(0), try m.int(overhead - id_at)), 0)));
        for (all.keys()) |k| try code.append(c.a, try m.e(.{ .br_if = .{ .label = yes, .c = try m.bin(.i32_eq, try m.get(1), try m.int(@intCast(k.id))) } }));
        try code.append(c.a, try m.e(.{ .ret = try m.int(0) }));
        c.functions.items[index] = .{
            .params = &.{.i32},
            .result = .i32,
            .locals = &.{.i32},
            .code = try m.list(&.{ try m.block(yes, code.items), try m.e(.{ .ret = try m.int(1) }) }),
        };
    }
}

// Methods chosen by what `this` is

/// The function that calls `f`, or what stands for it in the class of
/// `this`.
pub fn chooser(c: *Converter, f: *Function) Error!*Function {
    if (f.chooser) |g| return g;
    const g = try c.a.create(Function);
    g.* = .{ .node = f.node, .element = f.element, .self = f.self, .arguments = f.arguments, .given = f.given, .signature = f.signature, .state = .compiled };
    g.self.what = .{ .body = g };
    g.flow = try c.flowOf(f);
    try c.reserve(g);
    f.chooser = g;
    try c.made.choosers.append(c.a, f);
    return g;
}

fn finishChooser(c: *Converter, f: *Function) Error!void {
    const m = c.m;
    const s = f.signature;
    const Way = struct { id: u32, to: *Function };
    var ways: std.ArrayList(Way) = .empty;
    var latest: std.AutoHashMapUnmanaged(*Class, *Class) = .empty;
    for (try c.p.resolver.standingFor(f)) |g| {
        if (g.state != .compiled) continue;
        if (!g.signature.assignable(s, true)) {
            try c.p.report(g.element.file, .type_is_not_assignable_to_type, g.node.name.range, &.{ g.signature.asType().text(), s.asType().text() });
            continue;
        }
        const k = g.element.class().?;
        const way = for (ways.items) |*w| {
            if (w.id == k.id) break w;
        } else try ways.addOne(c.a);
        way.* = .{ .id = k.id, .to = g };
        for (k.extenders.keys()) |x| {
            // Those that do not inherit it.
            if (x.prototype.what.class.members.contains(program.nameOf(f.node.name))) continue;
            const got = try latest.getOrPut(c.a, x);
            if (got.found_existing and got.value_ptr.*.extends(k)) continue;
            got.value_ptr.* = k;
            for (ways.items) |*w| {
                if (w.id == x.id) {
                    w.to = g;
                    break;
                }
            } else try ways.append(c.a, .{ .id = x.id, .to = g });
        }
    }
    const params = try c.paramsOf(f);
    const id: u32 = @intCast(params.len);
    var code: List = .empty;
    try code.append(c.a, try m.set(id, try m.load(.i32, try m.bin(.i32_sub, try m.get(0), try m.int(overhead - id_at)), 0)));
    for (ways.items) |w| {
        const to = w.to.signature;
        const args = try c.a.alloc(*const Expr, 1 + to.params.len);
        for (args, 0..) |*x, i| x.* = if (i < params.len) try m.get(@intCast(i)) else try m.e(to.params[i - 1].val().zero());
        var then: List = .empty;
        const more = to.params.len > s.params.len;
        if (more) try then.append(c.a, try m.e(.{ .set_global = .{ .global = try c.argumentsGlobal(), .x = try m.int(@intCast(s.params.len)) } }));
        try calls(c, if (more) try c.filling(w.to) else w.to, args, &then);
        try code.append(c.a, try m.when(try m.bin(.i32_eq, try m.get(id), try m.int(@intCast(w.id))), then.items));
    }
    if (f.element.flags.abstract or f.element.class().?.isInterface() or f.state != .compiled) {
        try code.append(c.a, try c.trap());
    } else {
        const args = try c.a.alloc(*const Expr, params.len);
        for (args, 0..) |*x, i| x.* = try m.get(@intCast(i));
        try calls(c, f, args, &code);
    }
    c.functions.items[f.chooser.?.index.?] = .{ .params = params, .result = Converter.valOf(s.result), .locals = &.{.i32}, .code = code.items };
}

fn calls(c: *Converter, f: *Function, args: []const *const Expr, out: *List) Error!void {
    const m = c.m;
    const x = try m.call(f.callee(), args);
    if (f.signature.result == .void) {
        try out.appendSlice(c.a, &.{ x, try m.e(.{ .ret = null }) });
    } else try out.append(c.a, try m.e(.{ .ret = x }));
}

/// What can only be made once all else is.
pub fn finish(c: *Converter) Error!void {
    const r = &c.p.resolver;
    for (c.made.table.items) |x| if (x.kept != null) {
        // As it was.
    } else if (x.f.element.flags.overridden) {
        _ = try chooser(c, x.f);
    } else if (x.f.signature.required < x.f.signature.params.len) {
        _ = try c.filling(x.f);
    };
    var done: usize = 0;
    while (done < c.made.choosers.items.len or r.overrides) {
        r.overrides = false;
        done = 0;
        while (done < c.made.choosers.items.len) : (done += 1)
            for (try r.standingFor(c.made.choosers.items[done])) |g| {
                _ = try c.function(g);
            };
        try c.compileWaiting();
    }
    for (c.made.choosers.items) |f| try finishChooser(c, f);
    try finishChecks(c);
    if (c.made.uses_rtti) try writeTypes(c);
    if (c.made.visit_globals) |f| try visitGlobals(c, f);
    if (c.made.visit_members) |f| try visitMembers(c, f);
    const table = try c.a.alloc(ir.Callee, c.made.table.items.len);
    for (c.made.table.items, table) |x, *to| {
        const f = x.f;
        to.* = x.kept orelse (if (f.element.flags.overridden) f.chooser.? else if (f.signature.required < f.signature.params.len) f.filling.? else f).callee();
    }
    c.table = table;
}

/// asc's flags for each managed class (`~lib/shared/typeinfo`), by ID.
fn writeTypes(c: *Converter) Error!void {
    const r = &c.p.resolver;
    const Of = struct { name: []const u8, flag: u32 };
    const all = r.managed.items;
    if (all.len == c.made.typed) return;
    c.made.typed = all.len;
    const words = try c.a.alloc(u32, 1 + all.len);
    words[0] = @intCast(all.len);
    const view = try c.p.classNamed("ArrayBufferView");
    for (all, words[1..]) |k, *flags| {
        flags.* = if (pointerFree(c, k)) 1 << 5 else 0;
        if (k.prototype != view and k.madeOf(view)) {
            flags.* |= 1 | valueFlags(k.operator(.@"[]", false).?.signature.result) << 6;
            continue;
        }
        for ([_]Of{ .{ .name = "Array", .flag = 1 << 1 }, .{ .name = "Set", .flag = 1 << 3 }, .{ .name = "Map", .flag = 1 << 4 }, .{ .name = "StaticArray", .flag = 1 << 2 } }) |of| {
            const given = k.argumentsTo(try c.p.classNamed(of.name)) orelse continue;
            flags.* |= of.flag | valueFlags(given[given.len - 1]) << 6;
            if (given.len == 2) flags.* |= valueFlags(given[0]) << 15;
            break;
        }
    }
    const at = try c.addData(std.mem.sliceAsBytes(words), 16);
    c.globals.items[c.made.rtti.?].init = try c.m.int(@intCast(at));
}

fn valueFlags(t: Type) u32 {
    var flags = @as(u32, 1) << @intCast(@ctz(t.bytes()));
    if (t.isSigned()) flags |= 1 << 5;
    if (t.isFloat()) flags |= 1 << 6;
    if (t.isNullable()) flags |= 1 << 7;
    if (t.isManaged()) flags |= 1 << 8;
    return flags;
}

fn pointerFree(c: *Converter, k: *const Class) bool {
    for (k.self.members.values()) |m| if (m.what == .property) if (m.what.property.instance) |x|
        if (x.isField() and x.type.isManaged()) return false;
    if (!k.self.members.contains("__visit")) return true;
    for ([_][]const u8{ "Array", "StaticArray", "Set", "Map" }) |name| if (k.prototype == c.p.globals.get(name)) {
        for (k.arguments.?) |t| if (t.isManaged()) return false;
        return true;
    };
    return false;
}

// What the collector asks

/// `f`: hands `__visit` each object in a module variable, with what it was
/// given.
fn visitGlobals(c: *Converter, f: u32) Error!void {
    const visit = (try c.p.resolver.function((try c.p.global("__visit")).?, null, .empty, true)).?;
    _ = try c.functionNow(visit);
    var code: List = .empty;
    const files = try c.a.dupe(*program.File, c.p.files.values());
    std.sort.insertion(*program.File, files, c.p.files.values()[0], inTurn);
    for (files) |file| try visitThose(c, &file.element, visit, &code);
    c.functions.items[f] = .{ .params = &.{.i32}, .result = null, .locals = &.{.i32}, .code = code.items };
}

/// asc's order of files: its library's, then the program's first, then what
/// those of the library import, then the program's others.
fn inTurn(first: *program.File, x: *program.File, y: *program.File) bool {
    return turn(first, x) < turn(first, y);
}

fn turn(first: *const program.File, x: *const program.File) usize {
    if (x == first) return 1000;
    if (!x.library) return 3000;
    const name = x.path["~lib/".len..];
    if (std.mem.indexOfScalar(u8, name, '/') == null) {
        for (program.library_files, 0..) |l, i| if (std.mem.eql(u8, l.path, x.path)) return i;
        return 999;
    }
    const imported = [_][]const u8{
        "rt/common",   "shared/runtime", "util/sort",     "util/bytes",      "util/string",  "util/error", "bindings/dom", "util/hash", "util/math",
        "util/memory", "util/number",    "bindings/node", "shared/typeinfo", "util/casemap", "util/uri",   "rt/tlsf",      "rt/itcms",  "rt/tcms",
    };
    for (imported, 2000..) |n, i| if (std.mem.eql(u8, n, name)) return i;
    return 2999;
}

fn visitThose(c: *Converter, in: *const Element, visit: *Function, out: *List) Error!void {
    const m = c.m;
    for (in.members.values()) |e| {
        if (e.parent != in) continue;
        if (e.what != .global) {
            try visitThose(c, e, visit, out);
            continue;
        }
        const g = &e.what.global;
        if (g.state != .done or g.type == null or !g.type.?.isManaged()) continue;
        if (g.value) |v| {
            if (v.i32 != 0) try out.append(c.a, try m.call(visit.callee(), &.{ try m.e(v), try m.get(0) }));
        } else try out.append(c.a, try m.when(
            try m.e(.{ .tee = .{ .local = 1, .x = try m.e(.{ .get_global = g.index }) } }),
            &.{try m.call(visit.callee(), &.{ try m.get(1), try m.get(0) })},
        ));
    }
}

/// `f`: hands `__visit` each object the one it is given points to, by its
/// class.
fn visitMembers(c: *Converter, f: u32) Error!void {
    const m = c.m;
    const visit = (try c.p.resolver.function((try c.p.global("__visit")).?, null, .empty, true)).?;
    _ = try c.functionNow(visit);
    const all = try c.a.dupe(*Class, c.p.resolver.managed.items);
    const labels = try c.a.alloc(ir.Label, all.len);
    for (labels) |*l| l.* = c.label();
    const other = c.label();
    var x = try m.block(labels[0], &.{try m.e(.{ .br_table = .{
        .labels = labels,
        .other = other,
        .x = try m.load(.i32, try m.bin(.i32_sub, try m.get(0), try m.int(overhead - id_at)), 0),
    } })});
    for (all, 0..) |k, i| {
        const then = try m.e(.{ .ret = null });
        const code: []const *const Expr = if (pointerFree(c, k)) &.{ x, then } else &.{ x, try m.call(.{ .func = try visitsOf(c, k, visit) }, &.{ try m.get(0), try m.get(1) }), then };
        x = try m.block(if (i + 1 < all.len) labels[i + 1] else other, code);
    }
    c.functions.items[f] = .{ .params = &.{ .i32, .i32 }, .result = null, .locals = &.{}, .code = try m.list(&.{ x, try c.trap() }) };
}

fn visitsOf(c: *Converter, k: *const Class, visit: *Function) Error!u32 {
    if (c.made.visits.get(k)) |f| return f;
    const m = c.m;
    const index = try c.functionless(null);
    try c.made.visits.put(c.a, k, index);
    var code: List = .empty;
    if (k.base) |b| try code.append(c.a, try m.call(.{ .func = try visitsOf(c, b, visit) }, &.{ try m.get(0), try m.get(1) }));
    const own = if (k.self.file.library) k.self.member("__visit") else null;
    if (own) |e| {
        const f = (try c.p.resolver.function(e, null, .empty, true)).?;
        _ = try c.function(f);
        try code.append(c.a, try m.call(f.callee(), &.{ try m.get(0), try m.get(1) }));
    } else {
        var fields: Own = .{ .k = k };
        while (fields.next()) |x| if (x.type.isManaged())
            try code.append(c.a, try m.call(visit.callee(), &.{ try m.load(.i32, try m.get(0), x.offset.?), try m.get(1) }));
    }
    c.functions.items[index] = .{ .params = &.{ .i32, .i32 }, .result = null, .locals = &.{}, .code = code.items };
    return index;
}

/// The stack where the collector finds what functions hold, once all else
/// is done. `end`: of the module's data; the stack is after it.
pub fn stack(c: *Converter, pointer: u32, end: u32) Error!void {
    const m = c.m;
    const check = try c.functionless(null);
    const s: stacks.Stack = .{ .m = m, .pointer = pointer, .check = check };
    const n = c.functions.items.len;
    var used = false;
    for (c.functions.items[0..n]) |*f| {
        const before = f.locals.len + f.code.len;
        f.* = try s.function(f.*);
        used = used or before != f.locals.len + f.code.len;
    }
    // Functions exported under several names have one that calls them.
    var outside: std.AutoHashMapUnmanaged(u32, u32) = .empty;
    for (c.exports.values()) |*x| if (x.* == .func) if (c.sources.items[x.func]) |f| {
        var held: std.ArrayList(u32) = .empty;
        const first: u32 = @intFromBool(f.signature.this != null);
        if (first == 1 and f.signature.this.?.isManaged()) try held.append(c.a, 0);
        for (f.signature.params, first..) |t, i| if (t.isManaged()) try held.append(c.a, @intCast(i));
        if (held.items.len == 0) continue;
        const got = try outside.getOrPut(c.a, x.func);
        if (!got.found_existing) {
            const made = try s.exported(c.functions.items[x.func], x.func, held.items);
            got.value_ptr.* = try c.functionless(null);
            c.functions.items[got.value_ptr.*] = made;
        }
        x.func = got.value_ptr.*;
        used = true;
    };
    if (!used) return;
    // As with asc, the texts are not in the module: they were to be after
    // the stack.
    const data = c.data.items.len;
    c.memory = end + stacks.size;
    try stackCheck(c, check, pointer, end);
    c.data.shrinkRetainingCapacity(data);
}

/// `check`: stops the program where the stack is full, below `end`.
pub fn stackCheck(c: *Converter, check: u32, pointer: u32, end: u32) Error!void {
    const m = c.m;
    const full = try m.bin(.i32_lt_s, try m.e(.{ .get_global = pointer }), try m.int(@intCast(end)));
    const message = try staticString(c, "stack overflow");
    if (!try tells(c)) {
        c.functions.items[check] = .{ .params = &.{}, .result = null, .locals = &.{}, .code = try m.list(&.{try m.when(full, &.{try c.trap()})}) };
        return;
    }
    const file = try staticString(c, "native.ts");
    const abort_ = try library(c, "abort");
    c.functions.items[check] = .{ .params = &.{}, .result = null, .locals = &.{}, .code = try m.list(&.{
        try m.when(full, &.{ try m.call(abort_.callee(), &.{ message, file, try m.int(1), try m.int(1) }), try c.trap() }),
    }) };
}

// Fields

/// Each field `k` itself declares, in turn.
const Own = struct {
    k: *const Class,
    i: usize = 0,

    fn next(o: *Own) ?*Property {
        const members = o.k.self.members.values();
        while (o.i < members.len) {
            const m = members[o.i];
            o.i += 1;
            if (m.what != .property or m.parent != &o.k.self) continue;
            const x = m.what.property.instance orelse continue;
            if (x.isField()) return x;
        }
        return null;
    }
};

/// Those a constructor of `k` need not set.
pub fn givenFields(k: *const Class, flow: *Flow) Error!void {
    for (k.self.members.values()) |m| {
        if (m.what != .property) continue;
        const x = m.what.property.instance orelse continue;
        if (!x.isField()) continue;
        if (m.parent != &k.self or m.what.property.initializer() != null or m.what.property.parameter != null or !x.type.isReference() or x.type.isNullable())
            try flow.fields.put(flow.a, x, {});
    }
}

/// What the getter or setter `f` of a field does.
pub fn fieldAccess(c: *Converter, f: *Function) E {
    const m = c.m;
    const k = f.element.class().?;
    const x = k.self.member(program.nameOf(f.node.name)).?.what.property.instance.?;
    const t = x.type;
    const offset = x.offset orelse return c.trap();
    const bytes: ?u8 = if (t.isSmall()) t.bytes() else null;
    if (f.element.flags.get) {
        var y = try m.e(.{ .load = .{ .type = t.val(), .at = try m.get(0), .offset = offset, .bytes = bytes, .signed = t.isInteger() and t.isSigned() } });
        if (x.element.flags.definitely_assigned and t.isReference() and !t.isNullable()) y = try nonnull(c, y, t, f.node.name);
        return m.e(.{ .ret = y });
    }
    const set = try m.e(.{ .store = .{ .type = t.val(), .at = try m.get(0), .offset = offset, .x = try m.get(1), .bytes = bytes } });
    if (!t.isManaged() or !k.asType().isManaged()) return set;
    const link = try library(c, "__link");
    return m.block(c.label(), &.{ set, try m.call(link.callee(), &.{ try m.get(0), try m.get(1), try m.int(0) }) });
}

/// Room for one where there is none yet, `this` being local `i`.
fn allocated(c: *Converter, k: *const Class, i: u32) E {
    const m = c.m;
    const x = if (k.unmanaged())
        try m.call((try library(c, "__alloc")).callee(), &.{try m.int(@intCast(k.size))})
    else
        try m.call((try library(c, "__new")).callee(), &.{ try m.int(@intCast(k.size)), try m.int(@intCast(k.id)) });
    c.type = k.asType();
    return m.when(try m.un(.i32_eqz, try m.get(i)), &.{try c.put(i, x)});
}

/// The fields' first values: those of the constructor's parameters, then
/// the others.
fn initialized(c: *Converter, k: *const Class, out: *List) Error!void {
    const m = c.m;
    const inline_ = c.flow.isInline();
    const this_ = if (inline_) c.flow.lookup("this").?.index.? else 0;
    var own: Own = .{ .k = k };
    while (own.next()) |x| if (x.element.what.property.parameter) |i| {
        const from = if (inline_) c.flow.lookup(x.element.name).?.index.? else @as(u32, @intCast(1 + i));
        try out.append(c.a, try c.callOf(x.setter.?, &.{ try m.get(this_), try m.get(from) }, x.element.node.?, true));
    };
    own = .{ .k = k };
    while (own.next()) |x| {
        const p = &x.element.what.property;
        if (p.parameter != null) continue;
        const v = if (p.initializer()) |i| try c.expression(i, x.type, implicitly) else try m.e(x.type.val().zero());
        try out.append(c.a, try c.callOf(x.setter.?, &.{ try m.get(this_), v }, x.element.node.?, true));
    }
    c.type = .void;
}

/// Goes over whether the constructor of `k` sets all it must, once.
pub fn checkFields(c: *Converter, k: *Class) Error!void {
    if (k.checked_fields) return;
    k.checked_fields = true;
    try checkFieldsIn(c, k, try c.flowOf(k.constructor.?));
}

pub fn checkFieldsIn(c: *Converter, k: *Class, flow: *const Flow) Error!void {
    var own: Own = .{ .k = k };
    while (own.next()) |x| {
        const p = &x.element.what.property;
        if (p.initializer() != null or flow.fields.contains(x) or x.element.flags.definitely_assigned) continue;
        try c.p.report(
            x.element.file,
            .property_has_no_initializer_and_is_not_assigned_in_the_constructor_before_this_is_used_or_returned,
            x.element.node.?.range,
            &.{try x.element.internalName(c.a)},
        );
    }
}

// Constructors

/// What a constructor does around its own statements, `own`.
pub fn constructorBody(c: *Converter, f: *const Function, before: *List, own: *List) Error!void {
    const m = c.m;
    const k = f.element.class().?;
    const flow = c.flow;
    const this_ = flow.lookup("this").?;
    if (flow.flags.accesses_this or flow.flags.may_access_this or !flow.flags.terminates) {
        try before.append(c.a, try allocated(c, k, this_.index.?));
        try initialized(c, k, before);
    }
    if (flow.flags.may_return_other and !k.prototype.decorators.contains(.final))
        try c.p.report(k.prototype.file, .a_class_with_a_constructor_explicitly_returning_something_else_than_this_must_be_final, k.prototype.node.?.range, &.{});
    if (!flow.flags.terminates) {
        const x = try m.get(this_.index.?);
        try own.append(c.a, try m.e(if (flow.source.label) |l| .{ .br_value = .{ .label = l, .x = x } } else .{ .ret = x }));
        flow.flags.returns = true;
        flow.flags.returns_nonnull = true;
        flow.flags.terminates = true;
    }
    if (k.base != null and !k.prototype.what.class.extends_object and !flow.flags.calls_super) {
        const range = for (k.prototype.what.class.node.members) |n| {
            if (n.data == .method and &n.data.method == f.node) break n.range;
        } else f.node.name.range;
        c.report(.constructors_for_derived_classes_must_contain_a_super_call, range, &.{});
    }
}

/// The constructor of `k`, one made for it where it declares none.
pub fn constructor(c: *Converter, k: *Class, node: *const Node) Error!*Function {
    const r = &c.p.resolver;
    if (k.constructor) |f| {
        if (f.implicit) {
            if (f.state == .new) try implicitBody(c, f, k, node);
        } else if (!f.element.decorators.contains(.@"inline")) _ = try c.function(f);
        return f;
    }
    var params: []const Type = &.{};
    var required: usize = 0;
    var rest = false;
    var declared: *const Node.Function = undefined;
    if (k.base) |b| {
        const f = try constructor(c, b, node);
        try checkFields(c, b);
        params = f.signature.params;
        required = f.signature.required;
        rest = f.signature.rest;
        declared = f.node;
    } else {
        const name = try c.a.create(Node);
        name.* = .{ .range = k.prototype.node.?.range, .data = .constructor };
        declared = try c.p.synthetic(name, .{ .constructor = true, .instance = true }, &.{}, &.{}, try c.p.omitted(name.range), name.range);
    }
    const e = try c.a.create(Element);
    e.* = .{
        .node = declared.name,
        .name = "constructor",
        .parent = &k.self,
        .file = k.prototype.file,
        .flags = .{ .instance = true, .constructor = true },
        .module_export = k.self.module_export,
        .what = .{ .function = try c.p.prototype(declared) },
    };
    const f = try r.newFunction(e, null, try k.given.clone(c.a), try r.signature(params, k.asType(), k.asType(), required, rest), "");
    try e.what.function.instances.put(c.a, "", f);
    f.implicit = true;
    k.constructor = f;
    try k.self.members.put(c.a, "constructor", e);
    try implicitBody(c, f, k, node);
    return f;
}

fn implicitBody(c: *Converter, f: *Function, k: *Class, node: *const Node) Error!void {
    const m = c.m;
    if (k.base) |b| _ = try constructor(c, b, node);
    try c.begin(f);
    const outer = c.enter(f);
    var code: List = .empty;
    try code.append(c.a, try allocated(c, k, 0));
    if (k.base) |b| {
        const args = try c.a.alloc(*const Expr, 1 + f.signature.params.len);
        for (args, 0..) |*x, i| x.* = try m.get(@intCast(i));
        try code.append(c.a, try c.put(0, try c.callOf(b.constructor.?, args, node, false)));
    }
    try initialized(c, k, &code);
    try code.append(c.a, try m.e(.{ .ret = try m.get(0) }));
    try c.leave(f, outer, code.items);
}

fn instantiated(c: *Converter, f: *Function, args: []const *Node, node: *const Node, drop: bool) E {
    const x = try c.callWith(f, args, node, try c.m.int(0), drop);
    if (c.type != .void) c.type = f.element.class().?.asType();
    return x;
}

pub fn new(c: *Converter, node: *const Node, s: @FieldType(Node.Data, "new"), want: Type, how: How) E {
    const r = &c.p.resolver;
    const source = c.flow.source;
    const e = try r.typeName(s.type, c.flow, source.scope, c.file, true) orelse return c.trap();
    const range = s.type[0].range.join(s.type[s.type.len - 1].range);
    if (e.what == .other) return c.fail(.not_implemented, range, &.{e.what.other});
    if (e.what != .class or e.what.class.interface) return c.fail(.this_expression_is_not_constructable, range, &.{});
    if (e.flags.abstract) return c.fail(.cannot_create_an_instance_of_an_abstract_class, range, &.{});
    const given = try source.given.clone(c.a);
    const k = known: {
        if (s.type_arguments == null) if (want.class()) |k| if (k.prototype == e and e.what.class.generic())
            break :known try r.class(e, k.arguments, given, true);
        break :known try r.classIncluding(e, s.type_arguments, c.flow, source.scope, given, node, node, true);
    } orelse return c.trap();
    const f = try constructor(c, k, node);
    if (!f.element.decorators.contains(.@"inline")) try checkFields(c, k);
    return instantiated(c, f, s.arguments, node, how.drop or want == .void);
}

/// `instantiate<T>(…)`.
pub fn instantiate(c: *Converter, t: Type, args: []const *Node, node: *const Node) E {
    const k = t.class() orelse return c.fail(.this_expression_is_not_constructable, node.data.call.callee.range, &.{});
    c.type = k.asType();
    const f = try constructor(c, k, node);
    try checkFields(c, k);
    return instantiated(c, f, args, node, false);
}

pub fn this(c: *Converter, node: *const Node, only_its_member: bool) E {
    const flow = c.flow;
    const f = flow.source.function;
    const t = (if (f) |g| g.signature.this else null) orelse {
        c.type = .usize;
        return c.fail(.this_cannot_be_referenced_in_current_location, node.range, &.{});
    };
    if (c.inConstructor()) {
        if (flow.flags.parameters) c.report(.this_cannot_be_referenced_in_constructor_arguments, node.range, &.{});
        if (!only_its_member) try checkFields(c, f.?.element.class().?);
    }
    flow.flags.accesses_this = true;
    c.type = t;
    return c.m.get(flow.lookup("this").?.index.?);
}

pub fn super(c: *Converter, node: *const Node) E {
    const flow = c.flow;
    if (c.inConstructor()) {
        if (flow.flags.parameters) {
            c.report(.super_cannot_be_referenced_in_constructor_arguments, node.range, &.{});
        } else if (!flow.flags.calls_super)
            c.report(.super_must_be_called_before_accessing_a_property_of_super_in_the_constructor_of_a_derived_class, node.range, &.{});
    }
    if (flow.source.function) |f| if (f.element.flags.instance) if (f.element.class()) |k| if (k.base) |b| {
        c.type = b.asType();
        return c.m.get(flow.lookup("this").?.index.?);
    };
    c.type = .usize;
    return c.fail(.super_can_only_be_referenced_in_a_derived_class, node.range, &.{});
}

pub fn superCall(c: *Converter, node: *const Node, s: @FieldType(Node.Data, "call")) E {
    const flow = c.flow;
    if (!c.inConstructor())
        return c.fail(.super_calls_are_not_permitted_outside_constructors_or_in_nested_functions_inside_constructors, node.range, &.{});
    const k = flow.source.function.?.element.class().?;
    if (k.base == null or k.prototype.what.class.extends_object)
        return c.fail(.super_can_only_be_referenced_in_a_derived_class, s.callee.range, &.{});
    const at = flow.lookup("this").?.index.?;
    const f = try constructor(c, k.base.?, node);
    try checkFields(c, k.base.?);
    const x = try c.callWith(f, s.arguments, node, try c.m.get(at), false);
    if (flow.flags.accesses_this or flow.flags.may_access_this)
        return c.fail(.super_must_be_called_before_accessing_this_in_the_constructor_of_a_derived_class, node.range, &.{});
    flow.flags.accesses_this = true;
    flow.flags.calls_super = true;
    c.type = .void;
    return c.put(at, x);
}

// Literals

fn newArray(c: *Converter, k: *const Class, t: Type, n: usize, from: u32, node: *const Node) E {
    const m = c.m;
    const x = try c.callOf(try library(c, "__newArray"), &.{
        try m.int(@intCast(n)),
        try m.int(@ctz(t.bytes())),
        try m.int(@intCast(k.id)),
        try m.int(@intCast(from)),
    }, node, false);
    c.type = k.asType();
    return x;
}

/// A `StaticArray` where one is wanted, else an `Array`. As with asc, its
/// elements are of `c.type`'s: what is wanted, but for a rest parameter
/// left out, where it is what was compiled last.
pub fn array(c: *Converter, node: *const Node, elements: []const *Node, want: Type, how: How) E {
    const m = c.m;
    const r = &c.p.resolver;
    const fixed = try c.p.classNamed("StaticArray");
    const growing = try c.p.classNamed("Array");
    const is_fixed = if (want.class()) |k| k.madeOf(fixed) else false;
    const k = if (is_fixed) want.class().? else ((try r.lookup(node, c.flow, c.type, true)) orelse return c.trap()).class;
    const t = (k.argumentsTo(if (is_fixed) fixed else growing).?)[0];
    const held = try c.flow.temp(k.asType());
    const xs = try c.a.alloc(*const Expr, elements.len);
    const values = try c.a.alloc(Expr, elements.len);
    var all = true;
    for (elements, xs, values) |n, *x, *v| {
        x.* = if (n.data == .omitted) try m.e(t.val().zero()) else try c.expression(n, t, implicitly);
        if (fold.run(x.*, c.globals.items)) |known_| {
            v.* = known_;
            x.* = try m.e(known_);
        } else all = false;
    }
    const size: i32 = @intCast(elements.len * t.bytes());
    if (all) {
        if (is_fixed) {
            const at = try storedValues(c, t, values, k.id, 0);
            const x = if (how.static) try m.int(@intCast(at)) else try c.callOf(try library(c, "__newBuffer"), &.{ try m.int(size), try m.int(@intCast(k.id)), try m.int(@intCast(at)) }, node, false);
            c.type = k.asType();
            return x;
        }
        const buffer = try storedValues(c, t, values, (try r.library("ArrayBuffer", null)).id, 0);
        if (!how.static) return newArray(c, k, t, elements.len, buffer, node);
        // As with asc, an `Array` whatever class was wanted.
        const plain = try r.library("Array", &.{t});
        const payload = try c.a.alloc(u8, plain.size);
        @memset(payload, 0);
        putField(plain, payload, "buffer", buffer);
        putField(plain, payload, "dataStart", buffer);
        putField(plain, payload, "byteLength", @intCast(size));
        putField(plain, payload, "length_", @intCast(elements.len));
        c.type = k.asType();
        return m.int(@intCast(try stored(c, plain.id, payload, 0)));
    }
    const set = k.operator(.@"[]=", true) orelse {
        c.type = k.asType();
        return c.fail(.index_signature_in_type_only_permits_reading, node.range, &.{try k.self.internalName(c.a)});
    };
    var code: List = .empty;
    try code.append(c.a, try c.put(held, if (is_fixed)
        try c.callOf(try library(c, "__newBuffer"), &.{ try m.int(size), try m.int(@intCast(k.id)) }, node, false)
    else
        try newArray(c, k, t, elements.len, 0, node)));
    if (elements.len > 0) _ = try c.function(set);
    for (xs, 0..) |x, i| try code.append(c.a, try m.call(set.callee(), &.{ try m.get(held), try m.int(@intCast(i)), x }));
    c.type = k.asType();
    return m.e(.{ .seq = .{ .code = code.items, .x = try m.get(held) } });
}

/// `x`, of type `t`, as a string.
fn toString(c: *Converter, x: *const Expr, t: Type, node: *const Node) E {
    const m = c.m;
    const r = &c.p.resolver;
    const string = try r.string();
    if (t == string) return x;
    if (try r.wrapper(t)) |k| if (k.self.member("toString")) |e| if (e.what == .function) if (try r.function(e, null, .empty, true)) |f| {
        const s = f.signature;
        if (!try c.takes(s, 0, true, node)) {
            c.type = string;
            return c.trap();
        }
        if (!t.strictlyAssignable(s.this.?)) {
            if (!t.isNullable()) {
                c.type = string;
                return c.fail(.the_this_types_of_each_signature_are_incompatible, node.range, &.{});
            }
            const held = try c.flow.temp(t);
            const text = try toString(c, try m.get(held), t.nonNull(), node);
            return m.e(.{ .pick = .{ .type = .i32, .c = try c.tee(held, x), .x = text, .y = try staticString(c, "null") } });
        }
        if (!s.result.strictlyAssignable(string)) {
            c.type = string;
            return c.fail(.type_is_not_assignable_to_type, node.range, &.{ s.result.text(), string.text() });
        }
        return c.callOf(f, &.{x}, node, false);
    };
    c.type = string;
    return c.fail(.type_is_not_assignable_to_type, node.range, &.{ t.text(), string.text() });
}

fn textOf(c: *Converter, node: *const Node) E {
    const x = try c.expression(node, try c.p.resolver.string(), .{});
    return toString(c, x, c.type, node);
}

fn method(c: *Converter, k: *const Class, name: []const u8) Error!*Function {
    return (try c.p.resolver.function(k.self.member(name).?, null, .empty, true)).?;
}

pub fn template(c: *Converter, node: *const Node, s: @FieldType(Node.Data, "template")) E {
    const m = c.m;
    const r = &c.p.resolver;
    const parts = s.parts;
    if (s.tag != null) return c.not(node, "Tagged template literals");
    if (parts.len == 1) return staticString(c, parts[0]);
    const concat = try method(c, try r.library("String", null), "concat");
    if (parts.len == 2) {
        const before = parts[0].len > 0;
        const after = parts[1].len > 0;
        if (!before and !after) return textOf(c, s.expressions[0]);
        if (before != after) {
            const x = try textOf(c, s.expressions[0]);
            const y = try staticString(c, parts[if (before) 0 else 1]);
            return c.callOf(concat, if (before) &.{ y, x } else &.{ x, y }, s.expressions[0], false);
        }
    }
    if (parts.len == 3 and parts[0].len + parts[1].len + parts[2].len == 0) {
        const x = try textOf(c, s.expressions[0]);
        return c.callOf(concat, &.{ x, try textOf(c, s.expressions[1]) }, node, false);
    }
    // An array in the module's data, whose gaps are filled in, then joined.
    const string = try r.string();
    var values: std.ArrayList(Expr) = .empty;
    const places = try c.a.alloc(i32, s.expressions.len);
    for (parts, 0..) |text, i| {
        if (i > 0) {
            places[i - 1] = @intCast(values.items.len);
            try values.append(c.a, .{ .i32 = 0 });
        }
        if (text.len > 0) try values.append(c.a, .{ .i32 = @intCast(try stringAt(c, text)) });
    }
    const k = try r.library("StaticArray", &.{string});
    // It may be asked for its members though the collector knows it not.
    const at: i32 = @intCast(try storedValues(c, string, values.items, k.id, 3));
    const join = try method(c, k, "join");
    const set = k.operator(.@"[]=", true).?;
    var code: List = .empty;
    const held = try c.a.alloc(u32, s.expressions.len);
    for (s.expressions, held) |n, *l| {
        l.* = try c.flow.temp(string);
        try code.append(c.a, try c.put(l.*, try textOf(c, n)));
    }
    for (s.expressions, held, places) |n, l, i| try code.append(c.a, try c.callOf(set, &.{ try m.int(at), try m.int(i), try m.get(l) }, n, false));
    const x = try c.callOf(join, &.{ try m.int(at), try staticString(c, "") }, node, false);
    return m.e(.{ .seq = .{ .code = code.items, .x = x } });
}

pub fn object(c: *Converter, node: *const Node, s: @FieldType(Node.Data, "object"), want: Type) E {
    const m = c.m;
    const r = &c.p.resolver;
    const k = want.class() orelse return c.fail(.type_is_not_assignable_to_type, node.range, &.{ "<object>", want.text() });
    const t = k.asType();
    c.type = t;
    if (k.isInterface()) return c.not(node, "Interface hidden classes");
    if (k.prototype.flags.abstract) return c.fail(.cannot_create_an_instance_of_an_abstract_class, node.range, &.{});
    if (k.prototype.what.class.constructor != null)
        return c.fail(.class_cannot_declare_a_constructor_when_instantiated_from_an_object_literal, node.range, &.{t.text()});
    const held = try c.flow.temp(t);
    var omitted: std.AutoArrayHashMapUnmanaged(*Property, void) = .empty;
    for (k.self.members.values()) |e| if (e.what == .property) if (e.what.property.instance) |x| if (x.isField()) try omitted.put(c.a, x, {});
    var code: List = .empty;
    // First of all it is made, once what it is given is known to be right.
    try code.append(c.a, undefined);
    var later: std.ArrayList(*Property) = .empty;
    var wrong = false;
    for (s.names, s.values) |n, v| {
        const name = n.data.identifier.text;
        const args = &.{ name, t.text() };
        const e = k.self.member(name);
        const problem: ?as.diagnostics.Code = if (e == null or e.?.what != .property)
            .property_does_not_exist_on_type
        else if (e.?.flags.private)
            .property_is_private_and_only_accessible_within_class
        else if (e.?.flags.protected)
            .property_is_protected_and_only_accessible_within_class_and_its_subclasses
        else
            null;
        const x = if (problem == null) try r.property(e.?, true) orelse continue else null;
        if (problem orelse if (x.?.setter == null) as.diagnostics.Code.cannot_assign_to_because_it_is_a_constant_or_a_read_only_property else null) |code_| {
            c.report(code_, n.range, args);
            wrong = true;
            continue;
        }
        _ = omitted.orderedRemove(x.?);
        if (!x.?.isField()) {
            try later.append(c.a, x.?);
            continue;
        }
        const y = try c.expression(v, x.?.type, implicitly);
        try code.append(c.a, try c.callOf(x.?.setter.?, &.{ try m.get(held), y }, x.?.setter.?.node.name, true));
    }
    // As with asc, these take the first values there are, not their own.
    for (later.items, 0..) |x, i| {
        const y = try c.expression(s.values[i], x.type, implicitly);
        try code.append(c.a, try c.callOf(x.setter.?, &.{ try m.get(held), y }, x.setter.?.node.name, true));
    }
    c.type = t;
    if (wrong) return c.trap();
    for (omitted.keys()) |x| {
        if (x.element.what.property.initializer() != null) continue;
        if (x.type.isReference() and !x.type.isNullable()) {
            c.report(.property_is_missing_in_type_but_required_in_type, node.range, &.{ x.element.name, "<object>", t.text() });
            wrong = true;
            continue;
        }
        try code.append(c.a, try m.e(.{ .store = .{
            .type = x.type.val(),
            .at = try m.get(held),
            .offset = x.offset.?,
            .x = try m.e(x.type.val().zero()),
            .bytes = if (x.type.isSmall()) x.type.bytes() else null,
        } }));
    }
    if (wrong) return c.trap();
    code.items[0] = try c.put(held, try instantiated(c, try constructor(c, k, node), &.{}, node, false));
    c.type = t;
    return m.e(.{ .seq = .{ .code = code.items, .x = try m.get(held) } });
}

// Functions as values

pub fn functionExpression(c: *Converter, node: *const Node, declared: *const Node.Function, want: Type) E {
    const m = c.m;
    const r = &c.p.resolver;
    const flow = c.flow;
    const source = flow.source;
    const name = declared.name.data.identifier.text;
    const unnamed = name.len == 0 or want != .void;
    const e = try c.a.create(Element);
    e.* = .{ .node = declared.name, .name = name, .parent = source.scope, .file = c.file, .what = .{ .function = try c.p.prototype(declared) } };
    if (unnamed) {
        const n = if (source.function) |f| &f.anonymous else &c.made.anonymous;
        e.name = try std.fmt.allocPrint(c.a, "{s}|{d}", .{ if (name.len > 0) name else "anonymous", n.* });
        n.* += 1;
    }
    const given = try source.given.clone(c.a);
    const f = if (want.signature()) |s| f: {
        const written = declared.signature.data.function_type;
        if (written.parameters.len > s.params.len)
            return c.fail(.expected_arguments_but_got, node.range, &.{ try c.count(s.params.len), try c.count(written.parameters.len) });
        for (written.parameters, s.params[0..written.parameters.len]) |x, t| {
            const n = x.data.parameter.type;
            if (n.data == .omitted_type) continue;
            const u = try c.typeOf(n) orelse return c.trap();
            if (!t.strictlyAssignable(u)) return c.fail(.type_is_not_assignable_to_type, x.range, &.{ t.text(), u.text() });
        }
        if (written.returns.data != .omitted_type) {
            const u = try c.typeOf(written.returns) orelse return c.trap();
            if (if (s.result == .void) u != .void else !u.strictlyAssignable(s.result))
                return c.fail(.type_is_not_assignable_to_type, written.returns.range, &.{ u.text(), s.result.text() });
        }
        if (written.this) |n| {
            const t = s.this orelse return c.fail(.this_cannot_be_referenced_in_current_location, n.range, &.{});
            const u = try c.typeOf(n) orelse return c.trap();
            if (!t.strictlyAssignable(u)) return c.fail(.type_is_not_assignable_to_type, n.range, &.{ t.text(), u.text() });
        }
        break :f try r.newFunction(e, null, given, try r.signature(s.params, s.result, s.this, s.params.len, false), "");
    } else try r.function(e, null, given, true) orelse return c.trap();
    (try c.flowOf(f)).outer = flow;
    const worked = try c.function(f);
    const t = f.signature.asType();
    c.type = if (want.signature()) |s| s.asType() else t;
    if (!worked) return c.trap();
    const x = try m.int(try functionObject(c, f));
    if (unnamed) return x;
    if (flow.scope.contains(name)) {
        c.report(.duplicate_identifier, declared.name.range, &.{name});
        return x;
    }
    const l = try flow.addLocal(flow, name, t);
    try flow.setLocal(l.index.?, .{ .constant = true, .initialized = true });
    return c.tee(l.index.?, x);
}

// The names of things

/// The function that gives the name of a value of `e`, an enum; null: it
/// has none.
pub fn enumNames(c: *Converter, e: *Element, node: *const Node) Error!?u32 {
    if (c.made.names.get(e)) |f| return f;
    try c.enumeration(e);
    if (e.flags.@"const") {
        c.report(.a_const_enum_member_can_only_be_accessed_using_a_string_literal, node.range, &.{});
        return null;
    }
    const m = c.m;
    const f = try c.functionless(null);
    try c.made.names.put(c.a, e, f);
    var code: List = .empty;
    var i = e.members.count();
    while (i > 0) {
        i -= 1;
        const x = e.members.values()[i];
        if (x.what != .value) continue;
        const same = try m.bin(.i32_eq, try c.enumValue(&x.what.value), try m.get(0));
        try code.append(c.a, try m.when(same, &.{try m.e(.{ .ret = try staticString(c, e.members.keys()[i]) })}));
    }
    try code.append(c.a, try c.trap());
    c.functions.items[f] = .{ .params = &.{.i32}, .result = .i32, .locals = &.{}, .code = code.items };
    return f;
}

pub fn typeOf(c: *Converter, whole: *const Node) E {
    const r = &c.p.resolver;
    const m = c.m;
    const string = try r.string();
    var x: ?*const Expr = null;
    const text: []const u8 = if (whole.data == .null) "object" else text: {
        const on = try r.lookup(whole, c.flow, .auto, false) orelse {
            var node = whole;
            switch (whole.data) {
                .identifier => break :text "undefined",
                .property_access, .element_access => {
                    node = if (whole.data == .property_access) whole.data.property_access.expression else whole.data.element_access.expression;
                    if (try r.expression(node, c.flow, .auto, true) == null) {
                        c.type = string;
                        return c.trap();
                    }
                },
                else => {},
            }
            const y = try c.expression(node, .auto, .{});
            x = try c.converted(y, c.type, .void, true, node);
            break :text "undefined";
        };
        if (on == .element) switch (on.element.what) {
            .class, .namespace, .@"enum" => break :text "object",
            .function => break :text "function",
            else => {},
        };
        const y = try c.expression(whole, .auto, .{});
        const t = c.type;
        x = try c.converted(y, t, .void, true, whole);
        if (t.signature() != null) break :text "function";
        if (t.class()) |k| break :text if (k.prototype == try c.p.classNamed("String")) "string" else "object";
        break :text if (t == .bool) "boolean" else if (t == .void) "undefined" else "number";
    };
    const y = try staticString(c, text);
    return if (x) |z| m.e(.{ .seq = .{ .code = try m.list(&.{z}), .x = y } }) else y;
}
