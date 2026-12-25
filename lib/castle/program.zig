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
const classes = @import("class.zig");
const Class = classes.Class;
const Given = classes.Given;
const Operator = classes.Operator;
const Signature = classes.Signature;
const Resolver = @import("resolve.zig").Resolver;
const Target = @import("resolve.zig").Target;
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
    operator_prefix,
    operator_postfix,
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
            .identifier => |i| if (std.mem.indexOfScalar(u8, i.text, '_') == null) return std.meta.stringToEnum(Decorator, i.text),
            .property_access => |p| if (p.expression.data == .identifier) {
                const first = p.expression.data.identifier.text;
                const second = p.property.data.identifier.text;
                if (std.mem.eql(u8, first, "external") and std.mem.eql(u8, second, "js")) return .external_js;
                if (std.mem.eql(u8, first, "operator")) {
                    if (std.mem.eql(u8, second, "binary")) return .operator;
                    if (std.mem.eql(u8, second, "prefix")) return .operator_prefix;
                    if (std.mem.eql(u8, second, "postfix")) return .operator_postfix;
                }
            },
            else => {},
        }
        return null;
    }
};
pub const Decorators = std.enums.EnumSet(Decorator);

pub const Members = std.StringArrayHashMapUnmanaged(*Element);
pub const Flags = as.ast.Flags;

/// Something with a name, or a file.
pub const Element = struct {
    /// Where it is named; null for a file and for what asc sets itself.
    node: ?*const Node = null,
    name: []const u8,
    /// Null for a file.
    parent: ?*Element,
    file: *File,
    /// Of a class, those marked `static`.
    members: Members = .empty,
    /// Of a file, names from elsewhere that are looked at after its own: in
    /// a `Session`, what earlier statements declare.
    outer: ?*const Members = null,
    /// A type of the same name.
    shadow: ?*Element = null,
    /// As written before it.
    flags: Flags = .{},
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
        @"enum": Enum,
        value: EnumValue,
        global: Global,
        alias: Alias,
        function: Prototype,
        property: PropertyPrototype,
        class: ClassPrototype,
        /// A class made for its type arguments.
        instance: *Class,
        /// A function made for its type arguments: what is in it.
        body: *Function,
        /// What it is, not implemented.
        other: []const u8,
    };

    /// What it holds by this name; of a file, what it passes on from
    /// others too.
    pub fn member(e: *const Element, name: []const u8) ?*Element {
        if (e.members.get(name)) |m| return m;
        if (e.what == .file) for (e.file.stars.items) |f| if (f.element.member(name)) |m| return m;
        if (e.outer) |o| return o.get(name);
        return null;
    }

    /// What the name stands for in it; null: not in its file. A local of a
    /// function around it is not found.
    pub fn lookup(e: *const Element, name: []const u8) ?*Element {
        var at: ?*const Element = e;
        while (at) |x| : (at = x.parent) switch (x.what) {
            .file, .namespace, .@"enum" => if (x.member(name)) |m| return m,
            else => {},
        };
        return null;
    }

    /// The class it is bound to.
    pub fn class(e: *const Element) ?*Class {
        const p = e.parent orelse return null;
        return if (p.what == .instance) p.what.instance else null;
    }

    pub fn isPublic(e: *const Element) bool {
        return !e.flags.private and !e.flags.protected;
    }

    /// As asc has it in problems and names: with its file and what it is in.
    pub fn internalName(e: *const Element, a: Allocator) Error![]const u8 {
        const p = e.parent orelse return e.file.path;
        const up = if (p.what == .property) p.parent.? else p;
        return std.mem.concat(a, u8, &.{ try up.internalName(a), switch (up.what) {
            .file => "/",
            .body => "~",
            else => if (e.flags.instance) "#" else ".",
        }, e.name });
    }

    /// Of a function: with what it takes.
    pub fn signatureRange(e: *const Element) Range {
        const n = e.node.?.range;
        if (e.what != .function) return n;
        const s = e.what.function.node.signature.range;
        return if (s.end == 0) n else n.join(s);
    }
};

/// A function as declared, before what its type parameters stand for.
pub const Prototype = struct {
    node: *const Node.Function,
    /// By its type arguments' names.
    instances: std.StringArrayHashMapUnmanaged(*Function) = .empty,
    /// A method: as each class has it.
    bound: std.AutoHashMapUnmanaged(*const Class, *Element) = .empty,
    /// Methods of classes below that stand for it, not bound.
    overrides: *std.AutoArrayHashMapUnmanaged(*Element, void),
    operator: ?Operator = null,
    /// Of a field: reads or writes it.
    field: bool = false,

    pub fn generic(p: *const Prototype) bool {
        const t = p.node.type_parameters orelse return false;
        return t.len > 0;
    }
    pub fn parameters(p: *const Prototype) []const *Node {
        return p.node.signature.data.function_type.parameters;
    }
};

/// A function as made for given type arguments.
pub const Function = struct {
    node: *const Node.Function,
    /// As declared: its `Prototype`.
    element: *Element,
    /// What is looked up in it goes from here.
    self: Element,
    arguments: ?[]const Type = null,
    given: Given = .empty,
    signature: *const Signature,
    state: enum { new, compiled, failed } = .new,
    /// Among the module's functions, or where it is `imported`, among
    /// those it imports.
    index: ?u32 = null,
    imported: bool = false,
    /// A constructor that is not written: what it does is known by its class.
    implicit: bool = false,
    /// To be compiled at the end.
    waiting: bool = false,
    flow: ?*flows.Flow = null,
    target: flows.Target = undefined,
    filling: ?*Function = null,
    /// Chooses among it and those that stand for it, by `this`.
    chooser: ?*Function = null,
    /// Where its object is, for one used as a value.
    object: ?u32 = null,
    /// Functions in it without a name so far.
    anonymous: u32 = 0,

    pub fn callee(f: *const Function) ir.Callee {
        return if (f.imported) .{ .host = f.index.? } else .{ .func = f.index.? };
    }
    pub fn parameters(f: *const Function) []const *Node {
        return f.node.signature.data.function_type.parameters;
    }
};

pub const PropertyPrototype = struct {
    /// Of a field, its declaration, or where a constructor's parameter
    /// makes it that.
    field: ?*const Node = null,
    /// Which one that is.
    parameter: ?usize = null,
    getter: ?*Element = null,
    setter: ?*Element = null,
    instance: ?*Property = null,
    bound: std.AutoHashMapUnmanaged(*const Class, *Element) = .empty,

    pub fn initializer(p: *const PropertyPrototype) ?*const Node {
        const f = p.field orelse return null;
        return if (f.data == .field) f.data.field.initializer else null;
    }
};

pub const Property = struct {
    element: *Element,
    getter: ?*Function = null,
    setter: ?*Function = null,
    type: Type = .void,
    /// Of a field, from the object's start.
    offset: ?u32 = null,

    pub fn isField(p: *const Property) bool {
        return p.element.what.property.field != null;
    }
};

pub const ClassPrototype = struct {
    node: *const Node.Class,
    interface: bool,
    /// Those not marked `static`.
    members: Members = .empty,
    base: ?*Element = null,
    interfaces: std.ArrayList(*Element) = .empty,
    constructor: ?*Element = null,
    operators: std.AutoArrayHashMapUnmanaged(Operator, *Element) = .empty,
    instances: std.StringArrayHashMapUnmanaged(*Class) = .empty,
    /// It says nothing of what it extends.
    extends_object: bool = false,

    pub fn generic(p: *const ClassPrototype) bool {
        const t = p.node.type_parameters orelse return false;
        return t.len > 0;
    }
};

pub const Enum = struct { state: enum { new, done } = .new };
pub const EnumValue = struct {
    node: ?*const Node,
    compiled: bool = false,
    index: u32 = undefined,
    /// It has no place in the module but this.
    value: ?i32 = null,
};

pub const Global = struct {
    type_node: ?*const Node = null,
    initializer: ?*const Node = null,
    constant: bool,
    ambient: bool = false,
    state: enum { new, done, failed } = .new,
    pending: bool = false,
    /// Null until it is known.
    type: ?Type = null,
    index: u32 = undefined,
    /// It has no place in the module: this stands where its name does.
    value: ?ir.Expr = null,
};

pub const Alias = struct {
    /// Null for asc's own.
    node: ?*const Node = null,
    /// Known without the node.
    type: ?Type = null,
    /// One worked out from what it is given.
    own: ?Own = null,

    pub const Own = enum { native, indexof, valueof, returnof, nonnull };
};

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

/// How memory is looked after, by which of asc's runtimes.
pub const Runtime = enum(i32) {
    /// More is taken, and none ever freed.
    stub,
    /// Freed when the program or the host calls `__collect`; what these
    /// still hold must be pinned.
    minimal,
    /// Freed as the program goes, by a collector that finds what is held.
    incremental,
};

/// asc's `--use name=what`: in every file, `name` is what is declared as
/// `what`: a name of asc's library, or one with its file's path, as in
/// `graven/graven_abort`. A whole number: that, an `i32`. Empty: nothing.
pub const Use = struct { name: []const u8, what: []const u8 };

/// What is found out besides, for whoever shows the source (`analysis.zig`).
pub const Study = struct {
    /// By the name that is written: what it stands for.
    refers: std.AutoHashMapUnmanaged(*const Node, Target) = .empty,
    /// By `x.y`: what has the member.
    on: std.AutoHashMapUnmanaged(*const Node, Target) = .empty,
    /// By the name in its declaration.
    elements: std.AutoHashMapUnmanaged(*const Node, *Element) = .empty,
    /// How many problems reading the files has, and then how many the module
    /// has: those after are of what it does not use.
    read: usize = 0,
    used: usize = 0,
};

/// Files of asc's library once parsed, for programs one after another: most
/// of the time a small one takes is in reading them.
pub const Shelf = struct {
    trees: std.StringHashMapUnmanaged(as.Tree) = .empty,

    pub fn deinit(s: *Shelf, gpa: Allocator) void {
        var it = s.trees.valueIterator();
        while (it.next()) |t| t.deinit();
        s.trees.deinit(gpa);
    }

    fn take(s: *Shelf, gpa: Allocator, l: LibraryFile) Error!as.Tree {
        if (s.trees.get(l.path)) |t| return t;
        var t = try as.parse(gpa, l.text, .{});
        errdefer t.deinit();
        try s.trees.put(gpa, l.path, t);
        return t;
    }
};

pub const Program = struct {
    a: Allocator,
    gpa: Allocator,
    reader: ?Reader,
    no_assert: bool,
    runtime: Runtime,
    uses: []const Use = &.{},
    /// Names that `uses` leaves without a meaning.
    unused: std.StringHashMapUnmanaged(void) = .empty,
    /// Then what has problems is gone through too.
    study: ?*Study = null,
    /// It must outlive this, and have been made with the same allocator.
    shelf: ?*Shelf = null,
    problems: std.ArrayList(Problem) = .empty,
    /// Out of memory while a problem was reported.
    failed: bool = false,
    files: std.StringArrayHashMapUnmanaged(*File) = .empty,
    /// What may be used in every file.
    globals: std.StringHashMapUnmanaged(*Element) = .empty,
    by_node: std.AutoHashMapUnmanaged(*const Node, *Element) = .empty,
    resolver: Resolver,

    // While files are taken in:
    imports: std.ArrayList(QueuedImport) = .empty,
    exports: std.AutoArrayHashMapUnmanaged(*File, std.StringArrayHashMapUnmanaged(QueuedExport)) = .empty,
    star_exports: std.ArrayList(QueuedStar) = .empty,
    extends: std.ArrayList(*Element) = .empty,
    implements: std.ArrayList(*Element) = .empty,
    file: *File = undefined,
    module_name: ?[]const u8 = null,

    pub fn deinit(p: *Program) void {
        for (p.files.values()) |f| if (f.tree) |*t| if (p.shelf == null or !f.library or f.missing) t.deinit();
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
        if (p.study) |s| s.read = p.problems.items.len else if (p.problems.items.len > 0) return null;
        try p.link(0);
        for (p.uses) |u| try p.use(first, u);
        markExports(first);
        return first;
    }

    fn taken(p: *Program, path: []const u8) Error!*File {
        const f = try p.a.create(File);
        f.* = .{ .path = path, .name = try std.fmt.allocPrint(p.a, "{s}.ts", .{path}), .element = undefined };
        f.element = .{ .name = path, .parent = null, .file = f, .what = .file };
        f.source = .{ .scope = &f.element, .result = .void };
        f.flow = .{ .a = p.a, .target = &f.target, .source = &f.source };
        f.target = .{ .flow = &f.flow };
        try p.files.put(p.a, path, f);
        return f;
    }

    pub fn parse(p: *Program, path: []const u8, source: []const u8) Error!*File {
        const f = try p.taken(path);
        f.tree = try as.parse(p.gpa, source, .{});
        for (f.tree.?.problems) |x| try p.add(.{ .file = f.name, .at = x });
        return f;
    }

    /// Those of `first`, then theirs, in asc's order.
    pub fn readImports(p: *Program, first: *File) Error!void {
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

    fn use(p: *Program, first: *const File, u: Use) Error!void {
        if (u.what.len == 0) return p.unused.put(p.a, u.name, {});
        if (std.ascii.isDigit(u.what[0])) {
            // As JavaScript's `parseInt`: the digits it starts with.
            var n: u32 = 0;
            for (u.what) |b| {
                if (!std.ascii.isDigit(b)) break;
                n = n *% 10 +% (b - '0');
            }
            _ = try p.constant(u.name, .{ .i32, @bitCast(n) });
            return;
        }
        const e = try p.declared(u.what) orelse return p.report(first, .element_not_found, .{ .start = 0, .end = 0 }, &.{u.what});
        try p.globals.put(p.a, u.name, e);
    }

    /// What asc calls by this name throughout the program.
    fn declared(p: *Program, name: []const u8) Error!?*Element {
        for (p.files.values()) |f| {
            if (!std.mem.startsWith(u8, name, f.path) or name.len == f.path.len or name[f.path.len] != '/') continue;
            var e = &f.element;
            var parts = std.mem.splitScalar(u8, name[f.path.len + 1 ..], '.');
            while (parts.next()) |part| e = e.members.get(part) orelse break else return e;
        }
        return p.global(name);
    }

    fn open(p: *Program, path: []const u8) Error!?*File {
        if (std.mem.startsWith(u8, path, "~lib/")) {
            for (library_files) |l| if (std.mem.eql(u8, l.path, path)) {
                const f = try p.taken(path);
                f.library = true;
                f.tree = if (p.shelf) |s| try s.take(p.gpa, l) else try as.parse(p.gpa, l.text, .{});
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
    pub fn link(p: *Program, from: usize) Error!void {
        p.imports = .empty;
        p.exports = .empty;
        p.star_exports = .empty;
        p.extends = .empty;
        p.implements = .empty;
        // asc has its library before anything else.
        for ([_]bool{ true, false }) |first| for (p.files.values()[from..]) |f| if (f.library == first) {
            p.file = f;
            p.module_name = null;
            for (f.tree.?.root.data.file.statements) |s| try p.declare(s, &f.element, false);
        };
        // As types, the functions named as numbers are those.
        for (p.files.values()[from..]) |f| if (f.library and std.mem.eql(u8, f.path, "~lib/builtins")) {
            for (std.meta.tags(Type)) |t| if (f.element.members.get(@tagName(t))) |e| {
                e.shadow = try p.typeElement(e.name, .{ .type = t });
            };
            if (f.element.members.get("v128")) |e| e.shadow = try p.missingElement("v128");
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
                // Not there, as has been told.
                const f = try p.found(q.path) orelse {
                    _ = p.imports.orderedRemove(i);
                    continue;
                };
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
                const from_ = try p.found(path) orelse continue;
                if (try p.foreign(name, from_)) |e| {
                    try p.exportAs(file, outside, e);
                } else try p.report(file, .module_has_no_exported_member, q.local.range, &.{ path, name });
            } else if (file.element.member(name) orelse try p.global(name)) |e| {
                try p.exportAs(file, outside, e);
            } else try p.report(file, .module_has_no_exported_member, q.outside.range, &.{ file.path, outside });
        };
        // As with asc, the first of all types of functions.
        _ = try p.resolver.signature(&.{}, .void, null, 0, false);
        try p.relate();
    }

    fn declare(p: *Program, node: *const Node, parent: *Element, default: bool) Error!void {
        const n: *const Node, const flags: Flags, const decorators: []const *Node = switch (node.data) {
            .function => |*f| .{ f.name, f.flags, f.decorators },
            .class, .interface => |d| .{ d.name, d.flags, d.decorators },
            inline .type, .@"enum", .namespace => |d| .{ d.name, d.flags, d.decorators },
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
        const valid: Decorators = switch (node.data) {
            .function => .init(.{
                .unsafe = true,
                .global = true,
                .builtin = p.file.library,
                .external = flags.ambient,
                .external_js = flags.ambient,
                .@"inline" = !flags.ambient,
                .lazy = !flags.ambient and (p.file.library or flags.@"export"),
            }),
            .namespace, .interface => .initOne(.global),
            .type => .empty,
            .@"enum" => .init(.{ .global = true, .@"inline" = true, .lazy = true }),
            else => .init(.{ .global = true, .final = true, .unmanaged = true }),
        };
        const e = try p.element(n, parent, flags, decorators, valid, switch (node.data) {
            .function => |*f| .{ .function = try p.prototype(f) },
            .type => .{ .alias = .{ .node = node } },
            .class, .interface => |*d| .{ .class = .{ .node = d, .interface = node.data == .interface } },
            .@"enum" => .{ .@"enum" = .{} },
            else => .namespace,
        });
        if (!try p.put(parent, e.name, e, null)) return;
        const kept = parent.member(e.name).?;
        try p.by_node.put(p.a, node, kept);
        switch (node.data) {
            .namespace => |s| {
                for (s.members) |m| try p.declare(m, e, false);
                if (kept != e) try copyMembers(p.a, e, kept);
            },
            .@"enum" => |s| for (s.values) |v| {
                const x = v.data.enum_value;
                const m = try p.element(x.name, e, .{}, &.{}, .empty, .{ .value = .{ .node = x.value } });
                _ = try p.put(e, m.name, m, null);
            },
            .class => try p.class(e),
            .interface => try p.interface(e),
            else => {},
        }
        if (default) {
            const got = try p.file.exports.getOrPut(p.a, "default");
            if (got.found_existing) return p.report(p.file, .duplicate_identifier, n.range, &.{"default"});
            got.value_ptr.* = kept;
        }
    }

    fn element(p: *Program, n: *const Node, parent: *Element, flags: Flags, decorators: []const *Node, valid: Decorators, what: Element.What) Error!*Element {
        const e = try p.a.create(Element);
        e.* = .{
            .node = n,
            .name = nameOf(n),
            .parent = parent,
            .file = p.file,
            .module_name = p.module_name,
            .flags = flags,
            .exported = flags.@"export",
            .decorator_nodes = decorators,
            .decorators = try p.decoratorsOf(decorators, valid),
            .what = what,
        };
        if (p.study) |s| if (!p.file.library) try s.elements.put(p.a, n, e);
        return e;
    }

    pub fn prototype(p: *Program, node: *const Node.Function) Error!Prototype {
        const o = try p.a.create(std.AutoArrayHashMapUnmanaged(*Element, void));
        o.* = .empty;
        return .{ .node = node, .overrides = o };
    }

    // Classes

    fn class(p: *Program, e: *Element) Error!void {
        const c = &e.what.class;
        const d = c.node;
        if (d.implements) |all| if (all.len > 0) {
            if (e.decorators.contains(.unmanaged)) {
                try p.report(p.file, .unmanaged_classes_cannot_implement_interfaces, d.name.range.join(all[all.len - 1].range), &.{});
            } else try p.implements.append(p.a, e);
        };
        if (d.extends != null) {
            try p.extends.append(p.a, e);
        } else if (!e.decorators.contains(.unmanaged) and !(p.file.library and std.mem.eql(u8, p.file.path, "~lib/object"))) c.extends_object = true;
        for (d.members) |m| switch (m.data) {
            .field => try p.field(m, e),
            .method => |*f| {
                if (f.flags.abstract and f.flags.generic)
                    try p.report(p.file, .an_interface_or_abstract_method_cannot_have_type_parameters, f.name.range, &.{nameOf(f.name)});
                if (f.name.data == .constructor) for (f.signature.data.function_type.parameters, 0..) |x, i| {
                    const flags = x.data.parameter.flags;
                    if (flags.public or flags.private or flags.protected or flags.readonly) try p.parameterField(x, i, e);
                };
                if (f.flags.get or f.flags.set) {
                    try p.accessor(f, e);
                } else if (try p.method(f, e)) |made| if (f.name.data == .constructor) {
                    c.constructor = made;
                };
            },
            else => {},
        };
    }

    fn interface(p: *Program, e: *Element) Error!void {
        const d = e.what.class.node;
        if (d.extends != null) try p.extends.append(p.a, e);
        for (d.members) |m| switch (m.data) {
            .field => |f| {
                if (f.initializer) |i| try p.report(p.file, .an_interface_property_cannot_have_an_initializer, i.range, &.{});
                const type_ = f.type orelse try p.omitted(f.name.range.atEnd());
                var flags = f.flags;
                flags.get = true;
                const getter = try p.synthetic(f.name, flags, f.decorators, &.{}, type_, m.range);
                try p.accessor(getter, e);
                if (f.flags.readonly) continue;
                flags.get = false;
                flags.set = true;
                const x = try p.a.create(Node);
                x.* = .{ .range = f.name.range, .data = .{ .parameter = .{ .kind = .default, .name = f.name, .type = type_, .initializer = null } } };
                try p.accessor(try p.synthetic(f.name, flags, f.decorators, try p.a.dupe(*Node, &.{x}), try p.omitted(f.name.range.atEnd()), m.range), e);
            },
            .method => |*f| {
                if (f.flags.generic)
                    try p.report(p.file, .an_interface_or_abstract_method_cannot_have_type_parameters, f.name.range, &.{nameOf(f.name)});
                if (f.flags.get or f.flags.set) try p.accessor(f, e) else _ = try p.method(f, e);
            },
            else => {},
        };
    }

    pub fn omitted(p: *Program, at: Range) Error!*Node {
        const n = try p.a.create(Node);
        n.* = .{ .range = at, .data = .omitted_type };
        return n;
    }

    /// A method without a body.
    pub fn synthetic(p: *Program, name: *Node, flags: Flags, decorators: []const *Node, params: []const *Node, returns: *Node, range: Range) Error!*Node.Function {
        const s = try p.a.create(Node);
        s.* = .{ .range = range, .data = .{ .function_type = .{ .parameters = params, .returns = returns, .this = null } } };
        const f = try p.a.create(Node.Function);
        f.* = .{ .name = name, .decorators = decorators, .flags = flags, .type_parameters = null, .signature = s, .body = null };
        return f;
    }

    fn field(p: *Program, node: *const Node, of: *Element) Error!void {
        const f = node.data.field;
        var valid: Decorators = .init(.{ .unsafe = true, .external = of.flags.ambient });
        if (f.flags.static) {
            valid.insert(.lazy);
            if (f.flags.readonly) valid.insert(.@"inline");
            const e = try p.element(f.name, of, f.flags, f.decorators, valid, .{ .global = .{
                .type_node = f.type,
                .initializer = f.initializer,
                .constant = f.flags.readonly,
                .ambient = f.flags.ambient,
            } });
            if (try p.put(of, e.name, e, null)) try p.by_node.put(p.a, node, of.member(e.name).?);
            return;
        }
        return p.fieldProperty(node, null, f.name, f.flags, f.decorators, valid, f.type, of);
    }

    fn parameterField(p: *Program, node: *const Node, at: usize, of: *Element) Error!void {
        const x = node.data.parameter;
        return p.fieldProperty(node, at, x.name, x.flags, &.{}, .empty, x.type, of);
    }

    /// A field as a property, read and written by functions of its own.
    fn fieldProperty(
        p: *Program,
        node: *const Node,
        parameter: ?usize,
        name: *Node,
        written: Flags,
        decorators: []const *Node,
        valid: Decorators,
        given: ?*Node,
        of: *Element,
    ) Error!void {
        var flags = written;
        flags.instance = true;
        const e = try p.element(name, of, flags, decorators, valid, .{ .property = .{ .field = node, .parameter = parameter } });
        const type_ = given orelse try p.omitted(name.range.atEnd());
        const none: Range = .{ .start = 0, .end = 0 };
        for ([_]bool{ true, false }) |get| {
            var own = flags;
            own.get = get;
            own.set = !get;
            const x = try p.a.create(Node);
            x.* = .{ .range = none, .data = .{ .parameter = .{ .kind = .default, .name = name, .type = type_, .initializer = null } } };
            const f = try p.synthetic(name, own, decorators, if (get) &.{} else try p.a.dupe(*Node, &.{x}), if (get) type_ else try p.omitted(none), none);
            const g = try p.a.create(Element);
            g.* = e.*;
            g.flags = own;
            g.name = try std.mem.concat(p.a, u8, &.{ if (get) "get:" else "set:", e.name });
            g.what = .{ .function = try p.prototype(f) };
            g.what.function.field = true;
            if (get) e.what.property.getter = g else e.what.property.setter = g;
        }
        _ = try p.putInstance(of, e);
    }

    fn method(p: *Program, f: *const Node.Function, of: *Element) Error!?*Element {
        const plain = !f.flags.generic;
        const e = try p.element(f.name, of, f.flags, f.decorators, .init(.{
            .@"inline" = true,
            .unsafe = true,
            .operator = plain,
            .operator_prefix = plain,
            .operator_postfix = plain,
            .external = of.flags.ambient,
            .builtin = p.file.library,
        }), .{ .function = try p.prototype(f) });
        if (!(if (f.flags.static) try p.put(of, e.name, e, null) else try p.putInstance(of, e))) return null;
        for (f.decorators) |d| {
            const kind: Operator.Decorated = switch (Decorator.of(d.data.decorator.name) orelse continue) {
                .operator => .binary,
                .operator_prefix => .prefix,
                .operator_postfix => .postfix,
                else => continue,
            };
            const args = d.data.decorator.arguments orelse &.{};
            if (args.len != 1) {
                try p.report(p.file, .expected_arguments_but_got, d.range, &.{ "1", try std.fmt.allocPrint(p.a, "{d}", .{args.len}) });
            } else if (args[0].data != .string) {
                try p.report(p.file, .string_literal_expected, args[0].range, &.{});
            } else if (Operator.of(kind, args[0].data.string)) |op| {
                const got = try of.what.class.operators.getOrPut(p.a, op);
                if (got.found_existing) {
                    try p.report(p.file, .duplicate_function_implementation, args[0].range, &.{});
                } else {
                    got.value_ptr.* = e;
                    e.what.function.operator = op;
                }
            } else try p.report(p.file, .is_not_a_valid_operator, args[0].range, &.{args[0].data.string});
        }
        return e;
    }

    /// `get` or `set`.
    fn accessor(p: *Program, f: *const Node.Function, of: *Element) Error!void {
        const name = nameOf(f.name);
        const among = if (f.flags.static) &of.members else &of.what.class.members;
        const property = if (among.get(name)) |old| old: {
            if (old.what != .property) return p.report(p.file, .duplicate_property, f.name.range, &.{name});
            break :old old;
        } else new: {
            var flags = f.flags;
            flags.get = false;
            flags.set = false;
            const e = try p.element(f.name, of, flags, &.{}, .empty, .{ .property = .{} });
            if (!(if (f.flags.static) try p.put(of, name, e, null) else try p.putInstance(of, e))) return;
            break :new e;
        };
        const slot = if (f.flags.get) &property.what.property.getter else &property.what.property.setter;
        if (slot.* != null) return p.report(p.file, .duplicate_property, f.name.range, &.{name});
        const e = try p.element(f.name, of, f.flags, f.decorators, .init(.{ .@"inline" = true, .unsafe = true }), .{ .function = try p.prototype(f) });
        e.name = try std.mem.concat(p.a, u8, &.{ if (f.flags.get) "get:" else "set:", name });
        slot.* = e;
    }

    fn putInstance(p: *Program, of: *Element, e: *Element) Error!bool {
        const got = try of.what.class.members.getOrPut(p.a, e.name);
        if (got.found_existing) {
            // Never two that go together: neither is a namespace or type.
            try p.report(p.file, .duplicate_identifier, e.node.?.range, &.{nameOf(e.node.?)});
            return false;
        }
        got.value_ptr.* = e;
        return true;
    }

    fn madeOf(e: *const Element, prototype_: *const Element) bool {
        var at: ?*const Element = e;
        while (at) |k| {
            if (k == prototype_) return true;
            at = k.what.class.base;
            // Of itself, which the resolver reports.
            if (at == e) break;
        }
        return false;
    }

    /// What classes extend and implement, once all names are known.
    fn relate(p: *Program) Error!void {
        const r = &p.resolver;
        for (p.extends.items) |e| {
            const c = &e.what.class;
            const at = c.node.extends.?;
            const base = try r.typeName(at.data.named_type.name, null, e.parent.?, e.file, true) orelse continue;
            if (base.what != .class or base.what.class.interface != c.interface) {
                try p.report(e.file, if (c.interface) .an_interface_can_only_extend_an_interface else .a_class_may_only_extend_another_class, at.range, &.{});
                continue;
            }
            if (!c.interface) {
                if (base.decorators.contains(.final)) try p.report(e.file, .class_is_final_and_cannot_be_extended, at.range, &.{base.name});
                if (base.decorators.contains(.unmanaged) != e.decorators.contains(.unmanaged))
                    try p.report(e.file, .unmanaged_classes_cannot_extend_managed_classes_and_vice_versa, e.node.?.range.join(at.range), &.{});
            }
            if (madeOf(e, base)) {
                try p.report(base.file, .is_referenced_directly_or_indirectly_in_its_own_base_expression, base.node.?.range, &.{base.name});
            } else c.base = base;
        }
        for (p.extends.items) |e| for (e.what.class.members.values()) |m| {
            if (!m.flags.override) continue;
            var at = e.what.class.base;
            while (at) |b| : (at = b.what.class.base) if (b == e or b.what.class.members.contains(m.name)) break;
            if (at != null) continue;
            // As with asc, one that extends nothing that was found is none.
            const base = e.what.class.base orelse continue;
            try p.report(m.file, .this_member_cannot_have_an_override_modifier_because_it_is_not_declared_in_the_base_class, m.node.?.range, &.{base.name});
        };
        for (p.implements.items) |e| for (e.what.class.node.implements.?) |at| {
            const i = try r.typeName(at.data.named_type.name, null, e.parent.?, e.file, true) orelse continue;
            if (i.what == .class and i.what.class.interface) {
                try e.what.class.interfaces.append(p.a, i);
            } else try p.report(e.file, .a_class_can_only_implement_an_interface, at.range, &.{});
        };
        for (p.extends.items) |e| if (e.what.class.base) |b| try p.overridesOf(e, b);
        for (p.implements.items) |e| {
            if (e.what.class.base) |b| try p.overridesOf(e, b);
            for (e.what.class.interfaces.items) |i| try p.overridesOf(e, i);
        }
        p.extends = .empty;
        p.implements = .empty;
    }

    /// Marks what of `from` and those it extends `e` stands for.
    fn overridesOf(p: *Program, e: *Element, from: *Element) Error!void {
        var at: ?*Element = from;
        // One that extends itself, which the resolver reports, once.
        var seen: std.AutoHashMapUnmanaged(*Element, void) = .empty;
        while (at) |b| : (at = b.what.class.base) {
            if ((try seen.getOrPut(p.a, b)).found_existing) break;
            for (e.what.class.members.values()) |m| if (b.what.class.members.get(m.name)) |old| try p.override(e, m, b, old);
            for (b.what.class.interfaces.items) |i| if (i != b) try p.overridesOf(e, i);
        }
    }

    fn override(p: *Program, e: *Element, m: *Element, b: *Element, old: *Element) Error!void {
        if (m.flags.constructor or m.flags.private) return;
        const at = m.node.?.range;
        const alike = m.isPublic() == old.isPublic() or (m.flags.private == old.flags.private and m.flags.protected == old.flags.protected);
        if (m.what == .function and old.what == .function) {
            if (m.what.function.generic() != old.what.function.generic())
                return p.report(m.file, .cannot_override_generic_method_with_a_non_generic_method_or_vice_versa, at, &.{m.name});
            if (!alike) try p.report(m.file, .overload_signatures_must_all_be_public_private_or_protected, at, &.{});
            try p.standsFor(m, old);
        } else if (m.what == .property and old.what == .property) {
            const x = m.what.property;
            const y = old.what.property;
            if (!alike) try p.report(m.file, .overload_signatures_must_all_be_public_private_or_protected, at, &.{});
            if (!old.parent.?.what.class.interface) {
                if ((x.field != null) != (y.field != null)) return p.report(
                    m.file,
                    if (x.field != null)
                        .is_defined_as_an_accessor_in_class_but_is_overridden_here_in_as_an_instance_property
                    else
                        .is_defined_as_a_property_in_class_but_is_overridden_here_in_as_an_accessor,
                    at,
                    &.{ m.name, try b.internalName(p.a), try e.internalName(p.a) },
                );
                if (x.field != null) return;
            }
            old.flags.overridden = true;
            if (y.getter) |g| if (x.getter) |f| try p.standsFor(f, g) else markOverridden(g);
            if (y.setter) |g| if (x.setter) |f| try p.standsFor(f, g);
        } else try p.report(m.file, .property_in_type_is_not_assignable_to_the_same_property_in_base_type, at, &.{ m.name, try e.internalName(p.a), try b.internalName(p.a) });
    }

    fn standsFor(p: *Program, m: *Element, old: *Element) Error!void {
        markOverridden(old);
        try old.what.function.overrides.put(p.a, m, {});
    }

    fn markOverridden(e: *Element) void {
        e.flags.overridden = true;
        for (e.what.function.instances.values()) |f| f.self.flags.overridden = true;
    }

    fn variables(p: *Program, node: *const Node, parent: *Element) Error!void {
        const v = node.data.variables;
        for (v.declarations) |d| {
            const x = &d.data.variable;
            const e = try p.element(x.name, parent, x.flags, v.decorators, .init(.{
                .global = true,
                .lazy = true,
                .external = x.flags.ambient,
                .@"inline" = x.flags.@"const",
                .builtin = p.file.library,
            }), .{ .global = .{
                .type_node = x.type,
                .initializer = x.initializer,
                .constant = x.flags.@"const",
                .ambient = x.flags.ambient,
            } });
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
                    .@"enum" => .class,
                    .class => |k| if (k.interface) .none else .class,
                    else => .none,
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

    /// What every file has by `name` so far. A name of asc's own counts,
    /// except while asc's files are read.
    fn earlier(p: *Program, name: []const u8) Error!?*Element {
        return if (p.file.library) p.globals.get(name) else p.global(name);
    }

    fn ensureGlobal(p: *Program, name: []const u8, new: *Element) Error!*Element {
        var e = new;
        if (try p.earlier(name)) |old| {
            if (old != e) e = try p.merged(old, e) orelse {
                try p.report(p.file, .duplicate_identifier, e.node.?.range, &.{name});
                return new;
            };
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
        switch (e.what) {
            .class => |k| for (k.members.values()) |m| mark(m),
            .property => |x| {
                if (x.getter) |g| mark(g);
                if (x.setter) |g| mark(g);
            },
            else => {},
        }
        for (e.members.values()) |m| mark(m);
    }

    // What every file has

    /// What a name stands for in every file: what is marked `@global`, and
    /// asc's library. Null: nothing, or not implemented (`library`).
    pub fn global(p: *Program, name: []const u8) Error!?*Element {
        if (p.unused.contains(name)) return null;
        if (p.globals.get(name)) |e| return e;
        if (constants.get(name)) |c| return p.constant(name, c);
        if (std.mem.eql(u8, name, "ASC_NO_ASSERT")) return p.constant(name, .{ .bool, @intFromBool(p.no_assert) });
        if (std.mem.eql(u8, name, "ASC_RUNTIME")) return p.constant(name, .{ .i32, @backingInt(p.runtime) });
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
        if (std.meta.stringToEnum(Alias.Own, name)) |own| return try p.typeElement(name, .{ .own = own });
        const alone = std.StaticStringMap(void).initComptime(.{ .{"void"}, .{"number"}, .{"boolean"} });
        if (alone.has(name)) return try p.typeElement(name, .{ .type = Type.named(name) });
        const as_: []const u8 = if (std.mem.eql(u8, name, "Math")) "NativeMath" else if (std.mem.eql(u8, name, "Mathf")) "NativeMathf" else name;
        var path = file_of.get(as_) orelse "~lib/builtins";
        if (p.runtime != .stub and std.mem.eql(u8, path, "~lib/rt/stub"))
            path = if (std.mem.endsWith(u8, name, "alloc") or std.mem.eql(u8, name, "__free")) "~lib/rt/tlsf" else if (p.runtime == .minimal) "~lib/rt/tcms" else "~lib/rt/itcms";
        const f = try p.libraryFile(path);
        const missing = std.mem.startsWith(u8, name, "ref_");
        const e = f.element.members.get(as_) orelse if (missing) return try p.missingElement(name) else return null;
        const alias = std.StaticStringMap(void).initComptime(.{ .{"abort"}, .{"trace"}, .{"seed"} });
        if (!e.exported and !e.decorators.contains(.global) and !alias.has(name)) return null;
        return e;
    }

    fn typeElement(p: *Program, name: []const u8, alias: Alias) Error!*Element {
        const e = try p.a.create(Element);
        const native = p.files.values()[0];
        e.* = .{ .name = name, .parent = &native.element, .file = native, .what = .{ .alias = alias } };
        return e;
    }

    fn missingElement(p: *Program, name: []const u8) Error!*Element {
        const e = try p.typeElement(name, .{});
        e.what = .{ .other = name };
        return e;
    }

    /// What a name stands for in `in`, else in every file.
    pub fn lookup(p: *Program, in: *const Element, name: []const u8) Error!?*Element {
        return in.lookup(name) orelse try p.global(name);
    }

    /// A class of asc's library.
    pub fn classNamed(p: *Program, name: []const u8) Error!*Element {
        return (try p.global(name)).?;
    }

    fn libraryFile(p: *Program, path: []const u8) Error!*File {
        if (p.files.get(path)) |f| return f;
        const from = p.files.count();
        // In the middle of taking in others, maybe.
        const outer = .{ p.imports, p.exports, p.star_exports, p.file, p.module_name, p.extends, p.implements };
        const f = (try p.open(path)).?;
        try p.readImports(f);
        try p.link(from);
        p.imports, p.exports, p.star_exports, p.file, p.module_name, p.extends, p.implements = outer;
        return f;
    }
};

const LibraryFile = struct { path: []const u8, text: []const u8 };
/// asc's own, unchanged (std/NOTICE.md).
pub const library_files = [_]LibraryFile{
    .{ .path = "~lib/array", .text = @embedFile("std/array.ts") },
    .{ .path = "~lib/arraybuffer", .text = @embedFile("std/arraybuffer.ts") },
    .{ .path = "~lib/atomics", .text = @embedFile("std/atomics.ts") },
    .{ .path = "~lib/bindings/dom", .text = @embedFile("std/bindings/dom.ts") },
    .{ .path = "~lib/bindings/node", .text = @embedFile("std/bindings/node.ts") },
    .{ .path = "~lib/builtins", .text = @embedFile("std/builtins.ts") },
    .{ .path = "~lib/compat", .text = @embedFile("std/compat.ts") },
    .{ .path = "~lib/console", .text = @embedFile("std/console.ts") },
    .{ .path = "~lib/crypto", .text = @embedFile("std/crypto.ts") },
    .{ .path = "~lib/dataview", .text = @embedFile("std/dataview.ts") },
    .{ .path = "~lib/date", .text = @embedFile("std/date.ts") },
    .{ .path = "~lib/diagnostics", .text = @embedFile("std/diagnostics.ts") },
    .{ .path = "~lib/error", .text = @embedFile("std/error.ts") },
    .{ .path = "~lib/function", .text = @embedFile("std/function.ts") },
    .{ .path = "~lib/iterator", .text = @embedFile("std/iterator.ts") },
    .{ .path = "~lib/map", .text = @embedFile("std/map.ts") },
    .{ .path = "~lib/math", .text = @embedFile("std/math.ts") },
    .{ .path = "~lib/memory", .text = @embedFile("std/memory.ts") },
    .{ .path = "~lib/number", .text = @embedFile("std/number.ts") },
    .{ .path = "~lib/object", .text = @embedFile("std/object.ts") },
    .{ .path = "~lib/performance", .text = @embedFile("std/performance.ts") },
    .{ .path = "~lib/polyfills", .text = @embedFile("std/polyfills.ts") },
    .{ .path = "~lib/process", .text = @embedFile("std/process.ts") },
    .{ .path = "~lib/reference", .text = @embedFile("std/reference.ts") },
    .{ .path = "~lib/regexp", .text = @embedFile("std/regexp.ts") },
    .{ .path = "~lib/rt", .text = @embedFile("std/rt.ts") },
    .{ .path = "~lib/rt/common", .text = @embedFile("std/rt/common.ts") },
    .{ .path = "~lib/rt/itcms", .text = @embedFile("std/rt/itcms.ts") },
    .{ .path = "~lib/rt/rtrace", .text = @embedFile("std/rt/rtrace.ts") },
    .{ .path = "~lib/rt/stub", .text = @embedFile("std/rt/stub.ts") },
    .{ .path = "~lib/rt/tcms", .text = @embedFile("std/rt/tcms.ts") },
    .{ .path = "~lib/rt/tlsf", .text = @embedFile("std/rt/tlsf.ts") },
    .{ .path = "~lib/set", .text = @embedFile("std/set.ts") },
    .{ .path = "~lib/shared/feature", .text = @embedFile("std/shared/feature.ts") },
    .{ .path = "~lib/shared/runtime", .text = @embedFile("std/shared/runtime.ts") },
    .{ .path = "~lib/shared/target", .text = @embedFile("std/shared/target.ts") },
    .{ .path = "~lib/shared/typeinfo", .text = @embedFile("std/shared/typeinfo.ts") },
    .{ .path = "~lib/staticarray", .text = @embedFile("std/staticarray.ts") },
    .{ .path = "~lib/string", .text = @embedFile("std/string.ts") },
    .{ .path = "~lib/symbol", .text = @embedFile("std/symbol.ts") },
    .{ .path = "~lib/table", .text = @embedFile("std/table.ts") },
    .{ .path = "~lib/typedarray", .text = @embedFile("std/typedarray.ts") },
    .{ .path = "~lib/uri", .text = @embedFile("std/uri.ts") },
    .{ .path = "~lib/util/bytes", .text = @embedFile("std/util/bytes.ts") },
    .{ .path = "~lib/util/casemap", .text = @embedFile("std/util/casemap.ts") },
    .{ .path = "~lib/util/error", .text = @embedFile("std/util/error.ts") },
    .{ .path = "~lib/util/hash", .text = @embedFile("std/util/hash.ts") },
    .{ .path = "~lib/util/math", .text = @embedFile("std/util/math.ts") },
    .{ .path = "~lib/util/memory", .text = @embedFile("std/util/memory.ts") },
    .{ .path = "~lib/util/number", .text = @embedFile("std/util/number.ts") },
    .{ .path = "~lib/util/sort", .text = @embedFile("std/util/sort.ts") },
    .{ .path = "~lib/util/string", .text = @embedFile("std/util/string.ts") },
    .{ .path = "~lib/util/uri", .text = @embedFile("std/util/uri.ts") },
};
/// The rest of asc's library.
const other_library_files = [_][]const u8{ "bindings/asyncify", "vector" };

/// Which file has what name that every file may use.
const exported_by = [_][2][]const u8{
    .{ "~lib/array", "Array" },
    .{ "~lib/arraybuffer", "ArrayBuffer ArrayBufferView" },
    .{ "~lib/compat", "NonNullable ReturnType" },
    .{ "~lib/console", "console" },
    .{ "~lib/crypto", "crypto" },
    .{ "~lib/dataview", "DataView" },
    .{ "~lib/date", "Date" },
    .{ "~lib/diagnostics", "ERROR INFO WARNING" },
    .{ "~lib/error", "Error RangeError SyntaxError TypeError URIError" },
    .{ "~lib/function", "Function" },
    .{ "~lib/iterator", "Iterable Iterator" },
    .{ "~lib/map", "Map" },
    .{ "~lib/math", "NativeMath NativeMathf JSMath ipow32 ipow64" },
    .{ "~lib/memory", "__data_end __heap_base __stack_pointer heap memory" },
    .{ "~lib/atomics", "Atomics" },
    .{ "~lib/number", "Bool F32 F64 I16 I32 I64 I8 Infinity Isize NaN U16 U32 U64 U8 Usize isFinite isNaN" },
    .{ "~lib/object", "Object" },
    .{ "~lib/performance", "performance" },
    .{ "~lib/polyfills", "bswap" },
    .{ "~lib/reference", "externref anyref eqref structref arrayref i31ref funcref stringref" },
    .{ "~lib/process", "process" },
    .{ "~lib/regexp", "RegExp" },
    .{ "~lib/rt", "__newArray __newBuffer __rtti_base __typeinfo __visit_globals __visit_members __tostack" },
    .{ "~lib/rt/stub", "__alloc __realloc __free __reset __new __renew __link __pin __unpin __visit __collect" },
    .{ "~lib/set", "Set" },
    .{ "~lib/staticarray", "StaticArray" },
    .{ "~lib/string", "String TemplateStringsArray parseFloat parseInt string" },
    .{ "~lib/symbol", "Symbol symbol" },
    .{ "~lib/table", "table" },
    .{ "~lib/typedarray", "Float32Array Float64Array Int16Array Int32Array Int64Array Int8Array Uint16Array Uint32Array Uint64Array Uint8Array Uint8ClampedArray" },
    .{ "~lib/uri", "decodeURI decodeURIComponent encodeURI encodeURIComponent" },
};

/// What asc sets for a program compiled as here: for a host other than
/// JavaScript's, not optimized, without a runtime.
const constants = std.StaticStringMap(struct { Type, i32 }).initComptime(.{
    .{ "ASC_TARGET", .{ .i32, 1 } },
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

pub fn nameOf(n: *const Node) []const u8 {
    return if (n.data == .constructor) "constructor" else n.data.identifier.text;
}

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

/// The names asc's library has for every file, but those of `~lib/builtins`.
pub const library_names = names: {
    @setEvalBranchQuota(20_000);
    var n: usize = 0;
    for (exported_by) |x| {
        var it = std.mem.tokenizeScalar(u8, x[1], ' ');
        while (it.next()) |_| n += 1;
    }
    var all: [n][]const u8 = undefined;
    n = 0;
    for (exported_by) |x| {
        var it = std.mem.tokenizeScalar(u8, x[1], ' ');
        while (it.next()) |name| : (n += 1) all[n] = name;
    }
    break :names all;
};

const file_of = std.StaticStringMap([]const u8).initComptime(all: {
    @setEvalBranchQuota(100_000);
    var n = 0;
    for (exported_by) |x| {
        var it = std.mem.tokenizeScalar(u8, x[1], ' ');
        while (it.next()) |_| n += 1;
    }
    var all: [n]struct { []const u8, []const u8 } = undefined;
    n = 0;
    for (exported_by) |x| {
        var it = std.mem.tokenizeScalar(u8, x[1], ' ');
        while (it.next()) |name| : (n += 1) all[n] = .{ name, x[0] };
    }
    break :all all;
});
