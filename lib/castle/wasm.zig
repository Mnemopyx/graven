//! The IR written as a Wasm module (the core 1.0 format).

const std = @import("std");
const Allocator = std.mem.Allocator;
const ir = @import("ir.zig");

const Out = std.ArrayList(u8);

fn uint(o: *Out, a: Allocator, v: usize) Allocator.Error!void {
    var x = v;
    while (x >= 0x80) : (x >>= 7) try o.append(a, @as(u8, @truncate(x)) | 0x80);
    try o.append(a, @intCast(x));
}

fn int(o: *Out, a: Allocator, v: i64) Allocator.Error!void {
    var x = v;
    while (true) {
        const b: u8 = @as(u8, @truncate(@as(u64, @bitCast(x)))) & 0x7f;
        x >>= 7;
        if ((x == 0 and b & 0x40 == 0) or (x == -1 and b & 0x40 != 0)) return o.append(a, b);
        try o.append(a, b | 0x80);
    }
}

fn bytes(o: *Out, a: Allocator, s: []const u8) Allocator.Error!void {
    try uint(o, a, s.len);
    try o.appendSlice(a, s);
}

fn valType(v: ir.Val) u8 {
    return switch (v) {
        .i32 => 0x7f,
        .i64 => 0x7e,
        .f32 => 0x7d,
        .f64 => 0x7c,
    };
}

const imports = std.enums.values(ir.Import);

/// Writes expressions.
const Writer = struct {
    o: *Out,
    a: Allocator,
    /// How many functions the module imports: they are numbered first.
    imports: usize,
    /// The numbers of the program's globals.
    globals: []const u32 = &.{},
    /// The globals themselves, for those that are in memory.
    variables: []const ir.Program.Global = &.{},
    places: ?[]const u32 = null,
    types: ?*Types = null,
    /// Whether functions are called by number.
    indirect: bool = false,
    /// The labels around the code being written, outermost first (null: an
    /// `if`, which counts as one).
    labels: std.ArrayList(?ir.Label) = .empty,

    const Error = Allocator.Error;

    fn byte(w: *Writer, b: u8) Error!void {
        try w.o.append(w.a, b);
    }
    fn raw(w: *Writer, bs: []const u8) Error!void {
        try w.o.appendSlice(w.a, bs);
    }
    fn index(w: *Writer, opcode: u8, i: usize) Error!void {
        try w.byte(opcode);
        try uint(w.o, w.a, i);
    }

    /// The global, where it is in memory.
    fn placeOf(w: *const Writer, g: u32) ?*const ir.Program.Global {
        if (g >= w.variables.len or w.variables[g].at == null) return null;
        return &w.variables[g];
    }

    fn code(w: *Writer, l: ?ir.Label, xs: []const *const ir.Expr) Error!void {
        try w.labels.append(w.a, l);
        for (xs) |x| try w.expr(x);
        _ = w.labels.pop();
    }

    /// How many labels out `l` is.
    fn depth(w: *Writer, l: ir.Label) usize {
        return w.labels.items.len - 1 - std.mem.lastIndexOfScalar(?ir.Label, w.labels.items, l).?;
    }

    /// The base address of a load or store.
    fn base(w: *Writer, at: ?*const ir.Expr) Error!void {
        if (at) |x| try w.expr(x) else try w.raw(&.{ 0x41, 0 });
    }

    fn global(w: *const Writer, i: u32) usize {
        return if (i < w.globals.len) w.globals[i] else i;
    }

    fn op(w: *Writer, x: ir.Op) Error!void {
        const n = @backingInt(x);
        if (n > 0xff) try w.byte(@intCast(n >> 8));
        try w.byte(@truncate(n));
    }

    fn float(w: *Writer, comptime Bits: type, x: anytype) Error!void {
        var b: [@sizeOf(Bits)]u8 = undefined;
        std.mem.writeInt(Bits, &b, @bitCast(x), .little);
        try w.raw(&b);
    }

    fn expr(w: *Writer, e: *const ir.Expr) Error!void {
        switch (e.*) {
            .i32 => |x| {
                try w.byte(0x41);
                try int(w.o, w.a, x);
            },
            .i64 => |x| {
                try w.byte(0x42);
                try int(w.o, w.a, x);
            },
            .f32 => |x| {
                try w.byte(0x43);
                try w.float(u32, x);
            },
            .f64 => |x| {
                try w.byte(0x44);
                try w.float(u64, x);
            },
            .get => |l| try w.index(0x20, l),
            .set => |s| {
                try w.expr(s.x);
                try w.index(0x21, s.local);
            },
            .tee => |s| {
                try w.expr(s.x);
                try w.index(0x22, s.local);
            },
            .un => |u| {
                try w.expr(u.x);
                try w.op(u.op);
            },
            .bin => |b| {
                try w.expr(b.x);
                try w.expr(b.y);
                try w.op(b.op);
            },
            .load => |l| {
                try w.base(l.at);
                const narrow: u8 = if (l.signed) 0 else 1;
                if (l.bytes) |n| try w.raw(switch (l.type) {
                    .i32 => &.{ @as(u8, if (n == 1) 0x2c else 0x2e) + narrow, 0 },
                    .i64 => &.{ @as(u8, if (n == 1) 0x30 else if (n == 2) 0x32 else 0x34) + narrow, 0 },
                    else => unreachable,
                }) else try w.raw(switch (l.type) {
                    .i32 => &.{ 0x28, 2 },
                    .i64 => &.{ 0x29, 3 },
                    .f32 => &.{ 0x2a, 2 },
                    .f64 => &.{ 0x2b, 3 },
                });
                try uint(w.o, w.a, l.offset);
            },
            .load_byte => |l| {
                try w.expr(l.at);
                try w.raw(&.{ 0x2d, 0 });
                try uint(w.o, w.a, l.offset);
            },
            .store => |s| {
                try w.base(s.at);
                try w.expr(s.x);
                if (s.bytes) |n| try w.raw(switch (s.type) {
                    .i32 => &.{ if (n == 1) 0x3a else 0x3b, 0 },
                    .i64 => &.{ if (n == 1) 0x3c else if (n == 2) 0x3d else 0x3e, 0 },
                    else => unreachable,
                }) else try w.raw(switch (s.type) {
                    .i32 => &.{ 0x36, 2 },
                    .i64 => &.{ 0x37, 3 },
                    .f32 => &.{ 0x38, 2 },
                    .f64 => &.{ 0x39, 3 },
                });
                try uint(w.o, w.a, s.offset);
            },
            .get_global => |g| if (w.placeOf(g)) |v|
                try w.expr(&.{ .load = .{ .type = v.type, .at = null, .offset = v.at.? } })
            else
                try w.index(0x23, w.global(g)),
            .set_global => |s| if (w.placeOf(s.global)) |v|
                try w.expr(&.{ .store = .{ .type = v.type, .at = null, .offset = v.at.?, .x = s.x } })
            else {
                try w.expr(s.x);
                try w.index(0x24, w.global(s.global));
            },
            .call => |c| {
                for (c.args) |x| try w.expr(x);
                try w.index(0x10, switch (c.f) {
                    .import => |i| @backingInt(i),
                    .func => |f| w.imports + (if (w.places) |ps| ps[f] else f),
                    .host => |f| f,
                });
            },
            .call_indirect => |c| {
                w.indirect = true;
                for (c.args) |x| try w.expr(x);
                try w.expr(c.f);
                try w.index(0x11, try typeIndex(w.types.?, w.a, c.params, c.result));
                try w.byte(0);
            },
            .drop => |x| {
                try w.expr(x);
                try w.byte(0x1a);
            },
            .seq => |s| {
                for (s.code) |x| try w.expr(x);
                try w.expr(s.x);
            },
            .pick => |p| {
                try w.expr(p.c);
                try w.raw(&.{ 0x04, valType(p.type) });
                try w.code(null, &.{p.x});
                try w.byte(0x05);
                try w.code(null, &.{p.y});
                try w.byte(0x0b);
            },
            .select => |s| {
                try w.expr(s.x);
                try w.expr(s.y);
                try w.expr(s.c);
                try w.byte(0x1b);
            },
            .@"if" => |i| {
                try w.expr(i.c);
                try w.raw(&.{ 0x04, 0x40 });
                try w.code(null, i.then);
                if (i.@"else".len > 0) {
                    try w.byte(0x05);
                    try w.code(null, i.@"else");
                }
                try w.byte(0x0b);
            },
            .block => |b| {
                try w.raw(&.{ 0x02, if (b.type) |t| valType(t) else 0x40 });
                try w.code(b.label, b.code);
                // One with a value has given it by now.
                if (b.type != null) try w.byte(0x00);
                try w.byte(0x0b);
            },
            .loop => |b| {
                try w.raw(&.{ 0x03, 0x40 });
                try w.code(b.label, b.code);
                try w.byte(0x0b);
            },
            .br => |l| try w.index(0x0c, w.depth(l)),
            .br_value => |b| {
                try w.expr(b.x);
                try w.index(0x0c, w.depth(b.label));
            },
            .br_if => |b| {
                try w.expr(b.c);
                try w.index(0x0d, w.depth(b.label));
            },
            .br_table => |b| {
                try w.expr(b.x);
                try w.index(0x0e, b.labels.len);
                for (b.labels) |l| try uint(w.o, w.a, w.depth(l));
                try uint(w.o, w.a, w.depth(b.other));
            },
            .hold => unreachable,
            .ret => |x| {
                if (x) |y| try w.expr(y);
                try w.byte(0x0f);
            },
            .@"unreachable" => try w.byte(0x00),
            .grow => |x| {
                try w.expr(x);
                try w.raw(&.{ 0x40, 0 });
            },
            .pages => try w.raw(&.{ 0x3f, 0 }),
            .copy, .fill => |b| {
                try w.expr(b.at);
                try w.expr(b.x);
                try w.expr(b.n);
                try w.raw(if (e.* == .copy) &.{ 0xfc, 10, 0, 0 } else &.{ 0xfc, 11, 0 });
            },
        }
    }

    /// A function's locals and code, as the code section holds them.
    fn body(w: *Writer, locals: []const ir.Val, result: ?ir.Val, xs: []const *const ir.Expr) Error!void {
        // Those of a type together, as how many.
        var runs: usize = 0;
        for (locals, 0..) |l, i| runs += @intFromBool(i == 0 or l != locals[i - 1]);
        try uint(w.o, w.a, runs);
        var from: usize = 0;
        for (locals, 1..) |l, i| if (i == locals.len or locals[i] != l) {
            try uint(w.o, w.a, i - from);
            try w.byte(valType(l));
            from = i;
        };
        const last = if (xs.len > 0 and xs[xs.len - 1].* == .ret) xs[xs.len - 1].ret else null;
        for (if (last != null) xs[0 .. xs.len - 1] else xs) |x| try w.expr(x);
        // A function with a result has returned it by now, or this is it.
        if (last) |x| try w.expr(x) else if (result != null) try w.byte(0x00);
        try w.byte(0x0b);
    }
};

/// The body of one of the formulas' functions, as the code section holds
/// it.
pub fn bodyBytes(a: Allocator, b: ir.Body) Allocator.Error![]const u8 {
    var o: Out = .empty;
    var w: Writer = .{ .o = &o, .a = a, .imports = imports.len };
    try w.body(b.locals, b.type.result(), b.code);
    return o.items;
}

fn section(o: *Out, a: Allocator, id: u8, body: []const u8) Allocator.Error!void {
    try o.append(a, id);
    try bytes(o, a, body);
}

const Types = std.StringArrayHashMapUnmanaged(void);

pub const header = [_]u8{ 0, 'a', 's', 'm', 1, 0, 0, 0 };

fn funcType(o: *Out, a: Allocator, params: []const ir.Val, result: ?ir.Val) Allocator.Error!void {
    try o.append(a, 0x60);
    try uint(o, a, params.len);
    for (params) |p| try o.append(a, valType(p));
    if (result) |r| try o.appendSlice(a, &.{ 1, valType(r) }) else try o.append(a, 0);
}

/// A program as a module.
pub fn programBytes(a: Allocator, p: ir.Program) Allocator.Error![]const u8 {
    var o: Out = .empty;
    try o.appendSlice(a, &header);
    var s: Out = .empty;
    // Each function's type once.
    var types: Types = .empty;
    const imported = try a.alloc(usize, p.imports.len);
    for (p.imports, imported) |f, *t| t.* = try typeIndex(&types, a, f.params, f.result);
    const defined = try a.alloc(usize, p.functions.len);
    for (p.functions, defined) |f, *t| t.* = try typeIndex(&types, a, f.params, f.result);
    // Calls by number may be of types no function has.
    const codes = try a.alloc([]const u8, p.functions.len);
    var indirect = p.table.len > 0;
    // The host's globals are numbered before the module's own.
    const globals = try a.alloc(u32, p.globals.len);
    var hosts: u32 = 0;
    for (p.globals, globals) |g, *n| if (g.from != null) {
        n.* = hosts;
        hosts += 1;
    };
    var next = hosts;
    for (p.globals, globals) |g, *n| if (g.from == null and g.at == null) {
        n.* = next;
        next += 1;
    };
    for (p.functions, codes) |f, *to| {
        var b: Out = .empty;
        var w: Writer = .{ .o = &b, .a = a, .imports = p.imports.len, .globals = globals, .variables = p.globals, .places = p.places, .types = &types };
        try w.body(f.locals, f.result, f.code);
        indirect = indirect or w.indirect;
        to.* = b.items;
    }
    if (types.count() > 0) {
        try uint(&s, a, types.count());
        for (types.keys()) |t| try s.appendSlice(a, t);
        try section(&o, a, 1, s.items);
    }
    if (p.imports.len + hosts > 0) {
        s = .empty;
        try uint(&s, a, p.imports.len + hosts);
        for (p.imports, imported) |f, t| {
            try bytes(&s, a, f.from.module);
            try bytes(&s, a, f.from.name);
            try s.append(a, 0);
            try uint(&s, a, t);
        }
        for (p.globals) |g| if (g.from) |from| {
            try bytes(&s, a, from.module);
            try bytes(&s, a, from.name);
            try s.appendSlice(a, &.{ 3, valType(g.type), @intFromBool(g.mutable) });
        };
        try section(&o, a, 2, s.items);
    }
    if (p.functions.len > 0) {
        s = .empty;
        try uint(&s, a, p.functions.len);
        for (defined) |t| try uint(&s, a, t);
        try section(&o, a, 3, s.items);
    }
    if (indirect) {
        s = .empty;
        try s.appendSlice(a, &.{ 1, 0x70, 1 });
        try uint(&s, a, p.table.len + 1);
        try uint(&s, a, p.table.len + 1);
        try section(&o, a, 4, s.items);
    }
    s = .empty;
    // One that is shared has a largest size, here all there can be.
    try s.appendSlice(a, &.{ 1, if (p.shared) 3 else 0 });
    try uint(&s, a, p.pages);
    if (p.shared) try uint(&s, a, 1 << 16);
    try section(&o, a, 5, s.items);
    if (next > hosts) {
        s = .empty;
        try uint(&s, a, next - hosts);
        for (p.globals) |g| if (g.from == null and g.at == null) {
            try s.appendSlice(a, &.{ valType(g.type), @intFromBool(g.mutable) });
            var w: Writer = .{ .o = &s, .a = a, .imports = 0, .globals = globals };
            try w.expr(g.init.?);
            try s.append(a, 0x0b);
        };
        try section(&o, a, 6, s.items);
    }
    s = .empty;
    try uint(&s, a, p.exports.len + 1);
    try bytes(&s, a, "memory");
    try s.appendSlice(a, &.{ 2, 0 });
    for (p.exports) |e| {
        try bytes(&s, a, e.name);
        try s.append(a, if (e.what == .global) 3 else 0);
        try uint(&s, a, switch (e.what) {
            .func => |f| p.imports.len + (if (p.places) |ps| ps[f] else f),
            .host => |f| f,
            .global => |g| globals[g],
        });
    }
    try section(&o, a, 7, s.items);
    if (p.start) |f| {
        s = .empty;
        try uint(&s, a, p.imports.len + (if (p.places) |ps| ps[f] else f));
        try section(&o, a, 8, s.items);
    }
    if (p.table.len > 0) {
        s = .empty;
        // 0 is none.
        try s.appendSlice(a, &.{ 1, 0, 0x41, 1, 0x0b });
        try uint(&s, a, p.table.len);
        for (p.table) |f| try uint(&s, a, switch (f) {
            .func => |i| p.imports.len + (if (p.places) |ps| ps[i] else i),
            .host => |i| i,
            .import => unreachable,
        });
        try section(&o, a, 9, s.items);
    }
    if (p.functions.len > 0) {
        s = .empty;
        try uint(&s, a, p.functions.len);
        for (codes) |x| try bytes(&s, a, x);
        try section(&o, a, 10, s.items);
    }
    if (p.data.len > 0) {
        s = .empty;
        try uint(&s, a, p.data.len);
        for (p.data) |d| {
            try s.appendSlice(a, &.{ 0, 0x41 });
            try int(&s, a, d.at);
            try s.append(a, 0x0b);
            try bytes(&s, a, d.bytes);
        }
        try section(&o, a, 11, s.items);
    }
    return o.items;
}

fn typeIndex(types: *Types, a: Allocator, params: []const ir.Val, result: ?ir.Val) Allocator.Error!usize {
    var written: Out = .empty;
    try funcType(&written, a, params, result);
    return (try types.getOrPut(a, written.items)).index;
}

/// A module of functions `fs`: each formula among them exported as `f` and
/// its number.
pub fn moduleBytes(a: Allocator, fs: []const ir.Func) Allocator.Error![]const u8 {
    var o: Out = .empty;
    try o.appendSlice(a, &header);
    var s: Out = .empty;
    const types = std.enums.values(ir.FuncType);
    try uint(&s, a, types.len);
    for (types) |t| try funcType(&s, a, t.params(), t.result());
    try section(&o, a, 1, s.items);

    s = .empty;
    try uint(&s, a, imports.len);
    for (imports) |i| {
        try bytes(&s, a, "castle");
        try bytes(&s, a, @tagName(i));
        try s.appendSlice(a, &.{ 0, @backingInt(i.type()) });
    }
    try section(&o, a, 2, s.items);

    s = .empty;
    try uint(&s, a, fs.len);
    for (fs) |f| try s.append(a, @backingInt(f.type));
    try section(&o, a, 3, s.items);

    // One page of memory to begin with: the slots; the host grows it for
    // ranges and texts.
    try section(&o, a, 5, &.{ 1, 0, 1 });
    // The global: an i32, 0 at first.
    try section(&o, a, 6, &.{ 1, 0x7f, 1, 0x41, 0, 0x0b });

    s = .empty;
    var n: usize = 1;
    for (fs) |f| n += @intFromBool(f.type == .formula);
    try uint(&s, a, n);
    try bytes(&s, a, "memory");
    try s.appendSlice(a, &.{ 2, 0 });
    for (fs, 0..) |f, i| if (f.type == .formula) {
        var buf: [16]u8 = undefined;
        try bytes(&s, a, std.fmt.bufPrint(&buf, "f{d}", .{i}) catch unreachable);
        try s.append(a, 0);
        try uint(&s, a, imports.len + i);
    };
    try section(&o, a, 7, s.items);

    s = .empty;
    try uint(&s, a, fs.len);
    for (fs) |f| try bytes(&s, a, f.code);
    try section(&o, a, 10, s.items);
    return o.items;
}
