const std = @import("std");
const dvui = @import("dvui");
const layout = @import("graven_layout");
const ghost_pane = @import("../ghost.zig");
const keymap = @import("../keymap.zig");
const Parent = layout.model.Parent;
const app = @import("../main.zig");
const doc = @import("../doc.zig");
const flow_edit = @import("edit.zig");

/// How opaque the case overlay is over the canvas.
const palette_alpha = 0.6;

/// The palette's choices for a region: tile lengths along its tracks (the
/// prototype's allowed sizes, or its steps from the smallest) and blank
/// lengths (multiples of its step), ten of each at most.
const InsertPalette = struct {
    prototype: layout.model.PrototypeId,
    tiles: [10]f64 = undefined,
    tile_count: usize = 0,
    blanks: [10]f64 = undefined,
};

pub fn paletteFor(panel: Parent, region: usize) ?InsertPalette {
    if (doc.state.model.prototypes.items.len == 0) return null;
    const r = doc.state.model.regionsIn(panel)[region];
    // The track's own prototype.
    const id = if (r.prototype) |rp| (if (doc.state.model.protoIndex(rp) != null) rp else doc.state.model.prototypes.items[0].id) else doc.state.model.prototypes.items[0].id;
    const p = doc.state.model.proto(id).*;
    var out: InsertPalette = .{ .prototype = id };
    const sizes = if (r.major() == .row) p.widths else p.heights;
    const grows = if (r.major() == .row) p.expand.horizontal else p.expand.vertical;
    const step_ = p.step(r.major(), .along);
    if (grows and sizes.len > 0) {
        out.tile_count = @min(10, sizes.len);
        @memcpy(out.tiles[0..out.tile_count], sizes[0..out.tile_count]);
    } else if (grows) {
        const smallest = p.smallest(r.major(), .along);
        out.tile_count = 10;
        for (&out.tiles, 0..) |*t, k| t.* = smallest + @as(f64, @floatFromInt(k)) * step_;
    } else {
        out.tile_count = 1;
        out.tiles[0] = 1;
    }
    for (&out.blanks, 1..) |*b, k| b.* = @as(f64, @floatFromInt(k)) * step_;
    return out;
}

/// The case the keys type from (an index into Graven's cases, then the
/// document's), null for plain text; the one before it.
var active_case: ?usize = null;

pub var prev_case: ?usize = null;

/// Whether Ctrl+Space was pressed and a case is being chosen.
pub var case_picker = false;

/// Case `i`: Graven's own first, then the document's.
fn caseAt(i: usize) ?layout.model.Case {
    const b = layout.model.builtin_cases;
    if (i < b.len) return b[i];
    const d = doc.state.model.cases.items;
    return if (i - b.len < d.len) d[i - b.len].* else null;
}

fn caseCount() usize {
    return layout.model.builtin_cases.len + doc.state.model.cases.items.len;
}

pub fn chooseCase(i: ?usize) void {
    if (i) |c| {
        // Most recent first.
        var k: usize = std.mem.indexOfScalar(usize, case_recent[0..case_recent_len], c) orelse @min(case_recent_len, case_recent.len - 1);
        if (k == case_recent_len) case_recent_len += 1;
        while (k > 0) : (k -= 1) case_recent[k] = case_recent[k - 1];
        case_recent[0] = c;
    }
    if (i == active_case) return;
    prev_case = active_case;
    active_case = i;
}

/// The name being typed to find a case, and the row highlighted.
var case_query: [64]u8 = undefined;

pub var case_query_len: usize = 0;

pub var case_hi: usize = 0;

/// The cases chosen lately, most recent first.
var case_recent: [32]usize = undefined;

var case_recent_len: usize = 0;

pub const case_rows_max = 512;

pub fn caseQueryAdd(txt: []const u8) void {
    const n = @min(txt.len, case_query.len - case_query_len);
    @memcpy(case_query[case_query_len..][0..n], txt[0..n]);
    case_query_len += n;
    case_hi = 0;
}

fn caseName(i: ?usize) []const u8 {
    const c = i orelse return "Text";
    return if (caseAt(c)) |cs| doc.state.model.nameOf(cs) else "";
}

/// How well `name` answers `q` (ASCII case ignored): 3 starts with it, 2
/// has it, 1 has its characters in order; 0 not at all.
fn caseMatch(name: []const u8, q: []const u8) u8 {
    if (q.len == 0) return 3;
    if (std.ascii.startsWithIgnoreCase(name, q)) return 3;
    if (std.ascii.findIgnoreCase(name, q) != null) return 2;
    var k: usize = 0;
    for (name) |ch| {
        if (k < q.len and std.ascii.toLower(ch) == std.ascii.toLower(q[k])) k += 1;
    }
    return if (k == q.len) 1 else 0;
}

/// The picker's rows (null: plain text): with no name typed, Text, then
/// the cases chosen lately, then the rest in order; with one, the cases it
/// finds, best first.
pub fn caseRows(buf: *[case_rows_max]?usize) []?usize {
    var n: usize = 0;
    const q = case_query[0..case_query_len];
    const n_cases = caseCount();
    if (q.len == 0) {
        buf[n] = null;
        n += 1;
        for (case_recent[0..case_recent_len]) |c| if (c < n_cases and n < buf.len) {
            buf[n] = c;
            n += 1;
        };
        for (0..n_cases) |c| {
            if (n >= buf.len) break;
            if (std.mem.indexOfScalar(usize, case_recent[0..case_recent_len], c) != null) continue;
            buf[n] = c;
            n += 1;
        }
        return buf[0..n];
    }
    var grade: u8 = 3;
    while (grade > 0) : (grade -= 1) {
        if (caseMatch("Text", q) == grade and n < buf.len) {
            buf[n] = null;
            n += 1;
        }
        for (0..n_cases) |c| if (n < buf.len and caseMatch(caseName(c), q) == grade) {
            buf[n] = c;
            n += 1;
        };
    }
    return buf[0..n];
}

/// The sort typed text `txt` stands for in the active case, if any.
pub fn caseSort(txt: []const u8) ?layout.model.Sort {
    const i = active_case orelse return null;
    const c = caseAt(i) orelse return null;
    return c.sortFor(&keymap.layout, txt);
}

/// Puts `sort` in at the flow cursor (over the selection; a run it is in
/// split there), the cursor after it.
pub fn insertSort(sort: layout.model.Sort) void {
    if (sort == .text) return flow_edit.typeIntoFlow(sort.text);
    _ = flow_edit.deleteFlowSelection();
    const c = doc.track_cursor orelse return;
    const pal = paletteFor(c.parent, c.region) orelse return;
    const index = app.act(.splitAt, .{ c.parent, c.region, flow_edit.flowPos(c) }) catch return;
    flow_edit.setFlowPos(.{ .index = index });
    switch (sort) {
        .text => unreachable,
        .tile => |t| {
            const proto = if (t.prototype) |p| (if (doc.state.model.protoIndex(p) != null) p else pal.prototype) else pal.prototype;
            const size = switch (t.size) {
                .units => |u| u,
                .step => |k| if (k < pal.tile_count) pal.tiles[k] else return,
            };
            _ = app.act(.insertTile, .{ c.parent, c.region, index, proto, size }) catch return;
        },
        .blank => |b| {
            const size = switch (b.size) {
                .units => |u| u,
                .step => |k| if (k < pal.blanks.len) pal.blanks[k] else return,
            };
            const r = doc.state.model.regionsIn(c.parent)[c.region];
            const unit = doc.state.model.proto(pal.prototype).unitIn(r.pitch);
            _ = app.act(.insertBlank, .{ c.parent, c.region, index, size * unit / r.pitch }) catch return;
        },
    }
    flow_edit.setFlowPos(.{ .index = index + 1 });
}

/// A sort as a key of the overlay shows it: text as it is, a tile or a
/// blank by its length.
fn sortLabel(a: std.mem.Allocator, sort: layout.model.Sort) []const u8 {
    const c = doc.track_cursor;
    const pal = if (c) |cc| paletteFor(cc.parent, cc.region) else null;
    // The length it would have here, for its short id.
    const size: ?layout.model.SortSize = switch (sort) {
        .text => null,
        .tile => |t| t.size,
        .blank => |b| b.size,
    };
    const length: ?f64 = if (size) |sz| switch (sz) {
        .units => |u| u,
        .step => |k| if (pal) |p| (if (sort == .tile) (if (k < p.tile_count) p.tiles[k] else null) else (if (k < p.blanks.len) p.blanks[k] else null)) else null,
    } else null;
    const buf = a.alloc(u8, 32) catch return "";
    return sort.shortId(buf, length);
}

/// The active case on a keyboard, over the canvas's foot (the gray
/// overlay back, 2026-11-24): each key labelled as the user's layout has
/// it, its sort below, its upper case's above right. Keys the case leaves
/// alone are faint.
pub fn caseOverlay() void {
    if (doc.track_cursor == null or case_picker) return;
    const ci = active_case orelse return;
    const cs = caseAt(ci) orelse return;
    const a = dvui.currentWindow().arena();
    const kb = layout.keys;
    // Each position's key of the case.
    var at: [kb.count]?layout.model.CaseKey = @splat(null);
    for (cs.keys) |k| if (k.key.on(&keymap.layout)) |p| if (kb.index(p)) |i| {
        at[i] = k;
    };
    const rows = [_]struct { row: kb.Row, from: u8, to: u8, indent: f32 }{
        .{ .row = .E, .from = 0, .to = 12, .indent = 0 },
        .{ .row = .D, .from = 1, .to = 12, .indent = 1.5 },
        .{ .row = .C, .from = 1, .to = 11, .indent = 1.75 },
        .{ .row = .B, .from = 1, .to = 10, .indent = 2.25 },
    };
    const key_w: f32 = 56;
    const key_h: f32 = 54;
    const gap: f32 = 3;
    const w: f32 = 13.5 * (key_w + gap) + 16;
    const h: f32 = 4 * (key_h + gap) + 36;
    const cr = doc.canvas_rect;
    if (cr.w < w * 0.5) return;
    // Clear of the expression line and status bar at the window's foot.
    const foot = @min(cr.y + cr.h, dvui.windowRect().h - 96);
    const rect: dvui.Rect = .{ .x = cr.x + @max(0, (cr.w - w) / 2), .y = @max(cr.y, foot - h - 8), .w = @min(w, cr.w), .h = h };
    var fw: dvui.FloatingWidget = undefined;
    fw.init(@src(), .{ .mouse_events = false }, .{
        .rect = rect,
        .background = true,
        .color_fill = .{ .color = dvui.Color.gray.opacity(palette_alpha) },
        .corners = .all(8),
        .padding = .all(6),
    });
    defer fw.deinit();
    const small = ghost_pane.fieldFont().withSize(11);
    const big = ghost_pane.fieldFont().withSize(22);
    dvui.labelNoFmt(@src(), std.fmt.allocPrint(a, "Case: {s}   (Ctrl+Space: another)", .{doc.state.model.nameOf(cs)}) catch "", .{}, .{ .font = small, .color_text = .{ .color = dvui.Color.white }, .padding = .{ .x = 2, .y = 0, .w = 2, .h = 4 } });
    for (rows, 0..) |r, ri| {
        var hb = dvui.box(@src(), .{ .dir = .horizontal }, .{ .id_extra = ri, .margin = .{ .h = gap } });
        defer hb.deinit();
        _ = dvui.spacer(@src(), .{ .min_size_content = .{ .w = r.indent * (key_w + gap), .h = 1 } });
        var col = r.from;
        while (col <= r.to) : (col += 1) {
            const pos: kb.Position = .{ .row = r.row, .col = col };
            const i = kb.index(pos) orelse continue;
            const ck = at[i];
            const used = ck != null and (ck.?.lower != null or ck.?.upper != null);
            var kbx = dvui.overlay(@src(), .{
                .id_extra = col,
                .min_size_content = .{ .w = key_w, .h = key_h },
                .max_size_content = .{ .w = key_w, .h = key_h },
                .margin = .{ .w = gap },
                .background = true,
                .border = .all(1),
                .corners = .all(4),
                .color_fill = .{ .color = if (used) dvui.Color.black.opacity(0.35) else dvui.Color.black.opacity(0.12) },
                .color_border = .{ .color = dvui.Color.white.opacity(if (used) 0.45 else 0.15) },
            });
            defer kbx.deinit();
            // The key as the layout has it, top left; its upper sort top
            // right; its sort below.
            dvui.labelNoFmt(@src(), keymap.layout.typed(pos, false), .{}, .{ .font = small, .color_text = .{ .color = dvui.Color.white.opacity(0.55) }, .padding = .{ .x = 3, .y = 1 } });
            if (ck) |k| if (k.upper) |u| dvui.labelNoFmt(@src(), sortLabel(a, u), .{}, .{ .font = small, .color_text = .{ .color = dvui.Color.white.opacity(0.85) }, .gravity_x = 1.0, .padding = .{ .w = 3, .y = 1 } });
            if (ck) |k| if (k.lower) |l| dvui.labelNoFmt(@src(), sortLabel(a, l), .{}, .{ .font = if (l == .text) big else small, .color_text = .{ .color = dvui.Color.white }, .gravity_x = 0.5, .gravity_y = 1.0, .padding = .{ .h = 3 } });
        }
    }
}

/// By the caret while a case is active: its name; while one is chosen,
/// the cases with their digits.
pub fn caseHint() void {
    if (doc.track_cursor == null) {
        case_picker = false;
        return;
    }
    if (!case_picker and active_case == null) return;
    const S = struct {
        var shown: u64 = 0;
    };
    const key: u64 = (if (case_picker) @as(u64, 1) else 0) | (@as(u64, active_case orelse 0xff) << 1) | (@as(u64, caseCount()) << 10) | (@as(u64, case_query_len) << 30) | (@as(u64, case_hi) << 40) | (@as(u64, std.hash.Wyhash.hash(0, case_query[0..case_query_len]) & 0xfff) << 48);
    if (key != S.shown) dvui.refresh(null, @src(), null);
    S.shown = key;
    const a = dvui.currentWindow().arena();
    const font = ghost_pane.fieldFont();
    var lines: std.ArrayList([]const u8) = .empty;
    var hi_line: ?usize = null;
    if (case_picker) {
        var buf: [case_rows_max]?usize = undefined;
        const rows = caseRows(&buf);
        const q = case_query[0..case_query_len];
        lines.append(a, if (q.len == 0) "Case: type to find, a digit or Enter to take, Space for the one before" else std.fmt.allocPrint(a, "Case: {s}_", .{q}) catch "") catch {};
        for (rows[0..@min(rows.len, 10)], 0..) |r, k| {
            if (k == case_hi) hi_line = lines.items.len;
            lines.append(a, std.fmt.allocPrint(a, "{d}  {s}{s}", .{ k, caseName(r), if (r == active_case) "  (now)" else "" }) catch "") catch {};
        }
        if (rows.len > 10) lines.append(a, std.fmt.allocPrint(a, "   … {d} more: type to find", .{rows.len - 10}) catch "") catch {};
        if (rows.len == 0) lines.append(a, "   no case has that name") catch {};
    } else {
        const c = caseAt(active_case.?) orelse return;
        lines.append(a, std.fmt.allocPrint(a, "Case: {s}", .{doc.state.model.nameOf(c)}) catch "") catch {};
    }
    const line_h = font.textHeight() + 6;
    var w: f32 = 0;
    for (lines.items) |l| w = @max(w, font.textSize(l).w);
    w += 24;
    const h: f32 = 10 + line_h * @as(f32, @floatFromInt(lines.items.len));
    const cm = app.caret_mark orelse return;
    const ns = dvui.windowNaturalScale();
    const win = dvui.windowRect();
    // Above the caret (a digraph's hint goes below it).
    const y = if (cm.y / ns - h - 8 >= 0) cm.y / ns - h - 8 else (cm.y + cm.h) / ns + 8;
    const at: dvui.Rect.Natural = .{ .x = @min(@max(0, cm.x / ns - 16), @max(0, win.w - w)), .y = y, .w = w, .h = h };
    var fw: dvui.FloatingWidget = undefined;
    fw.init(@src(), .{ .stay_above_parent = false, .mouse_events = false }, .{
        .rect = .{ .x = at.x, .y = at.y, .w = at.w, .h = at.h },
        .background = true,
        .color_fill = .{ .color = dvui.themeGet().color(.window, .fill) },
        .border = .all(1),
        .corners = .all(6),
        .padding = .all(4),
    });
    defer fw.deinit();
    dvui.raiseSubwindow(fw.data().id);
    for (lines.items, 0..) |l, i| {
        const hl = hi_line != null and hi_line.? == i;
        dvui.labelNoFmt(@src(), l, .{}, .{ .id_extra = i, .font = font, .padding = .{ .x = 4, .y = 2, .w = 4, .h = 2 }, .expand = .horizontal, .background = hl, .color_fill = if (hl) .{ .color = dvui.themeGet().color(.highlight, .fill) } else null });
    }
}
