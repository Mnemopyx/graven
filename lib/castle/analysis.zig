//! What a source says about itself, for whoever shows or edits it: a
//! language server (`apps/castle/lsp.zig`). Its problems, also in what the
//! module does not use; what each name stands for and is, where else it is
//! used, and which names could go somewhere. Places are bytes of the text.
//!
//! The compiler does the looking up (`program.Study`). A walk through the
//! tree adds what the compiler does not keep, the places where locals are
//! declared, and serves what it never compiles: what has type parameters and
//! is not used.

const std = @import("std");
const Allocator = std.mem.Allocator;
const as = @import("graven_assemblyscript");
const program = @import("program.zig");
const convert = @import("convert.zig");
const classes = @import("class.zig");
const Target = @import("resolve.zig").Target;
const Type = @import("types.zig").Type;
const Element = program.Element;
const File = program.File;
const Node = as.Node;
const Range = as.ast.Range;
const Error = Allocator.Error;

pub const Options = struct {
    /// As of `compile`.
    name: []const u8 = "main",
    reader: ?program.Reader = null,
    uses: []const program.Use = &.{},
    /// Where asc's library stays between one and the next.
    shelf: ?*Shelf = null,
};

pub const Shelf = program.Shelf;

/// Where something is declared: its name there, or a file as a whole.
pub const Place = struct {
    file: *const File,
    node: ?*const Node,

    pub fn range(p: Place) Range {
        return if (p.node) |n| n.range else .{ .start = 0, .end = 0 };
    }
    pub fn eql(a: Place, b: Place) bool {
        return a.file == b.file and a.node == b.node;
    }
};

/// A name in the text.
pub const Use = struct {
    node: *const Node,
    /// What it stands for, where that has a place.
    place: ?Place,
    element: ?*Element = null,
    declares: bool = false,
    /// `x.y`, whose type is this member's.
    whole: ?*const Node = null,
};

pub const Severity = enum { mistake, unused_code };

pub const Kind = enum { function, method, constructor, field, property, variable, constant, parameter, class, interface, @"enum", enum_value, namespace, type, type_parameter, keyword, file };

pub const Symbol = struct {
    name: []const u8,
    kind: Kind,
    /// All of it, and its name.
    range: Range,
    name_range: Range,
    children: []const Symbol = &.{},
};

pub const Hover = struct {
    /// The declaration, as AssemblyScript.
    code: []const u8,
    /// The comment before it.
    text: []const u8,
    range: Range,
};

pub const Item = struct {
    name: []const u8,
    kind: Kind,
    /// How it is declared, on one line.
    detail: []const u8 = "",
};

pub const Call = struct {
    code: []const u8,
    text: []const u8,
    /// In `code`.
    parameters: []const Range,
    /// The parameter being written.
    active: u32,
};

/// What a name in a declaration belongs to.
const Owner = struct {
    node: *const Node,
    /// What that is in: a class, an enum, or `variables`.
    in: ?*const Node,
};

pub const Analysis = struct {
    arena: std.heap.ArenaAllocator,
    p: program.Program,
    study: program.Study = .{},
    notes: convert.Notes = .empty,
    /// The source's.
    file: *File,
    uses_of: std.AutoHashMapUnmanaged(*const File, []const Use) = .empty,
    owners_of: std.AutoHashMapUnmanaged(*const File, *std.AutoHashMapUnmanaged(*const Node, Owner)) = .empty,

    /// `source`, and what `options.reader` gives, are kept as they are.
    pub fn make(gpa: Allocator, source: []const u8, options: Options) Error!*Analysis {
        const x = try gpa.create(Analysis);
        errdefer gpa.destroy(x);
        x.* = .{ .arena = .init(gpa), .p = undefined, .file = undefined };
        errdefer x.arena.deinit();
        const a = x.arena.allocator();
        x.p = .{ .a = a, .gpa = gpa, .reader = options.reader, .no_assert = false, .runtime = .incremental, .uses = options.uses, .resolver = .{ .a = a }, .study = &x.study, .shelf = options.shelf };
        errdefer x.p.deinit();
        x.file = (try x.p.read(options.name, source)).?;
        x.notes = (try convert.convert(&x.p, x.file, false)).notes;
        if (x.p.failed) return error.OutOfMemory;
        return x;
    }

    pub fn deinit(x: *Analysis) void {
        const gpa = x.p.gpa;
        x.p.deinit();
        x.arena.deinit();
        gpa.destroy(x);
    }

    /// Those asc tells: the parser's, or without any of those the
    /// compiler's; and then those in what the module does not use.
    pub fn problems(x: *const Analysis) []const program.Problem {
        const all = x.p.problems.items;
        return if (x.study.read > 0) all[0..x.study.read] else all;
    }
    pub fn severity(x: *const Analysis, i: usize) Severity {
        return if (x.study.read > 0 or i < x.study.used) .mistake else .unused_code;
    }

    /// Those that are not asc's library, the source first.
    pub fn files(x: *const Analysis, a: Allocator) Error![]const *const File {
        var out: std.ArrayList(*const File) = .empty;
        for (x.p.files.values()) |f| if (!f.library) try out.append(a, f);
        return out.items;
    }

    // Names

    /// The name that is at `at`, or ends there.
    pub fn useAt(x: *Analysis, f: *const File, at: u32) Error!?Use {
        var best: ?Use = null;
        for (try x.uses(f)) |u| {
            if (at < u.node.range.start or at > u.node.range.end) continue;
            if (best == null or u.node.range.start == at) best = u;
        }
        return best;
    }

    /// Every use of what is declared at `place`, the declaration too.
    pub fn usesOf(x: *Analysis, a: Allocator, f: *const File, place: Place, out: *std.ArrayList(Use)) Error!void {
        for (try x.uses(f)) |u| if (u.place) |to| if (to.eql(place)) try out.append(a, u);
    }

    pub fn uses(x: *Analysis, f: *const File) Error![]const Use {
        if (x.uses_of.get(f)) |all| return all;
        const a = x.arena.allocator();
        var w: Walk = .{ .x = x, .a = a, .file = f, .space = &f.element };
        w.walk(f.tree.?.root);
        if (w.failed) return error.OutOfMemory;
        try x.uses_of.put(a, f, w.uses.items);
        return w.uses.items;
    }

    fn placeOf(e: *const Element) ?Place {
        const node = e.node orelse return if (e.what == .file) .{ .file = e.file, .node = null } else null;
        // Both of an accessor are the one property.
        if (e.what == .function and e.name.len > 4 and e.name[3] == ':') if (e.parent) |k| {
            const m = k.members.get(e.name[4..]) orelse if (k.what == .class) k.what.class.members.get(e.name[4..]) else null;
            if (m) |q| if (q.node) |n| return .{ .file = q.file, .node = n };
        };
        return .{ .file = e.file, .node = node };
    }

    fn elementOf(on: Target) ?*Element {
        return switch (on) {
            .element => |e| e,
            .class => |k| k.prototype,
            .function => |f| f.element,
            .property => |q| q.element,
            .local, .index => null,
        };
    }

    // Declarations

    fn owner(x: *Analysis, f: *const File, name: *const Node) Error!?Owner {
        const a = x.arena.allocator();
        const got = try x.owners_of.getOrPut(a, f);
        if (!got.found_existing) {
            got.value_ptr.* = try a.create(std.AutoHashMapUnmanaged(*const Node, Owner));
            got.value_ptr.*.* = .empty;
            var o: Owners = .{ .a = a, .to = got.value_ptr.* };
            if (f.tree) |t| o.visit(t.root);
            if (o.failed) {
                _ = x.owners_of.remove(f);
                return error.OutOfMemory;
            }
        }
        return got.value_ptr.*.get(name);
    }

    const Owners = struct {
        a: Allocator,
        to: *std.AutoHashMapUnmanaged(*const Node, Owner),
        in: ?*const Node = null,
        failed: bool = false,

        fn visit(o: *Owners, n: *const Node) void {
            const name: ?*const Node = switch (n.data) {
                inline .variable, .function, .method, .field, .class, .interface, .@"enum", .enum_value, .namespace, .type, .type_parameter, .parameter => |d| d.name,
                .import => |d| d.namespace,
                else => null,
            };
            if (name) |x| o.to.put(o.a, x, .{ .node = n, .in = o.in }) catch {
                o.failed = true;
            };
            const outer = o.in;
            defer o.in = outer;
            switch (n.data) {
                .class, .interface, .@"enum", .variables, .block => o.in = n,
                else => {},
            }
            n.eachChild(o, visit);
        }
    };

    /// `constructor(public x: i32)`
    fn makesField(n: *const Node) bool {
        const f = n.data.parameter.flags;
        return f.public or f.private or f.protected or f.readonly;
    }

    fn kindOf(o: Owner) Kind {
        return switch (o.node.data) {
            .variable => |v| if (v.flags.@"const") .constant else .variable,
            .function => .function,
            .method => |m| if (m.name.data == .constructor) .constructor else if (m.flags.get or m.flags.set) .property else .method,
            .field => .field,
            .class => .class,
            .interface => .interface,
            .@"enum" => .@"enum",
            .enum_value => .enum_value,
            .namespace, .import => .namespace,
            .type => .type,
            .type_parameter => .type_parameter,
            .parameter => if (makesField(o.node)) .field else .parameter,
            else => .variable,
        };
    }

    /// As it is written, without its body, and with the type it has where
    /// none is written.
    fn header(x: *Analysis, place: Place, note: ?convert.Note) Error![]const u8 {
        const a = x.arena.allocator();
        const name = place.node orelse return std.fmt.allocPrint(a, "module \"{s}\"", .{place.file.path});
        const o = try x.owner(place.file, name) orelse return textOf(place.file, name.range);
        const tree = &place.file.tree.?;
        const in = if (o.in) |n| switch (n.data) {
            inline .class, .interface, .@"enum" => |d| try std.mem.concat(a, u8, &.{ textOf(place.file, d.name.range), "." }),
            else => "",
        } else "";
        const type_text: []const u8 = if (note orelse x.notes.get(name)) |n| if (n.type == .void or n.type == .auto) "" else n.type.text() else "";
        switch (o.node.data) {
            .function => |d| {
                const text = textOf(place.file, .{ .start = d.name.range.start, .end = @max(d.name.range.end, d.signature.range.end) });
                return std.mem.concat(a, u8, &.{ "function ", text });
            },
            .method => |d| {
                const text = textOf(place.file, .{ .start = d.name.range.start, .end = @max(d.name.range.end, d.signature.range.end) });
                return std.mem.concat(a, u8, &.{ if (d.flags.static) "static " else "", if (d.flags.get) "get " else if (d.flags.set) "set " else "", in, text });
            },
            inline .variable, .field, .parameter => |d, tag| {
                const own = textOf(place.file, name.range);
                const written: []const u8 = if (@as(?*const Node, d.type)) |t| (if (t.data == .omitted_type) "" else textOf(place.file, t.range)) else "";
                const before = switch (tag) {
                    .variable => if (d.flags.@"const") "const " else "let ",
                    .field => if (d.flags.static and d.flags.readonly) "static readonly " else if (d.flags.static) "static " else if (d.flags.readonly) "readonly " else "",
                    else => if (makesField(o.node)) (if (d.flags.readonly) "readonly " else "") else "(parameter) ",
                };
                var out: std.ArrayList(u8) = .empty;
                try out.print(a, "{s}{s}{s}", .{ before, if (tag == .field or (tag == .parameter and makesField(o.node))) in else "", own });
                const shown = if (written.len > 0) written else type_text;
                if (shown.len > 0) try out.print(a, ": {s}", .{shown});
                if (tag == .variable) if (d.flags.@"const") if (d.initializer) |i| switch (i.data) {
                    .integer, .float, .string, .true, .false, .unary_prefix => {
                        const v = textOf(place.file, i.range);
                        if (v.len <= 60) try out.print(a, " = {s}", .{v});
                    },
                    else => {},
                };
                // Of a class or function with type parameters: what it is here.
                if (written.len > 0 and type_text.len > 0 and !std.mem.eql(u8, written, type_text) and note != null)
                    try out.print(a, "  // {s}", .{type_text});
                return out.items;
            },
            inline .class, .interface => |d, tag| {
                // Up to its members.
                var i = tree.firstFrom(d.name.range.end);
                while (i < tree.tokens.len and tree.tokens[i].kind != .@"{") i += 1;
                const end = if (i == 0) name.range.end else @max(name.range.end, tree.tokens[i - 1].end);
                return std.mem.concat(a, u8, &.{ if (tag == .class) "class " else "interface ", textOf(place.file, .{ .start = name.range.start, .end = end }) });
            },
            .@"enum" => return std.mem.concat(a, u8, &.{ "enum ", textOf(place.file, name.range) }),
            .enum_value => return std.mem.concat(a, u8, &.{ in, textOf(place.file, o.node.range) }),
            .namespace => return std.mem.concat(a, u8, &.{ "namespace ", textOf(place.file, name.range) }),
            .import => return std.mem.concat(a, u8, &.{ "import * as ", textOf(place.file, name.range) }),
            .type => |d| return std.mem.concat(a, u8, &.{ "type ", textOf(place.file, .{ .start = name.range.start, .end = d.type.range.end }) }),
            else => return std.mem.concat(a, u8, &.{ "(type parameter) ", textOf(place.file, o.node.range) }),
        }
    }

    /// The comment that belongs to it: the last block before it, or the
    /// lines right above.
    fn comment(x: *Analysis, place: Place) Error![]const u8 {
        const name = place.node orelse return "";
        const o = try x.owner(place.file, name) orelse return "";
        if (o.node.data == .parameter or o.node.data == .type_parameter) return "";
        const tree = &place.file.tree.?;
        const from = if (o.in != null and o.node.data == .variable) @min(o.in.?.range.start, name.range.start) else o.node.range.start;
        const start = if (o.in != null and o.node.data == .variable and o.in.?.data != .variables) o.node.range.start else from;
        var i = tree.firstFrom(start);
        while (i > 0) switch (tree.tokens[i - 1].kind) {
            .@"export", .declare, .default, .abstract, .static, .public, .private, .protected, .readonly, .override, .@"const", .let, .@"var" => i -= 1,
            else => break,
        };
        const a = x.arena.allocator();
        var lines: std.ArrayList([]const u8) = .empty;
        var it = tree.triviaBefore(i);
        // What follows a token on its line belongs to that.
        var own_line = i == 0;
        while (it.next()) |t| {
            const text = t.slice(tree.source);
            switch (t.kind) {
                .white_space => {
                    const n = std.mem.countScalar(u8, text, '\n');
                    if (n > 0) own_line = true;
                    if (n > 1) lines.clearRetainingCapacity();
                },
                .line_comment, .triple_comment => if (own_line) try lines.append(a, std.mem.trim(u8, std.mem.trimStart(u8, text, "/"), " \t\r")),
                .block_comment => if (own_line or std.mem.startsWith(u8, text, "/**")) {
                    lines.clearRetainingCapacity();
                    const inside = if (text.len >= 4) text[2 .. text.len - 2] else "";
                    var each = std.mem.splitScalar(u8, inside, '\n');
                    while (each.next()) |line| try lines.append(a, std.mem.trim(u8, std.mem.trimStart(u8, std.mem.trim(u8, line, " \t\r"), "*"), " \t\r"));
                },
                else => {},
            }
        }
        return std.mem.trim(u8, try std.mem.join(a, "\n", lines.items), "\n");
    }

    pub fn hover(x: *Analysis, f: *const File, at: u32) Error!?Hover {
        const u = try x.useAt(f, at) orelse return null;
        const a = x.arena.allocator();
        const note = x.notes.get(u.whole orelse u.node);
        const text = textOf(f, u.node.range);
        const place = u.place orelse {
            const code = if (u.element) |e| switch (e.what) {
                .alias => try std.fmt.allocPrint(a, "type {s}", .{text}),
                .global => |g| try std.fmt.allocPrint(a, "const {s}: {s}", .{ text, if (g.type) |t| t.text() else "auto" }),
                else => text,
            } else if (note != null and note.?.type != .void) try std.fmt.allocPrint(a, "{s}: {s}", .{ text, note.?.type.text() }) else return null;
            return .{ .code = code, .text = "", .range = u.node.range };
        };
        const value = if (try x.kindAt(place)) |k| switch (k) {
            .variable, .constant, .field, .property, .parameter => note,
            else => null,
        } else null;
        return .{ .code = try x.header(place, value), .text = try x.comment(place), .range = u.node.range };
    }

    fn kindAt(x: *Analysis, place: Place) Error!?Kind {
        const n = place.node orelse return .file;
        return if (try x.owner(place.file, n)) |o| kindOf(o) else null;
    }

    // What a file has

    pub fn outline(x: *Analysis, f: *const File) Error![]const Symbol {
        var out: std.ArrayList(Symbol) = .empty;
        for (f.tree.?.root.data.file.statements) |s| try x.outlined(s, null, &out);
        return out.items;
    }

    fn outlined(x: *Analysis, n: *const Node, in: ?*const Node, out: *std.ArrayList(Symbol)) Error!void {
        const a = x.arena.allocator();
        var children: std.ArrayList(Symbol) = .empty;
        const name: *const Node = switch (n.data) {
            .variables => |v| {
                for (v.declarations) |d| try x.outlined(d, n, out);
                return;
            },
            .export_default => |d| return x.outlined(d.declaration, in, out),
            inline .variable, .function, .method, .field, .type, .enum_value => |d| d.name,
            inline .class, .interface, .namespace => |d| name: {
                for (d.members) |m| try x.outlined(m, n, &children);
                break :name d.name;
            },
            .@"enum" => |d| name: {
                for (d.values) |m| try x.outlined(m, n, &children);
                break :name d.name;
            },
            else => return,
        };
        const text = program.nameOf(name);
        try out.append(a, .{
            .name = if (text.len == 0) "(no name)" else text,
            .kind = kindOf(.{ .node = n, .in = in }),
            .range = n.range.join(name.range),
            .name_range = name.range,
            .children = children.items,
        });
    }

    // What could be written

    /// The names that could stand where the one at `at` is.
    pub fn complete(x: *Analysis, f: *const File, at: u32) Error![]const Item {
        const a = x.arena.allocator();
        var w: Walk = .{ .x = x, .a = a, .file = f, .space = &f.element, .stop = at };
        w.walk(f.tree.?.root);
        if (w.failed) return error.OutOfMemory;
        var out: Items = .{ .x = x, .a = a };
        const found = w.found orelse return &.{};
        switch (found) {
            .declaration => {},
            .member => |n| if (x.study.on.get(n)) |on| {
                try out.membersOf(on);
            } else if (w.writtenOf(n.data.property_access.expression)) |k| {
                if (!k.instance) return out.membersAt(k.element);
                var up: ?*Element = k.element;
                var left: u32 = deepest;
                while (up) |b| : (up = b.what.class.base) {
                    try out.instance(&b.what.class.members);
                    left -= 1;
                    if (left == 0) break;
                }
            },
            .imported => |from| {
                for (from.exports.values(), from.exports.keys()) |e, name| try out.element(name, e);
                for (from.stars.items) |s| for (s.exports.values(), s.exports.keys()) |e, name| try out.element(name, e);
            },
            .name => {
                var i = w.names.items.len;
                while (i > 0) {
                    i -= 1;
                    const l = w.names.items[i];
                    try out.declared(program.nameOf(l.node), .{ .file = f, .node = l.node });
                }
                var up: ?*const Element = w.space;
                while (up) |e| : (up = e.parent) try out.members(e);
                for ([_][]const u8{ "~lib/builtins", "~lib/number" }) |path| if (x.p.files.get(path)) |b| {
                    for (b.element.members.values()) |e| if (e.decorators.contains(.global) or e.decorators.contains(.builtin)) try out.element(e.name, e);
                };
                var it = x.p.globals.iterator();
                while (it.next()) |g| try out.element(g.key_ptr.*, g.value_ptr.*);
                for (program.library_names) |name| try out.add(.{ .name = name, .kind = if (std.ascii.isUpper(name[0])) .class else .function });
                for (types) |name| try out.add(.{ .name = name, .kind = .type });
                for (keywords) |k| try out.add(.{ .name = k, .kind = .keyword });
            },
        }
        return out.list.items;
    }

    const types = [_][]const u8{ "i8", "u8", "i16", "u16", "i32", "u32", "i64", "u64", "isize", "usize", "f32", "f64", "bool", "boolean", "number", "string", "Math", "Mathf" };
    const keywords = [_][]const u8{ "abstract", "as", "break", "case", "class", "const", "constructor", "continue", "declare", "default", "do", "else", "enum", "export", "extends", "false", "for", "function", "get", "if", "implements", "import", "instanceof", "interface", "let", "namespace", "new", "null", "of", "override", "private", "protected", "public", "readonly", "return", "set", "static", "super", "switch", "this", "throw", "true", "type", "typeof", "void", "while" };

    const Items = struct {
        x: *Analysis,
        a: Allocator,
        list: std.ArrayList(Item) = .empty,
        seen: std.StringHashMapUnmanaged(void) = .empty,

        fn add(o: *Items, i: Item) Error!void {
            // What the library keeps to itself.
            if (i.name.len == 0 or std.mem.startsWith(u8, i.name, "__") or std.mem.endsWith(u8, i.name, placeholder)) return;
            if ((try o.seen.getOrPut(o.a, i.name)).found_existing) return;
            try o.list.append(o.a, i);
        }

        fn declared(o: *Items, name: []const u8, place: Place) Error!void {
            if (o.seen.contains(name)) return;
            const head = try o.x.header(place, null);
            const line = std.mem.trimEnd(u8, head[0 .. std.mem.indexOfScalar(u8, head, '\n') orelse head.len], "\r ");
            try o.add(.{ .name = name, .kind = try o.x.kindAt(place) orelse .variable, .detail = line });
        }

        fn element(o: *Items, name: []const u8, e: *const Element) Error!void {
            if (placeOf(e)) |place| return o.declared(name, place);
            try o.add(.{ .name = name, .kind = switch (e.what) {
                .global => .constant,
                .function => .function,
                .class => .class,
                .namespace, .file => .namespace,
                else => .type,
            } });
        }

        fn members(o: *Items, e: *const Element) Error!void {
            for (e.members.keys(), e.members.values()) |name, m| {
                if (name.len > 4 and name[3] == ':') continue;
                try o.element(name, m);
            }
            if (e.what == .file) for (e.file.stars.items) |s| if (s != e.file) for (s.exports.keys(), s.exports.values()) |name, m| try o.element(name, m);
        }

        fn membersOf(o: *Items, on: Target) Error!void {
            switch (on) {
                .class => |c| {
                    var k: ?*classes.Class = c;
                    while (k) |b| : (k = b.base) try o.instance(&b.self.members);
                },
                .element => |e| _ = try o.membersAt(e),
                .function => |f| try o.members(&f.self),
                .local, .property, .index => {},
            }
        }

        /// Those of its name: of a class, the static ones.
        fn membersAt(o: *Items, e: *const Element) Error![]const Item {
            var k: ?*const Element = e;
            var left: u32 = deepest;
            while (k) |b| : (k = if (b.what == .class) b.what.class.base else null) {
                try o.members(b);
                left -= 1;
                if (left == 0) break;
            }
            return o.list.items;
        }

        fn instance(o: *Items, of: *const program.Members) Error!void {
            for (of.keys(), of.values()) |name, m| {
                if (std.mem.eql(u8, name, "constructor") or (name.len > 4 and name[3] == ':')) continue;
                try o.element(name, m);
            }
        }
    };

    // Calls

    /// The call whose arguments `at` is among.
    pub fn call(x: *Analysis, f: *const File, at: u32) Error!?Call {
        const a = x.arena.allocator();
        const tree = &f.tree.?;
        var inner: Inner = .{ .tree = tree, .at = at };
        inner.visit(tree.root);
        const n = inner.found orelse return null;
        const callee: *const Node = if (n.data == .new) n.data.new.type[n.data.new.type.len - 1] else n.data.call.callee;
        const name = switch (callee.data) {
            .property_access => |q| q.property,
            .parenthesized => return null,
            else => callee,
        };
        var place: ?Place = null;
        for (try x.uses(f)) |u| if (u.node == name) {
            place = u.place;
        };
        if (callee.data == .super) if (x.study.refers.get(callee)) |on| if (elementOf(on)) |e| {
            place = placeOf(e);
        };
        const to = place orelse return null;
        const o = try x.owner(to.file, to.node orelse return null) orelse return null;
        const d: *const Node.Function, const code_place: Place = switch (o.node.data) {
            .function, .method => |*d| .{ d, to },
            .class => |*k| for (k.members) |m| {
                if (m.data == .method and m.data.method.name.data == .constructor) break .{ &m.data.method, .{ .file = to.file, .node = m.data.method.name } };
            } else return null,
            else => return null,
        };
        const code = try x.header(code_place, null);
        const shift = d.name.range.start;
        const at_name = std.mem.indexOf(u8, code, textOf(to.file, d.name.range.join(d.signature.range))) orelse return null;
        const params = d.signature.data.function_type.parameters;
        const ranges = try a.alloc(Range, params.len);
        for (params, ranges) |q, *r| r.* = .{
            .start = q.range.start - shift + @as(u32, @intCast(at_name)),
            .end = q.range.end - shift + @as(u32, @intCast(at_name)),
        };
        var active = inner.commas;
        if (params.len > 0 and active >= params.len and params[params.len - 1].data.parameter.kind == .rest) active = @intCast(params.len - 1);
        return .{ .code = code, .text = try x.comment(code_place), .parameters = ranges, .active = active };
    }

    const Inner = struct {
        tree: *const as.Tree,
        at: u32,
        found: ?*const Node = null,
        commas: u32 = 0,

        fn visit(o: *Inner, n: *const Node) void {
            if (n.range.end < o.at or n.range.start > o.at) return switch (n.data) {
                .file => n.eachChild(o, visit),
                else => {},
            };
            const after: ?u32 = switch (n.data) {
                .call => |k| if (k.type_arguments) |t| (if (t.len > 0) t[t.len - 1].range.end else k.callee.range.end) else k.callee.range.end,
                .new => |k| if (k.type_arguments) |t| (if (t.len > 0) t[t.len - 1].range.end else null) else k.type[k.type.len - 1].range.end,
                else => null,
            };
            if (after) |start| {
                var i = o.tree.firstFrom(start);
                while (i < o.tree.tokens.len and o.tree.tokens[i].kind != .@"(") i += 1;
                var depth: u32 = 0;
                var commas: u32 = 0;
                while (i < o.tree.tokens.len) : (i += 1) {
                    const t = o.tree.tokens[i];
                    if (t.start >= o.at) break;
                    switch (t.kind) {
                        .@"(", .@"[", .@"{" => depth += 1,
                        .@")", .@"]", .@"}" => {
                            depth -|= 1;
                            if (depth == 0) break;
                        },
                        .@"," => if (depth == 1) {
                            commas += 1;
                        },
                        else => {},
                    }
                }
                if (depth > 0) {
                    o.found = n;
                    o.commas = commas;
                }
            }
            n.eachChild(o, visit);
        }
    };
};

fn textOf(f: *const File, r: Range) []const u8 {
    const source = if (f.tree) |t| t.source else return "";
    const end = @min(r.end, source.len);
    return source[@min(r.start, end)..end];
}

/// Goes through a file as names go in and out of sight.
const Walk = struct {
    x: *Analysis,
    a: Allocator,
    file: *const File,
    uses: std.ArrayList(Use) = .empty,
    /// The locals and types of functions in sight, the last first.
    names: std.ArrayList(Local) = .empty,
    /// How many functions and blocks this is in.
    depth: u32 = 0,
    /// The file, namespace or enum this is in.
    space: *const Element,
    class: ?*Element = null,
    /// Where to stop, everything left as it is there.
    stop: ?u32 = null,
    found: ?Found = null,
    failed: bool = false,

    const Local = struct { node: *const Node, type: bool = false, of: ?*const Node = null };
    const Found = union(enum) {
        name,
        declaration,
        /// `x.y`
        member: *const Node,
        /// In the braces of an import from this file.
        imported: *const File,
    };

    fn use(w: *Walk, u: Use, as_: Found) void {
        // `T[]` has the name `Array` without its being there.
        if (u.node.data == .identifier and !std.mem.eql(u8, textOf(w.file, u.node.range), u.node.data.identifier.text)) return;
        if (w.stop) |at| {
            if (w.found == null and u.node.range.start <= at and at <= u.node.range.end) w.found = as_;
            return;
        }
        w.uses.append(w.a, u) catch {
            w.failed = true;
        };
    }

    fn declare(w: *Walk, name: *const Node) void {
        const e = w.x.study.elements.get(name);
        const place: Place = if (e) |k| Analysis.placeOf(k) orelse .{ .file = w.file, .node = name } else .{ .file = w.file, .node = name };
        w.use(.{ .node = name, .place = place, .element = e, .declares = true }, .declaration);
    }

    fn push(w: *Walk, l: Local) void {
        if (w.found != null) return;
        w.names.append(w.a, l) catch {
            w.failed = true;
        };
    }

    fn pop(w: *Walk, to: usize) void {
        if (w.found == null) w.names.shrinkRetainingCapacity(to);
    }

    fn local(w: *Walk, name: []const u8, type_: bool) ?*const Node {
        var i = w.names.items.len;
        while (i > 0) {
            i -= 1;
            const l = w.names.items[i];
            if (l.type == type_ and std.mem.eql(u8, program.nameOf(l.node), name)) return l.node;
        }
        return null;
    }

    fn resolved(w: *Walk, n: *const Node) ?*Element {
        if (w.x.study.refers.get(n)) |on| return Analysis.elementOf(on);
        return null;
    }

    fn usedElement(w: *Walk, n: *const Node, e: ?*Element, as_: Found) void {
        w.use(.{ .node = n, .place = if (e) |k| Analysis.placeOf(k) else null, .element = e }, as_);
    }

    /// The first of a name's parts.
    fn named(w: *Walk, n: *const Node, type_: bool) void {
        const text = n.data.identifier.text;
        if (w.local(text, type_)) |l| return w.use(.{ .node = n, .place = .{ .file = w.file, .node = l } }, .name);
        w.usedElement(n, w.resolved(n) orelse w.space.lookup(text) orelse w.x.p.globals.get(text), .name);
    }

    fn typeName(w: *Walk, parts: []const *Node) void {
        for (parts, 0..) |n, i| {
            if (n.data != .identifier) continue;
            if (i == 0) w.named(n, true) else w.usedElement(n, w.resolved(n), .declaration);
        }
    }

    /// What has the members of `x`, or the class it is an object of.
    const Written = struct { element: *Element, instance: bool };

    /// That of `x`, by what is written alone.
    fn writtenOf(w: *Walk, x: *const Node) ?Written {
        switch (x.data) {
            .this => return if (w.class) |k| .{ .element = k, .instance = true } else null,
            .parenthesized => |q| return w.writtenOf(q.expression),
            .identifier => |i| {
                const l = w.local(i.text, false) orelse {
                    const e = w.space.lookup(i.text) orelse return null;
                    return switch (e.what) {
                        .namespace, .@"enum", .class, .file => .{ .element = e, .instance = false },
                        else => null,
                    };
                };
                const o = (w.x.owner(w.file, l) catch null) orelse return null;
                const t: *const Node = switch (o.node.data) {
                    .parameter => |q| q.type,
                    .variable => |v| v.type orelse return if (v.initializer) |n| (if (n.data == .new) w.objectOf(n.data.new.type) else null) else null,
                    else => return null,
                };
                return if (t.data == .named_type) w.objectOf(t.data.named_type.name) else null;
            },
            else => return null,
        }
    }

    fn objectOf(w: *Walk, parts: []const *Node) ?Written {
        if (parts.len != 1 or parts[0].data != .identifier) return null;
        const e = w.space.lookup(parts[0].data.identifier.text) orelse w.x.p.globals.get(parts[0].data.identifier.text) orelse return null;
        return if (e.what == .class) .{ .element = e, .instance = true } else null;
    }

    fn memberOf(of: Written, name: []const u8) ?*Element {
        if (of.element.what != .class) return of.element.member(name);
        var k: ?*Element = of.element;
        var left: u32 = deepest;
        while (k) |b| : (k = b.what.class.base) {
            if (if (of.instance) b.what.class.members.get(name) else b.member(name)) |m| return m;
            left -= 1;
            if (left == 0) break;
        }
        return null;
    }

    fn all(w: *Walk, nodes: []const *Node) void {
        for (nodes) |n| w.walk(n);
    }

    fn maybe(w: *Walk, n: ?*Node) void {
        if (n) |x| w.walk(x);
    }

    fn typeParameters(w: *Walk, nodes: ?[]const *Node) void {
        for (nodes orelse return) |n| {
            const t = n.data.type_parameter;
            w.push(.{ .node = t.name, .type = true });
            w.declare(t.name);
            w.maybe(t.extends);
            w.maybe(t.default);
        }
    }

    fn function(w: *Walk, d: *const Node.Function) void {
        const mark = w.names.items.len;
        w.depth += 1;
        defer {
            w.depth -= 1;
            w.pop(mark);
        }
        w.typeParameters(d.type_parameters);
        const s = d.signature.data.function_type;
        w.maybe(s.this);
        for (s.parameters) |n| {
            const q = n.data.parameter;
            w.declare(q.name);
            w.walk(q.type);
            w.maybe(q.initializer);
            w.push(.{ .node = q.name });
        }
        w.walk(s.returns);
        w.maybe(d.body);
    }

    fn scoped(w: *Walk, n: *const Node) void {
        const mark = w.names.items.len;
        w.depth += 1;
        n.eachChild(w, walk);
        w.depth -= 1;
        w.pop(mark);
    }

    fn walk(w: *Walk, n: *const Node) void {
        if (w.found != null) return;
        switch (n.data) {
            .identifier => w.named(n, false),
            .this, .super => w.usedElement(n, w.resolved(n) orelse if (n.data == .this) w.class else null, .declaration),
            .named_type => |t| {
                w.typeName(t.name);
                w.all(t.arguments);
            },
            .new => |t| {
                w.typeName(t.type);
                w.all(t.type_arguments orelse &.{});
                w.all(t.arguments);
            },
            .property_access => |q| {
                w.walk(q.expression);
                const e = w.resolved(q.property) orelse if (w.writtenOf(q.expression)) |k| memberOf(k, program.nameOf(q.property)) else null;
                w.use(.{ .node = q.property, .place = if (e) |k| Analysis.placeOf(k) else null, .element = e, .whole = n }, .{ .member = n });
            },
            .object => |o| {
                const k = if (w.x.notes.get(n)) |t| t.type.class() else null;
                for (o.names) |name| w.usedElement(name, if (k) |c| c.self.members.get(program.nameOf(name)) else null, .declaration);
                w.all(o.values);
            },
            .function => |*d| {
                w.declare(d.name);
                if (w.depth > 0) w.push(.{ .node = d.name });
                w.function(d);
            },
            .method => |*d| {
                w.declare(d.name);
                w.function(d);
            },
            .function_type => |t| {
                w.maybe(t.this);
                for (t.parameters) |q| {
                    w.declare(q.data.parameter.name);
                    w.walk(q.data.parameter.type);
                }
                w.walk(t.returns);
            },
            .field => |d| {
                w.declare(d.name);
                w.maybe(d.type);
                w.maybe(d.initializer);
            },
            .class, .interface => |d| {
                w.declare(d.name);
                const mark = w.names.items.len;
                const outer = w.class;
                w.class = w.x.study.elements.get(d.name);
                w.typeParameters(d.type_parameters);
                w.maybe(d.extends);
                w.all(d.implements orelse &.{});
                w.all(d.members);
                if (w.found == null) w.class = outer;
                w.pop(mark);
            },
            .@"enum" => |d| {
                w.declare(d.name);
                const outer = w.space;
                if (w.x.study.elements.get(d.name)) |e| w.space = e;
                for (d.values) |v| {
                    w.declare(v.data.enum_value.name);
                    w.maybe(v.data.enum_value.value);
                }
                if (w.found == null) w.space = outer;
            },
            .namespace => |d| {
                w.declare(d.name);
                const outer = w.space;
                // One of several parts goes by the first.
                if (w.space.lookup(program.nameOf(d.name))) |e| w.space = e;
                w.all(d.members);
                if (w.found == null) w.space = outer;
            },
            .type => |d| {
                w.declare(d.name);
                if (w.depth > 0) w.push(.{ .node = d.name, .type = true });
                const mark = w.names.items.len;
                w.typeParameters(d.type_parameters);
                w.walk(d.type);
                w.pop(mark);
            },
            .variable => |d| {
                w.declare(d.name);
                w.maybe(d.type);
                w.maybe(d.initializer);
                if (w.depth > 0) w.push(.{ .node = d.name });
            },
            .block, .@"for", .for_of, .@"switch" => w.scoped(n),
            .@"try" => |t| {
                const mark = w.names.items.len;
                w.depth += 1;
                w.all(t.body);
                w.pop(mark);
                if (t.variable) |v| {
                    w.declare(v);
                    w.push(.{ .node = v });
                }
                w.all(t.catches orelse &.{});
                w.pop(mark);
                w.all(t.finally orelse &.{});
                w.pop(mark);
                w.depth -= 1;
            },
            .import => |d| {
                const from = w.fileOf(n);
                for (d.members orelse &.{}) |m| {
                    const q = m.data.import_member;
                    const e = w.space.member(program.nameOf(q.renamed orelse q.name));
                    w.usedElement(q.name, e, if (from) |f| .{ .imported = f } else .declaration);
                    if (q.renamed) |r| w.usedElement(r, e, .declaration);
                }
                if (d.namespace) |s| w.declare(s);
                w.path(d.path, from);
            },
            .@"export" => |d| {
                const from = if (d.path != null) w.fileOf(n) else null;
                for (d.members orelse &.{}) |m| {
                    const q = m.data.export_member;
                    const name = program.nameOf(q.name);
                    const e = if (from) |f| f.exports.get(name) else if (d.path == null) w.space.member(name) else null;
                    w.usedElement(q.name, e, if (from) |f| .{ .imported = f } else .name);
                    if (q.renamed) |r| w.usedElement(r, e, .declaration);
                }
                if (d.path) |s| w.path(s, from);
            },
            .export_import, .@"break", .@"continue", .decorator, .module, .invalid => {},
            else => n.eachChild(w, walk),
        }
    }

    fn fileOf(w: *Walk, n: *const Node) ?*const File {
        const path_ = w.x.p.pathOf(w.file, n) catch {
            w.failed = true;
            return null;
        };
        const f = w.x.p.found(path_) catch {
            w.failed = true;
            return null;
        } orelse return null;
        return if (f.tree == null) null else f;
    }

    fn path(w: *Walk, n: *const Node, to: ?*const File) void {
        w.use(.{ .node = n, .place = if (to) |f| .{ .file = f, .node = null } else null }, .declaration);
    }
};

/// So many classes at most are above one another: one may, by mistake,
/// extend itself.
const deepest = 100;

// Text that is being written

const placeholder = "__here";

pub const Mended = union(enum) {
    /// In a comment, a text or a number.
    no_name,
    /// More is wrong around it.
    broken,
    text: []const u8,
};

/// `source` with a name at `at` where one may be only begun, and what is
/// open there closed, so that the parser makes something of the statement.
/// All before `at` stays where it is.
pub fn mended(gpa: Allocator, a: Allocator, source: []const u8, at: u32) Error!Mended {
    const before = source[0..at];
    const after = source[at..];
    var tree = try as.parse(gpa, source, .{});
    defer tree.deinit();
    // Not in a text or number, nor in a comment.
    const next = tree.firstFrom(at);
    if (next > 0) {
        const t = tree.tokens[next - 1];
        switch (t.kind) {
            .string, .regexp, .template, .template_piece => if (at < t.end or (t.end - t.start < 2)) return .no_name,
            .integer, .float => if (at <= t.end) return .no_name,
            else => {},
        }
    }
    var trivia = tree.triviaBefore(next);
    while (trivia.next()) |t| switch (t.kind) {
        .line_comment, .triple_comment, .shebang => if (t.start < at and at <= t.end) return .no_name,
        .block_comment => if (t.start < at and at < t.end) return .no_name,
        else => {},
    };
    // What is open.
    var open: std.ArrayList(as.Kind) = .empty;
    var braces: usize = 0;
    for (tree.tokens, 0..) |t, i| {
        switch (t.kind) {
            .@"(", .@"[", .@"{" => |k| {
                if (i < next) try open.append(a, k);
                if (k == .@"{") braces += 1;
            },
            .@")", .@"]" => if (i < next and open.items.len > 0 and open.getLast() != .@"{") {
                _ = open.pop();
            },
            .@"}" => {
                braces -|= 1;
                if (i < next) while (open.pop()) |k| if (k == .@"{") break;
            },
            else => {},
        }
    }
    var close: std.ArrayList(u8) = .empty;
    var i = open.items.len;
    while (i > 0 and open.items[i - 1] != .@"{") {
        i -= 1;
        try close.append(a, if (open.items[i] == .@"(") ')' else ']');
    }
    const end = try a.alloc(u8, braces);
    @memset(end, '}');
    for ([_][]const []const u8{
        &.{},
        &.{";"},
        &.{ close.items, ";" },
        &.{ close.items, " {}" },
        &.{ ";", close.items, ";" },
        &.{ "(", ")", close.items, ";" },
        &.{ ": i32", close.items, " {}" },
        &.{ " }", ";" },
        &.{ " } from \"\"", ";" },
    }) |put| for ([_][]const u8{ "", end }) |last| {
        const text = try std.mem.concat(a, u8, &.{ before, placeholder, try std.mem.concat(a, u8, put), after, "\n", last });
        var tried = try as.parse(gpa, text, .{});
        defer tried.deinit();
        var seen: Seen = .{ .at = at };
        seen.visit(tried.root);
        if (seen.found) return .{ .text = text };
        if (last.len == 0 and braces == 0) break;
    };
    return .broken;
}

const Seen = struct {
    at: u32,
    found: bool = false,

    fn visit(s: *Seen, n: *const Node) void {
        if (n.data == .identifier and n.range.start <= s.at and s.at < n.range.end and
            std.mem.indexOf(u8, n.data.identifier.text, placeholder) != null) s.found = true;
        n.eachChild(s, visit);
    }
};
