//! Tools of the kit made by extensions (docs/tools.md, "A tool in an
//! extension"; Mnemopyx, 2026-12-29: "I think of the extension installing a
//! tool state machine into Graven").
//!
//! An operation of an extension's `schema.json` with an input answered on
//! the canvas (`x-graven-ask`) is a tool: what it asks is in the schema, and
//! Graven runs it in the same machine as its own (`lib/tools`), so snapping,
//! previews, Escape and undo are the kit's. The module only makes: it is
//! called as `make` is, for previews and for the result alike, on a lane, in
//! a copy of the document, with the answers so far as JSON.
//!
//! Each call has an instance of its own, so nothing is left from one to the
//! next but what the tool asks to be kept (`remember`). One told to stop, or
//! going on for too long, is ended wherever it is.
//!
//! What the module can call (import module "graven_tool"):
//!
//!   action(name, args) -> status  an action of the document's, its
//!                                 arguments a JSON array
//!   query(name, of) -> status     what the document answers of an object,
//!                                 its ID as JSON (extapi.queries)
//!   reply(buf) -> len             the last one's answer, as JSON
//!   refuse(why)                   nothing is made, and why
//!   choose(what) -> status        what is chosen after (canvas.Choice)
//!   remember(text)                handed back at its next use, while the
//!                                 tool stays chosen
//!   note(text)                    what is said once it is made
//!   suggest(text, settings)       what the tool could be set to instead, from
//!                                 what is there, and why: shown in the HUD,
//!                                 and done only when it is taken
//!   table(path) -> status         a table (CSV) of its own, or of an
//!                                 extension it requires (`<id>/<path>`): each
//!                                 row's name and values in mm, as the
//!                                 document's sheet of it has them, if it has one
//!   sheet(name, path) -> status   that sheet, brought into the document if it
//!                                 has none: its name
//!
//! Statuses are extapi.Status's.

const std = @import("std");
const layout = @import("graven_layout");
const tools = @import("graven_tools");
const c = @import("wamr");
const castle_wamr = @import("castle_wamr");
const wasm_widgets = @import("wasm_widgets.zig");
const schema_form = @import("schema_form.zig");
const app = @import("main.zig");
const i18n = @import("i18n.zig");
const zip = @import("ext_package.zig").zip;
const core = @import("graven_core");
const kit = tools.canvas;
const extapi = layout.extapi;

pub const module_name = "graven_tool";

/// How long a preview or a result may take.
const longest = 5 * std.time.ns_per_s;

/// An operation that is a tool.
const Made = struct {
    ext: *const wasm_widgets.Ext,
    op: schema_form.Operation,
    tool: kit.Tool,
    /// Whose files it may read: its own, and those of what it requires.
    files: []const *const wasm_widgets.Ext,
};

/// What `x-graven-ask` can say, and the question it is.
const Ask = struct { name: []const u8, kind: kit.Kind };
const asks = [_]Ask{.{ .name = "place", .kind = .place }};

fn madeOf(t: *const kit.Tool) *Made {
    return @ptrCast(@alignCast(@constCast(t.of.?)));
}

pub fn titleOf(t: *const kit.Tool) []const u8 {
    return madeOf(t).op.title;
}

// What it is set to: its inputs that are not asked for on the canvas. The
// event thread's; what is made is given a copy (`Options.settings`).

/// As JSON.
pub fn settingsOf(t: *const kit.Tool) []const u8 {
    const op = &madeOf(t).op;
    if (op.params.len == 0) return "";
    var b: [512]u8 = undefined;
    var w: std.Io.Writer = .fixed(&b);
    var s: std.json.Stringify = .{ .writer = &w };
    writeSettings(op, &s) catch return "";
    return kept(w.buffered());
}

fn writeSettings(op: *const schema_form.Operation, s: *std.json.Stringify) !void {
    try s.beginObject();
    for (op.params) |p| {
        try s.objectField(p.key);
        switch (p.kind) {
            .choice => try s.write(if (p.choices.len > 0) p.choices[@intFromFloat(p.value)] else ""),
            .boolean => try s.write(p.value != 0),
            .integer => try s.write(@as(i64, @intFromFloat(@round(p.value)))),
            .number => try s.write(p.value),
        }
    }
    try s.endObject();
}

/// Set as `json` has it, what that names.
pub fn set(t: *const kit.Tool, json: []const u8) void {
    var arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena.deinit();
    const v = std.json.parseFromSliceLeaky(std.json.Value, arena.allocator(), json, .{}) catch return;
    if (v != .object) return;
    for (madeOf(t).op.params) |*p| switch (v.object.get(p.key) orelse continue) {
        .string => |x| if (p.kind == .choice) for (p.choices, 0..) |ch, k| if (std.mem.eql(u8, ch, x)) {
            p.value = @floatFromInt(k);
        },
        .bool => |x| if (p.kind == .boolean) {
            p.value = @floatFromInt(@intFromBool(x));
        },
        .integer => |x| if (p.kind == .integer or p.kind == .number) {
            p.value = std.math.clamp(@as(f64, @floatFromInt(x)), p.min, p.max);
        },
        .float => |x| if (p.kind == .number) {
            p.value = std.math.clamp(x, p.min, p.max);
        },
        else => {},
    };
}

/// + and -: the next, or the one before, of what those keys go through;
/// false: nothing here is.
pub fn step(t: *const kit.Tool, up: bool) bool {
    for (madeOf(t).op.params) |*p| {
        if (!std.mem.eql(u8, p.step, "size")) continue;
        p.value = std.math.clamp(p.value + @as(f64, if (up) 1 else -1), p.min, p.max);
        if (p.kind == .choice) app.tellFmt("{s}: {s}. ", .{ i18n.text(p.title), p.choices[@intFromFloat(p.value)] });
        return true;
    }
    return false;
}

/// What it is set to, to be set (the HUD).
pub fn rows(t: *const kit.Tool) void {
    _ = schema_form.rows(&madeOf(t).op, .{ .name_width = 56 });
}

/// The tools of `x`, whose module is loaded; null: why it can have none.
pub fn install(x: *const wasm_widgets.Ext, why: *[]const u8) ?[]const *const kit.Tool {
    const a = std.heap.page_allocator;
    var out: std.ArrayList(*const kit.Tool) = .empty;
    for (x.ops) |op| {
        if (op.asked.len == 0) continue;
        why.* = "out of memory";
        if (op.asked.len > kit.most) {
            why.* = "a tool asks at most four things on the canvas";
            return null;
        }
        const list = a.alloc(kit.Question, op.asked.len) catch return null;
        for (op.asked, list) |q, *into| into.* = .{
            .kind = for (asks) |k| {
                if (std.mem.eql(u8, k.name, q.ask)) break k.kind;
            } else {
                why.* = std.fmt.allocPrint(a, "its tool asks for {s} on the canvas, which Graven does not have", .{q.ask}) catch return null;
                return null;
            },
            .ask = if (q.description.len > 0) q.description else q.title,
        };
        const m = a.create(Made) catch return null;
        const reqs = wasm_widgets.requirements(@constCast(x));
        const files = a.alloc(*const wasm_widgets.Ext, reqs.len + 1) catch return null;
        files[0] = x;
        for (reqs, files[1..]) |r, *f| f.* = &wasm_widgets.exts[wasm_widgets.indexOf(r.id).?];
        m.* = .{ .ext = x, .files = files, .op = op, .tool = .{ .name = op.name, .list = list, .of = m, .make = make, .after = .stay } };
        out.append(a, &m.tool) catch return null;
    }
    return out.items;
}

/// Whether a module may be a tool's: it runs beside the event thread, so it
/// has nothing but what is made for that.
pub fn mayBe(module: c.wasm_module_t) bool {
    for (0..@intCast(c.wasm_runtime_get_import_count(module))) |k| {
        var imp: c.wasm_import_t = undefined;
        c.wasm_runtime_get_import_type(module, @intCast(k), &imp);
        if (!std.mem.eql(u8, std.mem.span(imp.module_name), module_name)) return false;
    }
    return true;
}

pub fn register() bool {
    return c.wasm_runtime_register_natives_raw(module_name, &natives, natives.len);
}

// Making ---------------------------------------------------------------------

/// The call under way on this thread.
const Call = struct {
    m: *kit.Maker,
    reply: std.Io.Writer.Allocating,
    refused: ?[]const u8 = null,
    lost: ?kit.Maker.Error = null,
};
threadlocal var now: ?*Call = null;

fn make(m: *kit.Maker, given: kit.Answers) kit.Maker.Error!void {
    const own: *const Made = @ptrCast(@alignCast(m.tool.of.?));
    if (!castle_wamr.enter()) return m.refuse("Its extension could not be run. ");
    var in: std.Io.Writer.Allocating = .init(m.a);
    write(m, own, given, &in.writer) catch return error.OutOfMemory;
    const text = in.written();

    var eb: [160]u8 = undefined;
    const inst = c.wasm_runtime_instantiate(own.ext.module, 64 * 1024, 0, &eb, eb.len) orelse return stopped(m, own, std.mem.sliceTo(&eb, 0));
    defer c.wasm_runtime_deinstantiate(inst);
    const env = c.wasm_runtime_create_exec_env(inst, 64 * 1024) orelse return m.refuse("Its extension could not be run. ");
    defer c.wasm_runtime_destroy_exec_env(env);
    const input = c.wasm_runtime_lookup_function(inst, "op_input");
    const run = c.wasm_runtime_lookup_function(inst, "op_run");
    if (input == null or run == null) return stopped(m, own, "it exports no op_input() and op_run()");

    var call: Call = .{ .m = m, .reply = .init(m.a) };
    const outer = now;
    now = &call;
    defer now = outer;
    if (m.task) |t| try t.endedBy(@ptrCast(inst), end, longest);
    defer if (m.task) |t| t.endedByNone();

    var argv = [_]u32{@intCast(text.len)};
    if (!c.wasm_runtime_call_wasm(env, input, 1, &argv)) return over(m, own, inst);
    if (argv[0] == 0 or !c.wasm_runtime_validate_app_addr(inst, argv[0], text.len)) return stopped(m, own, "it gave no room for the answers");
    const room: [*]u8 = @ptrCast(c.wasm_runtime_addr_app_to_native(inst, argv[0]) orelse return stopped(m, own, "it gave no room for the answers"));
    @memcpy(room[0..text.len], text);
    argv = .{@intCast(text.len)};
    if (!c.wasm_runtime_call_wasm(env, run, 1, &argv)) return over(m, own, inst);
    if (call.lost) |e| return e;
    if (call.refused) |why| return m.refuse(why);
    if (argv[0] != 0) return stopped(m, own, "its answers were refused");
}

fn end(ctx: *anyopaque) void {
    castle_wamr.stop(@ptrCast(ctx));
}

/// A call into it did not come back.
fn over(m: *kit.Maker, own: *const Made, inst: c.wasm_module_inst_t) kit.Maker.Error {
    if (m.stop) |s| if (s.asked(s.ctx)) return error.Canceled;
    const why = if (c.wasm_runtime_get_exception(inst)) |e| std.mem.span(e) else "trapped";
    if (std.mem.indexOf(u8, why, "terminated") != null) return stopped(m, own, "it took too long");
    return stopped(m, own, why);
}

fn stopped(m: *kit.Maker, own: *const Made, why: []const u8) kit.Maker.Error {
    std.log.warn("extension {s}: {s}: {s}", .{ own.ext.id, own.op.name, why });
    return m.refuse(kept(std.fmt.allocPrint(m.a, "{s}: {s}. ", .{ own.op.title, why }) catch return error.OutOfMemory));
}

/// What `op_input` is given: each answer under its input's name, with what is
/// there, so that the module need not look for it.
fn write(m: *kit.Maker, own: *const Made, given: kit.Answers, w: *std.Io.Writer) !void {
    var s: std.json.Stringify = .{ .writer = w };
    try s.beginObject();
    try s.objectField("tool");
    try s.write(own.op.name);
    try s.objectField("final");
    try s.write(m.final);
    try s.objectField("memory");
    try s.write(m.options.memory);
    if (m.options.settings.len > 0) {
        const set_to = std.json.parseFromSliceLeaky(std.json.Value, m.a, m.options.settings, .{}) catch return error.OutOfMemory;
        var it = set_to.object.iterator();
        while (it.next()) |e| {
            try s.objectField(e.key_ptr.*);
            try s.write(e.value_ptr.*);
        }
    }
    for (own.op.asked, given[0..own.op.asked.len]) |q, a| {
        try s.objectField(q.key);
        try place(m, a, &s);
    }
    try s.endObject();
}

/// A place: on the canvas (mm), and on the panel there, if one is, with the
/// circle it is in there.
fn place(m: *kit.Maker, a: kit.Answer, s: *std.json.Stringify) !void {
    try s.beginObject();
    try s.objectField("at");
    try s.write(a.at);
    try s.objectField("space");
    try s.write(m.options.space);
    try s.objectField("panel");
    if (kit.panelAt(m, a.at)) |pi| {
        const pn = m.doc.panels.items[pi];
        try s.beginObject();
        try s.objectField("id");
        try s.write(pn.id);
        try s.objectField("index");
        try s.write(pi);
        // In the panel's own coordinates.
        const at = m.doc.inFace(pi, a.at);
        try s.objectField("at");
        try s.write(at);
        try s.objectField("circle");
        try s.write(try layout.circles.at(m.doc, m.a, pi, m.doc.inFace(pi, a.pointed orelse a.at)));
        // The face things are put on there.
        try s.objectField("face");
        try s.write(layout.fab.faceToAddOn(pn.part.fab));
        try s.endObject();
    } else try s.write(null);
    try s.endObject();
}

// What the module calls --------------------------------------------------------

const Status = extapi.Status;

fn code(s: Status) i32 {
    return @backingInt(s);
}

fn tAction(name: []const u8, args: []const u8) i32 {
    const k = now orelse return code(.failed);
    if (k.m.stop) |s| if (s.asked(s.ctx)) {
        k.lost = error.Canceled;
        return code(.failed);
    };
    k.reply.clearRetainingCapacity();
    return code(extapi.opIn(k.m.done, k.m.doc, if (k.m.done.log.items.len == 0) .new else .join, name, args, k.m.a, &k.reply.writer));
}

fn tQuery(name: []const u8, of: []const u8) i32 {
    const k = now orelse return code(.failed);
    k.reply.clearRetainingCapacity();
    return code(extapi.query(k.m.doc, name, of, k.m.a, &k.reply.writer));
}

fn tReply(buf: []u8) i32 {
    const k = now orelse return 0;
    const text = k.reply.written();
    const n = @min(buf.len, text.len);
    @memcpy(buf[0..n], text[0..n]);
    return @intCast(text.len);
}

fn tRefuse(why: []const u8) void {
    if (now) |k| k.refused = kept(why);
}

fn tChoose(what: []const u8) i32 {
    const k = now orelse return code(.failed);
    k.m.choose = std.json.parseFromSliceLeaky(tools.canvas.Choice, k.m.a, what, .{}) catch return code(.bad_args);
    return code(.ok);
}

fn tRemember(text: []const u8) void {
    if (now) |k| k.m.memory = kept(text);
}

fn tNote(text: []const u8) void {
    if (now) |k| k.m.note = kept(text);
}

fn tSuggest(text: []const u8, settings: []const u8) void {
    if (now) |k| k.m.suggest = .{ .text = kept(text), .set = kept(settings) };
}

/// A table a tool names: its text, and what a sheet made of it says it is
/// from (`sheet/files.zig`, `extSource`).
const Table = struct { csv: []const u8, source: []const u8 };

fn tableAt(m: *kit.Maker, path: []const u8) !Table {
    const own: *const Made = @ptrCast(@alignCast(m.tool.of.?));
    if (!wasm_widgets.packagePath(path)) return error.NoSuchTable;
    var ext = own.files[0];
    var in = path;
    if (std.mem.indexOfScalar(u8, path, '/')) |k| for (own.files[1..]) |x| if (std.mem.eql(u8, x.id, path[0..k])) {
        ext = x;
        in = path[k + 1 ..];
    };
    const e = zip.entry(ext.pkg, in) orelse return error.NoSuchTable;
    return .{ .csv = try zip.view(m.a, e), .source = try std.fmt.allocPrint(m.a, "ext:{s}@{s}/{s}", .{ ext.id, ext.version, in }) };
}

/// The document's sheet of table `t`, if it has one.
fn sheetOf(m: *kit.Maker, t: Table) ?*const layout.model.LegendSheet {
    for (m.doc.sheets.items) |sh| for (sh.sources.items) |s| if (std.mem.eql(u8, s.uri, t.source)) return sh;
    return null;
}

fn tTable(path: []const u8) i32 {
    const k = now orelse return code(.failed);
    k.reply.clearRetainingCapacity();
    writeTable(k.m, path, &k.reply.writer) catch return code(.failed);
    return code(.ok);
}

fn writeTable(m: *kit.Maker, path: []const u8, w: *std.Io.Writer) !void {
    const t = try tableAt(m, path);
    const p = try layout.model.parseTable(m.a, t.csv);
    const sh = sheetOf(m, t);
    var s: std.json.Stringify = .{ .writer = w };
    try s.beginObject();
    try s.objectField("columns");
    try s.beginArray();
    for (p.columns) |col| try s.write(col.name);
    try s.endArray();
    try s.objectField("rows");
    try s.beginArray();
    for (p.rows) |r| {
        const at = if (sh) |x| m.doc.sheetRowNamed(x.id, r[0]) else null;
        try s.beginObject();
        try s.objectField("name");
        try s.write(r[0]);
        try s.objectField("mm");
        try s.beginArray();
        for (p.columns, r[1..]) |col, text| {
            const own: ?f64 = if (at) |row| if (m.doc.sheetColumnNamed(sh.?.id, col.name)) |ci| m.doc.sheetValue(sh.?.id, row, ci) else null else null;
            try s.write(own orelse col.measure.value(text));
        }
        try s.endArray();
        // Where they are in the document's sheet, for a formula.
        try s.objectField("cells");
        try s.beginArray();
        if (at) |row| for (p.columns) |col| {
            const ci = m.doc.sheetColumnNamed(sh.?.id, col.name) orelse {
                try s.write("");
                continue;
            };
            var cell: std.ArrayList(u8) = .empty;
            try core.address.a1.printCell(.{ @intCast(row), @intCast(ci) }, false, false, &cell, m.a);
            try s.write(cell.items);
        };
        try s.endArray();
        try s.endObject();
    }
    try s.endArray();
    try s.endObject();
}

fn tSheet(name: []const u8, path: []const u8) i32 {
    const k = now orelse return code(.failed);
    k.reply.clearRetainingCapacity();
    const t = tableAt(k.m, path) catch return code(.failed);
    if (sheetOf(k.m, t) == null) _ = k.m.do(.addSheetCsv, .{ name, t.csv, t.source }) catch |e| {
        if (e != error.Refused) k.lost = e;
        return code(.failed);
    };
    std.json.Stringify.value(sheetOf(k.m, t).?.name, .{}, &k.reply.writer) catch return code(.failed);
    return code(.ok);
}

const sym = wasm_widgets.sym;
var natives = [_]c.NativeSymbol{
    sym("action", tAction, "(iiii)i"),
    sym("query", tQuery, "(iiii)i"),
    sym("reply", tReply, "(ii)i"),
    sym("refuse", tRefuse, "(ii)"),
    sym("choose", tChoose, "(ii)i"),
    sym("remember", tRemember, "(ii)"),
    sym("note", tNote, "(ii)"),
    sym("suggest", tSuggest, "(iiii)"),
    sym("table", tTable, "(ii)i"),
    sym("sheet", tSheet, "(iiii)i"),
};

/// The kit's words are constants, so a module's are kept, each once, for the
/// run: short, and only so many.
fn kept(text: []const u8) []const u8 {
    const held = struct {
        var lock: std.atomic.Mutex = .unlocked;
        var all: std.StringHashMapUnmanaged(void) = .empty;
    };
    if (text.len > 512) return "";
    while (!held.lock.tryLock()) std.Thread.yield() catch {};
    defer held.lock.unlock();
    if (held.all.getKey(text)) |k| return k;
    if (held.all.count() >= 4096) return "";
    const a = std.heap.page_allocator;
    const copy = a.dupe(u8, text) catch return "";
    held.all.put(a, copy, {}) catch return "";
    return copy;
}
