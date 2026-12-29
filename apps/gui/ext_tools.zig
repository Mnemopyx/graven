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
//!
//! Statuses are extapi.Status's.

const std = @import("std");
const layout = @import("graven_layout");
const tools = @import("graven_tools");
const c = @import("wamr");
const castle_wamr = @import("castle_wamr");
const wasm_widgets = @import("wasm_widgets.zig");
const schema_form = @import("schema_form.zig");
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
};

/// What `x-graven-ask` can say, and the question it is.
const Ask = struct { name: []const u8, kind: kit.Kind };
const asks = [_]Ask{.{ .name = "place", .kind = .place }};

pub fn titleOf(t: *const kit.Tool) []const u8 {
    const m: *const Made = @ptrCast(@alignCast(t.of.?));
    return m.op.title;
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
        m.* = .{ .ext = x, .op = op, .tool = .{ .name = op.name, .list = list, .of = m, .make = make, .after = .stay } };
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
    for (own.op.asked, given[0..own.op.asked.len]) |q, a| {
        try s.objectField(q.key);
        try place(m, a, &s);
    }
    try s.endObject();
}

/// A place: on the canvas (mm), and on the panel there, if one is.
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
        try s.objectField("at");
        try s.write(m.doc.inFace(pi, a.at));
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

const sym = wasm_widgets.sym;
var natives = [_]c.NativeSymbol{
    sym("action", tAction, "(iiii)i"),
    sym("query", tQuery, "(iiii)i"),
    sym("reply", tReply, "(ii)i"),
    sym("refuse", tRefuse, "(ii)"),
    sym("choose", tChoose, "(ii)i"),
    sym("remember", tRemember, "(ii)"),
    sym("note", tNote, "(ii)"),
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
