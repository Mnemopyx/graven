//! What is done with the caret in a track's flow.

const std = @import("std");
const layout = @import("graven_layout");
const w = @import("root.zig");
const Maker = w.Maker;
const FlowPos = w.FlowPos;
const InFlow = w.InFlow;
const model = layout.model;

/// How what is selected looks, or, with nothing selected, what is typed
/// next.
pub const Restyle = union(enum) {
    case: layout.edit.Case,
    emphasis: struct { which: layout.edit.Emphasis, on: bool },
    mark: struct { which: model.Model.Mark, on: bool },
};

pub fn make(m: *Maker, act: w.Act) Maker.Error!void {
    const f = &m.caret.flow.?;
    switch (act) {
        .type => |t| {
            _ = try removeSelection(m);
            try m.edit(.{ .insert = t });
            m.joins = true;
        },
        .paste => |p| {
            if (p.text.len == 0) return;
            _ = try removeSelection(m);
            try m.edit(if (p.markup) .{ .markup = p.text } else .{ .insert = p.text });
            m.joins = true;
            m.moved = true;
        },
        .go => |g| go(m, g.by, g.select),
        .select_all => {
            const stops = m.text.stops(f.parent, f.region);
            if (stops.len == 0) return;
            f.* = f.at(stops[stops.len - 1].pos());
            f.anchor = stops[0].pos();
        },
        .unselect => f.anchor = null,
        .to => |t| {
            const from = f.anchor orelse f.pos();
            f.* = f.at(t.pos);
            if (t.select) f.anchor = from;
        },
        .erase => |e| {
            m.joins = true;
            if (try removeSelection(m)) return;
            const r = reach(m, e) orelse return;
            if (!std.meta.eql(r[0], r[1])) try m.edit(.{ .remove = r });
        },
        .transpose => try transpose(m),
        .end => |what| {
            _ = try removeSelection(m);
            // In a track of tiles, a row ends: there are no paragraphs.
            const line = what == .line or m.text.m.regionsIn(f.parent)[f.region].style.obj() == null;
            try m.edit(if (line) .end_line else .end_paragraph);
        },
        .sort => |s| {
            _ = try removeSelection(m);
            try m.edit(.{ .sort = s });
        },
        .restyle => |r| {
            if (r == .case and f.selection() == null) return;
            try m.edit(.{ .restyle = r });
        },
        .table => |t| {
            _ = try removeSelection(m);
            try m.edit(.{ .table = t });
        },
        .equation => {
            _ = try removeSelection(m);
            try m.edit(.equation);
        },
        .cell, .reshape, .leave_table, .byte, .object, .source => {},
    }
}

/// What is selected taken out; whether anything was.
fn removeSelection(m: *Maker) Maker.Error!bool {
    const f = &m.caret.flow.?;
    const r = f.selection() orelse {
        f.anchor = null;
        return false;
    };
    try m.edit(.{ .remove = r });
    f.* = f.at(r[0]);
    return true;
}

/// The stop motion `by` goes to from the caret. Home and End where they
/// would go already go on to the paragraph's start or end.
fn stopBy(m: *Maker, by: w.Motion) ?w.Stop {
    const f = m.caret.flow.?;
    const stops = m.text.stops(f.parent, f.region);
    const i = layout.caret.at(stops, f.pos()) orelse return null;
    const items = m.text.m.flowItems(f.parent, f.region);
    var j = layout.caret.motion(stops, items, i, by, f.column);
    if (j == i and by == .line_start) j = layout.caret.motion(stops, items, i, .paragraph_start, null);
    if (j == i and by == .line_end) j = layout.caret.motion(stops, items, i, .paragraph_end, null);
    return stops[j];
}

fn go(m: *Maker, by: w.Motion, select: bool) void {
    const f = &m.caret.flow.?;
    // Without selecting, a selection falls to its start or its end first.
    if (!select and (by == .char_prev or by == .char_next)) if (f.selection()) |r| {
        f.* = f.at(if (by == .char_prev) r[0] else r[1]);
        return;
    };
    var column: ?f64 = null;
    if (by == .line_up or by == .line_down) {
        if (f.column == null) {
            const stops = m.text.stops(f.parent, f.region);
            if (layout.caret.at(stops, f.pos())) |i| f.column = stops[i].along;
        }
        column = f.column;
    }
    const to = stopBy(m, by) orelse return;
    const from = f.anchor orelse f.pos();
    f.* = f.at(to.pos());
    f.column = column;
    if (select) f.anchor = from;
}

/// What `e` takes out, nothing being selected.
fn reach(m: *Maker, e: w.Erase) ?[2]FlowPos {
    const f = m.caret.flow.?;
    const here = f.pos();
    switch (e) {
        // (By what is written, not by what is laid out: typing is ahead
        // of the layout.)
        .by => |by| return switch (by) {
            .char_prev => .{ charBefore(m, f) orelse return null, here },
            .char_next => .{ here, charAfter(m, f) orelse return null },
            else => .{ here, (stopBy(m, by) orelse return null).pos() },
        },
        .line => return .{ (stopBy(m, .line_start) orelse return null).pos(), (stopBy(m, .line_end) orelse return null).pos() },
        // At the line's end already, the break after it.
        .line_end => {
            const to = (stopBy(m, .line_end) orelse return null).pos();
            return .{ here, if (std.meta.eql(to, here)) (stopBy(m, .char_next) orelse return null).pos() else to };
        },
    }
}

/// Where the character before the caret starts: in the run it is in, else
/// at the end of the run before, else the item before.
fn charBefore(m: *Maker, f: InFlow) ?FlowPos {
    const items = m.text.m.flowItems(f.parent, f.region);
    const before = layout.edit.charBefore;
    if (f.offset > 0 and f.index < items.len and items[f.index].what == .run) {
        const r = items[f.index].what.run;
        return .{ .index = f.index, .offset = (before(m.a, r.content, f.offset, r.equation) catch null) orelse 0 };
    }
    if (f.index == 0) return null;
    const k = f.index - 1;
    if (items[k].what == .run) {
        const r = items[k].what.run;
        if (before(m.a, r.content, @intCast(r.content.len), r.equation) catch null) |at| return .{ .index = k, .offset = at };
    }
    return .{ .index = k };
}

/// Where the character at the caret ends.
fn charAfter(m: *Maker, f: InFlow) ?FlowPos {
    const items = m.text.m.flowItems(f.parent, f.region);
    if (f.index >= items.len) return null;
    if (items[f.index].what != .run) return .{ .index = f.index + 1 };
    const r = items[f.index].what.run;
    const end = (layout.edit.charAfter(m.a, r.content, f.offset, r.equation) catch null) orelse @as(u32, @intCast(r.content.len));
    return if (end >= r.content.len) .{ .index = f.index + 1 } else .{ .index = f.index, .offset = end };
}

/// The characters before and at the caret changed over, the caret past
/// both (at a line's end, the two before it), as linenoise's Ctrl+T. Only
/// plain characters of text: never a break, a tile or part of an equation.
fn transpose(m: *Maker) Maker.Error!void {
    const f = m.caret.flow.?;
    m.joins = true;
    const stops = m.text.stops(f.parent, f.region);
    var i = layout.caret.at(stops, f.pos()) orelse return;
    if (i + 1 >= stops.len or stops[i + 1].segment != stops[i].segment or !stops[i + 1].parent.eql(stops[i].parent)) i -|= 1;
    if (i == 0 or i + 1 >= stops.len) return;
    const doc = m.text.m;
    const items = doc.flowItems(f.parent, f.region);
    for (stops[i - 1 .. i + 1]) |st| {
        if (st.index >= items.len or items[st.index].what != .run or items[st.index].what.run.equation) return;
    }
    const from = stops[i - 1].pos();
    const mid = stops[i].pos();
    const to = stops[i + 1].pos();
    const first = doc.flowText(m.a, f.parent, f.region, from, mid) catch return;
    const second = doc.flowText(m.a, f.parent, f.region, mid, to) catch return;
    for ([_][]const u8{ first, second }) |t| if (t.len == 0 or std.mem.indexOfScalar(u8, t, '\n') != null) return;
    try m.edit(.{ .remove = .{ from, to } });
    try m.edit(.{ .insert = try std.mem.concat(m.a, u8, &.{ second, first }) });
}
