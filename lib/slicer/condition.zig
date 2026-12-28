//! PrusaSlicer's conditions, by which a profile says what it is for:
//!
//!     printer_model=~/(MK4|MK3.9).*/ and nozzle_diameter[0]!=0.25 and !(num_extruders>1)
//!
//! Settings compared with numbers, strings and regular expressions (which
//! match the whole of a setting), joined by `and`, `or` and `not`. What else
//! PrusaSlicer's language has (sums, functions) no profile's condition uses,
//! and is `error.Unread`.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Error = error{ Unread, OutOfMemory };

/// Whether `text` holds for the settings `look` has:
/// `look.get(name) ?[]const u8`, as the files write them.
pub fn holds(gpa: Allocator, text: []const u8, look: anytype) Error!bool {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var r: Reader(@TypeOf(look)) = .{ .a = arena.allocator(), .text = text, .look = look };
    const v = try r.either();
    r.space();
    if (r.k != text.len) return error.Unread;
    return v.isTrue();
}

const Value = union(enum) {
    number: f64,
    string: []const u8,
    pattern: []const u8,

    fn isTrue(v: Value) Error!bool {
        return switch (v) {
            .number => |x| x != 0,
            // A setting nobody made: off.
            .string => |s| if (s.len == 0) false else error.Unread,
            .pattern => error.Unread,
        };
    }

    fn truth(b: bool) Value {
        return .{ .number = @floatFromInt(@intFromBool(b)) };
    }

    /// A setting's own text.
    fn of(text: []const u8) Value {
        return if (std.fmt.parseFloat(f64, text)) |x| .{ .number = x } else |_| .{ .string = text };
    }
};

fn Reader(comptime Look: type) type {
    return struct {
        a: Allocator,
        text: []const u8,
        look: Look,
        k: usize = 0,
        depth: u32 = 0,

        const R = @This();

        fn space(r: *R) void {
            while (r.k < r.text.len and std.ascii.isWhitespace(r.text[r.k])) r.k += 1;
        }

        fn sign(r: *R, s: []const u8) bool {
            r.space();
            if (!std.mem.startsWith(u8, r.text[r.k..], s)) return false;
            r.k += s.len;
            return true;
        }

        fn word(r: *R, s: []const u8) bool {
            r.space();
            const rest = r.text[r.k..];
            if (!std.mem.startsWith(u8, rest, s) or rest.len > s.len and isName(rest[s.len])) return false;
            r.k += s.len;
            return true;
        }

        fn either(r: *R) Error!Value {
            // (Deeper than any is written.)
            if (r.depth > 64) return error.Unread;
            r.depth += 1;
            defer r.depth -= 1;
            var v = try r.both();
            while (r.word("or") or r.sign("||")) {
                const w = try r.both();
                v = .truth(try v.isTrue() or try w.isTrue());
            }
            return v;
        }

        fn both(r: *R) Error!Value {
            var v = try r.compared();
            while (r.word("and") or r.sign("&&")) {
                const w = try r.compared();
                v = .truth(try v.isTrue() and try w.isTrue());
            }
            return v;
        }

        fn compared(r: *R) Error!Value {
            const v = try r.one();
            inline for (.{ "=~", "!~", "==", "!=", "<=", ">=", "<", ">" }) |op| if (r.sign(op)) {
                const w = try r.one();
                if (op[1..].len == 1 and op[1] == '~') {
                    if (w != .pattern) return error.Unread;
                    const text = switch (v) {
                        .string => |s| s,
                        .number => |x| try std.fmt.allocPrint(r.a, "{d}", .{x}),
                        .pattern => return error.Unread,
                    };
                    return .truth(try matches(r.a, w.pattern, text) == (op[0] == '='));
                }
                if (v == .pattern or w == .pattern) return error.Unread;
                if (op[0] == '=' or op[0] == '!') return .truth(try same(r.a, v, w) == (op[0] == '='));
                if (v != .number or w != .number) return error.Unread;
                const x = v.number;
                const y = w.number;
                return .truth(if (comptime std.mem.eql(u8, op, "<=")) x <= y else if (comptime std.mem.eql(u8, op, ">=")) x >= y else if (op[0] == '<') x < y else x > y);
            };
            return v;
        }

        fn same(a: Allocator, v: Value, w: Value) Error!bool {
            if (v == .number and w == .number) return @abs(v.number - w.number) < 1e-9;
            const x = if (v == .number) try std.fmt.allocPrint(a, "{d}", .{v.number}) else v.string;
            const y = if (w == .number) try std.fmt.allocPrint(a, "{d}", .{w.number}) else w.string;
            return std.mem.eql(u8, x, y);
        }

        fn one(r: *R) Error!Value {
            if (r.word("not") or r.sign("!")) return .truth(!try (try r.one()).isTrue());
            if (r.sign("(")) {
                const v = try r.either();
                return if (r.sign(")")) v else error.Unread;
            }
            r.space();
            if (r.k == r.text.len) return error.Unread;
            const c = r.text[r.k];
            if (c == '"' or c == '/') {
                const from = r.k + 1;
                r.k = from;
                while (r.k < r.text.len and r.text[r.k] != c) r.k += if (r.text[r.k] == '\\') 2 else 1;
                if (r.k >= r.text.len) return error.Unread;
                defer r.k += 1;
                const s = r.text[from..r.k];
                return if (c == '"') .{ .string = s } else .{ .pattern = s };
            }
            const from = r.k;
            if (std.ascii.isDigit(c) or c == '-' or c == '.') {
                r.k += 1;
                while (r.k < r.text.len and (std.ascii.isDigit(r.text[r.k]) or r.text[r.k] == '.')) r.k += 1;
                return .{ .number = std.fmt.parseFloat(f64, r.text[from..r.k]) catch return error.Unread };
            }
            if (!isName(c)) return error.Unread;
            while (r.k < r.text.len and isName(r.text[r.k])) r.k += 1;
            const name = r.text[from..r.k];
            if (std.mem.eql(u8, name, "true") or std.mem.eql(u8, name, "false")) return .truth(name[0] == 't');
            if (std.mem.eql(u8, name, "num_extruders")) return .{ .number = @floatFromInt(std.mem.count(u8, r.look.get("nozzle_diameter") orelse "", ",") + 1) };
            const text = r.look.get(name) orelse "";
            if (!r.sign("[")) return .of(try unescaped(r.a, text));
            const n = try r.one();
            if (n != .number or !(n.number >= 0 and n.number < 1000) or !r.sign("]")) return error.Unread;
            // (Past the last there is: the first, as PrusaSlicer has it.)
            var it = std.mem.splitScalar(u8, text, ',');
            const none = it.first();
            var i: usize = 0;
            while (i < @as(usize, @intFromFloat(n.number))) : (i += 1) if (it.next() == null) return .of(none);
            it.reset();
            for (0..i) |_| _ = it.next();
            return .of(it.next() orelse none);
        }
    };
}

fn isName(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

/// A string setting with its `\n` and quotes read.
fn unescaped(a: Allocator, text: []const u8) Error![]const u8 {
    if (std.mem.indexOfScalar(u8, text, '\\') == null) return text;
    var out: std.ArrayList(u8) = .empty;
    var k: usize = 0;
    while (k < text.len) : (k += 1) {
        if (text[k] != '\\' or k + 1 == text.len) {
            try out.append(a, text[k]);
            continue;
        }
        k += 1;
        try out.append(a, switch (text[k]) {
            'n' => '\n',
            'r' => '\r',
            else => |c| c,
        });
    }
    return out.items;
}

// Regular expressions ----------------------------------------------------------

const Step = union(enum) {
    /// A byte of this set.
    set: std.StaticBitSet(256),
    /// On at either.
    split: [2]usize,
    jump: usize,
};

/// Whether `pattern` matches the whole of `text`: letters, `.`, `[…]`,
/// `(…|…)`, `*`, `+`, `?`, `\d`, `\w`, `\s` and `\` before a sign. `.` is
/// any byte, a line's end too.
pub fn matches(a: Allocator, pattern: []const u8, text: []const u8) Error!bool {
    var c: Compiler = .{ .a = a, .p = pattern };
    try c.either(0);
    if (c.k != pattern.len) return error.Unread;
    const steps = c.steps.items;
    // Every place it may be at, a byte at a time.
    var now: std.DynamicBitSetUnmanaged = try .initEmpty(a, steps.len + 1);
    var next: std.DynamicBitSetUnmanaged = try .initEmpty(a, steps.len + 1);
    var stack: std.ArrayList(usize) = .empty;
    try reach(a, steps, &now, &stack, 0);
    for (text) |b| {
        next.unsetAll();
        var it = now.iterator(.{});
        while (it.next()) |s| if (s < steps.len and steps[s] == .set and steps[s].set.isSet(b)) try reach(a, steps, &next, &stack, s + 1);
        std.mem.swap(std.DynamicBitSetUnmanaged, &now, &next);
    }
    return now.isSet(steps.len);
}

fn reach(a: Allocator, steps: []const Step, at: *std.DynamicBitSetUnmanaged, stack: *std.ArrayList(usize), from: usize) Error!void {
    try stack.append(a, from);
    while (stack.pop()) |s| {
        if (at.isSet(s)) continue;
        at.set(s);
        if (s < steps.len) switch (steps[s]) {
            .set => {},
            .jump => |to| try stack.append(a, to),
            .split => |two| try stack.appendSlice(a, &two),
        };
    }
}

const Compiler = struct {
    a: Allocator,
    p: []const u8,
    k: usize = 0,
    steps: std.ArrayList(Step) = .empty,

    fn either(c: *Compiler, depth: u32) Error!void {
        if (depth > 64) return error.Unread;
        const from = c.steps.items.len;
        try c.row(depth);
        while (c.k < c.p.len and c.p[c.k] == '|') {
            c.k += 1;
            // What was before, or what comes; the first jumps past the rest.
            try c.insert(from, .{ .split = .{ from + 1, c.steps.items.len + 2 } });
            const jump = c.steps.items.len;
            try c.steps.append(c.a, .{ .jump = 0 });
            const rest = c.steps.items.len;
            try c.row(depth);
            // (The rest may itself be the first of a further choice, made
            // by going round again: the whole so far is then "before".)
            std.debug.assert(rest == jump + 1);
            c.steps.items[jump] = .{ .jump = c.steps.items.len };
        }
    }

    fn row(c: *Compiler, depth: u32) Error!void {
        while (c.k < c.p.len and c.p[c.k] != '|' and c.p[c.k] != ')') {
            const from = c.steps.items.len;
            try c.one(depth);
            while (c.k < c.p.len) : (c.k += 1) switch (c.p[c.k]) {
                '*' => {
                    try c.insert(from, .{ .split = .{ from + 1, c.steps.items.len + 2 } });
                    try c.steps.append(c.a, .{ .jump = from });
                },
                '+' => try c.steps.append(c.a, .{ .split = .{ from, c.steps.items.len + 1 } }),
                '?' => try c.insert(from, .{ .split = .{ from + 1, c.steps.items.len + 1 } }),
                '{' => return error.Unread,
                else => break,
            };
        }
    }

    /// `s` put in at `at`, what follows it moved on by one.
    fn insert(c: *Compiler, at: usize, s: Step) Error!void {
        for (c.steps.items[at..]) |*x| switch (x.*) {
            .set => {},
            .jump => |*to| to.* += @intFromBool(to.* >= at),
            .split => |*two| for (two) |*to| {
                to.* += @intFromBool(to.* >= at);
            },
        };
        try c.steps.insert(c.a, at, s);
    }

    fn one(c: *Compiler, depth: u32) Error!void {
        var set: std.StaticBitSet(256) = .empty;
        const b = c.p[c.k];
        c.k += 1;
        switch (b) {
            '(' => {
                if (std.mem.startsWith(u8, c.p[c.k..], "?:")) c.k += 2;
                try c.either(depth + 1);
                if (c.k >= c.p.len or c.p[c.k] != ')') return error.Unread;
                c.k += 1;
                return;
            },
            '.' => set = .full,
            '\\' => try c.escaped(&set),
            '[' => {
                const not = c.k < c.p.len and c.p[c.k] == '^';
                if (not) c.k += 1;
                const from = c.k;
                while (true) {
                    if (c.k >= c.p.len) return error.Unread;
                    const x = c.p[c.k];
                    c.k += 1;
                    if (x == ']' and c.k - 1 > from) break;
                    if (x == '\\') {
                        try c.escaped(&set);
                    } else if (c.k + 1 < c.p.len and c.p[c.k] == '-' and c.p[c.k + 1] != ']') {
                        if (c.p[c.k + 1] < x) return error.Unread;
                        set.setRangeValue(.{ .start = x, .end = @as(usize, c.p[c.k + 1]) + 1 }, true);
                        c.k += 2;
                    } else set.set(x);
                }
                if (not) set.toggleAll();
            },
            // (The whole is matched as it is.)
            '^', '$', '*', '+', '?', '{', ']', '}' => return error.Unread,
            else => set.set(b),
        }
        try c.steps.append(c.a, .{ .set = set });
    }

    fn escaped(c: *Compiler, set: *std.StaticBitSet(256)) Error!void {
        if (c.k >= c.p.len) return error.Unread;
        const x = c.p[c.k];
        c.k += 1;
        switch (x) {
            'd' => set.setRangeValue(.{ .start = '0', .end = '9' + 1 }, true),
            'w' => for (0..256) |b| if (isName(@intCast(b))) set.set(b),
            's' => for (std.ascii.whitespace) |b| set.set(b),
            'n' => set.set('\n'),
            else => if (std.ascii.isAlphanumeric(x)) return error.Unread else set.set(x),
        }
    }
};

test "conditions as the profiles write them" {
    const Look = struct {
        pub fn get(_: @This(), key: []const u8) ?[]const u8 {
            const all: std.StaticStringMap([]const u8) = .initComptime(.{
                .{ "nozzle_diameter", "0.4,0.6" },
                .{ "printer_model", "MK4" },
                .{ "printer_notes", "Do not remove.\\nPRINTER_VENDOR_PRUSA3D\\nPRINTER_MODEL_MK4\\nPG\\n" },
                .{ "single_extruder_multi_material", "0" },
                .{ "nozzle_high_flow", "1,0" },
            });
            return all.get(key);
        }
    };
    const a = std.testing.allocator;
    for ([_][]const u8{
        "printer_notes=~/.*PRINTER_VENDOR_PRUSA3D.*/ and printer_notes=~/.*PRINTER_MODEL_MK(2.5|3|4).*/ and nozzle_diameter[0]==0.4",
        "printer_model==\"MK4\" and num_extruders>1 and ! single_extruder_multi_material",
        "(nozzle_diameter[0]!=0.4 or nozzle_diameter[1]==0.6) and !(printer_notes=~/.*MINI.*/)",
        "printer_model=~/(MK3|MK4|XL)/ && nozzle_high_flow[0] and not nozzle_high_flow[1]",
        "printer_notes!~/.*MK4[^\\nS].*/ and printer_model=~/MK(4|4S).*/ and nozzle_diameter[7]==0.4",
        "nobody_made_this!=1 and ! nobody_made_this",
        "nozzle_diameter[0]==\"0.4\"",
    }) |t| {
        errdefer std.debug.print("{s}\n", .{t});
        try std.testing.expect(try holds(a, t, Look{}));
    }
    for ([_][]const u8{
        "printer_model=~/MK/",
        "nozzle_diameter[0]<0.4",
        "printer_model==\"MK4\" and num_extruders==1",
    }) |t| {
        errdefer std.debug.print("{s}\n", .{t});
        try std.testing.expect(!try holds(a, t, Look{}));
    }
    for ([_][]const u8{ "", "printer_model=~", "(1", "min(1,2)==1", "1 2", "printer_model", "printer_model=~/(a/", "printer_model=~/a{2}/", "!" }) |t| {
        errdefer std.debug.print("{s}\n", .{t});
        try std.testing.expectError(error.Unread, holds(a, t, Look{}));
    }
}

test "regular expressions" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_]struct { []const u8, []const u8, bool }{
        .{ "a|b|c", "c", true },
        .{ "a|b|c", "b", true },
        .{ "a|b|c", "a", true },
        .{ "a|b|c", "ab", false },
        .{ "x(ab|c)*y", "xabcaby", true },
        .{ "x(ab|c)*y", "xay", false },
        .{ "x(ab|c)+y?", "xc", true },
        .{ "x(ab|c)+y?", "x", false },
        .{ "MK4(|IS).*", "MK4", true },
        .{ "MK3\\.[5-9]S?", "MK3.9S", true },
        .{ "MK3\\.[5-9]S?", "MK3x9", false },
        .{ "a(b|c(d|e))f", "acef", true },
        .{ "(a*)*b", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaac", false },
        .{ "\\w+\\s\\d", "ab_1 7", true },
        .{ "", "", true },
    }) |x| {
        errdefer std.debug.print("{s} {s}\n", .{ x[0], x[1] });
        try std.testing.expectEqual(x[2], try matches(a, x[0], x[1]));
    }
}
