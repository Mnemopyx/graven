//! The parser's tree made into the IR: types worked out, names looked up,
//! asc's rules checked, in one pass, as asc's compiler does it function
//! for function. So far functions, module variables and statements on
//! numbers; what else the language has is reported as not implemented.
//!
//! As with asc, only what is reached is looked at: the statements of the
//! file, what it exports, and the functions those call.
//!
//! Derived from AssemblyScript 0.28.21 (src/compiler.ts, src/resolver.ts,
//! src/program.ts, src/builtins.ts), Apache-2.0: see
//! ../assemblyscript/LICENSE-asc.txt and ../assemblyscript/NOTICE.md.

const std = @import("std");
const Allocator = std.mem.Allocator;
const as = @import("graven_assemblyscript");
const ir = @import("ir.zig");
const fold = @import("fold.zig");
const flows = @import("flow.zig");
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

/// Converts a file without problems; those found now go to `problems`.
/// All is made in `a`, and holds on to the tree.
pub fn convert(a: Allocator, tree: *const as.Tree, problems: *as.Problems) Error!Converted {
    var target: flows.Target = .{ .flow = undefined };
    var flow: Flow = .{ .a = a, .target = &target };
    target.flow = &flow;
    var c: Converter = .{ .a = a, .m = .{ .a = a }, .tree = tree, .problems = problems, .flow = &flow };
    const statements = tree.root.data.file.statements;
    for (statements) |s| try c.declare(s, false);
    for (statements) |s| if (s.data == .@"export") try c.declareExports(s);
    for (statements) |s| try c.topLevel(s);
    const body = c.start.items;
    var exports: std.ArrayList(ir.Program.Export) = .empty;
    for (c.exports.keys(), c.exports.values()) |name, e| switch (e.what) {
        .function => |*f| {
            if (!try c.resolve(f)) continue;
            // Exported, it takes fewer arguments than it has parameters
            // where they have initializers.
            const g = if (f.required < f.params.len) try c.filling(f) else f;
            if (try c.function(g)) try exports.append(a, .{ .name = name, .what = .{ .func = g.index.? } });
        },
        .global => |*g| if (g.state == .done) try exports.append(a, .{ .name = name, .what = .{ .global = g.index } }),
        .alias => {},
        .other => |what| _ = try c.not(e.name, what),
    };
    var start: ?u32 = null;
    if (body.len > 0) {
        start = @intCast(c.functions.items.len);
        try c.functions.append(a, .{ .params = &.{}, .result = null, .locals = try c.vals(target.locals.items), .code = body });
    }
    if (c.filling_exported) {
        try exports.append(a, .{ .name = "__setArgumentsLength", .what = .{ .func = @intCast(c.functions.items.len) } });
        const set = try c.m.e(.{ .set_global = .{ .global = c.arguments.?, .x = try c.m.get(0) } });
        try c.functions.append(a, .{ .params = &.{.i32}, .result = null, .locals = &.{}, .code = try c.m.list(&.{set}) });
    }
    return .{
        .program = .{ .functions = c.functions.items, .globals = c.globals.items, .exports = exports.items, .start = start },
        .notes = c.notes,
    };
}

/// Something declared at the top of the file.
const Element = struct {
    name: *const Node,
    what: union(enum) {
        function: Function,
        global: Global,
        alias: Alias,
        /// What it is, not implemented.
        other: []const u8,
    },
};

const Function = struct {
    node: *const Node.Function,
    name: *const Node,
    exported: bool = false,
    state: enum { new, resolved, compiled, failed } = .new,
    params: []const Type = &.{},
    /// So many must be given.
    required: usize = 0,
    result: Type = .void,
    index: ?u32 = null,
    flow: *Flow = undefined,
    target: flows.Target = undefined,
    filling: ?*Function = null,
};

const Global = struct {
    node: *const Node,
    constant: bool,
    state: enum { new, done, failed } = .new,
    pending: bool = false,
    type: Type = .auto,
    index: u32 = undefined,
};

const Alias = struct { node: *const Node, resolving: bool = false };

/// How the value of an expression is wanted besides its type.
const How = packed struct {
    /// Converted where that loses nothing, else a problem.
    implicit: bool = false,
    /// Converted whatever it loses.
    explicit: bool = false,
    /// Nothing above a small type.
    wrap: bool = false,
    /// Not wanted.
    drop: bool = false,
};
const implicitly: How = .{ .implicit = true };

const Kind = as.Kind;

const Converter = struct {
    a: Allocator,
    m: ir.Make,
    tree: *const as.Tree,
    problems: *as.Problems,
    notes: Notes = .empty,
    elements: std.StringArrayHashMapUnmanaged(*Element) = .empty,
    exports: std.StringArrayHashMapUnmanaged(*Element) = .empty,
    functions: std.ArrayList(ir.Program.Function) = .empty,
    /// Those of `functions` with a name, by index.
    sources: std.ArrayList(*Function) = .empty,
    globals: std.ArrayList(ir.Program.Global) = .empty,
    global_types: std.ArrayList(Type) = .empty,
    /// What runs when the module is made ready.
    start: List = .empty,
    /// How many arguments an exported function was called with, where it
    /// has some that may be left out: a global.
    arguments: ?u32 = null,
    filling_exported: bool = false,
    labels: u32 = 0,

    // The function being compiled:
    flow: *Flow,
    result: Type = .void,
    exported: bool = false,
    /// The last expression's type.
    type: Type = .void,

    // Problems

    fn report(c: *Converter, code: Code, range: Range, args: []const []const u8) void {
        c.problems.add(.{
            .code = code,
            .start = range.start,
            .end = range.end,
            .arg = if (args.len > 0) args[0] else "",
            .more = .{ if (args.len > 1) args[1] else "", if (args.len > 2) args[2] else "" },
        });
    }

    fn fail(c: *Converter, code: Code, range: Range, args: []const []const u8) E {
        c.report(code, range, args);
        return c.trap();
    }

    fn trap(c: *Converter) E {
        return c.m.e(.@"unreachable");
    }

    fn not(c: *Converter, node: *const Node, what: []const u8) E {
        return c.fail(.not_implemented, node.range, &.{what});
    }

    fn count(c: *Converter, n: usize) Error![]const u8 {
        return std.fmt.allocPrint(c.a, "{d}", .{n});
    }

    fn note(c: *Converter, node: *const Node, n: Note) Error!void {
        try c.notes.put(c.a, node, n);
    }

    // What flows ask of the module

    pub fn globalType(c: *const Converter, i: u32) Type {
        return c.global_types.items[i];
    }
    pub fn sourceOf(c: *const Converter, i: u32) *const Function {
        return c.sources.items[i];
    }

    fn canOverflow(c: *Converter, x: *const Expr, t: Type) bool {
        return c.flow.canOverflow(x, t, c);
    }

    // Declarations

    fn declare(c: *Converter, node: *const Node, default: bool) Error!void {
        const e = try c.a.create(Element);
        const exported = default or switch (node.data) {
            .function => |f| f.flags.@"export",
            .class, .interface => |d| d.flags.@"export",
            inline .@"enum", .namespace, .type => |d| d.flags.@"export",
            else => false,
        };
        switch (node.data) {
            .function => |*f| {
                const what: ?[]const u8 = if (f.type_parameters != null) "Generic functions" else if (f.flags.ambient) "Imported functions" else null;
                e.* = .{ .name = f.name, .what = if (what) |w| .{ .other = w } else .{ .function = .{ .node = f, .name = f.name, .exported = exported } } };
            },
            .variables => |v| {
                for (v.declarations) |d| {
                    const x = &d.data.variable;
                    const g = try c.a.create(Element);
                    g.* = .{ .name = x.name, .what = if (x.flags.ambient) .{ .other = "Imported variables" } else .{ .global = .{ .node = d, .constant = x.flags.@"const" } } };
                    try c.add(g, x.flags.@"export", false);
                }
                return;
            },
            .type => |*t| e.* = .{ .name = t.name, .what = if (t.type_parameters != null) .{ .other = "Generic types" } else .{ .alias = .{ .node = node } } },
            .class => |d| e.* = .{ .name = d.name, .what = .{ .other = "Classes" } },
            .interface => |d| e.* = .{ .name = d.name, .what = .{ .other = "Interfaces" } },
            .@"enum" => |d| e.* = .{ .name = d.name, .what = .{ .other = "Enums" } },
            .namespace => |d| e.* = .{ .name = d.name, .what = .{ .other = "Namespaces" } },
            .export_default => |d| return c.declare(d.declaration, true),
            else => return,
        }
        return c.add(e, exported, default);
    }

    fn add(c: *Converter, e: *Element, exported: bool, default: bool) Error!void {
        const name = e.name.data.identifier.text;
        const got = try c.elements.getOrPut(c.a, name);
        if (got.found_existing) return c.report(.duplicate_identifier, e.name.range, &.{name});
        got.value_ptr.* = e;
        if (exported) try c.exports.put(c.a, name, e);
        // As with asc, by its own name too.
        if (default) try c.exports.put(c.a, "default", e);
    }

    /// `export { a, b as c }`.
    fn declareExports(c: *Converter, node: *const Node) Error!void {
        const x = node.data.@"export";
        if (x.path != null) {
            _ = try c.not(node, "Exports from other files");
            return;
        }
        for (x.members orelse &.{}) |m| {
            const member = m.data.export_member;
            const name = member.name.data.identifier.text;
            const as_name = member.renamed orelse member.name;
            const outside = as_name.data.identifier.text;
            const e = c.elements.get(name) orelse {
                c.report(.module_has_no_exported_member, member.name.range, &.{ "this file", name });
                continue;
            };
            if (c.exports.contains(outside)) {
                c.report(.export_declaration_conflicts_with_exported_declaration_of, as_name.range, &.{outside});
                continue;
            }
            switch (e.what) {
                .function => |*f| f.exported = true,
                else => {},
            }
            try c.exports.put(c.a, outside, e);
        }
    }

    fn topLevel(c: *Converter, node: *const Node) Error!void {
        switch (node.data) {
            .variables => |v| for (v.declarations) |d| {
                const e = c.elements.get(d.data.variable.name.data.identifier.text).?;
                // The second of a name is none.
                if (e.what == .global and e.what.global.node == d) try c.global(&e.what.global);
            },
            .class, .@"enum", .namespace => {
                // They run code; functions and types do not.
                const e = c.elements.get(switch (node.data) {
                    .class => |d| d.name,
                    inline .@"enum", .namespace => |d| d.name,
                    else => unreachable,
                }.data.identifier.text).?;
                if (e.what == .other) _ = try c.not(e.name, e.what.other);
            },
            .import => _ = try c.not(node, "Imports"),
            .export_import => _ = try c.not(node, "Imports"),
            .function, .interface, .type, .@"export", .module => {},
            .export_default => |d| try c.topLevel(d.declaration),
            else => try c.statement(node, &c.start),
        }
    }

    fn global(c: *Converter, g: *Global) Error!void {
        const d = &g.node.data.variable;
        g.state = .failed;
        g.pending = true;
        defer g.pending = false;
        var x: ?*const Expr = null;
        if (d.type) |t| {
            g.type = try c.typeOf(t) orelse return;
            if (g.type == .void) return c.report(.type_expected, t.range, &.{});
        } else if (d.initializer) |i| {
            x = try c.expression(i, .auto, .{ .wrap = true });
            if (c.type == .void) return c.report(.type_is_not_assignable_to_type, i.range, &.{ "void", "<auto>" });
            g.type = c.type;
        } else return c.report(.type_expected, d.name.range.atEnd(), &.{});
        var init: Expr = g.type.val().zero();
        var mutable = !g.constant;
        g.index = @intCast(c.globals.items.len);
        if (d.initializer) |i| {
            const value = x orelse try c.expression(i, g.type, .{ .implicit = true, .wrap = true });
            g.index = @intCast(c.globals.items.len);
            if (fold.run(value, c.globals.items)) |known| {
                init = known;
            } else {
                mutable = true;
                try c.start.append(c.a, try c.m.e(.{ .set_global = .{ .global = g.index, .x = value } }));
            }
        }
        _ = try c.addGlobal(g.type, mutable, init);
        g.state = .done;
        try c.note(d.name, .{ .type = g.type, .refers = .{ .declared = g.node } });
    }

    fn addGlobal(c: *Converter, t: Type, mutable: bool, init: Expr) Error!u32 {
        const i: u32 = @intCast(c.globals.items.len);
        try c.globals.append(c.a, .{ .type = t.val(), .mutable = mutable, .init = try c.m.e(init) });
        try c.global_types.append(c.a, t);
        return i;
    }

    /// Its value may be read or set here.
    fn ready(c: *Converter, g: *const Global, at: *const Node, name: []const u8) bool {
        if (g.state == .failed and !g.pending) return false;
        if (g.state != .done) c.report(.variable_used_before_its_declaration, at.range, &.{name});
        return g.state == .done;
    }

    // Types

    fn typeOf(c: *Converter, node: *const Node) Error!?Type {
        const n = switch (node.data) {
            .named_type => |n| n,
            .omitted_type => {
                c.report(.type_expected, node.range, &.{});
                return null;
            },
            .function_type => {
                _ = try c.not(node, "Function types");
                return null;
            },
            else => {
                _ = try c.not(node, "This type");
                return null;
            },
        };
        const name = n.name[0].data.identifier.text;
        const t: Type = found: {
            if (n.name.len == 1) {
                if (c.elements.get(name)) |e| switch (e.what) {
                    .alias => |*x| {
                        const type_ = x.node.data.type.type;
                        if (x.resolving) {
                            _ = try c.not(type_, "Recursive types");
                            return null;
                        }
                        x.resolving = true;
                        defer x.resolving = false;
                        break :found try c.typeOf(type_) orelse return null;
                    },
                    .other => |what| {
                        _ = try c.not(node, what);
                        return null;
                    },
                    else => {},
                } else if (Type.named(name)) |t| break :found t;
            }
            if (library.has(name)) {
                _ = try c.not(node, name);
            } else c.report(.cannot_find_name, node.range, &.{name});
            return null;
        };
        if (n.arguments.len > 0) c.report(.type_is_not_generic, node.range, &.{t.text()});
        if (n.nullable) c.report(.type_cannot_be_nullable, n.name[0].range, &.{name});
        return t;
    }

    // Functions

    /// Its parameters' and result's types.
    fn resolve(c: *Converter, f: *Function) Error!bool {
        if (f.state != .new) return f.state != .failed;
        const s = f.node.signature.data.function_type;
        const params = try c.a.alloc(Type, s.parameters.len);
        if (s.this != null) {
            _ = try c.not(s.this.?, "A type for `this`");
            return false;
        }
        for (s.parameters, params, 1..) |p, *t, n| {
            const x = p.data.parameter;
            switch (x.kind) {
                .default => f.required = n,
                .optional => {},
                .rest => {
                    _ = try c.not(p, "Rest parameters");
                    return false;
                },
            }
            t.* = try c.typeOf(x.type) orelse return false;
            if (t.* == .void) {
                c.report(.type_expected, x.type.range, &.{});
                return false;
            }
        }
        f.result = try c.typeOf(s.returns) orelse return false;
        f.params = params;
        f.state = .resolved;
        try c.note(f.name, .{ .type = f.result });
        return true;
    }

    /// Ready to compile: its parameters its first locals.
    fn begin(c: *Converter, f: *Function) Error!void {
        f.state = .compiled;
        f.index = @intCast(c.functions.items.len);
        // Its place: others are compiled before it is done.
        try c.functions.append(c.a, undefined);
        try c.sources.append(c.a, f);
        f.flow = try c.a.create(Flow);
        f.flow.* = .{ .a = c.a, .target = &f.target };
        f.target = .{ .flow = f.flow };
        for (f.node.signature.data.function_type.parameters, f.params) |p, t| {
            const name = p.data.parameter.name;
            const l = try f.flow.addLocal(f.flow, name.data.identifier.text, t);
            try f.flow.setLocal(l.index.?, .{ .initialized = true });
            try c.note(name, .{ .type = t, .refers = .{ .local = l.name } });
        }
    }

    /// What was being compiled, to go on with after a function.
    const Outer = struct { flow: *Flow, result: Type, exported: bool, type: Type };

    fn enter(c: *Converter, f: *Function) Outer {
        defer {
            c.flow = f.flow;
            c.result = f.result;
            c.exported = f.exported;
        }
        return .{ .flow = c.flow, .result = c.result, .exported = c.exported, .type = c.type };
    }

    fn leave(c: *Converter, f: *Function, outer: Outer, code: []const *const Expr) Error!void {
        c.functions.items[f.index.?] = .{
            .params = try c.vals(f.params),
            .result = if (f.result == .void) null else f.result.val(),
            .locals = try c.vals(f.target.locals.items[f.params.len..]),
            .code = code,
        };
        c.flow = outer.flow;
        c.result = outer.result;
        c.exported = outer.exported;
        c.type = outer.type;
    }

    fn vals(c: *Converter, ts: []const Type) Error![]const ir.Val {
        const vs = try c.a.alloc(ir.Val, ts.len);
        for (ts, vs) |t, *v| v.* = t.val();
        return vs;
    }

    /// Compiled, if it was not; whether it can be called.
    fn function(c: *Converter, f: *Function) Error!bool {
        if (!try c.resolve(f)) return false;
        if (f.state == .compiled) return true;
        const parameters = f.node.signature.data.function_type.parameters;
        for (parameters, 0..) |p, i| {
            const name = p.data.parameter.name;
            const text = name.data.identifier.text;
            for (parameters[0..i]) |q| if (std.mem.eql(u8, q.data.parameter.name.data.identifier.text, text)) {
                c.report(.duplicate_identifier, name.range, &.{text});
                break;
            };
        }
        const body = f.node.body orelse {
            f.state = .failed;
            c.report(.function_implementation_is_missing_or_not_immediately_following_the_declaration, f.name.range, &.{});
            return false;
        };
        try c.begin(f);
        const outer = c.enter(f);
        var code: List = .empty;
        if (body.data == .block) try c.statements(body.data.block.statements, &code) else _ = try c.not(body, "Arrow functions");
        if (f.result != .void and !f.flow.flags.terminates)
            c.report(.a_function_whose_declared_type_is_not_void_must_return_a_value, f.node.signature.data.function_type.returns.range, &.{});
        // As with asc: one statement that Binaryen says may go on, where a
        // value is wanted, is taken for the mark of an earlier problem. It
        // is a `switch` after which the rest was left out.
        if (f.result != .void and code.items.len == 1 and !stops(code.items)) code.items[0] = try c.trap();
        try c.leave(f, outer, code.items);
        return true;
    }

    /// Whether nothing goes on after `code`, by Binaryen's rules.
    fn stops(code: []const *const Expr) bool {
        for (code) |x| if (switch (x.*) {
            .ret, .br, .@"unreachable" => true,
            .drop => |y| stops(&.{y}),
            .set => |s| stops(&.{s.x}),
            .set_global => |s| stops(&.{s.x}),
            .@"if" => |i| stops(&.{i.c}) or (i.@"else".len > 0 and stops(i.then) and stops(i.@"else")),
            .block => |b| stops(b.code) and !reached(b.label, b.code),
            .loop => |b| stops(b.code),
            else => false,
        }) return true;
        return false;
    }

    /// Whether a statement of `code` goes to `l`.
    fn reached(l: ir.Label, code: []const *const Expr) bool {
        for (code) |x| if (switch (x.*) {
            .br => |to| to == l,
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
    fn filling(c: *Converter, f: *Function) Error!*Function {
        if (f.filling) |g| {
            c.filling_exported = c.filling_exported or f.exported;
            return g;
        }
        const m = c.m;
        const g = try c.a.create(Function);
        g.* = .{ .node = f.node, .name = f.name, .state = .resolved, .params = f.params, .required = f.required, .result = f.result };
        f.filling = g;
        c.filling_exported = c.filling_exported or f.exported;
        const parameters = f.node.signature.data.function_type.parameters;
        const given = try c.argumentsGlobal();
        try c.begin(g);
        const outer = c.enter(g);
        var code: List = .empty;
        // How many of the optional ones.
        const n = try m.bin(.i32_sub, try m.e(.{ .get_global = given }), try m.int(@intCast(f.required)));
        const optional: i32 = @intCast(f.params.len - f.required);
        try code.append(c.a, try m.when(try m.bin(.i32_gt_u, n, try m.int(optional)), &.{try c.trap()}));
        for (f.required..f.params.len) |i| {
            const x = if (parameters[i].data.parameter.initializer) |init|
                try c.expression(init, f.params[i], implicitly)
            else
                try c.fail(.optional_parameter_must_have_an_initializer, parameters[i].range, &.{});
            const missing = try m.bin(.i32_le_u, try c.copy(n), try m.int(@intCast(i - f.required)));
            try code.append(c.a, try m.when(missing, &.{try m.set(@intCast(i), x)}));
        }
        if (try c.function(f)) {
            const args = try c.a.alloc(*const Expr, f.params.len);
            for (args, 0..) |*x, i| x.* = try m.get(@intCast(i));
            const call_ = try m.call(.{ .func = f.index.? }, args);
            try code.append(c.a, if (f.result == .void) call_ else try m.e(.{ .ret = call_ }));
        }
        try c.leave(g, outer, code.items);
        return g;
    }

    fn argumentsGlobal(c: *Converter) Error!u32 {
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

    fn label(c: *Converter) ir.Label {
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
                var x: ?*const Expr = null;
                if (s.value) |v| {
                    x = try c.expression(v, c.result, .{ .implicit = true, .wrap = c.exported });
                    if (!c.canOverflow(x.?, c.result)) c.flow.flags.returns_wrapped = true;
                    if (c.type == .void) {
                        try out.append(a, x.?);
                        x = null;
                    }
                } else if (c.result != .void) {
                    c.type = c.result;
                    return c.report(.type_is_not_assignable_to_type, node.range, &.{ "void", c.result.text() });
                }
                c.flow.flags.returns = true;
                c.flow.flags.terminates = true;
                try out.append(a, try m.e(.{ .ret = x }));
            },
            .for_of => _ = try c.not(node, "Iterators"),
            .@"try" => _ = try c.not(node, "Exceptions"),
            .throw => {
                _ = try c.not(node, "Exceptions");
                c.flow.flags.terminates = true;
            },
            .type => _ = try c.not(node, "Types in functions"),
            else => _ = try c.not(node, "This statement"),
        }
    }

    fn variable(c: *Converter, statement_: *const Node, node: *const Node, out: *List) Error!void {
        const d = node.data.variable;
        const f = c.flow;
        const name = d.name.data.identifier.text;
        var x: ?*const Expr = null;
        const t: Type = if (d.type) |n| try c.typeOf(n) orelse return else .auto;
        if (d.initializer) |i| {
            // Its own name means nothing in its initializer yet.
            const dummy = try c.a.create(Local);
            dummy.* = .{ .name = name, .index = null, .type = t, .pending = true };
            if (f.scope.contains(name)) c.report(.cannot_redeclare_block_scoped_variable, statement_.range, &.{name});
            try f.scope.put(c.a, name, dummy);
            x = try c.expression(i, t, .{ .implicit = d.type != null });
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
        const l = if (d.flags.let or constant) scoped: {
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
            try out.append(c.a, try c.assignLocal(l, value, false));
        } else {
            // Wasm's locals start at 0.
            var flags = f.local(index);
            flags.wrapped = flags.wrapped or l.type.isSmall();
            try f.setLocal(index, flags);
        }
    }

    /// A constant with nothing above its small type.
    fn narrowed(x: Expr, t: Type) Expr {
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
        const then_flow = try f.forkThen(cond.made, .{});
        c.flow = then_flow;
        try c.body_(s.if_true, &then);
        c.flow = f;
        const else_flow = try f.forkElse(cond.made);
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
            if (cond.known != false and outer.mustRepeat(try f.forkThen(cond.made, .{}), count_before)) {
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
        const f = try outer.forkThen(cond.made, loop);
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
            const past = try outer.forkElse(cond.made);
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
        const inner = try f.forkThen(cond.made, loop);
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
        try code.append(c.a, try m.set(held, x));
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

    fn expression(c: *Converter, whole: *const Node, want: Type, given: How) E {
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
            .identifier => try c.identifier(node, want),
            .assertion => |s| switch (s.kind) {
                .prefix, .as => cast: {
                    const t = try c.typeOf(s.type.?) orelse break :cast try c.trap();
                    break :cast try c.expression(s.expression, t, .{ .explicit = true, .wrap = how.wrap, .drop = how.drop });
                },
                // Of a number, nothing.
                .non_null => try c.expression(s.expression, want.exceptVoid(), .{ .wrap = how.wrap, .drop = how.drop }),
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
            .call => |s| try c.call(node, s, how.drop),
            .property_access => try c.not(node, "Property access"),
            .element_access => try c.not(node, "Element access"),
            .string, .template => try c.not(node, "Strings"),
            .regexp => try c.not(node, "Regular expressions"),
            .array => try c.not(node, "Arrays"),
            .object => try c.not(node, "Object literals"),
            .function_expression => try c.not(node, "Function expressions"),
            .class_expression => try c.not(node, "Block-scoped class declarations or expressions"),
            .new, .instance_of, .this, .super => try c.not(node, "Classes"),
            .null => try c.not(node, "References"),
            else => try c.not(node, "This expression"),
        };
        try c.noteType(node);
        if (c.type != want and (how.implicit or how.explicit)) x = try c.converted(x, c.type, want, how.explicit, node);
        return if (how.wrap) c.wrapped(x, c.type) else x;
    }

    fn noteType(c: *Converter, node: *const Node) Error!void {
        const got = try c.notes.getOrPut(c.a, node);
        if (got.found_existing) got.value_ptr.type = c.type else got.value_ptr.* = .{ .type = c.type };
    }

    /// A number of type `from` as one of type `to`.
    fn converted(c: *Converter, x: *const Expr, from: Type, to: Type, explicit: bool, node: *const Node) E {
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

    /// `x` without what may be above its small type.
    fn wrapped(c: *Converter, x: *const Expr, t: Type) E {
        if (!c.canOverflow(x, t)) return x;
        return switch (t) {
            .bool => c.m.bin(.i32_ne, x, try c.m.int(0)),
            .i8 => c.m.un(.i32_extend8_s, x),
            .i16 => c.m.un(.i32_extend16_s, x),
            else => c.m.bin(.i32_and, x, try c.m.int(t.mask())),
        };
    }

    /// An i32 that is 0 only where `x` is false: 0 or no number.
    fn truth(c: *Converter, x: *const Expr, t: Type, node: *const Node) E {
        const m = c.m;
        return switch (t.val()) {
            .i32 => switch (t) {
                .void => c.fail(.an_expression_of_type_cannot_be_tested_for_truthiness, node.range, &.{"void"}),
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
                c.report(.literal_does_not_fit_into_i64_or_u64_types, node.range, &.{c.tree.source[node.range.start - 1 .. node.range.end]});
            } else if (v == 0 and (want.isFloat() or want == .void)) {
                c.type = if (want == .f32) .f32 else .f64;
                return c.m.e(if (want == .f32) .{ .f32 = -0.0 } else .{ .f64 = -0.0 });
            }
            v = -%v;
        }
        const t: Type = switch (want) {
            .i64, .u64, .f32, .f64 => want,
            else => if (want != .auto and want != .void and holds(want, v)) want else if (holds(.i32, v)) .i32 else if (holds(.u32, v)) .u32 else .i64,
        };
        c.type = t;
        return c.m.e(switch (t.val()) {
            .i32 => .{ .i32 = @truncate(v) },
            .i64 => .{ .i64 = v },
            // As with asc, digits past the largest i64 make a negative one.
            .f32 => .{ .f32 = if (negative) -@as(f32, @floatFromInt(signed)) else @floatFromInt(signed) },
            .f64 => .{ .f64 = if (negative) -@as(f64, @floatFromInt(signed)) else @floatFromInt(signed) },
        });
    }

    fn holds(t: Type, v: i64) bool {
        return switch (t) {
            .bool => v == 0 or v == 1,
            .i8 => v == @as(i8, @truncate(v)),
            .i16 => v == @as(i16, @truncate(v)),
            .i32, .isize => v == @as(i32, @truncate(v)),
            .u8 => v >= 0 and v <= 0xff,
            .u16 => v >= 0 and v <= 0xffff,
            .u32, .usize => v >= 0 and v <= 0xffffffff,
            else => true,
        };
    }

    const Named = union(enum) { local: *Local, element: *Element, type: Type, number: f64 };

    /// What a name stands for here; null: a problem, reported.
    fn named(c: *Converter, node: *const Node) Error!?Named {
        const name = node.data.identifier.text;
        if (c.flow.lookup(name)) |l| {
            try c.note(node, .{ .type = l.type, .refers = .{ .local = l.name } });
            return .{ .local = l };
        }
        if (c.elements.get(name)) |e| {
            try c.note(node, .{ .type = .void, .refers = .{ .declared = e.name } });
            return .{ .element = e };
        }
        try c.note(node, .{ .type = .void, .refers = .native });
        if (Type.named(name)) |t| return .{ .type = t };
        if (std.mem.eql(u8, name, "NaN")) return .{ .number = std.math.nan(f64) };
        if (std.mem.eql(u8, name, "Infinity")) return .{ .number = std.math.inf(f64) };
        if (library.has(name)) {
            _ = try c.not(node, name);
        } else c.report(.cannot_find_name, node.range, &.{name});
        return null;
    }

    fn identifier(c: *Converter, node: *const Node, want: Type) E {
        const m = c.m;
        const n = try c.named(node) orelse {
            if (c.type == .void) c.type = .i32;
            return c.trap();
        };
        switch (n) {
            .local => |l| {
                c.type = l.type;
                if (l.pending) return c.fail(.variable_used_before_its_declaration, node.range, &.{l.name});
                if (l.value) |v| return m.e(v);
                if (!c.flow.local(l.index.?).initialized) c.report(.variable_is_used_before_being_assigned, node.range, &.{l.name});
                return m.get(l.index.?);
            },
            .number => |v| {
                c.type = if (want == .f32) .f32 else .f64;
                return m.e(if (want == .f32) .{ .f32 = @floatCast(v) } else .{ .f64 = v });
            },
            .element => |e| switch (e.what) {
                .global => |*g| {
                    if (!c.ready(g, node, node.data.identifier.text)) return c.trap();
                    c.type = g.type;
                    return m.e(.{ .get_global = g.index });
                },
                .function => return c.not(node, "Functions as values"),
                .other => |what| return c.not(node, what),
                .alias => {},
            },
            .type => return c.not(node, "First-class built-ins"),
        }
        return c.fail(.expression_does_not_compile_to_a_value_at_runtime, node.range, &.{});
    }

    // Assignments

    /// What stands left of a `=`; null: a problem, reported.
    fn place(c: *Converter, whole: *const Node) Error!?Named {
        var node = whole;
        while (node.data == .parenthesized) node = node.data.parenthesized.expression;
        switch (node.data) {
            .identifier => {},
            .property_access => _ = try c.not(node, "Property access"),
            .element_access => _ = try c.not(node, "Element access"),
            else => _ = try c.not(node, "Assignment to this expression"),
        }
        if (node.data != .identifier) return null;
        const n = try c.named(node) orelse return null;
        switch (n) {
            .local => |l| {
                if (l.pending) {
                    c.report(.variable_used_before_its_declaration, node.range, &.{l.name});
                    return null;
                }
                try c.note(node, .{ .type = l.type, .refers = .{ .local = l.name } });
                return n;
            },
            .element => |e| if (e.what == .global) {
                if (!c.ready(&e.what.global, node, node.data.identifier.text)) return null;
                try c.note(node, .{ .type = e.what.global.type, .refers = .{ .declared = e.name } });
                return n;
            },
            else => {},
        }
        c.report(.cannot_assign_to_because_it_is_a_constant_or_a_read_only_property, node.range, &.{node.data.identifier.text});
        return null;
    }

    fn placeType(n: Named) Type {
        return switch (n) {
            .local => |l| l.type,
            .element => |e| e.what.global.type,
            else => unreachable,
        };
    }

    /// `x`, of the place's type or one as large, put there. `keep`: with it
    /// for a value. `from`: where it came from, for problems.
    fn assign(c: *Converter, to: Named, x: *const Expr, from: *const Node, keep: bool) E {
        const m = c.m;
        const constant = &.{switch (to) {
            .local => |l| l.name,
            .element => |e| e.name.data.identifier.text,
            else => unreachable,
        }};
        switch (to) {
            .local => |l| {
                if (l.index == null or c.flow.local(l.index.?).constant) {
                    c.type = if (keep) l.type else .void;
                    return c.fail(.cannot_assign_to_because_it_is_a_constant_or_a_read_only_property, from.range, constant);
                }
                return c.assignLocal(l, x, keep);
            },
            .element => |e| {
                const g = &e.what.global;
                c.type = if (keep) g.type else .void;
                if (g.constant) return c.fail(.cannot_assign_to_because_it_is_a_constant_or_a_read_only_property, from.range, constant);
                const set = try m.e(.{ .set_global = .{ .global = g.index, .x = try c.wrapped(x, g.type) } });
                if (!keep) return set;
                return m.e(.{ .seq = .{ .code = try m.list(&.{set}), .x = try m.e(.{ .get_global = g.index }) } });
            },
            else => unreachable,
        }
    }

    fn assignLocal(c: *Converter, l: *const Local, x: *const Expr, keep: bool) E {
        const i = l.index.?;
        var flags = c.flow.local(i);
        flags.initialized = true;
        if (l.type.isSmall()) flags.wrapped = !c.canOverflow(x, l.type);
        try c.flow.setLocal(i, flags);
        c.type = if (keep) l.type else .void;
        return if (keep) c.m.e(.{ .tee = .{ .local = i, .x = x } }) else c.m.set(i, x);
    }

    // Operators

    const Operand = struct { node: *const Node, x: *const Expr, type: Type };

    fn operand(c: *Converter, node: *const Node, want: Type, how: How) Error!Operand {
        const x = try c.expression(node, want, how);
        return .{ .node = node, .x = x, .type = c.type };
    }

    /// Both as the type common to them; null: there is none, reported.
    fn alike(c: *Converter, node: *const Node, op: Kind, l: *Operand, r: *Operand, want: Type, signs: bool, integers: bool) Error!?Type {
        const t = if (l.type == .void or r.type == .void) null else Type.common(l.type, r.type, signs);
        if (t == null or (integers and !t.?.isInteger())) {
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
        const t = try c.alike(node, op, &l, &r, want, false, false) orelse return c.trap();
        c.type = .bool;
        return c.compute(if (op == .@"==" or op == .@"===") .eq else .ne, l.x, r.x, t);
    }

    fn compare(c: *Converter, node: *const Node, op: Kind, left: *const Node, right: *const Node, want: Type) E {
        var l = try c.operand(left, want, .{});
        var r = try c.operand(right, l.type, .{});
        const t = try c.alike(node, op, &l, &r, want, true, false) orelse return c.trap();
        c.type = .bool;
        return c.compute(switch (op) {
            .@"<" => .lt,
            .@">" => .gt,
            .@"<=" => .le,
            else => .ge,
        }, l.x, r.x, t);
    }

    const Compute = enum { add, sub, mul, div, rem, @"and", @"or", xor, shl, shr, shr_u, eq, ne, lt, gt, le, ge };

    /// Two of type `t`, put together. Where what is above a small type
    /// matters it is taken away first.
    fn compute(c: *Converter, what: Compute, left: *const Expr, right: *const Expr, t: Type) E {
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
                const to = try c.place(left) orelse return c.trap();
                const r = try c.operand(right, placeType(to), .{});
                const x = try c.converted(r.x, r.type, placeType(to), false, right);
                return c.assign(to, x, right, want != .void);
            },
            .@"&&", .@"||" => return c.logical(node, op, left, right, want, how),
            .in => {
                c.type = .bool;
                return c.not(node, "'in' operator");
            },
            .@"**", .@"**=" => return c.not(node, "The '**' operator"),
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
        const t = if (compound or shifts) t: {
            if (if (bits) !l.type.isInteger() else !l.type.isNumber()) {
                const name = @tagName(op);
                return c.fail(.the_operator_cannot_be_applied_to_type, node.range, &.{ if (compound) name[0 .. name.len - 1] else name, l.type.text() });
            }
            const r = try c.operand(right, l.type, implicitly);
            if (what == .rem and r.type.isFloat()) return c.not(node, "'%' of floats");
            l.x = try c.compute(what, l.x, r.x, r.type);
            break :t r.type;
        } else t: {
            var r = try c.operand(right, l.type, .{});
            const t = try c.alike(node, op, &l, &r, want, false, bits) orelse return c.trap();
            if (what == .rem and t.isFloat()) return c.not(node, "'%' of floats");
            l.x = try c.compute(what, l.x, r.x, t);
            break :t t;
        };
        c.type = t;
        if (!compound) return l.x;
        const to = try c.place(left) orelse return c.trap();
        if (!t.strictlyAssignable(placeType(to)))
            return c.fail(.type_is_not_assignable_to_type, node.range, &.{ t.text(), placeType(to).text() });
        return c.assign(to, l.x, right, want != .void);
    }

    /// `&&`: the left if it is false, else the right; `||` the other way.
    fn logical(c: *Converter, node: *const Node, op: Kind, left: *const Node, right: *const Node, want: Type, how: How) E {
        const m = c.m;
        const f = c.flow;
        const both = op == .@"&&";
        const pass: How = .{ .wrap = how.wrap };
        var l = try c.operand(left, want.exceptVoid(), pass);
        const right_flow = if (both) try f.forkThen(l.x, .{}) else try f.forkElse(l.x);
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
        const t = try c.alike(node, op, &l, &r, want, false, false) orelse {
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
                    if (!f.canOverflow(l.x, t, c)) try f.setLocal(i, .{ .wrapped = true });
                    test_ = try c.truth(try m.e(.{ .tee = .{ .local = i, .x = l.x } }), t, left);
                    break :again try m.get(i);
                },
            };
            break :z try m.e(.{ .pick = .{ .type = t.val(), .c = test_, .x = if (both) r.x else again, .y = if (both) again else r.x } });
        };
        try c.join(f, right_flow, z, both);
        c.type = t;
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
        const then = try f.forkThen(cond.made, .{});
        c.flow = then;
        var x = try c.operand(t.if_true, want, .{});
        const other = try f.forkElse(cond.made);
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
        const all = (if (x.type == .void or y.type == .void) null else Type.common(x.type, y.type, false)) orelse {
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
            else => return c.not(node, switch (op) {
                .typeof => "The 'typeof' operator",
                .@"..." => "Spread operator",
                else => "This operator",
            }),
        };
        const t = c.type;
        if (op == .@"!") {
            const y = try c.truth(x, t, on);
            c.type = .bool;
            return m.un(.i32_eqz, y);
        }
        if (t == .void) return c.fail(.the_operator_cannot_be_applied_to_type, node.range, &.{ name, "void" });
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
                const y = try c.compute(if (op == .@"++") .add else .sub, x, try c.one(t), t);
                const to = try c.place(on) orelse return c.trap();
                return c.assign(to, y, on, want != .void);
            },
        }
    }

    /// `x++`: what it was, where that is wanted.
    fn postfix(c: *Converter, node: *const Node, op: Kind, on: *const Node, want: Type) E {
        const m = c.m;
        const x = try c.expression(on, want.exceptVoid(), .{});
        const t = c.type;
        if (t == .void) return c.fail(.the_operator_cannot_be_applied_to_type, node.range, &.{ @tagName(op), "void" });
        const what: Compute = if (op == .@"++") .add else .sub;
        const keep = want != .void;
        const was = if (keep) try c.flow.temp(t) else 0;
        const from = if (keep) try m.e(.{ .tee = .{ .local = was, .x = x } }) else x;
        const y = try c.compute(what, from, try c.one(t), t);
        const to = try c.place(on) orelse return c.trap();
        const set = try c.assign(to, y, on, false);
        if (!keep) return set;
        c.type = t;
        return m.e(.{ .seq = .{ .code = try m.list(&.{set}), .x = try m.get(was) } });
    }

    // Calls

    fn call(c: *Converter, node: *const Node, s: @FieldType(Node.Data, "call"), drop: bool) E {
        const m = c.m;
        var callee: *const Node = s.callee;
        while (callee.data == .parenthesized) callee = callee.data.parenthesized.expression;
        switch (callee.data) {
            .identifier => {},
            .super => return c.not(node, "Classes"),
            .property_access => return c.not(callee, "Property access"),
            else => return c.not(callee, "Calls of what is not a name"),
        }
        const n = try c.named(callee) orelse return c.trap();
        const f = switch (n) {
            .type => |t| {
                if (t == .void) return c.fail(.expression_does_not_compile_to_a_value_at_runtime, callee.range, &.{});
                c.type = t;
                if (s.type_arguments != null) return c.fail(.type_is_not_generic, node.range, &.{t.text()});
                if (s.arguments.len != 1) return c.fail(.expected_arguments_but_got, node.range, &.{ "1", try c.count(s.arguments.len) });
                return c.expression(s.arguments[0], t, .{ .explicit = true });
            },
            .element => |e| switch (e.what) {
                .function => |*f| f,
                .other => |what| return c.not(callee, what),
                else => null,
            },
            else => null,
        } orelse {
            _ = try c.expression(callee, .auto, .{});
            return c.fail(.cannot_invoke_an_expression_whose_type_lacks_a_call_signature, node.range, &.{c.type.text()});
        };
        if (s.type_arguments != null) c.report(.type_is_not_generic, callee.range, &.{callee.data.identifier.text});
        if (!try c.resolve(f)) return c.trap();
        try c.note(callee, .{ .type = f.result, .refers = .{ .declared = f.name } });
        const given = s.arguments.len;
        if (given < f.required or given > f.params.len) {
            c.type = f.result;
            const least = given < f.required and f.required < f.params.len;
            return c.fail(
                if (least) .expected_at_least_arguments_but_got else .expected_arguments_but_got,
                node.range,
                &.{ try c.count(if (given < f.required) f.required else f.params.len), try c.count(given) },
            );
        }
        const args = try c.a.alloc(*const Expr, f.params.len);
        for (s.arguments, args[0..given], f.params[0..given]) |x, *y, t| y.* = try c.expression(x, t, implicitly);
        if (!try c.function(f)) return c.trap();
        // Those left out: their initializers where these are constants,
        // else filled in by a function between.
        var constants = true;
        for (f.node.signature.data.function_type.parameters[given..], args[given..], f.params[given..]) |p, *y, t| {
            const init: ?*const Node = p.data.parameter.initializer;
            if (init) |x| switch (x.data) {
                .integer, .float, .true, .false => {
                    y.* = try c.expression(x, t, implicitly);
                    continue;
                },
                else => {},
            };
            constants = false;
            y.* = try m.e(t.val().zero());
        }
        var to = f;
        if (!constants) {
            to = try c.filling(f);
            const set = try m.e(.{ .set_global = .{ .global = try c.argumentsGlobal(), .x = try m.int(@intCast(given)) } });
            // Last, after what the others do.
            const last = &args[args.len - 1];
            last.* = try m.e(.{ .seq = .{ .code = try m.list(&.{set}), .x = last.* } });
            to.flow.flags = f.flow.flags;
            // As with asc, only here, and before a cast has its value: so
            // `<i32>f();` is a problem.
            if (drop and f.result != .void) {
                c.type = .void;
                return m.e(.{ .drop = try m.call(.{ .func = to.index.? }, args) });
            }
        }
        c.type = f.result;
        return m.e(.{ .call = .{ .f = .{ .func = to.index.? }, .args = args } });
    }
};

/// Names of asc's own library, which Castle has not got yet.
const library = std.StaticStringMap(void).initComptime(names: {
    @setEvalBranchQuota(1_000_000);
    var it = std.mem.tokenizeAny(u8,
        \\ASC_FEATURE_BULK_MEMORY ASC_FEATURE_EXCEPTION_HANDLING
        \\ASC_FEATURE_EXTENDED_CONST ASC_FEATURE_GC ASC_FEATURE_MEMORY64
        \\ASC_FEATURE_MULTI_VALUE ASC_FEATURE_MUTABLE_GLOBALS
        \\ASC_FEATURE_NONTRAPPING_F2I ASC_FEATURE_REFERENCE_TYPES
        \\ASC_FEATURE_RELAXED_SIMD ASC_FEATURE_SIGN_EXTENSION
        \\ASC_FEATURE_SIMD ASC_FEATURE_STRINGREF ASC_FEATURE_TAIL_CALLS
        \\ASC_FEATURE_THREADS ASC_LOW_MEMORY_LIMIT ASC_MEMORY_BASE
        \\ASC_NO_ASSERT ASC_NO_EXPORT_RUNTIME ASC_OPTIMIZE_LEVEL ASC_RUNTIME
        \\ASC_SHRINK_LEVEL ASC_TABLE_BASE ASC_TARGET ASC_VERSION_MAJOR
        \\ASC_VERSION_MINOR ASC_VERSION_PATCH Array ArrayBuffer
        \\AtomicWaitResult Atomics Boolean DataView Date ERROR Error F32 F64
        \\Float32Array Float64Array I16 I32 I64 I8 INFO Int16Array
        \\Int32Array Int64Array Int8Array Isize JSMath Map Math Mathf
        \\NativeMath NativeMathf NonNullable Number Object RangeError
        \\ReturnType Set StaticArray String Symbol SyntaxError
        \\TemplateStringsArray TypeError TypedArray U16 U32 U64 U8 URIError
        \\Uint16Array Uint32Array Uint64Array Uint8Array Uint8ClampedArray
        \\Usize WARNING _Float _Integer __data_end __heap_base
        \\__stack_pointer abort abs add alignof anyref arrayref assert
        \\atomic bswap call_indirect ceil changetype clz console copysign
        \\crypto ctz decodeURI decodeURIComponent div encodeURI
        \\encodeURIComponent eq eqref external externref f32x4 f64x2 final
        \\floor fmod fmodf funcref global heap i16x8 i31 i31ref i32x4 i64x2
        \\i8x16 idof indexof inline instantiate isArray isArrayLike
        \\isBoolean isConstant isDefined isFinite isFloat isFunction
        \\isInteger isManaged isNaN isNullable isReference isSigned isString
        \\isVector isVoid lazy lengthof load max memory min mul nameof
        \\native ne nearest nonnull offsetof operator parseFloat parseInt
        \\performance popcnt process ref_any ref_array ref_eq ref_extern
        \\ref_func ref_i31 ref_string ref_stringview_iter
        \\ref_stringview_wtf16 ref_stringview_wtf8 ref_struct reinterpret
        \\rem returnof rotl rotr seed select sizeof sqrt store string
        \\stringref stringview_iter stringview_wtf16 stringview_wtf8
        \\structref sub symbol table trace trunc unchecked unmanaged
        \\unreachable unsafe v128 valueof
    , " \n");
    var n = 0;
    while (it.next()) |_| n += 1;
    it.reset();
    var all: [n]struct { []const u8 } = undefined;
    for (&all) |*x| x.* = .{it.next().?};
    break :names all;
});
