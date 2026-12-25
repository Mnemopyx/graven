//! `castle lsp`: a language server for AssemblyScript, over standard input
//! and output, for any editor that speaks the Language Server Protocol
//! (3.17). What it says of a source is Castle's (`lib/castle/analysis.zig`).
//!
//! Each open file is taken as a program of its own, with those it imports,
//! as they are in the editor where they are open there. Files that only
//! import it are not known.

const std = @import("std");
const Allocator = std.mem.Allocator;
const castle = @import("graven_castle");
const platform = @import("graven_platform");
const analysis = castle.analysis;
const Analysis = analysis.Analysis;
const Value = std.json.Value;

pub const help =
    \\  castle lsp        a language server on standard input and output, for editors
    \\
    \\
;

const Position = struct { line: u32, character: u32 };
const Range = struct { start: Position, end: Position };
const Location = struct { uri: []const u8, range: Range };

/// How a file's bytes are counted by editors.
const Lines = struct {
    text: []const u8,
    /// Where each line begins.
    starts: []const u32,
    /// Else in the 16-bit units of UTF-16, as the protocol has it.
    bytes: bool,

    fn of(a: Allocator, text: []const u8, bytes: bool) !Lines {
        var starts: std.ArrayList(u32) = .empty;
        try starts.append(a, 0);
        for (text, 0..) |b, i| if (b == '\n') try starts.append(a, @intCast(i + 1));
        return .{ .text = text, .starts = starts.items, .bytes = bytes };
    }

    fn position(l: Lines, wanted: u32) Position {
        const place: u32 = @min(wanted, @as(u32, @intCast(l.text.len)));
        const line = std.sort.upperBound(u32, l.starts, place, struct {
            fn order(x: u32, start: u32) std.math.Order {
                return std.math.order(x, start);
            }
        }.order) - 1;
        const before = l.text[l.starts[line]..place];
        var n: u32 = 0;
        if (l.bytes) n = @intCast(before.len) else for (before) |b| n += units(b);
        return .{ .line = @intCast(line), .character = n };
    }

    fn at(l: Lines, p: Position) u32 {
        if (p.line >= l.starts.len) return @intCast(l.text.len);
        var i = l.starts[p.line];
        var left = p.character;
        while (left > 0 and i < l.text.len and l.text[i] != '\n' and l.text[i] != '\r') {
            const size: u32 = std.unicode.utf8ByteSequenceLength(l.text[i]) catch 1;
            left -|= if (l.bytes) size else units(l.text[i]);
            i = @min(i + size, @as(u32, @intCast(l.text.len)));
        }
        return i;
    }

    /// Of the character that begins with this byte.
    fn units(b: u8) u32 {
        return if (b & 0xc0 == 0x80) 0 else if (b >= 0xf0) 2 else 1;
    }

    fn range(l: Lines, r: anytype) Range {
        return .{ .start = l.position(r.start), .end = l.position(r.end) };
    }
};

/// A text and what is known of it.
const Known = struct {
    text: []const u8,
    x: *Analysis,

    fn deinit(k: Known, gpa: Allocator) void {
        k.x.deinit();
        gpa.free(k.text);
    }
};

const Doc = struct {
    uri: []const u8,
    /// Absolute; null for one that is no file yet.
    path: ?[]const u8,
    text: []const u8,
    version: i64,
    /// Of the text as it is.
    now: ?Known = null,
    /// Of the last text whose syntax was right, where that is another.
    good: ?Known = null,
    /// Other files whose problems were shown because of this one.
    told: std.ArrayList([]const u8) = .empty,

    fn forget(d: *Doc, gpa: Allocator) void {
        const k = d.now orelse return;
        d.now = null;
        if (k.x.study.read > 0) return k.deinit(gpa);
        if (d.good) |g| g.deinit(gpa);
        d.good = k;
    }
};

/// What a file is asked about while its syntax is wrong: the text as it last
/// was right, and what is between the two.
const Look = struct {
    x: *Analysis,
    same_before: u32 = 0,
    old_end: u32 = 0,
    new_end: u32 = 0,

    /// From the text as it is; null in what changed.
    fn into(l: Look, at: u32) ?u32 {
        if (at <= l.same_before) return at;
        if (at < l.new_end) return null;
        return at - l.new_end + l.old_end;
    }
    fn back(l: Look, at: u32) u32 {
        if (at <= l.same_before) return at;
        return if (at >= l.old_end) at - l.old_end + l.new_end else l.same_before;
    }
};

pub const Server = struct {
    gpa: Allocator,
    io: std.Io,
    out: *std.Io.Writer,
    docs: std.StringArrayHashMapUnmanaged(*Doc) = .empty,
    shelf: analysis.Shelf = .{},
    bytes: bool = false,
    stopping: bool = false,

    pub fn deinit(s: *Server) void {
        for (s.docs.values()) |d| s.drop(d);
        s.docs.deinit(s.gpa);
        s.shelf.deinit(s.gpa);
    }

    fn drop(s: *Server, d: *Doc) void {
        const gpa = s.gpa;
        if (d.now) |k| k.deinit(gpa);
        if (d.good) |k| k.deinit(gpa);
        for (d.told.items) |u| gpa.free(u);
        d.told.deinit(gpa);
        gpa.free(d.text);
        if (d.path) |p| gpa.free(p);
        gpa.free(d.uri);
        gpa.destroy(d);
    }

    // Messages

    const Method = enum {
        initialize,
        shutdown,
        exit,
        @"textDocument/didOpen",
        @"textDocument/didChange",
        @"textDocument/didClose",
        @"textDocument/hover",
        @"textDocument/definition",
        @"textDocument/references",
        @"textDocument/documentHighlight",
        @"textDocument/documentSymbol",
        @"textDocument/completion",
        @"textDocument/signatureHelp",
    };

    /// Does what one message says; false: it was the last.
    pub fn message(s: *Server, a: Allocator, text: []const u8) !bool {
        const m = std.json.parseFromSliceLeaky(Value, a, text, .{}) catch |e| switch (e) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                try s.refuse(a, .null, -32700, "not JSON");
                return true;
            },
        };
        const id = get(m, "id");
        // An answer to something: nothing is asked of editors.
        const name = string(get(m, "method")) orelse return true;
        const method = std.meta.stringToEnum(Method, name) orelse {
            if (id) |i| try s.refuse(a, i, -32601, "not a method of this server");
            return true;
        };
        const params = get(m, "params") orelse .null;
        switch (method) {
            .exit => return false,
            .@"textDocument/didOpen" => try s.opened(a, params),
            .@"textDocument/didChange" => try s.changed(params),
            .@"textDocument/didClose" => try s.closed(a, params),
            else => {
                const i = id orelse return true;
                if (s.stopping) {
                    try s.refuse(a, i, -32600, "shutting down");
                    return true;
                }
                switch (method) {
                    .initialize => try s.answer(a, i, s.initialize(params)),
                    .shutdown => {
                        s.stopping = true;
                        try s.answer(a, i, null);
                    },
                    .@"textDocument/hover" => try s.answer(a, i, try s.hover(a, params)),
                    .@"textDocument/definition" => try s.answer(a, i, try s.definition(a, params)),
                    .@"textDocument/references" => try s.answer(a, i, try s.references(a, params)),
                    .@"textDocument/documentHighlight" => try s.answer(a, i, try s.highlight(a, params)),
                    .@"textDocument/documentSymbol" => try s.answer(a, i, try s.symbols(a, params)),
                    .@"textDocument/completion" => try s.answer(a, i, try s.completion(a, params)),
                    .@"textDocument/signatureHelp" => try s.answer(a, i, try s.signature(a, params)),
                    else => unreachable,
                }
            },
        }
        return true;
    }

    fn send(s: *Server, a: Allocator, body: anytype) !void {
        const text = try std.json.Stringify.valueAlloc(a, body, .{ .emit_null_optional_fields = false });
        try s.out.print("Content-Length: {d}\r\n\r\n{s}", .{ text.len, text });
    }

    fn answer(s: *Server, a: Allocator, id: Value, result: anytype) !void {
        // A result that is null is said.
        const what = try std.json.Stringify.valueAlloc(a, result, .{ .emit_null_optional_fields = false });
        const to = try std.json.Stringify.valueAlloc(a, id, .{});
        const body = try std.fmt.allocPrint(a, "{{\"jsonrpc\":\"2.0\",\"id\":{s},\"result\":{s}}}", .{ to, what });
        try s.out.print("Content-Length: {d}\r\n\r\n{s}", .{ body.len, body });
    }

    fn refuse(s: *Server, a: Allocator, id: Value, code: i32, why: []const u8) !void {
        try s.send(a, .{ .jsonrpc = "2.0", .id = id, .@"error" = .{ .code = code, .message = why } });
    }

    fn initialize(s: *Server, params: Value) Initialized {
        const general = get(get(params, "capabilities") orelse .null, "general") orelse .null;
        if (get(general, "positionEncodings")) |all| if (all == .array) for (all.array.items) |e| {
            if (std.mem.eql(u8, string(e) orelse "", "utf-8")) s.bytes = true;
        };
        return .{ .capabilities = .{ .positionEncoding = if (s.bytes) "utf-8" else "utf-16" } };
    }

    const Initialized = struct {
        capabilities: struct {
            positionEncoding: []const u8,
            /// 1: all of a text each time it changes.
            textDocumentSync: struct { openClose: bool = true, change: u8 = 1 } = .{},
            hoverProvider: bool = true,
            definitionProvider: bool = true,
            referencesProvider: bool = true,
            documentHighlightProvider: bool = true,
            documentSymbolProvider: bool = true,
            completionProvider: struct { triggerCharacters: []const []const u8 = &.{"."} } = .{},
            signatureHelpProvider: struct { triggerCharacters: []const []const u8 = &.{ "(", "," } } = .{},
        },
        serverInfo: struct { name: []const u8 = "castle" } = .{},
    };

    // Files

    fn opened(s: *Server, a: Allocator, params: Value) !void {
        const t = get(params, "textDocument") orelse return;
        const uri = string(get(t, "uri")) orelse return;
        const text = string(get(t, "text")) orelse return;
        if (s.docs.get(uri) != null) return s.replaced(uri, text, integer(get(t, "version")));
        const path = try pathOf(a, uri);
        const gpa = s.gpa;
        const d = try gpa.create(Doc);
        errdefer gpa.destroy(d);
        const own = try gpa.dupe(u8, uri);
        errdefer gpa.free(own);
        const copy = try gpa.dupe(u8, text);
        errdefer gpa.free(copy);
        const own_path = if (path) |p| try gpa.dupe(u8, p) else null;
        errdefer if (own_path) |p| gpa.free(p);
        d.* = .{ .uri = own, .path = own_path, .text = copy, .version = integer(get(t, "version")) };
        try s.docs.put(gpa, own, d);
        s.outdated();
    }

    fn changed(s: *Server, params: Value) !void {
        const t = get(params, "textDocument") orelse return;
        const uri = string(get(t, "uri")) orelse return;
        const all = get(params, "contentChanges") orelse return;
        if (all != .array or all.array.items.len == 0) return;
        const text = string(get(all.array.items[all.array.items.len - 1], "text")) orelse return;
        try s.replaced(uri, text, integer(get(t, "version")));
    }

    fn replaced(s: *Server, uri: []const u8, text: []const u8, version: i64) !void {
        const d = s.docs.get(uri) orelse return;
        const copy = try s.gpa.dupe(u8, text);
        s.gpa.free(d.text);
        d.text = copy;
        d.version = version;
        d.forget(s.gpa);
        s.outdated();
    }

    /// Others may import the file that changed.
    fn outdated(s: *Server) void {
        for (s.docs.values()) |d| if (d.now) |k| {
            var more = false;
            for (k.x.p.files.values()) |f| more = more or (!f.library and f != k.x.file);
            // One that was not there may be now.
            if (more or k.x.study.read > 0) d.forget(s.gpa);
        };
    }

    fn closed(s: *Server, a: Allocator, params: Value) !void {
        const uri = string(get(get(params, "textDocument") orelse return, "uri")) orelse return;
        const d = (s.docs.fetchOrderedRemove(uri) orelse return).value;
        try s.publish(a, d.uri, null, &.{});
        for (d.told.items) |u| if (s.docs.get(u) == null) try s.publish(a, u, null, &.{});
        s.drop(d);
        s.outdated();
    }

    /// The files of a program, from the folder of its first.
    const Files = struct {
        s: *Server,
        folder: ?[]const u8,

        fn read(context: ?*anyopaque, a: Allocator, name: []const u8) Allocator.Error!?[]const u8 {
            const f: *Files = @ptrCast(@alignCast(context.?));
            const path = try std.fs.path.resolve(a, &.{ f.folder orelse return null, name });
            for (f.s.docs.values()) |d| if (d.path) |p| if (std.mem.eql(u8, p, path)) return try a.dupe(u8, d.text);
            return std.Io.Dir.cwd().readFileAlloc(f.s.io, path, a, .unlimited) catch |e| switch (e) {
                error.OutOfMemory => error.OutOfMemory,
                else => null,
            };
        }
    };

    fn analysed(s: *Server, path: ?[]const u8, text: []const u8) !Known {
        const copy = try s.gpa.dupe(u8, text);
        errdefer s.gpa.free(copy);
        var files: Files = .{ .s = s, .folder = if (path) |p| std.fs.path.dirname(p) else null };
        const x = try Analysis.make(s.gpa, copy, .{
            .name = if (path) |p| std.fs.path.basename(p) else "main",
            .reader = .{ .context = &files, .read = Files.read },
            .shelf = &s.shelf,
        });
        // It reads no more.
        x.p.reader = null;
        return .{ .text = copy, .x = x };
    }

    /// The library's files are shown, but asc's own rules are for them.
    fn isLibrary(a: Allocator, d: *const Doc) !bool {
        const path = d.path orelse return false;
        const folder = libraryFolder(a) catch return false;
        return std.mem.startsWith(u8, path, folder);
    }

    fn known(s: *Server, d: *Doc) !*Analysis {
        if (d.now == null) d.now = try s.analysed(d.path, d.text);
        return d.now.?.x;
    }

    /// Tells the problems of all texts that changed.
    pub fn tell(s: *Server, a: Allocator) !void {
        for (s.docs.values()) |d| {
            if (d.now != null or try isLibrary(a, d)) continue;
            const x = try s.known(d);
            var others: std.StringArrayHashMapUnmanaged(std.ArrayList(Diagnostic)) = .empty;
            for (try x.files(a)) |f| {
                const uri = if (f == x.file) d.uri else try s.uriOf(a, d, f);
                if (f != x.file and s.docs.get(uri) != null) continue;
                try others.put(a, uri, .empty);
                const lines: Lines = try .of(a, f.tree.?.source, s.bytes);
                for (x.problems(), 0..) |p, i| if (std.mem.eql(u8, p.file, f.name)) {
                    const mistake = x.severity(i) == .mistake;
                    try others.getPtr(uri).?.append(a, .{
                        .range = lines.range(p.at),
                        .severity = if (mistake) 1 else 2,
                        .code = @backingInt(p.at.code),
                        .message = try std.fmt.allocPrint(a, "{f}{s}", .{ p, if (mistake) "" else "\nNothing uses this code, so compiling does not tell." }),
                    });
                };
            }
            for (d.told.items) |u| {
                if (others.get(u) == null and s.docs.get(u) == null) try s.publish(a, u, null, &.{});
                s.gpa.free(u);
            }
            d.told.clearRetainingCapacity();
            for (others.keys(), others.values()) |uri, all| {
                const own = std.mem.eql(u8, uri, d.uri);
                if (!own and all.items.len == 0) continue;
                try s.publish(a, uri, if (own) d.version else null, all.items);
                if (!own) {
                    const copy = try s.gpa.dupe(u8, uri);
                    errdefer s.gpa.free(copy);
                    try d.told.append(s.gpa, copy);
                }
            }
        }
    }

    const Diagnostic = struct { range: Range, severity: u8, code: u16, source: []const u8 = "castle", message: []const u8 };

    fn publish(s: *Server, a: Allocator, uri: []const u8, version: ?i64, all: []const Diagnostic) !void {
        try s.send(a, .{ .jsonrpc = "2.0", .method = "textDocument/publishDiagnostics", .params = .{ .uri = uri, .version = version, .diagnostics = all } });
    }

    // Questions

    const Asked = struct { d: *Doc, lines: Lines, at: u32 };

    fn asked(s: *Server, a: Allocator, params: Value) !?Asked {
        const uri = string(get(get(params, "textDocument") orelse return null, "uri")) orelse return null;
        const d = s.docs.get(uri) orelse return null;
        if (try isLibrary(a, d)) return null;
        const p = get(params, "position") orelse .null;
        const lines: Lines = try .of(a, d.text, s.bytes);
        return .{ .d = d, .lines = lines, .at = lines.at(.{ .line = natural(get(p, "line")), .character = natural(get(p, "character")) }) };
    }

    fn look(s: *Server, d: *Doc) !Look {
        const x = try s.known(d);
        const g = d.good orelse return .{ .x = x, .same_before = @intCast(d.text.len) };
        if (x.study.read == 0) return .{ .x = x, .same_before = @intCast(d.text.len) };
        const most = @min(d.text.len, g.text.len);
        const before = std.mem.indexOfDiff(u8, d.text[0..most], g.text[0..most]) orelse most;
        var after: usize = 0;
        while (after < most - before and d.text[d.text.len - 1 - after] == g.text[g.text.len - 1 - after]) after += 1;
        return .{ .x = g.x, .same_before = @intCast(before), .old_end = @intCast(g.text.len - after), .new_end = @intCast(d.text.len - after) };
    }

    fn hover(s: *Server, a: Allocator, params: Value) !?struct { contents: Markup, range: Range } {
        const q = try s.asked(a, params) orelse return null;
        const l = try s.look(q.d);
        const h = try l.x.hover(l.x.file, l.into(q.at) orelse return null) orelse return null;
        return .{
            .contents = .{ .value = try std.fmt.allocPrint(a, "```typescript\n{s}\n```{s}{s}", .{ h.code, if (h.text.len > 0) "\n\n" else "", h.text }) },
            .range = q.lines.range(.{ .start = l.back(h.range.start), .end = l.back(h.range.end) }),
        };
    }

    const Markup = struct { kind: []const u8 = "markdown", value: []const u8 };

    fn definition(s: *Server, a: Allocator, params: Value) !?Location {
        const q = try s.asked(a, params) orelse return null;
        const l = try s.look(q.d);
        const u = try l.x.useAt(l.x.file, l.into(q.at) orelse return null) orelse return null;
        const place = u.place orelse return null;
        const r = place.range();
        if (place.file == l.x.file) return .{ .uri = q.d.uri, .range = q.lines.range(.{ .start = l.back(r.start), .end = l.back(r.end) }) };
        const lines: Lines = try .of(a, place.file.tree.?.source, s.bytes);
        return .{ .uri = try s.uriOf(a, q.d, place.file), .range = lines.range(r) };
    }

    const File = @TypeOf(@as(analysis.Place, undefined).file);

    fn uriOf(s: *Server, a: Allocator, d: *const Doc, f: File) ![]const u8 {
        if (f == d.now.?.x.file or (d.good != null and f == d.good.?.x.file)) return d.uri;
        if (f.library) return toUri(a, try s.libraryFile(a, f));
        const path = try std.fs.path.resolve(a, &.{ std.fs.path.dirname(d.path.?).?, f.name });
        for (s.docs.values()) |o| if (o.path) |p| if (std.mem.eql(u8, p, path)) return o.uri;
        return toUri(a, path);
    }

    /// asc's library is in Castle; a file of it is written out to be shown.
    fn libraryFile(s: *Server, a: Allocator, f: File) ![]const u8 {
        const path = try std.fs.path.resolve(a, &.{ try libraryFolder(a), f.name["~lib/".len..] });
        const dir = std.Io.Dir.cwd();
        const text = f.tree.?.source;
        const there = dir.readFileAlloc(s.io, path, a, .unlimited) catch "";
        if (!std.mem.eql(u8, there, text)) {
            try dir.createDirPath(s.io, std.fs.path.dirname(path).?);
            try dir.writeFile(s.io, .{ .sub_path = path, .data = text });
        }
        return path;
    }

    fn libraryFolder(a: Allocator) ![]const u8 {
        return platform.appFile(a, .cache, "castle-lib");
    }

    fn references(s: *Server, a: Allocator, params: Value) !?[]const Location {
        const q = try s.asked(a, params) orelse return null;
        const x = try s.known(q.d);
        const u = try x.useAt(x.file, q.at) orelse return null;
        const place = u.place orelse return null;
        const declared = try s.uriOf(a, q.d, place.file);
        const with = if (get(get(params, "context") orelse .null, "includeDeclaration")) |v| v != .bool or v.bool else true;
        var out: std.ArrayList(Location) = .empty;
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        // The same, as each of the programs that are open has it.
        for (s.docs.values()) |d| {
            if (try isLibrary(a, d)) continue;
            const y = try s.known(d);
            for (try y.files(a)) |f| {
                const uri = try s.uriOf(a, d, f);
                if (seen.contains(uri)) continue;
                const lines: Lines = try .of(a, f.tree.?.source, s.bytes);
                const before = out.items.len;
                for (try y.uses(f)) |v| {
                    const to = v.place orelse continue;
                    if (to.range().start != place.range().start or (to.node == null) != (place.node == null)) continue;
                    if (v.declares and !with) continue;
                    if (!std.mem.eql(u8, try s.uriOf(a, d, to.file), declared)) continue;
                    try out.append(a, .{ .uri = uri, .range = lines.range(v.node.range) });
                }
                if (out.items.len > before) try seen.put(a, uri, {});
            }
        }
        return out.items;
    }

    const Highlight = struct { range: Range };

    fn highlight(s: *Server, a: Allocator, params: Value) !?[]const Highlight {
        const q = try s.asked(a, params) orelse return null;
        const x = try s.known(q.d);
        const u = try x.useAt(x.file, q.at) orelse return null;
        const place = u.place orelse return null;
        var all: std.ArrayList(analysis.Use) = .empty;
        try x.usesOf(a, x.file, place, &all);
        const out = try a.alloc(Highlight, all.items.len);
        for (all.items, out) |v, *to| to.* = .{ .range = q.lines.range(v.node.range) };
        return out;
    }

    const Symbol = struct { name: []const u8, kind: u8, range: Range, selectionRange: Range, children: []const Symbol };

    fn symbols(s: *Server, a: Allocator, params: Value) !?[]const Symbol {
        const q = try s.asked(a, params) orelse return null;
        const l = try s.look(q.d);
        return try converted(a, l, q.lines, try l.x.outline(l.x.file));
    }

    fn converted(a: Allocator, l: Look, lines: Lines, all: []const analysis.Symbol) ![]const Symbol {
        const out = try a.alloc(Symbol, all.len);
        for (all, out) |y, *to| to.* = .{
            .name = y.name,
            .kind = switch (y.kind) {
                .function => 12,
                .method => 6,
                .constructor => 9,
                .field => 8,
                .property => 7,
                .constant => 14,
                .class => 5,
                .interface => 11,
                .@"enum" => 10,
                .enum_value => 22,
                .namespace, .file => 3,
                .type, .type_parameter => 26,
                .variable, .parameter, .keyword => 13,
            },
            .range = lines.range(.{ .start = l.back(y.range.start), .end = l.back(y.range.end) }),
            .selectionRange = lines.range(.{ .start = l.back(y.name_range.start), .end = l.back(y.name_range.end) }),
            .children = try converted(a, l, lines, y.children),
        };
        return out;
    }

    const Item = struct { label: []const u8, kind: u8, detail: ?[]const u8 };

    fn completion(s: *Server, a: Allocator, params: Value) !?[]const Item {
        const q = try s.asked(a, params) orelse return null;
        const written: ?Known = switch (try analysis.mended(s.gpa, a, q.d.text, q.at)) {
            .no_name => return null,
            .broken => null,
            .text => |t| try s.analysed(q.d.path, t),
        };
        defer if (written) |k| k.deinit(s.gpa);
        const all = if (written) |k| try k.x.complete(k.x.file, q.at) else fallback: {
            const l = try s.look(q.d);
            break :fallback try l.x.complete(l.x.file, l.into(q.at) orelse return null);
        };
        const out = try a.alloc(Item, all.len);
        for (all, out) |i, *to| to.* = .{
            .label = try a.dupe(u8, i.name),
            .kind = switch (i.kind) {
                .method => 2,
                .function => 3,
                .constructor => 4,
                .field => 5,
                .variable, .parameter => 6,
                .class => 7,
                .interface => 8,
                .namespace => 9,
                .property => 10,
                .@"enum" => 13,
                .keyword => 14,
                .file => 17,
                .enum_value => 20,
                .constant => 21,
                .type, .type_parameter => 25,
            },
            .detail = if (i.detail.len > 0) try a.dupe(u8, i.detail) else null,
        };
        return out;
    }

    /// Where in the label: always in UTF-16.
    const Parameter = struct { label: [2]u32 };
    const Signature = struct { label: []const u8, documentation: ?Markup, parameters: []const Parameter };
    const Signatures = struct {
        signatures: []const Signature,
        activeSignature: u32 = 0,
        activeParameter: u32,
    };

    fn signature(s: *Server, a: Allocator, params: Value) !?Signatures {
        const q = try s.asked(a, params) orelse return null;
        const text = switch (try analysis.mended(s.gpa, a, q.d.text, q.at)) {
            .text => |t| t,
            else => q.d.text,
        };
        const k = try s.analysed(q.d.path, text);
        defer k.deinit(s.gpa);
        const c = try k.x.call(k.x.file, q.at) orelse return null;
        const parameters = try a.alloc(Parameter, c.parameters.len);
        for (c.parameters, parameters) |r, *to| to.* = .{ .label = .{ units16(c.code[0..r.start]), units16(c.code[0..r.end]) } };
        const one = try a.alloc(Signature, 1);
        one[0] = .{
            .label = try a.dupe(u8, c.code),
            .documentation = if (c.text.len > 0) .{ .value = try a.dupe(u8, c.text) } else null,
            .parameters = parameters,
        };
        return .{ .signatures = one, .activeParameter = c.active };
    }

    fn units16(text: []const u8) u32 {
        var n: u32 = 0;
        for (text) |b| n += Lines.units(b);
        return n;
    }
};

// JSON as it comes: anything may be missing or be something else.

fn get(v: ?Value, name: []const u8) ?Value {
    const x = v orelse return null;
    return if (x == .object) x.object.get(name) else null;
}
fn string(v: ?Value) ?[]const u8 {
    const x = v orelse return null;
    return if (x == .string) x.string else null;
}
fn integer(v: ?Value) i64 {
    const x = v orelse return 0;
    return if (x == .integer) x.integer else 0;
}
fn natural(v: ?Value) u32 {
    return std.math.cast(u32, integer(v)) orelse 0;
}

// Files as URIs

fn pathOf(a: Allocator, uri: []const u8) !?[]const u8 {
    const start = "file://";
    if (!std.mem.startsWith(u8, uri, start)) return null;
    const rest = uri[start.len..];
    const path = std.Uri.percentDecodeInPlace(try a.dupe(u8, rest[std.mem.indexOfScalar(u8, rest, '/') orelse return null ..]));
    // `/c:/folder`
    const from: usize = if (platform.is_windows and path.len > 2 and path[2] == ':') 1 else 0;
    if (from == 1) path[1] = std.ascii.toUpper(path[1]);
    return try std.fs.path.resolve(a, &.{path[from..]});
}

fn toUri(a: Allocator, path: []const u8) ![]const u8 {
    var out: std.Io.Writer.Allocating = .init(a);
    const w = &out.writer;
    try w.writeAll(if (platform.is_windows) "file:///" else "file://");
    for (path) |b| switch (b) {
        'a'...'z', 'A'...'Z', '0'...'9', '-', '.', '_', '~', '/' => try w.writeByte(b),
        '\\' => if (platform.is_windows) try w.writeByte('/') else try w.writeAll("%5C"),
        else => try w.print("%{X:0>2}", .{b}),
    };
    return out.written();
}

/// Serves until the editor says to end, or goes; whether it said so first.
pub fn run(gpa: Allocator, io: std.Io, in: *std.Io.Reader, out: *std.Io.Writer) !bool {
    var s: Server = .{ .gpa = gpa, .io = io, .out = out };
    defer s.deinit();
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    while (true) {
        _ = arena.reset(.{ .retain_with_limit = 1 << 20 });
        const a = arena.allocator();
        var size: ?usize = null;
        while (true) {
            const line = std.mem.trimEnd(u8, try in.takeDelimiter('\n') orelse return s.stopping, "\r");
            if (line.len == 0) break;
            const name = "content-length:";
            if (std.ascii.startsWithIgnoreCase(line, name)) size = std.fmt.parseInt(usize, std.mem.trim(u8, line[name.len..], " "), 10) catch null;
        }
        const text = in.readAlloc(a, size orelse continue) catch |e| switch (e) {
            error.EndOfStream => return s.stopping,
            else => return e,
        };
        if (!try s.message(a, text)) return s.stopping;
        // While more has come, the problems of this text need no telling.
        if (in.bufferedLen() == 0) try s.tell(a);
        try out.flush();
    }
}

test "places in lines are counted as editors do" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const text = "a\né😀b\r\nc";
    const l: Lines = try .of(a, text, false);
    const b: u32 = @intCast(std.mem.indexOfScalar(u8, text, 'b').?);
    try std.testing.expectEqual(Position{ .line = 1, .character = 3 }, l.position(b));
    try std.testing.expectEqual(b, l.at(.{ .line = 1, .character = 3 }));
    // Past the end of a line is its end.
    try std.testing.expectEqual(b + 1, l.at(.{ .line = 1, .character = 90 }));
    try std.testing.expectEqual(text.len, l.at(.{ .line = 9, .character = 0 }));
    const u: Lines = try .of(a, text, true);
    try std.testing.expectEqual(Position{ .line = 1, .character = 6 }, u.position(b));
}

test "paths go to URIs and back" {
    if (platform.is_windows) return error.SkipZigTest;
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("file:///a%20b/%C3%A9.ts", try toUri(a, "/a b/é.ts"));
    try std.testing.expectEqualStrings("/a b/é.ts", (try pathOf(a, "file:///a%20b/%C3%A9.ts")).?);
    try std.testing.expectEqual(null, try pathOf(a, "untitled:1"));
}

/// What the server says to `messages`, one after another.
fn said(messages: []const []const u8) ![]const u8 {
    const gpa = std.testing.allocator;
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    var s: Server = .{ .gpa = gpa, .io = std.testing.io, .out = &out.writer };
    defer s.deinit();
    for (messages) |m| {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        _ = try s.message(arena.allocator(), m);
        try s.tell(arena.allocator());
    }
    return out.toOwnedSlice();
}

test "an editor's session" {
    const at = "\"textDocument\":{\"uri\":\"file:///x/a.ts\"},\"position\":{\"line\":1,\"character\":12}";
    const got = try said(&.{
        "{\"id\":1,\"method\":\"initialize\",\"params\":{}}",
        "{\"method\":\"textDocument/didOpen\",\"params\":{\"textDocument\":{\"uri\":\"file:///x/b.ts\",\"version\":1,\"text\":\"export const k: i32 = 1;\"}}}",
        "{\"method\":\"textDocument/didOpen\",\"params\":{\"textDocument\":{\"uri\":\"file:///x/a.ts\",\"version\":1,\"text\":\"import { k } from './b';\\nexport let j: i32 = k;\\nexport let u: i32 = none;\"}}}",
        "{\"id\":2,\"method\":\"textDocument/hover\",\"params\":{" ++ at ++ "}}",
        // Half a statement at the end: the rest is still known.
        "{\"method\":\"textDocument/didChange\",\"params\":{\"textDocument\":{\"uri\":\"file:///x/a.ts\",\"version\":2},\"contentChanges\":[{\"text\":\"import { k } from './b';\\nexport let j: i32 = k;\\nexport let u: i32 = (\"}]}}",
        "{\"id\":3,\"method\":\"textDocument/definition\",\"params\":{\"textDocument\":{\"uri\":\"file:///x/a.ts\"},\"position\":{\"line\":1,\"character\":21}}}",
        "{\"id\":4,\"method\":\"nothing\"}",
        "not JSON",
        "{\"id\":\"five\",\"method\":\"textDocument/hover\"}",
    });
    defer std.testing.allocator.free(got);
    for ([_][]const u8{
        "Cannot find name 'none'.",
        "let j: i32",
        "Unexpected end of text.",
        "\"id\":3,\"result\":{\"uri\":\"file:///x/b.ts\",\"range\":{\"start\":{\"line\":0,\"character\":13}",
        "-32601",
        "-32700",
        "\"id\":\"five\",\"result\":null",
    }) |part| if (std.mem.indexOf(u8, got, part) == null) {
        std.debug.print("no {s} in {s}\n", .{ part, got });
        return error.Missing;
    };
}
