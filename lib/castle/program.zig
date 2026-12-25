//! What a program is made of: its files, what each declares, imports and
//! exports, and how a name is found from a place. asc's own library is
//! part of every program, a file of it read when a name of it is used.
//!
//! Derived from AssemblyScript 0.28.21 (src/program.ts, src/parser.ts,
//! src/util/path.ts, cli/index.js), Apache-2.0: see
//! ../assemblyscript/LICENSE-asc.txt and ../assemblyscript/NOTICE.md.

const std = @import("std");
const Allocator = std.mem.Allocator;
const as = @import("graven_assemblyscript");
const ir = @import("ir.zig");
const flows = @import("flow.zig");
const Type = @import("types.zig").Type;
const Node = as.Node;
const Range = as.ast.Range;
const Code = as.diagnostics.Code;
const Error = Allocator.Error;

/// Gives the program its other files.
pub const Reader = struct {
    context: ?*anyopaque = null,
    /// The text of the file at `path`, or null where there is none. It may
    /// be made in `a`, which lives as long as what is compiled. A path is
    /// as imports name it, from where the first file is, with its ending
    /// (`shapes/round.ts`); it begins with `~lib/` where the import did not
    /// begin with a dot.
    read: *const fn (context: ?*anyopaque, a: Allocator, path: []const u8) Error!?[]const u8,
};

pub const Problem = struct {
    /// The path of the file it is in.
    file: []const u8,
    at: as.Problem,

    pub fn format(p: Problem, w: *std.Io.Writer) std.Io.Writer.Error!void {
        try p.at.format(w);
    }
};

pub const Decorator = enum {
    global,
    operator,
    unmanaged,
    final,
    @"inline",
    external,
    external_js,
    builtin,
    lazy,
    unsafe,

    /// Which one `name` is; null for one asc does not know, which means
    /// nothing.
    pub fn of(name: *const Node) ?Decorator {
        switch (name.data) {
            .identifier => |i| if (!std.mem.eql(u8, i.text, "external_js")) return std.meta.stringToEnum(Decorator, i.text),
            .property_access => |p| if (p.expression.data == .identifier) {
                const first = p.expression.data.identifier.text;
                const second = p.property.data.identifier.text;
                if (std.mem.eql(u8, first, "external") and std.mem.eql(u8, second, "js")) return .external_js;
                if (std.mem.eql(u8, first, "operator")) for ([_][]const u8{ "binary", "prefix", "postfix" }) |n| {
                    if (std.mem.eql(u8, second, n)) return .operator;
                };
            },
            else => {},
        }
        return null;
    }
};
pub const Decorators = std.enums.EnumSet(Decorator);

pub const Members = std.StringArrayHashMapUnmanaged(*Element);

/// Something with a name, or a file.
pub const Element = struct {
    /// Where it is named; null for a file and for what asc sets itself.
    node: ?*const Node = null,
    name: []const u8,
    /// Null for a file.
    parent: ?*Element,
    file: *File,
    members: Members = .empty,
    /// A type of the same name.
    shadow: ?*Element = null,
    /// So marked.
    exported: bool = false,
    /// The module's, or in something that is.
    module_export: bool = false,
    decorators: Decorators = .empty,
    decorator_nodes: []const *Node = &.{},
    /// Given by a `module` statement above it.
    module_name: ?[]const u8 = null,
    what: What,

    pub const What = union(enum) {
        file,
        namespace,
        function: Function,
        global: Global,
        alias: Alias,
        /// What it is, not implemented.
        other: []const u8,
    };

    /// What it holds by this name; of a file, what it passes on from
    /// others too.
    pub fn member(e: *const Element, name: []const u8) ?*Element {
        if (e.members.get(name)) |m| return m;
        if (e.what == .file) for (e.file.stars.items) |f| if (f.element.member(name)) |m| return m;
        return null;
    }

    /// What the name stands for in it; null: not in its file.
    pub fn lookup(e: *const Element, name: []const u8) ?*Element {
        var at: ?*const Element = e;
        while (at) |x| : (at = x.parent) switch (x.what) {
            .file, .namespace => if (x.member(name)) |m| return m,
            else => {},
        };
        return null;
    }
};

pub const Function = struct {
    node: *const Node.Function,
    element: *Element,
    state: enum { new, resolved, compiled, failed } = .new,
    params: []const Type = &.{},
    /// So many must be given.
    required: usize = 0,
    result: Type = .void,
    /// Among the module's functions, or where it is `imported`, among
    /// those it imports.
    index: ?u32 = null,
    imported: bool = false,
    /// To be compiled at the end.
    waiting: bool = false,
    flow: ?*flows.Flow = null,
    target: flows.Target = undefined,
    filling: ?*Function = null,

    pub fn callee(f: *const Function) ir.Callee {
        return if (f.imported) .{ .host = f.index.? } else .{ .func = f.index.? };
    }
};

pub const Global = struct {
    /// Null for one asc sets itself.
    node: ?*const Node = null,
    constant: bool,
    ambient: bool = false,
    state: enum { new, done, failed } = .new,
    pending: bool = false,
    type: Type = .void,
    index: u32 = undefined,
    /// It has no place in the module: this stands where its name does.
    value: ?ir.Expr = null,
};

pub const Alias = struct { node: *const Node, resolving: bool = false };

pub const File = struct {
    /// Without its ending, from where the first file is.
    path: []const u8,
    /// As read, for problems.
    name: []const u8,
    /// Of asc's library.
    library: bool = false,
    /// A file of asc's library that Castle has not got.
    missing: bool = false,
    tree: ?as.Tree = null,
    element: Element,
    exports: Members = .empty,
    /// `export * from` these.
    stars: std.ArrayList(*File) = .empty,
    /// `import * as` this file.
    spaces: std.ArrayList(*Element) = .empty,
    compiled: bool = false,
    /// For the statements at its top.
    flow: flows.Flow = undefined,
    source: flows.Source = undefined,
    target: flows.Target = undefined,

    /// Without its folders.
    pub fn simpleName(f: *const File) []const u8 {
        const slash = std.mem.lastIndexOfScalar(u8, f.path, '/') orelse return f.path;
        return f.path[slash + 1 ..];
    }

    fn exportOf(f: *const File, name: []const u8) ?*Element {
        if (f.exports.get(name)) |e| return e;
        for (f.stars.items) |s| if (s.exportOf(name)) |e| return e;
        return null;
    }
};

const QueuedImport = struct { file: *File, local: *const Node, foreign: ?*const Node, path: []const u8 };
const QueuedExport = struct { local: *const Node, outside: *const Node, path: ?[]const u8 };
const QueuedStar = struct { file: *File, path: []const u8, node: *const Node };

pub const Program = struct {
    a: Allocator,
    gpa: Allocator,
    reader: ?Reader,
    no_assert: bool,
    problems: std.ArrayList(Problem) = .empty,
    /// Out of memory while a problem was reported.
    failed: bool = false,
    files: std.StringArrayHashMapUnmanaged(*File) = .empty,
    /// What may be used in every file.
    globals: std.StringHashMapUnmanaged(*Element) = .empty,
    by_node: std.AutoHashMapUnmanaged(*const Node, *Element) = .empty,

    // While files are taken in:
    imports: std.ArrayList(QueuedImport) = .empty,
    exports: std.AutoArrayHashMapUnmanaged(*File, std.StringArrayHashMapUnmanaged(QueuedExport)) = .empty,
    star_exports: std.ArrayList(QueuedStar) = .empty,
    file: *File = undefined,
    module_name: ?[]const u8 = null,

    pub fn deinit(p: *Program) void {
        for (p.files.values()) |f| if (f.tree) |*t| t.deinit();
    }

    pub fn report(p: *Program, file: *const File, code: Code, range: Range, args: []const []const u8) Error!void {
        const at: as.Problem = .{
            .code = code,
            .start = range.start,
            .end = range.end,
            .arg = if (args.len > 0) args[0] else "",
            .more = .{ if (args.len > 1) args[1] else "", if (args.len > 2) args[2] else "" },
        };
        return p.add(.{ .file = file.name, .at = at });
    }

    fn add(p: *Program, new: Problem) Error!void {
        for (p.problems.items) |it| if (it.at.eql(new.at) and std.mem.eql(u8, it.file, new.file)) return;
        try p.problems.append(p.a, new);
    }

    // Reading files

    /// The first file and all it imports. Null: they have problems.
    pub fn read(p: *Program, name: []const u8, source: []const u8) Error!?*File {
        const path = try normalized(p.a, if (std.mem.endsWith(u8, name, ".ts")) name[0 .. name.len - 3] else name);
        const first = try p.parse(path, source);
        try p.readImports(first);
        if (p.problems.items.len > 0) return null;
        try p.link(0);
        markExports(first);
        return first;
    }

    fn parse(p: *Program, path: []const u8, source: []const u8) Error!*File {
        const f = try p.a.create(File);
        f.* = .{ .path = path, .name = try std.fmt.allocPrint(p.a, "{s}.ts", .{path}), .element = undefined };
        f.element = .{ .name = path, .parent = null, .file = f, .what = .file };
        f.source = .{ .scope = &f.element, .result = .void };
        f.flow = .{ .a = p.a, .target = &f.target, .source = &f.source };
        f.target = .{ .flow = &f.flow };
        try p.files.put(p.a, path, f);
        f.tree = try as.parse(p.gpa, source, .{});
        for (f.tree.?.problems) |x| try p.add(.{ .file = f.name, .at = x });
        return f;
    }

    /// Those of `first`, then theirs, in asc's order.
    fn readImports(p: *Program, first: *File) Error!void {
        const Wanted = struct { path: []const u8, by: *File, at: *const Node };
        var wanted: std.StringHashMapUnmanaged(Wanted) = .empty;
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        var queue: std.ArrayList([]const u8) = .empty;
        try seen.put(p.a, first.path, {});
        var file: ?*File = first;
        var at: usize = 0;
        while (true) {
            if (file) |f| if (f.tree) |t| for (t.root.data.file.statements) |s| {
                const node = switch (s.data) {
                    .import => |i| i.path,
                    .@"export" => |e| e.path orelse continue,
                    else => continue,
                };
                const path = try p.pathOf(f, s);
                if (seen.contains(path)) continue;
                try wanted.put(p.a, path, .{ .path = path, .by = f, .at = node });
                try queue.append(p.a, path);
                if (s.data == .@"export" and s.data.@"export".members != null) try seen.put(p.a, path, {});
            };
            if (at == queue.items.len) return;
            const path = queue.items[at];
            at += 1;
            file = null;
            if (p.files.contains(path)) continue;
            try seen.put(p.a, path, {});
            file = try p.open(path) orelse {
                const w = wanted.get(path).?;
                try p.report(w.by, .file_not_found, w.at.range, &.{try std.fmt.allocPrint(p.a, "{s}.ts", .{path})});
                continue;
            };
        }
    }

    fn open(p: *Program, path: []const u8) Error!?*File {
        if (std.mem.startsWith(u8, path, "~lib/")) {
            for (library_files) |l| if (std.mem.eql(u8, l.path, path)) {
                const f = try p.parse(path, l.text);
                f.library = true;
                std.debug.assert(f.tree.?.problems.len == 0);
                return f;
            };
            for (other_library_files) |l| if (std.mem.eql(u8, l, path["~lib/".len..])) {
                const f = try p.parse(path, "");
                f.library = true;
                f.missing = true;
                f.compiled = true;
                return f;
            };
        }
        const reader = p.reader orelse return null;
        for ([_][]const u8{ ".ts", "/index.ts", ".d.ts" }) |end| {
            const name = try std.mem.concat(p.a, u8, &.{ path, end });
            const text = try reader.read(reader.context, p.a, name) orelse continue;
            const real = if (end[0] == '/') name[0 .. name.len - 3] else path;
            if (p.files.get(real)) |f| return f;
            return try p.parse(real, text);
        }
        return null;
    }

    /// The path of the file an import or export names.
    pub fn pathOf(p: *Program, in: *const File, s: *const Node) Error![]const u8 {
        const node = if (s.data == .import) s.data.import.path else s.data.@"export".path.?;
        const text = node.data.string;
        var path = if (text.len == 0) "." else try normalized(p.a, text);
        if (std.mem.startsWith(u8, text, ".")) {
            if (!std.mem.startsWith(u8, path, "std/"))
                path = try normalized(p.a, try std.mem.concat(p.a, u8, &.{ folderOf(in.path), "/", path }));
        } else if (!std.mem.startsWith(u8, path, "~lib/")) path = try std.mem.concat(p.a, u8, &.{ "~lib/", path });
        if (s.data == .import) {
            if (std.mem.endsWith(u8, path, "/")) return std.mem.concat(p.a, u8, &.{ path, "index" });
            if (std.mem.endsWith(u8, path, ".ts")) return path[0 .. path.len - 3];
        }
        return path;
    }

    /// By its path, `/index` added or taken away where that is needed.
    pub fn found(p: *Program, path: []const u8) Error!?*File {
        if (p.files.get(path)) |f| return f;
        const end = "/index";
        return p.files.get(if (std.mem.endsWith(u8, path, end)) path[0 .. path.len - end.len] else try std.mem.concat(p.a, u8, &.{ path, end }));
    }

    // What files declare

    /// Takes in the files from the `from`th on.
    fn link(p: *Program, from: usize) Error!void {
        p.imports = .empty;
        p.exports = .empty;
        p.star_exports = .empty;
        // asc has its library before anything else.
        for ([_]bool{ true, false }) |first| for (p.files.values()[from..]) |f| if (f.library == first) {
            p.file = f;
            p.module_name = null;
            for (f.tree.?.root.data.file.statements) |s| try p.declare(s, &f.element, false);
        };
        for (p.star_exports.items) |s| {
            const f = try p.found(s.path) orelse {
                try p.report(s.file, .file_not_found, s.node.range, &.{s.node.data.string});
                continue;
            };
            if (std.mem.indexOfScalar(*File, s.file.stars.items, f) == null) try s.file.stars.append(p.a, f);
        }
        // Imports may be of what others import: until none is found.
        var more = true;
        while (more) {
            more = false;
            var i: usize = 0;
            while (i < p.imports.items.len) {
                const q = p.imports.items[i];
                p.file = q.file;
                const f = (try p.found(q.path)).?;
                const name = q.local.data.identifier.text;
                const e = if (q.foreign) |n| try p.foreign(n.data.identifier.text, f) orelse {
                    i += 1;
                    continue;
                } else try p.space(f, q.local, q.file);
                _ = try p.put(&q.file.element, name, e, q.local);
                _ = p.imports.orderedRemove(i);
                more = true;
            }
        }
        for (p.imports.items) |q|
            try p.report(q.file, .module_has_no_exported_member, q.foreign.?.range, &.{ q.path, q.foreign.?.data.identifier.text });
        for (p.exports.keys(), p.exports.values()) |file, queued| for (queued.keys(), queued.values()) |outside, q| {
            const name = q.local.data.identifier.text;
            p.file = file;
            if (q.path) |path| {
                if (try p.foreign(name, (try p.found(path)).?)) |e| {
                    try p.exportAs(file, outside, e);
                } else try p.report(file, .module_has_no_exported_member, q.local.range, &.{ path, name });
            } else if (file.element.member(name) orelse try p.global(name)) |e| {
                try p.exportAs(file, outside, e);
            } else try p.report(file, .module_has_no_exported_member, q.outside.range, &.{ file.path, outside });
        };
    }

    fn declare(p: *Program, node: *const Node, parent: *Element, default: bool) Error!void {
        const e = try p.a.create(Element);
        e.* = .{ .name = "", .parent = parent, .file = p.file, .module_name = p.module_name, .what = undefined };
        const n: *const Node = switch (node.data) {
            .function => |*f| f.name,
            .class, .interface => |d| d.name,
            inline .type, .@"enum", .namespace => |d| d.name,
            .variables => return p.variables(node, parent),
            .import => return p.declareImport(node),
            .@"export" => return p.declareExport(node),
            .export_default => |d| return p.declare(d.declaration, parent, true),
            .module => |m| {
                p.module_name = m.name;
                return;
            },
            else => return,
        };
        e.node = n;
        e.name = n.data.identifier.text;
        e.exported = switch (node.data) {
            .function => |f| f.flags.@"export",
            .class, .interface => |d| d.flags.@"export",
            inline .type, .@"enum", .namespace => |d| d.flags.@"export",
            else => unreachable,
        };
        e.decorator_nodes = switch (node.data) {
            .function => |f| f.decorators,
            .class, .interface => |d| d.decorators,
            inline .type, .@"enum", .namespace => |d| d.decorators,
            else => unreachable,
        };
        const valid: Decorators = switch (node.data) {
            .function => |f| .init(.{
                .unsafe = true,
                .global = true,
                .builtin = p.file.library,
                .external = f.flags.ambient,
                .external_js = f.flags.ambient,
                .@"inline" = !f.flags.ambient,
                .lazy = !f.flags.ambient and (p.file.library or f.flags.@"export"),
            }),
            .namespace => .initOne(.global),
            .type => .empty,
            .@"enum" => .init(.{ .global = true, .lazy = true }),
            else => .init(.{ .global = true, .final = true, .unmanaged = true }),
        };
        e.decorators = try p.decoratorsOf(e.decorator_nodes, valid);
        e.what = switch (node.data) {
            .function => |*f| .{ .function = .{ .node = f, .element = e } },
            .type => |t| if (t.type_parameters != null) .{ .other = "Generic types" } else .{ .alias = .{ .node = node } },
            .class => .{ .other = "Classes" },
            .interface => .{ .other = "Interfaces" },
            .@"enum" => .{ .other = "Enums" },
            else => .namespace,
        };
        if (!try p.put(parent, e.name, e, null)) return;
        const kept = parent.member(e.name).?;
        try p.by_node.put(p.a, node, kept);
        if (node.data == .namespace) {
            for (node.data.namespace.members) |m| try p.declare(m, e, false);
            if (kept != e) try copyMembers(p.a, e, kept);
        }
        if (default) {
            const got = try p.file.exports.getOrPut(p.a, "default");
            if (got.found_existing) return p.report(p.file, .duplicate_identifier, n.range, &.{"default"});
            got.value_ptr.* = kept;
        }
    }

    fn variables(p: *Program, node: *const Node, parent: *Element) Error!void {
        const v = node.data.variables;
        for (v.declarations) |d| {
            const x = &d.data.variable;
            const e = try p.a.create(Element);
            e.* = .{
                .node = x.name,
                .name = x.name.data.identifier.text,
                .parent = parent,
                .file = p.file,
                .module_name = p.module_name,
                .exported = x.flags.@"export",
                .decorator_nodes = v.decorators,
                .what = .{ .global = .{ .node = d, .constant = x.flags.@"const", .ambient = x.flags.ambient } },
            };
            e.decorators = try p.decoratorsOf(v.decorators, .init(.{
                .global = true,
                .lazy = true,
                .external = x.flags.ambient,
                .@"inline" = x.flags.@"const",
                .builtin = p.file.library,
            }));
            if (try p.put(parent, e.name, e, null)) try p.by_node.put(p.a, d, parent.member(e.name).?);
        }
    }

    fn decoratorsOf(p: *Program, nodes: []const *Node, valid: Decorators) Error!Decorators {
        var all: Decorators = .empty;
        for (nodes) |n| {
            const name = n.data.decorator.name;
            const one = Decorator.of(name) orelse continue;
            if (!valid.contains(one)) {
                try p.report(p.file, .decorator_is_not_valid_here, n.range, &.{p.file.tree.?.source[name.range.start..name.range.end]});
            } else if (all.contains(one)) {
                try p.report(p.file, .duplicate_decorator, n.range, &.{});
            } else all.insert(one);
        }
        return all;
    }

    /// Makes `new` a member of `to`, one with an earlier of that name where
    /// they go together. `import`: the name, where it is imported. Whether
    /// it could be.
    fn put(p: *Program, to: *Element, name: []const u8, new: *Element, import: ?*const Node) Error!bool {
        var e = new;
        if (to.what == .file and e.decorators.contains(.global)) e = try p.ensureGlobal(name, e);
        if (to.members.get(name)) |old| if (old.parent == to) {
            e = try p.merged(old, e) orelse {
                const at = import orelse e.node.?;
                try p.report(p.file, .duplicate_identifier, at.range, &.{at.data.identifier.text});
                return false;
            };
        };
        try to.members.put(p.a, name, e);
        if (to.what == .file and import == null and e.exported) try p.exportAs(to.file, e.name, e);
        return true;
    }

    fn copyMembers(a: Allocator, from: *const Element, to: *Element) Error!void {
        for (from.members.keys(), from.members.values()) |k, v| try to.members.put(a, k, v);
    }

    /// Two declarations of one name as one; null: they do not go together.
    fn merged(p: *Program, old: *Element, new: *Element) Error!?*Element {
        if (new.members.count() > 0) return null;
        const Kind = enum { function, namespace, type, global, class, none };
        const kindOf = struct {
            fn f(e: *const Element) Kind {
                return switch (e.what) {
                    .function => .function,
                    .namespace => .namespace,
                    .global => .global,
                    .alias => .type,
                    .file => .none,
                    .other => |w| if (std.mem.eql(u8, w, "Generic types")) .type else if (std.mem.eql(u8, w, "Interfaces")) .none else .class,
                };
            }
        }.f;
        const o = kindOf(old);
        const n = kindOf(new);
        const keep = if ((o == .function or o == .class or o == .namespace) and n == .namespace) keep: {
            try copyMembers(p.a, new, old);
            break :keep old;
        } else if (o == .namespace and (n == .class or n == .function)) keep: {
            try copyMembers(p.a, old, new);
            break :keep new;
        } else if (n == .type and (o == .function or o == .namespace or o == .global) and old.shadow == null) keep: {
            old.shadow = new;
            break :keep old;
        } else if (o == .type and (n == .global or n == .function or n == .namespace) and new.shadow == null) keep: {
            new.shadow = old;
            break :keep new;
        } else return null;
        if ((old.exported or old.decorators.contains(.global)) != (new.exported or new.decorators.contains(.global)))
            try p.report(keep.file, .individual_declarations_in_merged_declaration_must_be_all_exported_or_all_local, keep.node.?.range, &.{keep.name});
        return keep;
    }

    fn ensureGlobal(p: *Program, name: []const u8, new: *Element) Error!*Element {
        var e = new;
        if (try p.global(name)) |old| {
            if (old != e) e = try p.merged(old, e) orelse {
                try p.report(p.file, .duplicate_identifier, e.node.?.range, &.{name});
                return new;
            };
        } else if (library.has(name)) {
            try p.report(p.file, .duplicate_identifier, e.node.?.range, &.{name});
            return e;
        }
        try p.globals.put(p.a, name, e);
        return e;
    }

    fn exportAs(p: *Program, file: *File, name: []const u8, e: *Element) Error!void {
        try file.exports.put(p.a, name, e);
        if (file.library and std.mem.indexOfScalar(u8, file.path["~lib/".len..], '/') == null and !p.globals.contains(name))
            try p.globals.put(p.a, name, e);
        for (file.spaces.items) |s| _ = try p.put(s, name, e, null);
    }

    fn declareExport(p: *Program, node: *const Node) Error!void {
        const x = node.data.@"export";
        const path = if (x.path != null) try p.pathOf(p.file, node) else null;
        const members = x.members orelse
            return p.star_exports.append(p.a, .{ .file = p.file, .path = path.?, .node = x.path.? });
        for (members) |m| {
            const local = m.data.export_member.name;
            const outside = m.data.export_member.renamed orelse local;
            const name = outside.data.identifier.text;
            if (p.file.exportOf(name) != null) {
                try p.report(p.file, .export_declaration_conflicts_with_exported_declaration_of, outside.range, &.{name});
                continue;
            }
            if (path == null) if (p.file.element.member(local.data.identifier.text)) |e| {
                try p.exportAs(p.file, name, e);
                continue;
            };
            const queued = try p.exports.getOrPutValue(p.a, p.file, .empty);
            try queued.value_ptr.put(p.a, name, .{ .local = local, .outside = outside, .path = path });
        }
    }

    fn declareImport(p: *Program, node: *const Node) Error!void {
        const x = node.data.import;
        const path = try p.pathOf(p.file, node);
        if (x.namespace) |n| return p.imports.append(p.a, .{ .file = p.file, .local = n, .foreign = null, .path = path });
        for (x.members orelse return) |m| {
            const name = m.data.import_member.name;
            const local = m.data.import_member.renamed orelse name;
            if (try p.found(path)) |f| if (try p.foreign(name.data.identifier.text, f)) |e| {
                _ = try p.put(&p.file.element, local.data.identifier.text, e, local);
                continue;
            };
            try p.imports.append(p.a, .{ .file = p.file, .local = local, .foreign = name, .path = path });
        }
    }

    /// What another file exports by a name, as far as is known.
    fn foreign(p: *Program, wanted: []const u8, from: *File) Error!?*Element {
        var name = wanted;
        var file = from;
        while (true) {
            if (file.missing) {
                const e = try p.a.create(Element);
                e.* = .{ .name = name, .parent = &file.element, .file = file, .what = .{ .other = try std.fmt.allocPrint(p.a, "'{s}' of {s}", .{ name, file.path }) } };
                return e;
            }
            if (file.exportOf(name)) |e| return e;
            if (p.exports.getPtr(file)) |queued| if (queued.get(name)) |q| {
                const inside = q.local.data.identifier.text;
                if (q.path) |path| {
                    file = try p.found(path) orelse return null;
                    name = inside;
                    continue;
                }
                if (file.element.member(inside)) |e| return e;
            };
            break;
        }
        for (file.stars.items) |s| if (try p.foreign(name, s)) |e| return e;
        return null;
    }

    /// `import * as`: a file's exports, and those it will have, by a name.
    fn space(p: *Program, of: *File, name: *const Node, in: *File) Error!*Element {
        const e = try p.a.create(Element);
        e.* = .{ .node = name, .name = name.data.identifier.text, .parent = &in.element, .file = in, .what = .namespace };
        if (of.missing) e.what = .{ .other = try std.fmt.allocPrint(p.a, "{s}", .{of.path}) };
        try p.copyExports(of, e);
        try of.spaces.append(p.a, e);
        return e;
    }

    fn copyExports(p: *Program, of: *File, to: *Element) Error!void {
        for (of.exports.keys(), of.exports.values()) |k, v| _ = try p.put(to, k, v, null);
        for (of.stars.items) |s| try p.copyExports(s, to);
    }

    fn markExports(f: *File) void {
        for (f.exports.values()) |e| mark(e);
        for (f.stars.items) |s| markExports(s);
    }

    fn mark(e: *Element) void {
        if (e.module_export) return;
        e.module_export = true;
        for (e.members.values()) |m| mark(m);
    }

    // What every file has

    /// What a name stands for in every file: what is marked `@global`, and
    /// asc's library. Null: nothing, or not implemented (`library`).
    pub fn global(p: *Program, name: []const u8) Error!?*Element {
        if (p.globals.get(name)) |e| return e;
        if (constants.get(name)) |c| return p.constant(name, c);
        if (std.mem.eql(u8, name, "ASC_NO_ASSERT")) return p.constant(name, .{ .bool, @intFromBool(p.no_assert) });
        const e = try p.libraryElement(name) orelse return null;
        try p.globals.put(p.a, name, e);
        return e;
    }

    fn constant(p: *Program, name: []const u8, c: struct { Type, i32 }) Error!*Element {
        const e = try p.a.create(Element);
        const native = p.files.values()[0];
        e.* = .{ .name = name, .parent = &native.element, .file = native, .what = .{ .global = .{
            .constant = true,
            .state = .done,
            .type = c[0],
            .value = .{ .i32 = c[1] },
        } } };
        try p.globals.put(p.a, name, e);
        return e;
    }

    fn libraryElement(p: *Program, name: []const u8) Error!?*Element {
        const named = std.StaticStringMap(struct { []const u8, []const u8 }).initComptime(.{
            .{ "Math", .{ "~lib/math", "NativeMath" } },
            .{ "Mathf", .{ "~lib/math", "NativeMathf" } },
            .{ "NativeMath", .{ "~lib/math", "NativeMath" } },
            .{ "NativeMathf", .{ "~lib/math", "NativeMathf" } },
            .{ "JSMath", .{ "~lib/math", "JSMath" } },
            .{ "ipow32", .{ "~lib/math", "ipow32" } },
            .{ "ipow64", .{ "~lib/math", "ipow64" } },
            .{ "isNaN", .{ "~lib/number", "isNaN" } },
            .{ "isFinite", .{ "~lib/number", "isFinite" } },
            .{ "memory", .{ "~lib/memory", "memory" } },
            .{ "heap", .{ "~lib/memory", "heap" } },
            .{ "__data_end", .{ "~lib/memory", "__data_end" } },
            .{ "__stack_pointer", .{ "~lib/memory", "__stack_pointer" } },
            .{ "__heap_base", .{ "~lib/memory", "__heap_base" } },
        }).get(name) orelse if (library.has(name) or Type.named(name) != null) .{ "~lib/builtins", name } else return null;
        const f = try p.libraryFile(named[0]);
        return f.element.members.get(named[1]);
    }

    fn libraryFile(p: *Program, path: []const u8) Error!*File {
        if (p.files.get(path)) |f| return f;
        const from = p.files.count();
        // In the middle of taking in others, maybe.
        const outer = .{ p.imports, p.exports, p.star_exports, p.file, p.module_name };
        const f = (try p.open(path)).?;
        try p.readImports(f);
        try p.link(from);
        p.imports, p.exports, p.star_exports, p.file, p.module_name = outer;
        return f;
    }
};

const LibraryFile = struct { path: []const u8, text: []const u8 };
/// asc's own, unchanged (std/NOTICE.md).
const library_files = [_]LibraryFile{
    .{ .path = "~lib/builtins", .text = @embedFile("std/builtins.ts") },
    .{ .path = "~lib/math", .text = @embedFile("std/math.ts") },
    .{ .path = "~lib/util/math", .text = @embedFile("std/util/math.ts") },
    .{ .path = "~lib/util/memory", .text = @embedFile("std/util/memory.ts") },
    .{ .path = "~lib/memory", .text = @embedFile("std/memory.ts") },
    .{ .path = "~lib/number", .text = @embedFile("std/number.ts") },
    .{ .path = "~lib/bindings/dom", .text = @embedFile("std/bindings/dom.ts") },
};
/// The rest of asc's library.
const other_library_files = [_][]const u8{
    "array",          "arraybuffer",   "atomics",         "bindings/asyncify", "bindings/node", "compat",
    "console",        "crypto",        "dataview",        "date",              "diagnostics",   "error",
    "function",       "iterator",      "map",             "object",            "performance",   "polyfills",
    "process",        "reference",     "regexp",          "rt",                "rt/common",     "rt/itcms",
    "rt/rtrace",      "rt/stub",       "rt/tcms",         "rt/tlsf",           "set",           "shared/feature",
    "shared/runtime", "shared/target", "shared/typeinfo", "staticarray",       "string",        "symbol",
    "table",          "typedarray",    "uri",             "util/bytes",        "util/casemap",  "util/error",
    "util/hash",      "util/number",   "util/sort",       "util/string",       "util/uri",      "vector",
};

/// What asc sets for a program compiled as here: for a host other than
/// JavaScript's, not optimized, without a runtime.
const constants = std.StaticStringMap(struct { Type, i32 }).initComptime(.{
    .{ "ASC_TARGET", .{ .i32, 1 } },
    .{ "ASC_RUNTIME", .{ .i32, 0 } },
    .{ "ASC_MEMORY_BASE", .{ .i32, 0 } },
    .{ "ASC_TABLE_BASE", .{ .i32, 0 } },
    .{ "ASC_OPTIMIZE_LEVEL", .{ .i32, 0 } },
    .{ "ASC_SHRINK_LEVEL", .{ .i32, 0 } },
    .{ "ASC_LOW_MEMORY_LIMIT", .{ .i32, 0 } },
    .{ "ASC_EXPORT_RUNTIME", .{ .bool, 0 } },
    .{ "ASC_VERSION_MAJOR", .{ .i32, 0 } },
    .{ "ASC_VERSION_MINOR", .{ .i32, 28 } },
    .{ "ASC_VERSION_PATCH", .{ .i32, 21 } },
    .{ "ASC_FEATURE_SIGN_EXTENSION", .{ .bool, 1 } },
    .{ "ASC_FEATURE_MUTABLE_GLOBALS", .{ .bool, 1 } },
    .{ "ASC_FEATURE_NONTRAPPING_F2I", .{ .bool, 1 } },
    .{ "ASC_FEATURE_BULK_MEMORY", .{ .bool, 1 } },
    .{ "ASC_FEATURE_SIMD", .{ .bool, 0 } },
    .{ "ASC_FEATURE_THREADS", .{ .bool, 0 } },
    .{ "ASC_FEATURE_EXCEPTION_HANDLING", .{ .bool, 0 } },
    .{ "ASC_FEATURE_TAIL_CALLS", .{ .bool, 0 } },
    .{ "ASC_FEATURE_REFERENCE_TYPES", .{ .bool, 0 } },
    .{ "ASC_FEATURE_MULTI_VALUE", .{ .bool, 0 } },
    .{ "ASC_FEATURE_GC", .{ .bool, 0 } },
    .{ "ASC_FEATURE_MEMORY64", .{ .bool, 0 } },
    .{ "ASC_FEATURE_RELAXED_SIMD", .{ .bool, 0 } },
    .{ "ASC_FEATURE_EXTENDED_CONST", .{ .bool, 0 } },
    .{ "ASC_FEATURE_STRINGREF", .{ .bool, 0 } },
    .{ "ASC_FEATURE_SHARED_EVERYTHING", .{ .bool, 0 } },
});

fn folderOf(path: []const u8) []const u8 {
    const slash = std.mem.lastIndexOfScalar(u8, path, '/') orelse return ".";
    return if (slash == 0) "." else path[0..slash];
}

/// A path without `.` and `..` where that can be; above the first folder
/// they stay, in front.
fn normalized(a: Allocator, path: []const u8) Error![]const u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, path, '/');
    while (it.next()) |part| {
        if (std.mem.eql(u8, part, ".")) continue;
        if (std.mem.eql(u8, part, "..") and parts.items.len > 0 and !std.mem.eql(u8, parts.getLast(), "..")) {
            _ = parts.pop();
        } else try parts.append(a, part);
    }
    return if (parts.items.len == 0) "." else std.mem.join(a, "/", parts.items);
}
/// Names of asc's own library, which Castle has not got yet.
pub const library = std.StaticStringMap(void).initComptime(names: {
    @setEvalBranchQuota(1_000_000);
    var it = std.mem.tokenizeAny(u8,
        \\ASC_FEATURE_BULK_MEMORY ASC_FEATURE_EXCEPTION_HANDLING
        \\ASC_FEATURE_EXTENDED_CONST ASC_FEATURE_GC ASC_FEATURE_MEMORY64
        \\ASC_FEATURE_MULTI_VALUE ASC_FEATURE_MUTABLE_GLOBALS
        \\ASC_FEATURE_NONTRAPPING_F2I ASC_FEATURE_REFERENCE_TYPES
        \\ASC_FEATURE_RELAXED_SIMD ASC_FEATURE_SIGN_EXTENSION
        \\ASC_FEATURE_SIMD ASC_FEATURE_STRINGREF ASC_FEATURE_TAIL_CALLS
        \\ASC_FEATURE_THREADS ASC_LOW_MEMORY_LIMIT ASC_MEMORY_BASE
        \\ASC_NO_ASSERT ASC_EXPORT_RUNTIME ASC_OPTIMIZE_LEVEL ASC_RUNTIME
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
