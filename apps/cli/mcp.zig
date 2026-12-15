//! `graven mcp`: Graven's MCP server, over stdio (newline-delimited
//! JSON-RPC 2.0, as the Model Context Protocol's stdio transport has it).
//! First use (Mnemopyx, 2026-12-15): the perceptual contrast review, so an
//! assistant (and anyone with an MCP client) can read which glyph colours
//! fail against their ground, and check a pair before choosing it.
//!
//! Tools:
//!   contrast_check   {text, background, size_px?, cap_height_mm?, bold?, use?}
//!                    a pair's APCA Lc, what it needs, pass or fail
//!   contrast_review  {document?}
//!                    the GUI's review log (failures it found while running:
//!                    its own interface colours, and text on tiles), and with a
//!                    document, that document's tiles assessed now
//! Resource:
//!   graven://contrast-review   the GUI's review log, as JSON
//!
//! The GUI writes its log to `logPath` (the state folder's
//! contrast-review.json, or `$GRAVEN_CONTRAST_LOG`) whenever it changes.

const std = @import("std");
const platform = @import("graven_platform");
const layout = @import("graven_layout");

const contrast = layout.colour.contrast;
const Color = layout.colour.Color;

pub const protocol_version = "2025-06-18";

/// Where the GUI keeps its contrast review log, from `a`.
pub fn logPath(a: std.mem.Allocator) ![]const u8 {
    if (platform.env("GRAVEN_CONTRAST_LOG")) |p| return p;
    return platform.appFile(a, .state, "contrast-review.json");
}

/// Assesses a document's tiles now: writes a JSON array of failures.
pub const ReviewDocument = *const fn (init: std.process.Init, path: []const u8, w: *std.Io.Writer) anyerror!void;

pub fn serve(init: std.process.Init, review_document: ReviewDocument) !void {
    const io = init.io;
    const gpa = init.gpa;
    var in_buf: [1 << 16]u8 = undefined;
    var in = std.Io.File.stdin().readerStreaming(io, &in_buf);
    var out_buf: [1 << 16]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(io, &out_buf);
    const w = &out.interface;
    while (true) {
        const line = in.interface.takeDelimiter('\n') catch |err| switch (err) {
            error.StreamTooLong => continue,
            else => return,
        } orelse return;
        const text = std.mem.trim(u8, line, " \t\r");
        if (text.len == 0) continue;
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        const parsed = std.json.parseFromSliceLeaky(std.json.Value, a, text, .{}) catch {
            try w.writeAll("{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32700,\"message\":\"parse error\"}}\n");
            try w.flush();
            continue;
        };
        if (parsed != .object) continue;
        const msg = parsed.object;
        const id = msg.get("id") orelse continue; // a notification: nothing to answer
        const method = if (msg.get("method")) |m| (if (m == .string) m.string else "") else "";
        const params: ?std.json.ObjectMap = if (msg.get("params")) |p| (if (p == .object) p.object else null) else null;

        var result: std.Io.Writer.Allocating = .init(a);
        const rw = &result.writer;
        var err_code: ?i64 = null;
        var err_msg: []const u8 = "";
        if (std.mem.eql(u8, method, "initialize")) {
            const asked = if (params) |p| if (p.get("protocolVersion")) |v| (if (v == .string) v.string else protocol_version) else protocol_version else protocol_version;
            try rw.print("{{\"protocolVersion\":{f},\"capabilities\":{{\"tools\":{{}},\"resources\":{{}}}},\"serverInfo\":{{\"name\":\"graven\",\"version\":\"0.1\"}},\"instructions\":\"Graven's perceptual contrast review (APCA Lc). Use contrast_check before choosing a text colour on a solid fill, and contrast_review to see which pairs Graven flagged.\"}}", .{std.json.fmt(asked, .{})});
        } else if (std.mem.eql(u8, method, "ping")) {
            try rw.writeAll("{}");
        } else if (std.mem.eql(u8, method, "tools/list")) {
            // One line: the transport frames messages by newlines.
            for (tools_json) |c| if (c != '\n') try rw.writeByte(c);
        } else if (std.mem.eql(u8, method, "resources/list")) {
            try rw.writeAll("{\"resources\":[{\"uri\":\"graven://contrast-review\",\"name\":\"contrast-review\",\"title\":\"Contrast review log\",\"description\":\"Glyph colours Graven flagged as too close to their solid ground (APCA Lc), with where they were set.\",\"mimeType\":\"application/json\"}]}");
        } else if (std.mem.eql(u8, method, "resources/read")) {
            const uri = if (params) |p| if (p.get("uri")) |v| (if (v == .string) v.string else "") else "" else "";
            if (std.mem.eql(u8, uri, "graven://contrast-review")) {
                const log = try readLog(init, a);
                try rw.print("{{\"contents\":[{{\"uri\":\"graven://contrast-review\",\"mimeType\":\"application/json\",\"text\":{f}}}]}}", .{std.json.fmt(log, .{})});
            } else {
                err_code = -32002;
                err_msg = "resource not found";
            }
        } else if (std.mem.eql(u8, method, "tools/call")) {
            const name = if (params) |p| if (p.get("name")) |v| (if (v == .string) v.string else "") else "" else "";
            const args: ?std.json.ObjectMap = if (params) |p| if (p.get("arguments")) |v| (if (v == .object) v.object else null) else null else null;
            var body: std.Io.Writer.Allocating = .init(a);
            const ok = callTool(init, a, review_document, name, args, &body.writer) catch |e| blk: {
                body.clearRetainingCapacity();
                try body.writer.print("{s}", .{@errorName(e)});
                break :blk false;
            };
            try rw.print("{{\"content\":[{{\"type\":\"text\",\"text\":{f}}}],\"isError\":{}}}", .{ std.json.fmt(body.written(), .{}), !ok });
        } else {
            err_code = -32601;
            err_msg = "method not found";
        }
        try w.writeAll("{\"jsonrpc\":\"2.0\",\"id\":");
        try std.json.Stringify.value(id, .{}, w);
        if (err_code) |c| {
            try w.print(",\"error\":{{\"code\":{d},\"message\":\"{s}\"}}}}\n", .{ c, err_msg });
        } else {
            try w.print(",\"result\":{s}}}\n", .{result.written()});
        }
        try w.flush();
    }
}

const tools_json =
    \\{"tools":[
    \\{"name":"contrast_check","title":"Check text contrast","description":"Perceptual contrast (APCA Lc) of a text colour on a solid background colour, what the text's size needs, and whether it passes. Colours in CSS notation (#rrggbb, rgb(), lab(), or a CSS name). Size as size_px (CSS pixels, the em) or cap_height_mm; default 16 px.","inputSchema":{"type":"object","properties":{
    \\"text":{"type":"string","description":"The glyphs' colour"},
    \\"background":{"type":"string","description":"The solid colour behind them"},
    \\"size_px":{"type":"number","description":"Text size (em) in CSS pixels, 1/96 in"},
    \\"cap_height_mm":{"type":"number","description":"Or the text's cap height in mm (em taken as cap / 0.7)"},
    \\"bold":{"type":"boolean"},
    \\"use":{"type":"string","enum":["body","spot","non_text"],"description":"body: running text; spot: a few words read at a glance (default); non_text: a mark"}
    \\},"required":["text","background"]}},
    \\{"name":"contrast_review","title":"Review flagged contrast","description":"The glyph colour pairs Graven flagged as too close to their solid ground: the GUI's log (its own interface colours, and tiles' text in the open document), and, given a document path, that document's tiles assessed now.","inputSchema":{"type":"object","properties":{
    \\"document":{"type":"string","description":"A .gnf document to assess (path)"}
    \\}}}
    \\]}
;

fn readLog(init: std.process.Init, a: std.mem.Allocator) ![]const u8 {
    const path = try logPath(a);
    return std.Io.Dir.cwd().readFileAlloc(init.io, path, a, .limited(4 << 20)) catch "{\"failures\":[],\"note\":\"no log yet: the GUI writes one when it has run\"}";
}

fn str(args: ?std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const v = (args orelse return null).get(key) orelse return null;
    return if (v == .string) v.string else null;
}

fn num(args: ?std.json.ObjectMap, key: []const u8) ?f64 {
    const v = (args orelse return null).get(key) orelse return null;
    return switch (v) {
        .float => |f| f,
        .integer => |i| @floatFromInt(i),
        else => null,
    };
}

/// Runs tool `name`; its answer text into `w`. False: a tool error.
fn callTool(init: std.process.Init, a: std.mem.Allocator, review_document: ReviewDocument, name: []const u8, args: ?std.json.ObjectMap, w: *std.Io.Writer) !bool {
    if (std.mem.eql(u8, name, "contrast_check")) {
        const t = layout.colour.parse(str(args, "text") orelse "") orelse layout.colour.parseNamed(str(args, "text") orelse "") orelse {
            try w.writeAll("text: not a colour (#rrggbb, rgb(), lab() or a CSS name)");
            return false;
        };
        const b = layout.colour.parse(str(args, "background") orelse "") orelse layout.colour.parseNamed(str(args, "background") orelse "") orelse {
            try w.writeAll("background: not a colour (#rrggbb, rgb(), lab() or a CSS name)");
            return false;
        };
        const px = num(args, "size_px") orelse if (num(args, "cap_height_mm")) |c| contrast.pxOfEm(c / 0.7) else 16;
        const bold = if (args) |m| if (m.get("bold")) |v| (v == .bool and v.bool) else false else false;
        const use = std.meta.stringToEnum(contrast.Use, str(args, "use") orelse "spot") orelse .spot;
        const c = contrast.check(t.toSrgb(), b.toSrgb(), px, bold, use);
        var b0: [7]u8 = undefined;
        var b1: [7]u8 = undefined;
        try w.print("{{\"text\":\"{s}\",\"background\":\"{s}\",\"lc\":{d:.1},\"needed\":{d:.0},\"px\":{d:.1},\"bold\":{},\"use\":\"{s}\",\"passes\":{}}}", .{ c.text.format(&b0), c.background.format(&b1), c.lc, c.needed, px, bold, @tagName(use), c.passes() });
        return true;
    }
    if (std.mem.eql(u8, name, "contrast_review")) {
        try w.writeAll("{\"gui\":");
        try w.writeAll(std.mem.trim(u8, try readLog(init, a), " \n\r\t"));
        if (str(args, "document")) |path| {
            try w.writeAll(",\"document\":{\"path\":");
            try std.json.Stringify.value(path, .{}, w);
            try w.writeAll(",\"failures\":");
            var doc_out: std.Io.Writer.Allocating = .init(a);
            review_document(init, path, &doc_out.writer) catch |e| {
                try w.print("[],\"error\":\"{s}\"}}}}", .{@errorName(e)});
                return true;
            };
            try w.writeAll(doc_out.written());
            try w.writeByte('}');
        }
        try w.writeByte('}');
        return true;
    }
    try w.print("unknown tool: {s}", .{name});
    return false;
}
