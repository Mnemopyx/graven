//! Who writes: the one session of the tool `write`, the caret it holds,
//! and its edits given to the document.

const std = @import("std");
const jobs = @import("graven_jobs");
const layout = @import("graven_layout");
const w = @import("root.zig");

/// `To` gives the edits to the document: `do(tag, args, key)` is an action
/// of the history, joining the step before when that was given the same
/// `key`.
pub fn Hand(comptime To: type) type {
    return struct {
        const Self = @This();

        session: w.Session,
        /// Counts the steps of typing: what is typed while it stays the
        /// same is one.
        step: u64 = 0,

        pub fn init(gpa: std.mem.Allocator, host: *jobs.Host) Self {
            return .{ .session = .init(gpa, host) };
        }

        pub fn deinit(h: *Self) void {
            h.session.deinit();
        }

        /// The caret, while there is one.
        pub fn caret(h: *const Self) w.Caret {
            const r = &h.session.run;
            return if (r.tool != null and r.n > 0) r.given[0].do.caret else .{};
        }

        /// The caret put at `c`; nowhere: taken away.
        pub fn put(h: *Self, view: w.Session.View, c: w.Caret) void {
            h.step += 1;
            h.keep(view, c);
        }

        /// `put`, what is typed next going on from what was typed before
        /// (the same place, said otherwise).
        pub fn keep(h: *Self, view: w.Session.View, c: w.Caret) void {
            if (c.flow == null and c.expression == null) return h.session.choose(null);
            h.session.choose(&w.write);
            _ = h.session.answer(view, .put(c));
        }

        /// Something done at the caret, and given to the document: null, or
        /// why it was not.
        pub fn act(h: *Self, view: w.Session.View, a: w.Act, to: To) ?[]const u8 {
            const s = &h.session;
            if (s.run.tool == null or s.run.n == 0) return null;
            if (s.answer(view, .act(a))) |why| return why;
            switch (s.tick(view) orelse return null) {
                .refused => |why| return why,
                .made => |made| {
                    var m = made;
                    defer m.drop();
                    // (What is pasted is a step apart from typing.)
                    if (!m.joins or a == .paste) h.step += 1;
                    var c = m.caret;
                    var failed: ?[]const u8 = null;
                    for (m.edits) |e| h.do(view, &c, e, to) catch {
                        failed = "That change could not be made. ";
                        break;
                    };
                    if (m.moved or !m.joins) h.step += 1;
                    s.goes_on = .put(c);
                    s.handedOver(view);
                    return failed;
                },
            }
        }

        fn do(h: *Self, view: w.Session.View, c: *w.Caret, e: w.Edit, to: To) !void {
            const key = std.hash.Wyhash.hash(0x6772, std.mem.asBytes(&h.step));
            switch (e) {
                .set_source => |x| return switch (x.target) {
                    .run => |r| to.do(.setRunContent, .{ r.parent, r.region, r.item, x.text }, key),
                    .tile_track => |t| to.do(.setTileTrackText, .{ t.tile, t.track, x.text }, key),
                },
                else => {},
            }
            const f = &c.flow.?;
            const style = view.conditions.options.style;
            switch (e) {
                .remove => |r| f.* = f.at(try to.do(.deleteRange, .{ f.parent, f.region, r[0], r[1] }, key)),
                .insert => |t| f.* = f.at(try to.do(.insertText, .{ f.parent, f.region, f.pos(), t, style orelse return error.NoSuchStyle }, key)),
                .markup => |t| f.* = f.at(try to.do(.insertMarkup, .{ f.parent, f.region, f.pos(), t, style orelse return error.NoSuchStyle }, key)),
                .end_line, .end_paragraph => f.* = f.at(try to.do(.breakAt, .{ f.parent, f.region, f.pos(), e == .end_paragraph }, key)),
                .sort => |x| {
                    const index = try to.do(.splitAt, .{ f.parent, f.region, f.pos() }, key);
                    _ = switch (x) {
                        .tile => |t| try to.do(.insertTile, .{ f.parent, f.region, index, t.prototype, t.size }, key),
                        .blank => |size| try to.do(.insertBlank, .{ f.parent, f.region, index, size }, key),
                    };
                    f.* = f.at(.{ .index = index + 1 });
                },
                .table => |t| {
                    f.* = f.at(try to.do(.insertTable, .{ f.parent, f.region, f.pos(), t }, key));
                    c.* = w.cell.into(f.*, f.index - 2, 0, 0);
                },
                .equation => {
                    const item = try to.do(.insertEquation, .{ f.parent, f.region, f.pos(), style orelse return error.NoSuchStyle }, key);
                    f.anchor = null;
                    c.expression = .{ .target = .{ .run = .{ .parent = f.parent, .region = f.region, .item = item } }, .math = true, .offset = 0 };
                },
                .restyle => |x| {
                    const r = f.range();
                    const all = f.selection() != null;
                    const to_: [2]w.FlowPos = switch (x) {
                        .case => |how| try to.do(.changeCase, .{ f.parent, f.region, r[0], r[1], how }, key),
                        .emphasis => |b| try to.do(.setEmphasis, .{ f.parent, f.region, r[0], r[1], b.which, b.on, style orelse return error.NoSuchStyle }, key),
                        .mark => |b| try to.do(.setMark, .{ f.parent, f.region, r[0], r[1], b.which, b.on, style orelse return error.NoSuchStyle }, key),
                    };
                    f.* = f.at(if (all) to_[1] else to_[0]);
                    if (all) f.anchor = to_[0];
                },
                .set_cell => |x| try to.do(.setTableCell, .{ f.parent, f.region, x.index, x.cell, x.text }, key),
                .set_table => |x| try to.do(.setTable, .{ f.parent, f.region, x.index, x.table }, key),
                .set_source => unreachable,
            }
        }
    };
}
