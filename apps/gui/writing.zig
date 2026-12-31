//! Text written in the document: the tool `write` of the kit
//! (`lib/tools/writing`, docs/tools.md), and the window's side of it. **The
//! caret is here and nowhere else**: in a track's flow, a table's cell or
//! an expression edited on the canvas. It is put (`put`, `enterCell`,
//! `enterExpression`), taken away (`leave`), and otherwise moved only by
//! what is done at it (`act`), which is also the one way what is typed gets
//! into the document.

const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const app = @import("main.zig");
const doc = @import("doc.zig");
const off_thread = @import("off_thread.zig");
const caret = @import("flow/caret.zig");
const flow_edit = @import("flow/edit.zig");
const kit = @import("graven_tools").writing;
const Parent = layout.model.Parent;

pub const Act = kit.Act;
pub const FlowPos = kit.FlowPos;
pub const Target = kit.Target;
pub const Expression = kit.InExpression;
pub const source = kit.expression;
pub const regions = kit.regions;
pub const TrackCursor = caret.TrackCursor;
/// The caret in a table's cell, and the flow the table is in.
pub const Cell = struct { parent: Parent, region: usize, index: usize, cell: u32, offset: u32 = 0 };

const Document = struct {
    pub fn do(_: Document, comptime tag: layout.history.Tag, args: layout.history.Args(@tagName(tag)), key: u64) !layout.history.Result(@tagName(tag)) {
        return app.actM(key, tag, args);
    }
};
const Hand = kit.Hand(Document);

var made: ?Hand = null;
/// The expression line's, and Properties': the line has a caret of its own.
var line_made: ?Hand = null;

/// At the end, before the host the sessions work on.
pub fn deinit() void {
    for ([_]*?Hand{ &made, &line_made }) |h| {
        if (h.*) |*x| x.deinit();
        h.* = null;
    }
}

fn handOf(h: *?Hand) *Hand {
    if (h.* == null) {
        h.* = .init(doc.state.gpa, off_thread.host());
        // (Their undo steps are never one another's.)
        if (h == &line_made) h.*.?.step = 1 << 63;
    }
    return &h.*.?;
}

var subject: kit.Text = undefined;

fn view(style: ?layout.model.StyleId) kit.Session.View {
    subject = .{ .m = &doc.state.model, .stops = caret.shownStops, .seen = @import("eq_edit.zig").seenPlaces, .lines = @import("flow/table.zig").cellLines };
    return .{ .of = &subject, .rev = doc.state.model.revision, .conditions = .{ .options = .{ .style = style } } };
}

fn now() kit.Caret {
    return if (made) |*h| h.caret() else .{};
}

/// The caret in a track's flow (just after the table, in a table's cell;
/// where it was, in an expression of the flow).
pub fn flow() ?TrackCursor {
    const f = now().flow orelse return null;
    return .{ .parent = f.parent, .region = f.region, .index = f.index, .offset = f.offset };
}

/// What is selected in the flow, in order.
pub fn selection() ?[2]FlowPos {
    const f = now().flow orelse return null;
    return f.selection();
}

pub fn cell() ?Cell {
    const c = now();
    const e = c.cell orelse return null;
    const f = c.flow orelse return null;
    return .{ .parent = f.parent, .region = f.region, .index = e.index, .cell = e.cell, .offset = e.offset };
}

/// What is selected in the table's cell the caret is in, its bytes.
pub fn cellSelection() ?[2]u32 {
    return (now().cell orelse return null).selection();
}

pub fn expression() ?Expression {
    return now().expression;
}

/// The caret in a flow, nothing selected.
pub fn put(c: TrackCursor) void {
    select(c, null);
}

/// The caret in a flow, all from `anchor` to it selected.
pub fn select(c: TrackCursor, anchor: ?FlowPos) void {
    set(.{ .flow = .{ .parent = c.parent, .region = c.region, .index = c.index, .offset = c.offset, .anchor = anchor } });
}

/// The caret in a table's cell, at its end unless an offset is given.
pub fn enterCell(e: Cell) void {
    var c = kit.cell.into(.{ .parent = e.parent, .region = e.region, .index = 0 }, e.index, e.cell, 0);
    if (kit.cell.tableOf(&doc.state.model, c)) |t| if (e.cell < t.cells.len) {
        c.cell.?.offset = @min(e.offset, @as(u32, @intCast(t.cells[e.cell].len)));
    };
    set(c);
    doc.state.context = .{ .region = .{ .parent = e.parent, .region = e.region } };
}

/// The caret in an expression; its flow's stays where it is.
pub fn enterExpression(q: Expression) void {
    var c = now();
    if (c.flow) |*f| f.anchor = null;
    c.cell = null;
    c.expression = q;
    set(c);
}

/// Out of the expression, as it stands (`eq_edit.leaveCanvasEquation`
/// tidies up after it).
pub fn leaveExpression() void {
    var c = now();
    c.expression = null;
    set(c);
}

/// No caret in a flow any more. (An expression being edited goes on: it is
/// left by its own means.)
pub fn leave() void {
    set(.{ .expression = now().expression });
}

/// No caret anywhere: another document.
pub fn away() void {
    set(.{});
}

fn set(c: kit.Caret) void {
    if (made == null and c.flow == null and c.expression == null) return;
    handOf(&made).put(view(null), c);
    inspect();
}

/// The same place in a flow, which items came or went before.
pub fn follow(p: FlowPos) void {
    var c = now();
    if (c.flow == null or std.meta.eql(c.flow.?.pos(), p)) return;
    c.flow.?.index = p.index;
    c.flow.?.offset = p.offset;
    handOf(&made).keep(view(null), c);
}

/// What is typed next is an undo step of its own.
pub fn apart() void {
    handOf(&made).step += 1;
}

/// Something done at the caret; nothing, when there is none.
pub fn act(a: Act) void {
    const f = now().flow;
    const style = switch (a) {
        .type, .paste, .restyle, .equation, .transpose => if (f) |c| flow_edit.typingStyle(c.parent, c.region) else null,
        else => null,
    };
    if (handOf(&made).act(view(style), a, .{})) |why| app.tell(why);
    inspect();
}

/// Properties follow the caret in an expression.
fn inspect() void {
    if (expression()) |q| app.expr_inspect = .{ .key = q.target.key(), .offset = q.offset };
}

/// The source of `target` changed elsewhere than at the caret: in the
/// expression line, its own at `at`, or in Properties.
pub fn setSource(target: Target, text: []const u8, at: usize) void {
    const h = handOf(&line_made);
    const on = h.caret().expression;
    if (on == null or !std.meta.eql(on.?.target, target)) h.put(view(null), .{ .expression = .{ .target = target, .math = target.isMath(&doc.state.model), .offset = @intCast(at) } });
    if (h.act(view(null), .{ .source = .{ .text = text, .then = .{ .byte = @intCast(at) } } }, .{})) |why| app.tell(why);
}
