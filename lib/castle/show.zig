//! Values as text, from their types and what the memory holds.

const std = @import("std");
const Writer = std.Io.Writer;
const Type = @import("types.zig").Type;
const Class = @import("class.zig").Class;
const Signature = @import("class.zig").Signature;

/// So deep in an object, others are only named.
const deepest = 3;
/// No more of an array.
const most = 100;

pub const To = struct {
    memory: []const u8,
    /// By their numbers: an object may be of one below what its type says.
    classes: []const *const Class = &.{},
    out: *Writer,

    /// 0 outside the memory.
    fn read(to: To, comptime T: type, at: u64) T {
        const n = @sizeOf(T);
        if (at + n > to.memory.len) return @bitCast(@as(@Int(.unsigned, 8 * n), 0));
        return @bitCast(std.mem.readInt(@Int(.unsigned, 8 * n), to.memory[@intCast(at)..][0..n], .little));
    }
};

/// The value of type `t` at `at`.
pub fn value(to: To, t: Type, at: u64, depth: u32) Writer.Error!void {
    const w = to.out;
    switch (t) {
        .auto, .void => {},
        .bool => try w.writeAll(if (to.read(u8, at) != 0) "true" else "false"),
        .i8 => try w.print("{d}", .{to.read(i8, at)}),
        .u8 => try w.print("{d}", .{to.read(u8, at)}),
        .i16 => try w.print("{d}", .{to.read(i16, at)}),
        .u16 => try w.print("{d}", .{to.read(u16, at)}),
        .i32, .isize => try w.print("{d}", .{to.read(i32, at)}),
        .u32, .usize => try w.print("{d}", .{to.read(u32, at)}),
        .i64 => try w.print("{d}", .{to.read(i64, at)}),
        .u64 => try w.print("{d}", .{to.read(u64, at)}),
        .f32 => try float(w, to.read(f32, at)),
        .f64 => try float(w, to.read(f64, at)),
        _ => {
            const p = to.read(u32, at);
            if (p == 0) return w.writeAll("null");
            if (t.class()) |k| return object(to, k, p, depth);
            try w.print("function {s}", .{t.nonNull().text()});
        },
    }
}

/// As AssemblyScript's own `toString` has it, near enough: a whole one with
/// `.0`.
fn float(w: *Writer, x: anytype) Writer.Error!void {
    if (std.math.isNan(x)) return w.writeAll("NaN");
    if (std.math.isInf(x)) return w.writeAll(if (x < 0) "-Infinity" else "Infinity");
    const size = @abs(x);
    if (size != 0 and (size >= 1e21 or size < 1e-6)) return w.print("{e}", .{x});
    try w.print("{d}", .{x});
    if (x == @trunc(x)) try w.writeAll(".0");
}

fn object(to: To, as: *const Class, p: u32, depth: u32) Writer.Error!void {
    const w = to.out;
    // Its class's number is before it.
    const id = if (as.unmanaged()) 0 else to.read(u32, p -| 8);
    const k = if (id < to.classes.len and to.classes[id].assignable(as)) to.classes[id] else as;
    const name = k.prototype.name;
    const of_library = k.prototype.file.library;
    if (of_library and std.mem.eql(u8, name, "String")) return string(to, p);
    if (k.isInterface()) return className(w, k);
    if (of_library and k.arguments != null and k.arguments.?.len == 1) {
        const t = k.arguments.?[0];
        if (std.mem.eql(u8, name, "Array")) return elements(to, t, field(to, k, p, "dataStart"), field(to, k, p, "length_"), depth);
        // Its size is before it.
        if (std.mem.eql(u8, name, "StaticArray")) return elements(to, t, p, to.read(u32, p -| 4) / t.bytes(), depth);
    }
    if (of_library and k.field("byteLength") != null and k.field("dataStart") != null) if (k.operator(.@"[]", false)) |f| {
        try w.print("{s} ", .{name});
        const t = f.signature.result;
        return elements(to, t, field(to, k, p, "dataStart"), field(to, k, p, "byteLength") / t.bytes(), depth);
    };
    try className(w, k);
    if (of_library) {
        if (k.field("entriesCount") != null) try w.print("({d})", .{field(to, k, p, "entriesCount")});
        return;
    }
    if (depth >= deepest) return;
    try w.writeAll(" {");
    const n = try fields(to, k, p, depth, 0);
    try w.writeAll(if (n > 0) " }" else "}");
}

/// Those it inherits first; how many there are by now.
fn fields(to: To, k: *const Class, p: u32, depth: u32, before: usize) Writer.Error!usize {
    var n = if (k.base) |b| try fields(to, b, p, depth, before) else before;
    for (k.self.members.keys(), k.self.members.values()) |name, m| {
        if (m.what != .property or m.parent != &k.self) continue;
        const x = m.what.property.instance orelse continue;
        if (!x.isField()) continue;
        const at = x.offset orelse continue;
        try to.out.print("{s} {s}: ", .{ if (n > 0) "," else "", name });
        try value(to, x.type, @as(u64, p) + at, depth + 1);
        n += 1;
    }
    return n;
}

fn field(to: To, k: *const Class, p: u32, name: []const u8) u32 {
    const x = k.field(name) orelse return 0;
    return to.read(u32, @as(u64, p) + (x.offset orelse return 0));
}

fn elements(to: To, t: Type, start: u32, n: u32, depth: u32) Writer.Error!void {
    const w = to.out;
    if (depth >= deepest and n > 0) return w.print("[… {d}]", .{n});
    try w.writeByte('[');
    for (0..@min(n, most)) |i| {
        if (i > 0) try w.writeAll(", ");
        try value(to, t, start + i * t.bytes(), depth + 1);
    }
    if (n > most) try w.print(", … {d} more", .{n - most});
    try w.writeByte(']');
}

fn string(to: To, p: u32) Writer.Error!void {
    try to.out.writeByte('"');
    try text(to, p, true);
    try to.out.writeByte('"');
}

/// The string at `p`, as UTF-8. `quoted`: as it would be written in a
/// program.
pub fn text(to: To, p: u32, quoted: bool) Writer.Error!void {
    const w = to.out;
    const n = to.read(u32, p -| 4) / 2;
    if (@as(u64, p) + 2 * @as(u64, n) > to.memory.len) return;
    var i: u32 = 0;
    while (i < n) : (i += 1) {
        var point: u21 = to.read(u16, p + 2 * i);
        if (std.unicode.utf16IsHighSurrogate(@intCast(point)) and i + 1 < n) {
            const low = to.read(u16, p + 2 * (i + 1));
            if (std.unicode.utf16IsLowSurrogate(low)) {
                point = std.unicode.utf16DecodeSurrogatePair(&.{ @intCast(point), low }) catch unreachable;
                i += 1;
            }
        }
        if (quoted) switch (point) {
            '\n' => {
                try w.writeAll("\\n");
                continue;
            },
            '\r' => {
                try w.writeAll("\\r");
                continue;
            },
            '\t' => {
                try w.writeAll("\\t");
                continue;
            },
            '"', '\\' => try w.writeByte('\\'),
            0...8, 11, 12, 14...31, 127 => {
                try w.print("\\x{x:0>2}", .{point});
                continue;
            },
            else => {},
        };
        var bytes: [4]u8 = undefined;
        // Half a pair alone is none.
        const len = std.unicode.utf8Encode(point, &bytes) catch std.unicode.utf8Encode(std.unicode.replacement_character, &bytes) catch unreachable;
        try w.writeAll(bytes[0..len]);
    }
}

/// As it would be written, without the file it is from.
pub fn typeName(w: *Writer, t: Type) Writer.Error!void {
    if (t.class()) |k| {
        if (k.prototype.file.library and std.mem.eql(u8, k.prototype.name, "String")) try w.writeAll("string") else try className(w, k);
    } else if (t.signature()) |s| {
        try w.writeByte('(');
        for (s.params, 0..) |p, i| {
            if (i > 0) try w.writeAll(", ");
            try typeName(w, p);
        }
        try w.writeAll(") => ");
        try typeName(w, s.result);
    } else return w.writeAll(t.text());
    if (t.isNullable()) try w.writeAll(" | null");
}

fn className(w: *Writer, k: *const Class) Writer.Error!void {
    try w.writeAll(k.prototype.name);
    const args = k.arguments orelse return;
    if (args.len == 0) return;
    // Those of what it extends are among them: its own come last.
    const own = if (k.prototype.what.class.node.type_parameters) |ps| ps.len else 0;
    if (own == 0 or own > args.len) return;
    try w.writeByte('<');
    for (args[args.len - own ..], 0..) |t, i| {
        if (i > 0) try w.writeAll(", ");
        try typeName(w, t);
    }
    try w.writeByte('>');
}
