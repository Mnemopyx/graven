//! What Castle's formulas call that Wasm has no instruction for: Zig's own
//! mathematics (angles in degrees), a text read as a number, and the cells
//! INDEX, OFFSET and INDIRECT find. An engine makes these its module
//! `castle` (`ir.Import`).

const std = @import("std");
const engine = @import("engine.zig");
const ir = @import("ir.zig");
const Lookup = @import("tree.zig").Lookup;
const Frame = engine.Frame;
const Tag = engine.Tag;
const Value = engine.Value;

const rad = std.math.pi / 180.0;

pub fn math1(comptime f: ir.Import, x: f64) f64 {
    return switch (f) {
        .sin => @sin(x * rad),
        .cos => @cos(x * rad),
        .tan => @tan(x * rad),
        .asin => std.math.asin(x) / rad,
        .acos => std.math.acos(x) / rad,
        .atan => std.math.atan(x) / rad,
        .exp => @exp(x),
        .ln => @log(x),
        else => comptime unreachable,
    };
}

pub fn math2(comptime f: ir.Import, x: f64, y: f64) f64 {
    return switch (f) {
        .pow => std.math.pow(f64, x, y),
        .atan2 => std.math.atan2(x, y) / rad,
        .mod => @mod(x, y),
        else => comptime unreachable,
    };
}

/// The number the text at `at` writes, into slot 0 (`#VALUE!`: none).
pub fn number(f: *Frame, at: f64) void {
    const x = std.fmt.parseFloat(f64, std.mem.trim(u8, f.text(at), " \t")) catch {
        _ = f.put(0, .{ .err = .value });
        return;
    };
    _ = f.put(0, .{ .num = x });
}

/// A lookup's cell now, into slot 0; false for no memory.
pub fn lookup(f: *Frame, kind: Lookup, base: i32, n: i32, a: engine.Slot, c: engine.Slot) bool {
    return f.put(0, find(f, kind, base, n, a, c));
}

fn find(f: *Frame, kind: Lookup, base: i32, n: i32, a: engine.Slot, c: engine.Slot) Value {
    const gone: Value = .{ .err = .ref };
    const wrong: Value = .{ .err = .value };
    if (a.tag.errorNumber() != null) return .{ .err = a.tag };
    if (n == 3 and c.tag.errorNumber() != null) return .{ .err = c.tag };
    const h = f.host;
    if (kind == .indirect) {
        if (a.tag != .text) return gone;
        return h.vt.named(h.ctx, std.mem.trim(u8, f.text(a.n.x), " ")) orelse gone;
    }
    if (base < 0) return gone;
    const k: u32 = @intCast(base);
    if (kind == .offset) return h.vt.at(h.ctx, k, whole(a) orelse return wrong, whole(c) orelse return wrong) orelse gone;
    const ext = h.vt.extent(h.ctx, k) orelse return gone;
    var row = whole(a) orelse return wrong;
    var col: i64 = 1;
    if (n == 3) {
        col = whole(c) orelse return wrong;
    } else if (ext.rows == 1 and ext.cols > 1) {
        // One number along a single row.
        col = row;
        row = 1;
    }
    if (row < 1 or col < 1 or row > ext.rows or col > ext.cols) return gone;
    return h.vt.at(h.ctx, k, row - 1, col - 1) orelse gone;
}

/// A number that is whole, else null.
fn whole(v: engine.Slot) ?i64 {
    if (v.tag == .text) return null;
    const x = v.n.x;
    if (x != @trunc(x) or @abs(x) > 1e15) return null;
    return @intFromFloat(x);
}
