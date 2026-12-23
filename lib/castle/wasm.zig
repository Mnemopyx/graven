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

fn int(o: *Out, a: Allocator, v: i32) Allocator.Error!void {
    var x = v;
    while (true) {
        const b: u8 = @as(u8, @truncate(@as(u32, @bitCast(x)))) & 0x7f;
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
        .f64 => 0x7c,
    };
}

const imports = std.enums.values(ir.Import);

/// The labels around the code being written, outermost first (null: an
/// `if`, which counts as one).
const Labels = std.ArrayList(?ir.Label);

fn code(o: *Out, a: Allocator, ls: *Labels, l: ?ir.Label, xs: []const *const ir.Expr) Allocator.Error!void {
    try ls.append(a, l);
    for (xs) |x| try expr(o, a, ls, x);
    _ = ls.pop();
}

/// The base address of a load or store.
fn base(o: *Out, a: Allocator, ls: *Labels, at: ?*const ir.Expr) Allocator.Error!void {
    if (at) |x| try expr(o, a, ls, x) else try o.appendSlice(a, &.{ 0x41, 0 });
}

fn expr(o: *Out, a: Allocator, ls: *Labels, e: *const ir.Expr) Allocator.Error!void {
    switch (e.*) {
        .i32 => |x| {
            try o.append(a, 0x41);
            try int(o, a, x);
        },
        .f64 => |x| {
            try o.append(a, 0x44);
            var b: [8]u8 = undefined;
            std.mem.writeInt(u64, &b, @bitCast(x), .little);
            try o.appendSlice(a, &b);
        },
        .get => |l| {
            try o.append(a, 0x20);
            try uint(o, a, l);
        },
        .set => |s| {
            try expr(o, a, ls, s.x);
            try o.append(a, 0x21);
            try uint(o, a, s.local);
        },
        .un => |u| {
            try expr(o, a, ls, u.x);
            try o.append(a, switch (u.op) {
                .abs => 0x99,
                .neg => 0x9a,
                .ceil => 0x9b,
                .floor => 0x9c,
                .trunc => 0x9d,
                .sqrt => 0x9f,
                .to_i32 => 0xab,
                .to_f64 => 0xb8,
                .to_f64_s => 0xb7,
            });
        },
        .bin => |b| {
            try expr(o, a, ls, b.x);
            try expr(o, a, ls, b.y);
            try o.append(a, switch (b.op) {
                .add => 0xa0,
                .sub => 0xa1,
                .mul => 0xa2,
                .div => 0xa3,
                .copysign => 0xa6,
                .eq => 0x61,
                .ne => 0x62,
                .lt => 0x63,
                .gt => 0x64,
                .le => 0x65,
                .ge => 0x66,
                .eq_i => 0x46,
                .ne_i => 0x47,
                .lt_i => 0x48,
                .lt_u => 0x49,
                .ge_i => 0x4e,
                .ge_u => 0x4f,
                .add_i => 0x6a,
                .mul_i => 0x6c,
                .and_i => 0x71,
                .or_i => 0x72,
            });
        },
        .load => |l| {
            try base(o, a, ls, l.at);
            try o.appendSlice(a, if (l.type == .f64) &.{ 0x2b, 3 } else &.{ 0x28, 2 });
            try uint(o, a, l.offset);
        },
        .load_byte => |l| {
            try expr(o, a, ls, l.at);
            try o.appendSlice(a, &.{ 0x2d, 0 });
            try uint(o, a, l.offset);
        },
        .store => |s| {
            try base(o, a, ls, s.at);
            try expr(o, a, ls, s.x);
            try o.appendSlice(a, if (s.type == .f64) &.{ 0x39, 3 } else &.{ 0x36, 2 });
            try uint(o, a, s.offset);
        },
        .get_tag => try o.appendSlice(a, &.{ 0x23, 0 }),
        .set_tag => |x| {
            try expr(o, a, ls, x);
            try o.appendSlice(a, &.{ 0x24, 0 });
        },
        .call => |c| {
            for (c.args) |x| try expr(o, a, ls, x);
            try o.append(a, 0x10);
            try uint(o, a, switch (c.f) {
                .import => |i| @intFromEnum(i),
                .func => |f| imports.len + f,
            });
        },
        .@"if" => |i| {
            try expr(o, a, ls, i.c);
            try o.appendSlice(a, &.{ 0x04, 0x40 });
            try code(o, a, ls, null, i.then);
            if (i.@"else".len > 0) {
                try o.append(a, 0x05);
                try code(o, a, ls, null, i.@"else");
            }
            try o.append(a, 0x0b);
        },
        .block => |b| {
            try o.appendSlice(a, &.{ 0x02, 0x40 });
            try code(o, a, ls, b.label, b.code);
            try o.append(a, 0x0b);
        },
        .loop => |b| {
            try o.appendSlice(a, &.{ 0x03, 0x40 });
            try code(o, a, ls, b.label, b.code);
            try o.append(a, 0x0b);
        },
        .br => |l| {
            const i = std.mem.lastIndexOfScalar(?ir.Label, ls.items, l).?;
            try o.append(a, 0x0c);
            try uint(o, a, ls.items.len - 1 - i);
        },
        .ret => |x| {
            try expr(o, a, ls, x);
            try o.append(a, 0x0f);
        },
        .grow => |x| {
            try expr(o, a, ls, x);
            try o.appendSlice(a, &.{ 0x40, 0 });
        },
    }
}

/// A function's locals and code, as the code section holds them.
pub fn bodyBytes(a: Allocator, b: ir.Body) Allocator.Error![]const u8 {
    var o: Out = .empty;
    var ls: Labels = .empty;
    try uint(&o, a, b.locals.len);
    for (b.locals) |l| try o.appendSlice(a, &.{ 1, valType(l) });
    for (b.code) |x| try expr(&o, a, &ls, x);
    // A function with a result has returned it by now.
    if (b.type.result() != null) try o.append(a, 0x00);
    try o.append(a, 0x0b);
    return o.items;
}

fn section(o: *Out, a: Allocator, id: u8, body: []const u8) Allocator.Error!void {
    try o.append(a, id);
    try bytes(o, a, body);
}

/// A module of functions `fs`: each formula among them exported as `f` and
/// its number.
pub fn moduleBytes(a: Allocator, fs: []const ir.Func) Allocator.Error![]const u8 {
    var o: Out = .empty;
    try o.appendSlice(a, &.{ 0, 'a', 's', 'm', 1, 0, 0, 0 });
    var s: Out = .empty;
    const types = std.enums.values(ir.FuncType);
    try uint(&s, a, types.len);
    for (types) |t| {
        try s.append(a, 0x60);
        try uint(&s, a, t.params().len);
        for (t.params()) |p| try s.append(a, valType(p));
        if (t.result()) |r| try s.appendSlice(a, &.{ 1, valType(r) }) else try s.append(a, 0);
    }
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
