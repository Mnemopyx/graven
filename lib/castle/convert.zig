//! The parser's tree made into the IR: types worked out, names looked up,
//! asc's rules checked, in one pass, as asc's compiler does it function
//! for function. What is made of classes is in `objects.zig`, asc's own
//! functions in `builtins.zig`; what the language has besides is reported
//! as not implemented.
//!
//! As with asc, only what is reached is looked at: the statements of the
//! first file and of those it imports, what the first exports, and the
//! functions those call.
//!
//! Derived from AssemblyScript 0.28.21 (src/compiler.ts, src/resolver.ts,
//! src/program.ts, src/builtins.ts), Apache-2.0: see
//! ../assemblyscript/LICENSE-asc.txt and ../assemblyscript/NOTICE.md.

const std = @import("std");
const Allocator = std.mem.Allocator;
const as = @import("graven_assemblyscript");
const ir = @import("ir.zig");
const fold = @import("fold.zig");
const stack = @import("stack.zig");
const flows = @import("flow.zig");
const builtins = @import("builtins.zig");
const objects = @import("objects.zig");
const resolve = @import("resolve.zig");
const Target = resolve.Target;
const Operator = @import("class.zig").Operator;
const Signature = @import("class.zig").Signature;
const Given = @import("class.zig").Given;
const program = @import("program.zig");
const Element = program.Element;
const File = program.File;
const Function = program.Function;
const Global = program.Global;
const Flow = flows.Flow;
const Local = flows.Local;
const Type = @import("types.zig").Type;
const Code = as.diagnostics.Code;
const Node = as.Node;
const Range = as.ast.Range;
const Expr = ir.Expr;
const List = ir.Make.List;
const Error = Allocator.Error;
const E = ir.Make.E;

/// What was found out about an expression or a declared name, for whoever
/// shows or checks the source.
pub const Note = struct {
    type: Type,
    /// For a name.
    refers: Refers = .nothing,

    pub const Refers = union(enum) {
        nothing,
        /// A local or parameter; its declaration's name.
        local: []const u8,
        /// Declared at the top of the file.
        declared: *const Node,
        /// The language's own.
        native,
    };
};
pub const Notes = std.AutoHashMapUnmanaged(*const Node, Note);

pub const Converted = struct {
    /// Whole only when there are no problems.
    program: ir.Program,
    notes: Notes,
};

/// Converts what `file` and those it imports hold; problems go to `p`. All
/// is made in the program's arena, and holds on to its trees.
pub fn convert(p: *program.Program, file: *File, export_runtime: bool) Error!Converted {
    const a = p.a;
    var c: Converter = .{ .a = a, .m = .{ .a = a }, .p = p, .flow = &file.flow, .file = file, .body = undefined };
    var main: List = .empty;
    c.body = &main;
    try c.compileFile(file);
    try c.exportAll(file);
    if (export_runtime) for ([_][]const u8{ "__new", "__pin", "__unpin", "__collect", "__rtti_base" }) |name| {
        const e = (try p.global(name)).?;
        try c.exportOne(name, e);
        if (e.what == .global) c.made.uses_rtti = true;
    };
    // Those marked `@lazy`, and what they call.
    try c.compileWaiting();
    try objects.finish(&c);
    if (p.study) |s| {
        s.used = p.problems.items.len;
        try c.unused();
        return .{ .program = .{ .imports = &.{}, .functions = &.{} }, .notes = c.notes };
    }
    const m = c.m;
    const data_end: u32 = @intCast(std.mem.alignForward(u64, c.memory, 4));
    const end = data_end + if (p.runtime == .incremental) @as(u32, stack.size) else 0;
    const segments = c.data.items.len;
    if (c.ends.data) |g| c.globals.items[g].init = try m.int(@bitCast(data_end));
    for ([_]?u32{ c.ends.heap, c.ends.stack }) |i| if (i) |g| {
        c.globals.items[g].init = try m.int(@bitCast(end));
    };
    if (c.filling_exported) {
        try c.exports.put(a, "__setArgumentsLength", .{ .func = @intCast(c.functions.items.len) });
        const set = try m.e(.{ .set_global = .{ .global = c.arguments.?, .x = try m.get(0) } });
        try c.addCode(&.{.i32}, &.{}, try m.list(&.{set}));
    }
    // One that only calls a file's own is that.
    const start: ?u32 = if (main.items.len == 1 and main.items[0].* == .call) main.items[0].call.f.func else if (main.items.len > 0) start: {
        try c.addCode(&.{}, &.{}, main.items);
        break :start @intCast(c.functions.items.len - 1);
    } else null;
    if (p.runtime == .incremental) {
        const pointer = c.ends.stack orelse try c.addGlobal(.usize, true, .{ .i32 = @bitCast(end) });
        try objects.stack(&c, pointer, data_end);
    }
    const exports = try a.alloc(ir.Program.Export, c.exports.count());
    for (c.exports.keys(), c.exports.values(), exports) |name, what, *e| e.* = .{ .name = name, .what = what };
    return .{
        .program = .{
            .imports = c.imports.items,
            .functions = c.functions.items,
            .globals = c.globals.items,
            .exports = exports,
            .start = start,
            .table = c.table,
            .pages = if (segments == 0) 0 else @intCast(std.mem.alignForward(u64, end, 0x10000) >> 16),
            .data = c.data.items,
        },
        .notes = c.notes,
    };
}

/// How the value of an expression is wanted besides its type.
pub const How = packed struct {
    /// Converted where that loses nothing, else a problem.
    implicit: bool = false,
    /// Converted whatever it loses.
    explicit: bool = false,
    /// Nothing above a small type.
    wrap: bool = false,
    /// Not wanted.
    drop: bool = false,
    /// What a member is read or written of: `this` may be so without all
    /// its fields being set.
    this: bool = false,
    /// It may be in the module's data, one for all times it is reached.
    static: bool = false,
};
pub const implicitly: How = .{ .implicit = true };

const Kind = as.Kind;

pub const Converter = struct {
    a: Allocator,
    m: ir.Make,
    p: *program.Program,
    notes: Notes = .empty,
    imports: std.ArrayList(ir.Program.Host) = .empty,
    functions: std.ArrayList(ir.Program.Function) = .empty,
    /// Those of `functions` with a name, by index.
    sources: std.ArrayList(?*Function) = .empty,
    globals: std.ArrayList(ir.Program.Global) = .empty,
    global_types: std.ArrayList(Type) = .empty,
    exports: std.StringArrayHashMapUnmanaged(@FieldType(ir.Program.Export, "what")) = .empty,
    data: std.ArrayList(ir.Program.Data) = .empty,
    /// The memory's first free byte. As with asc, nothing is at 0.
    memory: u64 = 8,
    /// The globals that say where the data ends, where the heap begins, and
    /// where the top of the stack between is.
    ends: struct { data: ?u32 = null, heap: ?u32 = null, stack: ?u32 = null } = .{},
    /// Functions marked `@lazy`, to be compiled at the end.
    waiting: std.ArrayList(*Function) = .empty,
    waited: usize = 0,
    /// What functions used as values are called by.
    table: []const ir.Callee = &.{},
    made: objects.Made = .{},
    /// How many arguments a function was called with, where it has some
    /// that may be left out: a global.
    arguments: ?u32 = null,
    filling_exported: bool = false,
    labels: u32 = 0,

    // Where the compiler is:
    /// Of the code being compiled, for problems.
    file: *File,
    /// What runs when the module is made ready.
    body: *List,
    /// The namespace whose statements are being compiled.
    space: ?*Element = null,
    /// The functions being made part of others.
    inlining: std.ArrayList(*const Function) = .empty,
    flow: *Flow,
    /// The last expression's type.
    type: Type = .void,

    // Problems

    pub fn report(c: *Converter, code: Code, range: Range, args: []const []const u8) void {
        c.p.report(c.file, code, range, args) catch {
            c.p.failed = true;
        };
    }

    pub fn fail(c: *Converter, code: Code, range: Range, args: []const []const u8) E {
        c.report(code, range, args);
        return c.trap();
    }

    pub fn trap(c: *Converter) E {
        return c.m.e(.@"unreachable");
    }

    pub fn not(c: *Converter, node: *const Node, what: []const u8) E {
        return c.fail(.not_implemented, node.range, &.{what});
    }

    pub fn count(c: *Converter, n: usize) Error![]const u8 {
        return std.fmt.allocPrint(c.a, "{d}", .{n});
    }

    fn note(c: *Converter, node: *const Node, n: Note) Error!void {
        try c.notes.put(c.a, node, n);
    }

    // What flows ask of the module

    pub fn globalType(c: *const Converter, i: u32) Type {
        return c.global_types.items[i];
    }
    /// Null for one without a source.
    pub fn sourceOf(c: *const Converter, i: u32) ?*const Function {
        return c.sources.items[i];
    }
    /// Whether it compares strings, or tells whether one is empty.
    pub fn comparing(c: *const Converter, i: u32) ?enum { eq, ne, not } {
        const f = (c.sources.items[i] orelse return null).element;
        if (!f.file.library or !std.mem.eql(u8, f.file.path, "~lib/string")) return null;
        return switch (f.what.function.operator orelse return null) {
            .@"==" => .eq,
            .@"!=" => .ne,
            .prefix_not => .not,
            else => null,
        };
    }

    pub fn canOverflow(c: *Converter, x: *const Expr, t: Type) bool {
        return c.flow.canOverflow(x, t, c);
    }

    // Files

    fn compileFile(c: *Converter, f: *File) Error!void {
        if (f.compiled) return;
        f.compiled = true;
        const outer = .{ c.file, c.flow, c.body };
        var body: List = .empty;
        c.file = f;
        c.flow = &f.flow;
        c.body = &body;
        for (f.tree.?.root.data.file.statements) |s| try c.topLevel(s);
        c.file, c.flow, c.body = outer;
        if (body.items.len == 0) return;
        try c.addCode(&.{}, f.target.locals.items, body.items);
        try c.body.append(c.a, try c.m.call(.{ .func = @intCast(c.functions.items.len - 1) }, &.{}));
    }

    pub fn compileWaiting(c: *Converter) Error!void {
        while (c.waited < c.waiting.items.len) {
            c.waited += 1;
            _ = try c.functionNow(c.waiting.items[c.waited - 1]);
        }
    }

    /// `x` into the local, which the collector must find there if it is an
    /// object.
    pub fn put(c: *Converter, l: u32, x: *const Expr) E {
        return c.m.set(l, try c.hold(c.flow.target.locals.items[l], x));
    }

    /// `put`, with the value for its own.
    pub fn tee(c: *Converter, l: u32, x: *const Expr) E {
        return c.m.e(.{ .tee = .{ .local = l, .x = try c.hold(c.flow.target.locals.items[l], x) } });
    }

    pub fn hold(c: *Converter, t: Type, x: *const Expr) E {
        return if (c.p.runtime == .incremental and t.isManaged()) c.m.e(.{ .hold = x }) else x;
    }

    /// Those that are objects held while the call goes on. Texts in the
    /// module's data never go.
    fn holdArguments(c: *Converter, s: *const Signature, args: []*const Expr) Error!void {
        const n: usize = @intFromBool(s.this != null);
        for (args, 0..) |*x, i| {
            const t = if (i < n) s.this.? else s.params[i - n];
            if (!t.isManaged()) continue;
            if (fold.value(x.*, c.globals.items)) |v| if (v.i32 == 0 or c.made.texts.contains(@bitCast(v.i32))) continue;
            x.* = try c.hold(t, x.*);
        }
    }

    pub fn addCode(c: *Converter, params: []const ir.Val, locals: []const Type, code: []const *const Expr) Error!void {
        try c.functions.append(c.a, .{ .params = params, .result = null, .locals = try c.vals(locals), .code = code });
        try c.sources.append(c.a, null);
    }

    pub fn topLevel(c: *Converter, node: *const Node) Error!void {
        switch (node.data) {
            .variables => |v| for (v.declarations) |d| {
                // The second of a name is none.
                const e = c.p.by_node.get(d) orelse continue;
                const g = &e.what.global;
                if (!g.ambient and !e.decorators.contains(.lazy)) _ = try c.global(e);
            },
            .class => |d| for (d.members) |m| {
                // Its static fields.
                const e = c.p.by_node.get(m) orelse continue;
                if (e.what == .global and !e.decorators.contains(.lazy)) _ = try c.global(e);
            },
            .@"enum" => {
                const e = c.p.by_node.get(node) orelse return;
                if (!e.decorators.contains(.lazy)) try c.enumeration(e);
            },
            .namespace => |n| {
                const outer = c.space;
                c.space = c.p.by_node.get(node) orelse return;
                for (n.members) |m| try c.topLevel(m);
                c.space = outer;
            },
            .import, .@"export" => {
                if (node.data == .@"export" and node.data.@"export".path == null) return;
                if (try c.p.found(try c.p.pathOf(c.file, node))) |f| try c.compileFile(f);
            },
            .export_import => _ = try c.not(node, "Imports"),
            .function, .interface, .type, .module => {},
            .export_default => |d| try c.topLevel(d.declaration),
            else => try c.statement(node, c.body),
        }
    }

    /// What the module does not need, compiled for its notes and problems:
    /// all that can be without type arguments given.
    fn unused(c: *Converter) Error!void {
        var i: usize = 0;
        while (i < c.p.files.count()) : (i += 1) {
            const f = c.p.files.values()[i];
            if (f.library) continue;
            c.file = f;
            try c.compileFile(f);
            try c.unusedIn(&f.element.members, f);
        }
        try c.compileWaiting();
    }

    fn unusedIn(c: *Converter, members: *const program.Members, f: *const File) Error!void {
        // More may be made meanwhile.
        for (try c.a.dupe(*Element, members.values())) |e| {
            if (e.file != f or e.node == null) continue;
            const r = &c.p.resolver;
            switch (e.what) {
                .function => |*x| if (!x.generic() and !e.decorators.contains(.builtin)) {
                    const class = e.class();
                    const given: Given = if (class) |k| try k.given.clone(c.a) else .empty;
                    if (try r.function(e, null, given, true)) |g| _ = try c.function(g);
                    try c.unusedIn(&e.members, f);
                },
                .global => _ = try c.global(e),
                .@"enum" => try c.enumeration(e),
                .namespace => try c.unusedIn(&e.members, f),
                .property => if (try r.property(e, true)) |x| {
                    for ([_]?*Function{ x.getter, x.setter }) |g| if (g) |own| {
                        _ = try c.function(own);
                    };
                },
                .class => |*x| {
                    try c.unusedIn(&e.members, f);
                    if (x.generic()) continue;
                    const k = try r.class(e, null, .empty, true) orelse continue;
                    if (k.constructor) |g| _ = try c.function(g);
                    try c.unusedIn(&k.self.members, f);
                },
                else => {},
            }
        }
    }

    /// What the module exports: the exports of its first file.
    fn exportAll(c: *Converter, file: *File) Error!void {
        for (file.exports.keys(), file.exports.values()) |name, e| try c.exportOne(name, e);
        for (file.stars.items) |f| try c.exportAll(f);
    }

    fn exportOne(c: *Converter, name: []const u8, e: *Element) Error!void {
        const outer = c.file;
        defer c.file = outer;
        c.file = e.file;
        switch (e.what) {
            .function => |*f| {
                if (f.generic() or e.decorators.contains(.builtin)) return;
                const g = try c.p.resolver.function(e, null, .empty, true) orelse return;
                // Exported, it takes fewer arguments than it has parameters
                // where they have initializers.
                const s = g.signature;
                const fills = s.required < s.params.len;
                const to = if (fills) try c.filling(g) else g;
                c.filling_exported = c.filling_exported or fills;
                // As with asc, one marked `@lazy` is not there yet.
                if (!try c.function(to) or to.state != .compiled or c.exports.contains(name)) return;
                try c.exports.put(c.a, name, if (to.imported) .{ .host = to.index.? } else .{ .func = to.index.? });
            },
            .global => |*g| {
                if (!try c.global(e) or c.exports.contains(name)) return;
                if (g.value != null) {
                    _ = try c.not(e.node.?, "Exports of what is marked '@inline'");
                } else try c.exports.put(c.a, name, .{ .global = g.index });
            },
            .@"enum" => {
                try c.enumeration(e);
                for (e.members.keys(), e.members.values()) |k, m|
                    try c.exportOne(try std.fmt.allocPrint(c.a, "{s}.{s}", .{ name, k }), m);
            },
            .value => |v| if (v.compiled and !c.exports.contains(name)) try c.exports.put(c.a, name, .{ .global = v.index }),
            .other => |what| if (e.file.library) {
                _ = try c.not(e.node orelse return, what);
            },
            else => {},
        }
    }

    /// Room in the memory for so many bytes, which it holds at first:
    /// their address.
    pub fn addData(c: *Converter, bytes: []const u8, alignment: u32) Error!u32 {
        const at = std.mem.alignForward(u64, c.memory, alignment);
        try c.data.append(c.a, .{ .at = @intCast(at), .bytes = bytes });
        c.memory = at + bytes.len;
        return @intCast(at);
    }

    // Variables of the module

    /// Compiled, if it was not; whether it can be used.
    pub fn global(c: *Converter, e: *Element) Error!bool {
        const g = &e.what.global;
        if (g.state != .new) return g.state != .failed or g.pending;
        const outer = c.file;
        defer c.file = outer;
        c.file = e.file;
        g.state = .failed;
        g.pending = true;
        defer g.pending = false;
        const at = e.node.?;
        var x: ?*const Expr = null;
        if (g.type != null) {
            // Found out before.
        } else if (g.type_node) |t| {
            const known = try c.p.resolver.typeOf(t, null, e.parent.?, null, true) orelse return false;
            if (known == .void) {
                c.report(.type_expected, t.range, &.{});
                return false;
            }
            g.type = known;
        } else if (g.initializer) |i| {
            x = try c.initial(e, i, .auto, .{ .wrap = true, .static = true });
            if (c.type == .void) {
                c.report(.type_is_not_assignable_to_type, i.range, &.{ "void", "<auto>" });
                return false;
            }
            g.type = c.type;
        } else {
            c.report(.type_expected, at.range.atEnd(), &.{});
            return false;
        }
        const t = g.type.?;
        try c.note(at, .{ .type = t, .refers = .{ .declared = at } });
        if (e.decorators.contains(.builtin)) {
            // The end of the data, known at the end.
            if (if (std.mem.eql(u8, e.name, "__heap_base"))
                &c.ends.heap
            else if (std.mem.eql(u8, e.name, "__data_end"))
                &c.ends.data
            else if (std.mem.eql(u8, e.name, "__stack_pointer"))
                &c.ends.stack
            else
                null) |it|
            {
                g.index = try c.addGlobal(t, !g.constant, null);
                it.* = g.index;
                g.state = .done;
                return true;
            }
            if (std.mem.eql(u8, e.name, "__rtti_base")) {
                g.index = try c.addGlobal(t, false, null);
                c.made.rtti = g.index;
            }
            // `NaN` and `Infinity` are where they are used.
            g.state = .done;
            return true;
        }
        if (g.initializer == null and !e.flags.definitely_assigned and t.isReference() and !t.isNullable())
            c.report(.initializer_definitive_assignment_or_nullable_type_expected, at.range, &.{});
        if (g.ambient) {
            const from = try c.importName(e);
            g.index = try c.addGlobal(t, !g.constant, null);
            c.globals.items[g.index].from = from;
            g.state = .done;
            return true;
        }
        const fixed = e.decorators.contains(.@"inline");
        var init: ?Expr = t.val().zero();
        if (g.initializer) |i| {
            const value = x orelse try c.initial(e, i, t, .{ .implicit = true, .wrap = true, .static = true });
            init = fold.run(value, c.globals.items);
            if (init) |known| {
                if (fixed) g.value = narrowed(known, t);
            } else if (value.* == .get_global and !c.globals.items[value.get_global].mutable and
                c.globals.items[value.get_global].from != null)
            {
                // One of the host's, which does not change.
                init = value.*;
            } else {
                if (fixed) for (e.decorator_nodes) |n| if (program.Decorator.of(n.data.decorator.name) == .@"inline")
                    c.report(.decorator_is_not_valid_here, n.range, &.{"inline"});
                g.index = @intCast(c.globals.items.len);
                try c.body.append(c.a, try c.m.e(.{ .set_global = .{ .global = g.index, .x = value } }));
            }
        }
        if (g.value == null) g.index = try c.addGlobal(t, !g.constant or init == null, init orelse t.val().zero());
        g.state = .done;
        return true;
    }

    /// The first value of `e`: one marked `@lazy` is worked out as if at
    /// the top of its file.
    fn initial(c: *Converter, e: *const Element, node: *const Node, want: Type, how: How) E {
        const outer = c.flow;
        defer c.flow = outer;
        if (e.decorators.contains(.lazy)) c.flow = &e.file.flow;
        return c.expression(node, want, how);
    }

    /// The values of an enum, once.
    pub fn enumeration(c: *Converter, e: *Element) Error!void {
        if (e.what.@"enum".state == .done) return;
        e.what.@"enum".state = .done;
        const m = c.m;
        const outer_file = c.file;
        const outer_space = c.space;
        defer c.file = outer_file;
        defer c.space = outer_space;
        c.file = e.file;
        c.space = e;
        const constant = e.flags.@"const";
        const fixed = constant or e.decorators.contains(.@"inline");
        var before: ?*program.EnumValue = null;
        var before_changes = false;
        for (e.members.values()) |one_| {
            if (one_.what != .value) continue;
            const v = &one_.what.value;
            v.compiled = true;
            const x = if (v.node) |n|
                try c.initial(e, n, .i32, implicitly)
            else if (before) |b| next: {
                if (before_changes) c.report(.enum_member_must_have_initializer, one_.node.?.range.atEnd(), &.{});
                break :next try m.bin(.i32_add, try m.e(if (fixed) .{ .i32 = b.value orelse 0 } else .{ .get_global = b.index }), try m.int(1));
            } else try m.int(0);
            const known = fold.run(x, c.globals.items);
            if (known == null and constant)
                c.report(.in_const_enum_declarations_member_initializer_must_be_constant_expression, if (v.node) |n| n.range else one_.node.?.range, &.{});
            if (known) |k| {
                if (fixed) v.value = k.i32;
                if (!fixed or one_.module_export) v.index = try c.addGlobal(.i32, false, k);
            } else {
                v.index = try c.addGlobal(.i32, true, .{ .i32 = 0 });
                try c.body.append(c.a, try m.e(.{ .set_global = .{ .global = v.index, .x = x } }));
            }
            before_changes = known == null;
            before = v;
        }
    }

    fn addGlobal(c: *Converter, t: Type, mutable: bool, init: ?Expr) Error!u32 {
        const i: u32 = @intCast(c.globals.items.len);
        try c.globals.append(c.a, .{ .type = t.val(), .mutable = mutable, .init = if (init) |x| try c.m.e(x) else null });
        try c.global_types.append(c.a, t);
        return i;
    }

    /// Its value may be read or set here; where it is not marked `@lazy`,
    /// its declaration must have been passed.
    fn ready(c: *Converter, e: *Element, at: *const Node) Error!bool {
        const g = &e.what.global;
        const now = g.ambient or e.decorators.contains(.lazy) or e.decorators.contains(.builtin);
        if (g.state == .new and now) return c.global(e);
        if (g.state == .failed and !g.pending) return false;
        if (g.state != .done) {
            c.report(.variable_used_before_its_declaration, at.range, &.{try e.internalName(c.a)});
            if (g.pending) c.type = g.type orelse .void;
        }
        return g.state == .done;
    }

    /// What the host calls something declared without a body or value: by
    /// its file's name and its own, unless `@external` says otherwise.
    fn importName(c: *Converter, e: *const Element) Error!ir.Program.Name {
        var name = e.name;
        var at = e.parent.?;
        while (at.what != .file) : (at = at.parent.?) name = try std.fmt.allocPrint(c.a, "{s}{s}{s}", .{
            at.name,
            if (e.flags.instance and at == e.parent.?) "#" else ".",
            name,
        });
        var from: ir.Program.Name = .{ .module = e.module_name orelse e.file.simpleName(), .name = name };
        if (!e.decorators.contains(.external)) return from;
        for (e.decorator_nodes) |d| if (program.Decorator.of(d.data.decorator.name) == .external) {
            const args = d.data.decorator.arguments orelse &.{};
            if (args.len == 0) {
                c.report(.expected_at_least_arguments_but_got, d.range, &.{ "1", "0" });
            } else if (args[0].data != .string) {
                c.report(.string_literal_expected, args[0].range, &.{});
            } else {
                from.name = args[0].data.string;
                if (args.len == 1) break;
                if (args[1].data != .string) {
                    c.report(.string_literal_expected, args[1].range, &.{});
                    break;
                }
                from = .{ .module = from.name, .name = args[1].data.string };
                if (args.len > 2) c.report(.expected_arguments_but_got, d.range, &.{ "2", try c.count(args.len) });
            }
            break;
        };
        return from;
    }

    // Types

    /// The type written as `node` where the compiler is.
    pub fn typeOf(c: *Converter, node: *const Node) Error!?Type {
        const s = c.flow.source;
        return c.p.resolver.typeOf(node, c.flow, s.scope, s.given, true);
    }

    // Functions

    /// The number of a function without code so far.
    pub fn functionless(c: *Converter, f: ?*Function) Error!u32 {
        try c.functions.append(c.a, .{ .params = &.{}, .result = null, .locals = &.{}, .code = &.{} });
        try c.sources.append(c.a, f);
        return @intCast(c.functions.items.len - 1);
    }

    /// Its number, though it may be compiled later.
    pub fn reserve(c: *Converter, f: *Function) Error!void {
        if (f.index != null) return;
        f.index = try c.functionless(f);
    }

    /// Its parameters its first locals, `this` before them.
    pub fn flowOf(c: *Converter, f: *Function) Error!*Flow {
        if (f.flow) |flow| return flow;
        const source = try c.a.create(flows.Source);
        source.* = .{
            .scope = &f.self,
            .result = f.signature.result,
            .exported = f.element.module_export,
            .function = f,
            .given = &f.given,
        };
        const flow = try c.a.create(Flow);
        flow.* = .{ .a = c.a, .target = &f.target, .source = source };
        f.flow = flow;
        f.target = .{ .flow = flow };
        const parameters = f.parameters();
        if (f.signature.this) |t| _ = try flow.addLocal(flow, "this", t);
        for (f.signature.params, 0..) |t, i| {
            if (i < parameters.len) {
                const name = parameters[i].data.parameter.name;
                const l = try flow.addLocal(flow, name.data.identifier.text, t);
                try c.note(name, .{ .type = t, .refers = .{ .local = l.name } });
            } else _ = try flow.temp(t);
        }
        for (0..f.target.locals.items.len) |i| try flow.setLocal(@intCast(i), .{ .initialized = true });
        if (f.element.flags.constructor) try objects.givenFields(f.element.class().?, flow);
        return flow;
    }

    /// Ready to compile.
    pub fn begin(c: *Converter, f: *Function) Error!void {
        f.state = .compiled;
        // Its place: others are compiled before it is done.
        try c.reserve(f);
        _ = try c.flowOf(f);
    }

    /// What was being compiled, to go on with after a function.
    pub const Outer = struct { flow: *Flow, type: Type, file: *File, space: ?*Element };

    pub fn enter(c: *Converter, f: *Function) Outer {
        defer {
            c.flow = f.flow.?;
            c.file = f.element.file;
        }
        return .{ .flow = c.flow, .type = c.type, .file = c.file, .space = c.space };
    }

    pub fn leave(c: *Converter, f: *Function, outer: Outer, code: []const *const Expr) Error!void {
        const params = try c.paramsOf(f);
        c.functions.items[f.index.?] = .{
            .params = params,
            .result = valOf(f.signature.result),
            .locals = try c.vals(f.target.locals.items[params.len..]),
            .code = code,
        };
        c.flow = outer.flow;
        c.type = outer.type;
        c.file = outer.file;
        c.space = outer.space;
    }

    pub fn valOf(t: Type) ?ir.Val {
        return if (t == .void) null else t.val();
    }

    /// `this`, then its parameters.
    pub fn paramsOf(c: *Converter, f: *const Function) Error![]const ir.Val {
        return c.operandsOf(f.signature);
    }
    pub fn operandsOf(c: *Converter, s: *const Signature) Error![]const ir.Val {
        const n: usize = @intFromBool(s.this != null);
        const vs = try c.a.alloc(ir.Val, s.params.len + n);
        if (s.this) |t| vs[0] = t.val();
        for (s.params, vs[n..]) |t, *v| v.* = t.val();
        return vs;
    }

    pub fn vals(c: *Converter, ts: []const Type) Error![]const ir.Val {
        const vs = try c.a.alloc(ir.Val, ts.len);
        for (ts, vs) |t, *v| v.* = t.val();
        return vs;
    }

    /// Compiled, if it was not, or to be compiled later; whether it can be
    /// called.
    pub fn function(c: *Converter, f: *Function) Error!bool {
        if (f.state != .new) return f.state == .compiled;
        if (f.element.decorators.contains(.builtin)) return true;
        if (f.element.decorators.contains(.lazy)) {
            if (!f.waiting) try c.waiting.append(c.a, f);
            f.waiting = true;
            try c.reserve(f);
            return true;
        }
        return c.functionNow(f);
    }

    pub fn functionNow(c: *Converter, f: *Function) Error!bool {
        if (f.state != .new) return f.state == .compiled;
        const e = f.element;
        const result = f.signature.result;
        const parameters = f.parameters();
        for (parameters, 0..) |p, i| {
            const name = p.data.parameter.name;
            const text = name.data.identifier.text;
            for (parameters[0..i]) |q| if (std.mem.eql(u8, q.data.parameter.name.data.identifier.text, text)) {
                try c.p.report(e.file, .duplicate_identifier, name.range, &.{text});
                break;
            };
        }
        if (f.node.body == null and f.node.flags.ambient) {
            f.state = .compiled;
            f.imported = true;
            f.index = @intCast(c.imports.items.len);
            const outer_file = c.file;
            defer c.file = outer_file;
            c.file = e.file;
            try c.imports.append(c.a, .{ .from = try c.importName(e), .params = try c.paramsOf(f), .result = valOf(result) });
            return true;
        }
        if (f.node.body == null) {
            const alone = e.flags.abstract or (e.class() != null and e.class().?.isInterface());
            if (!alone and !e.what.function.field) {
                f.state = .failed;
                try c.missingBody(f);
                // As with asc, those that wait for it go on.
                if (f.index != null) try c.emptyBody(f);
                return false;
            }
            try c.begin(f);
            const outer = c.enter(f);
            const x = if (alone) try c.trap() else try objects.fieldAccess(c, f);
            try c.leave(f, outer, try c.m.list(&.{x}));
            return true;
        }
        if (f.node.flags.ambient) try c.p.report(e.file, .an_implementation_cannot_be_declared_in_ambient_contexts, f.node.name.range, &.{});
        for (e.decorator_nodes) |d| if (e.decorators.contains(.external) and program.Decorator.of(d.data.decorator.name) == .external)
            try c.p.report(e.file, .decorator_is_not_valid_here, d.range, &.{"external"});
        try c.begin(f);
        const outer = c.enter(f);
        c.space = null;
        var code: List = .empty;
        if (!try c.functionBody(f, &code)) try code.append(c.a, try c.trap());
        // As with asc: one statement that Binaryen says may go on, where a
        // value is wanted, is taken for the mark of an earlier problem. It
        // is a `switch` after which the rest was left out.
        if (result != .void and code.items.len == 1 and !stops(code.items)) code.items[0] = try c.trap();
        try c.leave(f, outer, code.items);
        return true;
    }

    fn emptyBody(c: *Converter, f: *Function) Error!void {
        c.functions.items[f.index.?] = .{ .params = try c.paramsOf(f), .result = valOf(f.signature.result), .locals = &.{}, .code = try c.m.list(&.{try c.trap()}) };
    }

    fn missingBody(c: *Converter, f: *const Function) Error!void {
        try c.p.report(f.element.file, .function_implementation_is_missing_or_not_immediately_following_the_declaration, f.node.name.range, &.{});
    }

    /// Whether it gives back what it must.
    fn functionBody(c: *Converter, f: *const Function, code: *List) Error!bool {
        const m = c.m;
        const body = f.node.body.?;
        const flow = c.flow;
        const result = f.signature.result;
        var own: List = .empty;
        if (body.data == .block) try c.statements(body.data.block.statements, &own) else {
            const x = try c.expression(if (body.data == .expression_statement) body.data.expression_statement.expression else body, result, implicitly);
            if (!c.canOverflow(x, result)) flow.flags.returns_wrapped = true;
            if (flow.isNonnull(x, result)) flow.flags.returns_nonnull = true;
            flow.flags.returns = true;
            flow.flags.terminates = true;
            try own.append(c.a, if (result == .void) x else if (flow.source.label) |l|
                try m.e(.{ .br_value = .{ .label = l, .x = x } })
            else
                try m.e(.{ .ret = x }));
        }
        if (f.element.flags.constructor) try objects.constructorBody(c, f, code, &own) else if (result != .void and !flow.flags.terminates) {
            c.report(.a_function_whose_declared_type_is_not_void_must_return_a_value, f.node.signature.data.function_type.returns.range, &.{});
            try code.appendSlice(c.a, own.items);
            return false;
        }
        try code.appendSlice(c.a, own.items);
        return true;
    }

    /// Whether nothing goes on after `code`, by Binaryen's rules.
    fn stops(code: []const *const Expr) bool {
        for (code) |x| if (switch (x.*) {
            .ret, .br, .br_value, .@"unreachable" => true,
            .drop => |y| stops(&.{y}),
            .set => |s| stops(&.{s.x}),
            .set_global => |s| stops(&.{s.x}),
            .@"if" => |i| stops(&.{i.c}) or (i.@"else".len > 0 and stops(i.then) and stops(i.@"else")),
            .block => |b| b.type == null and stops(b.code) and !reached(b.label, b.code),
            .loop => |b| stops(b.code),
            else => false,
        }) return true;
        return false;
    }

    /// Whether a statement of `code` goes to `l`.
    fn reached(l: ir.Label, code: []const *const Expr) bool {
        for (code) |x| if (switch (x.*) {
            .br => |to| to == l,
            .br_value => |b| b.label == l,
            .br_if => |b| b.label == l,
            .@"if" => |i| reached(l, i.then) or reached(l, i.@"else"),
            .block => |b| reached(l, b.code),
            .loop => |b| reached(l, b.code),
            else => false,
        }) return true;
        return false;
    }

    /// The function that fills in the arguments `f` was called without, by
    /// their initializers, and calls it: how many it was given is in the
    /// `arguments` global, the others are 0.
    pub fn filling(c: *Converter, f: *Function) Error!*Function {
        if (f.filling) |g| return g;
        const m = c.m;
        const s = f.signature;
        const first: usize = @intFromBool(s.this != null);
        const g = try c.a.create(Function);
        g.* = .{ .node = f.node, .element = f.element, .self = f.self, .arguments = f.arguments, .given = f.given, .signature = s };
        g.self.what = .{ .body = g };
        f.filling = g;
        const parameters = f.parameters();
        const given = try c.argumentsGlobal();
        try c.begin(g);
        const outer = c.enter(g);
        c.flow.flags.parameters = f.element.flags.constructor;
        var code: List = .empty;
        // How many of the optional ones.
        const n = try m.bin(.i32_sub, try m.e(.{ .get_global = given }), try m.int(@intCast(s.required)));
        const optional: i32 = @intCast(s.params.len - s.required);
        try code.append(c.a, try m.when(try m.bin(.i32_gt_u, n, try m.int(optional)), &.{try c.trap()}));
        for (s.required..s.params.len) |i| {
            const x = if (parameters[i].data.parameter.kind == .rest) rest: {
                const none = try c.a.create(Node);
                none.* = .{ .range = parameters[i].range.atEnd(), .data = .{ .array = .{ .elements = &.{} } } };
                break :rest try objects.array(c, none, &.{}, s.params[i], .{ .explicit = true });
            } else if (parameters[i].data.parameter.initializer) |init|
                try c.expression(init, s.params[i], implicitly)
            else
                try c.fail(.optional_parameter_must_have_an_initializer, parameters[i].range, &.{});
            const missing = try m.bin(.i32_le_u, try c.copy(n), try m.int(@intCast(i - s.required)));
            try code.append(c.a, try m.when(missing, &.{try c.put(@intCast(first + i), x)}));
        }
        const args = try c.a.alloc(*const Expr, first + s.params.len);
        for (args, 0..) |*x, i| x.* = try m.get(@intCast(i));
        const x = try c.callOf(f, args, f.node.name, false);
        try code.append(c.a, if (s.result == .void) x else try m.e(.{ .ret = x }));
        try c.leave(g, outer, code.items);
        return g;
    }

    pub fn argumentsGlobal(c: *Converter) Error!u32 {
        if (c.arguments == null) c.arguments = try c.addGlobal(.i32, true, .{ .i32 = 0 });
        return c.arguments.?;
    }

    /// The whole of `x` again: a node of the IR has one parent.
    fn copy(c: *Converter, x: *const Expr) E {
        var y = x.*;
        switch (y) {
            .bin => |*b| {
                b.x = try c.copy(b.x);
                b.y = try c.copy(b.y);
            },
            .get, .get_global, .i32, .i64, .f32, .f64 => {},
            else => unreachable,
        }
        return c.m.e(y);
    }

    // Statements

    fn statements(c: *Converter, nodes: []const *Node, out: *List) Error!void {
        const f = c.flow;
        for (nodes) |n| {
            try c.statement(n, out);
            if (f.flags.terminates or f.flags.breaks) break;
        }
    }

    /// The statements of a block, or the one there is, in the same scope.
    fn body_(c: *Converter, node: *const Node, out: *List) Error!void {
        if (node.data == .block) try c.statements(node.data.block.statements, out) else try c.statement(node, out);
    }

    pub fn label(c: *Converter) ir.Label {
        c.labels += 1;
        return @fromBackingInt(c.labels);
    }

    /// Worked out for what it does; one that does nothing is left out.
    fn dropped(c: *Converter, x: *const Expr, out: *List) Error!void {
        if (fold.run(x, c.globals.items) == null) try out.append(c.a, try c.m.e(.{ .drop = x }));
    }

    fn statement(c: *Converter, node: *const Node, out: *List) Error!void {
        const m = c.m;
        const a = c.a;
        switch (node.data) {
            .empty, .module => {},
            .block => |b| {
                const outer = c.flow;
                const inner = try outer.fork(.{});
                c.flow = inner;
                try c.statements(b.statements, out);
                try outer.inherit(inner);
                c.flow = outer;
            },
            .expression_statement => |s| try out.append(a, try c.expression(s.expression, .void, implicitly)),
            .void => |s| try out.append(a, try c.expression(s.expression, .void, .{ .explicit = true })),
            .variables => |v| for (v.declarations) |d| try c.variable(node, d, out),
            .@"if" => |s| try c.ifStatement(s, out),
            .do => |s| try c.doStatement(s, out),
            .@"while" => |s| try c.whileStatement(s, out),
            .@"for" => |s| try c.forStatement(s, out),
            .@"switch" => |s| try c.switchStatement(node, s, out),
            .@"break" => |s| {
                if (s.label) |l| {
                    _ = try c.not(l, "Break label");
                    return;
                }
                const to = c.flow.break_label orelse
                    return c.report(.a_break_statement_can_only_be_used_within_an_enclosing_iteration_or_switch_statement, node.range, &.{});
                c.flow.flags.breaks = true;
                try out.append(a, try m.br(to));
            },
            .@"continue" => |s| {
                if (s.label) |l| {
                    _ = try c.not(l, "Continue label");
                    return;
                }
                const to = c.flow.continue_label orelse
                    return c.report(.a_continue_statement_can_only_be_used_within_an_enclosing_iteration_statement, node.range, &.{});
                c.flow.flags.continues = true;
                c.flow.flags.terminates = true;
                try out.append(a, try m.br(to));
            },
            .@"return" => |s| {
                const source = c.flow.source;
                var x: ?*const Expr = null;
                if (s.value) |v| {
                    x = try c.expression(v, source.result, .{ .implicit = true, .wrap = source.exported });
                    if (!c.canOverflow(x.?, source.result)) c.flow.flags.returns_wrapped = true;
                    if (c.flow.isNonnull(x.?, source.result)) c.flow.flags.returns_nonnull = true;
                    if (source.function) |f| if (f.element.flags.constructor and v.data != .this) {
                        c.flow.flags.may_return_other = true;
                    };
                    if (c.type == .void) {
                        try out.append(a, x.?);
                        x = null;
                    }
                } else if (source.result != .void) {
                    c.type = source.result;
                    return c.report(.type_is_not_assignable_to_type, node.range, &.{ "void", source.result.text() });
                }
                c.flow.flags.returns = true;
                c.flow.flags.terminates = true;
                try out.append(a, try if (source.label) |l| (if (x) |y| m.e(.{ .br_value = .{ .label = l, .x = y } }) else m.br(l)) else m.e(.{ .ret = x }));
            },
            .for_of => _ = try c.not(node, "Iterators"),
            .@"try" => _ = try c.not(node, "Exceptions"),
            .throw => |s| {
                c.flow.flags.terminates = true;
                const message = if (s.value.data == .new and s.value.data.new.arguments.len > 0) s.value.data.new.arguments[0] else null;
                try objects.abort(c, message, node, out);
            },
            .type => |d| {
                const name = d.name.data.identifier.text;
                if (c.flow.scopedType(name) != null) return c.report(.duplicate_identifier, node.range, &.{name});
                const e = try a.create(Element);
                e.* = .{ .node = d.name, .name = name, .parent = c.flow.source.scope, .file = c.file, .what = .{ .alias = .{ .node = node } } };
                try c.flow.types.put(a, name, e);
            },
            else => _ = try c.not(node, "This statement"),
        }
    }

    fn variable(c: *Converter, statement_: *const Node, node: *const Node, out: *List) Error!void {
        const d = node.data.variable;
        const f = c.flow;
        const name = d.name.data.identifier.text;
        var x: ?*const Expr = null;
        var from: Type = .auto;
        const t: Type = if (d.type) |n| try c.typeOf(n) orelse return else .auto;
        if (d.initializer) |i| {
            // Its own name means nothing in its initializer yet.
            const dummy = try c.a.create(Local);
            dummy.* = .{ .name = name, .index = null, .type = t, .pending = true };
            if (f.scope.contains(name)) c.report(.cannot_redeclare_block_scoped_variable, statement_.range, &.{name});
            try f.scope.put(c.a, name, dummy);
            x = try c.expression(i, t, .{ .implicit = d.type != null });
            from = c.type;
            _ = f.scope.remove(name);
        } else if (d.type == null) return c.report(.type_expected, d.name.range.atEnd(), &.{});
        const type_ = if (d.type != null) t else c.type;
        if (type_ == .void) return c.report(.type_is_not_assignable_to_type, node.range, &.{ "void", "<auto>" });
        const constant = d.flags.@"const";
        if (constant) {
            if (x == null) {
                c.report(.const_declarations_must_be_initialized, node.range, &.{});
            } else if (fold.run(x.?, c.globals.items)) |value| {
                // No local of Wasm's: its value stands where its name does.
                const l = try c.a.create(Local);
                l.* = .{ .name = name, .index = null, .type = type_, .value = narrowed(value, type_) };
                if (f.scope.contains(name)) return c.report(.duplicate_identifier, d.name.range, &.{name});
                try f.scope.put(c.a, name, l);
                return c.note(d.name, .{ .type = type_, .refers = .{ .local = name } });
            }
        }
        const l = if (d.flags.let or constant or f.source.label != null) scoped: {
            if (f.scope.get(name)) |l| {
                c.report(.duplicate_identifier, d.name.range, &.{name});
                break :scoped l;
            }
            break :scoped try f.addLocal(f, name, type_);
        } else function_wide: {
            if (f.lookup(name) != null) return c.report(.duplicate_identifier, d.name.range, &.{name});
            break :function_wide try f.addLocal(f.target.flow, name, type_);
        };
        try c.note(d.name, .{ .type = type_, .refers = .{ .local = name } });
        const index = l.index orelse return;
        if (constant) {
            var flags = f.local(index);
            flags.constant = true;
            try f.setLocal(index, flags);
        }
        if (x) |value| {
            try out.append(c.a, try c.assignLocal(l, value, from, false));
        } else {
            // Wasm's locals start at 0.
            var flags = f.local(index);
            flags.wrapped = flags.wrapped or l.type.isSmall();
            try f.setLocal(index, flags);
        }
    }

    /// A constant with nothing above its small type.
    pub fn narrowed(x: Expr, t: Type) Expr {
        return switch (t) {
            .bool => .{ .i32 = @intFromBool(x.i32 != 0) },
            .i8 => .{ .i32 = @as(i8, @truncate(x.i32)) },
            .i16 => .{ .i32 = @as(i16, @truncate(x.i32)) },
            .u8, .u16 => .{ .i32 = x.i32 & t.mask() },
            else => x,
        };
    }

    const Condition = struct {
        /// As compiled: what the flow knows it by.
        made: *const Expr,
        /// An i32, not 0 for true.
        x: *const Expr,
        known: ?bool,
    };

    fn condition(c: *Converter, node: *const Node) Error!Condition {
        const x = try c.expression(node, .bool, .{});
        const t = try c.truth(x, c.type, node);
        return .{ .made = x, .x = t, .known = c.decided(t) };
    }

    fn decided(c: *Converter, x: *const Expr) ?bool {
        return (fold.value(x, c.globals.items) orelse return null).i32 != 0;
    }

    fn ifStatement(c: *Converter, s: @FieldType(Node.Data, "if"), out: *List) Error!void {
        const cond = try c.condition(s.condition);
        if (cond.known) |yes| {
            try c.dropped(cond.x, out);
            if (yes) try c.statement(s.if_true, out) else if (s.if_false) |n| try c.statement(n, out);
            return;
        }
        const f = c.flow;
        var then: List = .empty;
        var other: List = .empty;
        const then_flow = try f.forkThen(cond.made, .{}, c);
        c.flow = then_flow;
        try c.body_(s.if_true, &then);
        c.flow = f;
        const else_flow = try f.forkElse(cond.made, c);
        if (s.if_false) |n| {
            c.flow = else_flow;
            try c.body_(n, &other);
            c.flow = f;
            try f.inheritEither(then_flow, else_flow);
        } else if (then_flow.flags.terminates or then_flow.flags.breaks) {
            // Past it only if false.
            try f.inherit(else_flow);
            f.mergeEffects(then_flow);
        } else try f.inheritEither(then_flow, else_flow);
        try out.append(c.a, try c.m.whenElse(cond.x, then.items, other.items));
    }

    const loop: Flow.Context = .{ .breaks = true, .continues = true };

    // (block break (loop again (block continue body) (br_if again cond)))
    fn doStatement(c: *Converter, s: @FieldType(Node.Data, "do"), out: *List) Error!void {
        const m = c.m;
        const outer = c.flow;
        const count_before = outer.target.locals.items.len;
        const f = try outer.fork(loop);
        const breaks = c.label();
        const continues = c.label();
        const again = c.label();
        f.break_label = breaks;
        f.continue_label = continues;
        c.flow = f;
        var body: List = .empty;
        try c.body_(s.body, &body);
        const may_continue = f.flags.continues or f.flags.may_continue;
        const may_break = f.flags.breaks or f.flags.may_break;
        const falls = !f.flags.terminates and !f.flags.breaks;
        if (!falls and !may_continue) {
            // The condition is never reached.
            try outer.inherit(f);
            if (!may_break) outer.flags.terminates = true;
        } else {
            const cond = try c.condition(s.condition);
            if (cond.known != false and outer.mustRepeat(try f.forkThen(cond.made, .{}, c), count_before)) {
                c.flow = outer;
                return c.doStatement(s, out);
            }
            if (may_continue) {
                const inner = try m.block(continues, body.items);
                body = .empty;
                try body.append(c.a, inner);
                f.flags.terminates = false;
            }
            try body.append(c.a, try m.e(.{ .br_if = .{ .label = again, .c = cond.x } }));
            try outer.inherit(f);
            if (cond.known == true and !may_break) outer.flags.terminates = true;
        }
        c.flow = outer;
        var x = try m.loop(again, body.items);
        if (may_break) x = try m.block(breaks, &.{x});
        try out.append(c.a, x);
        if (outer.flags.terminates) try out.append(c.a, try c.trap());
    }

    // (block break (loop continue (if cond (then body (br continue)))))
    fn whileStatement(c: *Converter, s: @FieldType(Node.Data, "while"), out: *List) Error!void {
        const m = c.m;
        const outer = c.flow;
        const count_before = outer.target.locals.items.len;
        const cond = try c.condition(s.condition);
        if (cond.known == false) return c.dropped(cond.x, out);
        const f = try outer.forkThen(cond.made, loop, c);
        const breaks = c.label();
        const continues = c.label();
        f.break_label = breaks;
        f.continue_label = continues;
        c.flow = f;
        var body: List = .empty;
        try c.body_(s.body, &body);
        const may_continue = f.flags.continues or f.flags.may_continue;
        const may_break = f.flags.breaks or f.flags.may_break;
        const falls = !f.flags.terminates and !f.flags.breaks;
        if (falls) try body.append(c.a, try m.br(continues));
        if ((may_continue or falls) and outer.mustRepeat(f, count_before)) {
            c.flow = outer;
            return c.whileStatement(s, out);
        }
        var never_past = false;
        if (cond.known == true) {
            try outer.inherit(f);
            if (!may_break) {
                never_past = true;
                outer.flags.terminates = true;
            }
        } else {
            const past = try outer.forkElse(cond.made, c);
            if (!falls and !may_break) {
                try outer.inherit(past);
                outer.mergeEffects(f);
            } else try outer.inheritEither(f, past);
        }
        c.flow = outer;
        const x = try m.loop(continues, &.{try m.when(cond.x, body.items)});
        try out.append(c.a, try m.block(breaks, &.{x}));
        if (never_past) try out.append(c.a, try c.trap());
    }

    // init (block break (loop again (if cond (then
    //   (block continue body) step (br again)))))
    fn forStatement(c: *Converter, s: @FieldType(Node.Data, "for"), out: *List) Error!void {
        const m = c.m;
        const outer = c.flow;
        const count_before = outer.target.locals.items.len;
        const f = try outer.fork(.{});
        c.flow = f;
        var code: List = .empty;
        if (s.initializer) |n| try c.statement(n, &code);
        const cond: Condition = if (s.condition) |n| try c.condition(n) else yes: {
            const always = try m.int(1);
            break :yes .{ .made = always, .x = always, .known = true };
        };
        if (cond.known == false) {
            try c.dropped(cond.x, &code);
            try outer.inherit(f);
            c.flow = outer;
            return out.appendSlice(c.a, code.items);
        }
        const inner = try f.forkThen(cond.made, loop, c);
        const breaks = c.label();
        const continues = c.label();
        const again = c.label();
        inner.break_label = breaks;
        inner.continue_label = continues;
        c.flow = inner;
        var body: List = .empty;
        try c.body_(s.body, &body);
        // What the flow outside takes over is of no loop.
        inner.break_label = null;
        inner.continue_label = null;
        const may_continue = inner.flags.continues or inner.flags.may_continue;
        const may_break = inner.flags.breaks or inner.flags.may_break;
        const falls = !inner.flags.terminates and !inner.flags.breaks;
        if (may_continue) {
            const all = try m.block(continues, body.items);
            body = .empty;
            try body.append(c.a, all);
        }
        if (cond.known == true) try f.inherit(inner) else try f.mergeBranch(inner);
        const loops = may_continue or falls;
        if (loops) {
            c.flow = f;
            if (s.incrementor) |n| try body.append(c.a, try c.expression(n, .void, implicitly));
            try body.append(c.a, try m.br(again));
            if (outer.mustRepeat(if (s.incrementor != null) f else inner, count_before)) {
                c.flow = outer;
                return c.forStatement(s, out);
            }
        }
        try outer.inherit(f);
        c.flow = outer;
        var x = try m.when(cond.x, body.items);
        if (loops) x = try m.loop(again, &.{x});
        if (may_break) x = try m.block(breaks, &.{x});
        try code.append(c.a, x);
        if (outer.flags.terminates) try code.append(c.a, try c.trap());
        try out.appendSlice(c.a, code.items);
    }

    // (block break … (block case1 (block case0 (br_if case0 …) (br default))
    //   statements of case 0) statements of case 1)
    fn switchStatement(c: *Converter, node: *const Node, s: @FieldType(Node.Data, "switch"), out: *List) Error!void {
        const m = c.m;
        const x = try c.expression(s.condition, .auto, .{});
        const t = c.type;
        if (s.cases.len == 0) return c.dropped(x, out);
        if (t == .void) return c.report(.type_is_not_assignable_to_type, s.condition.range, &.{ "void", "<auto>" });
        const outer = c.flow;
        const held = try outer.temp(t);
        const breaks = c.label();
        const labels = try c.a.alloc(ir.Label, s.cases.len);
        for (labels) |*l| l.* = c.label();
        var code: List = .empty;
        try code.append(c.a, try c.put(held, x));
        var default = breaks;
        for (s.cases, labels) |case, l| {
            const n = case.data.switch_case.label orelse {
                default = l;
                continue;
            };
            const y = try c.expression(n, t, implicitly);
            const same = try c.equal(node, .@"==", .{ .node = s.condition, .x = try m.get(held), .type = t }, .{ .node = n, .x = y, .type = c.type }, t);
            try code.append(c.a, try m.e(.{ .br_if = .{ .label = l, .c = same } }));
        }
        try code.append(c.a, try m.br(default));
        var above: ?*Flow = null;
        var past: ?*Flow = null;
        for (s.cases, labels, 0..) |case, l, i| {
            const all = try m.block(l, code.items);
            code = .empty;
            try code.append(c.a, all);
            const f = try outer.fork(.{ .breaks = true });
            if (above) |g| try f.mergeBranch(g);
            f.break_label = breaks;
            c.flow = f;
            try c.statements(case.data.switch_case.statements, &code);
            const falls = !f.flags.terminates and !f.flags.breaks;
            above = if (falls) f else null;
            const may_break = f.flags.breaks or f.flags.may_break;
            f.flags.breaks = false;
            f.flags.may_break = false;
            if (may_break or (falls and i == s.cases.len - 1)) {
                if (past) |p| try p.inheritEither(p, f) else past = f;
            } else if (!falls) outer.mergeEffects(f);
        }
        c.flow = outer;
        if (default != breaks) {
            if (past) |p| try outer.inherit(p) else outer.flags.terminates = true;
        } else if (past) |p| try outer.mergeBranch(p);
        // As with asc, where a case ends in `return` or `continue` after a
        // `break` that is not always taken, `outer` is taken not to go on,
        // and what follows is left out.
        try out.append(c.a, try m.block(breaks, code.items));
    }

    // Expressions

    pub fn expression(c: *Converter, whole: *const Node, want: Type, given: How) E {
        var how = given;
        if (want == .void) how.drop = true;
        var node = whole;
        while (node.data == .parenthesized) node = node.data.parenthesized.expression;
        c.type = want;
        var x = switch (node.data) {
            .integer, .float => try c.number(node, want, false),
            .true, .false => bool_: {
                c.type = .bool;
                break :bool_ try c.m.int(@intFromBool(node.data == .true));
            },
            .identifier => try c.reference(node, want),
            .property_access => try c.member(node, want),
            .assertion => |s| switch (s.kind) {
                .prefix, .as => cast: {
                    const t = try c.typeOf(s.type.?) orelse break :cast try c.trap();
                    break :cast try c.expression(s.expression, t, .{ .explicit = true, .wrap = how.wrap, .drop = how.drop, .this = how.this, .static = how.static });
                },
                .non_null => nonnull: {
                    const y = try c.expression(s.expression, want.exceptVoid(), .{ .wrap = how.wrap, .drop = how.drop, .this = how.this, .static = how.static });
                    const t = c.type;
                    if (c.flow.isNonnull(y, t) or c.p.no_assert) {
                        c.type = t.nonNull();
                        break :nonnull y;
                    }
                    break :nonnull try objects.nonnull(c, y, t, node);
                },
                .@"const" => try c.not(node, "Const assertion"),
            },
            .binary => |b| try c.binary(node, b.operator, b.left, b.right, want, how),
            .unary_prefix => |u| try c.prefix(node, u.operator, u.operand, want),
            .unary_postfix => |u| try c.postfix(node, u.operator, u.operand, want),
            .ternary => |t| try c.ternary(t, want),
            .comma => |s| comma: {
                const n = s.expressions.len - 1;
                const code = try c.a.alloc(*const Expr, n);
                for (s.expressions[0..n], code) |e, *y| y.* = try c.expression(e, .void, implicitly);
                const last = try c.expression(s.expressions[n], want, how);
                break :comma try c.m.e(.{ .seq = .{ .code = code, .x = last } });
            },
            .call => |s| try c.call(node, s, want, how.drop),
            .element_access => |s| try c.element(node, s, how.drop),
            .string => |s| try objects.staticString(c, s),
            .template => |s| try objects.template(c, node, s),
            .regexp => regexp: {
                c.type = want;
                break :regexp try c.not(node, "Regular expressions");
            },
            .array => |s| try objects.array(c, node, s.elements, want, how),
            .object => |s| try objects.object(c, node, s, want),
            .function_expression => |*s| try objects.functionExpression(c, node, &s.declaration.data.function, want),
            .class_expression => try c.not(node, "Block-scoped class declarations or expressions"),
            .new => |s| try objects.new(c, node, s, want, how),
            .instance_of => |s| try objects.instanceOf(c, node, s),
            .this => try objects.this(c, node, how.this),
            .super => try objects.super(c, node),
            .null => null_: {
                c.type = if (want.isReference()) want.nullable() else .usize;
                break :null_ try c.m.int(0);
            },
            else => try c.not(node, "This expression"),
        };
        try c.noteType(node);
        // One never null goes where one that may be is wanted.
        if (c.type != want.nonNull() and (how.implicit or how.explicit)) x = try c.converted(x, c.type, want, how.explicit, node);
        return if (how.wrap) c.wrapped(x, c.type) else x;
    }

    fn noteType(c: *Converter, node: *const Node) Error!void {
        const got = try c.notes.getOrPut(c.a, node);
        if (got.found_existing) got.value_ptr.type = c.type else got.value_ptr.* = .{ .type = c.type };
    }

    /// What is of type `from` as of type `to`.
    pub fn converted(c: *Converter, x: *const Expr, from: Type, to: Type, explicit: bool, node: *const Node) E {
        const m = c.m;
        if (from == .void) {
            if (to == .void) return x;
            c.type = to;
            return c.fail(.type_is_not_assignable_to_type, node.range, &.{ "void", to.text() });
        }
        if (to == .void) {
            c.type = .void;
            return m.e(.{ .drop = x });
        }
        if (from.isReference() or to.isReference()) return c.reinterpreted(x, from, to, explicit, node);
        c.type = to;
        if (from.sameKind(to)) return x;
        if (!explicit and !from.assignable(to, false))
            c.report(.conversion_from_type_to_requires_an_explicit_cast, node.range, &.{ from.text(), to.text() });
        if (to == .bool and from.val() != .i32) return c.truth(x, from, node);
        const wide = to.val() == .i64;
        if (from.isFloat()) {
            if (to.isFloat()) return m.un(if (from == .f32) .f64_promote_f32 else .f32_demote_f64, x);
            // As asc by default: the nearest there is, 0 for no number.
            return m.un(if (from == .f32) switch (to.isSigned()) {
                true => if (wide) .i64_trunc_sat_f32_s else .i32_trunc_sat_f32_s,
                false => if (wide) .i64_trunc_sat_f32_u else .i32_trunc_sat_f32_u,
            } else switch (to.isSigned()) {
                true => if (wide) .i64_trunc_sat_f64_s else .i32_trunc_sat_f64_s,
                false => if (wide) .i64_trunc_sat_f64_u else .i32_trunc_sat_f64_u,
            }, x);
        }
        const signed = from.isSigned();
        if (to.isFloat()) {
            const op: ir.Op = if (from.val() == .i64) switch (to) {
                .f32 => if (signed) .f32_convert_i64_s else .f32_convert_i64_u,
                else => if (signed) .f64_convert_i64_s else .f64_convert_i64_u,
            } else switch (to) {
                .f32 => if (signed) .f32_convert_i32_s else .f32_convert_i32_u,
                else => if (signed) .f64_convert_i32_s else .f64_convert_i32_u,
            };
            return m.un(op, try c.wrapped(x, from));
        }
        if (from.val() == .i64) return if (wide) x else m.un(.i32_wrap_i64, x);
        if (wide) return m.un(if (signed) .i64_extend_i32_s else .i64_extend_i32_u, try c.wrapped(x, from));
        return if (from.size() < to.size()) c.wrapped(x, from) else x;
    }

    /// The same where either is a reference.
    fn reinterpreted(c: *Converter, x: *const Expr, given: Type, to: Type, explicit: bool, node: *const Node) E {
        var from = given;
        var y = x;
        if (c.flow.isNonnull(x, from)) {
            from = from.nonNull();
        } else if (explicit and from.isNullable() and !to.isNullable()) {
            if (!c.p.no_assert) y = try objects.nonnull(c, x, from, node);
            from = from.nonNull();
        }
        c.type = to;
        if (from.assignable(to, false)) return y;
        if (explicit and to.nonNull().assignable(from, false)) {
            if (!c.p.no_assert) y = try objects.downcast(c, y, from, to, node);
            c.type = to;
            return y;
        }
        return c.fail(.type_is_not_assignable_to_type, node.range, &.{ from.text(), to.text() });
    }

    /// `x` without what may be above its small type.
    pub fn wrapped(c: *Converter, x: *const Expr, t: Type) E {
        if (!c.canOverflow(x, t)) return x;
        return switch (t) {
            .bool => c.m.bin(.i32_ne, x, try c.m.int(0)),
            .i8 => c.m.un(.i32_extend8_s, x),
            .i16 => c.m.un(.i32_extend16_s, x),
            else => c.m.bin(.i32_and, x, try c.m.int(t.mask())),
        };
    }

    /// An i32 that is 0 only where `x` is false: 0 or no number.
    pub fn truth(c: *Converter, x: *const Expr, t: Type, node: *const Node) E {
        const m = c.m;
        return switch (t.val()) {
            .i32 => switch (t) {
                .void => none: {
                    c.report(.an_expression_of_type_cannot_be_tested_for_truthiness, node.range, &.{"void"});
                    break :none m.int(0);
                },
                .bool => x,
                else => c.wrapped(x, t),
            },
            .i64 => m.bin(.i64_ne, x, try m.e(.{ .i64 = 0 })),
            // Its bits without the sign, less one, below those of the
            // first that is no number.
            .f32 => m.bin(
                .i32_le_u,
                try m.bin(.i32_sub, try m.bin(.i32_shl, try m.un(.i32_reinterpret_f32, x), try m.int(1)), try m.int(2)),
                try m.int(@bitCast(@as(u32, 0xfefffffe))),
            ),
            .f64 => m.bin(
                .i64_le_u,
                try m.bin(
                    .i64_sub,
                    try m.bin(.i64_shl, try m.un(.i64_reinterpret_f64, x), try m.e(.{ .i64 = 1 })),
                    try m.e(.{ .i64 = 2 }),
                ),
                try m.e(.{ .i64 = @bitCast(@as(u64, 0xffdffffffffffffe)) }),
            ),
        };
    }

    /// A literal, `negative` where a minus stands before it.
    fn number(c: *Converter, node: *const Node, want: Type, negative: bool) E {
        if (node.data == .float) {
            const f = if (negative) -node.data.float else node.data.float;
            if (want == .f32) return c.m.e(.{ .f32 = @floatCast(f) });
            c.type = .f64;
            return c.m.num(f);
        }
        const digits = node.data.integer;
        const signed: i64 = @bitCast(digits);
        var v = signed;
        if (negative) {
            if (digits > 1 << 63) {
                c.report(.literal_does_not_fit_into_i64_or_u64_types, node.range, &.{c.file.tree.?.source[node.range.start - 1 .. node.range.end]});
            } else if (v == 0 and (want.isFloat() or want == .void)) {
                c.type = if (want == .f32) .f32 else .f64;
                return c.m.e(if (want == .f32) .{ .f32 = -0.0 } else .{ .f64 = -0.0 });
            }
            v = -%v;
        }
        const t = if (want.isFloat()) want else resolve.Resolver.integerFor(want, v);
        c.type = t;
        return c.m.e(switch (t.val()) {
            .i32 => .{ .i32 = @truncate(v) },
            .i64 => .{ .i64 = v },
            // As with asc, digits past the largest i64 make a negative one.
            .f32 => .{ .f32 = if (negative) -@as(f32, @floatFromInt(signed)) else @floatFromInt(signed) },
            .f64 => .{ .f64 = if (negative) -@as(f64, @floatFromInt(signed)) else @floatFromInt(signed) },
        });
    }

    /// What a name or member stands for, for whoever shows the source.
    fn noteTarget(c: *Converter, node: *const Node, on: Target) Error!void {
        const e = switch (on) {
            .local => |l| return c.note(node, .{ .type = l.type, .refers = .{ .local = l.name } }),
            .element => |e| e,
            .class => |k| k.prototype,
            .function => |f| f.element,
            .property => |x| x.element,
            .index => return,
        };
        try c.note(node, .{ .type = .void, .refers = if (e.file.library) .native else if (e.node) |n| .{ .declared = n } else .nothing });
    }

    fn localName(c: *Converter, l: *const Local) Error![]const u8 {
        const in = if (c.flow.source.function) |f|
            try f.self.internalName(c.a)
        else
            try std.fmt.allocPrint(c.a, "start:{s}", .{c.flow.source.scope.file.path});
        return std.fmt.allocPrint(c.a, "{s}~{s}", .{ in, l.name });
    }

    /// The value of a name.
    fn reference(c: *Converter, node: *const Node, want: Type) E {
        const m = c.m;
        // Its file runs before what is in it is used.
        try c.compileFile(c.file);
        const on = try c.p.resolver.lookupName(node, c.flow, c.space orelse c.flow.source.scope, true) orelse {
            if (c.type == .void) c.type = .i32;
            return c.trap();
        };
        try c.noteTarget(node, on);
        switch (on) {
            .local => |l| {
                c.type = l.type;
                if (l.pending) return c.fail(.variable_used_before_its_declaration, node.range, &.{try c.localName(l)});
                if (l.value) |v| return m.e(v);
                const i = l.index.?;
                const now = c.flow.local(i);
                if (!now.initialized) c.report(.variable_is_used_before_being_assigned, node.range, &.{l.name});
                if (now.nonnull) c.type = l.type.nonNull();
                if (l.of != c.flow.target) return c.not(node, "Closures");
                return m.get(i);
            },
            .element => |e| switch (e.what) {
                .global => return c.globalValue(e, node, want),
                .value => |*v| {
                    c.type = .i32;
                    if (!v.compiled) return c.fail(.a_member_initializer_in_a_enum_declaration_cannot_reference_members_declared_after_it_including_members_defined_in_other_enums, node.range, &.{});
                    return c.enumValue(v);
                },
                .function => return c.functionValue(e, node, c.flow.source.given),
                .other => |what| return c.not(node, what),
                else => {},
            },
            else => {},
        }
        return c.fail(.expression_does_not_compile_to_a_value_at_runtime, node.range, &.{});
    }

    pub fn enumValue(c: *Converter, v: *const program.EnumValue) E {
        c.type = .i32;
        return c.m.e(if (v.value) |x| .{ .i32 = x } else .{ .get_global = v.index });
    }

    fn globalValue(c: *Converter, e: *Element, node: *const Node, want: Type) E {
        const m = c.m;
        const g = &e.what.global;
        if (!try c.ready(e, node)) return c.trap();
        const t = g.type.?;
        c.type = t;
        if (e.decorators.contains(.builtin)) {
            const v: ?f64 = if (std.mem.eql(u8, e.name, "NaN")) std.math.nan(f64) else if (std.mem.eql(u8, e.name, "Infinity")) std.math.inf(f64) else null;
            if (v) |x| {
                c.type = if (want == .f32) .f32 else .f64;
                return m.e(if (want == .f32) .{ .f32 = @floatCast(x) } else .{ .f64 = x });
            }
            if (std.mem.eql(u8, e.name, "__rtti_base")) c.made.uses_rtti = true;
        }
        const x = try m.e(g.value orelse .{ .get_global = g.index });
        if (g.value == null and e.flags.definitely_assigned and t.isReference() and !t.isNullable()) return objects.nonnull(c, x, t, node);
        return x;
    }

    /// A function used as a value: the address of its object.
    fn functionValue(c: *Converter, e: *Element, node: *const Node, given: *const Given) E {
        if (e.what.function.generic()) {
            c.report(.type_argument_expected, node.range, &.{});
            return c.fail(.expression_does_not_compile_to_a_value_at_runtime, node.range, &.{});
        }
        const f = try c.p.resolver.function(e, null, try given.clone(c.a), true) orelse return c.trap();
        if (!try c.function(f)) return c.trap();
        c.type = f.signature.asType();
        if (e.decorators.contains(.builtin)) return c.not(node, "First-class built-ins");
        return c.m.int(try objects.functionObject(c, f));
    }

    /// The value of `x.name`.
    fn member(c: *Converter, node: *const Node, want: Type) E {
        try c.compileFile(c.file);
        const r = &c.p.resolver;
        const on = try r.lookup(node, c.flow, want, true) orelse return c.trap();
        const this = r.this;
        try c.noteTarget(node, on);
        switch (on) {
            .element => |e| switch (e.what) {
                .global => return c.globalValue(e, node, want),
                .value => |*v| {
                    try c.enumeration(e.parent.?);
                    return c.enumValue(v);
                },
                .property => return c.read(try r.property(e, true) orelse return c.trap(), this, node),
                .function => return c.functionValue(e, node, &.empty),
                .other => |what| return c.not(node, what),
                else => {},
            },
            .property => |x| return c.read(x, this, node),
            else => {},
        }
        return c.fail(.expression_does_not_compile_to_a_value_at_runtime, node.range, &.{});
    }

    /// The value of a property of `this`, by its getter.
    fn read(c: *Converter, x: *program.Property, this: ?*const Node, node: *const Node) E {
        if (x.isField() and c.inConstructor() and this.?.data == .this and !c.flow.fields.contains(x) and !x.element.flags.definitely_assigned)
            c.report(.property_is_used_before_being_assigned, node.range, &.{try x.element.internalName(c.a)});
        const g = x.getter orelse return c.trap();
        const on = if (g.element.flags.instance) try c.expression(this.?, g.signature.this.?, .{ .implicit = true, .this = true }) else null;
        return c.callWith(g, &.{}, node, on, false);
    }

    pub fn inConstructor(c: *const Converter) bool {
        return if (c.flow.source.function) |f| f.element.flags.constructor else false;
    }

    /// The value of `x[i]`.
    fn element(c: *Converter, node: *const Node, s: @FieldType(Node.Data, "element_access"), drop: bool) E {
        const r = &c.p.resolver;
        if (try r.lookup(s.expression, c.flow, .auto, false)) |on| if (on == .element and on.element.what == .@"enum") {
            const x = try c.expression(s.element, .i32, implicitly);
            const f = try objects.enumNames(c, on.element, node);
            c.type = try r.string();
            return c.m.call(.{ .func = f orelse return c.trap() }, &.{x});
        };
        const t = try r.expression(s.expression, c.flow, .auto, true) orelse return c.trap();
        if (try r.wrapper(t)) |k| if (k.operator(.@"[]", c.flow.flags.unchecked)) |f| {
            const this = try c.expression(s.expression, f.signature.this.?, implicitly);
            return c.callWith(f, &.{s.element}, node, this, drop);
        };
        return c.fail(.index_signature_is_missing_in_type, s.expression.range, &.{t.text()});
    }

    // Assignments

    /// What stands left of a `=`.
    const Place = struct {
        on: Target,
        this: ?*const Node,
        index: ?*const Node,
    };

    fn place(c: *Converter, node: *const Node) Error!?Place {
        const r = &c.p.resolver;
        const on = try r.lookup(node, c.flow, .auto, true) orelse return null;
        try c.noteTarget(node, on);
        return .{ .on = on, .this = r.this, .index = r.index };
    }

    fn nameOfTarget(c: *Converter, on: Target) Error![]const u8 {
        return switch (on) {
            .local => |l| c.localName(l),
            else => c.p.resolver.targetName(on),
        };
    }

    fn assignment(c: *Converter, left: *const Node, right: *const Node, want: Type) E {
        var to = try c.place(left) orelse return c.trap();
        const range = left.range;
        if (to.on == .element and to.on.element.what == .property) to.on = .{ .property = try c.p.resolver.property(to.on.element, true) orelse return c.trap() };
        var t: Type = switch (to.on) {
            .local => |l| local: {
                if (l.of != null and l.of != c.flow.target) return c.not(left, "Closures");
                if (l.pending) return c.fail(.variable_used_before_its_declaration, range, &.{try c.localName(l)});
                break :local l.type;
            },
            .property => |x| property: {
                const s = x.setter orelse
                    return c.fail(.cannot_assign_to_because_it_is_a_constant_or_a_read_only_property, range, &.{try c.nameOfTarget(to.on)});
                break :property s.signature.params[0];
            },
            .index => |k| index: {
                const unchecked = c.flow.flags.unchecked;
                const s = k.operator(.@"[]=", unchecked) orelse return c.fail(
                    if (k.operator(.@"[]", unchecked) == null) .index_signature_is_missing_in_type else .index_signature_in_type_only_permits_reading,
                    range,
                    &.{try k.self.internalName(c.a)},
                );
                break :index s.signature.params[1];
            },
            .element => |e| if (e.what == .global) global: {
                if (!try c.ready(e, left)) return c.trap();
                break :global e.what.global.type.?;
            } else null,
            else => null,
        } orelse return c.fail(.cannot_assign_to_because_it_is_a_constant_or_a_read_only_property, range, &.{try c.nameOfTarget(to.on)});
        const x = try c.expression(right, t, .{});
        const from = c.type;
        if (t.isNullable() and c.flow.isNonnull(x, from)) t = t.nonNull();
        return c.assign(to, try c.converted(x, from, t, false, right), t, right, want != .void);
    }

    /// `x`, of type `t`, the place's or one as large, put there. `keep`:
    /// with it for a value. `from`: where it came from, for problems.
    fn assign(c: *Converter, to: Place, x: *const Expr, t: Type, from: *const Node, keep: bool) E {
        const m = c.m;
        const fixed: Code = .cannot_assign_to_because_it_is_a_constant_or_a_read_only_property;
        switch (to.on) {
            .local => |l| {
                if (l.index == null or c.flow.local(l.index.?).constant) {
                    c.type = if (keep) l.type else .void;
                    return c.fail(fixed, from.range, &.{try c.localName(l)});
                }
                return c.assignLocal(l, x, t, keep);
            },
            .element => |e| switch (e.what) {
                .global => |*g| {
                    if (!try c.ready(e, from)) return c.trap();
                    c.type = if (keep) g.type.? else .void;
                    if (g.constant) return c.fail(fixed, from.range, &.{try e.internalName(c.a)});
                    const set = try m.e(.{ .set_global = .{ .global = g.index, .x = try c.wrapped(x, g.type.?) } });
                    if (!keep) return set;
                    return m.e(.{ .seq = .{ .code = try m.list(&.{set}), .x = try m.e(.{ .get_global = g.index }) } });
                },
                .property => {
                    var again = to;
                    again.on = .{ .property = try c.p.resolver.property(e, true) orelse return c.trap() };
                    return c.assign(again, x, t, from, keep);
                },
                else => {},
            },
            .property => |p| {
                if (p.isField()) {
                    if (p.element.flags.readonly and (!c.inConstructor() or p.element.what.property.initializer() != null))
                        return c.fail(fixed, from.range, &.{try p.element.internalName(c.a)});
                    if (c.inConstructor() and to.this.?.data == .this) try c.flow.fields.put(c.a, p, {});
                }
                const s = p.setter orelse return c.fail(fixed, from.range, &.{try p.element.internalName(c.a)});
                var args: [2]*const Expr = undefined;
                const n: usize = @intFromBool(p.element.flags.instance);
                if (n == 1) args[0] = try c.expression(to.this.?, s.signature.this.?, .{ .implicit = true, .this = true });
                if (!keep) {
                    args[n] = x;
                    return c.callOf(s, args[0 .. n + 1], from, false);
                }
                const held = try c.flow.temp(t);
                args[n] = try c.tee(held, x);
                const set = try c.callOf(s, args[0 .. n + 1], from, false);
                c.type = t;
                return m.e(.{ .seq = .{ .code = try m.list(&.{set}), .x = try m.get(held) } });
            },
            .index => |k| {
                const name = try k.self.internalName(c.a);
                const unchecked = c.flow.flags.unchecked;
                const g = k.operator(.@"[]", unchecked) orelse return c.fail(.index_signature_is_missing_in_type, from.range, &.{name});
                const s = k.operator(.@"[]=", unchecked) orelse {
                    c.type = if (keep) g.signature.result else .void;
                    return c.fail(.index_signature_in_type_only_permits_reading, from.range, &.{name});
                };
                const this = try c.expression(to.this.?, k.asType(), .{ .implicit = true, .this = true });
                const i = s.signature.params[0];
                if (!i.eql(g.signature.params[0])) {
                    c.type = if (keep) g.signature.result else .void;
                    try c.p.report(g.element.file, .index_signature_accessors_in_type_differ_in_types, g.element.signatureRange(), &.{name});
                    return c.trap();
                }
                const at = try c.expression(to.index.?, i, implicitly);
                if (!keep) return c.callOf(s, &.{ this, at, x }, from, false);
                const on = try c.flow.temp(k.asType());
                const at_ = try c.flow.temp(c.type);
                const set = try c.callOf(s, &.{
                    try c.tee(on, this),
                    try c.tee(at_, at),
                    x,
                }, from, false);
                const get = try c.callOf(g, &.{ try m.get(on), try m.get(at_) }, from, false);
                return m.e(.{ .seq = .{ .code = try m.list(&.{set}), .x = get } });
            },
            else => {},
        }
        return c.fail(.the_target_of_an_assignment_must_be_a_variable_or_a_property_access, from.range, &.{});
    }

    pub fn assignLocal(c: *Converter, l: *const Local, x: *const Expr, t: Type, keep: bool) E {
        const i = l.index.?;
        var flags = c.flow.local(i);
        flags.initialized = true;
        if (l.type.isNullable()) flags.nonnull = !t.isNullable() or c.flow.isNonnull(x, l.type);
        if (l.type.isSmall()) flags.wrapped = !c.canOverflow(x, l.type);
        try c.flow.setLocal(i, flags);
        c.type = if (keep) l.type else .void;
        return if (keep) c.tee(i, x) else c.put(i, x);
    }

    // Operators

    const Operand = struct { node: *const Node, x: *const Expr, type: Type };

    fn operand(c: *Converter, node: *const Node, want: Type, how: How) Error!Operand {
        const x = try c.expression(node, want, how);
        return .{ .node = node, .x = x, .type = c.type };
    }

    /// Both as the type common to them; null: there is none, reported.
    fn alike(c: *Converter, node: *const Node, op: Kind, l: *Operand, r: *Operand, want: Type, of: enum { any, numbers, integers }) Error!?Type {
        const signs = op == .@"<" or op == .@">" or op == .@"<=" or op == .@">=";
        const t = if (l.type == .void or r.type == .void) null else Type.common(l.type, r.type, want, signs);
        if (t == null or (of == .numbers and !t.?.isNumber()) or (of == .integers and !t.?.isInteger())) {
            c.report(.operator_cannot_be_applied_to_types_and, node.range, &.{ @tagName(op), l.type.text(), r.type.text() });
            c.type = want;
            return null;
        }
        l.x = try c.converted(l.x, l.type, t.?, false, l.node);
        r.x = try c.converted(r.x, r.type, t.?, false, r.node);
        return t;
    }

    /// `==`, `!=` and their longer forms, which are the same.
    fn equal(c: *Converter, node: *const Node, op: Kind, left: Operand, right: Operand, want: Type) E {
        var l = left;
        var r = right;
        const o = Operator.binary(op).?;
        const f = try c.p.resolver.overload(l.type, o);
        const g = try c.p.resolver.overload(r.type, o);
        if (f != null and g != null and f != g) {
            c.report(.ambiguous_operator_overload_conflicting_overloads, node.range, &.{ @tagName(op), try f.?.self.internalName(c.a), try g.?.self.internalName(c.a) });
            c.type = want;
            return c.trap();
        }
        if (f orelse g) |h| {
            const one_ = if (f != null) l else r;
            const two = if (f != null) r else l;
            const s = h.signature;
            const n: usize = @intFromBool(!h.element.flags.instance);
            const x = try c.converted(one_.x, one_.type, if (n == 0) s.this.? else s.params[0], false, one_.node);
            return c.callOf(h, &.{ x, try c.converted(two.x, two.type, s.params[n], false, two.node) }, node, false);
        }
        const t = try c.alike(node, op, &l, &r, want, .any) orelse return c.trap();
        c.type = .bool;
        return c.compute(if (op == .@"==" or op == .@"===") .eq else .ne, l.x, r.x, t);
    }

    fn compare(c: *Converter, node: *const Node, op: Kind, left: *const Node, right: *const Node, want: Type) E {
        var l = try c.operand(left, want, .{});
        if (try c.p.resolver.overload(l.type, Operator.binary(op).?)) |f| return c.overloaded(f, l, right, node);
        var r = try c.operand(right, l.type, .{});
        const t = try c.alike(node, op, &l, &r, want, .numbers) orelse return c.trap();
        c.type = .bool;
        return c.compute(switch (op) {
            .@"<" => .lt,
            .@">" => .gt,
            .@"<=" => .le,
            else => .ge,
        }, l.x, r.x, t);
    }

    /// An operator of a class's own.
    fn overloaded(c: *Converter, f: *Function, l: Operand, right: *const Node, node: *const Node) E {
        const s = f.signature;
        const n: usize = @intFromBool(!f.element.flags.instance);
        const x = try c.converted(l.x, l.type, if (n == 0) s.this.? else s.params[0], false, l.node);
        const y = try c.expression(right, s.params[n], implicitly);
        return c.callOf(f, &.{ x, y }, node, false);
    }

    pub const Compute = enum { add, sub, mul, div, rem, @"and", @"or", xor, shl, shr, shr_u, eq, ne, lt, gt, le, ge, pow };

    /// Two of type `t`, put together. Where what is above a small type
    /// matters it is taken away first.
    pub fn compute(c: *Converter, what: Compute, left: *const Expr, right: *const Expr, t: Type) E {
        const m = c.m;
        var l = left;
        var r = right;
        if (t.isSmall()) switch (what) {
            .div, .rem, .eq, .ne, .lt, .gt, .le, .ge => {
                l = try c.wrapped(l, t);
                r = try c.wrapped(r, t);
            },
            .shl, .shr, .shr_u => {
                if (t == .bool) return l;
                if (what != .shl) l = try c.wrapped(l, t);
                r = try m.bin(.i32_and, r, try m.int(t.size() - 1));
            },
            else => {},
        };
        const op: ir.Op = switch (t.val()) {
            inline .i32, .i64 => |v| switch (what) {
                .pow => unreachable,
                inline .add, .sub, .mul, .@"and", .@"or", .xor, .shl, .shr_u, .eq, .ne => |w| @field(ir.Op, @tagName(v) ++ "_" ++ @tagName(w)),
                inline else => |w| if (t.isSigned()) @field(ir.Op, @tagName(v) ++ "_" ++ @tagName(w) ++ "_s") else @field(ir.Op, @tagName(v) ++ "_" ++ @tagName(w) ++ "_u"),
            },
            inline .f32, .f64 => |v| switch (what) {
                inline .add, .sub, .mul, .div, .eq, .ne, .lt, .gt, .le, .ge => |w| @field(ir.Op, @tagName(v) ++ "_" ++ @tagName(w)),
                else => unreachable,
            },
        };
        return m.bin(op, l, r);
    }

    fn binary(c: *Converter, node: *const Node, op: Kind, left: *const Node, right: *const Node, want: Type, how: How) E {
        const what: Compute, const compound: bool = switch (op) {
            .@"<", .@">", .@"<=", .@">=" => return c.compare(node, op, left, right, want),
            .@"==", .@"===", .@"!=", .@"!==" => {
                const l = try c.operand(left, want, .{});
                const r = try c.operand(right, l.type, .{});
                return c.equal(node, op, l, r, want);
            },
            .@"=" => {
                return c.assignment(left, right, want);
            },
            .@"&&", .@"||" => return c.logical(node, op, left, right, want, how),
            .in => {
                c.type = .bool;
                return c.not(node, "'in' operator");
            },
            .@"**" => .{ .pow, false },
            .@"**=" => .{ .pow, true },
            .@"+" => .{ .add, false },
            .@"+=" => .{ .add, true },
            .@"-" => .{ .sub, false },
            .@"-=" => .{ .sub, true },
            .@"*" => .{ .mul, false },
            .@"*=" => .{ .mul, true },
            .@"/" => .{ .div, false },
            .@"/=" => .{ .div, true },
            .@"%" => .{ .rem, false },
            .@"%=" => .{ .rem, true },
            .@"&" => .{ .@"and", false },
            .@"&=" => .{ .@"and", true },
            .@"|" => .{ .@"or", false },
            .@"|=" => .{ .@"or", true },
            .@"^" => .{ .xor, false },
            .@"^=" => .{ .xor, true },
            .@"<<" => .{ .shl, false },
            .@"<<=" => .{ .shl, true },
            .@">>" => .{ .shr, false },
            .@">>=" => .{ .shr, true },
            .@">>>" => .{ .shr_u, false },
            .@">>>=" => .{ .shr_u, true },
            else => return c.not(node, "This operator"),
        };
        const bits = switch (what) {
            .@"and", .@"or", .xor, .shl, .shr, .shr_u => true,
            else => false,
        };
        const shifts = what == .shl or what == .shr or what == .shr_u;
        var l = try c.operand(left, if (bits) want.integer() else want, .{});
        const t = if (try c.p.resolver.overload(l.type, Operator.binary(op).?)) |f| t: {
            l.x = try c.overloaded(f, l, right, node);
            break :t c.type;
        } else if (compound or shifts) t: {
            if (if (bits) !l.type.isInteger() else !l.type.isNumber()) {
                const name = @tagName(op);
                return c.fail(.the_operator_cannot_be_applied_to_type, node.range, &.{ if (compound) name[0 .. name.len - 1] else name, l.type.text() });
            }
            const r = try c.operand(right, l.type, implicitly);
            l.x = try c.operate(what, l.x, r.x, r.type);
            break :t c.type;
        } else t: {
            var r = try c.operand(right, l.type, .{});
            const t = try c.alike(node, op, &l, &r, want, if (bits) .integers else .numbers) orelse return c.trap();
            l.x = try c.operate(what, l.x, r.x, t);
            break :t c.type;
        };
        c.type = t;
        if (!compound) return l.x;
        const to = try c.place(left) orelse return c.trap();
        const known = try c.p.resolver.typeOfTarget(to.on) orelse .void;
        if (!t.strictlyAssignable(known)) return c.fail(.type_is_not_assignable_to_type, node.range, &.{ t.text(), known.text() });
        return c.assign(to, l.x, t, right, want != .void);
    }

    /// `compute`, or a call where Wasm has nothing for it.
    fn operate(c: *Converter, what: Compute, x: *const Expr, y: *const Expr, t: Type) E {
        const m = c.m;
        c.type = t;
        if (what == .pow and t == .bool)
            return m.e(.{ .select = .{ .x = try m.int(1), .y = x, .c = try m.bin(.i32_eq, y, try m.int(0)) } });
        if (what != .pow and !(what == .rem and t.isFloat())) return c.compute(what, x, y, t);
        const e = (if (t.isFloat())
            (try c.p.global(if (t == .f32) "Mathf" else "Math")).?.member(if (what == .pow) "pow" else "mod")
        else
            try c.p.global(if (t.val() == .i64) "ipow64" else "ipow32")).?;
        const args = try m.list(&.{ try c.wrapped(x, t), try c.wrapped(y, t) });
        const f = (try c.p.resolver.function(e, null, .empty, true)).?;
        const z = try c.callOf(f, args, f.node.name, false);
        return c.wrapped(z, t);
    }

    /// `&&`: the left if it is false, else the right; `||` the other way.
    fn logical(c: *Converter, node: *const Node, op: Kind, left: *const Node, right: *const Node, want: Type, how: How) E {
        const m = c.m;
        const f = c.flow;
        const both = op == .@"&&";
        const pass: How = .{ .wrap = how.wrap };
        var l = try c.operand(left, want.exceptVoid(), pass);
        const right_flow = if (both) try f.forkThen(l.x, .{}, c) else try f.forkElse(l.x, c);
        c.flow = right_flow;
        if (want == .bool or want == .void) {
            defer c.flow = f;
            const x = try c.truth(l.x, l.type, left);
            const known = c.decided(x);
            defer c.type = .bool;
            // The right is never looked at.
            if (known == !both) return x;
            const r = try c.operand(right, l.type, pass);
            const y = try c.truth(r.x, r.type, right);
            if (known == both) {
                try f.inherit(right_flow);
                return y;
            }
            const short = try m.int(@intFromBool(!both));
            const z = try m.e(.{ .pick = .{ .type = .i32, .c = x, .x = if (both) y else short, .y = if (both) short else y } });
            try c.join(f, right_flow, z, both);
            return z;
        }
        var r = try c.operand(right, l.type, pass);
        const possibly_null = l.type.isNullable() and r.type.isNullable();
        const t = try c.alike(node, op, &l, &r, want, .any) orelse {
            // As with asc, what follows is taken as if it were the right side.
            return c.trap();
        };
        defer c.flow = f;
        if (fold.run(l.x, c.globals.items)) |v| l.x = try m.e(v);
        const x = try c.truth(l.x, t, left);
        const z = if (c.decided(x)) |known| (if (known == both) r.x else l.x) else z: {
            var test_ = x;
            const again = switch (l.x.*) {
                .get, .get_global => try c.copy(l.x),
                else => again: {
                    const i = try f.temp(t);
                    try f.setLocal(i, .{ .wrapped = !f.canOverflow(l.x, t, c), .nonnull = f.isNonnull(l.x, t) });
                    test_ = try c.truth(try c.tee(i, l.x), t, left);
                    break :again try m.get(i);
                },
            };
            break :z try m.e(.{ .pick = .{ .type = t.val(), .c = test_, .x = if (both) r.x else again, .y = if (both) again else r.x } });
        };
        try c.join(f, right_flow, z, both);
        c.type = if (both or possibly_null) t else t.nonNull();
        return z;
    }

    /// The right of `&&` or `||` may have run; for sure where the whole,
    /// `z`, is true, or false.
    fn join(c: *Converter, f: *Flow, right: *Flow, z: *const Expr, when_true: bool) Error!void {
        try f.mergeBranch(right);
        try (if (when_true) &f.if_true else &f.if_false).put(c.a, z, right);
    }

    fn ternary(c: *Converter, t: @FieldType(Node.Data, "ternary"), want: Type) E {
        const m = c.m;
        const cond = try c.condition(t.condition);
        if (cond.known) |yes| {
            var code: List = .empty;
            try c.dropped(cond.x, &code);
            const x = try c.expression(if (yes) t.if_true else t.if_false, want, .{});
            if (code.items.len == 0) return x;
            return m.e(.{ .seq = .{ .code = code.items, .x = x } });
        }
        const f = c.flow;
        const then = try f.forkThen(cond.made, .{}, c);
        c.flow = then;
        var x = try c.operand(t.if_true, want, .{});
        const other = try f.forkElse(cond.made, c);
        c.flow = other;
        var y = try c.operand(t.if_false, if (want == .auto) x.type else want, .{});
        if (want == .void) {
            defer c.flow = f;
            c.flow = then;
            x.x = try c.converted(x.x, x.type, .void, false, t.if_true);
            c.flow = other;
            y.x = try c.converted(y.x, y.type, .void, false, t.if_false);
            try f.inheritEither(then, other);
            c.type = .void;
            return m.whenElse(cond.x, &.{x.x}, &.{y.x});
        }
        const all = (if (x.type == .void or y.type == .void) null else Type.common(x.type, y.type, want, false)) orelse {
            // As with asc, what follows is taken as if it were the second.
            c.type = want;
            return c.fail(.type_is_not_assignable_to_type, t.if_false.range, &.{ y.type.text(), x.type.text() });
        };
        defer c.flow = f;
        // What is known of the locals each reads is known where it is.
        c.flow = then;
        x.x = try c.converted(x.x, x.type, all, false, t.if_true);
        c.flow = other;
        y.x = try c.converted(y.x, y.type, all, false, t.if_false);
        try f.inheritEither(then, other);
        c.type = all;
        return m.e(.{ .pick = .{ .type = all.val(), .c = cond.x, .x = x.x, .y = y.x } });
    }

    fn one(c: *Converter, t: Type) E {
        return c.m.e(switch (t.val()) {
            inline else => |v| @unionInit(Expr, @tagName(v), 1),
        });
    }

    fn prefix(c: *Converter, node: *const Node, op: Kind, on: *const Node, want: Type) E {
        const m = c.m;
        const name = @tagName(op);
        if (op == .@"-" and (on.data == .integer or on.data == .float)) return c.number(on, want, true);
        const x = switch (op) {
            .@"+", .@"-", .@"!", .@"++", .@"--" => try c.expression(on, want.exceptVoid(), .{}),
            .@"~" => try c.expression(on, if (want == .void) .i32 else if (want.isFloat()) .i64 else want, .{}),
            .typeof => return objects.typeOf(c, on),
            else => return c.not(node, if (op == .@"...") "Spread operator" else "This operator"),
        };
        const t = c.type;
        const overload = try c.p.resolver.overload(t, Operator.prefix(op).?);
        const compound = op == .@"++" or op == .@"--";
        if (overload) |f| if (!compound) return c.callOf(f, &.{x}, node, false);
        if (op == .@"!") {
            const y = try c.truth(x, t, on);
            c.type = .bool;
            return m.un(.i32_eqz, y);
        }
        if (!t.isNumber() and overload == null) return c.fail(.the_operator_cannot_be_applied_to_type, node.range, &.{ name, t.text() });
        switch (op) {
            .@"+" => return x,
            .@"-" => return switch (t.val()) {
                .f32 => m.un(.f32_neg, x),
                .f64 => m.un(.f64_neg, x),
                else => |v| c.compute(.sub, try m.e(v.zero()), x, t),
            },
            .@"~" => {
                const y = try c.converted(x, t, t.integer(), false, on);
                const u = c.type;
                return c.compute(.xor, y, try m.e(if (u.val() == .i64) .{ .i64 = -1 } else .{ .i32 = -1 }), u);
            },
            else => {
                const y = if (overload) |f|
                    try c.callOf(f, &.{x}, node, false)
                else
                    try c.compute(if (op == .@"++") .add else .sub, x, try c.one(t), t);
                // As with asc, one marked `static` changes nothing itself.
                if (overload) |f| if (!f.element.flags.instance) return y;
                const u = c.type;
                const to = try c.place(on) orelse return c.trap();
                return c.assign(to, y, u, on, want != .void);
            },
        }
    }

    /// `x++`: what it was, where that is wanted.
    fn postfix(c: *Converter, node: *const Node, op: Kind, on: *const Node, want: Type) E {
        const m = c.m;
        const x = try c.expression(on, want.exceptVoid(), .{});
        const t = c.type;
        const keep = want != .void;
        const overload = try c.p.resolver.overload(t, Operator.postfix(op).?);
        if (overload) |f| if (!f.element.flags.instance) return c.callOf(f, &.{x}, node, false);
        const was = if (keep) try c.flow.temp(t) else 0;
        const from = if (keep) try c.tee(was, x) else x;
        const y = if (overload) |f|
            try c.callOf(f, &.{from}, node, false)
        else if (!t.isNumber())
            return c.fail(.the_operator_cannot_be_applied_to_type, node.range, &.{ @tagName(op), t.text() })
        else
            try c.compute(if (op == .@"++") .add else .sub, from, try c.one(t), t);
        const u = c.type;
        const to = try c.place(on) orelse return c.trap();
        const set = try c.assign(to, y, u, on, false);
        if (!keep) return set;
        c.type = t;
        return m.e(.{ .seq = .{ .code = try m.list(&.{set}), .x = try m.get(was) } });
    }

    // Calls

    fn call(c: *Converter, node: *const Node, s: @FieldType(Node.Data, "call"), want: Type, drop: bool) E {
        if (s.callee.data == .super) return objects.superCall(c, node, s);
        const r = &c.p.resolver;
        const on = try r.lookup(s.callee, c.flow, .auto, true) orelse return c.trap();
        const this = r.this;
        var name = s.callee;
        while (name.data == .parenthesized) name = name.data.parenthesized.expression;
        try c.noteTarget(name, on);
        const f = switch (on) {
            .element => |e| switch (e.what) {
                .function => f: {
                    if (e.decorators.contains(.builtin)) return builtins.call(c, e, this, node, want);
                    break :f try r.inferCall(node, e, c.flow, true) orelse return c.trap();
                },
                .other => |what| return c.not(s.callee, what),
                else => null,
            },
            .function => |f| f,
            else => null,
        } orelse {
            const x = try c.expression(s.callee, .auto, .{});
            if (c.type.signature()) |to| return c.callIndirect(to, x, s.arguments, node, null, want == .void);
            return c.fail(.cannot_invoke_an_expression_whose_type_lacks_a_call_signature, node.range, &.{c.type.text()});
        };
        if (c.notes.getPtr(name)) |known| known.type = f.signature.result;
        const on_ = if (f.element.flags.instance) try c.expression(this.?, f.signature.this.?, .{ .implicit = true, .this = true }) else null;
        return c.callWith(f, s.arguments, node, on_, drop);
    }

    /// Whether so many arguments are right.
    pub fn takes(c: *Converter, s: *const Signature, given: usize, this: bool, node: *const Node) Error!bool {
        if (this != (s.this != null)) {
            c.report(.the_this_types_of_each_signature_are_incompatible, node.range, &.{});
            return false;
        }
        if (given >= s.required and (given <= s.params.len or s.rest)) return true;
        const few = given < s.required;
        c.report(
            if (few and s.required < s.params.len) .expected_at_least_arguments_but_got else .expected_arguments_but_got,
            node.range,
            &.{ try c.count(if (few) s.required else s.params.len), try c.count(given) },
        );
        return false;
    }

    /// The last parameter's, where it takes all that are left, as one.
    fn rested(c: *Converter, s: *const Signature, args: []const *Node) Error![]const *const Node {
        const n = s.params.len;
        if (!s.rest or args.len < n) {
            const same = try c.a.alloc(*const Node, args.len);
            for (args, same) |x, *y| y.* = x;
            return same;
        }
        const out = try c.a.alloc(*const Node, n);
        for (args[0 .. n - 1], out[0 .. n - 1]) |x, *y| y.* = x;
        const rest = args[n - 1 ..];
        const all = try c.a.create(Node);
        all.* = .{ .range = rest[0].range.join(rest[rest.len - 1].range), .data = .{ .array = .{ .elements = rest } } };
        out[n - 1] = all;
        return out;
    }

    /// A call written at `node` with these arguments. `this`: what it is
    /// a method of.
    pub fn callWith(c: *Converter, f: *Function, written: []const *Node, node: *const Node, this: ?*const Expr, drop: bool) E {
        const s = f.signature;
        if (!try c.takes(s, written.len, this != null, node)) {
            c.type = s.result;
            return c.trap();
        }
        const given = try c.rested(s, written);
        if (c.inConstructor() and accessOn(node, .this)) try objects.checkFields(c, c.flow.source.function.?.element.class().?);
        const n: usize = @intFromBool(this != null);
        const args = try c.a.alloc(*const Expr, n + given.len);
        if (this) |x| args[0] = x;
        for (given, args[n..], s.params[0..given.len]) |x, *y, t| y.* = try c.expression(x, t, implicitly);
        return c.callOf(f, args, node, drop);
    }

    /// Whether it is `this.x` or `super.x`, or a call of one.
    fn accessOn(whole: *const Node, comptime what: std.meta.Tag(Node.Data)) bool {
        const node = if (whole.data == .call) whole.data.call.callee else whole;
        return node.data == .property_access and node.data.property_access.expression.data == what;
    }

    /// A call of `f` with so many of its arguments, `this` first.
    pub fn callOf(c: *Converter, f: *Function, given: []const *const Expr, node: *const Node, drop: bool) E {
        const m = c.m;
        const s = f.signature;
        const overridden = f.element.flags.overridden or f.element.what.function.overrides.count() > 0;
        const through_super = accessOn(node, .super);
        if ((f.element.decorators.contains(.@"inline") or c.flow.flags.inlines) and (!overridden or through_super) and std.mem.indexOfScalar(*const Function, c.inlining.items, f) == null)
            return c.inlined(f, given);
        const n: usize = @intFromBool(s.this != null);
        if (!try c.function(f)) return c.trap();
        const args = try c.a.alloc(*const Expr, n + s.params.len);
        @memcpy(args[0..given.len], given);
        // Those left out: their initializers where these are constants,
        // else filled in by a function between.
        const written = given.len - n;
        var constants = true;
        const outer = c.file;
        c.file = f.element.file;
        const parameters = f.parameters();
        for (written..s.params.len) |i| {
            const t = s.params[i];
            args[n + i] = (if (i < parameters.len) (if (parameters[i].data.parameter.initializer) |x| try c.constantArgument(f, x, t) else null) else null) orelse zero: {
                constants = false;
                break :zero try m.e(t.val().zero());
            };
        }
        c.file = outer;
        if (!constants and !f.imported) {
            const to = try c.filling(f);
            const set = try m.e(.{ .set_global = .{ .global = try c.argumentsGlobal(), .x = try m.int(@intCast(written)) } });
            // Last, after what the others do.
            const last = &args[args.len - 1];
            last.* = try m.e(.{ .seq = .{ .code = try m.list(&.{set}), .x = last.* } });
            try c.holdArguments(s, args);
            to.flow.?.flags = if (f.flow) |flow| flow.flags else .{};
            // As with asc, only here, and before a cast has its value: so
            // `<i32>f();` is a problem.
            if (drop and s.result != .void) {
                c.type = .void;
                return m.e(.{ .drop = try m.call(to.callee(), args) });
            }
            c.type = s.result;
            return m.e(.{ .call = .{ .f = to.callee(), .args = args } });
        }
        const to = if (overridden and !through_super) try objects.chooser(c, f) else f;
        c.type = s.result;
        try c.holdArguments(s, args);
        return m.e(.{ .call = .{ .f = to.callee(), .args = args } });
    }

    /// A call of a function that is a value.
    pub fn callIndirect(c: *Converter, s: *const Signature, f: *const Expr, written: []const *Node, node: *const Node, this: ?*const Expr, drop: bool) E {
        _ = drop;
        const m = c.m;
        if (!try c.takes(s, written.len, this != null, node)) return c.trap();
        const given = try c.rested(s, written);
        const n: usize = @intFromBool(this != null);
        const args = try c.a.alloc(*const Expr, n + s.params.len);
        if (this) |x| args[0] = x;
        for (s.params, args[n..], 0..) |t, *y, i| y.* = if (i < given.len) try c.expression(given[i], t, implicitly) else try m.e(t.val().zero());
        // It is worked out before the arguments, where that matters.
        const plain = for (args) |x| {
            if (!fold.trivial(x)) break false;
        } else !fold.setsGlobal(f);
        var at = f;
        var set: ?*const Expr = null;
        if (!plain) {
            const held = try c.flow.temp(.usize);
            set = try m.set(held, if (c.p.runtime == .incremental) try m.e(.{ .hold = f }) else f);
            at = try m.get(held);
        }
        const count_ = try m.e(.{ .set_global = .{ .global = try c.argumentsGlobal(), .x = try m.int(@intCast(given.len)) } });
        const which = try m.load(.i32, try m.e(.{ .seq = .{ .code = try m.list(&.{count_}), .x = at } }), 0);
        c.type = s.result;
        try c.holdArguments(s, args);
        const x = try m.e(.{ .call_indirect = .{ .params = try c.operandsOf(s), .result = valOf(s.result), .f = which, .args = args } });
        const before = set orelse return x;
        if (s.result == .void) return m.block(c.label(), &.{ before, x });
        return m.e(.{ .seq = .{ .code = try m.list(&.{before}), .x = x } });
    }

    /// An argument left out, by its initializer: a number, or the name of
    /// one marked `@inline`. Null: it is neither.
    fn constantArgument(c: *Converter, f: *Function, x: *const Node, t: Type) Error!?*const Expr {
        switch (x.data) {
            .integer, .float, .true, .false, .null, .string => return try c.expression(x, t, implicitly),
            else => {},
        }
        const on = try c.p.resolver.lookup(x, try c.flowOf(f), t, false) orelse return null;
        if (on != .element or on.element.what != .global) return null;
        const e = on.element;
        if (e.what.global.state != .done and !try c.ready(e, x)) return null;
        const value = e.what.global.value orelse return null;
        return try c.converted(try c.m.e(value), e.what.global.type.?, t, false, x);
    }

    /// What `f` does, here: its parameters are locals, and its `return`
    /// leaves a block.
    fn inlined(c: *Converter, f: *Function, given: []const *const Expr) E {
        const m = c.m;
        const s = f.signature;
        const outer: Outer = .{ .flow = c.flow, .type = c.type, .file = c.file, .space = c.space };
        if (f.node.body == null) {
            try c.missingBody(f);
            return c.trap();
        }
        const source = try c.a.create(flows.Source);
        source.* = .{ .scope = &f.self, .result = s.result, .exported = f.element.module_export, .label = c.label(), .function = f, .given = &f.given };
        const flow = try c.a.create(Flow);
        flow.* = .{ .a = c.a, .target = outer.flow.target, .source = source };
        const constructs = f.element.flags.constructor;
        if (constructs) try objects.givenFields(f.element.class().?, flow);
        c.file = f.element.file;
        try c.inlining.append(c.a, f);
        var code: List = .empty;
        const parameters = f.parameters();
        const n: usize = @intFromBool(s.this != null);
        if (s.this) |t| {
            const l = try flow.addLocal(flow, "this", t);
            try flow.setLocal(l.index.?, .{ .initialized = true });
            try code.append(c.a, try c.put(l.index.?, given[0]));
            if (f.element.class()) |k| if (k.base) |b| {
                const up = try c.a.create(Local);
                up.* = .{ .name = "super", .index = l.index, .type = b.asType(), .of = flow.target };
                try flow.scope.put(c.a, "super", up);
            };
        }
        const written = given.len - n;
        for (given[n..], s.params[0..written], parameters[0..written]) |x, t, p| {
            const l = try flow.addLocal(flow, p.data.parameter.name.data.identifier.text, t);
            try flow.setLocal(l.index.?, .{ .initialized = true, .wrapped = !outer.flow.canOverflow(x, t, c), .nonnull = outer.flow.isNonnull(x, t) });
            try code.append(c.a, try c.put(l.index.?, x));
        }
        c.flow = flow;
        c.space = null;
        flow.flags.parameters = constructs;
        for (s.params[written..], parameters[written..]) |t, p| {
            const x = if (p.data.parameter.initializer) |init|
                try c.expression(init, t, implicitly)
            else
                try c.fail(.optional_parameter_must_have_an_initializer, p.range, &.{});
            const l = try flow.addLocal(flow, p.data.parameter.name.data.identifier.text, t);
            try code.append(c.a, try c.assignLocal(l, x, t, false));
        }
        flow.flags.parameters = false;
        _ = try c.functionBody(f, &code);
        if (constructs) try objects.checkFieldsIn(c, f.element.class().?, flow);
        c.flow = outer.flow;
        c.file = outer.file;
        c.space = outer.space;
        _ = c.inlining.pop();
        c.type = s.result;
        return m.e(.{ .block = .{ .label = source.label.?, .code = code.items, .type = valOf(s.result) } });
    }
};
