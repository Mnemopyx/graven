const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const accepted = @import("../fields.zig");
const Parent = layout.model.Parent;
const app = @import("../main.zig");
const browser_pane = @import("../browser_pane.zig");
const doc = @import("../doc.zig");
const canvas_select = @import("../canvas/select.zig");
const canvas_grids = @import("../canvas/grids.zig");
const flow_view = @import("view.zig");

/// A track's flow: which it is (chosen from the document's), where the
/// track comes in it, what it continues and goes on into, and buttons to
/// join a track after it or take it out of its flow.
pub fn threadProperties(pi: Parent, ri: usize) void {
    const m = &doc.state.model;
    const before = m.threadBefore(pi, ri);
    const after = m.threadAfter(pi, ri);
    var buf: [160]u8 = undefined;
    // Where its text comes from (the owner, 2026-12-05): a text sheet's
    // cell, a flow of its own, or a first-order flow.
    {
        const tr = m.regionsIn(pi)[ri];
        var sb: [200]u8 = undefined;
        const from: []const u8 = for (m.sheets.items) |sh| {
            if (!sh.texts) continue;
            const row = for (sh.dataRows(), 0..) |rw, k| {
                if (rw.target == tr.id or (tr.caption != .none and rw.target == tr.caption)) break sh.key(k);
            } else continue;
            const col = if (sh.columnCount() > 0) sh.title(@min(sh.shown, sh.columnCount() - 1)) else "default";
            break std.fmt.bufPrint(&sb, "sheet {s}, row {s}, {s}", .{ sh.name, row, col }) catch sh.name;
        } else if (m.isReading(pi, ri)) "the flow, read in its workspace" else if (m.trackFlow(pi, ri)) |f| (if (f.first_order) std.fmt.bufPrint(&sb, "flow {s}", .{f.name}) catch f.name else "its own flow") else "nothing";
        const bi = m.bindingOf(.{ .track = tr.id });
        app.propText(app.asElement("track.text-from"), "{s}", .{if (bi != null) "its expression" else from}, 31);
        // Its text as an expression (a binding): `=Texts.B2`, `=2 * 21`.
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 32 });
        defer row.deinit();
        app.propName(app.asElement("track.expression"));
        const shown = if (bi) |b| m.bindings.items[b].formula.text else "";
        if (accepted.textField(@src(), shown, .{ .expand = .horizontal, .id_extra = 32 }, .{}, accepted.anyText)) |typed| {
            const t = std.mem.trim(u8, typed, " ");
            if (t.len == 0 or (t.len == 1 and t[0] == '=')) {
                if (bi != null) app.act(.unbind, .{layout.model.BindTarget{ .track = tr.id }}) catch {};
            } else _ = app.act(.bindTrack, .{ tr.id, t }) catch {
                app.tell("That expression cannot be read: name cells with their sheet (Texts.B2) or by row and column (Texts.Caption1.German). ");
            };
        }
    }
    if (m.trackFlow(pi, ri)) |cur| {
        const a = dvui.currentWindow().arena();
        const names = a.alloc([]const u8, m.flows.items.len) catch return;
        var choice: usize = 0;
        for (m.flows.items, names, 0..) |f, *n, k| {
            n.* = if (f.tracks.items.len == 0) (std.fmt.allocPrint(a, "{s} · unplaced", .{f.name}) catch f.name) else f.name;
            if (f.id == cur.id) choice = k;
        }
        const was = choice;
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
            defer row.deinit();
            app.propName(app.asElement("track.flow.choice"));
            if (app.tdropdown(@src(), names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = 29 })) if (choice != was) {
                const to = m.flows.items[choice].id;
                if (app.act(.assignTrack, .{ pi, ri, to, null })) {
                    app.tell("The track now runs the flow chosen, after its other tracks. ");
                } else |err| app.tell(if (err == error.BadJoin) "That flow's tracks run the other way. " else "The track was not moved to that flow. ");
            };
        }
        if (m.trackFlow(pi, ri)) |f| {
            const k = for (f.tracks.items, 0..) |t, i| {
                if (t == m.regionsIn(pi)[ri].id) break i;
            } else 0;
            app.propText(app.asElement("track.flow.position"), "track {d} of {d}", .{ k + 1, f.tracks.items.len }, 32);
            app.actionButton(@src(), "track.flow.show", null, 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
        }
    }
    if (before) |b| app.propText(app.asElement("track.flow.before"), "{s}", .{canvas_select.trackLabel(&buf, b, pi)}, 30);
    if (after) |n| app.propText(app.asElement("track.flow.after"), "{s}", .{canvas_select.trackLabel(&buf, n, pi)}, 31);
    app.actionButton(@src(), "track.flow.join-after", null, 0, .{ .expand = .horizontal, .margin = .{ .y = 6 } });
    const f = m.trackFlow(pi, ri);
    const detachable = f != null and (f.?.tracks.items.len > 1 or f.?.items.items.len > 0);
    if (detachable) app.actionButton(@src(), "track.flow.take-out", null, 0, .{ .expand = .horizontal });
}

/// The document's flows: how many, how many unplaced, and a new one.
pub fn flowsProperties() void {
    const saved_group = app.pushGroup("flows");
    defer app.popGroup(saved_group);
    var unplaced: usize = 0;
    for (doc.state.model.flows.items) |f| {
        if (f.tracks.items.len == 0) unplaced += 1;
    }
    app.propText("Flows", "{d}", .{doc.state.model.flows.items.len}, 1);
    app.propText("Unplaced", "{d}", .{unplaced}, 2);
    app.actionButton(@src(), "flows.new", null, 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// A flow: its name, its tracks in order (or unplaced), what it holds,
/// and its removal.
pub fn flowProperties(id: layout.model.ObjectId) void {
    const saved_group = app.pushGroup("flow");
    defer app.popGroup(saved_group);
    const m = &doc.state.model;
    const fi = m.flowIndex(id) orelse return;
    const f = m.flows.items[fi];
    {
        var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
        defer row.deinit();
        app.propName("Name");
        if (accepted.textField(@src(), f.name, .{ .expand = .horizontal, .id_extra = @backingInt(id) }, .{}, accepted.nonEmpty)) |name| app.act(.renameFlow, .{ id, name }) catch {};
    }
    // Its entry style, chosen when it was made: changing it would be a
    // translation (Mnemopyx, 15 Dec), so it is shown, not offered.
    app.propText(app.asElement("flow.markup"), "{s}", .{f.markup.label()}, 5);
    if (f.tracks.items.len == 0) {
        app.propText("Tracks", "{s}", .{"none: unplaced"}, 2);
    } else for (f.tracks.items, 0..) |tid, k| {
        var nb: [24]u8 = undefined;
        var tb: [160]u8 = undefined;
        const label = std.fmt.bufPrint(&nb, "Track {d}", .{k + 1}) catch "Track";
        const where = if (m.trackById(tid)) |t| browser_pane.trackPlaceLabel(&tb, t) else "missing";
        // Its tracks in order: flow.track.1, flow.track.2 …
        var gb: [32]u8 = undefined;
        const saved = app.pushGroup("flow.track");
        app.next_element = std.fmt.bufPrint(&gb, "flow.track.{d}", .{k + 1}) catch null;
        app.propText(label, "{s}", .{where}, 10 + k);
        app.popGroup(saved);
    }
    // What it holds.
    var runs: usize = 0;
    var tiles: usize = 0;
    var words: usize = 0;
    for (f.items.items) |item| switch (item.what) {
        .run => |r| {
            runs += 1;
            var it = std.mem.tokenizeAny(u8, r.content, " \t\n");
            while (it.next()) |_| words += 1;
        },
        .tile => tiles += 1,
        else => {},
    };
    if (tiles > 0) app.propText("Holds", "{d} words, {d} tiles", .{ words, tiles }, 3) else app.propText("Holds", "{d} words", .{words}, 3);
    // Where its imported text came from.
    for (f.sources.items, 0..) |src, k| {
        var tb: [24]u8 = undefined;
        app.propText(if (k == 0) "Source" else "", "{s}, {s}", .{ src.uri, app.stamp(&tb, src.imported, ':') }, 40 + k);
    }
    app.actionButton(@src(), "flow.open", null, 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
    if (!f.first_order) app.actionButton(@src(), "flow.make-independent", null, 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
    // Native or plain text only: a markup's would be a translation.
    if (f.markup.isPlain()) app.actionButton(@src(), "flow.export-rtf", null, 0, .{ .expand = .horizontal, .margin = .{ .y = 4 } });
    if (doc.flow_remove_armed != null and doc.flow_remove_armed.? != id) doc.flow_remove_armed = null;
    const armed = doc.flow_remove_armed != null;
    app.actionButton(@src(), "flow.remove", if (armed) "Remove it and all it holds: press again" else "Remove flow", 0, .{ .expand = .horizontal, .margin = .{ .y = 8 } });
}

/// A flow's workspace's properties: the flow's, and the editor's text
/// size (real points on the screen).
pub fn galleyProperties(pi: Parent, ri: usize) void {
    {
        const saved = app.pushGroup("flow-editor");
        defer app.popGroup(saved);
        if (canvas_grids.numberProp(app.asElement("flow-editor.text-size"), flow_view.flow_editor_pt, 6, 48, 1)) |v| flow_view.setFlowEditorPt(@floatCast(v));
        {
            var row = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal, .id_extra = 3 });
            defer row.deinit();
            app.propName(app.asElement("flow-editor.markup"));
            if (markupChoice(@src(), flow_view.flow_editor_markup, 3)) |k| flow_view.setFlowEditorMarkup(k);
        }
    }
    if (doc.state.model.trackFlow(pi, ri)) |f| flowProperties(f.id);
}

/// The entry styles' names, as a choice lists them (`Markup.listed`).
pub const markup_names = blk: {
    var n: [layout.model.Markup.listed.len][]const u8 = undefined;
    for (layout.model.Markup.listed, &n) |k, *o| o.* = k.label();
    break :blk n;
};

/// A choice of entry style showing `current`; the one chosen, if changed.
pub fn markupChoice(src: std.builtin.SourceLocation, current: layout.model.Markup, id_extra: usize) ?layout.model.Markup {
    var choice: usize = std.mem.indexOfScalar(layout.model.Markup, &layout.model.Markup.listed, current) orelse 0;
    if (app.tdropdown(src, &markup_names, .{ .choice = &choice }, .{}, .{ .expand = .horizontal, .id_extra = id_extra })) return layout.model.Markup.listed[choice];
    return null;
}
