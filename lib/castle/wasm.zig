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

    fn op(w: *Writer, x: ir.Op) Error!void {
        const n = @intFromEnum(x);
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
                try w.raw(switch (l.type) {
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
                try w.raw(switch (s.type) {
                    .i32 => &.{ 0x36, 2 },
                    .i64 => &.{ 0x37, 3 },
                    .f32 => &.{ 0x38, 2 },
                    .f64 => &.{ 0x39, 3 },
                });
                try uint(w.o, w.a, s.offset);
            },
            .get_global => |g| try w.index(0x23, g),
            .set_global => |s| {
                try w.expr(s.x);
                try w.index(0x24, s.global);
            },
            .call => |c| {
                for (c.args) |x| try w.expr(x);
                try w.index(0x10, switch (c.f) {
                    .import => |i| @intFromEnum(i),
                    .func => |f| w.imports + f,
                });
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
                try w.raw(&.{ 0x02, 0x40 });
                try w.code(b.label, b.code);
                try w.byte(0x0b);
            },
            .loop => |b| {
                try w.raw(&.{ 0x03, 0x40 });
                try w.code(b.label, b.code);
                try w.byte(0x0b);
            },
            .br => |l| try w.index(0x0c, w.depth(l)),
            .br_if => |b| {
                try w.expr(b.c);
                try w.index(0x0d, w.depth(b.label));
            },
            .ret => |x| {
                if (x) |y| try w.expr(y);
                try w.byte(0x0f);
            },
            .@"unreachable" => try w.byte(0x00),
            .grow => |x| {
                try w.expr(x);
                try w.raw(&.{ 0x40, 0 });
            },
        }
    }

    /// A function's locals and code, as the code section holds them.
    fn body(w: *Writer, locals: []const ir.Val, result: ?ir.Val, xs: []const *const ir.Expr) Error!void {
        try uint(w.o, w.a, locals.len);
        for (locals) |l| try w.raw(&.{ 1, valType(l) });
        for (xs) |x| try w.expr(x);
        // A function with a result has returned it by now.
        if (result != null) try w.byte(0x00);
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

const header = [_]u8{ 0, 'a', 's', 'm', 1, 0, 0, 0 };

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
    var types: std.StringArrayHashMapUnmanaged(void) = .empty;
    const type_of = try a.alloc(usize, p.functions.len);
    for (p.functions, type_of) |f, *t| {
        var written: Out = .empty;
        try funcType(&written, a, f.params, f.result);
        t.* = (try types.getOrPut(a, written.items)).index;
    }
    if (types.count() > 0) {
        try uint(&s, a, types.count());
        for (types.keys()) |t| try s.appendSlice(a, t);
        try section(&o, a, 1, s.items);
    }
    if (p.functions.len > 0) {
        s = .empty;
        try uint(&s, a, p.functions.len);
        for (type_of) |t| try uint(&s, a, t);
        try section(&o, a, 3, s.items);
    }
    if (p.globals.len > 0) {
        s = .empty;
        try uint(&s, a, p.globals.len);
        for (p.globals) |g| {
            try s.appendSlice(a, &.{ valType(g.type), @intFromBool(g.mutable) });
            var w: Writer = .{ .o = &s, .a = a, .imports = 0 };
            try w.expr(g.init);
            try s.append(a, 0x0b);
        }
        try section(&o, a, 6, s.items);
    }
    if (p.exports.len > 0) {
        s = .empty;
        try uint(&s, a, p.exports.len);
        for (p.exports) |e| {
            try bytes(&s, a, e.name);
            switch (e.what) {
                .func => |f| {
                    try s.append(a, 0);
                    try uint(&s, a, f);
                },
                .global => |g| {
                    try s.append(a, 3);
                    try uint(&s, a, g);
                },
            }
        }
        try section(&o, a, 7, s.items);
    }
    if (p.start) |f| {
        s = .empty;
        try uint(&s, a, f);
        try section(&o, a, 8, s.items);
    }
    if (p.functions.len > 0) {
        s = .empty;
        try uint(&s, a, p.functions.len);
        for (p.functions) |f| {
            var b: Out = .empty;
            var w: Writer = .{ .o = &b, .a = a, .imports = 0 };
            try w.body(f.locals, f.result, f.code);
            try bytes(&s, a, b.items);
        }
        try section(&o, a, 10, s.items);
    }
    return o.items;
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
        try s.appendSlice(a, &.{ 0, @intFromEnum(i.type()) });
    }
    try section(&o, a, 2, s.items);

    s = .empty;
    try uint(&s, a, fs.len);
    for (fs) |f| try s.append(a, @intFromEnum(f.type));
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
