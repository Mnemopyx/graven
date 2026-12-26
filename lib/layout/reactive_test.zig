//! The reactive model (`reactive.zig`): what a change signals.

const std = @import("std");
const font = @import("graven_font");
const testdata = @import("graven_testdata");
const model = @import("model.zig");
const laid = @import("laid.zig");
const native = @import("graven_format_native");
const history = @import("history.zig");
const reactive = @import("reactive.zig");
const testing = std.testing;
const Model = model.Model;
const ObjectId = model.ObjectId;
const Reactive = reactive.Reactive;

fn has(ids: []const ObjectId, id: ObjectId) bool {
    return std.mem.indexOfScalar(ObjectId, ids, id) != null;
}

fn setter() !*laid.Setter {
    const face = try font.Face.init(testing.allocator, testdata.truetype, 0);
    defer face.deinit();
    return .make(testing.allocator, &.{face}, null);
}

fn lay(s: *laid.Setter, m: *const Model) !*laid.Laid {
    var c: native.Copy = try .take(testing.allocator, m);
    return s.lay(try c.open(), &.{}, null);
}

/// A panel with a column of text in two styles, and an empty one.
const Story = struct {
    m: Model,
    h: history.History,
    one: ObjectId,
    two: ObjectId,

    const p: model.Parent = .{ .panel = 0 };

    fn init() !Story {
        var st: Story = .{ .m = .init(testing.allocator), .h = .init(testing.allocator), .one = .none, .two = .none };
        errdefer st.deinit();
        const m = &st.m;
        const h = &st.h;
        _ = try m.startCanvas(.mm);
        _ = try m.addPanel("Text", 200, 100);
        _ = try m.addPanel("Empty", 20, 20);
        try h.reset(m);
        st.one = try h.do(m, .addStyle, .{ "One", .{ .cap_height = 4 } });
        st.two = try h.do(m, .addStyle, .{ "Two", .{ .cap_height = 4 } });
        _ = try h.do(m, .addTracks, .{ p, .{ .name = "Column", .origin = .{ .x = 10, .y = 90 }, .style = st.one, .count = 4, .length = 18, .pitch = 10 } });
        for (0..8) |i| {
            const style = if (i < 6) st.one else st.two;
            _ = try h.do(m, .insertRun, .{ p, 0, i, .{ .style = m.refFor(model.TextStyle, style), .content = "HOD ADD " } });
        }
        return st;
    }

    fn deinit(st: *Story) void {
        st.h.deinit();
        st.m.deinit();
    }

    fn run(st: *Story, i: usize) ObjectId {
        return st.m.flowItems(p, 0)[i].id;
    }
};

test "reactive: a style signals the runs set in it, a run itself alone" {
    var st: Story = try .init();
    defer st.deinit();
    const m = &st.m;
    var r: Reactive = .init(testing.allocator);
    defer r.deinit();
    try r.sync(m);
    _ = r.take();
    try st.h.do(m, .setCapHeight, .{ st.two, 5 });
    try r.sync(m);
    var got = r.take();
    try testing.expect(has(got, st.two) and has(got, st.run(6)) and has(got, st.run(7)));
    try testing.expect(!has(got, st.one) and !has(got, st.run(0)) and !has(got, st.run(5)));
    try testing.expect(!has(got, m.panels.items[1].id));

    const whole = r.wholeOf(m.panels.items[0].id);
    const other = r.wholeOf(m.panels.items[1].id);
    try st.h.do(m, .setRunContent, .{ Story.p, 0, 2, "HO" });
    try r.sync(m);
    got = r.take();
    try testing.expectEqualSlices(ObjectId, &.{st.run(2)}, got);
    // The panel it is in knows, the other does not.
    try testing.expect(r.wholeOf(m.panels.items[0].id) > whole);
    try testing.expectEqual(other, r.wholeOf(m.panels.items[1].id));
}

test "reactive: what a change moves is signalled as laid out" {
    var st: Story = try .init();
    defer st.deinit();
    const m = &st.m;
    const s = try setter();
    defer s.letGo();
    var r: Reactive = .init(testing.allocator);
    defer r.deinit();
    try r.sync(m);
    const first = try lay(s, m);
    defer first.deinit();
    try r.laid(first.drawn);
    _ = r.take();
    // The same again: nothing.
    const again = try lay(s, m);
    defer again.deinit();
    try r.laid(again.drawn);
    try testing.expectEqual(0, r.take().len);
    // A longer word: the runs after it move, those before it stay.
    try st.h.do(m, .setRunContent, .{ Story.p, 0, 2, "HOD ADD HOD ADD " });
    try r.sync(m);
    const then = try lay(s, m);
    defer then.deinit();
    try r.laid(then.drawn);
    const got = r.take();
    try testing.expect(has(got, st.run(2)) and has(got, st.run(3)) and has(got, st.run(7)));
    try testing.expect(!has(got, st.run(0)) and !has(got, st.run(1)));
}

test "reactive: what goes, comes back or is taken in anew" {
    var st: Story = try .init();
    defer st.deinit();
    const m = &st.m;
    var r: Reactive = .init(testing.allocator);
    defer r.deinit();
    try r.sync(m);
    _ = r.take();
    const gone = m.panels.items[1].id;
    try st.h.do(m, .removePanel, .{1});
    try r.sync(m);
    try testing.expectEqual(0, r.stampOf(gone));
    try testing.expect(!has(r.take(), gone));
    _ = try st.h.undo(m);
    try r.sync(m);
    try testing.expect(has(r.take(), gone));
}

test "reactive: of a run typed into, the words before stay unlit" {
    var st: Story = try .init();
    defer st.deinit();
    const m = &st.m;
    const s = try setter();
    defer s.letGo();
    var r: Reactive = .init(testing.allocator);
    defer r.deinit();
    try st.h.do(m, .setRunContent, .{ Story.p, 0, 0, "HOD ADD HOD ADD " });
    try r.sync(m);
    const first = try lay(s, m);
    defer first.deinit();
    try r.laid(first.drawn);
    _ = r.take();
    try st.h.do(m, .setRunContent, .{ Story.p, 0, 0, "HOD ADD HOO ADD " });
    const then = try lay(s, m);
    defer then.deinit();
    try r.laid(then.drawn);
    const got = r.take();
    const panel = m.panels.items[0].id;
    try testing.expect(!has(got, reactive.pieceId(st.run(0), panel, 0)) and !has(got, reactive.pieceId(st.run(0), panel, 1)));
    try testing.expect(has(got, reactive.pieceId(st.run(0), panel, 2)));
}
