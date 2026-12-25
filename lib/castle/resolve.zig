//! What types, names and expressions are, found without compiling them:
//! asc's resolver, function for function. Classes and functions are made
//! here for their type arguments, and classes laid out.
//!
//! Derived from AssemblyScript 0.28.21 (src/resolver.ts, src/builtins.ts),
//! Apache-2.0: see ../assemblyscript/LICENSE-asc.txt and
//! ../assemblyscript/NOTICE.md.

const std = @import("std");
const Allocator = std.mem.Allocator;
const as = @import("graven_assemblyscript");
const program = @import("program.zig");
const classes = @import("class.zig");
const flows = @import("flow.zig");
const types = @import("types.zig");
const Type = types.Type;
const Class = classes.Class;
const Given = classes.Given;
const Operator = classes.Operator;
const Signature = classes.Signature;
const Element = program.Element;
const File = program.File;
const Function = program.Function;
const Property = program.Property;
const Flow = flows.Flow;
const Node = as.Node;
const Range = as.ast.Range;
const Code = as.diagnostics.Code;
const Kind = as.Kind;
const Error = Allocator.Error;
const nameOf = program.nameOf;

/// What an expression refers to.
pub const Target = union(enum) {
    element: *Element,
    local: *flows.Local,
    class: *Class,
    function: *Function,
    property: *Property,
    /// What `x[i]` is, `x` of this class.
    index: *Class,
};

pub const Resolver = struct {
    a: Allocator,
    /// The names of those that were made.
    functions: std.StringHashMapUnmanaged(void) = .empty,
    signatures: std.StringHashMapUnmanaged(*Signature) = .empty,
    /// Of the last thing looked up: `x` of `x.y` and `x[i]`, and that `i`.
    this: ?*const Node = null,
    index: ?*const Node = null,
    /// Classes in the middle of being laid out.
    pending: classes.Classes = .empty,
    /// Those with an ID, by it.
    managed: std.ArrayList(*Class) = .empty,
    started: bool = false,
    /// Set where a method that stands for another was made.
    overrides: bool = false,
    /// Types and expressions being worked out, so that none needs itself.
    busy: std.AutoHashMapUnmanaged(*const Node, void) = .empty,
    /// How deep types and classes are made of others.
    depth: u32 = 0,

    fn p(r: *Resolver) *program.Program {
        return @alignCast(@fieldParentPtr("resolver", r));
    }

    fn say(r: *Resolver, says: bool, file: *const File, code: Code, range: Range, args: []const []const u8) Error!void {
        if (says) try r.p().report(file, code, range, args);
    }

    fn count(r: *Resolver, n: usize) Error![]const u8 {
        return std.fmt.allocPrint(r.a, "{d}", .{n});
    }

    // Types

    /// The type written as `node`, its names looked up from `scope` on, or
    /// among `given`.
    pub fn typeOf(r: *Resolver, node: *const Node, flow: ?*Flow, scope: *const Element, given: ?*const Given, says: bool) Error!?Type {
        if (r.busy.contains(node)) {
            try r.p().report(scope.file, .not_implemented, node.range, &.{"Recursive types"});
            return null;
        }
        try r.busy.put(r.a, node, {});
        defer _ = r.busy.remove(node);
        switch (node.data) {
            .named_type => |n| return r.namedType(node, n, flow, scope, given, says),
            .function_type => |f| {
                const s = try r.functionType(f, flow, scope, given, says) orelse return null;
                return if (f.nullable) s.asType().nullable() else s.asType();
            },
            .tuple_type => |t| {
                for (t.elements) |e| _ = try r.typeOf(e, flow, scope, given, says) orelse return null;
                try r.say(says, scope.file, .not_implemented, node.range, &.{"Tuple types"});
                return null;
            },
            // As asc has it: a type without a name.
            else => {
                try r.say(says, scope.file, .cannot_find_name, node.range, &.{""});
                return null;
            },
        }
    }

    fn namedType(r: *Resolver, node: *const Node, n: @FieldType(Node.Data, "named_type"), flow: ?*Flow, scope: *const Element, given: ?*const Given, says: bool) Error!?Type {
        const file = scope.file;
        const name = n.name[0].data.identifier.text;
        const simple = n.name.len == 1;
        if (simple) if (given) |g| if (g.get(name)) |t| {
            if (n.arguments.len > 0) try r.say(says, file, .type_is_not_generic, node.range, &.{t.text()});
            return try r.maybeNull(t, n.nullable, says, file, node.range, t.text());
        };
        const found = try r.typeName(n.name, flow, scope, file, says) orelse return null;
        const e = found.shadow orelse found;
        switch (e.what) {
            .@"enum" => {
                if (n.arguments.len > 0) try r.say(says, file, .type_is_not_generic, node.range, &.{try e.internalName(r.a)});
                if (n.nullable) try r.say(says, file, .type_cannot_be_nullable, node.range, &.{try std.fmt.allocPrint(r.a, "{s}/i32", .{e.name})});
                return .i32;
            },
            .class => {
                const c = try r.classIncluding(e, if (n.arguments.len > 0) n.arguments else null, flow, scope, try clone(r.a, given), node, null, says) orelse return null;
                return if (n.nullable) c.asType().nullable() else c.asType();
            },
            .alias => |alias| {
                if (alias.type) |t| {
                    if (n.arguments.len > 0) try r.say(says, file, .type_is_not_generic, node.range, &.{try e.internalName(r.a)});
                    return try r.maybeNull(t, n.nullable, says, file, n.name[0].range, name);
                }
                if (alias.own) |own| if (simple) return r.ownType(own, node, n.arguments, scope, given, says);
                const d = alias.node.?.data.type;
                var types_ = given;
                var own_types: Given = .empty;
                if (d.type_parameters) |params| {
                    own_types = try clone(r.a, given);
                    _ = try r.typeArguments(params, n.arguments, flow, scope, &own_types, node.range, says) orelse return null;
                    types_ = &own_types;
                } else if (n.arguments.len > 0) try r.p().report(file, .type_is_not_generic, node.range, &.{name});
                const t = try r.typeOf(d.type, flow, e, types_, says) orelse return null;
                return try r.maybeNull(t, n.nullable, says, file, n.name[0].range, name);
            },
            .other => |what| {
                try r.say(says, file, .not_implemented, node.range, &.{what});
                return null;
            },
            else => {},
        }
        try r.say(says, file, .cannot_find_name, typeNameRange(n.name), &.{name});
        return null;
    }

    fn maybeNull(r: *Resolver, t: Type, nullable: bool, says: bool, file: *const File, at: Range, name: []const u8) Error!Type {
        if (!nullable) return t;
        if (!t.isReference()) try r.say(says, file, .type_cannot_be_nullable, at, &.{name});
        return t.nullable();
    }

    fn typeNameRange(name: []const *Node) Range {
        return name[0].range.join(name[name.len - 1].range);
    }

    fn ownType(r: *Resolver, own: program.Alias.Own, node: *const Node, arguments: []const *Node, scope: *const Element, given: ?*const Given, says: bool) Error!?Type {
        if (arguments.len != 1) {
            try r.say(says, scope.file, .expected_type_arguments_but_got, node.range, &.{ "1", try r.count(arguments.len) });
            return null;
        }
        const at = arguments[0];
        const t = try r.typeOf(at, null, scope, given, says) orelse return null;
        switch (own) {
            .native => return switch (t) {
                .i8, .i16, .i32, .isize, .auto => .i32,
                .u8, .u16, .u32, .bool, .usize => .u32,
                else => if (t.isReference()) .u32 else t,
            },
            .indexof => {
                if (t.class()) |c| if (c.operator(.@"[]", false)) |f| return f.signature.params[f.signature.params.len - 1];
            },
            .valueof => {
                if (try r.wrapper(t)) |c| if (c.operator(.@"[]", false)) |f| return f.signature.result;
            },
            .returnof => {
                if (t.signature()) |s| return s.result;
                try r.say(says, scope.file, .type_has_no_call_signatures, at.range, &.{t.text()});
                return null;
            },
            .nonnull => return t.nonNull(),
        }
        try r.say(says, scope.file, .index_signature_is_missing_in_type, at.range, &.{t.text()});
        return null;
    }

    fn functionType(r: *Resolver, f: @FieldType(Node.Data, "function_type"), flow: ?*Flow, scope: *const Element, given: ?*const Given, says: bool) Error!?*Signature {
        const this = if (f.this) |t| try r.typeOf(t, flow, scope, given, says) orelse return null else null;
        const params = try r.a.alloc(Type, f.parameters.len);
        var required: usize = 0;
        var rest = false;
        for (f.parameters, params, 1..) |x, *t, n| {
            const q = x.data.parameter;
            switch (q.kind) {
                .default => required = n,
                .rest => rest = true,
                .optional => {},
            }
            if (q.type.data == .omitted_type) {
                try r.say(says, scope.file, .type_expected, q.type.range, &.{});
                return null;
            }
            t.* = try r.typeOf(q.type, flow, scope, given, says) orelse return null;
            if (t.* == .void) {
                try r.say(says, scope.file, .type_is_illegal_in_this_context, q.type.range, &.{"void"});
                return null;
            }
        }
        const result = if (f.returns.data == .omitted_type) omitted: {
            try r.say(says, scope.file, .type_expected, f.returns.range, &.{});
            break :omitted .void;
        } else try r.typeOf(f.returns, flow, scope, given, says) orelse return null;
        return try r.signature(params, result, this, required, rest);
    }

    /// The one that is so.
    pub fn signature(r: *Resolver, params: []const Type, result: Type, this: ?Type, required: usize, rest: bool) Error!*Signature {
        const s = try r.a.create(Signature);
        s.* = .{ .ref = undefined, .id = r.signatures.count(), .params = params, .result = result, .this = this, .required = required, .rest = rest };
        const text = try s.text(r.a, false);
        const got = try r.signatures.getOrPut(r.a, text);
        if (got.found_existing) return got.value_ptr.*;
        got.value_ptr.* = s;
        const key = try s.text(r.a, true);
        s.ref = .{ .to = .{ .signature = s }, .names = .{
            .text = text,
            .nullable = try std.fmt.allocPrint(r.a, "({s}) | null", .{text}),
            .key = key,
            .nullable_key = try std.fmt.allocPrint(r.a, "({s})|null", .{key}),
        } };
        return s;
    }

    fn studied(r: *Resolver, file: *const File, name: *const Node, on: Target) Error!void {
        const s = r.p().study orelse return;
        if (!file.library) try s.refers.put(r.a, name, on);
    }

    /// What a type's name stands for.
    pub fn typeName(r: *Resolver, name: []const *Node, flow: ?*Flow, scope: *const Element, file: *const File, says: bool) Error!?*Element {
        const first = name[0].data.identifier.text;
        var e = (if (flow) |f| f.lookupType(first) else null) orelse try r.p().lookup(scope, first) orelse {
            try r.say(says, file, .cannot_find_name, typeNameRange(name), &.{first});
            return null;
        };
        try r.studied(file, name[0], .{ .element = e });
        for (name[1..], name[0 .. name.len - 1], 1..) |next, before, i| {
            const text = next.data.identifier.text;
            if (e.what == .other) {
                try r.say(says, file, .not_implemented, next.range, &.{e.what.other});
                return null;
            }
            e = e.member(text) orelse {
                try r.say(says, file, .property_does_not_exist_on_type, typeNameRange(name[i..]), &.{ text, before.data.identifier.text });
                return null;
            };
            try r.studied(file, next, .{ .element = e });
        }
        return e;
    }

    /// Those written as `nodes`, or what stands for them where left out;
    /// `given` becomes what the parameters stand for.
    pub fn typeArguments(r: *Resolver, params: []const *Node, nodes: []const *Node, flow: ?*Flow, scope: *const Element, given: *Given, at: Range, says: bool) Error!?[]const Type {
        var least: usize = 0;
        for (params) |x| if (x.data.type_parameter.default == null) {
            least += 1;
        };
        if (nodes.len < least or nodes.len > params.len) {
            const range = if (nodes.len > 0) nodes[0].range.join(nodes[nodes.len - 1].range) else at;
            try r.say(says, scope.file, .expected_type_arguments_but_got, range, &.{ try r.count(if (nodes.len < least) least else params.len), try r.count(nodes.len) });
            return null;
        }
        const out = try r.a.alloc(Type, params.len);
        const before = try given.clone(r.a);
        given.* = .empty;
        for (params, out, 0..) |x, *t, i| {
            t.* = (if (i < nodes.len)
                try r.typeOf(nodes[i], flow, scope, &before, says)
            else
                try r.typeOf(x.data.type_parameter.default.?, flow, scope, &(try given.clone(r.a)), says)) orelse return null;
            try given.put(r.a, x.data.type_parameter.name.data.identifier.text, t.*);
        }
        return out;
    }

    /// The class with the members of `t`: its own, or that of a number or
    /// a function.
    pub fn wrapper(r: *Resolver, t: Type) Error!?*Class {
        if (t.class()) |c| return c;
        if (t.signature()) |s| {
            const c = (try r.class(try r.p().classNamed("Function"), try r.a.dupe(Type, &.{s.asType()}), .empty, true)).?;
            c.wraps = s.asType();
            return c;
        }
        const name = switch (t) {
            .void => return null,
            .auto, .i32 => "I32",
            inline else => |k| if (comptime std.enums.tagName(Type, k)) |n| comptime name: {
                const upper = [_]u8{std.ascii.toUpper(n[0])} ++ n[1..].*;
                break :name &upper;
            } else unreachable,
            _ => unreachable,
        };
        const c = (try r.class(try r.p().classNamed(name), null, .empty, true)).?;
        c.wraps = if (t == .auto) .i32 else t;
        return c;
    }

    pub fn library(r: *Resolver, name: []const u8, arguments: ?[]const Type) Error!*Class {
        return (try r.class(try r.p().classNamed(name), if (arguments) |x| try r.a.dupe(Type, x) else null, .empty, true)).?;
    }

    pub fn string(r: *Resolver) Error!Type {
        return (try r.library("String", null)).asType();
    }

    // Type arguments worked out from a call

    /// The function a call of `e` calls.
    pub fn inferCall(r: *Resolver, node: *const Node, e: *Element, flow: *Flow, says: bool) Error!?*Function {
        const s = node.data.call;
        const file = flow.source.scope.file;
        const f = &e.what.function;
        if (s.type_arguments) |nodes| {
            if (!f.generic()) {
                try r.say(says, file, .type_is_not_generic, s.callee.range, &.{try e.internalName(r.a)});
                return null;
            }
            return r.functionIncluding(e, nodes, flow.source.scope, try flow.source.given.clone(r.a), node, says);
        }
        if (!f.generic()) return r.function(e, null, .empty, says);
        const found = try r.infer(node, e, f.node.type_parameters.?, flow, says) orelse return null;
        return r.function(e, found, try flow.source.given.clone(r.a), says);
    }

    fn infer(r: *Resolver, node: *const Node, e: *Element, params: []const *Node, flow: *Flow, says: bool) Error!?[]const Type {
        const file = flow.source.scope.file;
        const arguments = if (node.data == .call) node.data.call.arguments else node.data.new.arguments;
        var given = try flow.source.given.clone(r.a);
        var own: std.StringHashMapUnmanaged(void) = .empty;
        for (params) |x| {
            const name = x.data.type_parameter.name.data.identifier.text;
            try given.put(r.a, name, .auto);
            try own.put(r.a, name, {});
        }
        const parameters = e.what.function.parameters();
        for (parameters, 0..) |x, i| {
            const q = x.data.parameter;
            const from = if (i < arguments.len) arguments[i] else q.initializer orelse {
                if (q.kind == .optional) continue;
                if (q.kind == .rest) {
                    try r.say(says, file, .type_argument_expected, (if (arguments.len > 0)
                        arguments[0].range.join(arguments[arguments.len - 1].range)
                    else if (node.data == .call) node.data.call.callee.range else typeNameRange(node.data.new.type)).atEnd(), &.{});
                } else try r.say(says, file, .expected_arguments_but_got, node.range, &.{ try r.count(parameters.len), try r.count(arguments.len) });
                return null;
            };
            const at = if (q.kind == .rest) q.type.data.named_type.arguments[0] else q.type;
            if (!mentions(at, params)) continue;
            if (try r.expression(from, flow, .auto, false)) |t| try r.propagate(at, t, e, &given, &own);
        }
        const out = try r.a.alloc(Type, params.len);
        for (params, out) |x, *t| {
            const d = x.data.type_parameter;
            t.* = given.get(d.name.data.identifier.text).?;
            if (t.* != .auto) continue;
            if (d.default) |default| {
                const from: ?*const Given = switch (e.parent.?.what) {
                    .instance => |c| &c.given,
                    .body => |f| &f.given,
                    else => null,
                };
                t.* = try r.typeOf(default, null, e, from, says) orelse return null;
                continue;
            }
            const at = if (node.data == .call) node.data.call.callee.range else typeNameRange(node.data.new.type);
            try r.say(says, file, .type_argument_expected, at.atEnd(), &.{});
            return null;
        }
        return out;
    }

    /// Whether a type is written with one of these.
    fn mentions(node: *const Node, params: []const *Node) bool {
        switch (node.data) {
            .named_type => |n| {
                if (n.name.len == 1) for (params) |x|
                    if (std.mem.eql(u8, x.data.type_parameter.name.data.identifier.text, n.name[0].data.identifier.text)) return true;
                for (n.arguments) |x| if (mentions(x, params)) return true;
            },
            .function_type => |f| {
                for (f.parameters) |x| if (mentions(x.data.parameter.type, params)) return true;
                if (mentions(f.returns, params)) return true;
                if (f.this) |t| if (mentions(t, params)) return true;
            },
            .tuple_type => |t| for (t.elements) |x| if (mentions(x, params)) return true,
            else => {},
        }
        return false;
    }

    fn propagate(r: *Resolver, node: *const Node, t: Type, e: *Element, given: *Given, own: *const std.StringHashMapUnmanaged(void)) Error!void {
        switch (node.data) {
            .named_type => |n| {
                if (n.arguments.len > 0) {
                    const c = t.class() orelse return;
                    const of = try r.typeName(n.name, null, e, e.file, true) orelse return;
                    if (of.what != .class or c.prototype != of) return;
                    const has = c.arguments orelse return;
                    if (has.len != n.arguments.len) return;
                    for (n.arguments, has) |x, u| try r.propagate(x, u, e, given, own);
                } else {
                    const name = n.name[0].data.identifier.text;
                    const now = given.get(name) orelse return;
                    if (now == .auto or (own.contains(name) and now.assignable(t, false))) try given.put(r.a, name, t);
                }
            },
            .function_type => |f| {
                const s = t.signature() orelse return;
                for (0..@min(s.params.len, f.parameters.len)) |i|
                    try r.propagate(f.parameters[i].data.parameter.type, s.params[i], e, given, own);
                if (s.result != .void) try r.propagate(f.returns, s.result, e, given, own);
                if (s.this) |u| if (f.this) |x| try r.propagate(x, u, e, given, own);
            },
            else => {},
        }
    }

    // Functions

    pub fn functionIncluding(r: *Resolver, e: *Element, nodes: []const *Node, scope: *const Element, types_: Given, at: *const Node, says: bool) Error!?*Function {
        const f = &e.what.function;
        var given = types_;
        if (!f.generic()) {
            if (nodes.len == 0) return r.function(e, null, given, says);
            try r.say(says, scope.file, .type_is_not_generic, at.range, &.{try e.internalName(r.a)});
            return null;
        }
        if (e.flags.instance) if (e.class()) |c| if (c.arguments) |has| {
            for (c.prototype.what.class.node.type_parameters.?, has) |x, t| try given.put(r.a, x.data.type_parameter.name.data.identifier.text, t);
        };
        const found = try r.typeArguments(f.node.type_parameters.?, nodes, null, scope, &given, at.range, says) orelse return null;
        return r.function(e, found, given, says);
    }

    fn keyOf(r: *Resolver, arguments: ?[]const Type) Error![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        for (arguments orelse &.{}, 0..) |t, i| {
            if (i > 0) try out.append(r.a, ',');
            try out.appendSlice(r.a, t.key());
        }
        return out.items;
    }

    /// `e` as made for its type arguments.
    pub fn function(r: *Resolver, e: *Element, arguments: ?[]const Type, types_: Given, says: bool) Error!?*Function {
        const f = &e.what.function;
        const key = try r.keyOf(arguments);
        if (f.instances.get(key)) |made| return made;
        const scope = e.parent.?;
        const file = e.file;
        var given = types_;
        const c = if (e.flags.instance) e.class() else null;
        if (c) |k| if (k.arguments) |has| for (k.prototype.what.class.node.type_parameters.?, has) |x, t|
            try given.put(r.a, x.data.type_parameter.name.data.identifier.text, t);
        if (arguments) |has| for (f.node.type_parameters.?, has) |x, t|
            try given.put(r.a, x.data.type_parameter.name.data.identifier.text, t);
        const s = f.node.signature.data.function_type;
        var this: ?Type = null;
        if (s.this) |t| {
            this = try r.typeOf(t, null, scope, &given, says) orelse return null;
        } else if (c) |k| this = k.asType();
        if (this) |t| try given.put(r.a, "this", t);
        const params = try r.a.alloc(Type, s.parameters.len);
        var required: usize = 0;
        var rest = false;
        for (s.parameters, params, 1..) |x, *t, n| {
            const q = x.data.parameter;
            switch (q.kind) {
                .default => required = n,
                .rest => rest = true,
                .optional => {},
            }
            if (q.type.data == .omitted_type) {
                try r.say(says, file, .type_expected, q.type.range, &.{});
                return null;
            }
            t.* = try r.typeOf(q.type, null, scope, &given, says) orelse return null;
            if (t.* == .void) {
                try r.say(says, file, .type_expected, q.type.range, &.{});
                return null;
            }
        }
        const result = if (e.flags.set) .void else if (e.flags.constructor) c.?.asType() else if (s.returns.data == .omitted_type) {
            try r.say(says, file, .type_expected, s.returns.range, &.{});
            return null;
        } else try r.typeOf(s.returns, null, scope, &given, says) orelse return null;
        const made = try r.newFunction(e, arguments, given, try r.signature(params, result, this, required, rest), key);
        try e.what.function.instances.put(r.a, key, made);
        if (c) |k| try r.checkOverride(k, made, arguments, says);
        return made;
    }

    pub fn newFunction(r: *Resolver, e: *Element, arguments: ?[]const Type, given: Given, s: *const Signature, key: []const u8) Error!*Function {
        const made = try r.a.create(Function);
        made.* = .{
            .node = e.what.function.node,
            .element = e,
            .self = .{
                .node = e.node,
                .name = if (key.len == 0) e.name else try std.fmt.allocPrint(r.a, "{s}<{s}>", .{ e.name, key }),
                .parent = e.parent,
                .file = e.file,
                .flags = e.flags,
                .exported = e.exported,
                .module_export = e.module_export,
                .decorators = e.decorators,
                .decorator_nodes = e.decorator_nodes,
                .module_name = e.module_name,
                .what = undefined,
            },
            .arguments = arguments,
            .given = given,
            .signature = s,
        };
        made.self.what = .{ .body = made };
        const name = try made.self.internalName(r.a);
        if ((try r.functions.getOrPut(r.a, name)).found_existing) {
            try r.p().report(e.file, .duplicate_function_implementation, made.node.name.range, &.{});
            made.state = .failed;
        }
        return made;
    }

    /// Whether a method may stand for the one its class inherits.
    fn checkOverride(r: *Resolver, c: *Class, f: *Function, arguments: ?[]const Type, says: bool) Error!void {
        const name = nameOf(f.node.name);
        const old = (c.base orelse return).self.member(name) orelse return;
        r.overrides = true;
        const at = f.element.signatureRange();
        const fits = fits: {
            if (f.element.flags.get or f.element.flags.set) {
                if (old.what != .property) break :fits false;
                const x = try r.property(old, says) orelse break :fits false;
                const g = (if (f.element.flags.get) x.getter else x.setter) orelse break :fits false;
                break :fits f.signature.assignable(g.signature, true);
            }
            if (f.element.flags.constructor) return;
            if (old.what != .function) break :fits false;
            if (old.what.function.generic() != (arguments != null and arguments.?.len > 0))
                return r.say(true, f.element.file, .cannot_override_generic_method_with_a_non_generic_method_or_vice_versa, at, &.{name});
            const g = try r.function(old, arguments, .empty, false) orelse break :fits false;
            break :fits f.signature.assignable(g.signature, true);
        };
        if (!fits) try r.p().report(f.element.file, .this_overload_signature_is_not_compatible_with_its_implementation_signature, at, &.{});
    }

    /// The methods that stand for `f` in classes below its own.
    pub fn standingFor(r: *Resolver, f: *Function) Error![]const *Function {
        var out: std.AutoArrayHashMapUnmanaged(*Function, void) = .empty;
        const c = f.element.class().?;
        const e = f.element;
        var i: usize = 0;
        while (i < e.what.function.overrides.count()) : (i += 1) {
            const m = e.what.function.overrides.keys()[i];
            const of = m.parent.?;
            var j: usize = 0;
            while (j < of.what.class.instances.count()) : (j += 1) {
                const d = of.what.class.instances.values()[j];
                if (!d.assignable(c)) continue;
                if (e.flags.get or e.flags.set) {
                    const x = try r.property(d.self.member(nameOf(e.what.function.node.name)).?, true) orelse continue;
                    if (if (e.flags.get) x.getter else x.setter) |g| try out.put(r.a, g, {});
                } else if (d.self.member(m.name)) |b| {
                    if (b.what.function.generic() == e.what.function.generic())
                        if (try r.function(b, f.arguments, .empty, true)) |g| try out.put(r.a, g, {});
                }
            }
        }
        return out.keys();
    }

    pub fn property(r: *Resolver, e: *Element, says: bool) Error!?*Property {
        const x = &e.what.property;
        if (x.instance) |made| return made;
        const made = try r.a.create(Property);
        made.* = .{ .element = e };
        x.instance = made;
        var known = false;
        if (x.getter) |g| if (try r.function(g, null, .empty, says)) |f| {
            made.getter = f;
            made.type = f.signature.result;
            known = true;
        };
        if (x.setter) |g| if (try r.function(g, null, .empty, says)) |f| {
            made.setter = f;
            if (!known) made.type = f.signature.params[0];
        };
        if (made.getter) |g| if (made.setter) |s| {
            const a = g.element;
            const b = s.element;
            if (!(a.isPublic() or (if (a.flags.private) b.flags.private else b.flags.private or b.flags.protected)))
                try r.p().report(e.file, .get_accessor_must_be_at_least_as_accessible_as_the_setter, a.node.?.range, &.{nameOf(a.node.?)});
        };
        return made;
    }

    // Classes

    /// `node`: where it is asked for; `new`: that, where its type arguments
    /// may be worked out from what its constructor is given.
    pub fn classIncluding(r: *Resolver, e: *Element, nodes: ?[]const *Node, flow: ?*Flow, scope: *const Element, types_: Given, at: *const Node, new: ?*const Node, says: bool) Error!?*Class {
        const k = &e.what.class;
        var given = types_;
        if (!k.generic()) {
            if (nodes != null and nodes.?.len > 0) {
                try r.say(says, scope.file, .type_is_not_generic, at.range, &.{try e.internalName(r.a)});
                return null;
            }
            return r.class(e, null, given, says);
        }
        var constructor: ?*Element = null;
        var up: ?*Element = e;
        while (up) |b| : (up = b.what.class.base) if (b.what.class.constructor) |c| {
            constructor = c;
            break;
        };
        const params = k.node.type_parameters.?;
        const found = (if (nodes == null and new != null and constructor != null and flow != null and given.count() == 0)
            try r.infer(new.?, constructor.?, params, flow.?, true)
        else
            try r.typeArguments(params, nodes orelse &.{}, flow, scope, &given, at.range, says)) orelse return null;
        return r.class(e, found, given, says);
    }

    /// `e` as made for its type arguments.
    pub fn class(r: *Resolver, e: *Element, arguments: ?[]const Type, types_: Given, says: bool) Error!?*Class {
        if (!r.started) {
            // Their IDs are fixed.
            r.started = true;
            for ([_][]const u8{ "Object", "ArrayBuffer", "String", "ArrayBufferView" }) |name| _ = try r.library(name, null);
        }
        const k = &e.what.class;
        const key = try r.keyOf(arguments);
        if (k.instances.get(key)) |made| return made;
        var given = types_;
        if (arguments) |has| for (k.node.type_parameters.?, has) |x, t|
            try given.put(r.a, x.data.type_parameter.name.data.identifier.text, t);
        const c = try r.a.create(Class);
        c.* = .{
            .self = e.*,
            .prototype = e,
            .ref = undefined,
            .arguments = arguments,
            .given = given,
        };
        c.self.members = .empty;
        c.self.what = .{ .instance = c };
        if (key.len > 0) c.self.name = try std.fmt.allocPrint(r.a, "{s}<{s}>", .{ e.name, key });
        const name = try c.self.internalName(r.a);
        c.ref = .{ .to = .{ .class = c }, .names = .{
            .text = name,
            .nullable = try std.mem.concat(r.a, u8, &.{ name, " | null" }),
            .key = name,
            .nullable_key = try std.mem.concat(r.a, u8, &.{ name, "|null" }),
        } };
        if (!c.unmanaged()) {
            c.id = @intCast(r.managed.items.len);
            try r.managed.append(r.a, c);
        }
        try k.instances.put(r.a, key, c);
        try r.pending.put(r.a, c, {});
        var waits = false;
        if (k.base) |b| {
            if (try r.within(e, b)) return null;
            const at = k.node.extends.?;
            const n = at.data.named_type.arguments;
            const base = try r.classIncluding(b, if (n.len > 0) n else null, null, e.parent.?, try given.clone(r.a), at, null, says) orelse return null;
            try c.setBase(r.a, base);
            if (r.pending.contains(base)) waits = true;
        } else if (k.extends_object) try c.setBase(r.a, try r.library("Object", null));
        for (k.interfaces.items, 0..) |i, n| {
            if (try r.within(e, i)) return null;
            const at = k.node.implements.?[n];
            const nodes = at.data.named_type.arguments;
            const face = try r.classIncluding(i, if (nodes.len > 0) nodes else null, null, e.parent.?, try given.clone(r.a), at, null, says) orelse return null;
            try c.addInterface(r.a, face);
            if (r.pending.contains(face)) waits = true;
        }
        if (!waits) try r.finish(c, says);
        return c;
    }

    fn within(r: *Resolver, e: *Element, base: *Element) Error!bool {
        var at: ?*Element = base;
        while (at) |b| : (at = b.what.class.base) if (b == e) {
            try r.p().report(e.file, .is_referenced_directly_or_indirectly_in_its_own_base_expression, e.node.?.range, &.{try e.internalName(r.a)});
            return true;
        };
        return false;
    }

    /// Whether `m` of `c` may be seen by whom `old` of `base` may be.
    fn checkVisibility(r: *Resolver, m: *Element, c: *const Element, old: *Element, base: *const Element, says: bool) Error!bool {
        const at = m.node.?.range;
        const less = [_][]const u8{ m.name, try c.internalName(r.a), try base.internalName(r.a) };
        const more = [_][]const u8{ m.name, less[2], less[1] };
        const code: Code, const args: []const []const u8 = if (m.flags.constructor)
            if (old.flags.private) .{ .cannot_extend_a_class, &.{less[2]} } else return true
        else if (m.flags.private)
            if (old.flags.private) .{ .types_have_separate_declarations_of_a_private_property, &.{m.name} } else .{ .property_is_private_in_type_but_not_in_type, &less }
        else if (m.flags.protected)
            if (old.flags.private) .{ .property_is_private_in_type_but_not_in_type, &more } else if (old.isPublic()) .{ .property_is_protected_in_type_but_public_in_type, &less } else return true
        else if (old.flags.private)
            .{ .property_is_private_in_type_but_not_in_type, &more }
        else if (old.flags.protected)
            .{ .property_is_protected_in_type_but_public_in_type, &more }
        else
            return true;
        try r.say(says, m.file, code, at, args);
        return false;
    }

    /// Its members, and where its fields are.
    fn finish(r: *Resolver, c: *Class, says: bool) Error!void {
        const a = r.a;
        const k = &c.prototype.what.class;
        const members = &c.self.members;
        var missing: program.Members = .empty;
        for (c.interfaces.keys()) |i| for (i.self.members.keys(), i.self.members.values()) |name, m| {
            if (members.get(name)) |had| if (!try r.checkVisibility(had, &c.self, m, &i.self, says)) continue;
            try members.put(a, name, m);
            try missing.put(a, name, m);
        };
        var size: u32 = 0;
        if (c.base) |b| {
            for (b.self.members.keys(), b.self.members.values()) |name, m| {
                if (k.extends_object and m.flags.static) continue;
                if (members.get(name)) |had| if (!try r.checkVisibility(had, &c.self, m, &b.self, says)) continue;
                try members.put(a, name, m);
                if (m.flags.abstract) try missing.put(a, name, m) else _ = missing.orderedRemove(name);
            }
            size = b.size;
        }
        for (k.members.values()) |m| {
            if (c.base) |b| if (b.self.member(m.name)) |old| {
                _ = try r.checkVisibility(m, &c.self, old, &b.self, says);
            };
            own: switch (m.what) {
                .function => try members.put(a, m.name, try r.boundTo(m, c)),
                .property => {
                    const e = try r.boundTo(m, c);
                    if (e.what.property.field == null) {
                        try members.put(a, m.name, e);
                        break :own;
                    }
                    const x = try r.property(e, says) orelse break :own;
                    if (x.type == .void) break :own;
                    if (c.base) |b| if (b.field(m.name)) |old| {
                        if (old.type != x.type) {
                            try r.p().report(m.file, .property_in_type_is_not_assignable_to_the_same_property_in_base_type, m.node.?.range, &.{ m.name, try c.self.internalName(a), try b.self.internalName(a) });
                            break :own;
                        }
                        x.offset = old.offset;
                    };
                    if (x.offset == null) {
                        size = std.mem.alignForward(u32, size, x.type.bytes());
                        x.offset = size;
                        size += x.type.bytes();
                    }
                    try members.put(a, m.name, e);
                },
                else => unreachable,
            }
            if (!m.flags.abstract and !m.flags.generic) _ = missing.orderedRemove(m.name);
        }
        if (!k.interface) {
            if (!c.self.flags.abstract) for (missing.keys(), missing.values()) |name, m|
                try r.p().report(c.self.file, .non_abstract_class_does_not_implement_inherited_abstract_member, c.self.node.?.range, &.{ try c.self.internalName(a), name, try m.parent.?.internalName(a) });
            c.size = size;
            if (members.get("constructor")) |e| if (e.parent == &c.self) {
                c.constructor = try r.function(e, null, try c.given.clone(a), says);
            };
        }
        for (k.operators.keys(), k.operators.values()) |op, e| {
            if (e.what.function.generic()) continue;
            const f = try r.function(if (e.flags.instance) try r.boundTo(e, c) else e, null, .empty, says) orelse continue;
            switch (op) {
                .prefix_increment, .prefix_decrement, .postfix_increment, .postfix_decrement => if (e.flags.instance and !f.signature.result.assignable(c.asType(), false))
                    try r.say(says, e.file, .type_is_not_assignable_to_type, e.what.function.node.signature.data.function_type.returns.range, &.{ f.signature.result.text(), c.asType().text() }),
                else => {},
            }
            try c.operators.put(a, op, f);
            if (op == .@"[]") c.index = f.signature.result;
            if (op == .@"[]" or op == .@"[]=") c.has_index = true;
        }
        _ = r.pending.orderedRemove(c);
        c.pending = false;
        // Those that waited for it.
        for (try a.dupe(*Class, r.pending.keys())) |other| {
            if (!r.pending.contains(other)) continue;
            var depends = other.base == c;
            const waits = for (other.interfaces.keys()) |i| {
                if (i == c) depends = true else if (r.pending.contains(i)) break true;
            } else false;
            if (depends and !waits) try r.finish(other, says);
        }
    }

    /// A member as `c` has it.
    pub fn boundTo(r: *Resolver, m: *Element, c: *Class) Error!*Element {
        const bound = switch (m.what) {
            .function => |*f| &f.bound,
            .property => |*x| &x.bound,
            else => unreachable,
        };
        if (bound.get(c)) |e| return e;
        const e = try r.a.create(Element);
        e.* = m.*;
        e.parent = &c.self;
        switch (e.what) {
            .function => |*f| {
                f.bound = .empty;
                f.instances = .empty;
            },
            .property => |*x| {
                x.bound = .empty;
                x.instance = null;
                if (x.getter) |g| x.getter = try r.boundTo(g, c);
                if (x.setter) |g| x.setter = try r.boundTo(g, c);
            },
            else => unreachable,
        }
        try bound.put(r.a, c, e);
        return e;
    }

    // Expressions

    fn globalType(r: *Resolver, e: *Element, says: bool) Error!?Type {
        const g = &e.what.global;
        if (g.type) |t| return t;
        g.type = if (g.type_node) |t|
            try r.typeOf(t, null, e.parent.?, null, says)
        else if (g.initializer) |x|
            try r.expression(x, &e.file.flow, .auto, says)
        else
            null;
        return g.type;
    }

    /// The type of what `on` refers to; null where it is no value.
    pub fn typeOfTarget(r: *Resolver, on: Target) Error!?Type {
        const t: Type = switch (on) {
            .local => |l| l.type,
            .class => |c| c.asType(),
            .function => |f| f.signature.asType(),
            .property => |x| x.type,
            .index => |c| c.index orelse .void,
            .element => |e| switch (e.what) {
                .global => try r.globalType(e, false) orelse return null,
                .@"enum", .value => .i32,
                .alias => |x| x.type orelse .void,
                else => return null,
            },
        };
        if (try r.wrapper(t)) |c| if (c.wraps) |w| return if (t == .auto) t else w;
        return t;
    }

    fn classOf(r: *Resolver, t: Type) Error!?Target {
        return if (try r.wrapper(t)) |c| .{ .class = c } else null;
    }

    fn unwrapped(whole: *const Node) *const Node {
        var node = whole;
        while (node.data == .parenthesized) node = node.data.parenthesized.expression;
        return node;
    }

    pub fn targetName(r: *Resolver, on: Target) Error![]const u8 {
        return switch (on) {
            .element => |e| e.internalName(r.a),
            .class => |c| c.self.internalName(r.a),
            .function => |f| f.self.internalName(r.a),
            .property => |x| x.element.internalName(r.a),
            .local => |l| l.name,
            .index => |c| std.mem.concat(r.a, u8, &.{ try c.self.internalName(r.a), "[]" }),
        };
    }

    /// What an expression refers to: something with a name, or the class of
    /// its value.
    pub fn lookup(r: *Resolver, whole: *const Node, flow: *Flow, want: Type, says: bool) Error!?Target {
        const node = unwrapped(whole);
        const file = flow.source.scope.file;
        switch (node.data) {
            .identifier, .true, .false, .null => return r.lookupName(node, flow, flow.source.scope, says),
            .property_access => return r.lookupMember(node, flow, want, says),
            .element_access => |x| {
                const t = try r.expression(x.expression, flow, want, says) orelse return null;
                var at = try r.wrapper(t);
                while (at) |c| : (at = c.base) if (c.has_index) {
                    r.this = x.expression;
                    r.index = x.element;
                    return .{ .index = c };
                };
                try r.say(says, file, .index_signature_is_missing_in_type, x.expression.range, &.{t.text()});
                return null;
            },
            .assertion => |x| switch (x.kind) {
                .as, .prefix => {
                    const t = try r.typeOf(x.type.?, null, flow.source.scope, flow.source.given, says) orelse return null;
                    if (try r.classOf(t)) |c| return c;
                    try r.say(says, file, .type_is_illegal_in_this_context, node.range, &.{t.text()});
                    r.this = null;
                    r.index = null;
                    return null;
                },
                .non_null => return r.lookup(x.expression, flow, want, says),
                .@"const" => {
                    try r.p().report(file, .not_implemented, node.range, &.{"Const assertion"});
                    return null;
                },
            },
            .comma => |x| return r.lookup(x.expressions[x.expressions.len - 1], flow, want, says),
            .this => {
                r.this = null;
                r.index = null;
                if (flow.isInline()) if (flow.lookup("this")) |l| return .{ .local = l };
                if (flow.source.function) |f| if (f.self.parent) |e| return if (e.what == .instance) .{ .class = e.what.instance } else .{ .element = e };
                return .{ .element = &flow.source.scope.file.element };
            },
            .super => {
                if (flow.isInline()) if (flow.lookup("super")) |l| {
                    r.this = null;
                    r.index = null;
                    return .{ .local = l };
                };
                if (flow.source.function) |f| if (f.element.class()) |c| if (c.base) |b| {
                    r.this = null;
                    r.index = null;
                    return .{ .class = b };
                };
                try r.say(says, file, .super_can_only_be_referenced_in_a_derived_class, node.range, &.{});
                return null;
            },
            .integer, .float, .string, .template, .regexp, .array, .object => {
                r.this = node;
                r.index = null;
                return .{ .class = try r.literal(node, flow, want, says) orelse return null };
            },
            .new => |x| {
                const e = try r.typeName(x.type, flow, flow.source.scope, file, says) orelse return null;
                if (e.what == .class and !e.what.class.interface)
                    return .{ .class = try r.classIncluding(e, x.type_arguments, flow, flow.source.scope, try flow.source.given.clone(r.a), node, node, says) orelse return null };
                try r.say(says, file, .this_expression_is_not_constructable, node.range, &.{});
                return null;
            },
            .instance_of => return r.classOf(.bool),
            else => {
                const t = try r.resolved(node, flow, want, says) orelse return null;
                if (try r.classOf(t)) |c| return c;
                switch (node.data) {
                    .unary_prefix, .unary_postfix => {
                        const op = if (node.data == .unary_prefix) node.data.unary_prefix.operator else node.data.unary_postfix.operator;
                        try r.say(says, file, .the_operator_cannot_be_applied_to_type, node.range, &.{ @tagName(op), t.text() });
                    },
                    else => try r.say(says, file, .type_is_illegal_in_this_context, node.range, &.{t.text()}),
                }
                return null;
            },
        }
    }

    /// `space`: where to look last.
    pub fn lookupName(r: *Resolver, node: *const Node, flow: *Flow, space: *const Element, says: bool) Error!?Target {
        if (node.data != .identifier) {
            const t = try r.resolved(node, flow, .auto, says) orelse return null;
            return r.classOf(t);
        }
        const name = node.data.identifier.text;
        const file = flow.source.scope.file;
        r.this = null;
        r.index = null;
        const on: Target = if (flow.lookup(name)) |l|
            .{ .local = l }
        else if (flow.outerLocal(name)) |l|
            .{ .local = l }
        else if (try r.p().lookup(flow.source.scope, name)) |e|
            .{ .element = e }
        else if (space.lookup(name)) |e|
            .{ .element = e }
        else {
            try r.say(says, file, .cannot_find_name, node.range, &.{name});
            return null;
        };
        try r.studied(file, node, on);
        return on;
    }

    fn lookupMember(r: *Resolver, node: *const Node, flow: *Flow, want: Type, says: bool) Error!?Target {
        const x = node.data.property_access;
        const file = flow.source.scope.file;
        const name = x.property.data.identifier.text;
        const at = x.property.range;
        var on = try r.lookup(x.expression, flow, want, says) orelse return null;
        // What has the member: a class where it is a value.
        const value: ?Type = switch (on) {
            .local => |l| l.type,
            .property => |q| property: {
                const g = q.getter orelse {
                    try r.p().report(file, .property_only_has_a_setter_and_is_missing_a_getter, x.expression.range, &.{q.element.name});
                    return null;
                };
                break :property g.signature.result;
            },
            .index => |c| index: {
                const f = c.operator(.@"[]", false) orelse {
                    try r.say(says, file, .index_signature_is_missing_in_type, r.index.?.range, &.{try c.self.internalName(r.a)});
                    return null;
                };
                break :index f.signature.result;
            },
            .element => |e| switch (e.what) {
                .global => try r.globalType(e, says) orelse return null,
                .value => .i32,
                .property => property: {
                    const q = try r.property(e, says) orelse return null;
                    const g = q.getter orelse {
                        try r.p().report(file, .property_only_has_a_setter_and_is_missing_a_getter, x.expression.range, &.{e.name});
                        return null;
                    };
                    break :property g.signature.result;
                },
                .function => |f| function: {
                    if (e.shadow) |s| {
                        if (s.what == .other) {
                            on = .{ .element = s };
                            break :function null;
                        }
                        const t = s.what.alias.type orelse (if (s.what == .alias and s.what.alias.node != null) try r.typeOf(s.what.alias.node.?.data.type.type, null, s.parent.?, null, says) else null) orelse break :function null;
                        s.what.alias.type = t;
                        if (t.class()) |c| on = .{ .element = c.prototype };
                    } else if (!f.generic() and e.member(name) == null) {
                        if (try r.function(e, null, .empty, false)) |g| if (try r.wrapper(g.signature.asType())) |c| {
                            on = .{ .class = c };
                        };
                    }
                    break :function null;
                },
                else => null,
            },
            else => null,
        };
        if (value) |t| {
            if (t == .void) return null;
            on = try r.classOf(t) orelse {
                try r.say(says, file, .property_does_not_exist_on_type, at, &.{ name, t.text() });
                return null;
            };
        }
        if (r.p().study) |s| if (!file.library) try s.on.put(r.a, node, on);
        const found: ?*Element = switch (on) {
            .class => |c| up: {
                var k: ?*Class = c;
                while (k) |b| : (k = b.base) if (b.self.member(name)) |m| break :up m;
                break :up null;
            },
            .element => |e| if (e.what == .class) up: {
                var k: ?*Element = e;
                while (k) |b| : (k = b.what.class.base) if (b.member(name)) |m| break :up m;
                break :up null;
            } else if (e.what == .other) {
                try r.say(says, file, .not_implemented, x.expression.range, &.{e.what.other});
                return null;
            } else e.member(name),
            .function => |f| f.self.member(name),
            else => null,
        };
        const e = found orelse {
            try r.say(says, file, .property_does_not_exist_on_type, at, &.{ name, try r.targetName(on) });
            return null;
        };
        r.index = null;
        const inside = on == .class or on.element.what == .class;
        if (inside and e.what == .property) {
            const q = try r.property(e, says) orelse return null;
            r.this = if (e.flags.static) null else x.expression;
            try r.studied(file, x.property, .{ .property = q });
            return .{ .property = q };
        }
        r.this = x.expression;
        try r.studied(file, x.property, .{ .element = e });
        return .{ .element = e };
    }

    /// The class of what a literal is.
    fn literal(r: *Resolver, node: *const Node, flow: *Flow, want: Type, says: bool) Error!?*Class {
        const file = flow.source.scope.file;
        switch (node.data) {
            .integer => |v| return r.wrapper(try r.integerType(node, v, false, want, file)),
            .float => return r.wrapper(if (want == .f32) .f32 else .f64),
            .string, .template => return try r.library("String", null),
            .regexp => return try r.library("RegExp", null),
            .object => {
                if (want.class()) |c| return c;
                try r.say(says, file, .expression_cannot_be_represented_by_a_type, node.range, &.{});
                return null;
            },
            .array => |x| {
                const prototype = try r.p().classNamed("Array");
                if (want.class()) |c| if (c.prototype == prototype) return c;
                var t: Type = .auto;
                var nulls: usize = 0;
                for (x.elements) |e| {
                    if (e.data == .omitted) continue;
                    if (e.data == .null and x.elements.len > 1) {
                        nulls += 1;
                        continue;
                    }
                    const u = try r.expression(e, flow, t, true) orelse return null;
                    if (t == .auto) t = u else if (u != t) t = Type.common(t, u, t, false) orelse t;
                }
                if (t == .auto) {
                    // All null.
                    if (nulls == x.elements.len) t = .usize else {
                        try r.say(says, file, .the_type_argument_for_type_parameter_cannot_be_inferred_from_the_usage, node.range, &.{"T"});
                        return null;
                    }
                }
                if (nulls > 0) t = t.nullable();
                return r.class(prototype, try r.a.dupe(Type, &.{t}), .empty, true);
            },
            else => unreachable,
        }
    }

    fn integerType(r: *Resolver, node: *const Node, digits: u64, negative: bool, want: Type, file: *const File) Error!Type {
        var v: i64 = @bitCast(digits);
        if (negative) {
            if (digits > 1 << 63) {
                try r.p().report(file, .literal_does_not_fit_into_i64_or_u64_types, node.range, &.{file.tree.?.source[node.range.start - 1 .. node.range.end]});
            } else if (v == 0) {
                if (want.isFloat()) return want;
                if (!want.isInteger()) return .f64;
            }
            v = -%v;
        }
        return integerFor(want, v);
    }

    /// The type of an integer written where `want` is wanted.
    pub fn integerFor(want: Type, v: i64) Type {
        if (want == .auto) return if (holds(.i32, v)) .i32 else if (holds(.u32, v)) .u32 else .i64;
        if (want.isNumber() and holds(want, v)) return want;
        return integerFor(.auto, v);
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

    /// The type of an expression, not compiled.
    pub fn expression(r: *Resolver, whole: *const Node, flow: *Flow, want: Type, says: bool) Error!?Type {
        if (r.busy.contains(whole)) return null;
        try r.busy.put(r.a, whole, {});
        defer _ = r.busy.remove(whole);
        return r.resolved(whole, flow, want, says);
    }

    fn resolved(r: *Resolver, whole: *const Node, flow: *Flow, want: Type, says: bool) Error!?Type {
        const node = unwrapped(whole);
        const file = flow.source.scope.file;
        switch (node.data) {
            .true, .false, .instance_of => return .bool,
            .null => return if (want.isReference()) want.nullable() else .usize,
            .assertion => |x| switch (x.kind) {
                .as, .prefix => return r.typeOf(x.type.?, null, flow.source.scope, flow.source.given, says),
                .non_null => return (try r.expression(x.expression, flow, want, says) orelse return null).nonNull(),
                .@"const" => {},
            },
            .comma => |x| return r.expression(x.expressions[x.expressions.len - 1], flow, want, says),
            .unary_prefix => |x| return r.prefix(node, x.operator, x.operand, flow, want, says),
            .unary_postfix => |x| {
                const t = try r.expression(x.operand, flow, want, says) orelse return null;
                if (try r.overload(t, Operator.postfix(x.operator).?)) |f| return f.signature.result;
                if (t.isNumber()) return t;
                try r.say(says, file, .the_operator_cannot_be_applied_to_type, node.range, &.{ @tagName(x.operator), t.text() });
                return null;
            },
            .binary => |x| return r.binary(node, x.operator, x.left, x.right, flow, want, says),
            .ternary => |x| {
                const a = try r.expression(x.if_true, flow, want, says) orelse return null;
                const b = try r.expression(x.if_false, flow, a, says) orelse return null;
                return Type.common(a, b, want, false) orelse {
                    try r.say(says, file, .operator_cannot_be_applied_to_types_and, node.range, &.{ "?:", a.text(), b.text() });
                    return null;
                };
            },
            .call => |x| return r.call(node, x, flow, want, says),
            .function_expression => |x| return r.functionExpression(&x.declaration.data.function, flow, want, says),
            .identifier => {
                const on = try r.lookupName(node, flow, flow.source.scope, says) orelse return null;
                var to = on;
                if (on == .element and on.element.what == .function) to = .{ .function = try r.function(on.element, null, .empty, says) orelse return null };
                return try r.typeOfTarget(to) orelse {
                    try r.say(says, file, .expression_cannot_be_represented_by_a_type, node.range, &.{});
                    return null;
                };
            },
            else => {},
        }
        const on = switch (node.data) {
            .property_access, .element_access, .this, .super, .integer, .float, .string, .template, .regexp, .array, .object, .new, .assertion => try r.lookup(node, flow, want, says) orelse return null,
            else => return null,
        };
        return try r.typeOfTarget(on) orelse {
            try r.say(says, file, .expression_cannot_be_represented_by_a_type, node.range, &.{});
            return null;
        };
    }

    pub fn overload(r: *Resolver, t: Type, op: Operator) Error!?*Function {
        // No number's class has any.
        if (!t.isReference()) return null;
        return if (try r.wrapper(t)) |c| c.operator(op, false) else null;
    }

    fn prefix(r: *Resolver, node: *const Node, op: Kind, operand: *const Node, flow: *Flow, want: Type, says: bool) Error!?Type {
        const file = flow.source.scope.file;
        if (op == .@"-" and operand.data == .integer) return try r.integerType(operand, operand.data.integer, true, want, file);
        if (op == .@"...") {
            try r.say(says, file, .not_implemented, node.range, &.{"Spread operator"});
            return null;
        }
        if (op == .typeof) return try r.string();
        const t = try r.expression(operand, flow, want, says) orelse return null;
        if (try r.overload(t, Operator.prefix(op).?)) |f| return f.signature.result;
        if (op == .@"!") return .bool;
        if (t.isNumber()) return if (op == .@"~") t.integer() else t;
        try r.say(says, file, .the_operator_cannot_be_applied_to_type, node.range, &.{ @tagName(op), t.text() });
        return null;
    }

    fn binary(r: *Resolver, node: *const Node, op: Kind, left: *const Node, right: *const Node, flow: *Flow, want: Type, says: bool) Error!?Type {
        const file = flow.source.scope.file;
        const name = @tagName(op);
        switch (op) {
            .@"=", .@"+=", .@"-=", .@"*=", .@"**=", .@"/=", .@"%=", .@"<<=", .@">>=", .@">>>=", .@"&=", .@"|=", .@"^=" => return r.expression(left, flow, want, says),
            .@"===", .@"!==", .in => return .bool,
            else => {},
        }
        const a = try r.expression(left, flow, want, says) orelse return null;
        if (Operator.binary(op)) |o| if (try r.overload(a, o)) |f| return f.signature.result;
        switch (op) {
            .@"==", .@"!=" => return .bool,
            .@"<", .@">", .@"<=", .@">=" => if (a.isNumber()) return .bool,
            .@"<<", .@">>", .@">>>" => if (a.isInteger()) return a,
            else => {
                const bits = op == .@"&" or op == .@"|" or op == .@"^";
                const b = try r.expression(right, flow, if (bits) want else a, says) orelse return null;
                const t = Type.common(a, b, want, false);
                if (t == null or (bits and !t.?.isInteger()))
                    try r.say(says, file, .operator_cannot_be_applied_to_types_and, node.range, &.{ name, a.text(), b.text() });
                if (op == .@"||" and !(a.isNullable() and b.isNullable())) return if (t) |u| u.nonNull() else null;
                return t;
            },
        }
        try r.say(says, file, .the_operator_cannot_be_applied_to_type, node.range, &.{ name, a.text() });
        return null;
    }

    fn call(r: *Resolver, node: *const Node, x: @FieldType(Node.Data, "call"), flow: *Flow, want: Type, says: bool) Error!?Type {
        var on = try r.lookup(x.callee, flow, want, says) orelse return null;
        const t: ?Type = switch (on) {
            .function => |f| return f.signature.result,
            .element => |e| switch (e.what) {
                .function => {
                    if (e.file.library and std.mem.eql(u8, e.name, "unchecked") and x.arguments.len > 0) return r.expression(x.arguments[0], flow, want, says);
                    const f = try r.inferCall(node, e, flow, says) orelse return null;
                    return f.signature.result;
                },
                .property => property: {
                    on = .{ .property = try r.property(e, says) orelse return null };
                    break :property on.property.type;
                },
                .global => |g| g.type,
                .value, .@"enum" => .i32,
                else => null,
            },
            .class => |c| c.asType(),
            .local => |l| l.type,
            .property => |q| q.type,
            .index => |c| c.index,
        };
        if (t) |u| if (try r.wrapper(u)) |c| {
            if (c.argumentsTo(try r.p().classNamed("Function"))) |has| if (has.len > 0) if (has[0].signature()) |s| return s.result;
            on = .{ .class = c };
        };
        try r.say(says, flow.source.scope.file, .cannot_invoke_an_expression_whose_type_lacks_a_call_signature, x.callee.range, &.{try r.targetName(on)});
        return null;
    }

    fn functionExpression(r: *Resolver, f: *const Node.Function, flow: *Flow, want: Type, says: bool) Error!?Type {
        const s = f.signature.data.function_type;
        const t = try r.typeOf(f.signature, null, flow.source.scope, flow.source.given, says) orelse return null;
        const body = f.body orelse return t;
        if (f.arrow == .none or body.data == .block or s.returns.data != .omitted_type) return t;
        const known = t.signature().?;
        const temporary = try r.a.create(Flow);
        temporary.* = .{ .a = r.a, .target = flow.target, .source = flow.source };
        for (s.parameters, known.params) |x, u| {
            const name = x.data.parameter.name.data.identifier.text;
            const l = try r.a.create(flows.Local);
            l.* = .{ .name = name, .index = null, .type = u };
            try temporary.scope.put(r.a, name, l);
        }
        const e = if (body.data == .expression_statement) body.data.expression_statement.expression else body;
        const result = try r.expression(e, temporary, want, says) orelse return t;
        return (try r.signature(known.params, result, known.this, known.required, known.rest)).asType();
    }
};

fn clone(a: Allocator, given: ?*const Given) Error!Given {
    return if (given) |g| g.clone(a) else .empty;
}
