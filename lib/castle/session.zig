//! A program written a statement at a time, as at a prompt. Each statement
//! becomes a small module of its own, with copies of the earlier functions
//! it uses; variables and objects are in one memory, which the modules share.
//!
//!     var s: Session = try .init(gpa, .{});
//!     defer s.deinit();
//!
//!     switch (try s.add("let x = [1, 2, 3];")) {
//!         .problems => |ps| …, // the statement is not part of the program
//!         .module => |m| …, // to be run: see `Module`
//!     }
//!
//! A statement that stopped before its end (`stopped`) keeps what it did, but
//! declares nothing. One that declares a name again hides the earlier one:
//! functions called from now on see the new one, and what was made of an
//! earlier class stays of that class. A function is looked at when something
//! calls it, as with asc, so it may name what is declared later.

const std = @import("std");
const Allocator = std.mem.Allocator;
const as = @import("graven_assemblyscript");
const ir = @import("ir.zig");
const wasm = @import("wasm.zig");
const stacks = @import("stack.zig");
const objects = @import("objects.zig");
const program = @import("program.zig");
const convert = @import("convert.zig");
const show = @import("show.zig");
const Type = @import("types.zig").Type;
const Converter = convert.Converter;
const Element = program.Element;
const File = program.File;
const Expr = ir.Expr;
const Error = Allocator.Error;

/// What is to be run, on the session's memory.
pub const Module = struct {
    /// It exports `run`, which does what the statement says. Its memory is
    /// declared shared: it is to get `Session.memory`'s. Valid until the
    /// next `add`.
    wasm: []const u8,
    /// To be written into the memory before `run` is called: a module that
    /// gets its memory from another does not do so itself.
    data: []const ir.Program.Data,
    /// The statement has a value: `Session.show` writes it, after `run`.
    value: bool,
};

pub const Session = struct {
    gpa: Allocator,
    options: Options,
    entries: std.ArrayList(Entry) = .empty,
    made: *Made,
    /// Of the last `add`.
    out: std.heap.ArenaAllocator,

    const Entry = struct { text: []const u8, stopped: bool = false };

    pub const Options = struct {
        /// Gives it the files that statements import; null: there are none.
        reader: ?program.Reader = null,
        /// `assert` checks nothing.
        no_assert: bool = false,
    };

    /// Where objects are: the memory's first part is for variables, what
    /// the program's texts say, and the stack.
    pub const heap = 1 << 20;
    const stack_start = heap - stacks.size;
    /// The last statement's value is here, for whoever shows it.
    const value_at = 8;

    /// The module that has the session's memory, made ready before the first
    /// statement and there to its end. Its function, which nobody calls,
    /// says that the memory may grow: WAMR would hold it to its first size.
    pub const memory = wasm.header ++ [_]u8{
        1, 5, 1, 0x60, 0, 1, 0x7f, // a function's type: () -> i32
        3, 2, 1, 0,
        5, 6, 1, 3, heap >> 16, 0x80, 0x80, 4, // shared, at most 65,536 pages
        10, 8, 1, 6, 0, 0x41, 0, 0x40, 0, 0x0b, // memory.grow(0)
    };

    pub const Added = union(enum) {
        /// Valid until the next `add`.
        problems: []const program.Problem,
        module: Module,
    };

    pub fn init(gpa: Allocator, options: Session.Options) Error!Session {
        return .{ .gpa = gpa, .options = options, .made = try .init(gpa, options), .out = .init(gpa) };
    }

    pub fn deinit(s: *Session) void {
        for (s.entries.items) |e| s.gpa.free(e.text);
        s.entries.deinit(s.gpa);
        s.made.deinit();
        s.out.deinit();
    }

    /// Takes in a statement, or several.
    pub fn add(s: *Session, text: []const u8) Error!Added {
        _ = s.out.reset(.retain_capacity);
        const a = s.out.allocator();
        const own = try s.gpa.dupe(u8, text);
        errdefer s.gpa.free(own);
        try s.entries.ensureUnusedCapacity(s.gpa, 1);
        const size = s.made.c.memory;
        if (try s.made.entry(own)) {
            const module: Module = .{ .wasm = try s.made.module(a), .data = s.made.c.data.items, .value = s.made.value != null };
            s.entries.appendAssumeCapacity(.{ .text = own });
            return .{ .module = module };
        }
        const problems = try a.alloc(program.Problem, s.made.p.problems.items.len);
        for (s.made.p.problems.items, problems) |p, *to| to.* = .{ .file = try a.dupe(u8, p.file), .at = try copied(a, p.at) };
        s.gpa.free(own);
        // What the failed one left behind goes with all the rest: as the
        // others are taken in again, all is where it was.
        const again: *Made = try .init(s.gpa, s.options);
        errdefer again.deinit();
        for (s.entries.items) |e| {
            const fine = try again.entry(e.text);
            std.debug.assert(fine);
            if (e.stopped) try again.forget();
        }
        std.debug.assert(again.c.memory == size);
        s.made.deinit();
        s.made = again;
        return .{ .problems = problems };
    }

    fn copied(a: Allocator, p: as.Problem) Error!as.Problem {
        var q = p;
        q.arg = try a.dupe(u8, p.arg);
        for (&q.more) |*m| m.* = try a.dupe(u8, m.*);
        return q;
    }

    /// The last statement stopped before its end: nothing it declares is
    /// there.
    pub fn stopped(s: *Session) Error!void {
        s.entries.items[s.entries.items.len - 1].stopped = true;
        try s.made.forget();
    }

    /// Writes the last statement's value, as the memory, `bytes`, holds it.
    pub fn show(s: *const Session, bytes: []const u8, out: *std.Io.Writer) std.Io.Writer.Error!void {
        const t = s.made.value orelse return;
        return show_.value(.{ .memory = bytes, .classes = s.made.p.resolver.managed.items, .out = out }, t, value_at, 0);
    }

    /// The last statement's value's type, as AssemblyScript names it.
    pub fn typeName(s: *const Session, out: *std.Io.Writer) std.Io.Writer.Error!void {
        return show_.typeName(out, s.made.value orelse .void);
    }

    /// What was typed as the file a problem or an `abort` names; null: it is
    /// none. The one that is refused is not there.
    pub fn entry(s: *const Session, file: []const u8) ?[]const u8 {
        if (!std.mem.endsWith(u8, file, ".ts")) return null;
        const n = std.fmt.parseInt(usize, file[0 .. file.len - 3], 10) catch return null;
        return if (n == 0 or n > s.entries.items.len) null else s.entries.items[n - 1].text;
    }
};
const show_ = show;

/// The program so far, as the compiler has it.
const Made = struct {
    arena: std.heap.ArenaAllocator,
    p: program.Program,
    c: Converter,
    /// What each name stands for.
    names: program.Members = .empty,
    /// The same before the last statement.
    names_before: program.Members = .empty,
    count: usize = 0,
    /// The function that does what the last statement says.
    run: u32 = undefined,
    /// The type of its value.
    value: ?Type = null,
    /// The function that stops the program where the stack is full.
    check: u32 = undefined,
    /// So many of the globals have a place in memory.
    placed: usize = 0,
    /// Where nothing is compiled.
    body: ir.Make.List = .empty,

    fn init(gpa: Allocator, options: Session.Options) Error!*Made {
        const s = try gpa.create(Made);
        errdefer gpa.destroy(s);
        s.* = .{ .arena = .init(gpa), .p = undefined, .c = undefined };
        errdefer s.arena.deinit();
        const a = s.arena.allocator();
        s.p = .{ .a = a, .gpa = gpa, .reader = options.reader, .no_assert = options.no_assert, .runtime = .incremental, .resolver = .{ .a = a } };
        s.c = .{ .a = a, .m = .{ .a = a }, .p = &s.p, .flow = undefined, .file = undefined, .body = &s.body, .memory = 16 };
        return s;
    }

    fn deinit(s: *Made) void {
        const gpa = s.arena.child_allocator;
        s.p.deinit();
        s.arena.deinit();
        gpa.destroy(s);
    }

    /// Takes in what was typed; false: it has problems, and nothing here is
    /// of use any more.
    fn entry(s: *Made, text: []const u8) Error!bool {
        const p = &s.p;
        const c = &s.c;
        const a = c.a;
        const from = p.files.count();
        s.count += 1;
        s.value = null;
        c.data = .empty;
        const file = try p.parse(try std.fmt.allocPrint(a, "{d}", .{s.count}), text);
        file.element.outer = &s.names;
        try p.readImports(file);
        if (p.problems.items.len > 0) return false;
        try p.link(from);
        s.names_before = try s.names.clone(a);
        if (try s.changes(file)) try s.retire();
        for (file.element.members.keys(), file.element.members.values()) |name, e| try s.names.put(a, name, e);

        var code: ir.Make.List = .empty;
        c.file = file;
        c.flow = &file.flow;
        c.body = &code;
        file.compiled = true;
        const statements = file.tree.?.root.data.file.statements;
        for (statements, 1..) |n, i| {
            if (i < statements.len or n.data != .expression_statement) {
                try c.topLevel(n);
                continue;
            }
            const x = try c.expression(n.data.expression_statement.expression, .auto, .{ .wrap = true });
            const t = c.type;
            if (t != .void) s.value = t;
            try code.append(a, if (t == .void) x else try c.m.store(t.val(), null, Session.value_at, x));
        }
        const locals = file.target.locals.items;
        c.body = &s.body;
        try c.compileWaiting();
        if (s.count == 1) {
            _ = try c.global((try p.global("__stack_pointer")).?);
            s.check = try c.functionless(null);
            try objects.stackCheck(c, s.check, c.ends.stack.?, Session.stack_start);
        }
        try objects.finish(c);
        s.run = @intCast(c.functions.items.len);
        try c.addCode(&.{}, locals, code.items);
        if (p.failed) return error.OutOfMemory;
        if (p.problems.items.len > 0) return false;
        try s.place();
        if (c.memory > Session.stack_start) {
            try p.report(file, .not_implemented, file.tree.?.root.range, &.{"A session this long"});
            return false;
        }
        return true;
    }

    /// Whether what is compiled may no longer be right with what `file`
    /// declares.
    fn changes(s: *Made, file: *const File) Error!bool {
        for (file.element.members.keys(), file.element.members.values()) |name, e| {
            if (e.what == .class) return true;
            if (s.names.contains(name) or s.p.globals.contains(name)) return true;
        }
        return false;
    }

    /// Functions are compiled again where they are used from now on. What
    /// was compiled stays, for those that are held as values.
    fn retire(s: *Made) Error!void {
        const c = &s.c;
        for (c.made.table.items[0..c.table.len], c.table) |*x, to| x.kept = x.kept orelse to;
        for (c.sources.items) |x| {
            const f = x orelse continue;
            f.* = .{
                .node = f.node,
                .element = f.element,
                .self = f.self,
                .arguments = f.arguments,
                .given = f.given,
                .signature = f.signature,
                .implicit = f.implicit,
            };
        }
        // Those within functions are made again too.
        s.p.resolver.functions = .empty;
        c.made.choosers = .empty;
        c.made.visits = .empty;
        // What they take and give may be of other types by now.
        for (s.p.files.values()) |f| if (!f.library) renew(&f.element);
    }

    fn renew(in: *const Element) void {
        for (in.members.values()) |e| {
            if (e.parent != in) continue;
            if (e.what == .function) e.what.function.instances = .empty else if (e.what == .namespace) renew(e);
        }
    }

    fn forget(s: *Made) Error!void {
        s.names = s.names_before;
        s.value = null;
    }

    /// Variables get a place in memory; the globals of the module itself
    /// are gone after it.
    fn place(s: *Made) Error!void {
        const c = &s.c;
        const m = c.m;
        for (c.globals.items[s.placed..], s.placed..) |*g, i| {
            if (c.ends.stack == @as(u32, @intCast(i)) or !g.mutable or g.from != null) continue;
            const init_ = g.init orelse continue;
            var bytes: [8]u8 = undefined;
            const n: usize = if (g.type == .i64 or g.type == .f64) 8 else 4;
            objects.putConstant(bytes[0..n], init_.*);
            if (std.mem.allEqual(u8, bytes[0..n], 0)) {
                const at = std.mem.alignForward(u64, c.memory, n);
                g.at = @intCast(at);
                c.memory = at + n;
            } else g.at = try c.addData(try c.a.dupe(u8, bytes[0..n]), @intCast(n));
        }
        s.placed = c.globals.items.len;
        if (c.ends.data) |g| c.globals.items[g].init = try m.int(Session.stack_start);
        for ([_]?u32{ c.ends.heap, c.ends.stack }) |i| if (i) |g| {
            c.globals.items[g].init = try m.int(Session.heap);
        };
    }

    /// The last statement's module: its function and those it needs.
    fn module(s: *Made, a: Allocator) Error![]const u8 {
        const c = &s.c;
        const all = c.functions.items;
        const places = try a.alloc(u32, all.len);
        @memset(places, std.math.maxInt(u32));
        var needed: Needed = .{ .a = a, .places = places };
        try needed.add(s.run);
        try needed.add(s.check);
        for (c.table) |f| if (f == .func) try needed.add(f.func);
        var done: usize = 0;
        while (done < needed.list.items.len) : (done += 1) for (all[needed.list.items[done]].code) |x| try needed.of(x);
        const stack: stacks.Stack = .{ .m = .{ .a = a }, .pointer = c.ends.stack.?, .check = s.check };
        const functions = try a.alloc(ir.Program.Function, needed.list.items.len);
        for (needed.list.items, functions) |i, *f| f.* = if (i == s.check) all[i] else try stack.function(all[i]);
        return wasm.programBytes(a, .{
            .imports = c.imports.items,
            .functions = functions,
            .places = places,
            .globals = c.globals.items,
            .exports = &.{.{ .name = "run", .what = .{ .func = s.run } }},
            .table = c.table,
            .pages = Session.heap >> 16,
            .shared = true,
        });
    }
};

/// Functions that one calls, and those that these call.
const Needed = struct {
    a: Allocator,
    /// Each function's place among them.
    places: []u32,
    list: std.ArrayList(u32) = .empty,

    fn add(n: *Needed, f: u32) Error!void {
        if (n.places[f] != std.math.maxInt(u32)) return;
        n.places[f] = @intCast(n.list.items.len);
        try n.list.append(n.a, f);
    }

    fn of(n: *Needed, x: *const Expr) Error!void {
        switch (x.*) {
            .call => |c| {
                if (c.f == .func) try n.add(c.f.func);
                for (c.args) |y| try n.of(y);
            },
            inline else => |y| try n.in(y),
        }
    }

    fn in(n: *Needed, y: anytype) Error!void {
        const T = @TypeOf(y);
        if (T == *const Expr) return n.of(y);
        if (T == ?*const Expr) return if (y) |x| n.of(x);
        if (T == []const *const Expr) {
            for (y) |x| try n.of(x);
            return;
        }
        if (@typeInfo(T) == .@"struct") inline for (comptime std.meta.fieldNames(T)) |f| try n.in(@field(y, f));
    }
};
